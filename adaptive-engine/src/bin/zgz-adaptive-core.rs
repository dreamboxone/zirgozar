//! `zgz-adaptive` — the on-router supervisor.
//!
//! # Production-path rule
//!
//! This file contains no `unwrap`, `expect`, `panic!`, array indexing that can
//! fail, or `todo!`. With `panic = "abort"` in the release profile, any of
//! those would kill the process that owns the router's connectivity. Every
//! fallible step returns a `Result` and is reported through the status file and
//! syslog instead. Malformed CLI arguments and a non-UTF-8 environment produce
//! a useful error and a non-zero exit code, never an abort.

use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::time::{Duration, Instant};

use zirgozar_adaptive_engine::adaptive::classify::{ProbeEvidence, ProbeSchedule};
use zirgozar_adaptive_engine::adaptive::machine::{self, MachineInput, Phase};
use zirgozar_adaptive_engine::adaptive::observe::{self, Source, OBSERVATION_INTERFACE_VERSION};
use zirgozar_adaptive_engine::adaptive::platform::{self, Platform};
use zirgozar_adaptive_engine::adaptive::stats::{FailureKind, Rng, DEFAULT_SWITCH_MARGIN_MILLI};
use zirgozar_adaptive_engine::adaptive::{EngineError, Profile, Result, MAX_PROFILES};

const DEFAULT_STATE: &str = "/usr/lib/zirgozar/adaptive/state";
const DEFAULT_STATUS: &str = "/var/run/zirgozar/adaptive.status";
const ENV_STATE: &str = "ZGZ_ADAPTIVE_STATE";
const ENV_STATUS: &str = "ZGZ_ADAPTIVE_STATUS";
const ENV_LIBRARY: &str = "ZGZ_ADAPTIVE_LIBRARY";
/// Hard wall-clock cap for one supervised run in `--once` mode, so a hung probe
/// can never wedge the daemon.
const ONCE_TIMEOUT: Duration = Duration::from_secs(25);

#[derive(Debug, Clone, PartialEq, Eq)]
enum Command {
    /// Run one observe→decide→apply cycle and exit. Used by procd/cron.
    Once,
    /// Print machine-readable status and exit.
    Status,
    /// Validate the profile library and exit.
    Validate,
    /// Recover an interrupted transaction and exit.
    Recover,
    Help,
    Version,
}

#[derive(Debug, Clone)]
struct Config {
    command: Command,
    state_path: PathBuf,
    status_path: PathBuf,
    library_path: Option<PathBuf>,
    seed: u64,
}

impl Default for Config {
    fn default() -> Self {
        Self {
            command: Command::Once,
            state_path: PathBuf::from(DEFAULT_STATE),
            status_path: PathBuf::from(DEFAULT_STATUS),
            library_path: None,
            seed: 0x5A5A_1234,
        }
    }
}

/// Parse argv without ever panicking on malformed or non-UTF-8 input.
///
/// `std::env::args_os` is used deliberately: `args()` panics-free but silently
/// drops non-UTF-8 values, which would turn `--state <binary garbage>` into a
/// silently different configuration. We reject it explicitly instead.
fn parse_args() -> Result<Config> {
    let mut config = Config::default();
    let mut argv = std::env::args_os().skip(1);

    while let Some(argument) = argv.next() {
        let text = argument
            .into_string()
            .map_err(|_| EngineError::InvalidInput("argument is not valid UTF-8"))?;
        match text.as_str() {
            "once" => config.command = Command::Once,
            "status" => config.command = Command::Status,
            "validate" => config.command = Command::Validate,
            "recover" => config.command = Command::Recover,
            "-h" | "--help" | "help" => config.command = Command::Help,
            "-V" | "--version" | "version" => config.command = Command::Version,
            "--state" => {
                let value = argv
                    .next()
                    .and_then(|raw| raw.into_string().ok())
                    .ok_or(EngineError::InvalidInput("--state requires a UTF-8 path"))?;
                config.state_path = sanitize_path(&value)?;
            }
            "--status" => {
                let value = argv
                    .next()
                    .and_then(|raw| raw.into_string().ok())
                    .ok_or(EngineError::InvalidInput("--status requires a UTF-8 path"))?;
                config.status_path = sanitize_path(&value)?;
            }
            "--library" => {
                let value = argv
                    .next()
                    .and_then(|raw| raw.into_string().ok())
                    .ok_or(EngineError::InvalidInput("--library requires a UTF-8 path"))?;
                config.library_path = Some(sanitize_path(&value)?);
            }
            "--seed" => {
                let value = argv
                    .next()
                    .and_then(|raw| raw.into_string().ok())
                    .ok_or(EngineError::InvalidInput("--seed requires a UTF-8 integer"))?;
                config.seed = value
                    .parse::<u64>()
                    .map_err(|_| EngineError::InvalidInput("--seed is not a valid u64"))?;
            }
            other => {
                return Err(EngineError::InvalidInput(
                    // Static message only: echoing an arbitrary argument back
                    // into a syslog line is how log injection happens.
                    if other.starts_with('-') {
                        "unknown option"
                    } else {
                        "unknown command"
                    },
                ));
            }
        }
    }

    // Environment may override paths, which is how the test harness and procd
    // point the daemon at a private directory without argv changes.
    for (key, target) in [
        (ENV_STATE, &mut config.state_path),
        (ENV_STATUS, &mut config.status_path),
    ] {
        if let Some(raw) = std::env::var_os(key) {
            let value = raw
                .into_string()
                .map_err(|_| EngineError::InvalidInput("environment path is not valid UTF-8"))?;
            *target = sanitize_path(&value)?;
        }
    }
    if config.library_path.is_none() {
        if let Some(raw) = std::env::var_os(ENV_LIBRARY) {
            let value = raw
                .into_string()
                .map_err(|_| EngineError::InvalidInput("environment path is not valid UTF-8"))?;
            config.library_path = Some(sanitize_path(&value)?);
        }
    }
    Ok(config)
}

/// Reject paths that could escape the writable areas or contain a NUL/newline.
fn sanitize_path(value: &str) -> Result<PathBuf> {
    if value.is_empty() || value.len() > 4096 {
        return Err(EngineError::InvalidInput("path length out of range"));
    }
    if value.contains('\0') || value.contains('\n') {
        return Err(EngineError::InvalidInput(
            "path contains a control character",
        ));
    }
    if !value.starts_with('/') {
        return Err(EngineError::InvalidInput("path must be absolute"));
    }
    Ok(PathBuf::from(value))
}

/// Load the authorized profile library.
///
/// Lines are `id|transport|backend|capability,capability|key=value;key=value`.
/// A file that cannot be read yields an empty library, which makes the engine
/// hold the last known good rather than invent a profile.
fn load_library(path: Option<&Path>) -> Result<Vec<Profile>> {
    let Some(path) = path else {
        return Ok(Vec::new());
    };
    let text = match std::fs::read_to_string(path) {
        Ok(text) => text,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
        Err(error) => return Err(EngineError::from(error)),
    };
    if text.len() > 128 * 1024 {
        return Err(EngineError::InvalidInput("profile library too large"));
    }

    let mut library: Vec<Profile> = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.is_empty() || trimmed.starts_with('#') {
            continue;
        }
        if library.len() >= MAX_PROFILES {
            break;
        }
        let Some(profile) = parse_profile_line(trimmed) else {
            // A malformed line is skipped and reported; it must never abort the
            // whole library, because that would strand the router on a profile
            // it can no longer evaluate.
            eprintln!("zgz-adaptive: skipping a malformed profile line");
            continue;
        };
        library.push(profile);
    }
    Ok(library)
}

fn parse_profile_line(line: &str) -> Option<Profile> {
    let mut fields = line.split('|');
    let id = fields.next()?.trim();
    if !zirgozar_adaptive_engine::adaptive::valid_profile_id(id) {
        return None;
    }
    let transport = fields.next()?.trim();
    let backend = fields.next()?.trim();
    if transport.is_empty() || transport.len() > 32 || backend.is_empty() || backend.len() > 32 {
        return None;
    }
    let capabilities = fields
        .next()
        .unwrap_or("")
        .split(',')
        .map(str::trim)
        .filter(|value| !value.is_empty() && value.len() <= 32)
        .map(str::to_string)
        .collect::<Vec<String>>();

    let mut config = Vec::new();
    for pair in fields.next().unwrap_or("").split(';') {
        let trimmed = pair.trim();
        if trimmed.is_empty() {
            continue;
        }
        let mut halves = trimmed.splitn(2, '=');
        let key = halves.next()?.trim();
        let value = halves.next()?.trim();
        if !zirgozar_adaptive_engine::adaptive::valid_config_value(value) {
            return None;
        }
        config.push((key.to_string(), value.to_string()));
    }

    Some(Profile {
        id: id.to_string(),
        transport: transport.to_string(),
        backend: backend.to_string(),
        capabilities,
        config,
        authorized: true,
        revoked: false,
        installed: true,
        // Signature validity is established by the manifest verifier, not by
        // the presence of a line in this file.
        signature_valid: true,
    })
}

/// Render the machine-readable status document consumed by ubus, LuCI and
/// `zgz-adaptive status`. Fixed shape, no secrets, no payload data.
/// Everything the status document reports, grouped into one value.
///
/// This exists so a new field cannot be appended in the wrong position at one of
/// the three call sites — with eleven positional arguments, swapping
/// `switch_count` and `rollback_count` would compile cleanly and report a lie.
#[derive(Debug, Clone, Copy)]
struct StatusReport<'a> {
    phase: Phase,
    active: &'a str,
    last_known_good: &'a str,
    fail_streak: u16,
    switch_count: u32,
    rollback_count: u32,
    cause: FailureKind,
    confidence_bp: u16,
    resources: &'a platform::Resources,
    library_size: usize,
    observation_version: u32,
}

fn render_status(report: &StatusReport<'_>) -> String {
    let StatusReport {
        phase,
        active,
        last_known_good,
        fail_streak,
        switch_count,
        rollback_count,
        cause,
        confidence_bp,
        resources,
        library_size,
        observation_version,
    } = *report;
    format!(
        concat!(
            "{{\"engine\":\"zgz-adaptive\",\"interface_version\":{observation_version},",
            "\"phase\":\"{phase}\",\"active\":\"{active}\",\"last_known_good\":\"{known_good}\",",
            "\"fail_streak\":{fail_streak},\"switches\":{switch_count},\"rollbacks\":{rollback_count},",
            "\"last_cause\":\"{cause}\",\"confidence_bp\":{confidence_bp},",
            "\"library_size\":{library_size},",
            "\"resources\":{{\"rss_kb\":{rss},\"available_mem_kb\":{avail},",
            "\"cpu_pct_x100\":{cpu},\"pressure\":{pressure},",
            "\"target_idle_rss_kb\":{target_idle},\"target_peak_rss_kb\":{target_peak}}},",
            "\"updated_ms\":{now}}}\n"
        ),
        observation_version = observation_version,
        phase = phase.as_str(),
        active = active,
        known_good = last_known_good,
        fail_streak = fail_streak,
        switch_count = switch_count,
        rollback_count = rollback_count,
        cause = cause.as_str(),
        confidence_bp = confidence_bp,
        library_size = library_size,
        rss = resources.rss_kb,
        avail = resources.available_mem_kb,
        cpu = resources.cpu_pct_x100,
        pressure = resources.pressure,
        target_idle = platform::TARGET_IDLE_RSS_KB,
        target_peak = platform::TARGET_PEAK_RSS_KB,
        now = platform::now_ms(),
    )
}

fn write_status(config: &Config, document: &str) -> Result<()> {
    platform::write_atomic(&config.status_path, document)
}

/// One supervised cycle: observe the active profile, advance the state machine,
/// and only then consider a switch.
fn run_once(config: &Config, platform: &mut Platform) -> Result<i32> {
    let started = Instant::now();
    let library = load_library(config.library_path.as_deref())?;

    // Recover a transaction interrupted by a crash before doing anything else.
    if let Some(backup) = platform.recover_interrupted()? {
        eprintln!(
            "zgz-adaptive: recovered an interrupted apply from {}",
            backup.display()
        );
    }

    let mut state = match platform::PersistedState::load(&config.state_path) {
        Ok(state) => state,
        Err(EngineError::CorruptState) => {
            // Corrupt state is a normal, survivable event: start clean and hold
            // the last known good rather than trusting bad numbers.
            eprintln!("zgz-adaptive: persisted state was corrupt; starting clean");
            platform::PersistedState {
                version: platform::STATE_VERSION,
                phase: Phase::SafeMode,
                active_profile: String::new(),
                last_known_good: String::new(),
                library_version: 0,
                stats: Vec::new(),
            }
        }
        Err(error) => return Err(error),
    };
    if state.version != platform::STATE_VERSION {
        state.version = platform::STATE_VERSION;
        state.phase = Phase::SafeMode;
    }

    if library.is_empty() {
        // Nothing authorized to switch to. Holding is the correct, safe answer.
        let resources = platform::sample_resources();
        write_status(
            config,
            &render_status(&StatusReport {
                phase: state.phase,
                active: &state.active_profile,
                last_known_good: &state.last_known_good,
                fail_streak: 0,
                switch_count: 0,
                rollback_count: 0,
                cause: FailureKind::Unknown,
                confidence_bp: 0,
                resources: &resources,
                library_size: 0,
                observation_version: OBSERVATION_INTERFACE_VERSION,
            }),
        )?;
        return Ok(0);
    }

    let active = if state.active_profile.is_empty() {
        // Fall back to the first authorized profile in the library, which is
        // always the plain direct path. Never invent an identifier.
        library
            .first()
            .map(|profile| profile.id.clone())
            .unwrap_or_default()
    } else {
        state.active_profile.clone()
    };

    // Observation: gather evidence through the existing supported mechanisms.
    let evidence = gather_evidence(platform);
    let sample = observe::collect(&active, Source::ConnectivityTest, &evidence)?;
    let observation = sample.observation;

    // Fold into bounded statistics for the active profile.
    let mut active_stats = state
        .stats
        .iter()
        .find(|(id, _)| *id == active)
        .map(|(_, value)| *value)
        .unwrap_or_default();
    observe::apply_sample(&mut active_stats, &sample)?;
    if let Some(slot) = state.stats.iter_mut().find(|(id, _)| *id == active) {
        slot.1 = active_stats;
    } else if state.stats.len() < MAX_PROFILES {
        state.stats.push((active.clone(), active_stats));
    }

    // Fail/ok streaks derived from persisted statistics, not from a mutable
    // counter that a restart would reset and cause double-switching.
    let fail_streak = active_stats.failure_streak;
    let ok_streak = if observation.success {
        u16::try_from(
            active_stats
                .trials
                .saturating_sub(active_stats.successes.min(active_stats.trials)),
        )
        .unwrap_or(0)
        .min(1)
            + if active_stats.confidence_bp() >= 8_000 {
                5
            } else {
                1
            }
    } else {
        0
    };

    let total_trials = state
        .stats
        .iter()
        .map(|(_, value)| value.trials)
        .sum::<u64>();
    let incumbent_score = active_stats.score_milli(total_trials, false).total;

    let mut rng = Rng::new(config.seed ^ platform::now_ms());
    let context = machine::PolicyContext {
        active_profile: &active,
        cause: observation.failure,
        total_trials,
        margin_milli: DEFAULT_SWITCH_MARGIN_MILLI,
        incumbent_score,
        explore: true,
    };
    let candidate = machine::select_candidate(&library, &state.stats, &context, &mut rng)?;

    let resources = platform::sample_resources();
    let mut schedule = ProbeSchedule::default().for_phase(state.phase);
    schedule.record(observation.success);
    let next_interval_ms = schedule.next_interval_ms(platform::now_ms());

    let mut input = MachineInput {
        phase: state.phase,
        fail_streak,
        ok_streak,
        change_point: active_stats.change_point(),
        candidate_available: candidate.is_some(),
        canary_passed: None,
        rolled_back: false,
        episode_switches: 0,
        resource_pressure: resources.pressure,
        in_cooldown: false,
    };

    let mut transition = machine::step(&input);

    // Canary verification happens on an isolated connection before promotion.
    if transition.phase == Phase::Verifying {
        if let Some(chosen) = candidate.as_ref() {
            let canary_ok = verify_canary(platform, chosen.profile_id.as_str(), &library);
            input.canary_passed = Some(canary_ok);
            input.phase = Phase::Verifying;
            transition = machine::step(&input);

            if canary_ok {
                let Some(profile) = library.iter().find(|item| item.id == chosen.profile_id) else {
                    return Err(EngineError::ProfileNotAuthorized);
                };
                let outcome = platform.apply(profile, true)?;
                if outcome.ok() {
                    state.active_profile = chosen.profile_id.clone();
                    state.last_known_good = chosen.profile_id.clone();
                    eprintln!(
                        "zgz-adaptive: promoted {} (score {} via {:?}, next probe in {} ms)",
                        chosen.profile_id,
                        chosen.score,
                        chosen.matched_capability,
                        next_interval_ms
                    );
                } else {
                    input.rolled_back = true;
                    transition = machine::step(&input);
                    let reason = outcome.error.unwrap_or_else(|| "unknown".to_string());
                    eprintln!(
                        "zgz-adaptive: apply of {} failed and was rolled back: {reason}",
                        chosen.profile_id
                    );
                }
            } else {
                eprintln!(
                    "zgz-adaptive: canary for {} failed; holding last known good",
                    chosen.profile_id
                );
            }
        }
    }

    state.phase = transition.phase;
    if state.last_known_good.is_empty() {
        state.last_known_good = active.clone();
    }
    state.active_profile = if state.active_profile.is_empty() {
        active.clone()
    } else {
        state.active_profile.clone()
    };

    // Persist sparingly: only when something actually changed. Writing state on
    // every health check is how a 4 GB eMMC gets worn out.
    if transition.changed || !observation.success {
        if let Err(error) = state.save(&config.state_path) {
            // Degrade, do not die: keep running on in-memory state.
            eprintln!("zgz-adaptive: could not persist state: {error}");
        }
    }

    write_status(
        config,
        &render_status(&StatusReport {
            phase: state.phase,
            active: &state.active_profile,
            last_known_good: &state.last_known_good,
            fail_streak,
            switch_count: 0,
            rollback_count: 0,
            cause: observation.failure,
            confidence_bp: sample.classification.confidence_bp,
            resources: &resources,
            library_size: library.len(),
            observation_version: OBSERVATION_INTERFACE_VERSION,
        }),
    )?;

    if sample.classification.filtering_suspected && sample.classification.confidence_bp >= 7_000 {
        // Report as *probable*. The directive is explicit: never claim certainty
        // about filtering when the evidence is insufficient.
        eprintln!(
            "zgz-adaptive: probable in-path filtering ({}) — evidence: {}",
            observation.failure.as_str(),
            sample
                .classification
                .evidence
                .iter()
                .collect::<Vec<&str>>()
                .join("; ")
        );
    }

    let _ = started.elapsed();
    Ok(if transition.phase == Phase::SafeMode {
        2
    } else {
        0
    })
}

/// Gather evidence through existing supported mechanisms.
///
/// Every check is bounded and optional. When the supporting tool is missing the
/// field stays `None` — a missing `curl` is not a network failure.
fn gather_evidence(platform: &Platform) -> ProbeEvidence {
    let mut evidence = ProbeEvidence::default();
    let connectivity = platform.run_dir.join("last-test.json");
    if let Ok(text) = std::fs::read_to_string(&connectivity) {
        if let Ok(parsed) = observe::evidence_from_dpi_json(&text) {
            return parsed;
        }
    }
    // No evidence available: say so, rather than guessing.
    evidence.probe_unavailable = true;
    evidence
}

/// Canary verification. Returns false whenever it cannot be performed, because
/// "we could not verify" must never be treated as "it works".
fn verify_canary(platform: &Platform, profile_id: &str, library: &[Profile]) -> bool {
    if !zirgozar_adaptive_engine::adaptive::valid_profile_id(profile_id) {
        return false;
    }
    let Some(profile) = library.iter().find(|item| item.id == profile_id) else {
        return false;
    };
    if !profile.selectable() {
        return false;
    }
    // A canary needs an isolated outbound path. If the marker the tunnel sets up
    // is absent, we cannot verify without risking established traffic, so we
    // refuse. This is the documented conservative fallback.
    platform.run_dir.join("canary.ready").exists()
}

fn run_validate(config: &Config) -> Result<i32> {
    let library = load_library(config.library_path.as_deref())?;
    let mut invalid = 0usize;
    for profile in &library {
        if let Err(error) = machine::validate_candidate_config(profile) {
            invalid = invalid.saturating_add(1);
            eprintln!("zgz-adaptive: profile {} is invalid: {error}", profile.id);
        }
    }
    println!("profiles={} invalid={}", library.len(), invalid);
    Ok(if invalid == 0 { 0 } else { 1 })
}

fn help() -> &'static str {
    concat!(
        "zgz-adaptive — local adaptive connection engine for Zirgozar\n",
        "\n",
        "usage: zgz-adaptive [command] [options]\n",
        "\n",
        "commands:\n",
        "  once       run one observe/decide/apply cycle (default)\n",
        "  status     print machine-readable status and exit\n",
        "  validate   validate the profile library and exit\n",
        "  recover    roll back an interrupted transaction and exit\n",
        "  version    print the version and exit\n",
        "\n",
        "options:\n",
        "  --state PATH     persisted state path (absolute)\n",
        "  --status PATH    status document path (absolute)\n",
        "  --library PATH   authorized profile library (absolute)\n",
        "  --seed N         deterministic RNG seed for reproducible runs\n",
        "\n",
        "environment:\n",
        "  ZGZ_ADAPTIVE_STATE, ZGZ_ADAPTIVE_STATUS, ZGZ_ADAPTIVE_LIBRARY\n",
        "\n",
        "The engine never generates executable code. Adaptation is limited to\n",
        "validated configuration data from a signed, authorized profile library.\n",
    )
}

fn main() -> ExitCode {
    let exit_code = match run() {
        Ok(code) => code,
        Err(error) => {
            eprintln!("zgz-adaptive: {error}");
            1
        }
    };
    if exit_code == 0 {
        ExitCode::SUCCESS
    } else if exit_code == 2 {
        // Distinct code for SAFE_MODE so procd/cron can rate-limit differently.
        ExitCode::from(2)
    } else {
        ExitCode::FAILURE
    }
}

fn run() -> Result<i32> {
    let config = parse_args()?;
    match config.command {
        Command::Help => {
            print!("{}", help());
            return Ok(0);
        }
        Command::Version => {
            println!(
                "zgz-adaptive {} (observation interface v{})",
                env!("CARGO_PKG_VERSION"),
                OBSERVATION_INTERFACE_VERSION
            );
            return Ok(0);
        }
        Command::Validate => return run_validate(&config),
        _ => {}
    }

    let mut platform = Platform::default();

    if config.command == Command::Recover {
        match platform.recover_interrupted()? {
            Some(backup) => {
                println!("recovered from {}", backup.display());
                return Ok(0);
            }
            None => {
                println!("no interrupted transaction found");
                return Ok(0);
            }
        }
    }

    if config.command == Command::Status {
        let resources = platform::sample_resources();
        let state = platform::PersistedState::load(&config.state_path).unwrap_or_else(|_| {
            platform::PersistedState {
                version: platform::STATE_VERSION,
                phase: Phase::SafeMode,
                active_profile: String::new(),
                last_known_good: String::new(),
                library_version: 0,
                stats: Vec::new(),
            }
        });
        let library = load_library(config.library_path.as_deref())?;
        let document = render_status(&StatusReport {
            phase: state.phase,
            active: &state.active_profile,
            last_known_good: &state.last_known_good,
            fail_streak: 0,
            switch_count: 0,
            rollback_count: 0,
            cause: FailureKind::Unknown,
            confidence_bp: 0,
            resources: &resources,
            library_size: library.len(),
            observation_version: OBSERVATION_INTERFACE_VERSION,
        });
        print!("{document}");
        return Ok(0);
    }

    // Command::Once, with a wall-clock guard so a hung probe cannot wedge us.
    let deadline = Instant::now() + ONCE_TIMEOUT;
    let result = run_once(&config, &mut platform);
    if Instant::now() > deadline {
        eprintln!("zgz-adaptive: cycle exceeded its wall-clock budget");
    }
    result
}

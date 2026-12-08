use std::env;
use std::error::Error;
use std::ffi::OsString;
use std::io::{self, Read, Write};
use std::net::SocketAddrV4;
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::sync::atomic::{AtomicBool, Ordering};
use std::thread;
use std::time::{Duration, Instant};

use zirgozar_adaptive_engine::applier::SystemPlatform;
use zirgozar_adaptive_engine::collector::NetProber;
use zirgozar_adaptive_engine::profiles;
use zirgozar_adaptive_engine::resource;
use zirgozar_adaptive_engine::store::{load_state, save_state, write_text_atomic, StateLock};
use zirgozar_adaptive_engine::supervisor::{parse_v4_list, Settings, Supervisor};
use zirgozar_adaptive_engine::{
    validate_profile_id, EngineState, FailureKind, Observation, DEFAULT_SWITCH_MARGIN_MILLI,
};

const DEFAULT_STATE: &str = "/var/run/zirgozar/adaptive.state";
const DEFAULT_STATUS: &str = "/var/run/zirgozar/adaptive.status.json";
const MAX_ALLOWED_BYTES: usize = zirgozar_adaptive_engine::MAX_PROFILES * 49;
const LIBRARY_RELOAD_SECONDS: u64 = 1800;

static STOP: AtomicBool = AtomicBool::new(false);

fn main() -> ExitCode {
    match collect_args(env::args_os()).and_then(run) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            let _ = writeln!(io::stderr().lock(), "zgz-adaptive: {error}");
            ExitCode::FAILURE
        }
    }
}

/// Bound argument materialization and reject non-UTF-8 without panicking
/// (`env::args()` would abort the process on invalid Unicode).
fn collect_args(args: impl Iterator<Item = OsString>) -> Result<Vec<String>, Box<dyn Error>> {
    // The ninth item is enough to make every command invalid.
    args.skip(1)
        .take(8)
        .map(|arg| {
            arg.into_string()
                .map_err(|_| "arguments must be valid UTF-8".into())
        })
        .collect()
}

/// Read an environment variable; malformed Unicode is an error, not a panic.
fn env_str(key: &str) -> Result<Option<String>, String> {
    match env::var_os(key) {
        None => Ok(None),
        Some(value) => value
            .into_string()
            .map(Some)
            .map_err(|_| format!("{key} is not valid UTF-8")),
    }
}

fn env_path(key: &str, default: &str) -> Result<PathBuf, Box<dyn Error>> {
    let value = env_str(key)?.unwrap_or_else(|| default.to_owned());
    if value.len() > 4096 || value.is_empty() {
        return Err(format!("{key} must be a non-empty path of at most 4096 bytes").into());
    }
    Ok(PathBuf::from(value))
}

fn run(args: Vec<String>) -> Result<(), Box<dyn Error>> {
    let state_path = env_path("ZGZ_ADAPTIVE_STATE", DEFAULT_STATE)?;
    match args.first().map(String::as_str) {
        Some("observe") if args.len() == 6 => {
            let profile = &args[1];
            let allowed = allowed_profiles()?;
            validate_authorized(profile, &allowed)?;
            let success = match args[2].as_str() {
                "success" => true,
                "failure" => false,
                _ => return Err("outcome must be success or failure".into()),
            };
            let latency_ms = parse_u32(&args[3], "latency_ms")?;
            let loss = parse_u16(&args[4], "loss_basis_points")?;
            if loss > 10_000 {
                return Err("loss_basis_points must be between 0 and 10000".into());
            }
            let failure = FailureKind::parse(&args[5]).ok_or("invalid failure kind")?;
            if success && failure != FailureKind::None {
                return Err("a successful observation must use failure kind none".into());
            }
            if !success && failure == FailureKind::None {
                return Err("a failed observation requires a failure kind".into());
            }
            let sample = Observation {
                success,
                latency_ms,
                loss_basis_points: loss,
                failure,
            };
            sample.validate()?;
            let _state_lock = StateLock::acquire(&state_path)?;
            let mut state = load_state(&state_path)?;
            state.observe(profile, &sample)?;
            save_state(&state_path, &state)?;
            writeln!(io::stdout().lock(), "observed\t{profile}")?;
        }
        Some("recommend") if args.len() == 2 || args.len() == 3 => {
            let allowed = allowed_profiles()?;
            let current = if args[1] == "-" {
                None
            } else {
                validate_authorized(&args[1], &allowed)?;
                Some(args[1].as_str())
            };
            let margin = if args.len() == 3 {
                parse_i64(&args[2], "switch_margin_milli")?
            } else {
                DEFAULT_SWITCH_MARGIN_MILLI
            };
            if margin < 0 {
                return Err("switch margin cannot be negative".into());
            }
            let mut state = load_state(&state_path)?;
            state.retain_allowed(&allowed);
            match state.recommend(current, margin) {
                Some(profile) => writeln!(io::stdout().lock(), "recommendation\t{profile}")?,
                None => writeln!(io::stdout().lock(), "recommendation\tnone")?,
            }
        }
        Some("explain") if args.len() == 2 || args.len() == 3 => {
            let allowed = allowed_profiles()?;
            let current = if args[1] == "-" {
                None
            } else {
                validate_authorized(&args[1], &allowed)?;
                Some(args[1].as_str())
            };
            let margin = if args.len() == 3 {
                parse_i64(&args[2], "switch_margin_milli")?
            } else {
                DEFAULT_SWITCH_MARGIN_MILLI
            };
            if margin < 0 {
                return Err("switch margin cannot be negative".into());
            }
            let mut state = load_state(&state_path)?;
            state.retain_allowed(&allowed);
            writeln!(
                io::stdout().lock(),
                "profile\ttrials\tsuccesses\tlatency_ewma_ms\tloss_basis_points\tfailure_streak\tpromotable\tscore_milli\tverdict"
            )?;
            for row in state.explain(current, margin) {
                writeln!(
                    io::stdout().lock(),
                    "{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}\t{}",
                    row.profile,
                    row.trials,
                    row.successes,
                    row.latency_ewma_ms,
                    row.loss_ewma_basis_points,
                    row.failure_streak,
                    row.promotable,
                    row.score_milli,
                    row.verdict
                )?;
            }
        }
        Some("status") if args.len() == 1 => {
            let allowed = allowed_profiles()?;
            let mut state = load_state(&state_path)?;
            state.retain_allowed(&allowed);
            io::stdout().lock().write_all(state.encode().as_bytes())?;
        }
        Some("status-json") if args.len() == 1 => status_json()?,
        Some("version") if args.len() == 1 => {
            writeln!(
                io::stdout().lock(),
                "zgz-adaptive {}",
                env!("CARGO_PKG_VERSION")
            )?;
        }
        Some("run") if args.len() == 1 => run_daemon(&state_path)?,
        Some("library") if args.len() >= 2 => library_command(&args[1..])?,
        _ => {
            return Err(
                "usage: zgz-adaptive observe|recommend|explain|status|status-json|run|library|version; see README for syntax"
                    .into(),
            );
        }
    }
    Ok(())
}

fn allowed_profiles() -> Result<Vec<String>, Box<dyn Error>> {
    let configured = env_str("ZGZ_ADAPTIVE_ALLOWED")?
        .ok_or("ZGZ_ADAPTIVE_ALLOWED must list installed, authorized profile IDs")?;
    if configured.len() > MAX_ALLOWED_BYTES {
        return Err("authorized profile list exceeds its size limit".into());
    }
    let mut profiles = Vec::new();
    for profile in configured.split(',').map(str::trim) {
        validate_profile_id(profile)?;
        if !profiles.iter().any(|existing| existing == profile) {
            if profiles.len() >= zirgozar_adaptive_engine::MAX_PROFILES {
                return Err("authorized profile count exceeds configured limit".into());
            }
            profiles.push(profile.to_owned());
        }
    }
    if profiles.is_empty() {
        return Err("no authorized profiles were configured".into());
    }
    Ok(profiles)
}

fn validate_authorized(profile: &str, allowed: &[String]) -> Result<(), Box<dyn Error>> {
    validate_profile_id(profile)?;
    if allowed.iter().any(|candidate| candidate == profile) {
        Ok(())
    } else {
        Err("profile is not in the explicit allowlist".into())
    }
}

fn parse_u32(value: &str, name: &str) -> Result<u32, Box<dyn Error>> {
    value
        .parse::<u32>()
        .map_err(|_| format!("{name} must be an unsigned 32-bit integer").into())
}

fn parse_u16(value: &str, name: &str) -> Result<u16, Box<dyn Error>> {
    value
        .parse::<u16>()
        .map_err(|_| format!("{name} must be an unsigned 16-bit integer").into())
}

fn parse_i64(value: &str, name: &str) -> Result<i64, Box<dyn Error>> {
    value
        .parse::<i64>()
        .map_err(|_| format!("{name} must be a signed 64-bit integer").into())
}

// ----------------------------------------------------------------- status

fn status_json() -> Result<(), Box<dyn Error>> {
    let path = env_path("ZGZ_ADAPTIVE_STATUS", DEFAULT_STATUS)?;
    let mut text = String::new();
    match std::fs::File::open(&path) {
        Ok(file) => {
            file.take(16 * 1024).read_to_string(&mut text)?;
        }
        Err(error) if error.kind() == io::ErrorKind::NotFound => {
            text.push_str("{\"schema\":1,\"mode\":\"STOPPED\"}");
        }
        Err(error) => return Err(error.into()),
    }
    writeln!(io::stdout().lock(), "{}", text.trim_end())?;
    Ok(())
}

// ---------------------------------------------------------------- library

fn pinned_keys() -> Result<Vec<profiles::PinnedKey>, Box<dyn Error>> {
    let path = env_path("ZGZ_ADAPTIVE_KEYS", "/etc/zirgozar/adaptive-keys")?;
    let text = std::fs::read_to_string(&path)
        .map_err(|e| format!("cannot read pinned keys {}: {e}", path.display()))?;
    Ok(profiles::parse_keys(&text)?)
}

fn read_limited(path: &str, limit: u64) -> Result<Vec<u8>, Box<dyn Error>> {
    let mut buf = Vec::new();
    std::fs::File::open(path)?
        .take(limit + 1)
        .read_to_end(&mut buf)?;
    if buf.len() as u64 > limit {
        return Err("input exceeds its size limit".into());
    }
    Ok(buf)
}

fn library_command(args: &[String]) -> Result<(), Box<dyn Error>> {
    let dir = env_path("ZGZ_ADAPTIVE_LIBDIR", "/etc/zirgozar/profiles")?;
    match (args[0].as_str(), args.len()) {
        ("verify", 3) | ("install", 3) => {
            let manifest = read_limited(&args[1], profiles::MAX_MANIFEST_BYTES as u64)?;
            let signature = String::from_utf8(read_limited(&args[2], 256)?)
                .map_err(|_| "signature is not UTF-8")?;
            let keys = pinned_keys()?;
            let library = if args[0] == "verify" {
                profiles::verify(
                    &manifest,
                    &signature,
                    &keys,
                    profiles::current_floor(&dir),
                    true,
                )?
            } else {
                profiles::install(&dir, &manifest, &signature, &keys)?
            };
            writeln!(
                io::stdout().lock(),
                "{}\tversion={}\tkey={}\tpresets={}\trevoked={}",
                if args[0] == "verify" {
                    "verified"
                } else {
                    "installed"
                },
                library.version,
                library.key_id,
                library.presets.len(),
                library.revoke.len()
            )?;
        }
        ("show", 1) => match profiles::load_installed(&dir, &pinned_keys()?)? {
            Some(l) => writeln!(
                io::stdout().lock(),
                "version={}\tkey={}\tallow={}\trevoke={}\tpresets={}",
                l.version,
                l.key_id,
                l.allow.join(","),
                l.revoke.join(","),
                l.presets
                    .iter()
                    .map(|p| p.id.as_str())
                    .collect::<Vec<_>>()
                    .join(",")
            )?,
            None => writeln!(io::stdout().lock(), "none")?,
        },
        _ => {
            return Err(
                "usage: library verify|install <manifest> <signature> | library show".into(),
            )
        }
    }
    Ok(())
}

// ----------------------------------------------------------------- daemon

extern "C" fn on_signal(_signal: std::ffi::c_int) {
    STOP.store(true, Ordering::SeqCst);
}

#[cfg(target_os = "linux")]
unsafe extern "C" {
    fn signal(signum: std::ffi::c_int, handler: extern "C" fn(std::ffi::c_int)) -> usize;
}

fn install_signal_handlers() {
    #[cfg(target_os = "linux")]
    unsafe {
        // SIGINT = 2, SIGTERM = 15. The handler only stores an atomic flag.
        signal(2, on_signal);
        signal(15, on_signal);
    }
}

fn seed() -> u64 {
    let mut bytes = [0_u8; 8];
    if std::fs::File::open("/dev/urandom")
        .and_then(|mut f| f.read_exact(&mut bytes))
        .is_ok()
    {
        return u64::from_le_bytes(bytes);
    }
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map_or(0x5eed, |d| d.as_nanos() as u64)
}

fn optional_v4(key: &str) -> Result<Option<SocketAddrV4>, Box<dyn Error>> {
    match env_str(key)? {
        Some(v) if !v.trim().is_empty() => Ok(parse_v4_list(&v, 1)?.into_iter().next()),
        _ => Ok(None),
    }
}

fn load_state_or_empty(path: &Path) -> EngineState {
    match load_state(path) {
        Ok(state) => state,
        Err(error) => {
            // Corrupted or unsafe persistent state is never trusted to train on.
            let _ = writeln!(
                io::stderr().lock(),
                "zgz-adaptive: ignoring state {}: {error}",
                path.display()
            );
            EngineState::default()
        }
    }
}

fn sleep_interruptibly(seconds: u64) {
    let deadline = Instant::now() + Duration::from_secs(seconds);
    while !STOP.load(Ordering::SeqCst) && Instant::now() < deadline {
        thread::sleep(Supervisor::<SystemPlatform>::sleep_slice());
    }
}

fn run_daemon(_cli_state: &Path) -> Result<(), Box<dyn Error>> {
    let settings = Settings::from_lookup(&env_str)?;
    let run_dir = settings
        .status_path
        .parent()
        .ok_or("status path has no parent directory")?
        .to_path_buf();
    // Exactly one instance: the kernel drops the lock if we are killed.
    let _single =
        StateLock::acquire_in(&run_dir, ".adaptive-run.flock", Duration::ZERO).map_err(|e| {
            format!("another zgz-adaptive instance is running or the run directory is unsafe: {e}")
        })?;

    let socks = optional_v4("ZGZ_ADAPTIVE_SOCKS")?;
    let targets = parse_v4_list(&env_str("ZGZ_ADAPTIVE_TARGETS")?.unwrap_or_default(), 4)?;
    let dns = match (
        optional_v4("ZGZ_ADAPTIVE_DNS")?,
        env_str("ZGZ_ADAPTIVE_DNS_NAME")?,
    ) {
        (Some(server), Some(name)) if !name.is_empty() => Some((server, name)),
        _ => None,
    };
    let mut prober = NetProber::new(socks, targets, dns);
    let platform = SystemPlatform {
        uci: env_path("ZGZ_ADAPTIVE_UCI", "uci")?,
        initd: env_path("ZGZ_ADAPTIVE_INITD", "/etc/init.d/zirgozar")?,
        journal: run_dir.join("adaptive.node.journal"),
        restart_deadline: Duration::from_secs(180),
    };
    let ram_state = settings.ram_state.clone();
    let flash_state = settings.flash_state.clone();
    let status_path = settings.status_path.clone();
    let keys_present = env_path("ZGZ_ADAPTIVE_KEYS", "/etc/zirgozar/adaptive-keys")?.exists();
    let lib_dir = env_path("ZGZ_ADAPTIVE_LIBDIR", "/etc/zirgozar/profiles")?;

    // Reboot recovery: prefer the RAM copy, fall back to the flash copy.
    let state = if ram_state.exists() {
        load_state_or_empty(&ram_state)
    } else if let Some(flash) = flash_state.as_ref().filter(|p| p.exists()) {
        load_state_or_empty(flash)
    } else {
        EngineState::default()
    };
    let mut supervisor = Supervisor::new(settings, platform, state, seed());
    install_signal_handlers();
    let started = Instant::now();
    supervisor.recover_interrupted(0);
    let mut last_library: Option<u64> = None;

    while !STOP.load(Ordering::SeqCst) {
        let now = started.elapsed().as_secs();
        if keys_present
            && last_library.is_none_or(|t| now.saturating_sub(t) >= LIBRARY_RELOAD_SECONDS)
        {
            last_library = Some(now);
            match pinned_keys().and_then(|keys| Ok(profiles::load_installed(&lib_dir, &keys)?)) {
                Ok(Some(library)) => {
                    supervisor.set_library_broken(false);
                    supervisor.set_library(Some(library));
                }
                Ok(None) => supervisor.set_library_broken(false),
                // A configured library that fails verification is fail-closed:
                // keep the last verified one in memory and stop switching until
                // a valid library is installed, rather than silently dropping
                // its revocations after an interrupted or torn install.
                Err(error) => {
                    supervisor.set_library_broken(true);
                    supervisor
                        .events
                        .push(now, "library_invalid", &error.to_string());
                }
            }
        }
        let (pressure, _) = resource::sample();
        let delay = supervisor.tick(&mut prober, now, pressure);
        if let Err(error) = write_text_atomic(&status_path, &supervisor.status_json(now)) {
            let _ = writeln!(
                io::stderr().lock(),
                "zgz-adaptive: status not written: {error}"
            );
        }
        if supervisor.is_dirty() {
            if let Ok(_lock) = StateLock::acquire(&ram_state) {
                let _ = save_state(&ram_state, &supervisor.state);
            }
            if supervisor.flash_due(now, pressure) {
                if let Some(flash) = &flash_state {
                    match save_state(flash, &supervisor.state) {
                        Ok(()) => supervisor.mark_flash_written(now),
                        Err(error) => {
                            supervisor
                                .events
                                .push(now, "persist_failed", &error.to_string())
                        }
                    }
                }
            }
        }
        sleep_interruptibly(delay);
    }

    // Clean shutdown: one last batched flash write, then a STOPPED marker.
    if let (true, Some(flash)) = (supervisor.is_dirty(), flash_state.as_ref()) {
        let _ = save_state(flash, &supervisor.state);
    }
    let _ = write_text_atomic(&status_path, "{\"schema\":1,\"mode\":\"STOPPED\"}");
    Ok(())
}

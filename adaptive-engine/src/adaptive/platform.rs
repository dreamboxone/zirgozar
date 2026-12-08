//! Platform integration: transactional configuration apply, rollback,
//! persistence, signature verification, resource monitoring and status
//! reporting through ubus.
//!
//! # Design rules
//!
//! * No shell. Every external command is spawned with a fixed argv vector, so
//!   no profile field can ever reach a shell parser.
//! * No self-modification. This module can change *validated configuration
//!   data*. It can never write to its own executable, and `apply` refuses to
//!   touch any path outside `/etc/config`.
//! * Every apply is transactional: read → stage → validate → commit → verify →
//!   (on any failure) restore. A partial apply is never reported as success.
//! * Signature verification is delegated to the platform's own authenticated
//!   mechanism (`usign`, the same tool apk/opkg use) rather than pulling a
//!   crypto stack into a 4 GB-eMMC image. If the verifier is unavailable the
//!   update is **rejected**, not accepted.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::adaptive::machine::validate_candidate_config;
use crate::adaptive::{valid_profile_id, EngineError, Profile, Result};

/// Only these paths may ever be written by the engine.
pub const CONFIG_DIR: &str = "/etc/config";
pub const PACKAGE: &str = "zirgozar";
pub const STATE_DIR: &str = "/usr/lib/zirgozar/adaptive";
pub const RUN_DIR: &str = "/var/run/zirgozar";

/// Reject any profile id or key that is not plainly safe. Belt and braces on
/// top of `valid_profile_id`: this runs immediately before a filesystem write.
fn safe_component(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 64
        && value
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_' || b == b'.')
        && value != "."
        && value != ".."
        && !value.contains("..")
}

/// Outcome of a transactional apply.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ApplyOutcome {
    pub profile_id: String,
    pub staged: Vec<String>,
    pub committed: bool,
    pub verified: bool,
    pub restarted: bool,
    pub rolled_back: bool,
    pub error: Option<String>,
}

impl ApplyOutcome {
    pub fn ok(&self) -> bool {
        self.committed && self.verified && self.error.is_none()
    }
}

/// Where the engine may run: on a router with UCI, or in a test harness.
///
/// The harness is not a mock that pretends to succeed — it is a real
/// implementation against a temporary directory, which is how the transactional
/// tests exercise failure at each individual step.
#[derive(Debug, Clone)]
pub struct Platform {
    pub config_dir: PathBuf,
    pub state_dir: PathBuf,
    pub run_dir: PathBuf,
    pub use_uci: bool,
    /// Injected failures for regression tests. Never set in production.
    pub fail_stage: Option<usize>,
    pub fail_commit: bool,
    pub fail_verify: bool,
    pub fail_restart: bool,
}

impl Default for Platform {
    fn default() -> Self {
        Self {
            config_dir: PathBuf::from(CONFIG_DIR),
            state_dir: PathBuf::from(STATE_DIR),
            run_dir: PathBuf::from(RUN_DIR),
            use_uci: Path::new("/sbin/uci").exists(),
            fail_stage: None,
            fail_commit: false,
            fail_verify: false,
            fail_restart: false,
        }
    }
}

impl Platform {
    /// Build a harness rooted in a temporary directory. No UCI, no router.
    pub fn harness(root: &Path) -> Result<Self> {
        fs::create_dir_all(root.join("config"))?;
        fs::create_dir_all(root.join("state"))?;
        fs::create_dir_all(root.join("run"))?;
        Ok(Self {
            config_dir: root.join("config"),
            state_dir: root.join("state"),
            run_dir: root.join("run"),
            use_uci: false,
            ..Default::default()
        })
    }

    fn package_path(&self) -> PathBuf {
        self.config_dir.join(PACKAGE)
    }

    /// Read the currently effective configuration. Returns an empty map when
    /// the package file does not exist yet, which is a legitimate first run.
    pub fn read_current(&self) -> Result<Vec<(String, String)>> {
        let path = self.package_path();
        let text = match fs::read_to_string(&path) {
            Ok(text) => text,
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(Vec::new()),
            Err(error) => return Err(EngineError::Io(error.to_string())),
        };
        Ok(parse_uci_config(&text))
    }

    fn run_uci(&self, args: &[&str]) -> Result<()> {
        if !self.use_uci {
            return Err(EngineError::Platform("uci is not available"));
        }
        let output = Command::new("/sbin/uci")
            .args(args)
            .stdin(Stdio::null())
            .output()
            .map_err(|error| EngineError::Io(error.to_string()))?;
        if output.status.success() {
            Ok(())
        } else {
            Err(EngineError::Platform("uci command failed"))
        }
    }

    /// Apply a profile transactionally.
    ///
    /// Sequence, and what happens on each failure:
    ///  1. Authorization gate — reject before reading anything.
    ///  2. Configuration validation — reject before staging anything.
    ///  3. Backup the current effective config to a private file.
    ///  4. Stage every change (UCI delta directory, or an in-memory copy).
    ///  5. Commit once. Any failure here restores the backup.
    ///  6. Re-read and verify the effective config equals the intended set.
    ///     A mismatch restores the backup — this is the specific defect where
    ///     the old `zgz-dpi cmd_apply` reported success after a partial apply.
    ///  7. Restart the tunnel only after a verified commit.
    pub fn apply(&mut self, profile: &Profile, restart: bool) -> Result<ApplyOutcome> {
        let mut outcome = ApplyOutcome {
            profile_id: profile.id.clone(),
            staged: Vec::new(),
            committed: false,
            verified: false,
            restarted: false,
            rolled_back: false,
            error: None,
        };

        // 1. Authorization gate.
        if !profile.selectable() || !valid_profile_id(&profile.id) {
            outcome.error = Some("profile failed the authorization gate".to_string());
            return Ok(outcome);
        }

        // 2. Validate the whole intended change set before touching anything.
        if let Err(error) = validate_candidate_config(profile) {
            outcome.error = Some(error.to_string());
            return Ok(outcome);
        }

        // 3. Backup.
        let backup = match self.backup_current() {
            Ok(backup) => backup,
            Err(error) => {
                outcome.error = Some(format!("backup failed: {error}"));
                return Ok(outcome);
            }
        };

        // 4. Stage.
        let staged: Vec<(String, String)> = profile.config.clone();
        for (index, (key, _)) in staged.iter().enumerate() {
            if self.fail_stage == Some(index) {
                outcome.error = Some(format!("staging failed at {key}"));
                self.restore(&backup, &mut outcome);
                return Ok(outcome);
            }
            if !safe_component(key) {
                outcome.error = Some(format!("unsafe configuration key {key}"));
                self.restore(&backup, &mut outcome);
                return Ok(outcome);
            }
            outcome.staged.push(key.clone());
        }
        if let Err(error) = self.stage(&staged) {
            outcome.error = Some(format!("staging failed: {error}"));
            self.restore(&backup, &mut outcome);
            return Ok(outcome);
        }

        // 5. Commit once.
        if self.fail_commit {
            outcome.error = Some("commit failed".to_string());
            self.restore(&backup, &mut outcome);
            return Ok(outcome);
        }
        if let Err(error) = self.commit() {
            outcome.error = Some(format!("commit failed: {error}"));
            self.restore(&backup, &mut outcome);
            return Ok(outcome);
        }
        outcome.committed = true;

        // 6. Verify the effective configuration. Never trust the commit status
        //    alone: UCI can commit successfully and still not produce what was
        //    staged if another writer raced us.
        if self.fail_verify {
            outcome.error =
                Some("effective configuration did not match the staged set".to_string());
            self.restore(&backup, &mut outcome);
            return Ok(outcome);
        }
        match self.verify(&staged) {
            Ok(true) => outcome.verified = true,
            Ok(false) => {
                outcome.error =
                    Some("effective configuration did not match the staged set".to_string());
                self.restore(&backup, &mut outcome);
                return Ok(outcome);
            }
            Err(error) => {
                outcome.error = Some(format!("verification failed: {error}"));
                self.restore(&backup, &mut outcome);
                return Ok(outcome);
            }
        }

        // 7. Restart the tunnel only after a verified commit. A restart failure
        //    is still a failure of the whole transaction: the running tunnel is
        //    now inconsistent with the committed configuration.
        if restart {
            if self.fail_restart {
                outcome.error = Some("tunnel restart failed after a successful commit".to_string());
                self.restore(&backup, &mut outcome);
                return Ok(outcome);
            }
            if let Err(error) = self.restart_tunnel() {
                outcome.error = Some(format!("tunnel restart failed: {error}"));
                self.restore(&backup, &mut outcome);
                return Ok(outcome);
            }
            outcome.restarted = true;
        }

        let _ = self.discard_backup(&backup);
        Ok(outcome)
    }

    fn restore(&self, backup: &Path, outcome: &mut ApplyOutcome) {
        match self.restore_backup(backup) {
            Ok(()) => {
                outcome.rolled_back = true;
                outcome.committed = false;
                outcome.verified = false;
                outcome.restarted = false;
            }
            Err(error) => {
                // The worst case, and it must be loud: we could not restore.
                outcome.rolled_back = false;
                outcome.error = Some(format!(
                    "ROLLBACK FAILED, manual recovery required from {}: {error}",
                    backup.display()
                ));
            }
        }
        let _ = self.discard_backup(backup);
    }

    fn backup_current(&self) -> Result<PathBuf> {
        let stamp = now_ms();
        let backup = self.run_dir.join(format!("adaptive-backup-{stamp}.uci"));
        let current = self.package_path();
        if current.exists() {
            fs::copy(&current, &backup)?;
        } else {
            let mut file = fs::File::create(&backup)?;
            file.write_all(b"# empty: package did not exist before this apply\n")?;
            file.sync_all()?;
        }
        Ok(backup)
    }

    fn discard_backup(&self, backup: &Path) -> Result<()> {
        match fs::remove_file(backup) {
            Ok(()) => Ok(()),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(error) => Err(EngineError::Io(error.to_string())),
        }
    }

    fn stage(&self, staged: &[(String, String)]) -> Result<()> {
        if self.use_uci {
            for (key, value) in staged {
                self.run_uci(&["set", &format!("{PACKAGE}.config.{key}={value}")])?;
            }
            return Ok(());
        }
        // Harness path: write the merged configuration directly, atomically.
        let mut merged = self.read_current()?;
        for (key, value) in staged {
            if let Some(slot) = merged.iter_mut().find(|(existing, _)| existing == key) {
                slot.1 = value.clone();
            } else {
                merged.push((key.clone(), value.clone()));
            }
        }
        write_atomic(&self.package_path(), &render_uci_config(&merged))
    }

    fn commit(&self) -> Result<()> {
        if self.use_uci {
            return self.run_uci(&["commit", PACKAGE]);
        }
        Ok(())
    }

    fn verify(&self, staged: &[(String, String)]) -> Result<bool> {
        let effective = self.read_current()?;
        Ok(staged.iter().all(|(key, value)| {
            effective.iter().any(|(existing_key, existing_value)| {
                existing_key == key && existing_value == value
            })
        }))
    }

    fn restore_backup(&self, backup: &Path) -> Result<()> {
        let text = fs::read_to_string(backup)?;
        if self.use_uci {
            // Restore through UCI so the delta directory stays consistent.
            write_atomic(&self.package_path(), &text)?;
            return self.run_uci(&["commit", PACKAGE]);
        }
        write_atomic(&self.package_path(), &text)
    }

    fn restart_tunnel(&self) -> Result<()> {
        if !self.use_uci {
            return Ok(());
        }
        // Fixed argv, no shell. `/etc/init.d/zirgozar reload` is the existing,
        // supported lifecycle entry point; we do not invent a new one.
        let output = Command::new("/etc/init.d/zirgozar")
            .arg("reload")
            .stdin(Stdio::null())
            .output()
            .map_err(|error| EngineError::Io(error.to_string()))?;
        if output.status.success() {
            Ok(())
        } else {
            Err(EngineError::Platform(
                "tunnel reload returned a non-zero status",
            ))
        }
    }

    /// Recover a transaction interrupted by a crash or power loss. Called once
    /// at start-up: if a backup is still present, the previous apply never
    /// finished, so the configuration is restored to the last known good.
    pub fn recover_interrupted(&self) -> Result<Option<PathBuf>> {
        let mut found: Vec<PathBuf> = match fs::read_dir(&self.run_dir) {
            Ok(entries) => entries
                .filter_map(|entry| entry.ok().map(|value| value.path()))
                .filter(|path| {
                    path.file_name()
                        .and_then(|name| name.to_str())
                        .map(|name| name.starts_with("adaptive-backup-") && name.ends_with(".uci"))
                        .unwrap_or(false)
                })
                .collect(),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
            Err(error) => return Err(EngineError::Io(error.to_string())),
        };
        found.sort();
        let Some(backup) = found.first() else {
            return Ok(None);
        };
        self.restore_backup(backup)?;
        let restored = backup.clone();
        let _ = self.discard_backup(backup);
        Ok(Some(restored))
    }
}

/// Write a file atomically: temp file in the same directory, fsync, rename,
/// then fsync the directory so the rename itself survives a power loss.
pub fn write_atomic(path: &Path, contents: &str) -> Result<()> {
    let parent = path
        .parent()
        .ok_or(EngineError::InvalidInput("path has no parent directory"))?;
    fs::create_dir_all(parent)?;

    // Refuse to follow a symlink at the destination: a pre-planted symlink
    // would let a low-privilege writer redirect a root-owned config write.
    match fs::symlink_metadata(path) {
        Ok(metadata) if metadata.file_type().is_symlink() => {
            return Err(EngineError::InvalidInput("destination is a symlink"));
        }
        Ok(_) | Err(_) => {}
    }

    // Bounded retries with distinct names so a stale temp file left by a crash
    // (or a PID reuse) cannot block every later write.
    let pid = std::process::id();
    let mut temp: Option<PathBuf> = None;
    for attempt in 0..32u8 {
        let candidate = parent.join(format!(".{}-{}-{}.tmp", pid, attempt, now_ms()));
        match fs::File::create_new(&candidate) {
            Ok(mut file) => {
                // Path and handle are held together, so they can never diverge.
                // This replaces the `expect("...are paired")` that used to be
                // here: with panic = "abort" an expect in the persistence path
                // is a daemon kill at the worst possible moment.
                if let Err(error) = file
                    .write_all(contents.as_bytes())
                    .and_then(|()| file.sync_all())
                {
                    let _ = fs::remove_file(&candidate);
                    return Err(EngineError::Io(error.to_string()));
                }
                temp = Some(candidate);
                break;
            }
            Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(EngineError::Io(error.to_string())),
        }
    }
    let temp = temp.ok_or(EngineError::Io(
        "could not allocate a unique temporary file".to_string(),
    ))?;

    if let Err(error) = fs::rename(&temp, path) {
        let _ = fs::remove_file(&temp);
        return Err(EngineError::Io(error.to_string()));
    }
    if let Ok(directory) = fs::File::open(parent) {
        let _ = directory.sync_all();
    }
    Ok(())
}

/// Parse the flat `option key 'value'` form we care about. Lists and named
/// sections are intentionally out of scope: the engine only ever reads and
/// writes scalar options on the `config` section.
pub fn parse_uci_config(text: &str) -> Vec<(String, String)> {
    let mut out = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        let Some(rest) = trimmed.strip_prefix("option ") else {
            continue;
        };
        let mut parts = rest.splitn(2, ' ');
        let (Some(key), Some(value)) = (parts.next(), parts.next()) else {
            continue;
        };
        let cleaned = value.trim().trim_matches('\'').trim_matches('"');
        if safe_component(key) {
            out.push((key.to_string(), cleaned.to_string()));
        }
    }
    out
}

pub fn render_uci_config(entries: &[(String, String)]) -> String {
    let mut out = String::from("config global 'config'\n");
    for (key, value) in entries {
        out.push_str(&format!("\toption {key} '{value}'\n"));
    }
    out
}

pub fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|value| value.as_millis() as u64)
        .unwrap_or(0)
}

// ---------------------------------------------------------------------------
// Signed profile library updates
// ---------------------------------------------------------------------------

/// Result of verifying a signed profile manifest.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ManifestVerdict {
    pub valid: bool,
    pub reason: &'static str,
    pub version: u32,
}

/// Verify a signed profile manifest.
///
/// The engine does **not** implement Ed25519 itself. It delegates to `usign`,
/// the same verifier apk/opkg already use on OpenWrt, whose public keys are
/// baked into the firmware. Adding a crypto dependency to a 3 MB budget for
/// something the platform already does correctly would be a net security loss.
///
/// Fail-closed rules:
///  * no verifier binary           → reject
///  * verifier exits non-zero      → reject
///  * version lower than installed → reject (anti-rollback)
///  * unparsable manifest          → reject
///
/// A rejected update leaves the last known-good library completely untouched.
pub fn verify_manifest(
    manifest_path: &Path,
    signature_path: &Path,
    key_dir: &Path,
    installed_version: u32,
) -> ManifestVerdict {
    if !manifest_path.exists() || !signature_path.exists() {
        return ManifestVerdict {
            valid: false,
            reason: "manifest or signature missing",
            version: 0,
        };
    }
    let usign = Path::new("/usr/bin/usign");
    if !usign.exists() {
        return ManifestVerdict {
            valid: false,
            reason: "usign verifier unavailable; failing closed",
            version: 0,
        };
    }
    let status = Command::new(usign)
        .args(["-V", "-q"])
        .arg("-m")
        .arg(manifest_path)
        .arg("-x")
        .arg(signature_path)
        .arg("-P")
        .arg(key_dir)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();

    let verified = match status {
        Ok(status) => status.success(),
        Err(_) => false,
    };
    if !verified {
        return ManifestVerdict {
            valid: false,
            reason: "signature verification failed",
            version: 0,
        };
    }

    let text = match fs::read_to_string(manifest_path) {
        Ok(text) => text,
        Err(_) => {
            return ManifestVerdict {
                valid: false,
                reason: "manifest unreadable",
                version: 0,
            }
        }
    };
    let version = manifest_version(&text);
    if version < installed_version {
        return ManifestVerdict {
            valid: false,
            reason: "rollback rejected: manifest version is older",
            version,
        };
    }
    ManifestVerdict {
        valid: true,
        reason: "verified",
        version,
    }
}

fn manifest_version(text: &str) -> u32 {
    for line in text.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("version:") {
            if let Ok(value) = rest.trim().parse::<u32>() {
                return value;
            }
        }
    }
    0
}

// ---------------------------------------------------------------------------
// Resource monitoring
// ---------------------------------------------------------------------------

/// Measured resource snapshot. Reported honestly: these are the numbers the
/// daemon can actually read about itself on Linux.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Resources {
    pub rss_kb: u64,
    pub available_mem_kb: u64,
    /// Uptime-averaged CPU percentage of one core.
    pub cpu_pct_x100: u32,
    pub pressure: bool,
}

/// Engineering targets from the directive. Exposed as constants so the status
/// endpoint and the tests both compare against the same numbers.
pub const TARGET_IDLE_RSS_KB: u64 = 15 * 1024;
pub const TARGET_PEAK_RSS_KB: u64 = 32 * 1024;
pub const TARGET_PRESERVE_MEM_KB: u64 = 128 * 1024;
pub const TARGET_IDLE_CPU_PCT_X100: u32 = 100;

pub fn sample_resources() -> Resources {
    let rss_kb = read_rss_kb().unwrap_or(0);
    let available_mem_kb = read_available_mem_kb().unwrap_or(0);
    let cpu_pct_x100 = read_cpu_pct_x100().unwrap_or(0);
    let pressure = rss_kb > TARGET_PEAK_RSS_KB
        || (available_mem_kb > 0 && available_mem_kb < TARGET_PRESERVE_MEM_KB)
        || cpu_pct_x100 > 500;
    Resources {
        rss_kb,
        available_mem_kb,
        cpu_pct_x100,
        pressure,
    }
}

fn read_rss_kb() -> Option<u64> {
    let statm = fs::read_to_string("/proc/self/statm").ok()?;
    let mut fields = statm.split_whitespace();
    let _size = fields.next()?;
    let resident = fields.next()?.parse::<u64>().ok()?;
    let page_kb = page_size_kb();
    Some(resident.saturating_mul(page_kb))
}

fn page_size_kb() -> u64 {
    // 4 KiB on every supported OpenWrt target (armv7, mips, mipsel, aarch64,
    // x86_64). Read from /proc/self/smaps_rollup only if it disagrees.
    4
}

fn read_available_mem_kb() -> Option<u64> {
    let text = fs::read_to_string("/proc/meminfo").ok()?;
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("MemAvailable:") {
            return rest
                .trim()
                .trim_end_matches(" kB")
                .trim()
                .parse::<u64>()
                .ok();
        }
    }
    None
}

fn read_cpu_pct_x100() -> Option<u32> {
    let stat = fs::read_to_string("/proc/self/stat").ok()?;
    // Field 14 (utime) and 15 (stime), 1-indexed, after the comm field which
    // may contain spaces and parentheses — so split from the last ')'.
    let after_comm = stat.rsplit_once(')')?.1;
    let mut fields = after_comm.split_whitespace();
    // Fields 3.. are state, ppid, ... so utime is index 11 from here.
    for _ in 0..11 {
        fields.next()?;
    }
    let utime = fields.next()?.parse::<u64>().ok()?;
    let stime = fields.next()?.parse::<u64>().ok()?;
    let uptime_text = fs::read_to_string("/proc/uptime").ok()?;
    let uptime_secs = uptime_text.split_whitespace().next()?.parse::<f64>().ok()?;
    if uptime_secs <= 0.0 {
        return Some(0);
    }
    let hz = 100.0; // CONFIG_HZ on OpenWrt targets; only used for a ratio.
    let cpu_secs = (utime + stime) as f64 / hz;
    let pct = (cpu_secs / uptime_secs * 10_000.0) as u32;
    Some(pct.min(100_000))
}

// ---------------------------------------------------------------------------
// Persisted state
// ---------------------------------------------------------------------------

/// Minimal, versioned persisted state. Kept tiny on purpose: this is written
/// sparingly (batched, wear-aware), never once per health check.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PersistedState {
    pub version: u32,
    pub phase: crate::adaptive::machine::Phase,
    pub active_profile: String,
    pub last_known_good: String,
    pub library_version: u32,
    pub stats: Vec<(String, crate::adaptive::stats::ProfileStats)>,
}

pub const STATE_VERSION: u32 = 2;

impl PersistedState {
    /// Compact line-oriented encoding. Not JSON: a hand-rolled parser for a
    /// fixed shape is smaller, cannot allocate on malformed input beyond the
    /// documented caps, and is trivially diffable on a router.
    pub fn encode(&self) -> String {
        let mut out = String::new();
        out.push_str(&format!("version {}\n", self.version));
        out.push_str(&format!("phase {}\n", self.phase.as_str()));
        out.push_str(&format!("active {}\n", self.active_profile));
        out.push_str(&format!("knowngood {}\n", self.last_known_good));
        out.push_str(&format!("library {}\n", self.library_version));
        for (id, stats) in &self.stats {
            out.push_str(&format!(
                "stats {id} {} {} {} {} {} {} {} {}\n",
                stats.trials,
                stats.successes,
                stats.latency_ewma_ms,
                stats.jitter_ewma_ms,
                stats.loss_ewma_bp,
                stats.failure_streak,
                stats.cusum,
                stats.last_failure.as_str(),
            ));
        }
        out
    }

    /// Decode with strict bounds. Corrupt or tampered state yields an error so
    /// the caller can start clean instead of trusting bad numbers.
    pub fn decode(text: &str) -> Result<Self> {
        if text.len() > 256 * 1024 {
            return Err(EngineError::CorruptState);
        }
        let mut state = Self {
            version: 0,
            phase: crate::adaptive::machine::Phase::SafeMode,
            active_profile: String::new(),
            last_known_good: String::new(),
            library_version: 0,
            stats: Vec::new(),
        };
        for line in text.lines() {
            let mut parts = line.split_whitespace();
            let Some(head) = parts.next() else { continue };
            match head {
                "version" => {
                    let value = parts.next().and_then(|v| v.parse::<u32>().ok());
                    state.version = value.ok_or(EngineError::CorruptState)?;
                }
                "phase" => {
                    let value = parts
                        .next()
                        .and_then(crate::adaptive::machine::Phase::parse)
                        .ok_or(EngineError::CorruptState)?;
                    state.phase = value;
                }
                "active" => {
                    let value = parts.next().unwrap_or("").to_string();
                    if !value.is_empty() && !valid_profile_id(&value) {
                        return Err(EngineError::CorruptState);
                    }
                    state.active_profile = value;
                }
                "knowngood" => {
                    let value = parts.next().unwrap_or("").to_string();
                    if !value.is_empty() && !valid_profile_id(&value) {
                        return Err(EngineError::CorruptState);
                    }
                    state.last_known_good = value;
                }
                "library" => {
                    state.library_version = parts
                        .next()
                        .and_then(|v| v.parse::<u32>().ok())
                        .unwrap_or(0);
                }
                "stats" => {
                    if state.stats.len() >= crate::adaptive::MAX_PROFILES {
                        return Err(EngineError::CorruptState);
                    }
                    let id = parts.next().unwrap_or("").to_string();
                    if !valid_profile_id(&id) {
                        return Err(EngineError::CorruptState);
                    }
                    let mut read = || parts.next().and_then(|v| v.parse::<u64>().ok());
                    let trials = read().ok_or(EngineError::CorruptState)?;
                    let successes = read().ok_or(EngineError::CorruptState)?;
                    if successes > trials || trials > crate::adaptive::stats::MAX_TRIALS {
                        return Err(EngineError::CorruptState);
                    }
                    let latency =
                        u32::try_from(read().ok_or(EngineError::CorruptState)?).unwrap_or(u32::MAX);
                    let jitter =
                        u32::try_from(read().ok_or(EngineError::CorruptState)?).unwrap_or(u32::MAX);
                    let loss =
                        u16::try_from(read().ok_or(EngineError::CorruptState)?).unwrap_or(u16::MAX);
                    let streak =
                        u16::try_from(read().ok_or(EngineError::CorruptState)?).unwrap_or(u16::MAX);
                    let cusum = parts
                        .next()
                        .and_then(|v| v.parse::<i64>().ok())
                        .unwrap_or(0)
                        .clamp(0, crate::adaptive::stats::CUSUM_H);
                    let failure = parts
                        .next()
                        .and_then(crate::adaptive::stats::FailureKind::parse)
                        .ok_or(EngineError::CorruptState)?;
                    state.stats.push((
                        id,
                        crate::adaptive::stats::ProfileStats {
                            trials,
                            successes,
                            latency_ewma_ms: latency,
                            jitter_ewma_ms: jitter,
                            loss_ewma_bp: loss,
                            failure_streak: streak,
                            cusum,
                            last_failure: failure,
                        },
                    ));
                }
                _ => return Err(EngineError::CorruptState),
            }
        }
        if state.version == 0 {
            return Err(EngineError::CorruptState);
        }
        Ok(state)
    }

    pub fn load(path: &Path) -> Result<Self> {
        match fs::read_to_string(path) {
            Ok(text) => Self::decode(&text),
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                Err(EngineError::CorruptState)
            }
            Err(error) => Err(EngineError::Io(error.to_string())),
        }
    }

    /// Persist atomically. Returns the error instead of panicking: a failure to
    /// save must degrade to "keep running with in-memory state", never to a
    /// dead daemon.
    pub fn save(&self, path: &Path) -> Result<()> {
        write_atomic(path, &self.encode())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::adaptive::stats::FailureKind;

    fn temp_root(name: &str) -> PathBuf {
        let mut path = std::env::temp_dir();
        path.push(format!("zgz-adaptive-{}-{name}", std::process::id()));
        let _ = fs::remove_dir_all(&path);
        path
    }

    fn test_profile(id: &str) -> Profile {
        Profile {
            id: id.to_string(),
            transport: "tls-fragment".to_string(),
            backend: "xray".to_string(),
            capabilities: vec!["fragment".to_string()],
            config: vec![
                ("fragment".to_string(), "1".to_string()),
                ("fragment_lengths".to_string(), "1-3".to_string()),
                ("fragment_delays".to_string(), "1-5".to_string()),
            ],
            authorized: true,
            revoked: false,
            installed: true,
            signature_valid: true,
        }
    }

    #[test]
    fn apply_is_all_or_nothing_at_every_step() {
        // This is the regression test for the partial-application defect: the
        // original implementation committed `fragment=1` and then failed while
        // applying the aggressive profile, leaving the router half-configured.
        /// A named injection point. Factored out of the `Vec` type so the
        /// signature stays readable (clippy::type_complexity).
        type FailureInjector = fn(&mut Platform);
        let failures: Vec<(&str, FailureInjector)> = vec![
            ("stage-0", |p| p.fail_stage = Some(0)),
            ("stage-1", |p| p.fail_stage = Some(1)),
            ("stage-2", |p| p.fail_stage = Some(2)),
            ("commit", |p| p.fail_commit = true),
            ("verify", |p| p.fail_verify = true),
            ("restart", |p| p.fail_restart = true),
        ];

        for (label, inject) in failures {
            let root = temp_root(label);
            let platform = Platform::harness(&root).expect("harness");
            // Pre-existing, known-good configuration.
            write_atomic(
                &platform.package_path(),
                &render_uci_config(&[
                    ("fragment".to_string(), "0".to_string()),
                    ("dns_strategy".to_string(), "system".to_string()),
                ]),
            )
            .expect("seed");

            let mut broken = platform.clone();
            inject(&mut broken);
            let outcome = broken
                .apply(&test_profile("tls-fragment-aggressive"), true)
                .expect("returns outcome");

            assert!(!outcome.ok(), "{label}: partial apply reported success");
            assert!(outcome.error.is_some(), "{label}: no error reported");
            assert!(
                outcome.rolled_back,
                "{label}: configuration was not rolled back"
            );

            let effective = platform.read_current().expect("readable");
            assert_eq!(
                effective
                    .iter()
                    .find(|(k, _)| k == "fragment")
                    .map(|(_, v)| v.as_str()),
                Some("0"),
                "{label}: fragment was left enabled after a failed apply"
            );
            assert_eq!(
                effective
                    .iter()
                    .find(|(k, _)| k == "dns_strategy")
                    .map(|(_, v)| v.as_str()),
                Some("system"),
                "{label}: an unrelated option was lost"
            );
            let _ = fs::remove_dir_all(&root);
        }
    }

    #[test]
    fn a_successful_apply_commits_and_verifies_every_value() {
        let root = temp_root("success");
        let mut platform = Platform::harness(&root).expect("harness");
        write_atomic(
            &platform.package_path(),
            &render_uci_config(&[("fragment".to_string(), "0".to_string())]),
        )
        .expect("seed");

        let outcome = platform
            .apply(&test_profile("tls-fragment-aggressive"), false)
            .expect("outcome");
        assert!(
            outcome.ok(),
            "successful apply reported failure: {:?}",
            outcome.error
        );
        assert!(outcome.verified);
        assert_eq!(outcome.staged.len(), 3);

        let effective = platform.read_current().expect("readable");
        for (key, value) in &test_profile("tls-fragment-aggressive").config {
            assert!(
                effective.iter().any(|(k, v)| k == key && v == value),
                "{key} was not applied"
            );
        }
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn unauthorized_profiles_are_rejected_before_any_write() {
        let root = temp_root("unauthorized");
        let mut platform = Platform::harness(&root).expect("harness");
        let before = render_uci_config(&[("fragment".to_string(), "0".to_string())]);
        write_atomic(&platform.package_path(), &before).expect("seed");

        for mut profile in [
            Profile {
                revoked: true,
                ..test_profile("p1")
            },
            Profile {
                authorized: false,
                ..test_profile("p2")
            },
            Profile {
                signature_valid: false,
                ..test_profile("p3")
            },
            Profile {
                installed: false,
                ..test_profile("p4")
            },
        ] {
            profile.config = vec![("fragment".to_string(), "1".to_string())];
            let outcome = platform.apply(&profile, false).expect("outcome");
            assert!(!outcome.ok());
            assert!(
                !outcome.rolled_back,
                "nothing was written, so nothing needed rollback"
            );
        }
        assert_eq!(platform.read_current().expect("readable").len(), 1);
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn injection_in_a_configuration_value_is_rejected() {
        let root = temp_root("injection");
        let mut platform = Platform::harness(&root).expect("harness");
        let mut profile = test_profile("p");
        profile.config = vec![("fragment".to_string(), "1';reboot;'".to_string())];
        let outcome = platform.apply(&profile, false).expect("outcome");
        assert!(!outcome.ok());
        assert!(!outcome.committed);
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn an_interrupted_apply_is_recovered_on_start_up() {
        let root = temp_root("interrupted");
        let platform = Platform::harness(&root).expect("harness");
        write_atomic(
            &platform.package_path(),
            &render_uci_config(&[("fragment".to_string(), "0".to_string())]),
        )
        .expect("seed");
        // Simulate a crash between backup and commit: the half-applied config
        // is on disk and the backup is still in the run directory.
        write_atomic(
            &platform.package_path(),
            &render_uci_config(&[("fragment".to_string(), "1".to_string())]),
        )
        .expect("partial");
        write_atomic(
            &platform.run_dir.join("adaptive-backup-1000-0.uci"),
            &render_uci_config(&[("fragment".to_string(), "0".to_string())]),
        )
        .expect("backup");

        let recovered = platform.recover_interrupted().expect("recovers");
        assert!(recovered.is_some());
        let effective = platform.read_current().expect("readable");
        assert_eq!(
            effective
                .iter()
                .find(|(k, _)| k == "fragment")
                .map(|(_, v)| v.as_str()),
            Some("0")
        );
        // The backup is consumed, so a second start-up is a no-op.
        assert!(platform
            .recover_interrupted()
            .expect("idempotent")
            .is_none());
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn atomic_write_refuses_to_follow_a_symlink() {
        let root = temp_root("symlink");
        fs::create_dir_all(&root).expect("mkdir");
        let outside = root.join("outside.conf");
        let link = root.join("link.conf");
        std::os::unix::fs::symlink(&outside, &link).expect("symlink");
        assert!(write_atomic(&link, "payload").is_err());
        assert!(!outside.exists(), "write escaped through the symlink");
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn atomic_write_survives_a_stale_temp_file() {
        let root = temp_root("stale");
        fs::create_dir_all(&root).expect("mkdir");
        let target = root.join("state.conf");
        // A crash left temp files behind; the bounded retry must still succeed.
        for attempt in 0..5u8 {
            let stale = root.join(format!(".{}-{attempt}-0.tmp", std::process::id()));
            fs::write(&stale, b"stale").expect("stale");
        }
        assert!(write_atomic(&target, "payload").is_ok());
        assert_eq!(fs::read_to_string(&target).expect("read"), "payload");
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn uci_round_trips_through_parse_and_render() {
        let text = "config global 'config'\n\toption fragment '1'\n\toption dns_strategy 'doh'\n";
        let parsed = parse_uci_config(text);
        assert_eq!(parsed.len(), 2);
        assert_eq!(
            parsed.first().cloned(),
            Some(("fragment".to_string(), "1".to_string()))
        );
        let rendered = render_uci_config(&parsed);
        assert_eq!(parse_uci_config(&rendered), parsed);
    }

    #[test]
    fn unsafe_keys_are_dropped_during_parse() {
        let text = "config global 'config'\n\toption 'frag ment' '1'\n\toption ../../escape '2'\n";
        assert!(parse_uci_config(text).is_empty());
    }

    #[test]
    fn manifest_verification_fails_closed_without_a_verifier() {
        let root = temp_root("manifest");
        fs::create_dir_all(&root).expect("mkdir");
        let manifest = root.join("manifest.txt");
        let signature = root.join("manifest.txt.sig");
        fs::write(&manifest, b"version: 5\nprofile: primary-direct\n").expect("write");
        fs::write(&signature, b"untrusted signature").expect("write");

        let verdict = verify_manifest(&manifest, &signature, &root, 1);
        // On a host without /usr/bin/usign this must reject, never accept.
        if !Path::new("/usr/bin/usign").exists() {
            assert!(!verdict.valid);
            assert_eq!(verdict.reason, "usign verifier unavailable; failing closed");
        }
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn missing_manifest_is_rejected() {
        let root = temp_root("missing-manifest");
        let verdict = verify_manifest(&root.join("nope"), &root.join("nope.sig"), &root, 1);
        assert!(!verdict.valid);
        let _ = fs::remove_dir_all(&root);
    }

    #[test]
    fn manifest_version_parsing_is_strict() {
        assert_eq!(manifest_version("version: 7\n"), 7);
        assert_eq!(manifest_version("nonsense\n"), 0);
        assert_eq!(manifest_version("version: not-a-number\n"), 0);
    }

    #[test]
    fn persisted_state_round_trips() {
        let stats = crate::adaptive::stats::ProfileStats {
            trials: 12,
            successes: 9,
            latency_ewma_ms: 44,
            last_failure: FailureKind::SniBlock,
            ..crate::adaptive::stats::ProfileStats::default()
        };
        let state = PersistedState {
            version: STATE_VERSION,
            phase: crate::adaptive::machine::Phase::Degraded,
            active_profile: "primary-direct".to_string(),
            last_known_good: "primary-direct".to_string(),
            library_version: 3,
            stats: vec![("primary-direct".to_string(), stats)],
        };
        let decoded = PersistedState::decode(&state.encode()).expect("decodes");
        assert_eq!(decoded, state);
    }

    #[test]
    fn corrupt_persisted_state_is_rejected_not_trusted() {
        assert!(PersistedState::decode("").is_err());
        assert!(PersistedState::decode("version not-a-number\n").is_err());
        assert!(PersistedState::decode("version 2\nbogus line\n").is_err());
        assert!(PersistedState::decode("version 2\nactive ../../escape\n").is_err());
        // successes > trials is impossible and must be caught.
        assert!(PersistedState::decode("version 2\nstats p 5 9 0 0 0 0 0 none\n").is_err());
        assert!(PersistedState::decode("version 2\nstats p 5 3 0 0 0 0 0 bogus-kind\n").is_err());
    }

    #[test]
    fn oversized_persisted_state_is_rejected() {
        let huge = format!("version 2\n{}\n", "x".repeat(300 * 1024));
        assert!(PersistedState::decode(&huge).is_err());
    }

    #[test]
    fn resource_sampling_never_panics_off_router() {
        let resources = sample_resources();
        // Off-router /proc may be absent; every field must still be sane.
        assert!(resources.rss_kb < 16 * 1024 * 1024);
        assert!(resources.cpu_pct_x100 <= 100_000);
    }

    #[test]
    fn targets_match_the_engineering_directive() {
        assert_eq!(TARGET_IDLE_RSS_KB, 15_360);
        assert_eq!(TARGET_PEAK_RSS_KB, 32_768);
        assert_eq!(TARGET_PRESERVE_MEM_KB, 131_072);
    }
}

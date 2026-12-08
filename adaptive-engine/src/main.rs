use std::env;
use std::error::Error;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::fd::AsRawFd;
#[cfg(target_os = "linux")]
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::thread;
use std::time::{Duration, Instant};

use zirgozar_adaptive_engine::{
    validate_profile_id, EngineState, FailureKind, Observation, DEFAULT_SWITCH_MARGIN_MILLI,
};

const DEFAULT_STATE: &str = "/var/run/zirgozar/adaptive.state";
const MAX_STATE_BYTES: u64 = 16 * 1024;
const MAX_ALLOWED_BYTES: usize = zirgozar_adaptive_engine::MAX_PROFILES * 49;

fn main() -> ExitCode {
    // Bound argument materialization even if a caller supplies an excessive
    // argument vector. The ninth item is enough to make every command invalid.
    match run(env::args().skip(1).take(8).collect()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            let _ = writeln!(io::stderr().lock(), "zgz-adaptive: {error}");
            ExitCode::FAILURE
        }
    }
}

fn run(args: Vec<String>) -> Result<(), Box<dyn Error>> {
    let state_path = env::var_os("ZGZ_ADAPTIVE_STATE")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(DEFAULT_STATE));
    if state_path.as_os_str().as_encoded_bytes().len() > 4096 {
        return Err("state path exceeds its size limit".into());
    }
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
            writeln!(io::stdout().lock(), "observed\t{}", profile)?;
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
                Some(profile) => writeln!(io::stdout().lock(), "recommendation\t{}", profile)?,
                None => writeln!(io::stdout().lock(), "recommendation\tnone")?,
            }
        }
        Some("status") if args.len() == 1 => {
            let allowed = allowed_profiles()?;
            let mut state = load_state(&state_path)?;
            state.retain_allowed(&allowed);
            io::stdout().lock().write_all(state.encode().as_bytes())?;
        }
        _ => {
            return Err(
                "usage: zgz-adaptive observe|recommend|status; see README for syntax".into(),
            );
        }
    }
    Ok(())
}

fn allowed_profiles() -> Result<Vec<String>, Box<dyn Error>> {
    let configured = env::var("ZGZ_ADAPTIVE_ALLOWED")
        .map_err(|_| "ZGZ_ADAPTIVE_ALLOWED must list installed, authorized profile IDs")?;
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

#[cfg(target_os = "linux")]
fn ensure_private_parent(metadata: &std::fs::Metadata) -> Result<(), Box<dyn Error>> {
    if metadata.file_type().is_symlink()
        || !metadata.is_dir()
        || metadata.uid() != unsafe { geteuid() }
        || metadata.mode() & 0o022 != 0
    {
        return Err("state parent ownership or permissions are unsafe".into());
    }
    Ok(())
}

#[cfg(not(target_os = "linux"))]
fn ensure_private_parent(_metadata: &std::fs::Metadata) -> Result<(), Box<dyn Error>> {
    Err("crash-safe adaptive state requires Linux".into())
}

// Linux flock is associated with the open file description and released by the
// kernel on process exit, including SIGKILL. Keep the lock inode permanently:
// unlinking it while another process holds the old inode would permit split
// locks and concurrent writers.
struct StateLock {
    file: File,
}

impl StateLock {
    fn acquire(state_path: &Path) -> Result<Self, Box<dyn Error>> {
        let parent = state_path
            .parent()
            .ok_or("state path has no parent directory")?;
        fs::create_dir_all(parent)?;
        let parent_meta = fs::symlink_metadata(parent)?;
        ensure_private_parent(&parent_meta)?;

        let lock_path = parent.join(".adaptive.flock");
        let mut options = OpenOptions::new();
        options.read(true).write(true).create(true);
        #[cfg(target_os = "linux")]
        options.mode(0o600).custom_flags(0o400000); // O_NOFOLLOW
        #[cfg(not(target_os = "linux"))]
        return Err("crash-safe adaptive locking requires Linux flock".into());

        let file = options.open(&lock_path)?;
        let metadata = file.metadata()?;
        if !metadata.is_file() {
            return Err("adaptive lock must be a regular file".into());
        }
        #[cfg(target_os = "linux")]
        {
            if metadata.uid() != unsafe { geteuid() } || metadata.mode() & 0o077 != 0 {
                return Err("adaptive lock ownership or permissions are unsafe".into());
            }
        }

        let started = Instant::now();
        loop {
            // Check the deadline on every retry, including EINTR, so a signal
            // storm cannot turn the bounded wait into an unbounded busy loop.
            if started.elapsed() >= Duration::from_secs(5) {
                return Err("adaptive state is locked; refusing a concurrent update".into());
            }
            // LOCK_EX | LOCK_NB. EINTR is retried; contention is bounded to
            // five seconds, and no age-based stale-lock reclamation is used.
            let rc = unsafe { flock(file.as_raw_fd(), 2 | 4) };
            if rc == 0 {
                return Ok(Self { file });
            }
            let error = io::Error::last_os_error();
            if error.kind() == io::ErrorKind::Interrupted {
                thread::sleep(Duration::from_millis(10));
                continue;
            }
            if error.kind() != io::ErrorKind::WouldBlock {
                return Err(error.into());
            }
            if started.elapsed() >= Duration::from_secs(5) {
                return Err("adaptive state is locked; refusing a concurrent update".into());
            }
            thread::sleep(Duration::from_millis(10));
        }
    }
}

impl Drop for StateLock {
    fn drop(&mut self) {
        // Closing the descriptor also releases the lock. Explicit unlock makes
        // the normal path immediate; errors are harmless because close follows.
        #[cfg(target_os = "linux")]
        unsafe {
            let _ = flock(self.file.as_raw_fd(), 8); // LOCK_UN
        }
    }
}

#[cfg(target_os = "linux")]
unsafe extern "C" {
    fn flock(fd: std::ffi::c_int, operation: std::ffi::c_int) -> std::ffi::c_int;
    fn geteuid() -> std::ffi::c_uint;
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

fn load_state(path: &Path) -> Result<EngineState, Box<dyn Error>> {
    let mut options = OpenOptions::new();
    options.read(true);
    #[cfg(target_os = "linux")]
    options.custom_flags(0o400000 | 0o4000); // O_NOFOLLOW | O_NONBLOCK; metadata is checked on the fd.
    let file = match options.open(path) {
        Ok(file) => file,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return Ok(EngineState::default());
        }
        Err(error) => return Err(error.into()),
    };
    let metadata = file.metadata()?;
    if !metadata.is_file() {
        return Err("state path must be a regular, non-symlink file".into());
    }
    #[cfg(target_os = "linux")]
    if metadata.uid() != unsafe { geteuid() } || metadata.mode() & 0o022 != 0 {
        return Err("state file ownership or permissions are unsafe".into());
    }
    if metadata.len() > MAX_STATE_BYTES {
        return Err("state file exceeds its size limit".into());
    }
    let mut text = String::with_capacity(metadata.len() as usize);
    file.take(MAX_STATE_BYTES + 1).read_to_string(&mut text)?;
    if text.len() as u64 > MAX_STATE_BYTES {
        return Err("state file exceeds its size limit".into());
    }
    Ok(EngineState::decode(&text)?)
}

fn save_state(path: &Path, state: &EngineState) -> Result<(), Box<dyn Error>> {
    let parent = path.parent().ok_or("state path has no parent directory")?;
    fs::create_dir_all(parent)?;
    let parent_meta = fs::symlink_metadata(parent)?;
    ensure_private_parent(&parent_meta)?;
    match fs::symlink_metadata(path) {
        Ok(metadata) if metadata.file_type().is_symlink() || !metadata.is_file() => {
            return Err("state destination must be a regular, non-symlink file".into());
        }
        #[cfg(target_os = "linux")]
        Ok(metadata) if metadata.uid() != unsafe { geteuid() } || metadata.mode() & 0o022 != 0 => {
            return Err("state destination ownership or permissions are unsafe".into());
        }
        Ok(_) => {}
        Err(error) if error.kind() == io::ErrorKind::NotFound => {}
        Err(error) => return Err(error.into()),
    }

    // create_new prevents collisions and symlink following. Retry a bounded
    // set of names so a stale file after a crash or PID reuse cannot block all
    // later updates.
    // One value holds the path and its handle together. The previous shape kept
    // two independent `Option`s and then used `expect("... are paired")` to
    // rejoin them; with `panic = "abort"` in the release profile that expect was
    // a daemon kill on the persistence path, at the worst possible moment.
    let mut temp_target: Option<(PathBuf, File)> = None;
    for attempt in 0..32_u8 {
        let candidate = parent.join(format!(".adaptive-{}-{attempt}.tmp", std::process::id()));
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(target_os = "linux")]
        options.mode(0o600).custom_flags(0o400000);
        match options.open(&candidate) {
            Ok(file) => {
                temp_target = Some((candidate, file));
                break;
            }
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(error.into()),
        }
    }
    let (temp_path, mut file) =
        temp_target.ok_or("could not allocate a unique state temporary file")?;
    let result = (|| -> Result<(), Box<dyn Error>> {
        file.write_all(state.encode().as_bytes())?;
        file.sync_all()?;
        drop(file);
        fs::rename(&temp_path, path)?;
        // Persist the rename itself across a sudden power loss where the
        // filesystem supports directory fsync.
        File::open(parent)?.sync_all()?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temp_path);
    }
    result
}

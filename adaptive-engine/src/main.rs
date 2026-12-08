use std::env;
use std::error::Error;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::path::{Path, PathBuf};
use std::process::ExitCode;
use std::thread;
use std::time::Duration;

use zirgozar_adaptive_engine::{
    validate_profile_id, EngineState, FailureKind, Observation, DEFAULT_SWITCH_MARGIN_MILLI,
};

const DEFAULT_STATE: &str = "/var/run/zirgozar/adaptive.state";
const MAX_STATE_BYTES: u64 = 16 * 1024;
const MAX_ALLOWED_BYTES: usize = zirgozar_adaptive_engine::MAX_PROFILES * 49;

fn main() -> ExitCode {
    match run(env::args().skip(1).collect()) {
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
            let _state_lock = StateLock::acquire(&state_path)?;
            let mut state = load_state(&state_path)?;
            state.observe(
                profile,
                &Observation {
                    success,
                    latency_ms,
                    loss_basis_points: loss,
                    failure,
                },
            )?;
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

struct StateLock {
    directory: PathBuf,
    owner: String,
}

impl StateLock {
    fn acquire(state_path: &Path) -> Result<Self, Box<dyn Error>> {
        let parent = state_path
            .parent()
            .ok_or("state path has no parent directory")?;
        fs::create_dir_all(parent)?;
        let directory = parent.join(".adaptive.lock");
        let owner = std::process::id().to_string();
        for attempt in 0..500 {
            match fs::create_dir(&directory) {
                Ok(()) => {
                    let owner_file = directory.join("pid");
                    let mut options = OpenOptions::new();
                    options.write(true).create_new(true);
                    #[cfg(unix)]
                    {
                        use std::os::unix::fs::OpenOptionsExt;
                        options.mode(0o600);
                    }
                    if let Err(error) = options
                        .open(&owner_file)
                        .and_then(|mut file| file.write_all(owner.as_bytes()))
                    {
                        let _ = fs::remove_file(&owner_file);
                        let _ = fs::remove_dir(&directory);
                        return Err(error.into());
                    }
                    return Ok(Self { directory, owner });
                }
                Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {
                    if attempt == 499 {
                        return Err("adaptive state is locked; refusing a concurrent update".into());
                    }
                    thread::sleep(Duration::from_millis(10));
                }
                Err(error) => return Err(error.into()),
            }
        }
        Err("adaptive state lock acquisition failed".into())
    }
}

impl Drop for StateLock {
    fn drop(&mut self) {
        let owner_file = self.directory.join("pid");
        let mut owner = String::new();
        if File::open(&owner_file)
            .and_then(|mut file| file.read_to_string(&mut owner))
            .is_ok()
            && owner == self.owner
        {
            let _ = fs::remove_file(owner_file);
            let _ = fs::remove_dir(&self.directory);
        }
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

fn load_state(path: &Path) -> Result<EngineState, Box<dyn Error>> {
    let metadata = match fs::symlink_metadata(path) {
        Ok(metadata) => metadata,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
            return Ok(EngineState::default());
        }
        Err(error) => return Err(error.into()),
    };
    if metadata.file_type().is_symlink() || !metadata.is_file() {
        return Err("state path must be a regular, non-symlink file".into());
    }
    if metadata.len() > MAX_STATE_BYTES {
        return Err("state file exceeds its size limit".into());
    }
    let file = File::open(path)?;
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
    let temp_path = parent.join(format!(".adaptive-{}.tmp", std::process::id()));
    let mut options = OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let result = (|| -> Result<(), Box<dyn Error>> {
        let mut file = options.open(&temp_path)?;
        file.write_all(state.encode().as_bytes())?;
        file.sync_all()?;
        fs::rename(&temp_path, path)?;
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(&temp_path);
    }
    result
}

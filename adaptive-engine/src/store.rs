//! Crash-safe, symlink-safe state storage shared by the CLI and the daemon.
//!
//! Persistence is private to the owning uid, written via create-new temp file,
//! fsync and atomic rename, and serialized with a kernel `flock` on a
//! permanent inode (released by the kernel even on SIGKILL).

use std::error::Error;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::fd::AsRawFd;
#[cfg(target_os = "linux")]
use std::os::unix::fs::{MetadataExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::thread;
use std::time::{Duration, Instant};

use crate::EngineState;

pub const MAX_STATE_BYTES: u64 = 16 * 1024;

/// `O_NONBLOCK` is architecture-specific on Linux. The asm-generic value
/// (`0o4000`) is `O_NOCTTY` on MIPS, where `O_NONBLOCK` is `0o200`. Using the
/// generic constant on a MIPS router would let a FIFO placed at the state path
/// block `open` forever instead of failing fast. `O_NOFOLLOW` (`0o400000`) is
/// the same on MIPS and asm-generic, so it is not adjusted here.
pub fn o_nonblock_flag(target_arch: &str) -> i32 {
    match target_arch {
        "mips" | "mips32r6" | "mips64" | "mips64r6" => 0o200,
        _ => 0o4000,
    }
}

#[cfg(target_os = "linux")]
pub fn ensure_private_parent(metadata: &std::fs::Metadata) -> Result<(), Box<dyn Error>> {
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
pub fn ensure_private_parent(_metadata: &std::fs::Metadata) -> Result<(), Box<dyn Error>> {
    Err("crash-safe adaptive state requires Linux".into())
}

// Linux flock is associated with the open file description and released by the
// kernel on process exit, including SIGKILL. Keep the lock inode permanently:
// unlinking it while another process holds the old inode would permit split
// locks and concurrent writers.
pub struct StateLock {
    file: File,
}

impl StateLock {
    pub fn acquire(state_path: &Path) -> Result<Self, Box<dyn Error>> {
        let parent = state_path
            .parent()
            .ok_or("state path has no parent directory")?;
        Self::acquire_in(parent, ".adaptive.flock", Duration::from_secs(5))
    }

    /// Acquire a named lock inode inside a private directory, waiting at most
    /// `wait` (zero = fail immediately). Used for the single-instance guard.
    pub fn acquire_in(parent: &Path, name: &str, wait: Duration) -> Result<Self, Box<dyn Error>> {
        fs::create_dir_all(parent)?;
        let parent_meta = fs::symlink_metadata(parent)?;
        ensure_private_parent(&parent_meta)?;

        let lock_path = parent.join(name);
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
        let mut first_attempt = true;
        loop {
            // Always try once (a zero wait means "fail immediately if held"),
            // then check the deadline on every retry, including EINTR, so a
            // signal storm cannot turn the bounded wait into a busy loop.
            if !first_attempt && started.elapsed() >= wait {
                return Err("adaptive state is locked; refusing a concurrent update".into());
            }
            first_attempt = false;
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
            if started.elapsed() >= wait {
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

pub fn load_state(path: &Path) -> Result<EngineState, Box<dyn Error>> {
    let mut options = OpenOptions::new();
    options.read(true);
    #[cfg(target_os = "linux")]
    options.custom_flags(0o400000 | o_nonblock_flag(std::env::consts::ARCH)); // O_NOFOLLOW | O_NONBLOCK (arch-correct); metadata is checked on the fd.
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

pub fn save_state(path: &Path, state: &EngineState) -> Result<(), Box<dyn Error>> {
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
    let (temp_path, mut file) = create_temp(parent)?;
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

fn create_temp(parent: &Path) -> Result<(PathBuf, File), Box<dyn Error>> {
    for attempt in 0..32_u8 {
        let candidate = parent.join(format!(".adaptive-{}-{attempt}.tmp", std::process::id()));
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(target_os = "linux")]
        options.mode(0o600).custom_flags(0o400000);
        match options.open(&candidate) {
            Ok(file) => return Ok((candidate, file)),
            Err(error) if error.kind() == io::ErrorKind::AlreadyExists => continue,
            Err(error) => return Err(error.into()),
        }
    }
    Err("could not allocate a unique state temporary file".into())
}

/// Atomically replace a small text file (status documents) inside a private
/// directory: create-new temp, write, rename. Never follows symlinks.
pub fn write_text_atomic(path: &Path, text: &str) -> Result<(), Box<dyn Error>> {
    let parent = path.parent().ok_or("path has no parent directory")?;
    fs::create_dir_all(parent)?;
    ensure_private_parent(&fs::symlink_metadata(parent)?)?;
    if let Ok(metadata) = fs::symlink_metadata(path) {
        if metadata.file_type().is_symlink() || !metadata.is_file() {
            return Err("destination must be a regular, non-symlink file".into());
        }
    }
    let (temp_path, mut file) = create_temp(parent)?;
    let result = file
        .write_all(text.as_bytes())
        .and_then(|()| file.sync_all())
        .and_then(|()| fs::rename(&temp_path, path));
    if result.is_err() {
        let _ = fs::remove_file(&temp_path);
    }
    result.map_err(Into::into)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn o_nonblock_flag_is_arch_correct() {
        assert_eq!(o_nonblock_flag("x86_64"), 0o4000);
        assert_eq!(o_nonblock_flag("arm"), 0o4000);
        assert_eq!(o_nonblock_flag("aarch64"), 0o4000);
        assert_eq!(o_nonblock_flag("riscv64"), 0o4000);
        assert_eq!(o_nonblock_flag("mips"), 0o200);
        assert_eq!(o_nonblock_flag("mips64"), 0o200);
        assert_eq!(o_nonblock_flag("mips32r6"), 0o200);
        assert_eq!(o_nonblock_flag("mips64r6"), 0o200);
        assert_ne!(o_nonblock_flag("mips"), 0o4000);
    }
}

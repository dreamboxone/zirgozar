//! Transactional applier: the only component that changes router state.
//!
//! The adaptive engine never edits firewall rules, never generates scripts and
//! never touches anything except the single UCI option that names the active
//! node (`zirgozar.config.node`). External programs are invoked with a fixed
//! argv (no shell), a hard deadline and a bounded output.
//!
//! Switch protocol: journal the previous value on tmpfs -> stage -> commit ->
//! read back -> restart the tunnel -> (caller verifies connectivity). Any
//! failure restores the previous value, verifies it, and restarts again.

use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
#[cfg(target_os = "linux")]
use std::os::unix::fs::OpenOptionsExt;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::time::{Duration, Instant};

use crate::validate_profile_id;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ApplyError {
    pub message: String,
    /// True only when the previous configuration was restored *and verified*.
    pub config_restored: bool,
}

pub trait Platform {
    /// Active node; `Ok(None)` means Auto (no explicit node).
    fn current_node(&mut self) -> Result<Option<String>, String>;
    fn node_exists(&mut self, id: &str) -> bool;
    fn tunnel_running(&mut self) -> bool;
    fn apply_switch(&mut self, from: Option<&str>, to: &str) -> Result<(), ApplyError>;
    fn rollback(&mut self, to: Option<&str>) -> Result<(), String>;
    /// Restore an interrupted transaction found at start-up.
    fn recover(&mut self) -> Result<bool, String>;
}

pub struct SystemPlatform {
    pub uci: PathBuf,
    pub initd: PathBuf,
    pub journal: PathBuf,
    pub restart_deadline: Duration,
}

const UCI_DEADLINE: Duration = Duration::from_secs(10);

/// Run `program args` without a shell; kill it at the deadline. Returns
/// (success, stdout trimmed to 256 bytes).
pub fn run_bounded(
    program: &PathBuf,
    args: &[&str],
    deadline: Duration,
) -> Result<(bool, String), String> {
    let mut child = Command::new(program)
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("cannot run {}: {e}", program.display()))?;
    let started = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(status)) => {
                let mut out = String::new();
                if let Some(stdout) = child.stdout.take() {
                    let _ = stdout.take(256).read_to_string(&mut out);
                }
                return Ok((status.success(), out.trim().to_owned()));
            }
            Ok(None) if started.elapsed() >= deadline => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(format!("{} timed out", program.display()));
            }
            Ok(None) => std::thread::sleep(Duration::from_millis(40)),
            Err(e) => return Err(e.to_string()),
        }
    }
}

impl SystemPlatform {
    fn uci(&self, args: &[&str]) -> Result<(bool, String), String> {
        run_bounded(&self.uci, args, UCI_DEADLINE)
    }

    fn get_node(&self) -> Result<Option<String>, String> {
        let (ok, out) = self.uci(&["-q", "get", "zirgozar.config.node"])?;
        if !ok || out.is_empty() {
            return Ok(None);
        }
        validate_profile_id(&out).map_err(|e| e.to_string())?;
        Ok(Some(out))
    }

    /// Set (or clear) the node option, commit, and prove the result.
    fn write_node(&self, value: Option<&str>) -> Result<(), String> {
        let _ = self.uci(&["-q", "revert", "zirgozar.config.node"]);
        match value {
            Some(id) => {
                validate_profile_id(id).map_err(|e| e.to_string())?;
                let assignment = format!("zirgozar.config.node={id}");
                let (ok, _) = self.uci(&["-q", "set", &assignment])?;
                if !ok {
                    let _ = self.uci(&["-q", "revert", "zirgozar.config.node"]);
                    return Err("uci set failed".into());
                }
            }
            None => {
                let (ok, _) = self.uci(&["-q", "set", "zirgozar.config.node="])?;
                if !ok {
                    let _ = self.uci(&["-q", "revert", "zirgozar.config.node"]);
                    return Err("uci clear failed".into());
                }
            }
        }
        let (ok, _) = self.uci(&["-q", "commit", "zirgozar"])?;
        if !ok {
            let _ = self.uci(&["-q", "revert", "zirgozar.config.node"]);
            return Err("uci commit failed".into());
        }
        if self.get_node()?.as_deref() != value {
            return Err("committed node did not verify".into());
        }
        Ok(())
    }

    fn restart(&self) -> Result<(), String> {
        let (ok, _) = run_bounded(&self.initd, &["restart"], self.restart_deadline)?;
        if ok {
            Ok(())
        } else {
            Err("tunnel restart failed".into())
        }
    }

    fn write_journal(&self, previous: Option<&str>) -> Result<(), String> {
        let tmp = self.journal.with_extension("new");
        let _ = fs::remove_file(&tmp);
        let mut options = OpenOptions::new();
        options.write(true).create_new(true);
        #[cfg(target_os = "linux")]
        options.mode(0o600).custom_flags(0o400000);
        let mut file = options.open(&tmp).map_err(|e| e.to_string())?;
        file.write_all(previous.unwrap_or("-").as_bytes())
            .map_err(|e| e.to_string())?;
        file.sync_all().map_err(|e| e.to_string())?;
        drop(file);
        fs::rename(&tmp, &self.journal).map_err(|e| e.to_string())
    }

    fn clear_journal(&self) {
        let _ = fs::remove_file(&self.journal);
    }
}

impl Platform for SystemPlatform {
    fn current_node(&mut self) -> Result<Option<String>, String> {
        self.get_node()
    }

    fn node_exists(&mut self, id: &str) -> bool {
        if validate_profile_id(id).is_err() || id == "config" {
            return false;
        }
        matches!(
            self.uci(&["-q", "get", &format!("zirgozar.{id}")]),
            Ok((true, _))
        )
    }

    fn tunnel_running(&mut self) -> bool {
        // procd reports the service instance; `running` exits 0 when it is up.
        matches!(
            run_bounded(&self.initd, &["running"], Duration::from_secs(5)),
            Ok((true, _))
        )
    }

    fn apply_switch(&mut self, from: Option<&str>, to: &str) -> Result<(), ApplyError> {
        validate_profile_id(to).map_err(|e| ApplyError {
            message: e.to_string(),
            config_restored: true,
        })?;
        self.write_journal(from).map_err(|m| ApplyError {
            message: format!("journal: {m}"),
            config_restored: true,
        })?;
        let attempt = self.write_node(Some(to)).and_then(|()| self.restart());
        match attempt {
            Ok(()) => {
                self.clear_journal();
                Ok(())
            }
            Err(message) => {
                // If the effective value is already the old one (nothing was
                // committed), the configuration is intact; otherwise write it
                // back. Either way "restored" means verified, never assumed.
                let _ = self.uci(&["-q", "revert", "zirgozar.config.node"]);
                let restored = self.get_node().is_ok_and(|n| n.as_deref() == from)
                    || self.write_node(from).is_ok();
                // Restart on the restored config; its failure is reported by
                // the supervisor through health checks, not hidden here.
                let _ = self.restart();
                if restored {
                    self.clear_journal();
                }
                Err(ApplyError {
                    message,
                    config_restored: restored,
                })
            }
        }
    }

    fn rollback(&mut self, to: Option<&str>) -> Result<(), String> {
        self.write_journal(to)?;
        self.write_node(to)?;
        let restarted = self.restart();
        self.clear_journal();
        restarted
    }

    fn recover(&mut self) -> Result<bool, String> {
        let mut text = String::new();
        match File::open(&self.journal) {
            Ok(file) => {
                file.take(64)
                    .read_to_string(&mut text)
                    .map_err(|e| e.to_string())?;
            }
            Err(_) => return Ok(false),
        }
        let previous = match text.trim() {
            "-" => None,
            id => {
                validate_profile_id(id).map_err(|e| e.to_string())?;
                Some(id.to_owned())
            }
        };
        self.write_node(previous.as_deref())?;
        let _ = self.restart();
        self.clear_journal();
        Ok(true)
    }
}

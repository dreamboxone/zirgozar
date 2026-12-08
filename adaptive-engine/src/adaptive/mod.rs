//! Zirgozar adaptive engine — local, bounded, self-recovering control plane.
//!
//! # Hard guarantees this crate makes about itself
//!
//! * It never generates or rewrites executable code. Adaptation is limited to
//!   validated, declarative configuration data drawn from a signed profile
//!   library.
//! * It never invokes a shell. External commands are executed with fixed argv
//!   vectors, so no profile field can ever reach a shell parser.
//! * It contains no `unwrap`, `expect`, `panic!`, `todo!` or `unimplemented!`
//!   on a production path. `cargo clippy --all-targets -- -D warnings` plus the
//!   crate-level lints in `Cargo.toml` enforce this.
//! * Every counter, queue and cache is bounded. Nothing grows without limit on
//!   a 512 MB device with a 4 GB eMMC.
//! * Every configuration change is transactional and reversible. If anything in
//!   an apply fails, the previous configuration is restored and the failure is
//!   reported; a partial apply is never reported as success.
//!
//! # Module map
//!
//! * [`stats`] — fixed-point EWMA, Beta reliability, UCB1, Thompson draws,
//!   CUSUM change-point detection.
//! * [`classify`] — conservative failure classification from probe evidence.
//! * [`machine`] — the NORMAL/DEGRADED/FAILOVER/VERIFYING/RECOVERING/SAFE_MODE
//!   state machine as a total, pure transition function.
//! * [`observe`] — bounded observation ingest and rate-limited probe scheduling.
//! * [`platform`] — transactional UCI apply, rollback, persistence, signature
//!   verification, resource monitoring, procd/ubus integration.

#![forbid(unsafe_code)]
// Production paths must never panic: `panic = "abort"` in the release profile
// turns any panic into a dead daemon that owns the router's connectivity. Tests
// are exempt so they can keep using `expect` for readable assertions.
#![cfg_attr(
    not(test),
    deny(
        clippy::unwrap_used,
        clippy::expect_used,
        clippy::panic,
        clippy::todo,
        clippy::unimplemented
    )
)]

pub mod classify;
pub mod machine;
pub mod observe;
pub mod platform;
pub mod stats;

use core::fmt;

/// Crate-wide error type. Deliberately small: a router daemon should report
/// "what went wrong" without allocating a backtrace or a chain of strings.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum EngineError {
    /// A caller supplied data that violates the documented contract.
    InvalidInput(&'static str),
    /// A profile is not installed, authorized, signature-valid or is revoked.
    ProfileNotAuthorized,
    /// Persisted state could not be parsed; the engine starts from a clean
    /// state rather than trusting corrupt data.
    CorruptState,
    /// A configuration apply failed and was rolled back.
    ApplyFailed(&'static str),
    /// An external command could not be spawned or returned an error.
    Platform(&'static str),
    /// Insufficient evidence to act. This is a normal, expected outcome.
    InsufficientEvidence,
    /// Resources are constrained; non-essential work has been shed.
    ResourcePressure,
    Io(String),
}

impl fmt::Display for EngineError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidInput(reason) => write!(f, "invalid input: {reason}"),
            Self::ProfileNotAuthorized => write!(f, "profile is not authorized"),
            Self::CorruptState => write!(f, "persisted state is corrupt; started clean"),
            Self::ApplyFailed(reason) => write!(f, "apply failed and was rolled back: {reason}"),
            Self::Platform(reason) => write!(f, "platform error: {reason}"),
            Self::InsufficientEvidence => write!(f, "insufficient evidence to act"),
            Self::ResourcePressure => write!(f, "resource pressure; work shed"),
            Self::Io(message) => write!(f, "io error: {message}"),
        }
    }
}

impl std::error::Error for EngineError {}

impl From<std::io::Error> for EngineError {
    fn from(error: std::io::Error) -> Self {
        Self::Io(error.to_string())
    }
}

pub type Result<T> = core::result::Result<T, EngineError>;

/// Hard cap on the number of profiles the engine will ever hold in memory.
pub const MAX_PROFILES: usize = 32;

/// An installed, explicitly authorized connection profile. All fields are
/// validated data; none of them is ever interpreted as code.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Profile {
    pub id: String,
    pub transport: String,
    pub backend: String,
    pub capabilities: Vec<String>,
    pub config: Vec<(String, String)>,
    pub authorized: bool,
    pub revoked: bool,
    pub installed: bool,
    pub signature_valid: bool,
}

impl Profile {
    /// Authorization gate. Nothing outside this predicate may ever be applied.
    pub fn selectable(&self) -> bool {
        self.authorized && !self.revoked && self.installed && self.signature_valid
    }

    pub fn has_capability(&self, capability: &str) -> bool {
        self.capabilities.iter().any(|c| c == capability)
    }
}

/// Validate a profile identifier. Keeps ids out of any path or command line
/// that could be abused, and bounds their length for flash friendliness.
pub fn valid_profile_id(id: &str) -> bool {
    let bytes = id.as_bytes();
    if bytes.is_empty() || bytes.len() > 64 {
        return false;
    }
    // `.first()` rather than `bytes[0]`: indexing can panic, and this function
    // runs on every untrusted profile id read from a file.
    let Some(first) = bytes.first() else {
        return false;
    };
    if !(first.is_ascii_lowercase() || first.is_ascii_digit()) {
        return false;
    }
    bytes.iter().all(|b| {
        b.is_ascii_lowercase() || b.is_ascii_digit() || *b == b'-' || *b == b'.' || *b == b'_'
    })
}

/// Validate a single configuration value. Whitespace, quotes and shell
/// metacharacters are rejected outright: these values end up in UCI files.
pub fn valid_config_value(value: &str) -> bool {
    if value.len() > 253 {
        return false;
    }
    !value.chars().any(|c| {
        c.is_whitespace()
            || matches!(
                c,
                '\'' | '"'
                    | '`'
                    | ';'
                    | '|'
                    | '&'
                    | '$'
                    | '<'
                    | '>'
                    | '('
                    | ')'
                    | '{'
                    | '}'
                    | '\\'
                    | '\n'
            )
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profile_ids_are_bounded() {
        assert!(valid_profile_id("tls-fragment-aggressive"));
        assert!(valid_profile_id("a"));
        assert!(!valid_profile_id(""));
        assert!(!valid_profile_id("-leading"));
        assert!(!valid_profile_id("../escape"));
        assert!(!valid_profile_id("has space"));
        assert!(!valid_profile_id(&"x".repeat(65)));
    }

    #[test]
    fn config_values_reject_shell_metacharacters() {
        assert!(valid_config_value("1-3"));
        assert!(valid_config_value("https://127.0.0.1:18443/dns-query"));
        assert!(!valid_config_value("a;reboot"));
        assert!(!valid_config_value("$(id)"));
        assert!(!valid_config_value("a b"));
        assert!(!valid_config_value("`x`"));
    }

    #[test]
    fn authorization_gate_is_conjunctive() {
        let base = Profile {
            id: "p".into(),
            transport: "tls-fragment".into(),
            backend: "xray".into(),
            capabilities: vec!["fragment".into()],
            config: vec![],
            authorized: true,
            revoked: false,
            installed: true,
            signature_valid: true,
        };
        assert!(base.selectable());
        assert!(!Profile {
            revoked: true,
            ..base.clone()
        }
        .selectable());
        assert!(!Profile {
            authorized: false,
            ..base.clone()
        }
        .selectable());
        assert!(!Profile {
            installed: false,
            ..base.clone()
        }
        .selectable());
        assert!(!Profile {
            signature_valid: false,
            ..base
        }
        .selectable());
    }
}

//! Explicit, bounded failover state machine.
//!
//! NORMAL -> DEGRADED -> FAILOVER -> VERIFYING -> NORMAL, with RECOVERING
//! after a failed or rolled-back switch and SAFE_MODE when repeated failures
//! make further switching unreliable. The machine is pure: it performs no I/O.
//! The supervisor executes returned [`Action`]s and reports their results back,
//! so every transition is deterministic and unit-testable.

use std::collections::{BTreeMap, VecDeque};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mode {
    Normal,
    Degraded,
    Failover,
    Verifying,
    Recovering,
    SafeMode,
}

impl Mode {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Normal => "NORMAL",
            Self::Degraded => "DEGRADED",
            Self::Failover => "FAILOVER",
            Self::Verifying => "VERIFYING",
            Self::Recovering => "RECOVERING",
            Self::SafeMode => "SAFE_MODE",
        }
    }
}

#[derive(Debug, Clone)]
pub struct MachineConfig {
    /// Consecutive unhealthy probes before a switch is considered.
    pub degrade_threshold: u32,
    /// Consecutive healthy probes that end DEGRADED / RECOVERING / SAFE_MODE.
    pub recover_good: u32,
    pub verify_needed: u32,
    pub verify_max_bad: u32,
    pub verify_budget: u32,
    pub min_dwell_s: u64,
    pub cooldown_s: u64,
    pub max_failed_switches: usize,
    pub failure_window_s: u64,
    pub safe_hold_s: u64,
    pub recovery_wait_s: u64,
    pub quarantine_base_s: u64,
    pub quarantine_max_s: u64,
}

impl Default for MachineConfig {
    fn default() -> Self {
        Self {
            degrade_threshold: 3,
            recover_good: 2,
            verify_needed: 2,
            verify_max_bad: 3,
            verify_budget: 8,
            min_dwell_s: 300,
            cooldown_s: 120,
            max_failed_switches: 3,
            failure_window_s: 3600,
            safe_hold_s: 900,
            recovery_wait_s: 60,
            quarantine_base_s: 300,
            quarantine_max_s: 6 * 3600,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Input<'a> {
    Probe {
        now: u64,
        healthy: bool,
        /// Whether changing profile could plausibly help (see classifier).
        switchable: bool,
        candidate: Option<&'a str>,
    },
    /// Outcome of executing [`Action::Switch`]. `config_restored` is false
    /// only if the applier could not prove the previous config is back.
    Switched {
        now: u64,
        ok: bool,
        config_restored: bool,
    },
    RolledBack {
        now: u64,
        ok: bool,
    },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Action {
    None,
    Switch { from: Option<String>, to: String },
    Rollback { to: Option<String> },
}

#[derive(Debug, Clone)]
pub struct Machine {
    cfg: MachineConfig,
    mode: Mode,
    active: Option<String>,
    previous: Option<String>,
    pending: Option<String>,
    bad: u32,
    good: u32,
    verify_ok: u32,
    verify_bad: u32,
    verify_ticks: u32,
    last_switch: Option<u64>,
    cooldown_until: u64,
    recover_until: u64,
    safe_until: u64,
    failures: VecDeque<u64>,
    quarantine: BTreeMap<String, (u64, u32)>,
}

impl Machine {
    pub fn new(cfg: MachineConfig) -> Self {
        Self {
            cfg,
            mode: Mode::Normal,
            active: None,
            previous: None,
            pending: None,
            bad: 0,
            good: 0,
            verify_ok: 0,
            verify_bad: 0,
            verify_ticks: 0,
            last_switch: None,
            cooldown_until: 0,
            recover_until: 0,
            safe_until: 0,
            failures: VecDeque::new(),
            quarantine: BTreeMap::new(),
        }
    }

    pub fn mode(&self) -> Mode {
        self.mode
    }

    pub fn active(&self) -> Option<&str> {
        self.active.as_deref()
    }

    pub fn pending(&self) -> Option<&str> {
        self.pending.as_deref()
    }

    pub fn recent_failures(&self) -> usize {
        self.failures.len()
    }

    /// Adopt the profile the platform reports as active (startup, or a manual
    /// change by the owner). Ignored while a switch is in flight.
    pub fn adopt(&mut self, profile: Option<&str>) {
        if matches!(self.mode, Mode::Failover | Mode::Verifying) {
            return;
        }
        if self.active.as_deref() != profile {
            self.active = profile.map(str::to_owned);
            self.previous = self.active.clone();
            self.bad = 0;
            self.good = 0;
        }
    }

    pub fn is_quarantined(&self, profile: &str, now: u64) -> bool {
        self.quarantine
            .get(profile)
            .is_some_and(|(until, _)| now < *until)
    }

    pub fn quarantine_strikes(&self, profile: &str) -> u32 {
        self.quarantine
            .get(profile)
            .map_or(0, |(_, strikes)| *strikes)
    }

    pub fn needs_candidate(&self) -> bool {
        self.mode == Mode::Degraded
    }

    fn dwell_ok(&self, now: u64) -> bool {
        self.last_switch
            .is_none_or(|t| now.saturating_sub(t) >= self.cfg.min_dwell_s)
    }

    fn failures_in_window(&mut self, now: u64) -> usize {
        while let Some(&first) = self.failures.front() {
            if now.saturating_sub(first) > self.cfg.failure_window_s {
                self.failures.pop_front();
            } else {
                break;
            }
        }
        self.failures.len()
    }

    /// Record a failed switch, quarantine the candidate with exponential
    /// back-off, and decide between RECOVERING and SAFE_MODE.
    fn record_failure(&mut self, now: u64) {
        if let Some(candidate) = self.pending.take() {
            let strikes = self
                .quarantine
                .get(&candidate)
                .map_or(0, |(_, s)| *s)
                .saturating_add(1);
            let shift = (strikes - 1).min(16);
            let wait = self
                .cfg
                .quarantine_base_s
                .saturating_mul(1_u64 << shift)
                .min(self.cfg.quarantine_max_s);
            self.quarantine
                .insert(candidate, (now.saturating_add(wait), strikes));
            // Bounded: forget the oldest expired entries beyond 64.
            while self.quarantine.len() > 64 {
                let oldest = self
                    .quarantine
                    .iter()
                    .min_by_key(|(_, (until, _))| *until)
                    .map(|(k, _)| k.clone());
                match oldest {
                    Some(k) => {
                        self.quarantine.remove(&k);
                    }
                    None => break,
                }
            }
        }
        self.failures.push_back(now);
        if self.failures.len() > 16 {
            self.failures.pop_front();
        }
        self.cooldown_until = now.saturating_add(self.cfg.cooldown_s);
        let count = self.failures_in_window(now);
        if count >= self.cfg.max_failed_switches {
            self.enter_safe(now);
        } else {
            let shift = (count as u32).min(6);
            self.recover_until =
                now.saturating_add(self.cfg.recovery_wait_s.saturating_mul(1 << shift));
            self.mode = Mode::Recovering;
            self.good = 0;
        }
    }

    fn enter_safe(&mut self, now: u64) {
        self.mode = Mode::SafeMode;
        self.safe_until = now.saturating_add(self.cfg.safe_hold_s);
        self.pending = None;
        self.good = 0;
        self.bad = 0;
    }

    pub fn step(&mut self, input: Input<'_>) -> Action {
        match input {
            Input::Probe {
                now,
                healthy,
                switchable,
                candidate,
            } => self.probe(now, healthy, switchable, candidate),
            Input::Switched {
                now,
                ok,
                config_restored,
            } => {
                if self.mode != Mode::Failover {
                    return Action::None;
                }
                if ok {
                    self.mode = Mode::Verifying;
                    self.verify_ok = 0;
                    self.verify_bad = 0;
                    self.verify_ticks = 0;
                } else if config_restored {
                    self.record_failure(now);
                } else {
                    // Could not prove the old configuration is back: stop
                    // changing anything and let the owner intervene.
                    self.pending = None;
                    self.enter_safe(now);
                }
                Action::None
            }
            Input::RolledBack { now, ok } => {
                if self.mode != Mode::Verifying {
                    return Action::None;
                }
                if ok {
                    self.record_failure(now);
                } else {
                    self.enter_safe(now);
                }
                Action::None
            }
        }
    }

    fn probe(
        &mut self,
        now: u64,
        healthy: bool,
        switchable: bool,
        candidate: Option<&str>,
    ) -> Action {
        match self.mode {
            Mode::Normal => {
                if healthy {
                    self.bad = 0;
                } else {
                    self.bad = 1;
                    self.good = 0;
                    self.mode = Mode::Degraded;
                }
                Action::None
            }
            Mode::Degraded => {
                if healthy {
                    self.good += 1;
                    self.bad = 0;
                    if self.good >= self.cfg.recover_good {
                        self.mode = Mode::Normal;
                        self.good = 0;
                    }
                    return Action::None;
                }
                self.good = 0;
                self.bad = self.bad.saturating_add(1);
                if self.bad < self.cfg.degrade_threshold
                    || !switchable
                    || !self.dwell_ok(now)
                    || now < self.cooldown_until
                {
                    return Action::None;
                }
                if self.failures_in_window(now) >= self.cfg.max_failed_switches {
                    self.enter_safe(now);
                    return Action::None;
                }
                match candidate {
                    Some(to)
                        if self.active.as_deref() != Some(to) && !self.is_quarantined(to, now) =>
                    {
                        self.pending = Some(to.to_owned());
                        self.previous = self.active.clone();
                        self.mode = Mode::Failover;
                        Action::Switch {
                            from: self.active.clone(),
                            to: to.to_owned(),
                        }
                    }
                    _ => Action::None,
                }
            }
            Mode::Failover => Action::None,
            Mode::Verifying => {
                self.verify_ticks += 1;
                if healthy {
                    self.verify_ok += 1;
                } else {
                    self.verify_bad += 1;
                }
                if self.verify_ok >= self.cfg.verify_needed {
                    self.active = self.pending.take();
                    self.previous = self.active.clone();
                    if let Some(a) = &self.active {
                        self.quarantine.remove(a);
                    }
                    self.last_switch = Some(now);
                    self.cooldown_until = now.saturating_add(self.cfg.cooldown_s);
                    self.mode = Mode::Normal;
                    self.bad = 0;
                    self.good = 0;
                    Action::None
                } else if self.verify_bad >= self.cfg.verify_max_bad
                    || self.verify_ticks >= self.cfg.verify_budget
                {
                    Action::Rollback {
                        to: self.previous.clone(),
                    }
                } else {
                    Action::None
                }
            }
            Mode::Recovering => {
                if healthy {
                    self.good += 1;
                } else {
                    self.good = 0;
                }
                if now >= self.recover_until {
                    if healthy {
                        self.mode = Mode::Normal;
                        self.bad = 0;
                    } else {
                        self.mode = Mode::Degraded;
                        self.bad = self.cfg.degrade_threshold;
                    }
                    self.good = 0;
                }
                Action::None
            }
            Mode::SafeMode => {
                if healthy {
                    self.good += 1;
                } else {
                    self.good = 0;
                }
                if now >= self.safe_until {
                    if self.good >= self.cfg.recover_good {
                        self.mode = Mode::Normal;
                        self.failures.clear();
                        self.bad = 0;
                        self.good = 0;
                    } else if !healthy {
                        // Still failing after the hold: extend it. A healthy
                        // streak that is still building is simply awaited.
                        self.safe_until = now.saturating_add(self.cfg.safe_hold_s);
                    }
                }
                Action::None
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn probe(m: &mut Machine, now: u64, healthy: bool, cand: Option<&str>) -> Action {
        m.step(Input::Probe {
            now,
            healthy,
            switchable: true,
            candidate: cand,
        })
    }

    fn degraded_machine() -> Machine {
        let mut m = Machine::new(MachineConfig::default());
        m.adopt(Some("a"));
        for t in 0..3 {
            assert_eq!(
                probe(&mut m, 1000 + t * 10, false, Some("b")).clone(),
                if t == 2 {
                    Action::Switch {
                        from: Some("a".into()),
                        to: "b".into(),
                    }
                } else {
                    Action::None
                }
            );
        }
        m
    }

    #[test]
    fn a_blip_degrades_then_recovers_without_switching() {
        let mut m = Machine::new(MachineConfig::default());
        m.adopt(Some("a"));
        assert_eq!(probe(&mut m, 10, false, Some("b")), Action::None);
        assert_eq!(m.mode(), Mode::Degraded);
        probe(&mut m, 20, true, Some("b"));
        assert_eq!(m.mode(), Mode::Degraded);
        probe(&mut m, 30, true, Some("b"));
        assert_eq!(m.mode(), Mode::Normal);
    }

    #[test]
    fn sustained_failure_switches_verifies_and_promotes() {
        let mut m = degraded_machine();
        assert_eq!(m.mode(), Mode::Failover);
        assert_eq!(
            m.step(Input::Switched {
                now: 1030,
                ok: true,
                config_restored: true
            }),
            Action::None
        );
        assert_eq!(m.mode(), Mode::Verifying);
        probe(&mut m, 1040, true, None);
        assert_eq!(m.mode(), Mode::Verifying);
        probe(&mut m, 1050, true, None);
        assert_eq!(m.mode(), Mode::Normal);
        assert_eq!(m.active(), Some("b"));
    }

    #[test]
    fn failed_verification_rolls_back_and_quarantines() {
        let mut m = degraded_machine();
        m.step(Input::Switched {
            now: 1030,
            ok: true,
            config_restored: true,
        });
        probe(&mut m, 1040, false, None);
        probe(&mut m, 1050, false, None);
        let action = probe(&mut m, 1060, false, None);
        assert_eq!(
            action,
            Action::Rollback {
                to: Some("a".into())
            }
        );
        m.step(Input::RolledBack {
            now: 1061,
            ok: true,
        });
        assert_eq!(m.mode(), Mode::Recovering);
        assert_eq!(m.active(), Some("a"));
        assert!(m.is_quarantined("b", 1062));
        assert!(!m.is_quarantined("b", 1061 + 300));
        assert_eq!(m.quarantine_strikes("b"), 1);
    }

    #[test]
    fn apply_failure_with_restored_config_recovers_but_unproven_restore_is_safe_mode() {
        let mut m = degraded_machine();
        m.step(Input::Switched {
            now: 1030,
            ok: false,
            config_restored: true,
        });
        assert_eq!(m.mode(), Mode::Recovering);
        let mut m = degraded_machine();
        m.step(Input::Switched {
            now: 1030,
            ok: false,
            config_restored: false,
        });
        assert_eq!(m.mode(), Mode::SafeMode);
        let mut m = degraded_machine();
        m.step(Input::Switched {
            now: 1030,
            ok: true,
            config_restored: true,
        });
        for t in 0..3 {
            probe(&mut m, 1040 + t, false, None);
        }
        m.step(Input::RolledBack {
            now: 1050,
            ok: false,
        });
        assert_eq!(m.mode(), Mode::SafeMode);
    }

    #[test]
    fn repeated_failures_enter_safe_mode_and_never_switch_while_there() {
        let mut m = Machine::new(MachineConfig {
            min_dwell_s: 0,
            cooldown_s: 0,
            recovery_wait_s: 0,
            quarantine_base_s: 0,
            ..MachineConfig::default()
        });
        m.adopt(Some("a"));
        let mut now = 100;
        let mut switches = 0;
        for _ in 0..40 {
            now += 10;
            let cand = if switches % 2 == 0 { "b" } else { "c" };
            if let Action::Switch { .. } = probe(&mut m, now, false, Some(cand)) {
                switches += 1;
                m.step(Input::Switched {
                    now,
                    ok: false,
                    config_restored: true,
                });
            }
        }
        assert_eq!(m.mode(), Mode::SafeMode);
        assert_eq!(switches, 3, "bounded retries");
        // While in SAFE_MODE nothing is switched, however bad things look.
        for i in 0..50 {
            assert_eq!(probe(&mut m, now + i, false, Some("z")), Action::None);
        }
        // After the hold, sustained health returns to NORMAL.
        let t = now + 2000;
        probe(&mut m, t, true, None);
        probe(&mut m, t + 1, true, None);
        assert_eq!(m.mode(), Mode::Normal);
        assert_eq!(m.recent_failures(), 0);
    }

    #[test]
    fn dwell_cooldown_switchability_and_quarantine_gate_switching() {
        let mut m = Machine::new(MachineConfig::default());
        m.adopt(Some("a"));
        // Not switchable (e.g. local network failure): never switches.
        for t in 0..10 {
            assert_eq!(
                m.step(Input::Probe {
                    now: 100 + t,
                    healthy: false,
                    switchable: false,
                    candidate: Some("b")
                }),
                Action::None
            );
        }
        // No candidate: stays degraded.
        assert_eq!(probe(&mut m, 200, false, None), Action::None);
        // Candidate equal to the active profile is refused.
        assert_eq!(probe(&mut m, 201, false, Some("a")), Action::None);
        assert_eq!(m.mode(), Mode::Degraded);
        // Dwell after a promotion.
        let mut m = degraded_machine();
        m.step(Input::Switched {
            now: 1030,
            ok: true,
            config_restored: true,
        });
        probe(&mut m, 1040, true, None);
        probe(&mut m, 1050, true, None);
        for t in 0..6 {
            assert_eq!(
                probe(&mut m, 1060 + t, false, Some("c")),
                Action::None,
                "dwell"
            );
        }
        assert!(m.dwell_ok(1050 + 300));
    }

    #[test]
    fn quarantine_backoff_is_exponential_capped_and_bounded() {
        let mut m = Machine::new(MachineConfig {
            max_failed_switches: 100,
            ..MachineConfig::default()
        });
        m.adopt(Some("a"));
        for round in 0..30_u64 {
            m.pending = Some("b".into());
            m.mode = Mode::Failover;
            m.step(Input::Switched {
                now: round * 10,
                ok: false,
                config_restored: true,
            });
        }
        assert_eq!(m.quarantine_strikes("b"), 30);
        assert!(m.is_quarantined("b", 300 + 6 * 3600 - 1 - 300 + 290));
        assert!(!m.is_quarantined("b", 300 * 10 + 6 * 3600 + 1));
        for i in 0..200 {
            m.quarantine.insert(format!("p{i}"), (i as u64, 1));
            m.pending = Some(format!("q{i}"));
            m.mode = Mode::Failover;
            m.step(Input::Switched {
                now: 5,
                ok: false,
                config_restored: true,
            });
        }
        assert!(m.quarantine.len() <= 64);
    }

    #[test]
    fn adoption_ignores_changes_while_a_switch_is_in_flight() {
        let mut m = degraded_machine();
        m.adopt(Some("zzz"));
        assert_eq!(m.active(), Some("a"));
        assert_eq!(m.pending(), Some("b"));
        assert_eq!(Mode::SafeMode.as_str(), "SAFE_MODE");
        // Stray results outside their phase are ignored.
        let mut n = Machine::new(MachineConfig::default());
        assert_eq!(n.step(Input::RolledBack { now: 1, ok: true }), Action::None);
        assert_eq!(
            n.step(Input::Switched {
                now: 1,
                ok: true,
                config_restored: true
            }),
            Action::None
        );
        assert_eq!(n.mode(), Mode::Normal);
    }
}

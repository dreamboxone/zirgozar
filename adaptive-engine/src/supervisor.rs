//! Supervisor: wires collector -> classifier -> scorer -> machine -> applier.
//!
//! One bounded, single-threaded loop. All decisions are local. Learning,
//! exploration and flash writes are disabled under resource pressure, and the
//! machine only ever switches among installed, explicitly authorized,
//! non-revoked, non-quarantined profiles, and only after sustained
//! degradation whose classified cause a profile change could plausibly cure.

use std::fmt::Write as _;
use std::net::SocketAddrV4;
use std::path::PathBuf;
use std::time::Duration;

use crate::applier::Platform;
use crate::bandit::{thompson_pick, Rng};
use crate::classify::{classify_evidence, Cause, Verdict};
use crate::collector::{collect, Prober};
use crate::cusum::Cusum;
use crate::events::{json_escape, EventLog, STATUS_SCHEMA};
use crate::machine::{Action, Input, Machine, MachineConfig, Mode};
use crate::profiles::Library;
use crate::resource::Pressure;
use crate::{validate_profile_id, EngineState, MIN_TRIALS_FOR_PROMOTION};

pub const FLASH_MIN_INTERVAL_S: u64 = 6 * 3600;

#[derive(Debug, Clone)]
pub struct Settings {
    pub allowed: Vec<String>,
    pub interval_s: u64,
    pub ram_state: PathBuf,
    pub flash_state: Option<PathBuf>,
    pub status_path: PathBuf,
    pub switch_margin_milli: i64,
    pub explore: bool,
}

fn parse_v4(text: &str) -> Result<SocketAddrV4, String> {
    text.trim()
        .parse::<SocketAddrV4>()
        .map_err(|_| format!("invalid IPv4 address:port '{}'", text.trim()))
}

pub fn parse_v4_list(text: &str, max: usize) -> Result<Vec<SocketAddrV4>, String> {
    let mut out = Vec::new();
    for item in text.split(',').map(str::trim).filter(|s| !s.is_empty()) {
        if out.len() >= max {
            return Err("too many probe targets".into());
        }
        out.push(parse_v4(item)?);
    }
    Ok(out)
}

pub fn parse_allowed(text: &str) -> Result<Vec<String>, String> {
    let mut out: Vec<String> = Vec::new();
    for id in text.split(',').map(str::trim).filter(|s| !s.is_empty()) {
        validate_profile_id(id).map_err(|e| format!("{id}: {e}"))?;
        if out.len() >= crate::MAX_PROFILES {
            return Err("authorized profile count exceeds configured limit".into());
        }
        if !out.iter().any(|x| x == id) {
            out.push(id.to_owned());
        }
    }
    if out.is_empty() {
        return Err("no authorized profiles were configured".into());
    }
    Ok(out)
}

impl Settings {
    /// Build settings from a key lookup (the environment in production).
    pub fn from_lookup(
        get: &dyn Fn(&str) -> Result<Option<String>, String>,
    ) -> Result<Self, String> {
        let allowed = parse_allowed(
            &get("ZGZ_ADAPTIVE_ALLOWED")?
                .ok_or("ZGZ_ADAPTIVE_ALLOWED must list authorized profiles")?,
        )?;
        let interval_s = match get("ZGZ_ADAPTIVE_INTERVAL")? {
            Some(v) => v
                .trim()
                .parse::<u64>()
                .map_err(|_| "ZGZ_ADAPTIVE_INTERVAL must be seconds")?
                .clamp(10, 3600),
            None => 60,
        };
        let path = |key: &str, default: &str| -> Result<PathBuf, String> {
            let v = get(key)?.unwrap_or_else(|| default.to_owned());
            if v.is_empty() || v.len() > 4096 || !v.starts_with('/') {
                return Err(format!("{key} must be an absolute path"));
            }
            Ok(PathBuf::from(v))
        };
        Ok(Self {
            allowed,
            interval_s,
            ram_state: path("ZGZ_ADAPTIVE_STATE", "/var/run/zirgozar/adaptive.state")?,
            flash_state: match get("ZGZ_ADAPTIVE_PERSIST")? {
                Some(v) if !v.is_empty() => Some(path("ZGZ_ADAPTIVE_PERSIST", &v)?),
                _ => None,
            },
            status_path: path(
                "ZGZ_ADAPTIVE_STATUS",
                "/var/run/zirgozar/adaptive.status.json",
            )?,
            switch_margin_milli: crate::DEFAULT_SWITCH_MARGIN_MILLI,
            explore: get("ZGZ_ADAPTIVE_EXPLORE")?.as_deref() != Some("0"),
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct Decision {
    candidate: String,
    kind: &'static str,
    confidence_milli: u16,
}

pub struct Supervisor<P: Platform> {
    pub settings: Settings,
    pub machine: Machine,
    pub state: EngineState,
    pub platform: P,
    pub events: EventLog,
    library: Option<Library>,
    library_broken: bool,
    rng: Rng,
    cusum: Cusum,
    last_verdict: Option<(Verdict, u64)>,
    decision: Option<Decision>,
    healthy_streak: u32,
    ticks: u64,
    dirty: bool,
    last_flash: Option<u64>,
    last_mode: Mode,
    managed: bool,
    last_pressure: Pressure,
}

impl<P: Platform> Supervisor<P> {
    pub fn new(settings: Settings, platform: P, state: EngineState, seed: u64) -> Self {
        let mut state = state;
        state.retain_allowed(&settings.allowed);
        Self {
            settings,
            machine: Machine::new(MachineConfig::default()),
            state,
            platform,
            events: EventLog::default(),
            library: None,
            library_broken: false,
            rng: Rng::new(seed),
            cusum: Cusum::standard(),
            last_verdict: None,
            decision: None,
            healthy_streak: 0,
            ticks: 0,
            dirty: false,
            last_flash: None,
            last_mode: Mode::Normal,
            managed: false,
            last_pressure: Pressure::Normal,
        }
    }

    /// Replace the signed library (None clears restrictions). Profiles the
    /// library revokes are dropped from learned state immediately.
    pub fn set_library(&mut self, library: Option<Library>) {
        self.library = library;
    }

    /// Mark the configured signed library as unverifiable. While broken, no
    /// profile is permitted, so the engine keeps the current connection and
    /// makes no autonomous switch (fail-closed) until a valid library loads,
    /// instead of silently dropping the library's revocations.
    pub fn set_library_broken(&mut self, broken: bool) {
        self.library_broken = broken;
    }

    pub fn permitted(&self, id: &str) -> bool {
        !self.library_broken
            && self.settings.allowed.iter().any(|a| a == id)
            && self.library.as_ref().is_none_or(|l| l.permits(id))
    }

    pub fn recover_interrupted(&mut self, now: u64) {
        match self.platform.recover() {
            Ok(true) => {
                self.events
                    .push(now, "recovered", "interrupted switch rolled back at start")
            }
            Ok(false) => {}
            Err(e) => self.events.push(now, "recover_failed", &e),
        }
    }

    pub fn is_dirty(&self) -> bool {
        self.dirty
    }

    fn pick_candidate(&mut self, now: u64, current: &str, pressure: Pressure) -> Option<Decision> {
        let mut usable: Vec<String> = Vec::new();
        let ids = self.settings.allowed.clone();
        for id in ids {
            if id != current
                && self.permitted(&id)
                && !self.machine.is_quarantined(&id, now)
                && self.platform.node_exists(&id)
            {
                usable.push(id);
            }
        }
        if usable.is_empty() {
            return None;
        }
        let skip = |id: &str| !usable.iter().any(|u| u == id);
        if let Some(best) = self.state.best_alternative(Some(current), &skip) {
            let stats = self.state.stats(&best)?;
            let conf = ((stats.successes + 1) * 1000 / (stats.trials + 2)) as u16;
            return Some(Decision {
                candidate: best,
                kind: "scored",
                confidence_milli: conf,
            });
        }
        // Exploration: only when resources are healthy, never for a profile
        // that has already shown mostly failure, and always verified/rolled
        // back by the machine before it is trusted.
        if !self.settings.explore || pressure != Pressure::Normal {
            return None;
        }
        let arms: Vec<(&str, u64, u64)> = usable
            .iter()
            .filter_map(|id| {
                let (s, t) = self
                    .state
                    .stats(id)
                    .map_or((0, 0), |st| (st.successes, st.trials));
                let untested = t < MIN_TRIALS_FOR_PROMOTION;
                let not_failing = s.saturating_mul(2) >= t;
                (untested && not_failing).then_some((id.as_str(), s, t))
            })
            .collect();
        let pick = thompson_pick(&mut self.rng, &arms)?.to_owned();
        Some(Decision {
            candidate: pick,
            kind: "explore",
            confidence_milli: 0,
        })
    }

    fn learn(&mut self, profile: &str, obs: &crate::Observation) {
        if self.state.observe(profile, obs).is_ok() {
            self.dirty = true;
        }
    }

    /// One monitoring cycle. Returns the delay until the next cycle.
    pub fn tick(&mut self, prober: &mut dyn Prober, now: u64, pressure: Pressure) -> u64 {
        self.ticks += 1;
        self.last_pressure = pressure;
        let base = self.settings.interval_s;
        if pressure == Pressure::Critical {
            self.events.push(
                now,
                "paused",
                "critical resource pressure; monitoring slowed",
            );
            return base.saturating_mul(4);
        }
        let current = match self.platform.current_node() {
            Ok(c) => c,
            Err(e) => {
                self.events.push(now, "platform_error", &e);
                return base;
            }
        };
        self.machine.adopt(current.as_deref());
        self.managed = current.as_deref().is_some_and(|c| self.permitted(c));

        let sample = collect(prober, 2);
        let Some(observation) = sample.observation.clone() else {
            self.events.push(
                now,
                "no_probe",
                "probe dependencies unavailable; nothing counted",
            );
            return base;
        };
        let verdict = classify_evidence(&sample.evidence);
        let healthy = verdict.cause == Cause::None;
        if !healthy {
            self.last_verdict = Some((verdict, now));
            self.events.push(
                now,
                "failure",
                &format!(
                    "{} confidence={}",
                    verdict.cause.as_str(),
                    verdict.confidence_milli
                ),
            );
        }
        if self.cusum.update(!healthy) {
            self.events
                .push(now, "change_point", "sustained shift in failure rate");
        }

        // Learn only attributable evidence, and only when resources allow.
        if let (true, Some(profile)) = (
            self.managed && pressure == Pressure::Normal,
            current.as_deref(),
        ) {
            if healthy || verdict.cause.profile_change_may_help() {
                self.learn(profile, &observation);
            }
        }
        self.healthy_streak = if healthy {
            self.healthy_streak.saturating_add(1)
        } else {
            0
        };

        let switchable = self.managed && !healthy && verdict.cause.profile_change_may_help();
        self.decision = None;
        let candidate = match (
            self.machine.needs_candidate() && switchable,
            current.as_deref(),
        ) {
            (true, Some(cur)) => {
                let cur = cur.to_owned();
                let d = self.pick_candidate(now, &cur, pressure);
                self.decision = d.clone();
                d.map(|d| d.candidate)
            }
            _ => None,
        };

        let mut action = self.machine.step(Input::Probe {
            now,
            healthy,
            switchable,
            candidate: candidate.as_deref(),
        });
        // Switch and rollback results feed straight back into the machine.
        for _ in 0..2 {
            match action {
                Action::None => break,
                Action::Switch { from, to } => {
                    self.events.push(
                        now,
                        "switch",
                        &format!("{} -> {to}", from.as_deref().unwrap_or("auto")),
                    );
                    match self.platform.apply_switch(from.as_deref(), &to) {
                        Ok(()) => {
                            self.machine.step(Input::Switched {
                                now,
                                ok: true,
                                config_restored: true,
                            });
                        }
                        Err(e) => {
                            self.events.push(now, "switch_failed", &e.message);
                            if e.config_restored {
                                self.events.push(
                                    now,
                                    "rollback",
                                    "configuration restored after failed switch",
                                );
                            } else {
                                self.events.push(
                                    now,
                                    "rollback_failed",
                                    "previous configuration could not be verified",
                                );
                            }
                            let fail = crate::Observation {
                                success: false,
                                latency_ms: 0,
                                loss_basis_points: 10_000,
                                failure: crate::FailureKind::Connect,
                            };
                            if pressure == Pressure::Normal {
                                self.learn(&to, &fail);
                            }
                            self.machine.step(Input::Switched {
                                now,
                                ok: false,
                                config_restored: e.config_restored,
                            });
                        }
                    }
                    action = Action::None;
                }
                Action::Rollback { to } => {
                    let result = self.platform.rollback(to.as_deref());
                    match &result {
                        Ok(()) => self.events.push(
                            now,
                            "rollback",
                            &format!("restored {}", to.as_deref().unwrap_or("auto")),
                        ),
                        Err(e) => self.events.push(now, "rollback_failed", e),
                    }
                    self.machine.step(Input::RolledBack {
                        now,
                        ok: result.is_ok(),
                    });
                    action = Action::None;
                }
            }
        }

        let mode = self.machine.mode();
        if mode != self.last_mode {
            self.events.push(
                now,
                "state",
                &format!("{} -> {}", self.last_mode.as_str(), mode.as_str()),
            );
            self.last_mode = mode;
        }
        self.next_delay(mode, pressure)
    }

    fn next_delay(&mut self, mode: Mode, pressure: Pressure) -> u64 {
        let base = self.settings.interval_s;
        let raw = match mode {
            Mode::Normal => base.saturating_mul(1 + u64::from((self.healthy_streak / 5).min(4))),
            Mode::Degraded => (base / 4).max(10),
            Mode::Failover | Mode::Verifying => 8,
            Mode::Recovering => (base / 2).max(10),
            Mode::SafeMode => base.saturating_mul(2),
        };
        let raw = if pressure == Pressure::Constrained {
            raw.saturating_mul(2)
        } else {
            raw
        };
        // +/- 20% jitter so many routers do not probe in lock-step.
        let spread = raw / 5;
        let jittered = if spread == 0 {
            raw
        } else {
            raw - spread + self.rng.below(spread * 2 + 1)
        };
        jittered.clamp(5, 3600)
    }

    pub fn status_json(&self, now: u64) -> String {
        let mut out = String::with_capacity(512);
        let _ = write!(
            out,
            "{{\"schema\":{STATUS_SCHEMA},\"engine\":\"zgz-adaptive {}\",\"mode\":\"{}\",\"active\":",
            env!("CARGO_PKG_VERSION"),
            self.machine.mode().as_str()
        );
        match self.machine.active() {
            Some(a) => {
                let _ = write!(out, "\"{}\"", json_escape(a));
            }
            None => out.push_str("null"),
        }
        let _ = write!(
            out,
            ",\"managed\":{},\"library_broken\":{},\"pressure\":\"{}\",\"uptime_s\":{now},\"ticks\":{},\"recent_failed_switches\":{}",
            self.managed,
            self.library_broken,
            self.last_pressure.as_str(),
            self.ticks,
            self.machine.recent_failures()
        );
        out.push_str(",\"decision\":");
        match &self.decision {
            Some(d) => {
                let _ = write!(
                    out,
                    "{{\"candidate\":\"{}\",\"kind\":\"{}\",\"confidence_milli\":{}}}",
                    json_escape(&d.candidate),
                    d.kind,
                    d.confidence_milli
                );
            }
            None => out.push_str("null"),
        }
        out.push_str(",\"last_failure\":");
        match &self.last_verdict {
            Some((v, at)) => {
                let _ = write!(
                    out,
                    "{{\"cause\":\"{}\",\"confidence_milli\":{},\"at\":{at}}}",
                    v.cause.as_str(),
                    v.confidence_milli
                );
            }
            None => out.push_str("null"),
        }
        out.push_str(",\"events\":[");
        let skip = self.events.len().saturating_sub(12);
        for (i, e) in self.events.iter().skip(skip).enumerate() {
            if i > 0 {
                out.push(',');
            }
            let _ = write!(
                out,
                "{{\"t\":{},\"kind\":\"{}\",\"detail\":\"{}\"}}",
                e.at,
                e.kind,
                json_escape(&e.detail)
            );
        }
        out.push_str("]}");
        out
    }

    /// Whether the flash copy is due (wear-aware: at most every six hours,
    /// never under pressure, only when something actually changed).
    pub fn flash_due(&self, now: u64, pressure: Pressure) -> bool {
        self.dirty
            && pressure == Pressure::Normal
            && self.settings.flash_state.is_some()
            && self
                .last_flash
                .is_none_or(|t| now.saturating_sub(t) >= FLASH_MIN_INTERVAL_S)
    }

    pub fn mark_flash_written(&mut self, now: u64) {
        self.last_flash = Some(now);
        self.dirty = false;
    }

    pub fn sleep_slice() -> Duration {
        Duration::from_secs(1)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::applier::ApplyError;
    use crate::classify::{Evidence, TunnelProbe};
    use std::cell::RefCell;
    use std::rc::Rc;

    #[derive(Default)]
    struct World {
        node: Option<String>,
        /// Nodes whose tunnel works.
        good: Vec<String>,
        tunnel_cause: Option<TunnelProbe>,
        route: bool,
        direct_ok: bool,
        dns: bool,
        fail_apply: bool,
        fail_restore: bool,
        probes: u32,
        unavailable: bool,
        switches: Vec<String>,
    }

    type W = Rc<RefCell<World>>;

    struct MockPlatform(W);
    struct MockProber(W);

    impl Platform for MockPlatform {
        fn current_node(&mut self) -> Result<Option<String>, String> {
            Ok(self.0.borrow().node.clone())
        }
        fn node_exists(&mut self, id: &str) -> bool {
            id != "ghost"
        }
        fn tunnel_running(&mut self) -> bool {
            true
        }
        fn apply_switch(&mut self, _from: Option<&str>, to: &str) -> Result<(), ApplyError> {
            let mut w = self.0.borrow_mut();
            if w.fail_apply {
                return Err(ApplyError {
                    message: "uci commit failed".into(),
                    config_restored: !w.fail_restore,
                });
            }
            w.node = Some(to.to_owned());
            w.switches.push(to.to_owned());
            Ok(())
        }
        fn rollback(&mut self, to: Option<&str>) -> Result<(), String> {
            let mut w = self.0.borrow_mut();
            if w.fail_restore {
                return Err("restore failed".into());
            }
            w.node = to.map(str::to_owned);
            Ok(())
        }
        fn recover(&mut self) -> Result<bool, String> {
            Ok(false)
        }
    }

    impl Prober for MockProber {
        fn route_present(&mut self) -> Option<bool> {
            Some(self.0.borrow().route)
        }
        fn dns_ok(&mut self) -> Option<bool> {
            Some(self.0.borrow().dns)
        }
        fn direct(&mut self) -> (u8, u8) {
            let ok = self.0.borrow().direct_ok;
            (2, if ok { 2 } else { 0 })
        }
        fn tunnel_once(&mut self) -> (TunnelProbe, u32) {
            let mut w = self.0.borrow_mut();
            w.probes += 1;
            if w.unavailable {
                return (TunnelProbe::Unavailable, 0);
            }
            let node = w.node.clone().unwrap_or_default();
            if w.good.contains(&node) {
                (TunnelProbe::Ok, 80)
            } else {
                (
                    w.tunnel_cause.unwrap_or(TunnelProbe::HandshakeTimeout),
                    2500,
                )
            }
        }
    }

    fn settings() -> Settings {
        Settings {
            allowed: vec!["a".into(), "b".into(), "c".into(), "ghost".into()],
            interval_s: 60,
            ram_state: "/nonexistent/state".into(),
            flash_state: Some("/nonexistent/flash".into()),
            status_path: "/nonexistent/status".into(),
            switch_margin_milli: 75,
            explore: true,
        }
    }

    fn rig(good: &[&str]) -> (W, Supervisor<MockPlatform>, MockProber) {
        let w: W = Rc::new(RefCell::new(World {
            node: Some("a".into()),
            good: good.iter().map(|s| (*s).to_owned()).collect(),
            route: true,
            direct_ok: true,
            dns: true,
            ..World::default()
        }));
        let s = Supervisor::new(
            settings(),
            MockPlatform(w.clone()),
            EngineState::default(),
            5,
        );
        (w.clone(), s, MockProber(w))
    }

    fn teach(s: &mut Supervisor<MockPlatform>, id: &str, successes: u32, failures: u32) {
        let ok = crate::Observation {
            success: true,
            latency_ms: 80,
            loss_basis_points: 0,
            failure: crate::FailureKind::None,
        };
        let bad = crate::Observation {
            success: false,
            latency_ms: 0,
            loss_basis_points: 10_000,
            failure: crate::FailureKind::Timeout,
        };
        for _ in 0..failures {
            s.state.observe(id, &bad).expect("observe");
        }
        for _ in 0..successes {
            s.state.observe(id, &ok).expect("observe");
        }
    }

    fn run_ticks(s: &mut Supervisor<MockPlatform>, p: &mut MockProber, start: u64, n: u64) -> u64 {
        let mut now = start;
        for _ in 0..n {
            let d = s.tick(p, now, Pressure::Normal);
            now += d.max(1);
        }
        now
    }

    #[test]
    fn broken_library_is_fail_closed() {
        let (_w, mut s, _p) = rig(&["a", "b"]);
        assert!(s.permitted("a"));
        s.set_library_broken(true);
        assert!(!s.permitted("a"));
        assert!(!s.permitted("b"));
        assert!(s.status_json(0).contains("\"library_broken\":true"));
        s.set_library_broken(false);
        assert!(s.permitted("a"));
        assert!(s.status_json(0).contains("\"library_broken\":false"));
    }

    #[test]
    fn healthy_connection_stays_normal_learns_and_backs_off() {
        let (_w, mut s, mut p) = rig(&["a", "b"]);
        let mut delays = Vec::new();
        let mut now = 0;
        for _ in 0..30 {
            let d = s.tick(&mut p, now, Pressure::Normal);
            delays.push(d);
            now += d;
        }
        assert_eq!(s.machine.mode(), Mode::Normal);
        assert!(
            delays.last().copied().unwrap_or(0) > delays[0],
            "{delays:?}"
        );
        assert!(delays.iter().all(|d| (5..=3600).contains(d)));
        assert_eq!(s.state.stats("a").map(|st| st.failure_streak), Some(0));
        assert!(s.is_dirty());
        assert!(s.status_json(now).contains("\"mode\":\"NORMAL\""));
    }

    #[test]
    fn degraded_active_fails_over_to_the_best_scored_candidate_and_promotes_after_verification() {
        let (w, mut s, mut p) = rig(&["b"]);
        teach(&mut s, "b", 12, 0);
        teach(&mut s, "c", 3, 3);
        run_ticks(&mut s, &mut p, 1000, 12);
        assert_eq!(w.borrow().switches, vec!["b".to_owned()]);
        assert_eq!(s.machine.mode(), Mode::Normal);
        assert_eq!(s.machine.active(), Some("b"));
        let json = s.status_json(5000);
        assert!(json.contains("\"active\":\"b\""), "{json}");
        assert!(json.contains("\"cause\":\"handshake_timeout\""), "{json}");
        assert!(s.events.count("switch") >= 1);
    }

    #[test]
    fn failed_verification_rolls_back_to_the_known_good_profile() {
        let (w, mut s, mut p) = rig(&[]);
        teach(&mut s, "b", 10, 0);
        run_ticks(&mut s, &mut p, 1000, 14);
        assert_eq!(w.borrow().node.as_deref(), Some("a"), "rolled back");
        assert!(s.events.count("rollback") >= 1);
        assert!(s.machine.is_quarantined("b", 1100));
        let json = s.status_json(10);
        assert!(json.contains("\"kind\":\"rollback\""));
    }

    #[test]
    fn repeated_failures_stay_bounded_and_retain_the_known_good_profile() {
        let (w, mut s, mut p) = rig(&[]);
        teach(&mut s, "b", 10, 0);
        teach(&mut s, "c", 10, 0);
        let mut now = 1000;
        while now < 20_000 {
            now += s.tick(&mut p, now, Pressure::Normal).max(1);
            assert_ne!(s.machine.mode(), Mode::Failover);
        }
        // Each failed verification is recorded against the candidate, so
        // profiles that fail under verification stop being recommended
        // instead of being retried forever.
        assert!(w.borrow().switches.len() <= 3, "{:?}", w.borrow().switches);
        assert_eq!(
            w.borrow().node.as_deref(),
            Some("a"),
            "known-good profile retained"
        );
        assert!(s.state.stats("b").is_some_and(|st| !st.is_promotable()));
    }

    #[test]
    fn apply_failure_and_unverifiable_restore_are_reported_and_safe() {
        let (w, mut s, mut p) = rig(&[]);
        teach(&mut s, "b", 10, 0);
        w.borrow_mut().fail_apply = true;
        run_ticks(&mut s, &mut p, 1000, 6);
        assert_eq!(s.machine.mode(), Mode::Recovering);
        assert!(s.events.count("switch_failed") >= 1);
        let (w2, mut s2, mut p2) = rig(&[]);
        teach(&mut s2, "b", 10, 0);
        {
            let mut x = w2.borrow_mut();
            x.fail_apply = true;
            x.fail_restore = true;
        }
        run_ticks(&mut s2, &mut p2, 1000, 6);
        assert_eq!(s2.machine.mode(), Mode::SafeMode);
        assert!(s2.events.count("rollback_failed") >= 1);
    }

    #[test]
    fn unavailable_probes_are_not_counted_as_failures() {
        let (w, mut s, mut p) = rig(&[]);
        w.borrow_mut().unavailable = true;
        run_ticks(&mut s, &mut p, 0, 20);
        assert_eq!(s.machine.mode(), Mode::Normal);
        assert!(s.state.stats("a").is_none(), "nothing learned");
        assert_eq!(s.events.count("failure"), 0);
        assert!(!s.is_dirty());
    }

    #[test]
    fn local_dns_service_and_upstream_failures_never_switch_profiles() {
        for setup in 0..4 {
            let (w, mut s, mut p) = rig(&[]);
            teach(&mut s, "b", 10, 0);
            {
                let mut x = w.borrow_mut();
                match setup {
                    0 => x.route = false,
                    1 => x.dns = false,
                    2 => x.tunnel_cause = Some(TunnelProbe::ServiceDown),
                    _ => x.direct_ok = false,
                }
            }
            run_ticks(&mut s, &mut p, 0, 30);
            assert!(w.borrow().switches.is_empty(), "setup {setup}");
            assert_ne!(s.machine.mode(), Mode::Failover);
        }
    }

    #[test]
    fn revoked_unknown_and_unauthorized_profiles_are_never_chosen() {
        let (w, mut s, mut p) = rig(&["b", "c"]);
        teach(&mut s, "b", 20, 0);
        teach(&mut s, "c", 8, 0);
        s.set_library(Some(Library {
            version: 1,
            key_id: "k".into(),
            revoke: vec!["b".into()],
            ..Library::default()
        }));
        run_ticks(&mut s, &mut p, 1000, 12);
        assert_eq!(
            w.borrow().switches,
            vec!["c".to_owned()],
            "revoked b skipped"
        );
        assert!(!s.permitted("b") && !s.permitted("zzz"));
        // "ghost" is authorized but not installed: never selected.
        let (w, mut s, mut p) = rig(&["ghost"]);
        s.settings.explore = false;
        teach(&mut s, "ghost", 20, 0);
        run_ticks(&mut s, &mut p, 1000, 12);
        assert!(w.borrow().switches.is_empty());
    }

    #[test]
    fn exploration_never_promotes_a_consistently_failing_profile() {
        let (w, mut s, mut p) = rig(&["c"]);
        teach(&mut s, "b", 0, 8);
        run_ticks(&mut s, &mut p, 1000, 12);
        assert_eq!(
            w.borrow().switches.first().map(String::as_str),
            Some("c"),
            "untested c explored, failing b excluded"
        );
        let (w, mut s, mut p) = rig(&["b"]);
        teach(&mut s, "b", 1, 6);
        teach(&mut s, "c", 1, 6);
        run_ticks(&mut s, &mut p, 1000, 20);
        assert!(w.borrow().switches.is_empty());
    }

    #[test]
    fn resource_pressure_pauses_probing_and_exploration() {
        let (w, mut s, mut p) = rig(&[]);
        let d = s.tick(&mut p, 0, Pressure::Critical);
        assert_eq!(w.borrow().probes, 0);
        assert!(d >= 240);
        assert_eq!(s.events.count("paused"), 1);
        // Constrained: no learning, no flash, slower cadence, no exploration.
        let (w, mut s, mut p) = rig(&["c"]);
        let mut now = 0;
        for _ in 0..12 {
            now += s.tick(&mut p, now, Pressure::Constrained);
        }
        assert!(s.state.stats("a").is_none());
        assert!(w.borrow().switches.is_empty());
        assert!(!s.flash_due(now, Pressure::Constrained));
    }

    #[test]
    fn unmanaged_active_profile_is_observed_but_never_replaced() {
        let (w, mut s, mut p) = rig(&["b"]);
        w.borrow_mut().node = Some("manual-node".into());
        teach(&mut s, "b", 10, 0);
        run_ticks(&mut s, &mut p, 0, 30);
        assert!(w.borrow().switches.is_empty());
        assert!(s.status_json(1).contains("\"managed\":false"));
        // Auto mode (no explicit node) is likewise unmanaged.
        let (w, mut s, mut p) = rig(&[]);
        w.borrow_mut().node = None;
        run_ticks(&mut s, &mut p, 0, 10);
        assert!(w.borrow().switches.is_empty());
    }

    #[test]
    fn flash_writes_are_batched() {
        let (_w, mut s, mut p) = rig(&["a"]);
        s.tick(&mut p, 0, Pressure::Normal);
        assert!(s.flash_due(0, Pressure::Normal));
        s.mark_flash_written(0);
        s.tick(&mut p, 100, Pressure::Normal);
        assert!(s.is_dirty());
        assert!(!s.flash_due(100, Pressure::Normal));
        assert!(s.flash_due(FLASH_MIN_INTERVAL_S, Pressure::Normal));
        assert!(!s.flash_due(FLASH_MIN_INTERVAL_S, Pressure::Constrained));
    }

    #[test]
    fn settings_are_validated_without_panicking() {
        let ok = |k: &str| -> Result<Option<String>, String> {
            Ok(match k {
                "ZGZ_ADAPTIVE_ALLOWED" => Some("a, b ,a".into()),
                "ZGZ_ADAPTIVE_INTERVAL" => Some("1".into()),
                _ => None,
            })
        };
        let s = Settings::from_lookup(&ok).expect("settings");
        assert_eq!(s.allowed, vec!["a", "b"]);
        assert_eq!(s.interval_s, 10, "clamped");
        let bad = |k: &str| -> Result<Option<String>, String> {
            Ok((k == "ZGZ_ADAPTIVE_ALLOWED").then(|| "../x".to_owned()))
        };
        assert!(Settings::from_lookup(&bad).is_err());
        let none = |_: &str| -> Result<Option<String>, String> { Ok(None) };
        assert!(Settings::from_lookup(&none).is_err());
        let non_utf8 =
            |_: &str| -> Result<Option<String>, String> { Err("not valid UTF-8".into()) };
        assert!(Settings::from_lookup(&non_utf8).is_err());
        assert!(parse_v4_list("1.2.3.4:443,5.6.7.8:80", 4).is_ok());
        assert!(parse_v4_list("example.com:443", 4).is_err());
        assert!(parse_v4_list("1.1.1.1:1,1.1.1.2:1,1.1.1.3:1", 2).is_err());
        let _ = Evidence {
            route_present: None,
            dns_ok: None,
            direct_attempted: 0,
            direct_ok: 0,
            tunnel: TunnelProbe::Ok,
        };
    }
}

//! The autonomous state machine and the candidate selection policy.
//!
//! `step` is a *total* pure function: every combination of inputs yields a
//! phase. A daemon that owns the router's connectivity must never wedge in an
//! undefined state, and a pure transition function is trivially testable
//! without a network.

use crate::adaptive::classify::capabilities_for_cause;
use crate::adaptive::stats::{FailureKind, ProfileStats, Rng, ScoreBreakdown};
use crate::adaptive::{EngineError, Profile, Result, MAX_PROFILES};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Phase {
    Normal,
    Degraded,
    Failover,
    Verifying,
    Recovering,
    SafeMode,
}

impl Phase {
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "NORMAL" => Some(Self::Normal),
            "DEGRADED" => Some(Self::Degraded),
            "FAILOVER" => Some(Self::Failover),
            "VERIFYING" => Some(Self::Verifying),
            "RECOVERING" => Some(Self::Recovering),
            "SAFE_MODE" => Some(Self::SafeMode),
            _ => None,
        }
    }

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

/// Guards, tuned for a 512 MB / 716 MHz device where flapping is expensive.
pub const DEGRADE_AFTER_FAILS: u16 = 2;
pub const FAILOVER_AFTER_FAILS: u16 = 3;
pub const RECOVER_AFTER_SUCCESSES: u16 = 3;
pub const NORMAL_AFTER_SUCCESSES: u16 = 5;
/// At most this many switches per degradation episode before SAFE_MODE.
pub const MAX_EPISODE_SWITCHES: u16 = 3;
pub const COOLDOWN_MS: u64 = 45_000;
pub const MIN_DWELL_MS: u64 = 20_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MachineInput {
    pub phase: Phase,
    pub fail_streak: u16,
    pub ok_streak: u16,
    pub change_point: bool,
    pub candidate_available: bool,
    /// `None` while no verification has completed yet.
    pub canary_passed: Option<bool>,
    pub rolled_back: bool,
    pub episode_switches: u16,
    pub resource_pressure: bool,
    pub in_cooldown: bool,
}

impl Default for MachineInput {
    fn default() -> Self {
        Self {
            phase: Phase::Normal,
            fail_streak: 0,
            ok_streak: 0,
            change_point: false,
            candidate_available: false,
            canary_passed: None,
            rolled_back: false,
            episode_switches: 0,
            resource_pressure: false,
            in_cooldown: false,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Transition {
    pub phase: Phase,
    pub changed: bool,
    pub reason: &'static str,
}

/// Pure, total transition function.
///
/// Safety invariants enforced here:
///  1. SAFE_MODE is only left on sustained, real successes — never optimistically.
///  2. FAILOVER is never entered without a verified, authorized candidate.
///  3. No more than `MAX_EPISODE_SWITCHES` switches per episode.
///  4. Under resource pressure, exploration is shed and the last known good is held.
///  5. A completed rollback always lands in RECOVERING, never straight in NORMAL:
///     the restored profile must re-earn trust with real observations.
pub fn step(input: &MachineInput) -> Transition {
    let phase = input.phase;

    if input.rolled_back && phase != Phase::SafeMode {
        return Transition {
            phase: Phase::Recovering,
            changed: phase != Phase::Recovering,
            reason: "rollback completed; re-verifying last known good",
        };
    }

    match phase {
        Phase::Normal => {
            if input.fail_streak >= FAILOVER_AFTER_FAILS
                && input.candidate_available
                && !input.in_cooldown
            {
                return Transition {
                    phase: Phase::Failover,
                    changed: true,
                    reason: "sustained failure with a verified candidate",
                };
            }
            if input.change_point || input.fail_streak >= DEGRADE_AFTER_FAILS {
                return Transition {
                    phase: Phase::Degraded,
                    changed: true,
                    reason: "degradation detected",
                };
            }
            Transition {
                phase: Phase::Normal,
                changed: false,
                reason: "healthy",
            }
        }

        Phase::Degraded => {
            if input.ok_streak >= RECOVER_AFTER_SUCCESSES && input.fail_streak == 0 {
                return Transition {
                    phase: Phase::Normal,
                    changed: true,
                    reason: "recovered on consecutive successes",
                };
            }
            if input.fail_streak >= FAILOVER_AFTER_FAILS {
                if !input.candidate_available {
                    return Transition {
                        phase: Phase::Degraded,
                        changed: false,
                        reason: "no verified authorized candidate; holding last known good",
                    };
                }
                if input.in_cooldown {
                    return Transition {
                        phase: Phase::Degraded,
                        changed: false,
                        reason: "cooldown or dwell active; refusing to flap",
                    };
                }
                return Transition {
                    phase: Phase::Failover,
                    changed: true,
                    reason: "failure streak reached the failover threshold",
                };
            }
            Transition {
                phase: Phase::Degraded,
                changed: false,
                reason: "still degraded",
            }
        }

        // FAILOVER is transient: it always resolves to VERIFYING (we are about
        // to apply) or back to DEGRADED / SAFE_MODE (we must not apply).
        Phase::Failover => {
            if input.resource_pressure {
                return Transition {
                    phase: Phase::Degraded,
                    changed: true,
                    reason: "resource pressure aborted the switch",
                };
            }
            if !input.candidate_available || input.in_cooldown {
                return Transition {
                    phase: Phase::Degraded,
                    changed: true,
                    reason: "candidate unavailable or cooldown active",
                };
            }
            if input.episode_switches >= MAX_EPISODE_SWITCHES {
                return Transition {
                    phase: Phase::SafeMode,
                    changed: true,
                    reason: "switch budget exhausted without stability; entering safe mode",
                };
            }
            Transition {
                phase: Phase::Verifying,
                changed: true,
                reason: "canary verification started",
            }
        }

        Phase::Verifying => match input.canary_passed {
            Some(true) => Transition {
                phase: Phase::Recovering,
                changed: true,
                reason: "canary passed; candidate promoted and confirmed under real traffic",
            },
            Some(false) => Transition {
                phase: if input.episode_switches.saturating_add(1) >= MAX_EPISODE_SWITCHES {
                    Phase::SafeMode
                } else {
                    Phase::Degraded
                },
                changed: true,
                reason: "canary failed; rolled back to last known good",
            },
            None => Transition {
                phase: Phase::Verifying,
                changed: false,
                reason: "verification in progress",
            },
        },

        Phase::Recovering => {
            if input.ok_streak >= NORMAL_AFTER_SUCCESSES && input.fail_streak == 0 {
                return Transition {
                    phase: Phase::Normal,
                    changed: true,
                    reason: "stable; back to normal",
                };
            }
            if input.fail_streak >= FAILOVER_AFTER_FAILS {
                return Transition {
                    phase: if input.candidate_available && !input.in_cooldown {
                        Phase::Failover
                    } else {
                        Phase::Degraded
                    },
                    changed: true,
                    reason: "degradation returned during recovery",
                };
            }
            Transition {
                phase: Phase::Recovering,
                changed: false,
                reason: "confirming stability",
            }
        }

        Phase::SafeMode => {
            // The "never leave the router without connectivity" guarantee: hold
            // the last known good and probe at the slowest rate.
            if input.ok_streak >= NORMAL_AFTER_SUCCESSES * 2
                && input.fail_streak == 0
                && !input.change_point
            {
                return Transition {
                    phase: Phase::Recovering,
                    changed: true,
                    reason: "sustained success in safe mode; cautiously re-entering recovery",
                };
            }
            Transition {
                phase: Phase::SafeMode,
                changed: false,
                reason: "holding last known good configuration",
            }
        }
    }
}

/// A ranked candidate for failover.
#[derive(Debug, Clone, PartialEq)]
pub struct Candidate {
    pub profile_id: String,
    pub score: i64,
    pub confidence_bp: u16,
    pub exploration: bool,
    pub matched_capability: Option<String>,
    pub breakdown: ScoreBreakdown,
}

/// Everything the policy needs, gathered once so the ranking loop allocates
/// nothing per profile.
pub struct PolicyContext<'a> {
    pub active_profile: &'a str,
    pub cause: FailureKind,
    pub total_trials: u64,
    pub margin_milli: i64,
    pub incumbent_score: i64,
    pub explore: bool,
}

/// Select the best authorized alternative.
///
/// Hard rules, in order:
///  1. Only installed, authorized, non-revoked, signature-valid profiles.
///  2. Never the currently active profile.
///  3. Never a profile with insufficient evidence — exploration cannot promote
///     a profile that has simply been tried least.
///  4. Prefer profiles whose declared capabilities address the classified cause;
///     only fall back to the whole pool when nothing matches.
///  5. Require a hysteresis margin over the incumbent before recommending a
///     switch, so two near-equal profiles cannot flap.
///
/// Returns `Ok(None)` — not an error — when no switch is justified. Holding the
/// last known good is a successful outcome.
pub fn select_candidate(
    profiles: &[Profile],
    stats: &[(String, ProfileStats)],
    context: &PolicyContext<'_>,
    rng: &mut Rng,
) -> Result<Option<Candidate>> {
    if profiles.len() > MAX_PROFILES {
        return Err(EngineError::InvalidInput("too many profiles"));
    }

    let wanted = capabilities_for_cause(context.cause);
    let mut matched: Option<Candidate> = None;
    let mut fallback: Option<Candidate> = None;

    for profile in profiles {
        if !profile.selectable() || profile.id == context.active_profile {
            continue;
        }
        let entry = stats.iter().find(|(id, _)| *id == profile.id);
        let profile_stats = match entry {
            Some((_, value)) => *value,
            None => continue, // never invented: an unknown profile has no stats
        };
        if !profile_stats.promotable() {
            continue;
        }

        let breakdown = profile_stats.score_milli(context.total_trials, context.explore);
        if breakdown.is_unseen() {
            continue;
        }

        // Hysteresis, on the DETERMINISTIC score only.
        //
        // The required margin scales with the posterior width: when two profiles
        // cannot yet be told apart statistically, a switch between them is
        // flapping, not adapting. A fixed margin alone was swamped by the
        // Thompson draw (up to ~25k milli-units against a 75-unit margin), which
        // let two identical profiles alternate forever.
        let uncertainty_margin =
            i64::try_from(profile_stats.posterior_width_ppm() / 100).unwrap_or(i64::MAX);
        let required = context
            .incumbent_score
            .saturating_add(context.margin_milli)
            .saturating_add(uncertainty_margin);

        // The comparison uses the DETERMINISTIC score, with the UCB exploration
        // bonus removed from both sides. Exploration must never be the *reason*
        // a candidate clears the hysteresis margin — otherwise a profile that is
        // simply untried outranks the working incumbent and the router flaps.
        // Exploration and Thompson sampling only order candidates that have
        // already justified themselves on measured reliability.
        let deterministic = breakdown.total.saturating_sub(breakdown.exploration_bonus);
        if deterministic <= required {
            continue;
        }

        // Thompson sampling now only breaks ties among candidates that have
        // already cleared the deterministic margin, which keeps exploration
        // honest instead of always retrying the same runner-up.
        let draw = rng.beta_ppm(profile_stats.successes, profile_stats.trials);
        let combined = breakdown
            .total
            .saturating_add(i64::try_from(draw / 40).unwrap_or(0));

        let capability = wanted
            .iter()
            .find(|wanted_capability| profile.has_capability(wanted_capability))
            .map(|value| (*value).to_string());

        let candidate = Candidate {
            profile_id: profile.id.clone(),
            score: combined,
            confidence_bp: profile_stats.confidence_bp(),
            exploration: breakdown.exploration_bonus > 100_000,
            matched_capability: capability.clone(),
            breakdown,
        };

        let slot = if capability.is_some() {
            &mut matched
        } else {
            &mut fallback
        };
        let better = match slot {
            Some(existing) => candidate.score > existing.score,
            None => true,
        };
        if better {
            *slot = Some(candidate);
        }
    }

    Ok(matched.or(fallback))
}

/// Validate that a candidate's configuration is inside its declared safe bounds
/// before anything is staged. Rejecting here is cheap; rejecting after a commit
/// costs the router its connectivity.
pub fn validate_candidate_config(profile: &Profile) -> Result<()> {
    use crate::adaptive::valid_config_value;

    if profile.config.len() > 32 {
        return Err(EngineError::InvalidInput("too many configuration keys"));
    }
    for (key, value) in &profile.config {
        if key.len() > 64 || key.is_empty() {
            return Err(EngineError::InvalidInput(
                "configuration key length out of range",
            ));
        }
        if !key.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_') {
            return Err(EngineError::InvalidInput(
                "configuration key has unsafe characters",
            ));
        }
        if !valid_config_value(value) {
            return Err(EngineError::InvalidInput(
                "configuration value rejected by validation",
            ));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::adaptive::stats::{Observation, DEFAULT_SWITCH_MARGIN_MILLI};

    fn profile(id: &str, capabilities: &[&str]) -> Profile {
        Profile {
            id: id.to_string(),
            transport: "tls-fragment".to_string(),
            backend: "xray".to_string(),
            capabilities: capabilities.iter().map(|c| (*c).to_string()).collect(),
            config: vec![("fragment".to_string(), "1".to_string())],
            authorized: true,
            revoked: false,
            installed: true,
            signature_valid: true,
        }
    }

    fn stats_with(trials: u64, successes: u64) -> ProfileStats {
        let mut stats = ProfileStats::default();
        let sample = Observation {
            success: true,
            latency_ms: 50,
            jitter_ms: 5,
            loss_basis_points: 0,
            failure: FailureKind::None,
            confidence_bp: 9_000,
        };
        let failure = Observation {
            success: false,
            failure: FailureKind::Timeout,
            ..sample
        };
        for index in 0..trials {
            let pick = if index < successes { sample } else { failure };
            stats.observe(&pick).expect("valid observation");
        }
        stats
    }

    #[test]
    fn phase_round_trips() {
        for phase in [
            Phase::Normal,
            Phase::Degraded,
            Phase::Failover,
            Phase::Verifying,
            Phase::Recovering,
            Phase::SafeMode,
        ] {
            assert_eq!(Phase::parse(phase.as_str()), Some(phase));
        }
        assert_eq!(Phase::parse("BOGUS"), None);
    }

    #[test]
    fn healthy_network_stays_normal() {
        let transition = step(&MachineInput::default());
        assert_eq!(transition.phase, Phase::Normal);
        assert!(!transition.changed);
    }

    #[test]
    fn never_enters_failover_without_a_candidate() {
        let transition = step(&MachineInput {
            phase: Phase::Degraded,
            fail_streak: 10,
            candidate_available: false,
            ..Default::default()
        });
        assert_eq!(transition.phase, Phase::Degraded);
        assert!(!transition.changed);
    }

    #[test]
    fn cooldown_prevents_flapping() {
        let transition = step(&MachineInput {
            phase: Phase::Degraded,
            fail_streak: 10,
            candidate_available: true,
            in_cooldown: true,
            ..Default::default()
        });
        assert_eq!(transition.phase, Phase::Degraded);
    }

    #[test]
    fn change_point_degrades_before_the_streak_threshold() {
        let transition = step(&MachineInput {
            phase: Phase::Normal,
            change_point: true,
            ..Default::default()
        });
        assert_eq!(transition.phase, Phase::Degraded);
    }

    #[test]
    fn switch_budget_exhaustion_enters_safe_mode() {
        let transition = step(&MachineInput {
            phase: Phase::Failover,
            candidate_available: true,
            episode_switches: MAX_EPISODE_SWITCHES,
            ..Default::default()
        });
        assert_eq!(transition.phase, Phase::SafeMode);
    }

    #[test]
    fn safe_mode_needs_sustained_success_to_leave() {
        let still_safe = step(&MachineInput {
            phase: Phase::SafeMode,
            ok_streak: NORMAL_AFTER_SUCCESSES,
            ..Default::default()
        });
        assert_eq!(still_safe.phase, Phase::SafeMode);

        let leaving = step(&MachineInput {
            phase: Phase::SafeMode,
            ok_streak: NORMAL_AFTER_SUCCESSES * 2,
            ..Default::default()
        });
        assert_eq!(leaving.phase, Phase::Recovering);

        let change_point_blocks = step(&MachineInput {
            phase: Phase::SafeMode,
            ok_streak: NORMAL_AFTER_SUCCESSES * 4,
            change_point: true,
            ..Default::default()
        });
        assert_eq!(change_point_blocks.phase, Phase::SafeMode);
    }

    #[test]
    fn rollback_lands_in_recovering_not_normal() {
        let transition = step(&MachineInput {
            phase: Phase::Verifying,
            rolled_back: true,
            ok_streak: 100,
            ..Default::default()
        });
        assert_eq!(transition.phase, Phase::Recovering);
    }

    #[test]
    fn failed_canary_with_exhausted_budget_enters_safe_mode() {
        let transition = step(&MachineInput {
            phase: Phase::Verifying,
            canary_passed: Some(false),
            episode_switches: MAX_EPISODE_SWITCHES - 1,
            ..Default::default()
        });
        assert_eq!(transition.phase, Phase::SafeMode);
    }

    #[test]
    fn resource_pressure_aborts_a_pending_switch() {
        let transition = step(&MachineInput {
            phase: Phase::Failover,
            candidate_available: true,
            resource_pressure: true,
            ..Default::default()
        });
        assert_eq!(transition.phase, Phase::Degraded);
    }

    #[test]
    fn exhaustive_transition_table_is_total() {
        // Every (phase, canary) combination must yield a phase. This is the
        // regression test for "the daemon wedged in an undefined state".
        for phase in [
            Phase::Normal,
            Phase::Degraded,
            Phase::Failover,
            Phase::Verifying,
            Phase::Recovering,
            Phase::SafeMode,
        ] {
            for canary in [None, Some(true), Some(false)] {
                for fails in [0u16, 1, 2, 3, 10, u16::MAX] {
                    let transition = step(&MachineInput {
                        phase,
                        fail_streak: fails,
                        ok_streak: fails,
                        canary_passed: canary,
                        candidate_available: fails % 2 == 0,
                        ..Default::default()
                    });
                    Phase::parse(transition.phase.as_str()).expect("phase must be representable");
                }
            }
        }
    }

    #[test]
    fn revoked_and_unauthorized_profiles_are_never_candidates() {
        let profiles = vec![
            Profile {
                revoked: true,
                ..profile("revoked", &["fragment"])
            },
            Profile {
                authorized: false,
                ..profile("unauth", &["fragment"])
            },
            Profile {
                signature_valid: false,
                ..profile("unsigned", &["fragment"])
            },
            Profile {
                installed: false,
                ..profile("missing", &["fragment"])
            },
            profile("active", &["fragment"]),
        ];
        let stats: Vec<(String, ProfileStats)> = profiles
            .iter()
            .map(|p| (p.id.clone(), stats_with(20, 19)))
            .collect();
        let context = PolicyContext {
            active_profile: "active",
            cause: FailureKind::SniBlock,
            total_trials: 100,
            margin_milli: DEFAULT_SWITCH_MARGIN_MILLI,
            incumbent_score: 0,
            explore: true,
        };
        let mut rng = Rng::new(42);
        assert_eq!(
            select_candidate(&profiles, &stats, &context, &mut rng).expect("ok"),
            None
        );
    }

    #[test]
    fn a_profile_with_insufficient_evidence_is_never_promoted() {
        let profiles = vec![profile("active", &[]), profile("thin", &["fragment"])];
        let stats = vec![
            ("active".to_string(), stats_with(20, 2)),
            ("thin".to_string(), stats_with(1, 1)),
        ];
        let context = PolicyContext {
            active_profile: "active",
            cause: FailureKind::Reset,
            total_trials: 21,
            margin_milli: DEFAULT_SWITCH_MARGIN_MILLI,
            incumbent_score: -1,
            explore: true,
        };
        let mut rng = Rng::new(7);
        assert_eq!(
            select_candidate(&profiles, &stats, &context, &mut rng).expect("ok"),
            None
        );
    }

    #[test]
    fn hysteresis_requires_a_margin_over_the_incumbent() {
        let profiles = vec![profile("active", &[]), profile("rival", &["fragment"])];
        let stats = vec![
            ("active".to_string(), stats_with(20, 15)),
            ("rival".to_string(), stats_with(20, 15)),
        ];
        let incumbent = stats_with(20, 15).score_milli(40, false).total;
        let context = PolicyContext {
            active_profile: "active",
            cause: FailureKind::Reset,
            total_trials: 40,
            margin_milli: DEFAULT_SWITCH_MARGIN_MILLI,
            incumbent_score: incumbent,
            explore: false,
        };
        let mut rng = Rng::new(1);
        // Equal reliability: without a real margin the engine must hold.
        assert_eq!(
            select_candidate(&profiles, &stats, &context, &mut rng).expect("ok"),
            None
        );
    }

    #[test]
    fn cause_matching_prefers_a_profile_that_addresses_the_cause() {
        let profiles = vec![
            profile("active", &[]),
            profile("padding", &["padding"]),
            profile("doh", &["doh", "dns_over_tunnel"]),
        ];
        let stats = vec![
            ("active".to_string(), stats_with(20, 2)),
            ("padding".to_string(), stats_with(20, 18)),
            ("doh".to_string(), stats_with(20, 16)),
        ];
        let context = PolicyContext {
            active_profile: "active",
            cause: FailureKind::Dns,
            total_trials: 60,
            margin_milli: 0,
            incumbent_score: i64::MIN / 8,
            explore: false,
        };
        let mut rng = Rng::new(3);
        let chosen = select_candidate(&profiles, &stats, &context, &mut rng)
            .expect("ok")
            .expect("a candidate must exist");
        // `padding` scores higher, but it cannot fix DNS poisoning.
        assert_eq!(chosen.profile_id, "doh");
        assert_eq!(chosen.matched_capability.as_deref(), Some("doh"));
    }

    #[test]
    fn an_unknown_profile_id_is_never_invented() {
        let profiles = vec![profile("active", &[])];
        let stats = vec![("ghost".to_string(), stats_with(30, 30))];
        let context = PolicyContext {
            active_profile: "active",
            cause: FailureKind::Unknown,
            total_trials: 30,
            margin_milli: 0,
            incumbent_score: i64::MIN / 8,
            explore: true,
        };
        let mut rng = Rng::new(5);
        assert_eq!(
            select_candidate(&profiles, &stats, &context, &mut rng).expect("ok"),
            None
        );
    }

    #[test]
    fn too_many_profiles_is_rejected() {
        let profiles: Vec<Profile> = (0..(MAX_PROFILES + 1))
            .map(|index| profile(&format!("p{index}"), &[]))
            .collect();
        let context = PolicyContext {
            active_profile: "p0",
            cause: FailureKind::Unknown,
            total_trials: 0,
            margin_milli: 0,
            incumbent_score: 0,
            explore: false,
        };
        let mut rng = Rng::new(1);
        assert_eq!(
            select_candidate(&profiles, &[], &context, &mut rng),
            Err(EngineError::InvalidInput("too many profiles"))
        );
    }

    #[test]
    fn statistically_indistinguishable_profiles_never_flap() {
        // Two profiles with identical evidence: no amount of Thompson noise may
        // promote one over the incumbent, or the router would switch forever.
        let profiles = vec![profile("active", &[]), profile("rival", &["fragment"])];
        let stats = vec![
            ("active".to_string(), stats_with(20, 15)),
            ("rival".to_string(), stats_with(20, 15)),
        ];
        let incumbent = stats_with(20, 15).score_milli(40, false).total;
        let context = PolicyContext {
            active_profile: "active",
            cause: FailureKind::Reset,
            total_trials: 40,
            margin_milli: DEFAULT_SWITCH_MARGIN_MILLI,
            incumbent_score: incumbent,
            explore: true,
        };
        // Every seed must agree: this is a property, not a lucky draw.
        for seed in 0..64u64 {
            let mut rng = Rng::new(seed);
            assert_eq!(
                select_candidate(&profiles, &stats, &context, &mut rng).expect("ok"),
                None,
                "seed {seed} promoted an indistinguishable profile"
            );
        }
    }

    #[test]
    fn exploration_bonus_alone_never_clears_the_hysteresis_margin() {
        // `untried` has one success out of one trial, so its UCB bonus is at its
        // largest and its deterministic reliability is indistinguishable from the
        // incumbent's. Promotion here would be exploration, not adaptation.
        let profiles = vec![profile("active", &[]), profile("untried", &["fragment"])];
        let stats = vec![
            ("active".to_string(), stats_with(20, 15)),
            ("untried".to_string(), stats_with(4, 3)),
        ];
        let incumbent = stats_with(20, 15).score_milli(24, true).total;
        let context = PolicyContext {
            active_profile: "active",
            cause: FailureKind::Reset,
            total_trials: 24,
            margin_milli: DEFAULT_SWITCH_MARGIN_MILLI,
            incumbent_score: incumbent,
            explore: true,
        };
        for seed in 0..32u64 {
            let mut rng = Rng::new(seed);
            assert_eq!(
                select_candidate(&profiles, &stats, &context, &mut rng).expect("ok"),
                None,
                "seed {seed} let exploration clear the hysteresis margin"
            );
        }
    }

    #[test]
    fn a_clearly_better_profile_still_wins_despite_the_uncertainty_margin() {
        let profiles = vec![profile("active", &[]), profile("rival", &["fragment"])];
        let stats = vec![
            ("active".to_string(), stats_with(20, 2)),
            ("rival".to_string(), stats_with(20, 19)),
        ];
        let incumbent = stats_with(20, 2).score_milli(40, false).total;
        let context = PolicyContext {
            active_profile: "active",
            cause: FailureKind::Reset,
            total_trials: 40,
            margin_milli: DEFAULT_SWITCH_MARGIN_MILLI,
            incumbent_score: incumbent,
            explore: true,
        };
        let mut rng = Rng::new(11);
        let chosen = select_candidate(&profiles, &stats, &context, &mut rng)
            .expect("ok")
            .expect("a clearly better profile must be selected");
        assert_eq!(chosen.profile_id, "rival");
    }

    #[test]
    fn configuration_validation_rejects_injection() {
        let good = profile("good", &[]);
        assert!(validate_candidate_config(&good).is_ok());

        let mut bad = profile("bad", &[]);
        bad.config = vec![("fragment".to_string(), "1;reboot".to_string())];
        assert!(validate_candidate_config(&bad).is_err());

        let mut bad_key = profile("badkey", &[]);
        bad_key.config = vec![("frag ment".to_string(), "1".to_string())];
        assert!(validate_candidate_config(&bad_key).is_err());

        let mut too_many = profile("toomany", &[]);
        too_many.config = (0..33)
            .map(|i| (format!("k{i}"), "1".to_string()))
            .collect();
        assert!(validate_candidate_config(&too_many).is_err());
    }
}

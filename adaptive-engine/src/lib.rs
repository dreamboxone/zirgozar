//! Local, bounded profile reliability scoring.
//!
//! This crate only scores profiles supplied by the caller. It never probes the
//! network, generates executable code, applies firewall rules, invokes a shell,
//! or changes the running tunnel. A supervisor may use its recommendation only
//! after independently validating an installed, explicitly authorized profile.

use std::collections::BTreeMap;
use std::fmt;
use std::fmt::Write as _;

pub mod adaptive;

pub mod applier;
pub mod bandit;
pub mod classify;
pub mod collector;
pub mod cusum;
pub mod events;
pub mod machine;
pub mod profiles;
pub mod resource;
pub mod store;
pub mod supervisor;

pub const MAX_PROFILES: usize = 32;
pub const MAX_TRIALS: u64 = 1_000_000;
pub const MIN_TRIALS_FOR_PROMOTION: u64 = 3;
pub const MIN_SUCCESSES_FOR_PROMOTION: u64 = 2;
pub const DEFAULT_SWITCH_MARGIN_MILLI: i64 = 75;
const EWMA_DENOMINATOR: u64 = 4;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FailureKind {
    None,
    Dns,
    Connect,
    Timeout,
    Reset,
    Http,
    Unknown,
}

impl FailureKind {
    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "none" => Some(Self::None),
            "dns" => Some(Self::Dns),
            "connect" => Some(Self::Connect),
            "timeout" => Some(Self::Timeout),
            "reset" => Some(Self::Reset),
            "http" => Some(Self::Http),
            "unknown" => Some(Self::Unknown),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Observation {
    pub success: bool,
    pub latency_ms: u32,
    pub loss_basis_points: u16,
    pub failure: FailureKind,
}

impl Observation {
    /// Validate the public observation contract before it can affect state.
    /// Successful samples have no failure cause; failed samples must carry a
    /// cause, and loss is expressed in basis points in the range 0..=10000.
    pub fn validate(&self) -> Result<(), StateError> {
        if self.loss_basis_points > 10_000
            || (self.success && self.failure != FailureKind::None)
            || (!self.success && self.failure == FailureKind::None)
        {
            return Err(StateError::InvalidObservation);
        }
        Ok(())
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ProfileStats {
    pub trials: u64,
    pub successes: u64,
    pub latency_ewma_ms: u32,
    pub loss_ewma_basis_points: u16,
    pub failure_streak: u16,
}

impl ProfileStats {
    pub fn observe(&mut self, sample: &Observation) -> Result<(), StateError> {
        sample.validate()?;
        let first_sample = self.trials == 0;
        if self.trials >= MAX_TRIALS {
            // Keep persisted state bounded and prevent integer overflow. At the
            // cap, halve counts while retaining a prior so recent outcomes can
            // continue changing the estimate.
            self.trials /= 2;
            self.successes /= 2;
        }
        self.trials = self.trials.saturating_add(1);
        if sample.success {
            self.successes = self.successes.saturating_add(1).min(self.trials);
            self.failure_streak = 0;
        } else {
            self.failure_streak = self.failure_streak.saturating_add(1);
        }
        self.latency_ewma_ms = ewma_u32(self.latency_ewma_ms, sample.latency_ms, first_sample);
        self.loss_ewma_basis_points = ewma_u16(
            self.loss_ewma_basis_points,
            sample.loss_basis_points,
            first_sample,
        );
        Ok(())
    }

    /// A profile may be *recommended* only with positive evidence: enough
    /// trials, at least two successes, a raw success rate of at least one half
    /// and no failure streak of two or more. Insufficient evidence therefore
    /// never promotes a profile, and a consistently failing one is never
    /// rescued by the exploration bonus.
    pub fn is_promotable(&self) -> bool {
        self.trials >= MIN_TRIALS_FOR_PROMOTION
            && self.successes >= MIN_SUCCESSES_FOR_PROMOTION
            && self.successes.saturating_mul(2) >= self.trials
            && self.failure_streak < 2
    }

    /// Return a deterministic fixed-point UCB score. Higher is better.
    /// Unseen profiles are excluded separately by the decision policy, so UCB
    /// exploration never causes an unverified connection to be selected.
    pub fn score_milli(&self, total_trials: u64) -> i64 {
        if self.trials == 0 {
            return i64::MIN / 4;
        }
        let reliability = ((self.successes.saturating_add(1) as u128 * 1_000_000)
            / (self.trials.saturating_add(2) as u128)) as i64;
        let reliability_confidence =
            (self.trials.saturating_mul(1000) / self.trials.saturating_add(4)) as i64;
        let reliability = reliability * reliability_confidence / 1000;

        // Latency and loss affect rank, but cannot overwhelm repeated verified
        // success. Values are capped to keep adversarial state in range.
        let latency_penalty = i64::from(self.latency_ewma_ms.min(60_000)) * 2;
        let loss_penalty = i64::from(self.loss_ewma_basis_points.min(10_000)) * 12;
        let streak_penalty = i64::from(self.failure_streak.min(20)) * 8_000;
        // Exploration only rewards profiles that have not shown failure; a
        // profile that mostly fails gets no optimism for being under-sampled.
        let exploration =
            if self.failure_streak == 0 && self.successes.saturating_mul(2) >= self.trials {
                ucb_bonus_milli(total_trials, self.trials)
            } else {
                0
            };
        reliability + exploration - latency_penalty - loss_penalty - streak_penalty
    }
}

fn ewma_u32(old: u32, sample: u32, first_sample: bool) -> u32 {
    if first_sample {
        return sample;
    }
    let old = u64::from(old);
    let sample = u64::from(sample);
    ((old * (EWMA_DENOMINATOR - 1) + sample) / EWMA_DENOMINATOR) as u32
}

fn ewma_u16(old: u16, sample: u16, first_sample: bool) -> u16 {
    if first_sample {
        return sample;
    }
    let old = u32::from(old);
    let sample = u32::from(sample);
    ((old * (EWMA_DENOMINATOR as u32 - 1) + sample) / EWMA_DENOMINATOR as u32) as u16
}

fn ucb_bonus_milli(total: u64, trials: u64) -> i64 {
    // Integer square root of a conservative UCB term, avoiding a math crate.
    // u128 intermediates prevent overflow for validated bounded observations.
    let total = total.clamp(1, MAX_TRIALS);
    let trials = trials.clamp(1, MAX_TRIALS);
    let ratio_milli = ((total.saturating_add(1) as u128 * 1000) / trials.saturating_add(1) as u128)
        .min(1_000_000) as u64;
    integer_sqrt(ratio_milli).min(10_000) as i64 * 500
}

fn integer_sqrt(value: u64) -> u64 {
    if value < 2 {
        return value;
    }
    let mut x = value;
    let mut y = x.div_ceil(2);
    while y < x {
        x = y;
        y = (x + value / x) / 2;
    }
    x
}

/// One explainable row: the evidence behind a recommendation, and the reason
/// this profile did or did not win. Read-only; it never changes state.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Explanation {
    pub profile: String,
    pub trials: u64,
    pub successes: u64,
    pub latency_ewma_ms: u32,
    pub loss_ewma_basis_points: u16,
    pub failure_streak: u16,
    pub promotable: bool,
    pub score_milli: i64,
    /// `chosen`, `kept-incumbent`, `outranked`, `insufficient-evidence`, or
    /// `untested`.
    pub verdict: &'static str,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct EngineState {
    profiles: BTreeMap<String, ProfileStats>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum StateError {
    InvalidFormat,
    InvalidProfileId,
    InvalidNumber,
    InvalidObservation,
    TooManyProfiles,
}

impl fmt::Display for StateError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidFormat => write!(f, "invalid adaptive state format"),
            Self::InvalidProfileId => write!(f, "invalid profile identifier"),
            Self::InvalidNumber => write!(f, "invalid numeric state value"),
            Self::InvalidObservation => write!(f, "inconsistent or out-of-range observation"),
            Self::TooManyProfiles => write!(f, "profile count exceeds configured limit"),
        }
    }
}

impl std::error::Error for StateError {}

impl EngineState {
    pub fn stats(&self, profile: &str) -> Option<&ProfileStats> {
        self.profiles.get(profile)
    }

    pub fn retain_allowed(&mut self, allowed: &[String]) {
        self.profiles
            .retain(|profile, _| allowed.iter().any(|candidate| candidate == profile));
    }

    pub fn observe(&mut self, profile: &str, sample: &Observation) -> Result<(), StateError> {
        validate_profile_id(profile)?;
        sample.validate()?;
        if !self.profiles.contains_key(profile) && self.profiles.len() >= MAX_PROFILES {
            return Err(StateError::TooManyProfiles);
        }
        self.profiles
            .entry(profile.to_owned())
            .or_default()
            .observe(sample)?;
        Ok(())
    }

    /// Recommend an already observed, sufficiently tested profile. `current`
    /// is retained on ties and when its score is within the hysteresis margin.
    pub fn recommend(&self, current: Option<&str>, switch_margin_milli: i64) -> Option<String> {
        let total_trials = self
            .profiles
            .values()
            .map(|stats| stats.trials)
            .fold(0_u64, u64::saturating_add);
        let current_score = current
            .and_then(|id| self.profiles.get(id))
            .filter(|stats| stats.is_promotable())
            .map(|stats| stats.score_milli(total_trials));

        let mut best: Option<(&str, i64)> = None;
        for (profile, stats) in &self.profiles {
            if !stats.is_promotable() {
                continue;
            }
            let score = stats.score_milli(total_trials);
            let is_better = match best {
                Some((_, current_best)) => score > current_best,
                None => true,
            };
            if is_better {
                best = Some((profile.as_str(), score));
            }
        }
        let (best_id, best_score) = best?;
        match (current, current_score) {
            (Some(current_id), Some(score))
                if best_id != current_id
                    && best_score <= score.saturating_add(switch_margin_milli) =>
            {
                Some(current_id.to_owned())
            }
            _ => Some(best_id.to_owned()),
        }
    }

    /// Explain the current recommendation rather than only naming it: every
    /// retained profile is reported with its evidence and a verdict saying why
    /// it did or did not win. The verdicts are derived from [`Self::recommend`],
    /// so an explanation can never disagree with the decision it describes.
    /// Rows are ordered by profile ID, so the output is diffable.
    pub fn explain(&self, current: Option<&str>, switch_margin_milli: i64) -> Vec<Explanation> {
        let total_trials = self
            .profiles
            .values()
            .map(|stats| stats.trials)
            .fold(0_u64, u64::saturating_add);
        let chosen = self.recommend(current, switch_margin_milli);
        self.profiles
            .iter()
            .map(|(profile, stats)| {
                let promotable = stats.is_promotable();
                let selected = chosen.as_deref() == Some(profile.as_str());
                let verdict = match (promotable, stats.trials, selected) {
                    (false, 0, _) => "untested",
                    (false, _, _) => "insufficient-evidence",
                    (true, _, false) => "outranked",
                    (true, _, true) if current == Some(profile.as_str()) => "kept-incumbent",
                    (true, _, true) => "chosen",
                };
                Explanation {
                    profile: profile.clone(),
                    trials: stats.trials,
                    successes: stats.successes,
                    latency_ewma_ms: stats.latency_ewma_ms,
                    loss_ewma_basis_points: stats.loss_ewma_basis_points,
                    failure_streak: stats.failure_streak,
                    promotable,
                    score_milli: stats.score_milli(total_trials),
                    verdict,
                }
            })
            .collect()
    }

    /// Best promotable profile other than `exclude`, skipping `skip`ped IDs
    /// (quarantined or revoked). Deterministic: ties resolve by profile ID.
    pub fn best_alternative(
        &self,
        exclude: Option<&str>,
        skip: &dyn Fn(&str) -> bool,
    ) -> Option<String> {
        let total_trials = self
            .profiles
            .values()
            .map(|stats| stats.trials)
            .fold(0_u64, u64::saturating_add);
        let mut best: Option<(&str, i64)> = None;
        for (profile, stats) in &self.profiles {
            if Some(profile.as_str()) == exclude || skip(profile) || !stats.is_promotable() {
                continue;
            }
            let score = stats.score_milli(total_trials);
            if best.is_none_or(|(_, current)| score > current) {
                best = Some((profile.as_str(), score));
            }
        }
        best.map(|(id, _)| id.to_owned())
    }

    /// Compact text format for tmpfs state. Unknown versions and malformed
    /// records fail closed rather than silently training on corrupt data.
    pub fn encode(&self) -> String {
        let mut out = String::from("ZGZAE1\n");
        for (id, stats) in &self.profiles {
            let _ = writeln!(
                out,
                "{}\t{}\t{}\t{}\t{}\t{}",
                id,
                stats.trials,
                stats.successes,
                stats.latency_ewma_ms,
                stats.loss_ewma_basis_points,
                stats.failure_streak
            );
        }
        out
    }

    pub fn decode(input: &str) -> Result<Self, StateError> {
        let mut lines = input.lines();
        if lines.next() != Some("ZGZAE1") {
            return Err(StateError::InvalidFormat);
        }
        let mut state = Self::default();
        for line in lines {
            if line.is_empty() {
                continue;
            }
            if state.profiles.len() >= MAX_PROFILES {
                return Err(StateError::TooManyProfiles);
            }
            let fields: Vec<&str> = line.split('\t').collect();
            if fields.len() != 6 {
                return Err(StateError::InvalidFormat);
            }
            let id = fields[0];
            validate_profile_id(id)?;
            let trials = parse_bounded(fields[1], MAX_TRIALS)?;
            let successes = parse_bounded(fields[2], trials)?;
            let latency = parse_bounded(fields[3], u64::from(u32::MAX))? as u32;
            let loss = parse_bounded(fields[4], 10_000)? as u16;
            let streak = parse_bounded(fields[5], u64::from(u16::MAX))? as u16;
            if state
                .profiles
                .insert(
                    id.to_owned(),
                    ProfileStats {
                        trials,
                        successes,
                        latency_ewma_ms: latency,
                        loss_ewma_basis_points: loss,
                        failure_streak: streak,
                    },
                )
                .is_some()
            {
                return Err(StateError::InvalidFormat);
            }
        }
        Ok(state)
    }
}

fn parse_bounded(value: &str, maximum: u64) -> Result<u64, StateError> {
    if value.is_empty() || !value.bytes().all(|byte| byte.is_ascii_digit()) {
        return Err(StateError::InvalidNumber);
    }
    let parsed = value.parse().map_err(|_| StateError::InvalidNumber)?;
    if parsed > maximum {
        return Err(StateError::InvalidNumber);
    }
    Ok(parsed)
}

pub fn validate_profile_id(profile: &str) -> Result<(), StateError> {
    if profile.is_empty()
        || profile.len() > 48
        || !profile.bytes().all(|byte| {
            byte.is_ascii_alphanumeric() || byte == b'-' || byte == b'_' || byte == b'.'
        })
        || profile.starts_with('.')
        || profile.contains("..")
    {
        return Err(StateError::InvalidProfileId);
    }
    Ok(())
}

/// Return a conservative classification of a complete observation batch.
/// A cause is emitted only when it explains a strict majority of every sample;
/// ties and mixed causes are unknown. Successful samples' failure labels are
/// ignored so inconsistent callers cannot manufacture failure evidence.
pub fn classify(samples: &[Observation]) -> FailureKind {
    let total = samples.len();
    if total == 0 {
        return FailureKind::Unknown;
    }
    let half = total / 2;
    let failures = samples.iter().filter(|sample| !sample.success).count();
    let successes = total - failures;

    if successes > half {
        return FailureKind::None;
    }
    if failures <= half || total < 3 {
        // In an even-sized batch, equal successes and failures are ambiguous;
        // for one or two observations there is not enough evidence to name a
        // cause even if every observation failed.
        return FailureKind::Unknown;
    }

    let dns = samples
        .iter()
        .filter(|sample| !sample.success && sample.failure == FailureKind::Dns)
        .count();
    let reset = samples
        .iter()
        .filter(|sample| !sample.success && sample.failure == FailureKind::Reset)
        .count();
    let timeout = samples
        .iter()
        .filter(|sample| !sample.success && sample.failure == FailureKind::Timeout)
        .count();

    if dns > half {
        FailureKind::Dns
    } else if reset > half {
        FailureKind::Reset
    } else if timeout > half {
        FailureKind::Timeout
    } else {
        FailureKind::Unknown
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn observation(success: bool, latency_ms: u32, loss: u16, failure: FailureKind) -> Observation {
        Observation {
            success,
            latency_ms,
            loss_basis_points: loss,
            failure,
        }
    }

    #[test]
    fn empty_and_invalid_state_fails_closed() {
        assert_eq!(EngineState::decode(""), Err(StateError::InvalidFormat));
        assert_eq!(
            EngineState::decode("ZGZAE1\na\tnope\t0\t0\t0\t0\n"),
            Err(StateError::InvalidNumber)
        );
        assert_eq!(
            validate_profile_id("../../tmp/run"),
            Err(StateError::InvalidProfileId)
        );
        assert_eq!(validate_profile_id(""), Err(StateError::InvalidProfileId));
        assert_eq!(
            EngineState::decode("ZGZAE1\na\t2\t3\t0\t0\t0\n"),
            Err(StateError::InvalidNumber)
        );
        assert_eq!(
            EngineState::decode("ZGZAE1\na\t1\t1\t0\t10001\t0\n"),
            Err(StateError::InvalidNumber)
        );
    }

    #[test]
    fn observes_bounded_statistics_and_round_trips() {
        let mut state = EngineState::default();
        for _ in 0..4 {
            state
                .observe("primary", &observation(true, 100, 0, FailureKind::None))
                .expect("valid id");
        }
        state
            .observe(
                "primary",
                &observation(false, 500, 1000, FailureKind::Timeout),
            )
            .expect("valid id");
        let stats = state.stats("primary").expect("known profile");
        assert_eq!(stats.trials, 5);
        assert_eq!(stats.successes, 4);
        assert_eq!(stats.latency_ewma_ms, 200);
        assert_eq!(stats.loss_ewma_basis_points, 250);
        assert_eq!(stats.failure_streak, 1);
        assert_eq!(EngineState::decode(&state.encode()), Ok(state));
    }

    #[test]
    fn zero_first_sample_is_not_mistaken_for_uninitialized_ewma() {
        let mut stats = ProfileStats::default();
        stats
            .observe(&observation(true, 0, 0, FailureKind::None))
            .expect("valid sample");
        stats
            .observe(&observation(true, 100, 400, FailureKind::None))
            .expect("valid sample");
        assert_eq!(stats.latency_ewma_ms, 25);
        assert_eq!(stats.loss_ewma_basis_points, 100);
    }

    #[test]
    fn promotes_only_repeatedly_verified_candidate_and_has_hysteresis() {
        let mut state = EngineState::default();
        for _ in 0..2 {
            state
                .observe("stable", &observation(true, 80, 0, FailureKind::None))
                .expect("id");
        }
        assert_eq!(state.recommend(Some("stable"), 0), None);
        for _ in 0..3 {
            state
                .observe("stable", &observation(true, 80, 0, FailureKind::None))
                .expect("id");
            state
                .observe("alternate", &observation(true, 100, 100, FailureKind::None))
                .expect("id");
        }
        assert_eq!(
            state.recommend(Some("stable"), DEFAULT_SWITCH_MARGIN_MILLI),
            Some("stable".to_owned())
        );
    }

    #[test]
    fn disallowed_profiles_are_removed_before_a_recommendation() {
        let mut state = EngineState::default();
        for _ in 0..4 {
            state
                .observe("allowed", &observation(true, 100, 0, FailureKind::None))
                .expect("id");
            state
                .observe(
                    "revoked",
                    &observation(false, 5000, 9000, FailureKind::Reset),
                )
                .expect("id");
        }
        state.retain_allowed(&["allowed".to_owned()]);
        assert_eq!(state.recommend(None, 0), Some("allowed".to_owned()));
        assert_eq!(state.stats("revoked"), None);
    }

    #[test]
    fn repeated_failures_lower_candidate_and_classifier_stays_uncertain() {
        let mut state = EngineState::default();
        for _ in 0..4 {
            state
                .observe("bad", &observation(false, 5000, 9000, FailureKind::Reset))
                .expect("id");
            state
                .observe("good", &observation(true, 100, 0, FailureKind::None))
                .expect("id");
        }
        assert_eq!(state.recommend(Some("bad"), 0), Some("good".to_owned()));
        assert_eq!(
            classify(&[observation(false, 1000, 1000, FailureKind::Reset)]),
            FailureKind::Unknown
        );
        assert_eq!(
            classify(&[
                observation(false, 1000, 1000, FailureKind::Reset),
                observation(false, 1000, 1000, FailureKind::Reset),
                observation(true, 100, 0, FailureKind::None),
            ]),
            FailureKind::Reset
        );
        assert_eq!(
            classify(&[
                observation(false, 1000, 1000, FailureKind::Reset),
                observation(false, 1000, 1000, FailureKind::Dns),
                observation(true, 100, 0, FailureKind::None),
                observation(true, 100, 0, FailureKind::None),
            ]),
            FailureKind::Unknown
        );
    }

    #[test]
    fn classify_requires_strict_majority_of_all_samples_and_ignores_success_labels() {
        let failed = |kind| observation(false, 1000, 1000, kind);
        let success = |misleading_kind| observation(true, 100, 0, misleading_kind);

        assert_eq!(classify(&[]), FailureKind::Unknown);
        assert_eq!(classify(&[failed(FailureKind::Dns)]), FailureKind::Unknown);
        assert_eq!(
            classify(&[failed(FailureKind::Dns), success(FailureKind::None)]),
            FailureKind::Unknown
        );
        assert_eq!(
            classify(&[
                failed(FailureKind::Reset),
                failed(FailureKind::Reset),
                success(FailureKind::None),
                success(FailureKind::None),
            ]),
            FailureKind::Unknown,
            "two failures out of four are a tie, not a majority"
        );
        assert_eq!(
            classify(&[
                failed(FailureKind::Dns),
                failed(FailureKind::Dns),
                failed(FailureKind::Dns),
                success(FailureKind::None),
            ]),
            FailureKind::Dns,
            "three consistent failures out of four are a strict majority"
        );
        assert_eq!(
            classify(&[
                failed(FailureKind::Dns),
                failed(FailureKind::Dns),
                success(FailureKind::None),
                success(FailureKind::None),
            ]),
            FailureKind::Unknown,
            "two DNS failures cannot outweigh two successes"
        );
        assert_eq!(
            classify(&[
                success(FailureKind::Dns),
                success(FailureKind::Reset),
                success(FailureKind::Timeout),
            ]),
            FailureKind::None,
            "failure labels on successes are ignored"
        );
        assert_eq!(
            classify(&[
                failed(FailureKind::Dns),
                failed(FailureKind::Reset),
                failed(FailureKind::Timeout),
                success(FailureKind::None),
            ]),
            FailureKind::Unknown,
            "mixed causes do not become a diagnosis"
        );
        assert_eq!(
            classify(&[
                failed(FailureKind::Dns),
                failed(FailureKind::Dns),
                failed(FailureKind::Reset),
                success(FailureKind::None),
            ]),
            FailureKind::Unknown,
            "a majority of failures is not enough without a majority cause"
        );
        assert_eq!(
            classify(&[
                failed(FailureKind::Timeout),
                failed(FailureKind::Timeout),
                failed(FailureKind::Timeout),
                success(FailureKind::None),
                success(FailureKind::None),
            ]),
            FailureKind::Timeout
        );
    }

    #[test]
    fn public_observation_api_rejects_inconsistent_and_out_of_range_samples() {
        let mut state = EngineState::default();
        assert_eq!(
            state.observe("p", &observation(true, 1, 0, FailureKind::Dns)),
            Err(StateError::InvalidObservation)
        );
        assert_eq!(
            state.observe("p", &observation(false, 1, 0, FailureKind::None)),
            Err(StateError::InvalidObservation)
        );
        assert_eq!(
            state.observe("p", &observation(true, 1, 10_001, FailureKind::None)),
            Err(StateError::InvalidObservation)
        );
        assert_eq!(
            state.stats("p"),
            None,
            "invalid input must not mutate state"
        );
    }

    #[test]
    fn profile_limit_and_saturating_counters_are_enforced() {
        let mut state = EngineState::default();
        for index in 0..MAX_PROFILES {
            state
                .observe(
                    &format!("p{index}"),
                    &observation(true, 1, 0, FailureKind::None),
                )
                .expect("id");
        }
        assert_eq!(
            state.observe("extra", &observation(true, 1, 0, FailureKind::None)),
            Err(StateError::TooManyProfiles)
        );
        let mut stats = ProfileStats {
            trials: MAX_TRIALS,
            successes: MAX_TRIALS,
            ..ProfileStats::default()
        };
        stats
            .observe(&observation(false, u32::MAX, 10_000, FailureKind::Unknown))
            .expect("valid bounded sample");
        assert!(stats.trials <= MAX_TRIALS);
        assert!(stats.successes <= stats.trials);
        assert!(stats.loss_ewma_basis_points <= 10_000);
    }

    #[test]
    fn explanation_agrees_with_the_recommendation_and_labels_every_profile() {
        let mut state = EngineState::default();
        for _ in 0..4 {
            state
                .observe("fast", &observation(true, 40, 0, FailureKind::None))
                .expect("id");
            state
                .observe("slow", &observation(true, 900, 500, FailureKind::None))
                .expect("id");
        }
        state
            .observe(
                "flaky",
                &observation(false, 900, 9000, FailureKind::Timeout),
            )
            .expect("id");
        state
            .observe("unseen", &observation(true, 10, 0, FailureKind::None))
            .expect("id");

        let rows = state.explain(None, DEFAULT_SWITCH_MARGIN_MILLI);
        assert_eq!(rows.len(), 4, "every retained profile is explained");
        let chosen: Vec<&str> = rows
            .iter()
            .filter(|row| row.verdict == "chosen")
            .map(|row| row.profile.as_str())
            .collect();
        assert_eq!(
            chosen,
            vec![state
                .recommend(None, DEFAULT_SWITCH_MARGIN_MILLI)
                .expect("a promotable profile")
                .as_str()],
            "exactly the recommended profile is marked chosen"
        );
        let verdict = |id: &str| {
            rows.iter()
                .find(|row| row.profile == id)
                .map(|row| row.verdict)
                .expect("profile is explained")
        };
        assert_eq!(verdict("flaky"), "insufficient-evidence");
        assert_eq!(verdict("slow"), "outranked");
        assert_eq!(verdict("unseen"), "insufficient-evidence");
        assert_eq!(chosen.len(), 1, "only one profile can be chosen");

        // The incumbent keeps the choice inside the hysteresis margin, and the
        // explanation says so instead of pretending nothing else was scored.
        let rows = state.explain(Some("slow"), i64::MAX / 2);
        assert_eq!(
            rows.iter()
                .find(|row| row.profile == "slow")
                .map(|row| row.verdict),
            Some("kept-incumbent")
        );
        assert_eq!(
            rows.iter()
                .find(|row| row.profile == "fast")
                .map(|row| row.verdict),
            Some("outranked")
        );

        // An empty state explains nothing and recommends nothing.
        assert!(EngineState::default().explain(None, 0).is_empty());
    }
}

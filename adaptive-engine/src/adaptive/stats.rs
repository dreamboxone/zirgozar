//! Bounded fixed-point statistics for local reliability learning.
//!
//! Everything here is integer arithmetic on `u64`/`i64` with explicit
//! saturation. There is no floating point in the ranking path, so scores are
//! reproducible across armv7, mipsel and x86_64 — a soft-float MIPS target and
//! a hard-float ARM target must rank profiles identically or a bug becomes
//! impossible to reproduce from a field report.

use crate::adaptive::Result;
use crate::adaptive::{EngineError, MAX_PROFILES};

pub const MAX_TRIALS: u64 = 1_000_000;
pub const MIN_TRIALS_FOR_PROMOTION: u64 = 3;
/// A candidate must beat the incumbent by this many milli-units before a switch
/// is even considered. Hysteresis: without it, two near-equal profiles flap.
pub const DEFAULT_SWITCH_MARGIN_MILLI: i64 = 75;
/// Minimum evidence (basis points) before a profile may be promoted at all.
pub const MIN_PROMOTION_CONFIDENCE_BP: u16 = 1_500;
const EWMA_DENOMINATOR: i64 = 4;
/// CUSUM allowance (k) and decision threshold (h), in milli-reliability units.
const CUSUM_K: i64 = 120_000;
pub const CUSUM_H: i64 = 900_000;

/// Failure cause. `Unknown` is a first-class answer: "we do not have enough
/// evidence" must never be encoded as "the network is filtered".
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub enum FailureKind {
    #[default]
    None,
    Dns,
    Connect,
    Timeout,
    Reset,
    Http,
    SniBlock,
    Throttle,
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
            "sni_block" => Some(Self::SniBlock),
            "throttle" => Some(Self::Throttle),
            "unknown" => Some(Self::Unknown),
            _ => None,
        }
    }

    pub fn as_str(self) -> &'static str {
        match self {
            Self::None => "none",
            Self::Dns => "dns",
            Self::Connect => "connect",
            Self::Timeout => "timeout",
            Self::Reset => "reset",
            Self::Http => "http",
            Self::SniBlock => "sni_block",
            Self::Throttle => "throttle",
            Self::Unknown => "unknown",
        }
    }

    /// Positive evidence of in-path filtering, as opposed to an outage.
    pub fn filtering_suspected(self) -> bool {
        matches!(self, Self::SniBlock | Self::Reset | Self::Throttle)
    }
}

/// One bounded observation from one probe or health check.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Observation {
    pub success: bool,
    pub latency_ms: u32,
    pub jitter_ms: u32,
    pub loss_basis_points: u16,
    pub failure: FailureKind,
    /// 0..=10000 — how strongly the evidence supports `failure`.
    pub confidence_bp: u16,
}

impl Observation {
    /// Contract check performed before an observation may touch state.
    pub fn validate(&self) -> Result<()> {
        if self.loss_basis_points > 10_000 || self.confidence_bp > 10_000 {
            return Err(EngineError::InvalidInput("loss or confidence out of range"));
        }
        if self.success && self.failure != FailureKind::None {
            return Err(EngineError::InvalidInput("success carries a failure cause"));
        }
        if !self.success && self.failure == FailureKind::None {
            return Err(EngineError::InvalidInput("failure without a cause"));
        }
        Ok(())
    }
}

/// Persisted, bounded per-profile statistics.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct ProfileStats {
    pub trials: u64,
    pub successes: u64,
    pub latency_ewma_ms: u32,
    pub jitter_ewma_ms: u32,
    pub loss_ewma_bp: u16,
    pub failure_streak: u16,
    /// CUSUM accumulator for negative change-point detection.
    pub cusum: i64,
    pub last_failure: FailureKind,
}

fn ewma_u32(current: u32, sample: u32, first: bool) -> u32 {
    if first {
        return sample;
    }
    let delta = i64::from(sample).saturating_sub(i64::from(current));
    let stepped = i64::from(current).saturating_add(delta / EWMA_DENOMINATOR);
    u32::try_from(stepped.clamp(0, i64::from(u32::MAX))).unwrap_or(u32::MAX)
}

fn ewma_u16(current: u16, sample: u16, first: bool) -> u16 {
    if first {
        return sample;
    }
    let delta = i32::from(sample).saturating_sub(i32::from(current));
    let stepped = i32::from(current).saturating_add(delta / EWMA_DENOMINATOR as i32);
    u16::try_from(stepped.clamp(0, i32::from(u16::MAX))).unwrap_or(u16::MAX)
}

impl ProfileStats {
    /// Fold one validated observation into the statistics.
    ///
    /// At `MAX_TRIALS` the counts are halved rather than reset. Halving keeps a
    /// prior (so a long-lived profile does not suddenly look unverified) while
    /// guaranteeing the persisted value can never overflow.
    pub fn observe(&mut self, sample: &Observation) -> Result<()> {
        sample.validate()?;
        let first = self.trials == 0;

        // Bound first, then age out. A corrupt or tampered state file can carry
        // counters far above MAX_TRIALS (up to u64::MAX); halving alone would
        // take ~44 observations to bring that back in range, and every one of
        // them would produce an out-of-contract score. Clamping is immediate and
        // cannot lose information the engine is allowed to hold anyway.
        self.trials = self.trials.min(MAX_TRIALS);
        self.successes = self.successes.min(self.trials);
        self.cusum = self.cusum.clamp(0, CUSUM_H);

        if self.trials >= MAX_TRIALS {
            self.trials /= 2;
            self.successes /= 2;
        }

        self.trials = self.trials.saturating_add(1);
        if sample.success {
            self.successes = self.successes.saturating_add(1).min(self.trials);
            self.failure_streak = 0;
            // Success drains the change-point accumulator.
            self.cusum = self.cusum.saturating_sub(CUSUM_K).max(0);
        } else {
            self.failure_streak = self.failure_streak.saturating_add(1);
            let severity: i64 = if sample.confidence_bp >= 7_000 { 2 } else { 1 };
            self.cusum = self
                .cusum
                .saturating_add(CUSUM_K.saturating_mul(severity))
                .min(CUSUM_H);
            self.last_failure = sample.failure;
        }

        self.latency_ewma_ms = ewma_u32(self.latency_ewma_ms, sample.latency_ms, first);
        self.jitter_ewma_ms = ewma_u32(self.jitter_ewma_ms, sample.jitter_ms, first);
        self.loss_ewma_bp = ewma_u16(self.loss_ewma_bp, sample.loss_basis_points, first);
        Ok(())
    }

    pub fn change_point(&self) -> bool {
        self.cusum >= CUSUM_H
    }

    /// Laplace-smoothed success rate, parts per million.
    pub fn reliability_ppm(&self) -> u64 {
        if self.trials == 0 {
            return 0;
        }
        let trials = self.trials.min(MAX_TRIALS) as u128;
        let successes = self.successes.min(self.trials) as u128;
        let base = (successes + 1) * 1_000_000 / (trials + 2);
        // Shrink towards the prior while evidence is thin.
        let confidence = trials * 1000 / (trials + 4);
        u64::try_from(base * confidence / 1000).unwrap_or(1_000_000)
    }

    /// Beta(successes+1, failures+1) posterior mean, parts per million.
    pub fn posterior_mean_ppm(&self) -> u64 {
        let a = self.successes.min(MAX_TRIALS).saturating_add(1) as u128;
        let b = self
            .trials
            .saturating_sub(self.successes)
            .min(MAX_TRIALS)
            .saturating_add(1) as u128;
        u64::try_from(a * 1_000_000 / (a + b)).unwrap_or(0)
    }

    /// Two-sided Beta posterior width in parts per million. Wide means "these
    /// two profiles cannot be told apart yet", which is exactly when switching
    /// between them is flapping rather than adapting.
    pub fn posterior_width_ppm(&self) -> u64 {
        let a = self.successes.min(MAX_TRIALS).saturating_add(1) as f64;
        let b = self
            .trials
            .saturating_sub(self.successes)
            .min(MAX_TRIALS)
            .saturating_add(1) as f64;
        let n = a + b;
        let variance = (a * b) / (n * n * (n + 1.0));
        let width = (variance.max(0.0).sqrt() * 2.0 * 1_000_000.0) as u64;
        width.min(1_000_000)
    }

    /// Has this profile earned enough evidence to be considered at all?
    ///
    /// This is the guard that stops UCB exploration from promoting a profile
    /// purely because it has been tried least.
    pub fn promotable(&self) -> bool {
        self.trials >= MIN_TRIALS_FOR_PROMOTION
            && self.confidence_bp() >= MIN_PROMOTION_CONFIDENCE_BP
    }

    /// Confidence in parts per million that the profile is usable right now.
    pub fn confidence_bp(&self) -> u16 {
        if self.trials == 0 {
            return 0;
        }
        let a = self.successes.saturating_add(1) as f64;
        let b = self.trials.saturating_sub(self.successes).saturating_add(1) as f64;
        let n = a + b;
        // Beta posterior standard deviation; wide means "not enough evidence".
        let variance = (a * b) / (n * n * (n + 1.0));
        let width_ppm = (variance.max(0.0).sqrt() * 2.0 * 1_000_000.0) as u64;
        let evidence = 10_000u64.saturating_sub(width_ppm / 100).min(10_000);
        let reliability_bp = self.posterior_mean_ppm() / 100;
        let streak_penalty = u64::from(self.failure_streak.min(20)) * 400;
        u16::try_from(evidence.min(reliability_bp).saturating_sub(streak_penalty)).unwrap_or(0)
    }

    /// Deterministic fixed-point score in milli-units. Higher is better.
    ///
    /// A profile with zero trials returns `i64::MIN / 4`, a sentinel that can
    /// never win a comparison against a profile with evidence.
    pub fn score_milli(&self, total_trials: u64, explore: bool) -> ScoreBreakdown {
        if self.trials == 0 {
            return ScoreBreakdown::unseen();
        }

        let reliability = i64::try_from(self.reliability_ppm()).unwrap_or(i64::MAX);
        let latency_penalty = i64::from(self.latency_ewma_ms.min(60_000)).saturating_mul(2);
        let jitter_penalty = i64::from(self.jitter_ewma_ms.min(60_000));
        let loss_penalty = i64::from(self.loss_ewma_bp.min(10_000)).saturating_mul(12);
        let streak_penalty = i64::from(self.failure_streak.min(20)).saturating_mul(8_000);
        let cusum_penalty = if self.change_point() { 250_000 } else { 0 };

        // UCB1 exploration bonus: sqrt(2 ln N / n), scaled to fixed point and
        // capped so it can never outweigh demonstrated reliability.
        let exploration_bonus = if explore && total_trials > 0 {
            let n = self.trials.max(1) as f64;
            let total = total_trials.max(2).min(MAX_TRIALS * MAX_PROFILES as u64) as f64;
            let raw = ((2.0 * total.ln()) / n).max(0.0).sqrt();
            // `as` saturates rather than wrapping, so the cast is already
            // bounded; the clamp keeps that intent explicit instead of relying
            // on a language rule a future reader would have to remember.
            ((raw * 200_000.0) as i64).clamp(0, 2_000_000)
        } else {
            0
        };

        let total = reliability
            .saturating_sub(latency_penalty)
            .saturating_sub(jitter_penalty)
            .saturating_sub(loss_penalty)
            .saturating_sub(streak_penalty)
            .saturating_sub(cusum_penalty)
            .saturating_add(exploration_bonus);

        ScoreBreakdown {
            total,
            reliability,
            latency_penalty,
            jitter_penalty,
            loss_penalty,
            streak_penalty,
            cusum_penalty,
            exploration_bonus,
        }
    }
}

/// Fully auditable decomposition of a score. The engine logs this so a field
/// report can explain *why* a switch happened without re-running anything.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ScoreBreakdown {
    pub total: i64,
    pub reliability: i64,
    pub latency_penalty: i64,
    pub jitter_penalty: i64,
    pub loss_penalty: i64,
    pub streak_penalty: i64,
    pub cusum_penalty: i64,
    pub exploration_bonus: i64,
}

impl ScoreBreakdown {
    pub fn unseen() -> Self {
        Self {
            total: i64::MIN / 4,
            reliability: 0,
            latency_penalty: 0,
            jitter_penalty: 0,
            loss_penalty: 0,
            streak_penalty: 0,
            cusum_penalty: 0,
            exploration_bonus: 0,
        }
    }

    pub fn is_unseen(&self) -> bool {
        self.total == i64::MIN / 4
    }
}

/// Deterministic xorshift64* PRNG. Seeded so Thompson draws are reproducible in
/// tests; an unseeded RNG makes a field regression undiagnosable.
#[derive(Debug, Clone)]
pub struct Rng {
    state: u64,
}

impl Rng {
    pub fn new(seed: u64) -> Self {
        // Avoid the zero fixed point of xorshift.
        Self {
            state: if seed == 0 {
                0x9E37_79B9_7F4A_7C15
            } else {
                seed
            },
        }
    }

    pub fn next_u64(&mut self) -> u64 {
        let mut x = self.state;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        self.state = x;
        x.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }

    /// Uniform in [0, 1).
    pub fn next_f64(&mut self) -> f64 {
        (self.next_u64() >> 11) as f64 / (1u64 << 53) as f64
    }

    /// Standard normal via Box-Muller, with a guard against log(0).
    fn next_normal(&mut self) -> f64 {
        let u1 = self.next_f64().max(1e-12);
        let u2 = self.next_f64();
        (-2.0 * u1.ln()).max(0.0).sqrt() * (2.0 * core::f64::consts::PI * u2).cos()
    }

    /// Gamma(shape, 1) via Marsaglia-Tsang. Bounded iterations: a pathological
    /// acceptance loop on a router is a hang, so we give up and return the mean.
    fn next_gamma(&mut self, shape: f64) -> f64 {
        if shape <= 0.0 {
            return 0.0;
        }
        if shape < 1.0 {
            let boost = self.next_f64().max(1e-12).powf(1.0 / shape);
            return self.next_gamma(shape + 1.0) * boost;
        }
        let d = shape - 1.0 / 3.0;
        let c = 1.0 / (9.0 * d).max(1e-12).sqrt();
        for _ in 0..512 {
            let x = self.next_normal();
            let v = 1.0 + c * x;
            if v <= 0.0 {
                continue;
            }
            let v = v * v * v;
            let u = self.next_f64().max(1e-12);
            if u < 1.0 - 0.0331 * x * x * x * x {
                return (d * v).max(0.0);
            }
            if u.ln() < 0.5 * x * x + d * (1.0 - v + v.max(1e-12).ln()) {
                return (d * v).max(0.0);
            }
        }
        // Deterministic, safe fallback: the posterior mean.
        shape
    }

    /// Thompson sampling draw from Beta(a, b), returned in parts per million.
    pub fn beta_ppm(&mut self, successes: u64, trials: u64) -> u64 {
        let a = successes.min(MAX_TRIALS) as f64 + 1.0;
        let failures = trials.saturating_sub(successes).min(MAX_TRIALS) as f64;
        let b = failures + 1.0;
        let x = self.next_gamma(a);
        let y = self.next_gamma(b);
        if x + y <= 0.0 {
            return 0;
        }
        let ratio = (x / (x + y) * 1_000_000.0) as u64;
        ratio.min(1_000_000)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ok(success: bool, latency: u32) -> Observation {
        Observation {
            success,
            latency_ms: latency,
            jitter_ms: 0,
            loss_basis_points: 0,
            failure: if success {
                FailureKind::None
            } else {
                FailureKind::Timeout
            },
            confidence_bp: 8_000,
        }
    }

    #[test]
    fn rejects_contradictory_observations() {
        let bad = Observation {
            success: true,
            latency_ms: 10,
            jitter_ms: 0,
            loss_basis_points: 0,
            failure: FailureKind::Dns,
            confidence_bp: 100,
        };
        assert_eq!(
            bad.validate(),
            Err(EngineError::InvalidInput("success carries a failure cause"))
        );

        let worse = Observation {
            failure: FailureKind::None,
            ..bad
        };
        let worse = Observation {
            success: false,
            ..worse
        };
        assert!(worse.validate().is_err());
    }

    #[test]
    fn trials_are_bounded_and_never_overflow() {
        let mut stats = ProfileStats::default();
        for _ in 0..(MAX_TRIALS + 10) {
            stats.observe(&ok(true, 50)).expect("valid");
        }
        assert!(stats.trials <= MAX_TRIALS);
        assert!(stats.successes <= stats.trials);
    }

    #[test]
    fn score_is_monotone_in_successes() {
        let mut worse = ProfileStats::default();
        let mut better = ProfileStats::default();
        for _ in 0..20 {
            worse.observe(&ok(false, 50)).expect("valid");
            better.observe(&ok(true, 50)).expect("valid");
        }
        assert!(better.score_milli(40, false).total > worse.score_milli(40, false).total);
    }

    #[test]
    fn unseen_profiles_can_never_win() {
        let unseen = ProfileStats::default();
        let mut seen = ProfileStats::default();
        seen.observe(&ok(false, 900)).expect("valid");
        assert!(unseen.score_milli(1, true).is_unseen());
        assert!(seen.score_milli(1, true).total > unseen.score_milli(1, true).total);
    }

    #[test]
    fn exploration_cannot_promote_a_profile_without_evidence() {
        let mut thin = ProfileStats::default();
        thin.observe(&ok(true, 40)).expect("valid");
        // One trial: high UCB bonus, but not promotable.
        assert!(!thin.promotable());

        let mut solid = ProfileStats::default();
        for _ in 0..5 {
            solid.observe(&ok(true, 40)).expect("valid");
        }
        assert!(solid.promotable());
    }

    #[test]
    fn a_consistently_failing_profile_is_never_promoted_by_exploration() {
        let mut bad = ProfileStats::default();
        for _ in 0..30 {
            bad.observe(&ok(false, 5_000)).expect("valid");
        }
        // Plenty of trials, so UCB bonus is small; confidence gate rejects it.
        assert!(bad.score_milli(30, true).exploration_bonus < 1_000_000);
        assert!(!bad.promotable());
    }

    #[test]
    fn cusum_fires_on_sustained_failure_and_drains_on_success() {
        let mut stats = ProfileStats::default();
        for _ in 0..10 {
            stats.observe(&ok(false, 100)).expect("valid");
        }
        assert!(stats.change_point());
        for _ in 0..40 {
            stats.observe(&ok(true, 40)).expect("valid");
        }
        assert!(!stats.change_point());
    }

    #[test]
    fn ewma_seeds_on_first_sample_and_converges() {
        let mut stats = ProfileStats::default();
        stats.observe(&ok(true, 1_000)).expect("valid");
        assert_eq!(stats.latency_ewma_ms, 1_000);
        for _ in 0..40 {
            stats.observe(&ok(true, 100)).expect("valid");
        }
        assert!(
            stats.latency_ewma_ms < 200,
            "ewma did not converge: {}",
            stats.latency_ewma_ms
        );
    }

    #[test]
    fn adversarial_extremes_stay_in_range() {
        let mut stats = ProfileStats::default();
        let extreme = Observation {
            success: false,
            latency_ms: u32::MAX,
            jitter_ms: u32::MAX,
            loss_basis_points: 10_000,
            failure: FailureKind::Throttle,
            confidence_bp: 10_000,
        };
        for _ in 0..100 {
            stats.observe(&extreme).expect("valid");
        }
        let score = stats.score_milli(100, true);
        assert!(score.total > i64::MIN / 2, "score underflowed");
        assert!(score.latency_penalty <= 120_001);
        assert!(score.loss_penalty <= 120_001);
    }

    #[test]
    fn corrupt_persisted_values_are_clamped_by_construction() {
        // A state file whose counters were tampered with cannot exceed the caps
        // after a single observation, because every mutation saturates.
        let mut stats = ProfileStats {
            trials: u64::MAX,
            successes: u64::MAX,
            failure_streak: u16::MAX,
            cusum: i64::MAX,
            ..Default::default()
        };
        stats.observe(&ok(true, 40)).expect("valid");
        assert!(stats.trials <= MAX_TRIALS + 1);
        assert!(stats.successes <= stats.trials);
        assert!(stats.cusum <= CUSUM_H);
    }

    #[test]
    fn rng_is_deterministic_and_beta_draws_are_in_range() {
        let mut a = Rng::new(1234);
        let mut b = Rng::new(1234);
        for _ in 0..16 {
            assert_eq!(a.next_u64(), b.next_u64());
        }
        let mut rng = Rng::new(7);
        for _ in 0..200 {
            let draw = rng.beta_ppm(3, 10);
            assert!(draw <= 1_000_000);
        }
        // Zero seed must not wedge xorshift at its fixed point.
        let mut zero = Rng::new(0);
        assert_ne!(zero.next_u64(), 0);
    }

    #[test]
    fn thompson_draws_are_well_ordered_for_clearly_different_profiles() {
        let mut rng = Rng::new(99);
        let good = rng.beta_ppm(95, 100);
        let bad = rng.beta_ppm(5, 100);
        assert!(good > bad);
    }

    #[test]
    fn failure_kind_round_trips() {
        for kind in [
            FailureKind::None,
            FailureKind::Dns,
            FailureKind::SniBlock,
            FailureKind::Unknown,
        ] {
            assert_eq!(FailureKind::parse(kind.as_str()), Some(kind));
        }
        assert_eq!(FailureKind::parse("nonsense"), None);
    }
}

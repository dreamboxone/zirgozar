//! Thompson sampling over Beta posteriors (real posterior sampling).
//!
//! Each arm has a Beta(successes + 1, failures + 1) posterior. Sampling uses
//! exact Gamma sums for small shapes and a bounded normal approximation
//! for large ones (less accurate for highly skewed posteriors). The generator is a seedable xorshift64*, so
//! tests are deterministic. Used only to *order exploration candidates*; the
//! machine still requires verification before any promotion.

pub struct Rng(u64);

impl Rng {
    pub fn new(seed: u64) -> Self {
        Self(if seed == 0 {
            0x9E37_79B9_7F4A_7C15
        } else {
            seed
        })
    }

    pub fn next_u64(&mut self) -> u64 {
        let mut x = self.0;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        self.0 = x;
        x.wrapping_mul(0x2545_F491_4F6C_DD1D)
    }

    /// Uniform in the open interval (0, 1).
    pub fn unit(&mut self) -> f64 {
        unit_from_bits(self.next_u64())
    }

    /// Uniform integer in 0..bound (bound > 0), modulo bias negligible here.
    pub fn below(&mut self, bound: u64) -> u64 {
        if bound == 0 {
            0
        } else {
            self.next_u64() % bound
        }
    }
}

// 52 rather than 53 bits: with 53, MAX + 0.5 rounds up to 2^53,
// producing 1.0, contrary to the open-interval contract.
fn unit_from_bits(bits: u64) -> f64 {
    ((bits >> 12) as f64 + 0.5) / (1_u64 << 52) as f64
}

fn gamma_int(rng: &mut Rng, shape: u64) -> f64 {
    let mut sum = 0.0;
    for _ in 0..shape {
        sum -= rng.unit().ln();
    }
    sum
}

/// Sample Beta(alpha, beta) for alpha, beta >= 1.
pub fn sample_beta(rng: &mut Rng, alpha: u64, beta: u64) -> f64 {
    let alpha = alpha.max(1);
    let beta = beta.max(1);
    let n = alpha.saturating_add(beta);
    if n <= 64 {
        let a = gamma_int(rng, alpha);
        let b = gamma_int(rng, beta);
        return a / (a + b);
    }
    let (a, b) = (alpha as f64, beta as f64);
    let nf = a + b;
    let mean = a / nf;
    let sd = (a * b / (nf * nf * (nf + 1.0))).sqrt();
    let u1 = rng.unit();
    let u2 = rng.unit();
    let z = (-2.0 * u1.ln()).sqrt() * (2.0 * std::f64::consts::PI * u2).cos();
    (mean + sd * z).clamp(0.0, 1.0)
}

/// One arm: (id, successes, trials). Returns the arm with the highest sample.
pub fn thompson_pick<'a>(rng: &mut Rng, arms: &[(&'a str, u64, u64)]) -> Option<&'a str> {
    let mut best: Option<(&'a str, f64)> = None;
    for &(id, successes, trials) in arms {
        let successes = successes.min(trials);
        let sample = sample_beta(
            rng,
            successes.saturating_add(1),
            (trials - successes).saturating_add(1),
        );
        if best.is_none_or(|(_, b)| sample > b) {
            best = Some((id, sample));
        }
    }
    best.map(|(id, _)| id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn beta_samples_stay_in_unit_interval_and_track_the_mean() {
        let mut rng = Rng::new(7);
        for (a, b) in [(1, 1), (2, 9), (30, 3), (500, 100), (1_000_000, 1)] {
            let mut sum = 0.0;
            for _ in 0..2000 {
                let x = sample_beta(&mut rng, a, b);
                assert!((0.0..=1.0).contains(&x), "{a},{b}: {x}");
                sum += x;
            }
            let mean = sum / 2000.0;
            let expected = a as f64 / (a + b) as f64;
            assert!(
                (mean - expected).abs() < 0.03,
                "{a},{b}: {mean} vs {expected}"
            );
        }
    }

    #[test]
    fn strong_evidence_wins_far_more_often_and_pick_is_deterministic() {
        let arms = [("good", 48, 50), ("bad", 3, 50), ("new", 0, 0)];
        let mut wins = [0_u32; 3];
        let mut rng = Rng::new(42);
        for _ in 0..1000 {
            match thompson_pick(&mut rng, &arms) {
                Some("good") => wins[0] += 1,
                Some("bad") => wins[1] += 1,
                Some("new") => wins[2] += 1,
                other => panic!("unexpected pick {other:?}"),
            }
        }
        assert!(wins[0] > wins[2] && wins[2] > wins[1], "{wins:?}");
        let mut a = Rng::new(9);
        let mut b = Rng::new(9);
        assert_eq!(thompson_pick(&mut a, &arms), thompson_pick(&mut b, &arms));
        assert_eq!(thompson_pick(&mut a, &[]), None);
    }

    #[test]
    fn uniform_endpoints_are_strictly_open() {
        for bits in [0, 1, u64::MAX - 1, u64::MAX] {
            let x = unit_from_bits(bits);
            assert!(x > 0.0 && x < 1.0, "{bits}: {x}");
        }
    }

    #[test]
    fn maximal_counters_do_not_panic_or_bias_equal_arms_to_one() {
        let mut rng = Rng::new(17);
        let x = sample_beta(&mut rng, u64::MAX, u64::MAX);
        assert!((x - 0.5).abs() < 0.001, "{x}");
        for successes in [0, 1, u64::MAX - 1, u64::MAX] {
            assert_eq!(
                thompson_pick(&mut rng, &[("x", successes, u64::MAX)]),
                Some("x")
            );
        }
    }

    #[test]
    fn zero_seed_and_degenerate_counts_are_safe() {
        let mut rng = Rng::new(0);
        assert_ne!(rng.next_u64(), 0);
        let x = sample_beta(&mut rng, 0, 0);
        assert!((0.0..=1.0).contains(&x));
        assert_eq!(rng.below(0), 0);
        // successes > trials is clamped rather than underflowing.
        assert!(thompson_pick(&mut rng, &[("x", 9, 3)]).is_some());
    }
}

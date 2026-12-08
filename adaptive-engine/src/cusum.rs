//! One-sided CUSUM change-point detector in integer arithmetic.
//!
//! Fed with failure indicators (0 = success, 1000 = failure). The statistic
//! accumulates only the excess over the expected failure rate plus slack `k`,
//! so isolated failures decay while a sustained shift raises an alarm.

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Cusum {
    target_milli: i32,
    slack_milli: i32,
    threshold_milli: i32,
    sum: i32,
}

impl Cusum {
    pub fn new(target_milli: i32, slack_milli: i32, threshold_milli: i32) -> Self {
        Self {
            target_milli: target_milli.clamp(0, 1000),
            slack_milli: slack_milli.clamp(0, 1000),
            threshold_milli: threshold_milli.clamp(1, 1_000_000),
            sum: 0,
        }
    }

    /// Defaults: 10% expected failures, 20% slack, alarm after ~3 net failures.
    pub fn standard() -> Self {
        Self::new(100, 200, 2000)
    }

    pub fn update(&mut self, failed: bool) -> bool {
        let x = if failed { 1000 } else { 0 };
        self.sum = self
            .sum
            .saturating_add(x - self.target_milli - self.slack_milli)
            .clamp(0, self.threshold_milli.saturating_mul(2));
        if self.sum >= self.threshold_milli {
            self.sum = 0;
            true
        } else {
            false
        }
    }

    pub fn reset(&mut self) {
        self.sum = 0;
    }

    pub fn value(&self) -> i32 {
        self.sum
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn isolated_failures_never_alarm() {
        let mut c = Cusum::standard();
        for i in 0..10_000 {
            assert!(!c.update(i % 10 == 0), "alarm at {i}");
        }
    }

    #[test]
    fn a_sustained_shift_alarms_quickly_and_resets() {
        let mut c = Cusum::standard();
        let mut alarm_at = None;
        for i in 0..20 {
            if c.update(true) {
                alarm_at = Some(i);
                break;
            }
        }
        assert_eq!(alarm_at, Some(2));
        assert_eq!(c.value(), 0);
    }

    #[test]
    fn statistic_is_bounded_and_recovers() {
        let mut c = Cusum::new(0, 0, 1_000_000_000);
        for _ in 0..10_000 {
            c.update(true);
        }
        assert!(c.value() <= 2_000_000);
        let mut c = Cusum::standard();
        c.update(true);
        c.update(true);
        for _ in 0..5 {
            c.update(false);
        }
        assert_eq!(c.value(), 0);
        c.reset();
    }
}

//! Deterministic adversarial and boundary tests for the scorer.

use zirgozar_adaptive_engine::{
    EngineState, FailureKind, Observation, ProfileStats, MAX_PROFILES, MAX_TRIALS,
    MIN_TRIALS_FOR_PROMOTION,
};

fn ok(latency: u32) -> Observation {
    Observation {
        success: true,
        latency_ms: latency,
        loss_basis_points: 0,
        failure: FailureKind::None,
    }
}

fn bad(kind: FailureKind) -> Observation {
    Observation {
        success: false,
        latency_ms: 0,
        loss_basis_points: 10_000,
        failure: kind,
    }
}

fn feed(state: &mut EngineState, id: &str, successes: u32, failures: u32) {
    for _ in 0..failures {
        state
            .observe(id, &bad(FailureKind::Timeout))
            .expect("observe");
    }
    for _ in 0..successes {
        state.observe(id, &ok(80)).expect("observe");
    }
}

#[test]
fn extreme_values_never_overflow_or_panic() {
    let mut stats = ProfileStats::default();
    let extreme = Observation {
        success: true,
        latency_ms: u32::MAX,
        loss_basis_points: 10_000,
        failure: FailureKind::None,
    };
    for _ in 0..50 {
        stats.observe(&extreme).expect("observe");
    }
    for total in [0, 1, MAX_TRIALS, u64::MAX] {
        let _ = stats.score_milli(total);
    }
    stats.trials = u64::MAX;
    stats.successes = u64::MAX;
    stats.failure_streak = u16::MAX;
    stats.latency_ewma_ms = u32::MAX;
    stats.loss_ewma_basis_points = u16::MAX;
    let _ = stats.score_milli(u64::MAX);
    assert_eq!(ProfileStats::default().score_milli(10), i64::MIN / 4);
}

#[test]
fn trial_cap_halves_counts_and_keeps_successes_bounded() {
    let mut stats = ProfileStats {
        trials: MAX_TRIALS,
        successes: MAX_TRIALS,
        ..ProfileStats::default()
    };
    stats.observe(&bad(FailureKind::Reset)).expect("observe");
    assert!(stats.trials <= MAX_TRIALS / 2 + 1);
    assert!(stats.successes <= stats.trials);
    assert_eq!(stats.failure_streak, 1);
}

#[test]
fn score_is_monotonic_in_success_and_failure_evidence() {
    let mut previous = i64::MIN;
    for successes in 0..40_u64 {
        let stats = ProfileStats {
            trials: 40,
            successes,
            latency_ewma_ms: 100,
            ..ProfileStats::default()
        };
        let score = stats.score_milli(80);
        assert!(score >= previous, "more successes must never score lower");
        previous = score;
    }
    let mut previous = i64::MAX;
    for streak in 0..30_u16 {
        let stats = ProfileStats {
            trials: 30,
            successes: 25,
            failure_streak: streak,
            ..ProfileStats::default()
        };
        let score = stats.score_milli(60);
        assert!(
            score <= previous,
            "longer failure streaks must never score higher"
        );
        previous = score;
    }
    let slow = ProfileStats {
        trials: 20,
        successes: 20,
        latency_ewma_ms: 3000,
        ..ProfileStats::default()
    };
    let fast = ProfileStats {
        latency_ewma_ms: 50,
        ..slow.clone()
    };
    assert!(fast.score_milli(40) > slow.score_milli(40));
    let lossy = ProfileStats {
        loss_ewma_basis_points: 5000,
        ..fast.clone()
    };
    assert!(fast.score_milli(40) > lossy.score_milli(40));
}

#[test]
fn ewma_converges_toward_new_behaviour_without_overshoot() {
    let mut stats = ProfileStats::default();
    stats.observe(&ok(1000)).expect("observe");
    assert_eq!(stats.latency_ewma_ms, 1000);
    for _ in 0..60 {
        stats.observe(&ok(100)).expect("observe");
    }
    assert!(
        (100..=101).contains(&stats.latency_ewma_ms),
        "{}",
        stats.latency_ewma_ms
    );
}

#[test]
fn minimum_evidence_is_required_for_any_recommendation() {
    let mut state = EngineState::default();
    feed(&mut state, "a", MIN_TRIALS_FOR_PROMOTION as u32 - 1, 0);
    assert_eq!(
        state.recommend(None, 75),
        None,
        "two successes are not enough"
    );
    feed(&mut state, "a", 1, 0);
    assert_eq!(state.recommend(None, 75).as_deref(), Some("a"));
}

#[test]
fn a_mostly_failing_profile_is_never_recommended_even_when_under_sampled() {
    let mut state = EngineState::default();
    feed(&mut state, "good", 15, 0);
    // Few trials means a big exploration bonus; it must not rescue failures.
    feed(&mut state, "flaky", 2, 3);
    feed(&mut state, "dead", 0, 3);
    assert_eq!(state.recommend(None, 75).as_deref(), Some("good"));
    assert_eq!(state.recommend(Some("flaky"), 75).as_deref(), Some("good"));
    assert_eq!(state.best_alternative(Some("good"), &|_| false), None);
    let mut only_bad = EngineState::default();
    feed(&mut only_bad, "dead", 0, 10);
    feed(&mut only_bad, "flaky", 3, 5);
    assert_eq!(only_bad.recommend(None, 75), None);
}

#[test]
fn hysteresis_ties_and_streak_handling() {
    let mut state = EngineState::default();
    feed(&mut state, "a", 10, 0);
    feed(&mut state, "b", 10, 0);
    assert_eq!(
        state.recommend(Some("b"), 75).as_deref(),
        Some("b"),
        "tie keeps the current profile"
    );
    assert_eq!(
        state.recommend(None, 75).as_deref(),
        Some("a"),
        "tie without current is deterministic"
    );
    // One transient failure on the current profile is tolerated.
    state
        .observe("b", &bad(FailureKind::Timeout))
        .expect("observe");
    assert_eq!(state.recommend(Some("b"), 100_000).as_deref(), Some("b"));
    // Two in a row disqualify it regardless of the margin.
    state
        .observe("b", &bad(FailureKind::Timeout))
        .expect("observe");
    assert_eq!(state.recommend(Some("b"), 1_000_000).as_deref(), Some("a"));
}

#[test]
fn revoked_profiles_disappear_and_the_table_is_bounded() {
    let mut state = EngineState::default();
    feed(&mut state, "revoked", 30, 0);
    feed(&mut state, "kept", 5, 0);
    state.retain_allowed(&["kept".to_owned()]);
    assert_eq!(state.recommend(None, 75).as_deref(), Some("kept"));
    assert!(state.stats("revoked").is_none());
    let mut state = EngineState::default();
    for i in 0..MAX_PROFILES {
        state.observe(&format!("p{i}"), &ok(1)).expect("observe");
    }
    assert!(state.observe("one-too-many", &ok(1)).is_err());
}

#[test]
fn corrupted_persistent_state_is_rejected_not_trusted() {
    let valid = {
        let mut s = EngineState::default();
        feed(&mut s, "a", 4, 1);
        s.encode()
    };
    assert!(EngineState::decode(&valid).is_ok());
    for corrupt in [
        String::new(),
        "ZGZAE2\n".into(),
        valid.replace("ZGZAE1", "garbage"),
        format!("{valid}a\t1\n"),
        format!("{valid}b\t5\t9\t1\t1\t0\n"),
        format!("{valid}../x\t1\t1\t1\t1\t0\n"),
        format!("{valid}c\t99999999999999999999\t1\t1\t1\t0\n"),
        format!("{valid}c\t1\t1\t1\t20000\t0\n"),
        "ZGZAE1\na\t1\t1\t1\t1\t0\na\t1\t1\t1\t1\t0\n".into(),
    ] {
        assert!(
            EngineState::decode(&corrupt).is_err(),
            "accepted: {corrupt:?}"
        );
    }
}

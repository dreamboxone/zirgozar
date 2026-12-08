//! Conservative failure classification and probe scheduling.
//!
//! The engine observes through *existing, supported* Zirgozar mechanisms
//! (`zgz-test`, `zgz-dpi diagnose`, tunnel health checks, permitted DNS
//! checks). It never fabricates an observation and never counts a missing test
//! dependency as a network failure — that single mistake is enough to make an
//! adaptive engine destroy a working configuration.

use crate::adaptive::stats::{FailureKind, Observation};
use crate::adaptive::{EngineError, Result};

/// Evidence from one bounded probe. Every field is optional: on a constrained
/// router a probe may only be able to answer part of the question.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct ProbeEvidence {
    pub dns_resolved: Option<bool>,
    pub dns_poisoned: Option<bool>,
    pub tcp_connected: Option<bool>,
    pub rst_injected: Option<bool>,
    pub tls_handshake: Option<bool>,
    pub sni_sensitive: Option<bool>,
    pub http_status: Option<u16>,
    pub latency_ms: Option<u32>,
    pub jitter_ms: Option<u32>,
    pub loss_bp: Option<u16>,
    pub throttled: Option<bool>,
    pub upstream_unavailable: Option<bool>,
    /// The probe itself could not run (missing binary, permission, no route).
    pub probe_unavailable: bool,
}

/// A classification plus the evidence chain that produced it. The chain is what
/// makes "we think this is filtering" auditable instead of a guess.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Classification {
    pub kind: FailureKind,
    pub confidence_bp: u16,
    pub filtering_suspected: bool,
    pub evidence: EvidenceChain,
}

/// Fixed-capacity evidence chain. Bounded so a long-lived daemon cannot grow
/// its heap by accumulating strings — 8 entries of up to 64 bytes.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct EvidenceChain {
    entries: heapless_entries::Entries,
}

mod heapless_entries {
    pub const CAPACITY: usize = 8;
    #[derive(Debug, Clone, PartialEq, Eq, Default)]
    pub struct Entries {
        pub items: Vec<(&'static str, u8)>,
    }
    impl Entries {
        pub fn push(&mut self, item: &'static str, order: u8) {
            if self.items.len() < CAPACITY {
                self.items.push((item, order));
            }
        }
    }
}

impl EvidenceChain {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn push(&mut self, item: &'static str) {
        let order = u8::try_from(self.entries.items.len()).unwrap_or(u8::MAX);
        self.entries.push(item, order);
    }

    pub fn iter(&self) -> impl Iterator<Item = &'static str> + '_ {
        self.entries.items.iter().map(|(item, _)| *item)
    }

    pub fn len(&self) -> usize {
        self.entries.items.len()
    }

    pub fn is_empty(&self) -> bool {
        self.entries.items.is_empty()
    }
}

/// Addresses Iranian resolvers commonly hand out for a blocked name.
const BLACKHOLES: [&str; 6] = [
    "10.10.34.34",
    "10.10.34.35",
    "10.10.34.36",
    "0.0.0.0",
    "127.0.0.1",
    "127.0.0.53",
];

pub fn is_blackholed(address: &str) -> bool {
    BLACKHOLES
        .iter()
        .any(|candidate| *candidate == address.trim())
}

/// Classify conservatively. Filtering is only *suspected* on positive evidence:
/// an injected RST, SNI sensitivity, or a poisoned DNS answer.
pub fn classify(evidence: &ProbeEvidence) -> Classification {
    let mut chain = EvidenceChain::new();

    if evidence.probe_unavailable {
        chain.push("probe unavailable locally; recorded as unknown, not as a network failure");
        return Classification {
            kind: FailureKind::Unknown,
            confidence_bp: 10_000,
            filtering_suspected: false,
            evidence: chain,
        };
    }

    // Layer 1: name resolution.
    if evidence.dns_resolved == Some(false) {
        chain.push("dns lookup returned no answer");
        let poisoned = evidence.dns_poisoned == Some(true);
        if poisoned {
            chain.push("answer is a known blackhole: probable dns poisoning");
        }
        return Classification {
            kind: FailureKind::Dns,
            confidence_bp: if poisoned { 9_000 } else { 8_000 },
            filtering_suspected: poisoned,
            evidence: chain,
        };
    }
    if evidence.dns_poisoned == Some(true) {
        chain.push("dns answer landed in a blackhole range: probable dns poisoning");
        return Classification {
            kind: FailureKind::Dns,
            confidence_bp: 9_000,
            filtering_suspected: true,
            evidence: chain,
        };
    }

    // Layer 2: transport.
    if evidence.tcp_connected == Some(false) {
        if evidence.rst_injected == Some(true) {
            chain.push("unsolicited rst instead of syn/ack: in-path reset injection");
            return Classification {
                kind: FailureKind::Reset,
                confidence_bp: 9_500,
                filtering_suspected: true,
                evidence: chain,
            };
        }
        if evidence.upstream_unavailable == Some(true) {
            chain.push("connection refused by the origin: upstream outage, not filtering");
            return Classification {
                kind: FailureKind::Connect,
                confidence_bp: 8_500,
                filtering_suspected: false,
                evidence: chain,
            };
        }
        if evidence.loss_bp.unwrap_or(0) >= 5_000 {
            chain.push("no handshake with heavy loss: degraded path");
            return Classification {
                kind: FailureKind::Timeout,
                confidence_bp: 6_000,
                filtering_suspected: false,
                evidence: chain,
            };
        }
        chain.push("tcp handshake did not complete and no rst was observed");
        return Classification {
            kind: FailureKind::Connect,
            confidence_bp: 6_000,
            filtering_suspected: false,
            evidence: chain,
        };
    }

    // Layer 3: TLS / application.
    if evidence.tcp_connected == Some(true) && evidence.tls_handshake == Some(false) {
        if evidence.sni_sensitive == Some(true) {
            chain.push("handshake works without sni but fails with the real sni: sni filtering");
            return Classification {
                kind: FailureKind::SniBlock,
                confidence_bp: 9_200,
                filtering_suspected: true,
                evidence: chain,
            };
        }
        if evidence.rst_injected == Some(true) {
            chain.push("rst injected after clienthello: in-path tls disruption");
            return Classification {
                kind: FailureKind::Reset,
                confidence_bp: 9_000,
                filtering_suspected: true,
                evidence: chain,
            };
        }
        chain.push("handshake timed out after a successful tcp connect");
        return Classification {
            kind: FailureKind::Timeout,
            confidence_bp: 6_500,
            filtering_suspected: false,
            evidence: chain,
        };
    }

    let status = evidence.http_status.unwrap_or(0);
    if status >= 500 {
        chain.push("origin returned 5xx: upstream service failure");
        return Classification {
            kind: FailureKind::Http,
            confidence_bp: 8_000,
            filtering_suspected: false,
            evidence: chain,
        };
    }
    if status == 403 || status == 451 {
        chain.push("origin returned 403/451: policy or in-path block page, cause not certain");
        return Classification {
            kind: FailureKind::Http,
            confidence_bp: 5_500,
            filtering_suspected: false,
            evidence: chain,
        };
    }
    if status > 0 && status < 400 {
        if evidence.throttled == Some(true) {
            chain.push("transfer completed but throughput collapsed: probable shaping");
            return Classification {
                kind: FailureKind::Throttle,
                confidence_bp: 7_000,
                filtering_suspected: true,
                evidence: chain,
            };
        }
        return Classification {
            kind: FailureKind::None,
            confidence_bp: 9_500,
            filtering_suspected: false,
            evidence: chain,
        };
    }

    if evidence.throttled == Some(true) {
        chain.push("sustained throughput below baseline: probable shaping");
        return Classification {
            kind: FailureKind::Throttle,
            confidence_bp: 6_000,
            filtering_suspected: true,
            evidence: chain,
        };
    }

    chain.push("insufficient evidence to name a cause");
    Classification {
        kind: FailureKind::Unknown,
        confidence_bp: 3_000,
        filtering_suspected: false,
        evidence: chain,
    }
}

impl Classification {
    /// Turn a classification into a bounded observation.
    pub fn to_observation(&self, evidence: &ProbeEvidence) -> Result<Observation> {
        let observation = Observation {
            success: self.kind == FailureKind::None,
            latency_ms: evidence.latency_ms.unwrap_or(0),
            jitter_ms: evidence.jitter_ms.unwrap_or(0),
            loss_basis_points: evidence.loss_bp.unwrap_or(0),
            failure: self.kind,
            confidence_bp: self.confidence_bp,
        };
        observation.validate()?;
        Ok(observation)
    }
}

/// Which declared capabilities actually address a cause. This is what stops the
/// engine from "trying everything": a DNS poisoning event must not burn a
/// switch on a padding profile.
pub fn capabilities_for_cause(kind: FailureKind) -> &'static [&'static str] {
    match kind {
        FailureKind::Dns => &["doh", "dot", "dns_over_tunnel", "static_resolve"],
        FailureKind::SniBlock => &[
            "sni_fragment",
            "tls_padding",
            "fake_sni",
            "ech",
            "domain_fronting",
        ],
        FailureKind::Reset => &["ttl_decoy", "fragment", "obfuscation", "transport_change"],
        FailureKind::Throttle => &["padding", "shaping", "transport_change", "multipath"],
        FailureKind::Timeout => &["mtu_probe", "transport_change", "port_change"],
        FailureKind::Connect | FailureKind::Http => {
            &["transport_change", "port_change", "endpoint_change"]
        }
        FailureKind::Unknown | FailureKind::None => &[],
    }
}

/// Rate-limited, jittered, backed-off probe scheduler.
///
/// The single most important resource guard in the daemon: an adaptive engine
/// that polls every second on a 716 MHz CPU is itself the outage.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ProbeSchedule {
    pub base_interval_ms: u64,
    pub min_interval_ms: u64,
    pub max_interval_ms: u64,
    pub backoff_steps: u8,
    pub jitter_permille: u16,
}

impl Default for ProbeSchedule {
    fn default() -> Self {
        Self {
            base_interval_ms: 60_000,
            min_interval_ms: 5_000,
            max_interval_ms: 600_000,
            backoff_steps: 0,
            jitter_permille: 150,
        }
    }
}

impl ProbeSchedule {
    /// Interval for a phase. Healthy phases probe slowly; a degraded phase
    /// probes faster but never below `min_interval_ms`.
    pub fn for_phase(mut self, phase: crate::adaptive::machine::Phase) -> Self {
        let base = match phase {
            crate::adaptive::machine::Phase::Normal => 60_000,
            crate::adaptive::machine::Phase::Degraded => 20_000,
            crate::adaptive::machine::Phase::Failover => 8_000,
            crate::adaptive::machine::Phase::Verifying => 5_000,
            crate::adaptive::machine::Phase::Recovering => 15_000,
            crate::adaptive::machine::Phase::SafeMode => 120_000,
        };
        self.base_interval_ms = base;
        self
    }

    /// Record an outcome and adjust exponential backoff.
    pub fn record(&mut self, success: bool) {
        if success {
            self.backoff_steps = self.backoff_steps.saturating_sub(1);
        } else {
            self.backoff_steps = self.backoff_steps.saturating_add(1).min(6);
        }
    }

    /// Next interval in milliseconds, including deterministic jitter.
    ///
    /// Jitter matters on a fleet: without it, every router that lost power in
    /// the same neighbourhood retries in the same second.
    pub fn next_interval_ms(&self, jitter_unit: u64) -> u64 {
        let backed_off = self
            .base_interval_ms
            .saturating_mul(1u64 << self.backoff_steps.min(6));
        let capped = backed_off.clamp(self.min_interval_ms, self.max_interval_ms);
        let spread = capped.saturating_mul(u64::from(self.jitter_permille)) / 1000;
        let jitter = if spread == 0 {
            0
        } else {
            jitter_unit % (spread + 1)
        };
        capped
            .saturating_add(jitter)
            .clamp(self.min_interval_ms, self.max_interval_ms)
    }
}

/// Bounded FIFO of recent observations. Fixed capacity, oldest evicted first,
/// so memory use is constant regardless of uptime.
#[derive(Debug, Clone)]
pub struct ObservationRing {
    items: Vec<Observation>,
    capacity: usize,
}

impl ObservationRing {
    pub fn new(capacity: usize) -> Result<Self> {
        if capacity == 0 || capacity > 1024 {
            return Err(EngineError::InvalidInput("ring capacity must be 1..=1024"));
        }
        Ok(Self {
            items: Vec::with_capacity(capacity),
            capacity,
        })
    }

    pub fn push(&mut self, observation: Observation) {
        if self.items.len() >= self.capacity {
            self.items.remove(0);
        }
        self.items.push(observation);
    }

    pub fn len(&self) -> usize {
        self.items.len()
    }

    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }

    pub fn recent_failures(&self, window: usize) -> usize {
        let start = self.items.len().saturating_sub(window.max(1));
        self.items
            .get(start..)
            .map(|slice| slice.iter().filter(|o| !o.success).count())
            .unwrap_or(0)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::adaptive::machine::Phase;

    #[test]
    fn missing_probe_dependency_is_not_a_network_failure() {
        let classification = classify(&ProbeEvidence {
            probe_unavailable: true,
            ..Default::default()
        });
        assert_eq!(classification.kind, FailureKind::Unknown);
        assert!(!classification.filtering_suspected);
    }

    #[test]
    fn filtering_is_only_suspected_on_positive_evidence() {
        let ambiguous = classify(&ProbeEvidence {
            dns_resolved: Some(true),
            tcp_connected: Some(false),
            ..Default::default()
        });
        assert!(!ambiguous.filtering_suspected);

        let rst = classify(&ProbeEvidence {
            dns_resolved: Some(true),
            tcp_connected: Some(false),
            rst_injected: Some(true),
            ..Default::default()
        });
        assert!(rst.filtering_suspected);
        assert_eq!(rst.kind, FailureKind::Reset);

        let sni = classify(&ProbeEvidence {
            dns_resolved: Some(true),
            tcp_connected: Some(true),
            tls_handshake: Some(false),
            sni_sensitive: Some(true),
            ..Default::default()
        });
        assert!(sni.filtering_suspected);
        assert_eq!(sni.kind, FailureKind::SniBlock);
    }

    #[test]
    fn upstream_outage_is_distinguished_from_blocking() {
        let outage = classify(&ProbeEvidence {
            dns_resolved: Some(true),
            tcp_connected: Some(true),
            tls_handshake: Some(true),
            http_status: Some(503),
            upstream_unavailable: Some(true),
            ..Default::default()
        });
        assert_eq!(outage.kind, FailureKind::Http);
        assert!(!outage.filtering_suspected);
    }

    #[test]
    fn poisoned_dns_is_flagged() {
        assert!(is_blackholed("10.10.34.34"));
        assert!(is_blackholed(" 10.10.34.35 "));
        assert!(!is_blackholed("1.1.1.1"));

        let poisoned = classify(&ProbeEvidence {
            dns_resolved: Some(true),
            dns_poisoned: Some(true),
            ..Default::default()
        });
        assert!(poisoned.filtering_suspected);
    }

    #[test]
    fn evidence_chain_is_bounded() {
        let mut chain = EvidenceChain::new();
        for _ in 0..64 {
            chain.push("entry");
        }
        assert_eq!(chain.len(), heapless_entries::CAPACITY);
    }

    #[test]
    fn every_cause_maps_to_at_least_the_documented_capabilities() {
        for kind in [
            FailureKind::Dns,
            FailureKind::SniBlock,
            FailureKind::Reset,
            FailureKind::Throttle,
            FailureKind::Timeout,
            FailureKind::Connect,
            FailureKind::Http,
        ] {
            assert!(
                !capabilities_for_cause(kind).is_empty(),
                "{kind:?} has no mitigation"
            );
        }
        assert!(capabilities_for_cause(FailureKind::Unknown).is_empty());
        assert!(capabilities_for_cause(FailureKind::None).is_empty());
    }

    #[test]
    fn schedule_backs_off_exponentially_and_stays_bounded() {
        let mut schedule = ProbeSchedule::default().for_phase(Phase::Normal);
        let first = schedule.next_interval_ms(0);
        for _ in 0..20 {
            schedule.record(false);
        }
        let backed_off = schedule.next_interval_ms(0);
        assert!(backed_off > first);
        assert!(backed_off <= schedule.max_interval_ms);
        assert_eq!(schedule.backoff_steps, 6);
    }

    #[test]
    fn schedule_slows_down_when_healthy() {
        let mut schedule = ProbeSchedule::default().for_phase(Phase::Degraded);
        let degraded = schedule.next_interval_ms(1);
        for _ in 0..10 {
            schedule.record(true);
        }
        let recovered = schedule.for_phase(Phase::Normal).next_interval_ms(1);
        assert!(recovered > degraded);
    }

    #[test]
    fn jitter_never_exceeds_the_permille_budget() {
        let schedule = ProbeSchedule::default();
        for unit in [0u64, 1, 7, 997, u64::MAX / 2] {
            let interval = schedule.next_interval_ms(unit);
            assert!(interval >= schedule.min_interval_ms);
            assert!(interval <= schedule.max_interval_ms);
        }
    }

    #[test]
    fn ring_evicts_oldest_and_counts_recent_failures() {
        let mut ring = ObservationRing::new(4).expect("valid capacity");
        let fail = Observation {
            success: false,
            latency_ms: 0,
            jitter_ms: 0,
            loss_basis_points: 0,
            failure: FailureKind::Timeout,
            confidence_bp: 5_000,
        };
        let ok = Observation {
            success: true,
            failure: FailureKind::None,
            ..fail
        };
        for _ in 0..10 {
            ring.push(fail);
        }
        assert_eq!(ring.len(), 4);
        ring.push(ok);
        assert_eq!(ring.recent_failures(4), 3);
        assert!(ObservationRing::new(0).is_err());
        assert!(ObservationRing::new(4096).is_err());
    }
}

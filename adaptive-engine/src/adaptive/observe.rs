//! Observation collection: the layer that was missing from the original crate.
//!
//! The engine receives its evidence from *existing, supported* Zirgozar
//! mechanisms rather than inventing probes:
//!
//! * `zgz-test`          — connectivity test
//! * `zgz-dpi diagnose`  — DPI measurement (SNI/RST/fragmentation evidence)
//! * tunnel health checks (xray / sing-box / aether process + endpoint state)
//! * permitted DNS checks (resolution and blackhole comparison)
//!
//! The contract between collector and scorer is versioned
//! ([`OBSERVATION_INTERFACE_VERSION`]) so a mismatched daemon and library fail
//! loudly at start-up instead of silently mis-scoring.

use crate::adaptive::classify::{classify, Classification, ProbeEvidence};
use crate::adaptive::stats::{FailureKind, Observation, ProfileStats};
use crate::adaptive::{EngineError, Result};

/// Bumped whenever the collector→scorer contract changes incompatibly.
pub const OBSERVATION_INTERFACE_VERSION: u32 = 2;

/// Where an observation came from. Persisted, so a field report can tell a
/// real network failure apart from a broken test dependency.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Source {
    ConnectivityTest,
    DpiDiagnose,
    TunnelHealth,
    DnsCheck,
    Canary,
    Operator,
}

impl Source {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::ConnectivityTest => "zgz-test",
            Self::DpiDiagnose => "zgz-dpi",
            Self::TunnelHealth => "tunnel-health",
            Self::DnsCheck => "dns-check",
            Self::Canary => "canary",
            Self::Operator => "operator",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "zgz-test" => Some(Self::ConnectivityTest),
            "zgz-dpi" => Some(Self::DpiDiagnose),
            "tunnel-health" => Some(Self::TunnelHealth),
            "dns-check" => Some(Self::DnsCheck),
            "canary" => Some(Self::Canary),
            "operator" => Some(Self::Operator),
            _ => None,
        }
    }

    /// Canary observations are isolated: they must never be mixed into the
    /// incumbent's reliability estimate.
    pub fn is_isolated(self) -> bool {
        matches!(self, Self::Canary)
    }
}

/// One accepted observation with its provenance.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Sample {
    pub profile_id: String,
    pub source: Source,
    pub observation: Observation,
    pub classification: Classification,
}

/// Bounded ingest queue. Fixed capacity, so a burst of probes (or a stuck probe
/// spawning retries) can never grow the daemon's heap.
#[derive(Debug)]
pub struct IngestQueue {
    items: Vec<Sample>,
    capacity: usize,
    dropped: u64,
}

pub const DEFAULT_QUEUE_CAPACITY: usize = 64;

impl IngestQueue {
    pub fn new(capacity: usize) -> Result<Self> {
        if capacity == 0 || capacity > 1024 {
            return Err(EngineError::InvalidInput("queue capacity must be 1..=1024"));
        }
        Ok(Self {
            items: Vec::with_capacity(capacity),
            capacity,
            dropped: 0,
        })
    }

    /// Push a sample, evicting the oldest when full. Returns false when a
    /// sample was dropped, which the caller logs at a rate-limited level.
    pub fn push(&mut self, sample: Sample) -> bool {
        if self.items.len() >= self.capacity {
            self.items.remove(0);
            self.dropped = self.dropped.saturating_add(1);
            self.items.push(sample);
            return false;
        }
        self.items.push(sample);
        true
    }

    pub fn drain(&mut self) -> Vec<Sample> {
        core::mem::take(&mut self.items)
    }

    pub fn len(&self) -> usize {
        self.items.len()
    }

    pub fn is_empty(&self) -> bool {
        self.items.is_empty()
    }

    pub fn dropped(&self) -> u64 {
        self.dropped
    }
}

/// Build a sample from raw probe evidence. Validation happens here, once, so
/// nothing downstream has to re-check the contract.
pub fn collect(profile_id: &str, source: Source, evidence: &ProbeEvidence) -> Result<Sample> {
    if profile_id.is_empty() || profile_id.len() > 64 {
        return Err(EngineError::InvalidInput("profile id length out of range"));
    }
    let classification = classify(evidence);
    let observation = classification.to_observation(evidence)?;
    Ok(Sample {
        profile_id: profile_id.to_string(),
        source,
        observation,
        classification,
    })
}

/// Fold a sample into statistics. Isolated (canary) samples update a separate
/// accumulator supplied by the caller, never the incumbent's history.
pub fn apply_sample(stats: &mut ProfileStats, sample: &Sample) -> Result<()> {
    stats.observe(&sample.observation)
}

/// Parse the JSON `zgz-dpi diagnose` output into evidence.
///
/// Hand-rolled and deliberately tiny: a JSON parser dependency is not worth the
/// binary size on a 4 GB-eMMC target, and the input is a fixed, known shape
/// produced by our own script. Unknown or missing fields degrade to `None`
/// ("we do not know"), never to "failure".
pub fn evidence_from_dpi_json(text: &str) -> Result<ProbeEvidence> {
    if text.len() > 8192 {
        return Err(EngineError::InvalidInput("dpi output too large"));
    }
    // A missing key yields `None` ("we do not know"), never `Some(false)`
    // ("it failed"). That distinction is the whole reason a missing curl cannot
    // be mistaken for a blocked network.
    let mut evidence = ProbeEvidence {
        dns_resolved: bool_field(text, "dns_ok"),
        dns_poisoned: bool_field(text, "dns_poisoned"),
        tcp_connected: bool_field(text, "tcp_ok"),
        rst_injected: bool_field(text, "rst_injected"),
        tls_handshake: bool_field(text, "tls_ok"),
        sni_sensitive: bool_field(text, "sni_sensitive"),
        throttled: bool_field(text, "throttled"),
        upstream_unavailable: bool_field(text, "upstream_down"),
        probe_unavailable: bool_field(text, "probe_unavailable").unwrap_or(false),
        ..ProbeEvidence::default()
    };

    if let Some(value) = number_field(text, "latency_ms") {
        evidence.latency_ms = u32::try_from(value.clamp(0, 600_000)).ok();
    }
    if let Some(value) = number_field(text, "jitter_ms") {
        evidence.jitter_ms = u32::try_from(value.clamp(0, 600_000)).ok();
    }
    if let Some(value) = number_field(text, "loss_bp") {
        evidence.loss_bp = u16::try_from(value.clamp(0, 10_000)).ok();
    }
    if let Some(value) = number_field(text, "http_status") {
        evidence.http_status = u16::try_from(value.clamp(0, 599)).ok();
    }
    Ok(evidence)
}

/// Find `"key": true|false` for a known key. Returns None when absent.
fn bool_field(text: &str, key: &str) -> Option<bool> {
    let needle = format!("\"{key}\"");
    let start = text.find(&needle)?;
    let rest = text.get(start + needle.len()..)?;
    let colon = rest.find(':')?;
    let value = rest.get(colon + 1..)?.trim_start();
    if value.starts_with("true") {
        Some(true)
    } else if value.starts_with("false") {
        Some(false)
    } else {
        None
    }
}

/// Find `"key": <number>` for a known key. Returns None when absent/unparsable.
fn number_field(text: &str, key: &str) -> Option<i64> {
    let needle = format!("\"{key}\"");
    let start = text.find(&needle)?;
    let rest = text.get(start + needle.len()..)?;
    let colon = rest.find(':')?;
    let value = rest.get(colon + 1..)?.trim_start();
    let end = value
        .find(|c: char| !c.is_ascii_digit() && c != '-' && c != '.')
        .unwrap_or(value.len());
    let token = value.get(..end)?;
    if token.is_empty() {
        return None;
    }
    // Integer first; a float is truncated, never silently mis-parsed.
    if let Ok(parsed) = token.parse::<i64>() {
        return Some(parsed);
    }
    token.split('.').next()?.parse::<i64>().ok()
}

/// Map a classified cause onto the profile capability that should be exercised.
/// Exposed so the supervisor can decide whether a candidate is even worth a
/// canary, before spending any network traffic on it.
pub fn mitigation_for(kind: FailureKind) -> &'static [&'static str] {
    crate::adaptive::classify::capabilities_for_cause(kind)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_source_has_a_distinct_stable_wire_name() {
        // The collector/scorer contract is versioned, so a wire name must never
        // be reused for a different source: persisted observations would then be
        // attributed to the wrong probe after an upgrade.
        let sources = [
            Source::ConnectivityTest,
            Source::DpiDiagnose,
            Source::TunnelHealth,
            Source::DnsCheck,
            Source::Canary,
            Source::Operator,
        ];
        let mut names: Vec<&str> = sources.iter().map(|s| s.as_str()).collect();
        let total = names.len();
        names.sort_unstable();
        names.dedup();
        assert_eq!(names.len(), total, "two sources share a wire name");
        // The contract version is verified where it is actually consumed — the
        // status document embeds it — rather than asserted on a constant here.
    }

    #[test]
    fn source_round_trips_and_canary_is_isolated() {
        for source in [
            Source::ConnectivityTest,
            Source::DpiDiagnose,
            Source::TunnelHealth,
            Source::DnsCheck,
            Source::Canary,
            Source::Operator,
        ] {
            assert_eq!(Source::parse(source.as_str()), Some(source));
        }
        assert!(Source::Canary.is_isolated());
        assert!(!Source::ConnectivityTest.is_isolated());
        assert_eq!(Source::parse("bogus"), None);
    }

    #[test]
    fn queue_is_bounded_and_counts_drops() {
        let mut queue = IngestQueue::new(3).expect("valid capacity");
        let sample = Sample {
            profile_id: "p".to_string(),
            source: Source::Canary,
            observation: Observation {
                success: true,
                latency_ms: 10,
                jitter_ms: 0,
                loss_basis_points: 0,
                failure: FailureKind::None,
                confidence_bp: 9_000,
            },
            classification: classify(&ProbeEvidence {
                dns_resolved: Some(true),
                tcp_connected: Some(true),
                tls_handshake: Some(true),
                http_status: Some(200),
                ..Default::default()
            }),
        };
        assert!(queue.push(sample.clone()));
        assert!(queue.push(sample.clone()));
        assert!(queue.push(sample.clone()));
        assert!(!queue.push(sample));
        assert_eq!(queue.len(), 3);
        assert_eq!(queue.dropped(), 1);
        assert_eq!(queue.drain().len(), 3);
        assert!(queue.is_empty());
        assert!(IngestQueue::new(0).is_err());
        assert!(IngestQueue::new(4096).is_err());
    }

    #[test]
    fn dpi_json_parsing_degrades_to_unknown_never_to_failure() {
        let evidence = evidence_from_dpi_json("{}").expect("parses");
        assert_eq!(evidence, ProbeEvidence::default());
        assert!(!evidence.probe_unavailable);
        assert_eq!(classify(&evidence).kind, FailureKind::Unknown);
    }

    #[test]
    fn dpi_json_parsing_reads_real_fields() {
        let text = r#"{"ok":true,"dns_ok":true,"tcp_ok":true,"tls_ok":false,"sni_sensitive":true,"latency_ms":120,"loss_bp":300}"#;
        let evidence = evidence_from_dpi_json(text).expect("parses");
        assert_eq!(evidence.dns_resolved, Some(true));
        assert_eq!(evidence.tcp_connected, Some(true));
        assert_eq!(evidence.tls_handshake, Some(false));
        assert_eq!(evidence.sni_sensitive, Some(true));
        assert_eq!(evidence.latency_ms, Some(120));
        assert_eq!(evidence.loss_bp, Some(300));
        assert_eq!(classify(&evidence).kind, FailureKind::SniBlock);
    }

    #[test]
    fn oversized_dpi_output_is_rejected() {
        let huge = "x".repeat(9000);
        assert!(evidence_from_dpi_json(&huge).is_err());
    }

    #[test]
    fn malformed_numbers_do_not_panic() {
        let text = r#"{"latency_ms":"not-a-number","loss_bp":-,"http_status":99999}"#;
        let evidence = evidence_from_dpi_json(text).expect("parses");
        assert_eq!(evidence.latency_ms, None);
        assert_eq!(evidence.http_status, Some(599));
    }

    #[test]
    fn float_values_are_truncated_not_misparsed() {
        let text = r#"{"latency_ms":123.9}"#;
        let evidence = evidence_from_dpi_json(text).expect("parses");
        assert_eq!(evidence.latency_ms, Some(123));
    }

    #[test]
    fn collect_rejects_a_bad_profile_id() {
        assert!(collect("", Source::Canary, &ProbeEvidence::default()).is_err());
        assert!(collect(&"x".repeat(65), Source::Canary, &ProbeEvidence::default()).is_err());
        assert!(collect("primary-direct", Source::Canary, &ProbeEvidence::default()).is_ok());
    }

    #[test]
    fn samples_fold_into_statistics() {
        let mut stats = ProfileStats::default();
        let sample = collect(
            "p",
            Source::ConnectivityTest,
            &ProbeEvidence {
                dns_resolved: Some(true),
                tcp_connected: Some(true),
                tls_handshake: Some(true),
                http_status: Some(200),
                latency_ms: Some(40),
                ..Default::default()
            },
        )
        .expect("valid");
        apply_sample(&mut stats, &sample).expect("folds");
        assert_eq!(stats.trials, 1);
        assert_eq!(stats.successes, 1);
        assert_eq!(stats.latency_ewma_ms, 40);
    }

    #[test]
    fn mitigation_lookup_is_consistent_with_classification() {
        let classification = classify(&ProbeEvidence {
            dns_resolved: Some(true),
            dns_poisoned: Some(true),
            ..Default::default()
        });
        assert!(classification.filtering_suspected);
        assert!(!mitigation_for(classification.kind).is_empty());
    }
}

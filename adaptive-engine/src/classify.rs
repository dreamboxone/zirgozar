//! Conservative, evidence-based failure classification.
//!
//! Every verdict carries a confidence in thousandths. Evidence that was not
//! collected (`None` / zero attempts) is *unavailable*, never a failure. A
//! suspected-filtering verdict is capped below certainty: from a single
//! vantage point, a reset or timeout cannot prove deliberate filtering.

pub const MAX_FILTERING_CONFIDENCE_MILLI: u16 = 800;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TunnelProbe {
    /// No tunnel probe is configured or possible; carries no information.
    Unavailable,
    Ok,
    /// Local proxy listener is absent or refused: the service is down.
    ServiceDown,
    /// The listener accepted but the upstream handshake never completed.
    HandshakeTimeout,
    /// The upstream connection was reset after the handshake began.
    Reset,
    /// The upstream answered with an explicit failure.
    Rejected,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Evidence {
    /// A default route exists (None = not checked).
    pub route_present: Option<bool>,
    /// DNS answered (None = not checked).
    pub dns_ok: Option<bool>,
    /// Direct (non-tunnel) TCP targets attempted / succeeded.
    pub direct_attempted: u8,
    pub direct_ok: u8,
    pub tunnel: TunnelProbe,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Cause {
    None,
    LocalNetwork,
    Dns,
    UpstreamOutage,
    TunnelService,
    HandshakeTimeout,
    Transport,
    ProbableFiltering,
    Unknown,
}

impl Cause {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::None => "none",
            Self::LocalNetwork => "local_network",
            Self::Dns => "dns",
            Self::UpstreamOutage => "upstream_outage",
            Self::TunnelService => "tunnel_service",
            Self::HandshakeTimeout => "handshake_timeout",
            Self::Transport => "transport",
            Self::ProbableFiltering => "probable_filtering",
            Self::Unknown => "unknown",
        }
    }

    /// Whether choosing a different authorized profile can plausibly help.
    /// Local, DNS, service and whole-upstream failures are not cured by
    /// changing the profile, so they never trigger a switch.
    pub fn profile_change_may_help(self) -> bool {
        matches!(
            self,
            Self::HandshakeTimeout | Self::Transport | Self::ProbableFiltering | Self::Unknown
        )
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Verdict {
    pub cause: Cause,
    pub confidence_milli: u16,
}

fn v(cause: Cause, confidence_milli: u16) -> Verdict {
    Verdict {
        cause,
        confidence_milli,
    }
}

pub fn classify_evidence(e: &Evidence) -> Verdict {
    if e.tunnel == TunnelProbe::Ok {
        return v(Cause::None, 1000);
    }
    if e.tunnel == TunnelProbe::Unavailable {
        return v(Cause::Unknown, 0);
    }
    if e.route_present == Some(false) {
        return v(Cause::LocalNetwork, 950);
    }
    let direct_known = e.direct_attempted > 0;
    if direct_known && e.direct_ok == 0 {
        // Nothing reaches the Internet even without the tunnel.
        return v(
            Cause::UpstreamOutage,
            if e.direct_attempted >= 2 { 700 } else { 500 },
        );
    }
    if e.dns_ok == Some(false) && direct_known {
        return v(Cause::Dns, if e.direct_attempted >= 2 { 800 } else { 600 });
    }
    if !direct_known {
        // Without a direct baseline the tunnel failure cannot be attributed.
        return match e.tunnel {
            TunnelProbe::ServiceDown => v(Cause::TunnelService, 900),
            _ => v(Cause::Unknown, 200),
        };
    }
    match e.tunnel {
        TunnelProbe::ServiceDown => v(Cause::TunnelService, 900),
        TunnelProbe::HandshakeTimeout => v(Cause::HandshakeTimeout, 650),
        TunnelProbe::Reset => v(
            Cause::ProbableFiltering,
            600.min(MAX_FILTERING_CONFIDENCE_MILLI),
        ),
        TunnelProbe::Rejected => v(Cause::Transport, 600),
        TunnelProbe::Ok | TunnelProbe::Unavailable => v(Cause::Unknown, 0),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ev(
        route: Option<bool>,
        dns: Option<bool>,
        att: u8,
        ok: u8,
        tunnel: TunnelProbe,
    ) -> Evidence {
        Evidence {
            route_present: route,
            dns_ok: dns,
            direct_attempted: att,
            direct_ok: ok,
            tunnel,
        }
    }

    #[test]
    fn healthy_tunnel_and_missing_dependencies_are_not_failures() {
        assert_eq!(
            classify_evidence(&ev(None, None, 0, 0, TunnelProbe::Ok)).cause,
            Cause::None
        );
        let unavailable =
            classify_evidence(&ev(Some(true), Some(false), 2, 0, TunnelProbe::Unavailable));
        assert_eq!(unavailable, v(Cause::Unknown, 0));
        assert!(!Cause::None.profile_change_may_help());
    }

    #[test]
    fn local_dns_and_upstream_failures_never_trigger_a_profile_change() {
        let local = classify_evidence(&ev(Some(false), None, 2, 0, TunnelProbe::HandshakeTimeout));
        assert_eq!(local.cause, Cause::LocalNetwork);
        let upstream = classify_evidence(&ev(
            Some(true),
            Some(true),
            2,
            0,
            TunnelProbe::HandshakeTimeout,
        ));
        assert_eq!(upstream.cause, Cause::UpstreamOutage);
        let dns = classify_evidence(&ev(
            Some(true),
            Some(false),
            2,
            2,
            TunnelProbe::HandshakeTimeout,
        ));
        assert_eq!(dns.cause, Cause::Dns);
        let down = classify_evidence(&ev(Some(true), Some(true), 2, 2, TunnelProbe::ServiceDown));
        assert_eq!(down.cause, Cause::TunnelService);
        for verdict in [local, upstream, dns, down] {
            assert!(!verdict.cause.profile_change_may_help(), "{verdict:?}");
        }
    }

    #[test]
    fn tunnel_only_failures_with_a_working_direct_path_may_help_but_are_never_certain() {
        let timeout = classify_evidence(&ev(
            Some(true),
            Some(true),
            2,
            2,
            TunnelProbe::HandshakeTimeout,
        ));
        let reset = classify_evidence(&ev(Some(true), Some(true), 2, 2, TunnelProbe::Reset));
        let rejected = classify_evidence(&ev(Some(true), None, 1, 1, TunnelProbe::Rejected));
        assert_eq!(timeout.cause, Cause::HandshakeTimeout);
        assert_eq!(reset.cause, Cause::ProbableFiltering);
        assert_eq!(rejected.cause, Cause::Transport);
        for verdict in [timeout, reset, rejected] {
            assert!(verdict.cause.profile_change_may_help());
            assert!(verdict.confidence_milli <= MAX_FILTERING_CONFIDENCE_MILLI);
            assert!(verdict.confidence_milli < 1000);
        }
    }

    #[test]
    fn no_direct_baseline_means_low_confidence() {
        let v1 = classify_evidence(&ev(None, None, 0, 0, TunnelProbe::HandshakeTimeout));
        assert_eq!(v1, v(Cause::Unknown, 200));
        assert_eq!(
            classify_evidence(&ev(None, None, 0, 0, TunnelProbe::ServiceDown)).cause,
            Cause::TunnelService
        );
        assert_eq!(Cause::ProbableFiltering.as_str(), "probable_filtering");
    }
}

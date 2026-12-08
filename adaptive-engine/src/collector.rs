//! Bounded observation collector.
//!
//! Probes are tiny and run only as needed: one SOCKS5 CONNECT through the
//! active tunnel per sample (twice, to estimate jitter and loss). Direct
//! baseline probes, the DNS check and the route check run only after a tunnel
//! probe fails, to classify it. Targets are literal IPv4 addresses supplied by
//! the owner, so no external lookups happen. A probe that cannot run (no
//! target configured, no /proc) yields `Unavailable`/`None`, never a failure.

use std::fs::File;
use std::io::{ErrorKind, Read, Write};
use std::net::{SocketAddrV4, TcpStream, UdpSocket};
use std::time::{Duration, Instant};

use crate::classify::{Evidence, TunnelProbe};
use crate::FailureKind;
use crate::Observation;

pub const MAX_TARGETS: usize = 4;
pub const PROBE_TIMEOUT: Duration = Duration::from_millis(2500);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Sample {
    pub evidence: Evidence,
    pub observation: Option<Observation>,
    pub jitter_ms: u32,
}

pub trait Prober {
    fn route_present(&mut self) -> Option<bool>;
    fn dns_ok(&mut self) -> Option<bool>;
    /// (attempted, ok) direct TCP connects.
    fn direct(&mut self) -> (u8, u8);
    /// One SOCKS5 CONNECT through the tunnel: result and elapsed milliseconds.
    fn tunnel_once(&mut self) -> (TunnelProbe, u32);
}

/// Collect one sample. `tunnel_attempts` is clamped to 1..=2.
pub fn collect(prober: &mut dyn Prober, tunnel_attempts: u8) -> Sample {
    let attempts = tunnel_attempts.clamp(1, 2);
    let mut results = Vec::with_capacity(2);
    for _ in 0..attempts {
        results.push(prober.tunnel_once());
    }
    if results.iter().all(|(r, _)| *r == TunnelProbe::Unavailable) {
        return Sample {
            evidence: Evidence {
                route_present: None,
                dns_ok: None,
                direct_attempted: 0,
                direct_ok: 0,
                tunnel: TunnelProbe::Unavailable,
            },
            observation: None,
            jitter_ms: 0,
        };
    }
    let measured: Vec<&(TunnelProbe, u32)> = results
        .iter()
        .filter(|(r, _)| *r != TunnelProbe::Unavailable)
        .collect();
    let ok_times: Vec<u32> = measured
        .iter()
        .filter(|(r, _)| *r == TunnelProbe::Ok)
        .map(|(_, ms)| *ms)
        .collect();
    let failures = measured.len() - ok_times.len();
    let loss = ((failures * 10_000) / measured.len()) as u16;
    // One success is enough for health (a single drop is loss, not outage).
    let tunnel = if ok_times.is_empty() {
        measured[0].0
    } else {
        TunnelProbe::Ok
    };
    let latency = if ok_times.is_empty() {
        0
    } else {
        ok_times.iter().sum::<u32>() / ok_times.len() as u32
    };
    let jitter_ms = if ok_times.len() == 2 {
        ok_times[0].abs_diff(ok_times[1])
    } else {
        0
    };
    let mut evidence = Evidence {
        route_present: None,
        dns_ok: None,
        direct_attempted: 0,
        direct_ok: 0,
        tunnel,
    };
    if tunnel != TunnelProbe::Ok {
        evidence.route_present = prober.route_present();
        evidence.dns_ok = prober.dns_ok();
        let (attempted, ok) = prober.direct();
        evidence.direct_attempted = attempted;
        evidence.direct_ok = ok;
    }
    let observation = Some(Observation {
        success: tunnel == TunnelProbe::Ok,
        latency_ms: latency,
        loss_basis_points: loss,
        failure: match tunnel {
            TunnelProbe::Ok => FailureKind::None,
            TunnelProbe::HandshakeTimeout => FailureKind::Timeout,
            TunnelProbe::Reset => FailureKind::Reset,
            TunnelProbe::ServiceDown | TunnelProbe::Rejected => FailureKind::Connect,
            TunnelProbe::Unavailable => FailureKind::Unknown,
        },
    });
    Sample {
        evidence,
        observation,
        jitter_ms,
    }
}

// ------------------------------------------------------------------ real I/O

pub struct NetProber {
    pub socks: Option<SocketAddrV4>,
    pub targets: Vec<SocketAddrV4>,
    pub dns: Option<(SocketAddrV4, String)>,
    cursor: usize,
}

impl NetProber {
    pub fn new(
        socks: Option<SocketAddrV4>,
        mut targets: Vec<SocketAddrV4>,
        dns: Option<(SocketAddrV4, String)>,
    ) -> Self {
        targets.truncate(MAX_TARGETS);
        Self {
            socks,
            targets,
            dns,
            cursor: 0,
        }
    }

    fn next_target(&mut self) -> Option<SocketAddrV4> {
        if self.targets.is_empty() {
            return None;
        }
        let t = self.targets[self.cursor % self.targets.len()];
        self.cursor = self.cursor.wrapping_add(1);
        Some(t)
    }
}

fn classify_io(kind: ErrorKind, after_accept: bool) -> TunnelProbe {
    match kind {
        ErrorKind::ConnectionRefused | ErrorKind::NotFound => TunnelProbe::ServiceDown,
        ErrorKind::TimedOut | ErrorKind::WouldBlock if after_accept => {
            TunnelProbe::HandshakeTimeout
        }
        ErrorKind::TimedOut | ErrorKind::WouldBlock => TunnelProbe::ServiceDown,
        ErrorKind::ConnectionReset
        | ErrorKind::ConnectionAborted
        | ErrorKind::UnexpectedEof
        | ErrorKind::BrokenPipe => TunnelProbe::Reset,
        _ => TunnelProbe::Rejected,
    }
}

pub fn socks5_connect(socks: SocketAddrV4, target: SocketAddrV4) -> (TunnelProbe, u32) {
    let started = Instant::now();
    let finish = |r: TunnelProbe| (r, started.elapsed().as_millis().min(60_000) as u32);
    let mut stream = match TcpStream::connect_timeout(&socks.into(), PROBE_TIMEOUT) {
        Ok(s) => s,
        Err(e) => return finish(classify_io(e.kind(), false)),
    };
    let _ = stream.set_read_timeout(Some(PROBE_TIMEOUT * 2));
    let _ = stream.set_write_timeout(Some(PROBE_TIMEOUT));
    let _ = stream.set_nodelay(true);
    let mut greeting = [0_u8; 2];
    if let Err(e) = stream
        .write_all(&[5, 1, 0])
        .and_then(|()| stream.read_exact(&mut greeting))
    {
        return finish(classify_io(e.kind(), true));
    }
    if greeting != [5, 0] {
        return finish(TunnelProbe::Rejected);
    }
    let ip = target.ip().octets();
    let port = target.port().to_be_bytes();
    let request = [5, 1, 0, 1, ip[0], ip[1], ip[2], ip[3], port[0], port[1]];
    let mut reply = [0_u8; 10];
    if let Err(e) = stream
        .write_all(&request)
        .and_then(|()| stream.read_exact(&mut reply))
    {
        return finish(classify_io(e.kind(), true));
    }
    if reply[0] == 5 && reply[1] == 0 {
        finish(TunnelProbe::Ok)
    } else if reply[1] == 4 || reply[1] == 6 {
        // Host unreachable / TTL expired inside the tunnel: the upstream hop
        // never completed, which behaves like a handshake that went nowhere.
        finish(TunnelProbe::HandshakeTimeout)
    } else {
        finish(TunnelProbe::Rejected)
    }
}

pub fn dns_query(id: u16, name: &str) -> Option<Vec<u8>> {
    let mut packet = Vec::with_capacity(32 + name.len());
    packet.extend_from_slice(&id.to_be_bytes());
    packet.extend_from_slice(&[0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]);
    if name.is_empty() || name.len() > 253 {
        return None;
    }
    for label in name.split('.') {
        if label.is_empty()
            || label.len() > 63
            || !label
                .bytes()
                .all(|b| b.is_ascii_alphanumeric() || b == b'-')
        {
            return None;
        }
        packet.push(label.len() as u8);
        packet.extend_from_slice(label.as_bytes());
    }
    packet.extend_from_slice(&[0, 0, 1, 0, 1]);
    Some(packet)
}

pub fn dns_response_ok(id: u16, response: &[u8]) -> bool {
    response.len() >= 12
        && response[0..2] == id.to_be_bytes()
        && response[2] & 0x80 != 0
        && response[3] & 0x0f == 0
        && u16::from_be_bytes([response[6], response[7]]) > 0
}

impl Prober for NetProber {
    fn route_present(&mut self) -> Option<bool> {
        let mut text = String::new();
        File::open("/proc/net/route")
            .ok()?
            .take(16 * 1024)
            .read_to_string(&mut text)
            .ok()?;
        Some(route_table_has_default(&text))
    }

    fn dns_ok(&mut self) -> Option<bool> {
        let (server, name) = self.dns.clone()?;
        let id = 0x5a47;
        let query = dns_query(id, &name)?;
        let socket = UdpSocket::bind("0.0.0.0:0").ok()?;
        socket.set_read_timeout(Some(PROBE_TIMEOUT)).ok()?;
        socket.connect(server).ok()?;
        socket.send(&query).ok()?;
        let mut buf = [0_u8; 512];
        Some(match socket.recv(&mut buf) {
            Ok(n) => dns_response_ok(id, &buf[..n]),
            Err(_) => false,
        })
    }

    fn direct(&mut self) -> (u8, u8) {
        let mut attempted = 0_u8;
        let mut ok = 0_u8;
        for _ in 0..self.targets.len().min(2) {
            if let Some(target) = self.next_target() {
                attempted += 1;
                if TcpStream::connect_timeout(&target.into(), PROBE_TIMEOUT).is_ok() {
                    ok += 1;
                }
            }
        }
        (attempted, ok)
    }

    fn tunnel_once(&mut self) -> (TunnelProbe, u32) {
        match (self.socks, self.next_target()) {
            (Some(socks), Some(target)) => socks5_connect(socks, target),
            _ => (TunnelProbe::Unavailable, 0),
        }
    }
}

/// True when a non-zero-metric-agnostic default route that is UP exists.
pub fn route_table_has_default(text: &str) -> bool {
    text.lines().skip(1).any(|line| {
        let f: Vec<&str> = line.split_whitespace().collect();
        f.len() >= 8
            && f[1] == "00000000"
            && f[7] == "00000000"
            && u32::from_str_radix(f[3], 16).is_ok_and(|flags| flags & 0x1 != 0)
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::net::{Ipv4Addr, TcpListener};
    use std::thread;

    struct Fake {
        tunnel: Vec<(TunnelProbe, u32)>,
        calls: Vec<&'static str>,
    }

    impl Prober for Fake {
        fn route_present(&mut self) -> Option<bool> {
            self.calls.push("route");
            Some(true)
        }
        fn dns_ok(&mut self) -> Option<bool> {
            self.calls.push("dns");
            Some(true)
        }
        fn direct(&mut self) -> (u8, u8) {
            self.calls.push("direct");
            (2, 2)
        }
        fn tunnel_once(&mut self) -> (TunnelProbe, u32) {
            self.calls.push("tunnel");
            if self.tunnel.is_empty() {
                (TunnelProbe::Unavailable, 0)
            } else {
                self.tunnel.remove(0)
            }
        }
    }

    #[test]
    fn healthy_samples_run_only_the_tunnel_probe() {
        let mut p = Fake {
            tunnel: vec![(TunnelProbe::Ok, 100), (TunnelProbe::Ok, 140)],
            calls: vec![],
        };
        let s = collect(&mut p, 2);
        assert_eq!(
            p.calls,
            vec!["tunnel", "tunnel"],
            "no baseline probes while healthy"
        );
        let o = s.observation.expect("observation");
        assert!(o.success && o.latency_ms == 120 && o.loss_basis_points == 0);
        assert_eq!(s.jitter_ms, 40);
    }

    #[test]
    fn one_drop_is_loss_not_outage_and_failure_triggers_baseline_probes() {
        let mut p = Fake {
            tunnel: vec![(TunnelProbe::HandshakeTimeout, 5000), (TunnelProbe::Ok, 90)],
            calls: vec![],
        };
        let s = collect(&mut p, 2);
        let o = s.observation.expect("observation");
        assert!(o.success && o.loss_basis_points == 5000);
        let mut p = Fake {
            tunnel: vec![(TunnelProbe::Reset, 10), (TunnelProbe::Reset, 12)],
            calls: vec![],
        };
        let s = collect(&mut p, 2);
        let o = s.observation.expect("observation");
        assert!(!o.success && o.failure == FailureKind::Reset && o.loss_basis_points == 10_000);
        assert_eq!(p.calls, vec!["tunnel", "tunnel", "route", "dns", "direct"]);
        assert_eq!(s.evidence.direct_ok, 2);
    }

    #[test]
    fn unavailable_probes_are_not_failures() {
        let mut p = Fake {
            tunnel: vec![],
            calls: vec![],
        };
        let s = collect(&mut p, 9);
        assert!(s.observation.is_none());
        assert_eq!(s.evidence.tunnel, TunnelProbe::Unavailable);
        assert_eq!(p.calls.len(), 2, "attempts are clamped");
        let mut np = NetProber::new(None, vec![], None);
        assert_eq!(np.tunnel_once().0, TunnelProbe::Unavailable);
        assert_eq!(np.dns_ok(), None);
        assert_eq!(np.direct(), (0, 0));
    }

    #[test]
    fn dns_packets_round_trip_and_reject_bad_names() {
        let q = dns_query(7, "example.com").expect("query");
        assert_eq!(&q[0..2], &[0, 7]);
        for bad in ["", "a..b", "-x.", "bad name.com", &"a".repeat(64)] {
            assert!(dns_query(1, bad).is_none() || bad == "-x.", "{bad}");
        }
        let mut resp = vec![0, 7, 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0];
        assert!(dns_response_ok(7, &resp));
        assert!(!dns_response_ok(8, &resp), "id must match");
        resp[3] = 0x83;
        assert!(!dns_response_ok(7, &resp), "NXDOMAIN");
        resp[3] = 0x80;
        resp[7] = 0;
        assert!(!dns_response_ok(7, &resp), "no answers");
        assert!(!dns_response_ok(7, &[1, 2, 3]));
    }

    #[test]
    fn route_table_parsing() {
        let table = "Iface\tDestination\tGateway\tFlags\tRefCnt\tUse\tMetric\tMask\n\
                     eth0\t00000000\t0102A8C0\t0003\t0\t0\t0\t00000000\n";
        assert!(route_table_has_default(table));
        assert!(!route_table_has_default("Iface\n"));
        assert!(!route_table_has_default(&table.replace("0003", "0002")));
    }

    fn serve_socks(reply_code: u8, drop_after_greeting: bool) -> SocketAddrV4 {
        let listener = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
        let addr = match listener.local_addr().expect("addr") {
            std::net::SocketAddr::V4(a) => a,
            std::net::SocketAddr::V6(_) => unreachable!("bound to IPv4"),
        };
        thread::spawn(move || {
            if let Ok((mut s, _)) = listener.accept() {
                let mut hello = [0_u8; 3];
                let _ = s.read_exact(&mut hello);
                let _ = s.write_all(&[5, 0]);
                if drop_after_greeting {
                    return;
                }
                let mut req = [0_u8; 10];
                let _ = s.read_exact(&mut req);
                let _ = s.write_all(&[5, reply_code, 0, 1, 0, 0, 0, 0, 0, 0]);
            }
        });
        addr
    }

    #[test]
    fn socks5_probe_distinguishes_ok_rejected_reset_and_service_down() {
        let target = SocketAddrV4::new(Ipv4Addr::new(192, 0, 2, 1), 443);
        assert_eq!(
            socks5_connect(serve_socks(0, false), target).0,
            TunnelProbe::Ok
        );
        assert_eq!(
            socks5_connect(serve_socks(5, false), target).0,
            TunnelProbe::Rejected
        );
        assert_eq!(
            socks5_connect(serve_socks(4, false), target).0,
            TunnelProbe::HandshakeTimeout
        );
        assert_eq!(
            socks5_connect(serve_socks(0, true), target).0,
            TunnelProbe::Reset
        );
        let closed = {
            let l = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).expect("bind");
            match l.local_addr().expect("addr") {
                std::net::SocketAddr::V4(a) => a,
                std::net::SocketAddr::V6(_) => unreachable!("bound to IPv4"),
            }
        };
        assert_eq!(socks5_connect(closed, target).0, TunnelProbe::ServiceDown);
    }
}

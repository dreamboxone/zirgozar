//! Resource awareness: never trade router stability for intelligence.

use std::fs::File;
use std::io::Read;

pub const CONSTRAINED_AVAILABLE_KB: u64 = 128 * 1024;
pub const CRITICAL_AVAILABLE_KB: u64 = 48 * 1024;
pub const CONSTRAINED_LOAD_MILLI: u32 = 4_000;
pub const CRITICAL_LOAD_MILLI: u32 = 8_000;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Pressure {
    Normal,
    /// No exploration, no learning, no flash writes.
    Constrained,
    /// Only the essential health check, at a much lower rate; no switching.
    Critical,
}

impl Pressure {
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Normal => "normal",
            Self::Constrained => "constrained",
            Self::Critical => "critical",
        }
    }
}

pub fn parse_meminfo_available_kb(text: &str) -> Option<u64> {
    for line in text.lines() {
        if let Some(rest) = line.strip_prefix("MemAvailable:") {
            return rest.split_whitespace().next()?.parse().ok();
        }
    }
    None
}

/// First field of /proc/loadavg in thousandths ("0.35" -> 350).
pub fn parse_loadavg_milli(text: &str) -> Option<u32> {
    let field = text.split_whitespace().next()?;
    let (whole, frac) = field.split_once('.').unwrap_or((field, "0"));
    let whole: u32 = whole.parse().ok()?;
    let mut frac_digits: String = frac.chars().take(3).collect();
    if frac_digits.is_empty() || !frac_digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    while frac_digits.len() < 3 {
        frac_digits.push('0');
    }
    whole
        .min(1_000_000)
        .checked_mul(1000)?
        .checked_add(frac_digits.parse().ok()?)
}

/// Missing measurements never raise pressure: monitoring must not stop merely
/// because /proc is unreadable.
pub fn pressure(available_kb: Option<u64>, load_milli: Option<u32>) -> Pressure {
    let mem = match available_kb {
        Some(kb) if kb < CRITICAL_AVAILABLE_KB => Pressure::Critical,
        Some(kb) if kb < CONSTRAINED_AVAILABLE_KB => Pressure::Constrained,
        _ => Pressure::Normal,
    };
    let load = match load_milli {
        Some(l) if l >= CRITICAL_LOAD_MILLI => Pressure::Critical,
        Some(l) if l >= CONSTRAINED_LOAD_MILLI => Pressure::Constrained,
        _ => Pressure::Normal,
    };
    mem.max(load)
}

fn read_small(path: &str) -> Option<String> {
    let mut text = String::new();
    File::open(path)
        .ok()?
        .take(16 * 1024)
        .read_to_string(&mut text)
        .ok()?;
    Some(text)
}

pub fn sample() -> (Pressure, Option<u64>) {
    let avail = read_small("/proc/meminfo").and_then(|t| parse_meminfo_available_kb(&t));
    let load = read_small("/proc/loadavg").and_then(|t| parse_loadavg_milli(&t));
    (pressure(avail, load), avail)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_proc_formats_and_rejects_garbage() {
        assert_eq!(
            parse_meminfo_available_kb("MemTotal: 1 kB\nMemAvailable:  345678 kB\n"),
            Some(345_678)
        );
        assert_eq!(parse_meminfo_available_kb("MemAvailable: x kB"), None);
        assert_eq!(parse_meminfo_available_kb(""), None);
        assert_eq!(parse_loadavg_milli("0.35 0.10 0.05 1/100 99"), Some(350));
        assert_eq!(parse_loadavg_milli("12.5 1 1"), Some(12_500));
        assert_eq!(parse_loadavg_milli("abc"), None);
        assert_eq!(parse_loadavg_milli("1.x"), None);
        assert_eq!(parse_loadavg_milli(""), None);
    }

    #[test]
    fn pressure_levels_and_boundaries() {
        assert_eq!(pressure(None, None), Pressure::Normal);
        assert_eq!(
            pressure(Some(CONSTRAINED_AVAILABLE_KB), Some(0)),
            Pressure::Normal
        );
        assert_eq!(
            pressure(Some(CONSTRAINED_AVAILABLE_KB - 1), None),
            Pressure::Constrained
        );
        assert_eq!(
            pressure(Some(CRITICAL_AVAILABLE_KB), None),
            Pressure::Constrained
        );
        assert_eq!(
            pressure(Some(CRITICAL_AVAILABLE_KB - 1), None),
            Pressure::Critical
        );
        assert_eq!(
            pressure(Some(1 << 30), Some(CONSTRAINED_LOAD_MILLI)),
            Pressure::Constrained
        );
        assert_eq!(
            pressure(Some(1 << 30), Some(CRITICAL_LOAD_MILLI)),
            Pressure::Critical
        );
        assert_eq!(pressure(Some(0), Some(0)), Pressure::Critical);
        assert!(Pressure::Critical > Pressure::Constrained);
        assert_eq!(Pressure::Normal.as_str(), "normal");
    }
}

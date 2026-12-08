//! Bounded in-RAM event ring and the versioned status document.

use std::collections::VecDeque;
use std::fmt::Write as _;

pub const EVENT_CAPACITY: usize = 32;
pub const STATUS_SCHEMA: u32 = 1;
const RATE_LIMIT_SECONDS: u64 = 5;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Event {
    pub at: u64,
    pub kind: &'static str,
    pub detail: String,
}

#[derive(Debug, Default)]
pub struct EventLog {
    ring: VecDeque<Event>,
    last: Option<(&'static str, String, u64)>,
}

impl EventLog {
    /// Append an event; an identical consecutive event within five seconds is
    /// dropped (rate-limited logging) and the ring never exceeds its bound.
    pub fn push(&mut self, at: u64, kind: &'static str, detail: &str) {
        let detail: String = detail
            .chars()
            .filter(|c| c.is_ascii_graphic() || *c == ' ')
            .take(96)
            .collect();
        if let Some((k, d, t)) = &self.last {
            if *k == kind && *d == detail && at.saturating_sub(*t) < RATE_LIMIT_SECONDS {
                return;
            }
        }
        self.last = Some((kind, detail.clone(), at));
        if self.ring.len() >= EVENT_CAPACITY {
            self.ring.pop_front();
        }
        self.ring.push_back(Event { at, kind, detail });
    }

    pub fn len(&self) -> usize {
        self.ring.len()
    }

    pub fn is_empty(&self) -> bool {
        self.ring.is_empty()
    }

    pub fn iter(&self) -> impl Iterator<Item = &Event> {
        self.ring.iter()
    }

    pub fn count(&self, kind: &str) -> usize {
        self.ring.iter().filter(|e| e.kind == kind).count()
    }
}

/// Escape for embedding in a JSON string (input is already ASCII-graphic).
pub fn json_escape(input: &str) -> String {
    let mut out = String::with_capacity(input.len());
    for c in input.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            c if (c as u32) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn ring_is_bounded_and_rate_limited() {
        let mut log = EventLog::default();
        assert!(log.is_empty());
        for i in 0..200 {
            log.push(i * 10, "tick", &format!("n{i}"));
        }
        assert_eq!(log.len(), EVENT_CAPACITY);
        let mut log = EventLog::default();
        log.push(100, "x", "same");
        log.push(101, "x", "same");
        log.push(106, "x", "same");
        assert_eq!(log.count("x"), 2);
    }

    #[test]
    fn details_are_sanitised_and_bounded() {
        let mut log = EventLog::default();
        log.push(1, "k", &format!("a\n\"b\"\u{7}{}", "z".repeat(500)));
        let e = log
            .iter()
            .next()
            .map(|e| e.detail.clone())
            .unwrap_or_default();
        assert!(e.len() <= 96 && !e.contains('\n') && !e.contains('\u{7}'));
        assert_eq!(json_escape("a\"b\\c\u{1}"), "a\\\"b\\\\c\\u0001");
    }
}

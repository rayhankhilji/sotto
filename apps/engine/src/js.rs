//! The JavaScript built-ins the TypeScript engine leaned on, reproduced where their exact behaviour shows
//! up in output: UTF-16 lengths and slices, `trim`, `\s`, ICU collation (`localeCompare`), regexes with
//! ASCII `\b`/`\w`/`\d`, and `String.prototype.replace` patterns.

use regex::{Captures, Regex};
use std::cmp::Ordering;

/// JavaScript's `\s` (WhiteSpace and LineTerminator).
pub fn is_space(c: char) -> bool {
    matches!(
        c,
        '\t' | '\n' | '\u{0B}' | '\u{0C}' | '\r' | ' ' | '\u{A0}' | '\u{1680}' | '\u{2000}'
            ..='\u{200A}' | '\u{2028}' | '\u{2029}' | '\u{202F}' | '\u{205F}' | '\u{3000}' | '\u{FEFF}'
    )
}

/// ASCII `\w`.
pub fn is_word(c: char) -> bool {
    c.is_ascii_alphanumeric() || c == '_'
}

/// `String.prototype.trim`.
pub fn trim(s: &str) -> &str {
    s.trim_matches(is_space)
}

pub fn trim_end(s: &str) -> &str {
    s.trim_end_matches(is_space)
}

/// `.length`: UTF-16 code units.
pub fn len16(s: &str) -> usize {
    s.chars().map(char::len_utf16).sum()
}

/// Byte offset of UTF-16 offset `n` (clamped). A cut inside a surrogate pair rounds down.
pub fn byte_at16(s: &str, n: usize) -> usize {
    let mut units = 0;
    for (i, c) in s.char_indices() {
        let next = units + c.len_utf16();
        if next > n {
            return i;
        }
        units = next;
    }
    s.len()
}

/// UTF-16 offset of byte offset `b`.
pub fn units_before(s: &str, b: usize) -> usize {
    len16(&s[..b])
}

/// `.slice(start, end)` in UTF-16 units (non-negative bounds).
pub fn slice16(s: &str, start: usize, end: usize) -> &str {
    let a = byte_at16(s, start);
    let b = byte_at16(s, end).max(a);
    &s[a..b]
}

/// `.lastIndexOf(needle)` in UTF-16 units.
pub fn last_index16(s: &str, needle: &str) -> Option<usize> {
    s.rfind(needle).map(|b| units_before(s, b))
}

/// `charAt(0).toUpperCase() + slice(1)`.
pub fn upper_first(s: &str) -> String {
    let mut chars = s.chars();
    match chars.next() {
        Some(c) => c.to_uppercase().chain(chars).collect(),
        None => String::new(),
    }
}

/// `charAt(0).toLowerCase() + slice(1)`.
pub fn lower_first(s: &str) -> String {
    let mut chars = s.chars();
    match chars.next() {
        Some(c) => c.to_lowercase().chain(chars).collect(),
        None => String::new(),
    }
}

macro_rules! js_space {
    () => {
        r"\t\n\x0B\x0C\r \x{A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}\x{FEFF}"
    };
}

/// Compile a regex written in JavaScript syntax: `\b`, `\w` and `\d` mean their ASCII forms, `\s` is
/// JavaScript's whitespace set, `\/` is `/`.
/// Lookarounds and backreferences are not supported (the callers hand-code those).
pub fn re(pattern: &str) -> Regex {
    let mut out = String::with_capacity(pattern.len() + 16);
    let mut in_class = false;
    let mut chars = pattern.chars().peekable();
    while let Some(c) = chars.next() {
        match c {
            '\\' => {
                let Some(next) = chars.next() else {
                    out.push('\\');
                    break;
                };
                match (next, in_class) {
                    ('b', false) => out.push_str("(?-u:\\b)"),
                    ('w', false) => out.push_str("[0-9A-Za-z_]"),
                    ('w', true) => out.push_str("0-9A-Za-z_"),
                    ('W', false) => out.push_str("[^0-9A-Za-z_]"),
                    ('d', false) => out.push_str("[0-9]"),
                    ('d', true) => out.push_str("0-9"),
                    ('s', false) => out.push_str(concat!("[", js_space!(), "]")),
                    ('s', true) => out.push_str(js_space!()),
                    ('S', false) => out.push_str(concat!("[^", js_space!(), "]")),
                    ('/', _) => out.push('/'),
                    _ => {
                        out.push('\\');
                        out.push(next);
                    }
                }
            }
            '[' if !in_class => {
                in_class = true;
                out.push('[');
                if chars.peek() == Some(&'^') {
                    out.push('^');
                    chars.next();
                }
                // A literal ']' first in a class.
                if chars.peek() == Some(&']') {
                    out.push_str("\\]");
                    chars.next();
                }
            }
            '[' if in_class => out.push_str("\\["),
            ']' if in_class => {
                in_class = false;
                out.push(']');
            }
            _ => out.push(c),
        }
    }
    Regex::new(&out).unwrap_or_else(|e| panic!("bad regex {pattern}: {e}"))
}

/// A lazily compiled JavaScript-syntax regex: `static R: Lazy = lazy_re!("...")`.
#[macro_export]
macro_rules! js_re {
    ($pattern:expr) => {{
        static RE: std::sync::LazyLock<regex::Regex> = std::sync::LazyLock::new(|| $crate::js::re($pattern));
        &*RE
    }};
}

/// The replacement string of `String.prototype.replace`: `$$`, `$&`, `` $` ``, `$'`, `$1`…`$99`.
pub fn expand(caps: &Captures, text: &str, replacement: &str) -> String {
    if !replacement.contains('$') {
        return replacement.to_string();
    }
    let m = caps.get(0).expect("group 0");
    let bytes = replacement.as_bytes();
    let mut out = String::new();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'$' && i + 1 < bytes.len() {
            match bytes[i + 1] {
                b'$' => {
                    out.push('$');
                    i += 2;
                    continue;
                }
                b'&' => {
                    out.push_str(m.as_str());
                    i += 2;
                    continue;
                }
                b'`' => {
                    out.push_str(&text[..m.start()]);
                    i += 2;
                    continue;
                }
                b'\'' => {
                    out.push_str(&text[m.end()..]);
                    i += 2;
                    continue;
                }
                d if d.is_ascii_digit() => {
                    let one = (d - b'0') as usize;
                    let two = bytes.get(i + 2).filter(|c| c.is_ascii_digit()).map(|c| one * 10 + (c - b'0') as usize);
                    if let Some(n) = two.filter(|n| *n >= 1 && *n < caps.len()) {
                        out.push_str(caps.get(n).map_or("", |g| g.as_str()));
                        i += 3;
                        continue;
                    }
                    if one >= 1 && one < caps.len() {
                        out.push_str(caps.get(one).map_or("", |g| g.as_str()));
                        i += 2;
                        continue;
                    }
                }
                _ => {}
            }
        }
        let ch = replacement[i..].chars().next().expect("char");
        out.push(ch);
        i += ch.len_utf8();
    }
    out
}

/// `text.replace(/re/g, replacement)`.
pub fn replace_all(re: &Regex, text: &str, replacement: &str) -> String {
    re.replace_all(text, |caps: &Captures| expand(caps, text, replacement)).into_owned()
}

/// `text.replace(/re/, replacement)`: the first match only.
pub fn replace_first(re: &Regex, text: &str, replacement: &str) -> String {
    re.replace(text, |caps: &Captures| expand(caps, text, replacement)).into_owned()
}

/// `a.localeCompare(b)` as ICU's root collation orders it: punctuation in DUCET order, then digits, then
/// letters, comparing base letters first, then accents, then case (lower before upper).
pub fn locale_compare(a: &str, b: &str) -> Ordering {
    let ka = collation_keys(a);
    let kb = collation_keys(b);
    let primary = |k: &[(u32, u8, u8)]| k.iter().map(|w| w.0).filter(|p| *p != 0).collect::<Vec<_>>();
    let secondary = |k: &[(u32, u8, u8)]| k.iter().filter(|w| w.0 != 0 || w.1 != 0).map(|w| w.1).collect::<Vec<_>>();
    let tertiary = |k: &[(u32, u8, u8)]| k.iter().filter(|w| w.0 != 0).map(|w| w.2).collect::<Vec<_>>();
    primary(&ka)
        .cmp(&primary(&kb))
        .then_with(|| secondary(&ka).cmp(&secondary(&kb)))
        .then_with(|| tertiary(&ka).cmp(&tertiary(&kb)))
        .then_with(|| a.cmp(b))
}

const PUNCTUATION_ORDER: &str = " _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$";

fn collation_keys(s: &str) -> Vec<(u32, u8, u8)> {
    use unicode_normalization::UnicodeNormalization;
    let mut out = Vec::new();
    for c in s.chars() {
        let mut decomposed = std::iter::once(c).nfd();
        let base = decomposed.next().unwrap_or(c);
        let accented = decomposed.next().is_some();
        let secondary = u8::from(accented);
        let key = if let Some(i) = PUNCTUATION_ORDER.find(base) {
            (1 + i as u32, secondary, 0)
        } else if base.is_ascii_digit() {
            (100 + (base as u32 - '0' as u32), secondary, 0)
        } else if base.is_ascii_alphabetic() {
            let lower = base.to_ascii_lowercase();
            (200 + (lower as u32 - 'a' as u32), secondary, u8::from(base.is_ascii_uppercase()))
        } else if ('\u{300}'..='\u{36F}').contains(&base) {
            (0, 1, 0)
        } else {
            let lower = base.to_lowercase().next().unwrap_or(base);
            (1000 + lower as u32, secondary, u8::from(lower != base))
        };
        out.push(key);
    }
    out
}

/// `new Date(ms).toISOString()`.
pub fn iso_time(ms: i64) -> String {
    let (y, mo, d, h, mi, s, milli) = civil(ms);
    format!("{y:04}-{mo:02}-{d:02}T{h:02}:{mi:02}:{s:02}.{milli:03}Z")
}

/// Milliseconds since the epoch, now.
pub fn now_ms() -> i64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0)
}

/// UTC calendar fields of an epoch time in ms: (year, month, day, hour, minute, second, ms).
pub fn civil(ms: i64) -> (i64, u32, u32, u32, u32, u32, u32) {
    let days = ms.div_euclid(86_400_000);
    let rem = ms.rem_euclid(86_400_000);
    // Howard Hinnant's days-from-civil inverse.
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let m = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    let y = yoe + era * 400 + i64::from(m <= 2);
    (y, m, d, (rem / 3_600_000) as u32, (rem / 60_000 % 60) as u32, (rem / 1000 % 60) as u32, (rem % 1000) as u32)
}

/// Parse an ISO 8601 date-time the way `new Date(iso)` does for the forms servers send
/// ("2026-12-21T00:00:00.000Z", "+01:00" offsets, a bare date). None when it isn't one.
pub fn parse_iso(s: &str) -> Option<i64> {
    let s = trim(s);
    let num = |t: &str| -> Option<i64> {
        if t.is_empty() || !t.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        t.parse().ok()
    };
    let (date, time) = match s.find('T') {
        Some(i) => (&s[..i], Some(&s[i + 1..])),
        None => (s, None),
    };
    let mut parts = date.split('-');
    let y = num(parts.next()?)?;
    let mo = parts.next().map_or(Some(1), num)?;
    let d = parts.next().map_or(Some(1), num)?;
    if parts.next().is_some() || !(1..=12).contains(&mo) || !(1..=31).contains(&d) {
        return None;
    }
    let mut ms = days_from_civil(y, mo as u32, d as u32) * 86_400_000;
    if let Some(time) = time {
        let (clock, offset) = if let Some(t) = time.strip_suffix('Z') {
            (t, 0)
        } else if let Some(i) = time.rfind(['+', '-']) {
            let sign = if time.as_bytes()[i] == b'-' { -1 } else { 1 };
            let off = &time[i + 1..];
            let (oh, om) = off.split_once(':').unwrap_or((off, "0"));
            (&time[..i], sign * (num(oh)? * 60 + num(om)?) * 60_000)
        } else {
            (time, 0)
        };
        let mut fields = clock.split(':');
        let h = num(fields.next()?)?;
        let mi = num(fields.next()?)?;
        let (sec, frac) = match fields.next() {
            Some(sf) => match sf.split_once('.') {
                Some((a, b)) => (num(a)?, {
                    let digits: String = b.chars().take(3).collect();
                    num(&digits)? * 10_i64.pow(3 - digits.len() as u32)
                }),
                None => (num(sf)?, 0),
            },
            None => (0, 0),
        };
        if h > 24 || mi > 59 || sec > 59 {
            return None;
        }
        ms += ((h * 60 + mi) * 60 + sec) * 1000 + frac - offset;
    }
    Some(ms)
}

fn days_from_civil(y: i64, m: u32, d: u32) -> i64 {
    let y = if m <= 2 { y - 1 } else { y };
    let era = y.div_euclid(400);
    let yoe = y - era * 400;
    let mp = (i64::from(m) + 9) % 12;
    let doy = (153 * mp + 2) / 5 + i64::from(d) - 1;
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
    era * 146_097 + doe - 719_468
}

/// `toLocaleString("en-GB", { weekday: "short", day: "numeric", month: "short", hour: "2-digit",
/// minute: "2-digit", timeZoneName: "short" })`, given the offset and zone name to show.
pub fn en_gb_short(ms: i64, offset_minutes: i64, zone: &str) -> String {
    const DAYS: [&str; 7] = ["Thu", "Fri", "Sat", "Sun", "Mon", "Tue", "Wed"];
    const MONTHS: [&str; 12] = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
    let local = ms + offset_minutes * 60_000;
    let (_, mo, d, h, mi, _, _) = civil(local);
    let weekday = DAYS[local.div_euclid(86_400_000).rem_euclid(7) as usize];
    format!("{weekday} {d} {}, {h:02}:{mi:02} {zone}", MONTHS[mo as usize - 1])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn collation_matches_icu() {
        let mut chars: Vec<String> = (0x20u8..0x7f).map(|c| (c as char).to_string()).collect();
        chars.sort_by(|a, b| locale_compare(a, b));
        assert_eq!(
            chars.concat(),
            " _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$0123456789aAbBcCdDeEfFgGhHiIjJkKlLmMnNoOpPqQrRsStTuUvVwWxXyYzZ"
        );
        let mut names = vec![
            "_x",
            ".gitignore",
            "1a",
            "a",
            "A",
            "a b",
            "a_b",
            "a-b",
            "a.b",
            "a.c",
            "a1",
            "ab",
            "aB",
            "Ab",
            "AB",
            "ab.",
            "b",
            "B",
            "e",
            "é",
            "ea",
            "éa",
            "eb",
            "f",
            "package.json",
            "README.md",
            "src",
            "Src",
        ];
        let expected = names.clone();
        names.reverse();
        names.sort_by(|a, b| locale_compare(a, b));
        assert_eq!(names, expected);
    }

    #[test]
    fn dates() {
        let ms = parse_iso("2026-12-21T00:00:00.000Z").unwrap();
        assert_eq!(iso_time(ms), "2026-12-21T00:00:00.000Z");
        assert_eq!(en_gb_short(ms, 0, "UTC"), "Mon 21 Dec, 00:00 UTC");
        let july = parse_iso("2026-07-03T15:04:00.000Z").unwrap();
        assert_eq!(en_gb_short(july, 60, "BST"), "Fri 3 Jul, 16:04 BST");
        assert_eq!(parse_iso("2026-07-03T16:04:00+01:00"), Some(july));
        assert_eq!(parse_iso("not a date"), None);
    }

    #[test]
    fn utf16() {
        assert_eq!(len16("a😀b"), 4);
        assert_eq!(slice16("a😀b", 0, 3), "a😀");
        assert_eq!(slice16("a😀b", 0, 2), "a");
    }

    #[test]
    fn replacement_patterns() {
        let r = re(r"(\w+)@");
        assert_eq!(replace_all(&r, "ab@ cd@", "<$1|$&|$$>"), "<ab|ab@|$> <cd|cd@|$>");
    }
}

//! Text normalisation shared by retrieval and fidelity: lowercase, fold punctuation and accents, split into
//! tokens, and a light stemmer so "shadows", "shadowed" and "shadow" meet.

use crate::js;
use std::collections::HashSet;
use std::sync::LazyLock;

static STOPWORDS: LazyLock<HashSet<&'static str>> = LazyLock::new(|| {
    concat!(
        "a an the and or but if then so of to in on at by for with from into onto over under as is are was were be been ",
        "being it its it's this that these those there here i me my we our you your he she they them their his her ",
        "do does did doing have has had just like really kind sort bit some any very much more most also too can could ",
        "would should will shall may might must want wanna gonna need make made get got let lets thing things stuff ",
        "um uh er erm yeah okay ok basically actually literally maybe probably something not no all what when where how why ",
        "which who whom one ones up out about than"
    )
    .split(' ')
    .collect()
});

pub fn is_stopword(token: &str) -> bool {
    STOPWORDS.contains(token)
}

fn is_edge_punct(c: char) -> bool {
    matches!(c, '\'' | '.' | '-' | '/')
}

/// Lowercase, strip accents, turn every non-alphanumeric run (except intra-word ' . - /) into a space.
/// The result is ASCII.
/// Whether `needle` occurs in `hay` as whole words, both already folded: "api" is in "the api layer", never in
/// "rapidly", and "orm" is not in "format". With `inflect`, a plain ending may follow a needle that ends in a
/// letter ("apis", "jump buffers", "quantized").
pub fn has_phrase(hay: &str, needle: &str, inflect: bool) -> bool {
    let needle = needle.trim();
    if needle.is_empty() {
        return false;
    }
    let word = |c: Option<char>| c.is_some_and(char::is_alphanumeric);
    let endings: &[&str] = if inflect && needle.ends_with(|c: char| c.is_alphabetic()) {
        &["", "s", "es", "ed", "d", "ing"]
    } else {
        &[""]
    };
    hay.match_indices(needle).any(|(at, _)| {
        if word(hay[..at].chars().next_back()) {
            return false;
        }
        let rest = &hay[at + needle.len()..];
        endings.iter().any(|e| rest.starts_with(e) && !word(rest[e.len()..].chars().next()))
    })
}

pub fn fold(text: &str) -> String {
    use unicode_normalization::UnicodeNormalization;
    let lowered: String =
        text.nfkd().filter(|c| !('\u{300}'..='\u{36F}').contains(c)).collect::<String>().to_lowercase();
    let kept: Vec<char> = lowered
        .chars()
        .map(|c| match c {
            '\u{2019}' | '\u{2018}' => '\'',
            c if c.is_ascii_lowercase() || c.is_ascii_digit() => c,
            '\'' | '.' | '-' | '/' | '+' | '#' => c,
            c if js::is_space(c) => c,
            _ => ' ',
        })
        .collect();
    // (^|\s)['.\-/]+  and  ['.\-/]+(?=\s|$)  become a space.
    let mut out = String::with_capacity(kept.len());
    let mut i = 0;
    while i < kept.len() {
        let c = kept[i];
        let at_start = i == 0 && is_edge_punct(c);
        let after_space = js::is_space(c) && kept.get(i + 1).is_some_and(|n| is_edge_punct(*n));
        if at_start || after_space {
            let mut j = if after_space { i + 1 } else { i };
            while j < kept.len() && is_edge_punct(kept[j]) {
                j += 1;
            }
            out.push(' ');
            i = j;
            continue;
        }
        if is_edge_punct(c) {
            let mut j = i;
            while j < kept.len() && is_edge_punct(kept[j]) {
                j += 1;
            }
            if j == kept.len() || js::is_space(kept[j]) {
                out.push(' ');
            } else {
                out.extend(&kept[i..j]);
            }
            i = j;
            continue;
        }
        out.push(c);
        i += 1;
    }
    let mut collapsed = String::with_capacity(out.len());
    for word in out.split(js::is_space).filter(|w| !w.is_empty()) {
        if !collapsed.is_empty() {
            collapsed.push(' ');
        }
        collapsed.push_str(word);
    }
    collapsed
}

/// Light suffix stripping. Conservative: only touches tokens long enough that the stem stays meaningful.
/// Tokens are ASCII (they come from `fold`).
pub fn stem(token: &str) -> String {
    let mut t = token.strip_suffix("'s").unwrap_or(token).to_string();
    let n = t.len();
    if n > 5 && t.ends_with("ies") {
        t.truncate(n - 3);
        t.push('y');
        return t;
    }
    if n > 5 && t.ends_with("ing") {
        t.truncate(n - 3);
    } else if n > 4 && t.ends_with("ed") {
        t.truncate(n - 2);
    } else if n > 4 && (t.ends_with("ss") || t.ends_with("us") || t.ends_with("is")) {
        return t;
    } else if n > 4 && (t.ends_with("ches") || t.ends_with("shes") || t.ends_with("sses") || t.ends_with("xes")) {
        t.truncate(n - 2);
    } else if n > 3 && t.ends_with('s') {
        t.truncate(n - 1);
    }
    if t.len() > 3 && t.ends_with('e') {
        t.pop();
    }
    let b = t.as_bytes();
    if b.len() > 3 {
        let (x, y) = (b[b.len() - 2], b[b.len() - 1]);
        if x == y && b"bdgklmnprt".contains(&y) {
            t.pop();
        }
    }
    t
}

pub fn tokens(text: &str) -> Vec<String> {
    let folded = fold(text);
    if folded.is_empty() { Vec::new() } else { folded.split(' ').map(String::from).collect() }
}

pub fn stems(text: &str) -> Vec<String> {
    tokens(text).iter().map(|t| stem(t)).collect()
}

/// Stemmed tokens with stopwords removed: the words that carry meaning.
pub fn content_stems(text: &str) -> Vec<String> {
    tokens(text).iter().filter(|t| !is_stopword(t) && t.len() > 1).map(|t| stem(t)).collect()
}

/// True when every stem of `phrase` appears contiguously in `haystack`.
pub fn contains_sequence(haystack: &[String], phrase: &[String]) -> bool {
    if phrase.is_empty() || phrase.len() > haystack.len() {
        return false;
    }
    haystack.windows(phrase.len()).any(|w| w == phrase)
}

/// Share of `part`'s content stems that occur anywhere in `whole`. 1 when `part` has no content words.
pub fn coverage(part: &str, whole: &HashSet<String>) -> f64 {
    let words = content_stems(part);
    if words.is_empty() {
        return 1.0;
    }
    let hit = words.iter().filter(|w| whole.contains(*w)).count();
    hit as f64 / words.len() as f64
}

/// FNV-1a 32-bit over UTF-16 code units, hex.
pub fn hash(text: &str) -> String {
    let mut h: u32 = 0x811c9dc5;
    for unit in text.encode_utf16() {
        h ^= u32::from(unit);
        h = h.wrapping_mul(0x01000193);
    }
    format!("{h:08x}")
}

/// Numbers as written ("55", "2.5", "1,000"; not the "3" of "3D"):
/// `/(?<![\w.])(\d+(?:[.,]\d+)*)(?![dD]\b)/g`, backtracking included.
pub fn numbers_in(text: &str) -> Vec<String> {
    let chars: Vec<char> = text.chars().collect();
    let mut out = Vec::new();
    let mut i = 0;
    while i < chars.len() {
        let behind_ok = i == 0 || !(js::is_word(chars[i - 1]) || chars[i - 1] == '.');
        if !chars[i].is_ascii_digit() || !behind_ok {
            i += 1;
            continue;
        }
        // Valid ends: right after any digit of the greedy \d+(?:[.,]\d+)* run.
        let mut ends = Vec::new();
        let mut j = i;
        loop {
            while j < chars.len() && chars[j].is_ascii_digit() {
                j += 1;
                ends.push(j);
            }
            if j + 1 < chars.len() && matches!(chars[j], '.' | ',') && chars[j + 1].is_ascii_digit() {
                j += 1;
            } else {
                break;
            }
        }
        let ahead_ok = |e: usize| {
            !(e < chars.len() && matches!(chars[e], 'd' | 'D') && chars.get(e + 1).is_none_or(|c| !js::is_word(*c)))
        };
        match ends.iter().rev().find(|e| ahead_ok(**e)) {
            Some(&e) => {
                out.push(chars[i..e].iter().filter(|c| **c != ',').collect());
                i = e;
            }
            None => i += 1,
        }
    }
    out
}

pub fn number_word(w: &str) -> Option<&'static str> {
    Some(match w {
        "zero" => "0",
        "one" => "1",
        "two" => "2",
        "three" => "3",
        "four" => "4",
        "five" => "5",
        "six" => "6",
        "seven" => "7",
        "eight" => "8",
        "nine" => "9",
        "ten" => "10",
        "eleven" => "11",
        "twelve" => "12",
        "fifteen" => "15",
        "twenty" => "20",
        "thirty" => "30",
        "forty" => "40",
        "fifty" => "50",
        "sixty" => "60",
        "hundred" => "100",
        "thousand" => "1000",
        _ => return None,
    })
}

/// Spoken number words replaced by digits ("at three" → "at 3").
pub fn with_digits(text: &str) -> String {
    crate::js_re!("[A-Za-z]+")
        .replace_all(text, |c: &regex::Captures| {
            let w = &c[0];
            number_word(&w.to_ascii_lowercase()).map_or_else(|| w.to_string(), String::from)
        })
        .into_owned()
}

/// Numbers spoken as words in an utterance, so "sixty fps" grounds a rendered "60".
pub fn spoken_numbers(text: &str) -> Vec<String> {
    tokens(text).iter().filter_map(|t| number_word(t)).map(String::from).collect()
}

/// Cut to `max` UTF-16 units, on a word boundary when one is near, with an ellipsis.
pub fn truncate(text: &str, max: usize) -> String {
    if js::len16(text) <= max {
        return text.to_string();
    }
    let cut = js::slice16(text, 0, max);
    let last_space = js::last_index16(cut, " ");
    let kept = match last_space {
        Some(s) if s as f64 > max as f64 * 0.6 => js::slice16(cut, 0, s),
        _ => cut,
    };
    format!("{}…", js::trim_end(kept))
}

#[cfg(test)]
mod tests {
    #[test]
    fn phrases_match_on_word_boundaries_only() {
        use super::has_phrase;
        assert!(!has_phrase("show it on the landing page rapidly", "api", true));
        assert!(!has_phrase("keep the date format", "orm", true));
        assert!(!has_phrase("start it", "art", false));
        assert!(has_phrase("call the api, then cache it", "api", false));
        assert!(has_phrase("both apis time out", "api", true));
        assert!(has_phrase("add two jump buffers", "jump buffer", true));
        assert!(!has_phrase("add two jump buffers", "jump buffer", false));
        assert!(has_phrase("wrap it in c++ now", "c++", true));
        assert!(!has_phrase("anything", "", true));
    }

    use super::*;

    fn strings(xs: &[&str]) -> Vec<String> {
        xs.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn stemming_makes_spoken_variants_meet() {
        assert_eq!(stem("shadows"), stem("shadow"));
        assert_eq!(stem("baked"), stem("bake"));
        assert_eq!(stem("baking"), stem("bake"));
        assert_eq!(stem("dropped"), stem("drop"));
        assert_eq!(stem("bodies"), "body");
        assert_eq!(stem("glass"), "glass");
    }

    #[test]
    fn fold_strips_accents_and_punctuation_but_keeps_file_names() {
        assert_eq!(fold("Café — “glow”, src/App.tsx!"), "cafe glow src/app.tsx");
        assert_eq!(fold("'quoted' ..dots.. a.b x-"), "quoted dots a.b x");
    }

    #[test]
    fn phrase_containment_works_on_stems() {
        assert!(contains_sequence(
            &stems("all the light bouncing off the walls"),
            &stems("light bounces off the walls")
        ));
        assert!(!contains_sequence(&stems("light off"), &stems("light bounces off")));
    }

    #[test]
    fn content_stems_drop_filler() {
        assert_eq!(content_stems("um so I want like a really big forest"), strings(&["big", "forest"]));
    }

    #[test]
    fn numbers_written_and_spoken() {
        assert_eq!(numbers_in("target 55 fps, 1,000 trees and 2.5s"), strings(&["55", "1000", "2.5"]));
        assert_eq!(spoken_numbers("sixty frames and four loops"), strings(&["60", "4"]));
        assert_eq!(numbers_in("a 3D scene at 60fps"), strings(&["60"]));
        // Backtracking: JavaScript gives "3" for "30d".
        assert_eq!(numbers_in("30d"), strings(&["3"]));
    }

    #[test]
    fn digits_replace_number_words() {
        assert_eq!(with_digits("at Three or sixty"), "at 3 or 60");
    }
}

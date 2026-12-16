//! The user's own words (names, project words). Speech-to-text and models break them apart or recase them
//! ("moss runner", "Sotto kit"); every spoken variant maps back to the user's spelling. Pure.

use crate::contracts::UserTerm;
use crate::js;
use regex::Regex;

fn is_separator(c: char) -> bool {
    js::is_space(c) || matches!(c, '-' | '_' | '.')
}

/// Split like `/[\s\-_.]+|(?<=[a-z0-9])(?=[A-Z])/`, dropping empty parts.
fn parts(term: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut current = String::new();
    let mut prev: Option<char> = None;
    for c in term.chars() {
        if is_separator(c) {
            if !current.is_empty() {
                out.push(std::mem::take(&mut current));
            }
            prev = Some(c);
            continue;
        }
        if c.is_ascii_uppercase()
            && prev.is_some_and(|p| p.is_ascii_lowercase() || p.is_ascii_digit())
            && !current.is_empty()
        {
            out.push(std::mem::take(&mut current));
        }
        current.push(c);
        prev = Some(c);
    }
    if !current.is_empty() {
        out.push(current);
    }
    out
}

/// "moss-runner" and "SottoKit" match their spaced, hyphenated, recased and joined forms. The letter-or-number
/// boundaries on either side are checked by `find_all`.
fn pattern(term: &str) -> Option<Regex> {
    let parts = parts(js::trim(term));
    if parts.is_empty() {
        return None;
    }
    let escaped: Vec<String> = parts.iter().map(|p| regex::escape(p)).collect();
    Regex::new(&format!("(?i){}", escaped.join(r"[\s\-_.]*"))).ok()
}

fn is_letter_or_number(c: char) -> bool {
    c.is_alphanumeric()
}

/// Matches of `re` with `(?<![\p{L}\p{N}])` before and `(?![\p{L}\p{N}])` after, left to right.
fn find_all(re: &Regex, text: &str) -> Vec<(usize, usize)> {
    let mut out = Vec::new();
    let mut at = 0;
    while at <= text.len() {
        let Some(m) = re.find_at(text, at) else { break };
        let before_ok = !text[..m.start()].chars().next_back().is_some_and(is_letter_or_number);
        let after_ok = !text[m.end()..].chars().next().is_some_and(is_letter_or_number);
        if before_ok && after_ok && m.end() > m.start() {
            out.push((m.start(), m.end()));
            at = m.end();
        } else {
            at = m.start() + text[m.start()..].chars().next().map_or(1, char::len_utf8);
        }
    }
    out
}

/// The user terms said (in any spoken form) somewhere in `text`.
pub fn heard_terms(text: &str, terms: &[UserTerm]) -> Vec<UserTerm> {
    terms.iter().filter(|t| pattern(&t.term).is_some_and(|re| !find_all(&re, text).is_empty())).cloned().collect()
}

/// Every variant of a user term in `text`, written the user's way.
pub fn protect_spellings(text: &str, terms: &[UserTerm]) -> String {
    let mut out = text.to_string();
    // Longest first, so "Sotto Cloud" is matched before "Sotto" can take part of it.
    let mut sorted: Vec<&UserTerm> = terms.iter().collect();
    sorted.sort_by_key(|t| std::cmp::Reverse(js::len16(&t.term)));
    for t in sorted {
        let Some(re) = pattern(&t.term) else { continue };
        let spans = find_all(&re, &out);
        if spans.is_empty() {
            continue;
        }
        let spelled = js::trim(&t.term);
        let mut next = String::with_capacity(out.len());
        let mut last = 0;
        for (s, e) in spans {
            next.push_str(&out[last..s]);
            next.push_str(&expand_plain(spelled, &out, s, e));
            last = e;
        }
        next.push_str(&out[last..]);
        out = next;
    }
    out
}

/// `$$`, `$&`, `` $` `` and `$'` in a replacement string (the term), as `String.replace` reads them.
fn expand_plain(replacement: &str, text: &str, start: usize, end: usize) -> String {
    if !replacement.contains('$') {
        return replacement.to_string();
    }
    let mut out = String::new();
    let mut chars = replacement.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '$' {
            match chars.peek() {
                Some('$') => {
                    out.push('$');
                    chars.next();
                    continue;
                }
                Some('&') => {
                    out.push_str(&text[start..end]);
                    chars.next();
                    continue;
                }
                Some('`') => {
                    out.push_str(&text[..start]);
                    chars.next();
                    continue;
                }
                Some('\'') => {
                    out.push_str(&text[end..]);
                    chars.next();
                    continue;
                }
                _ => {}
            }
        }
        out.push(c);
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn term(t: &str) -> UserTerm {
        UserTerm { term: t.into(), definition: None }
    }

    #[test]
    fn variants_map_back_to_the_users_spelling() {
        let terms = [term("moss-runner"), term("SottoKit"), term("Sotto Cloud"), term("Sotto")];
        assert_eq!(
            protect_spellings("the jump in moss runner and Moss_Runner", &terms),
            "the jump in moss-runner and moss-runner"
        );
        assert_eq!(protect_spellings("the sotto kit build", &terms), "the SottoKit build");
        assert_eq!(protect_spellings("sotto cloud and sotto", &terms), "Sotto Cloud and Sotto");
        assert_eq!(protect_spellings("mossrunnerx stays", &terms), "mossrunnerx stays");
        assert_eq!(heard_terms("tell sam the sotto kit build is green", &terms).len(), 2);
    }
}

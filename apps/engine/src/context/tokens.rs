//! Words worth matching against code: the ramble's content words, stemmed, with identifier splits, file
//! names said aloud and a few concept synonyms. Pure; shared by relevance ranking and project scoring.

use crate::js_re;
use std::collections::HashSet;

/// A word from the ramble, ready to match against path and symbol tokens.
#[derive(Clone, Debug, PartialEq)]
pub struct Term {
    /// Lowercase stem ("logging" → "log").
    pub stem: String,
    /// How much a match counts: 1 for a spoken word, less for a synonym.
    pub weight: f64,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Query {
    pub terms: Vec<Term>,
    /// Adjacent spoken words run together ("auth middleware" → "authmiddleware"), to meet `AuthMiddleware`.
    pub joins: Vec<String>,
    /// The stems each join is made of, in the same order as `joins`.
    pub join_stems: Vec<Vec<String>>,
    /// File names said outright ("paywall.swift", "auth dot ts" → "auth.ts"), lowercase.
    pub files: Vec<String>,
    /// Identifiers said as written (`AuthMiddleware`, `request_logger`), lowercase with separators removed.
    pub idents: Vec<String>,
    /// Issue or PR numbers ("#12", "issue 12", "PR 7").
    pub numbers: Vec<i64>,
}

impl Query {
    pub fn is_empty(&self) -> bool {
        self.terms.is_empty() && self.files.is_empty() && self.idents.is_empty()
    }

    pub fn has(&self, stem: &str) -> bool {
        self.terms.iter().any(|t| t.stem == stem)
    }

    pub fn weight(&self, stem: &str) -> f64 {
        self.terms.iter().filter(|t| t.stem == stem).map(|t| t.weight).fold(0.0, f64::max)
    }

    /// The same query with these stems counting for less: words a named file already accounts for.
    pub fn discounted(&self, stems: &HashSet<String>, factor: f64) -> Query {
        let mut q = self.clone();
        for t in &mut q.terms {
            if stems.contains(&t.stem) {
                t.weight *= factor;
            }
        }
        q
    }
}

/// Function words, fillers and request verbs: they say nothing about which code is meant.
const STOP: &str = "a about above actually after again agent all also am an and any anything are around as at away back \
basically be because been before being below between bit both but by can cant could did didnt do does doesnt doing done dont \
down each either else even ever every everything few fine first for from further get gets getting go goes going gonna got \
had has have having he hey her here hers him his how however i id if ill im in into is isnt it its itll ive just keep kind \
kinda know last lets like little look looks lot make makes making many may maybe me might mine more most much must my need \
needs new next no nope not now of off ok okay on once one only onto or other our out over own please pretty put quite rather \
really right said same say see seems she should so some something sort stuff such sure take than thanks that thats the their \
them then there these they thing things think this those though thing through to too try trying two uh um under until up us \
use used using very wanna want wants was way we well were what whatever when where whether which while who whom whose why \
will with without wont work works would yeah yes yet you your youre yours also sorta stuff guess mean means okay alright \
again bunch whole basically literally currently instead already ones please hmm mhm ah oh eh fix fixes fixed add adds added \
change changes changed update updates updated sort sorted handle make made let tweak improve improved clean cleanup deal \
address addressing better best good great nice nicer cool awesome bad worse properly correctly wrong";

pub fn is_stop(word: &str) -> bool {
    use std::sync::LazyLock;
    static SET: LazyLock<HashSet<&'static str>> = LazyLock::new(|| STOP.split_whitespace().collect());
    SET.contains(word)
}

/// Concept words a speaker uses for code that names the thing differently. Expansions count for less.
const SYNONYMS: [(&str, &str); 22] = [
    ("auth", "authentication authenticate login signin session jwt oauth"),
    ("login", "auth signin session"),
    ("signin", "auth login"),
    ("haptic", "haptics feedback impact vibration vibrate"),
    ("vibration", "haptic haptics"),
    ("paywall", "subscription purchase iap premium upgrade"),
    ("subscription", "paywall purchase iap"),
    ("log", "logger logging"),
    ("test", "spec"),
    ("spec", "test"),
    ("database", "db schema migration"),
    ("db", "database schema"),
    ("settings", "preferences config"),
    ("preferences", "settings"),
    ("nav", "navigation router"),
    ("navigation", "nav router route"),
    ("payment", "checkout billing stripe"),
    ("billing", "payment checkout stripe"),
    ("notification", "notify push"),
    ("style", "css theme"),
    ("button", "btn"),
    ("image", "img"),
];

/// Known source extensions, for "auth dot ts" and bare "paywall.swift".
const EXTENSIONS: &str = "ts tsx js jsx mjs cjs swift rs py go rb java kt kts scala c h cc cpp hpp m mm cs php vue svelte \
astro css scss sass less html md json yaml yml toml sql gd gdshader glsl wgsl hlsl metal shader lua dart ex exs zig sh";

pub fn is_source_ext(ext: &str) -> bool {
    EXTENSIONS.split_whitespace().any(|e| e.eq_ignore_ascii_case(ext))
}

/// Porter-lite: plural, -ing, -ed, -er, a doubled final consonant and a final e. Both sides of every match go
/// through it, so the stems only need to agree with each other.
pub fn stem(word: &str) -> String {
    let mut w = word.to_lowercase();
    if w.len() <= 3 || !w.is_ascii() {
        return w;
    }
    if w.ends_with("ies") && w.len() > 4 {
        w.truncate(w.len() - 3);
        w.push('y');
    } else if w.ends_with("sses") {
        w.truncate(w.len() - 2);
    } else if w.ends_with('s') && !w.ends_with("ss") && !w.ends_with("us") && !w.ends_with("is") {
        w.truncate(w.len() - 1);
    }
    if w.ends_with("ing") && w.len() > 5 {
        w.truncate(w.len() - 3);
    } else if (w.ends_with("ed") && w.len() > 4) || (w.ends_with("er") && w.len() > 5) {
        w.truncate(w.len() - 2);
    }
    let b = w.as_bytes();
    if b.len() > 3 && b[b.len() - 1] == b[b.len() - 2] && !b"aeioulsz".contains(&b[b.len() - 1]) {
        w.truncate(w.len() - 1);
    }
    if w.len() > 4 && w.ends_with('e') {
        w.truncate(w.len() - 1);
    }
    w
}

/// `AuthMiddleware` → ["auth", "middleware"]; `request_logger2` → ["request", "logger", "2"];
/// `HTTPServer` → ["http", "server"]. Lowercase, unstemmed.
pub fn split_ident(ident: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut cur = String::new();
    let chars: Vec<char> = ident.chars().collect();
    for (i, &c) in chars.iter().enumerate() {
        if !c.is_alphanumeric() {
            if !cur.is_empty() {
                out.push(std::mem::take(&mut cur).to_lowercase());
            }
            continue;
        }
        if let Some(&prev) = cur.chars().last().as_ref() {
            let next_lower = chars.get(i + 1).is_some_and(|n| n.is_lowercase());
            let boundary = (prev.is_lowercase() && c.is_uppercase())
                || (prev.is_uppercase() && c.is_uppercase() && next_lower)
                || (prev.is_ascii_digit() != c.is_ascii_digit());
            if boundary {
                out.push(std::mem::take(&mut cur).to_lowercase());
            }
        }
        cur.push(c);
    }
    if !cur.is_empty() {
        out.push(cur.to_lowercase());
    }
    out
}

/// Stems of an identifier or path segment's parts, dropping one-letter and pure-number pieces.
pub fn ident_stems(ident: &str) -> Vec<String> {
    split_ident(ident)
        .iter()
        .filter(|p| p.len() > 1 && !p.bytes().all(|b| b.is_ascii_digit()))
        .map(|p| stem(p))
        .collect()
}

/// Lowercase with separators removed: `Auth_Middleware` and `auth-middleware` both → "authmiddleware".
pub fn squash(ident: &str) -> String {
    ident.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect()
}

/// Everything in the ramble worth matching against code. `extra` adds words from elsewhere (lexicon terms
/// the ramble matched), weighted like synonyms.
pub fn query(utterance: &str, extra: &[String]) -> Query {
    let mut q = Query::default();
    // "auth dot ts" → "auth.ts".
    let text =
        js_re!(r"(?i)\b([A-Za-z0-9_-]+)\s+dot\s+([A-Za-z]{1,6})\b").replace_all(utterance, |c: &regex::Captures| {
            if is_source_ext(&c[2]) { format!("{}.{}", &c[1], c[2].to_lowercase()) } else { c[0].to_string() }
        });
    for m in
        js_re!(r"(?i)(?:#|\b(?:issue|pr|pull request|ticket|bug)\s*(?:number\s*)?#?)(\d{1,7})\b").captures_iter(&text)
    {
        if let Ok(n) = m[1].parse::<i64>()
            && !q.numbers.contains(&n)
        {
            q.numbers.push(n);
        }
    }
    let mut seen: HashSet<String> = HashSet::new();
    let push = |q: &mut Query, stem: String, weight: f64| {
        if stem.len() < 2 || is_stop(&stem) {
            return;
        }
        match q.terms.iter_mut().find(|t| t.stem == stem) {
            Some(t) => t.weight = t.weight.max(weight),
            None => q.terms.push(Term { stem, weight }),
        }
    };
    let mut content: Vec<String> = Vec::new();
    for raw in js_re!(r"[A-Za-z0-9_][A-Za-z0-9_.\-/]*").find_iter(&text).map(|m| m.as_str()) {
        let raw = raw.trim_end_matches(['.', '-', '/']);
        if raw.is_empty() {
            continue;
        }
        if let Some((_, ext)) = raw.rsplit_once('.')
            && is_source_ext(ext)
            && raw.len() > ext.len() + 1
        {
            let name = raw.rsplit('/').next().unwrap_or(raw).to_lowercase();
            if !q.files.contains(&name) {
                q.files.push(name);
            }
        }
        let parts = split_ident(raw);
        let identish =
            parts.len() > 1 && !raw.contains(['.', '/']) && raw.chars().any(|c| c.is_uppercase() || c == '_');
        if identish && seen.insert(squash(raw)) {
            q.idents.push(squash(raw));
        }
        for part in parts {
            if part.bytes().all(|b| b.is_ascii_digit()) {
                continue;
            }
            let lower = part.to_lowercase();
            if is_stop(&lower) {
                if raw.contains(['.', '/', '_']) || identish {
                    continue;
                }
                content.push(String::new()); // a stop word breaks a run of adjacent words
                continue;
            }
            let s = stem(&lower);
            push(&mut q, s, 1.0);
            content.push(lower);
        }
    }
    // Adjacent content words, run together.
    for window in [2, 3] {
        for run in content.windows(window) {
            if run.iter().all(|w| !w.is_empty()) {
                let joined: String = run.concat();
                if !q.joins.contains(&joined) {
                    q.joins.push(joined);
                    q.join_stems.push(run.iter().map(|w| stem(w)).collect());
                }
            }
        }
    }
    let spoken: Vec<String> = q.terms.iter().map(|t| t.stem.clone()).collect();
    for (word, expansions) in SYNONYMS {
        if spoken.iter().any(|s| *s == stem(word)) {
            for e in expansions.split_whitespace() {
                push(&mut q, stem(e), 0.5);
            }
        }
    }
    for e in extra {
        for part in split_ident(e) {
            push(&mut q, stem(&part), 0.5);
        }
    }
    q
}

#[cfg(test)]
mod tests {
    use super::*;

    fn stems(q: &Query) -> Vec<&str> {
        q.terms.iter().filter(|t| t.weight >= 1.0).map(|t| t.stem.as_str()).collect()
    }

    #[test]
    fn stems_agree_across_forms() {
        for (a, b) in [("logging", "logger"), ("logs", "log"), ("tests", "testing"), ("haptics", "haptic")] {
            assert_eq!(stem(a), stem(b), "{a} vs {b}");
        }
        assert_eq!(stem("user"), "user");
        assert_eq!(stem("paywall"), "paywall");
    }

    #[test]
    fn identifiers_split_on_case_digits_and_separators() {
        assert_eq!(split_ident("AuthMiddleware"), ["auth", "middleware"]);
        assert_eq!(split_ident("HTTPServer"), ["http", "server"]);
        assert_eq!(split_ident("request_logger2"), ["request", "logger", "2"]);
        assert_eq!(split_ident("paywall-screen.tsx"), ["paywall", "screen", "tsx"]);
        assert_eq!(squash("Auth_Middleware"), "authmiddleware");
    }

    #[test]
    fn a_ramble_becomes_content_stems_joins_files_and_numbers() {
        let q = query("um so the auth middleware is double-logging, sort it out", &[]);
        assert_eq!(stems(&q), ["auth", "middlewar", "doubl", "log"]);
        assert!(q.joins.contains(&"authmiddleware".to_string()));
        assert!(q.has(&stem("session")), "synonyms of auth are in, weighted lower");
        assert!(q.weight(&stem("session")) < 1.0);

        let q = query("look at paywall.swift and auth dot ts, and issue 42 and #7", &[]);
        assert_eq!(q.files, ["paywall.swift", "auth.ts"]);
        assert_eq!(q.numbers, [42, 7]);

        let q = query("rename AuthMiddleware to request_logger", &[]);
        assert_eq!(q.idents, ["authmiddleware", "requestlogger"]);
    }

    #[test]
    fn a_vague_ramble_has_no_code_words() {
        assert!(query("can you make it better please", &[]).is_empty());
    }
}

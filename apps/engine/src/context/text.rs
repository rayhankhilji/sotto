//! Budgets, trimming and redaction for everything that leaves the machine.

use crate::{js, js_re};

/// Character budgets per field. The whole pack stays small enough to send with every compile.
pub mod budget {
    pub const README: usize = 1500;
    pub const INSTRUCTION_FILE: usize = 2000;
    pub const INSTRUCTIONS_TOTAL: usize = 6000;
    pub const TREE_ENTRIES: usize = 40;
    pub const COMMITS: usize = 8;
    pub const COMMIT_SUBJECT: usize = 120;
    pub const DIRTY: usize = 30;
    pub const SESSION_TURNS: usize = 12;
    pub const TURN_TEXT: usize = 600;
    pub const TOOL_LINE: usize = 160;
    pub const SESSION_TOTAL: usize = 5000;
    pub const SELECTION: usize = 2000;
    pub const ISSUES: usize = 5;
    pub const ISSUE_TITLE: usize = 140;
}

/// Trim to `max` characters on a word boundary where possible, marking the cut.
pub fn clip(text: &str, max: usize) -> String {
    let clean = js::trim(text);
    if js::len16(clean) <= max {
        return clean.to_string();
    }
    let cut = js::slice16(clean, 0, max - 1);
    let kept = match js::last_index16(cut, " ") {
        Some(space) if space as f64 > max as f64 * 0.7 => js::slice16(cut, 0, space),
        _ => cut,
    };
    format!("{kept}…")
}

/// Collapse whitespace to single spaces: for one-line fields.
pub fn one_line(text: &str, max: usize) -> String {
    clip(&js_re!(r"\s+").replace_all(text, " "), max)
}

/// Remove things that look like credentials before any text leaves the machine.
pub fn redact(text: &str) -> String {
    const SECRET_PATTERNS: [&str; 14] = [
        r"\b(?:sk|pk|rk)-(?:[a-z]+-)?[A-Za-z0-9_-]{16,}", // OpenAI / Anthropic / OpenRouter style keys
        r"\bgh[pousr]_[A-Za-z0-9]{20,}",                  // GitHub tokens
        r"\bgithub_pat_[A-Za-z0-9_]{20,}",
        r"\bxox[abprs]-[A-Za-z0-9-]{10,}",                                  // Slack
        r"\bAKIA[0-9A-Z]{16}\b",                                            // AWS access key id
        r"\bAIza[0-9A-Za-z_-]{30,}",                                        // Google API keys
        r"\bgsk_[A-Za-z0-9]{20,}",                                          // Groq
        r"\b(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{16,}",                      // Stripe secret and restricted keys
        r"\bwhsec_[A-Za-z0-9]{16,}",                                        // Stripe webhook secrets
        r"\bnpm_[A-Za-z0-9]{30,}",                                          // npm
        r"\bhf_[A-Za-z0-9]{30,}",                                           // Hugging Face
        r"\bglpat-[A-Za-z0-9_-]{20,}",                                      // GitLab
        r"\beyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}", // JWTs
        r"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?-----END [A-Z ]*PRIVATE KEY-----",
    ];
    static COMPILED: std::sync::LazyLock<Vec<regex::Regex>> =
        std::sync::LazyLock::new(|| SECRET_PATTERNS.iter().map(|p| js::re(p)).collect());
    let mut out = text.to_string();
    for re in COMPILED.iter() {
        out = re.replace_all(&out, "[redacted]").into_owned();
    }
    out = js::replace_all(js_re!(r"\b(Bearer|Basic)\s+[A-Za-z0-9._~+/=-]{12,}"), &out, "$1 [redacted]");
    // "API_KEY=…", "token: …", "**Password:** `…`" (markdown emphasis and backticks included). The closing
    // quote must match the opening one; the alternation stands in for a backreference.
    js::replace_all(
        js_re!(
            r#"(?i)\b([A-Za-z_]*(?:api[_-]?key|token|secret|password|passwd)[A-Za-z_]*)([*_]*\s*[=:]\s*[*_]*\s*)(?:`[^\s`"']{6,}`|"[^\s`"']{6,}"|'[^\s`"']{6,}'|[^\s`"']{6,})"#
        ),
        &out,
        "$1$2[redacted]",
    )
}

/// `redact` plus the patterns rich context adds: more vendors' keys, credentials inside connection URLs,
/// and assignments named for keys and credentials. Kept apart from `redact` so packs without rich context
/// stay byte-identical to the TypeScript engine's.
pub fn redact_strict(text: &str) -> String {
    const MORE: [&str; 11] = [
        r"\bASIA[0-9A-Z]{16}\b",                         // AWS temporary access key id
        r"\bSG\.[A-Za-z0-9_-]{16,}\.[A-Za-z0-9_-]{16,}", // SendGrid
        r"\bxai-[A-Za-z0-9]{20,}",                       // xAI
        r"\bdop_v1_[a-f0-9]{40,}",                       // DigitalOcean
        r"\blin_api_[A-Za-z0-9]{20,}",                   // Linear
        r"\bsbp_[A-Za-z0-9]{20,}",                       // Supabase
        r"\bshp(?:at|ss|ca|pa)_[A-Fa-f0-9]{20,}",        // Shopify
        r"\bAC[a-f0-9]{32}\b",                           // Twilio account sid
        r"\bntn_[A-Za-z0-9]{20,}",                       // Notion
        r"\bpplx-[A-Za-z0-9]{20,}",                      // Perplexity
        r"-----BEGIN OPENSSH PRIVATE KEY-----[\s\S]*?(?:-----END OPENSSH PRIVATE KEY-----|$)", // truncated keys too
    ];
    static COMPILED: std::sync::LazyLock<Vec<regex::Regex>> =
        std::sync::LazyLock::new(|| MORE.iter().map(|p| js::re(p)).collect());
    let mut out = redact(text);
    for re in COMPILED.iter() {
        out = re.replace_all(&out, "[redacted]").into_owned();
    }
    // "postgres://app:hunter2@db/x" → "postgres://app:[redacted]@db/x".
    out = js::replace_all(js_re!(r"\b([a-z][a-z0-9+.-]*:\/\/[^\s:/@]+:)[^\s@/]+@"), &out, "$1[redacted]@");
    js::replace_all(
        js_re!(
            r#"(?i)\b([A-Za-z_]*(?:private[_-]?key|access[_-]?key|client[_-]?secret|credentials?|dsn|webhook[_-]?url|signing[_-]?key)[A-Za-z_]*)([*_]*\s*[=:]\s*[*_]*\s*)(?:`[^\s`"']{6,}`|"[^\s`"']{6,}"|'[^\s`"']{6,}'|[^\s`"']{6,})"#
        ),
        &out,
        "$1$2[redacted]",
    )
}

/// Files that hold secrets by convention: never indexed, never quoted.
pub fn is_secret_path(path: &str) -> bool {
    let base = path.rsplit('/').next().unwrap_or(path).to_ascii_lowercase();
    let ext = base.rsplit_once('.').map_or("", |(_, e)| e);
    base == ".env"
        || base.starts_with(".env.")
        || base.ends_with(".env")
        || matches!(ext, "pem" | "key" | "p12" | "pfx" | "keystore" | "jks" | "p8" | "mobileprovision" | "der" | "kdbx")
        || base.starts_with("id_rsa")
        || base.starts_with("id_ed25519")
        || base.starts_with("id_ecdsa")
        || matches!(base.as_str(), ".npmrc" | ".netrc" | ".pypirc" | ".dev.vars" | "credentials" | ".htpasswd")
        || (base.contains("secret") && !matches!(ext, "ts" | "tsx" | "js" | "swift" | "rs" | "py" | "go" | "md"))
        || (base.starts_with("credentials") && matches!(ext, "json" | "yml" | "yaml" | "toml"))
        || base.starts_with("service-account")
        || base == "googleservice-info.plist"
}

/// "https://user:token@github.com/a/b.git" → "https://github.com/a/b.git"; never ship credentials.
pub fn clean_remote(url: &str) -> String {
    js::replace_first(js_re!(r"^(https?:\/\/)[^@/]+@"), js::trim(url), "$1")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn redact_strips_keys_bearer_tokens_and_assignments_but_keeps_prose() {
        assert_eq!(redact("use sk-ant-api03-abcdefghijklmnopqrstuvwxyz now"), "use [redacted] now");
        assert_eq!(
            redact(r#"-H "Authorization: Bearer abcdefghijklmnop1234""#),
            r#"-H "Authorization: Bearer [redacted]""#
        );
        assert_eq!(redact("- **Password:** `magnet-heron-sierra`"), "- **Password:** [redacted]");
        assert_eq!(redact("the token budget is fine"), "the token budget is fine");
        assert_eq!(
            redact("curl https://api.stripe.com/v1/charges -u sk_live_51Habcdefghijklmnopqrstuv:"),
            "curl https://api.stripe.com/v1/charges -u [redacted]:"
        );
        for token in [
            "whsec_abcdefghijklmnopqrstuvwxyz012345",
            "npm_abcdefghijklmnopqrstuvwxyz0123456789",
            "hf_abcdefghijklmnopqrstuvwxyzABCDEFGH",
            "glpat-abcdefghijklmnopqrst",
        ] {
            assert_eq!(redact(&format!("pasted {token} here")), "pasted [redacted] here");
        }
        assert_eq!(redact("token=\"abcdefgh\" x"), "token=[redacted] x");
        assert_eq!(redact("token=abcdef123456 yyy"), "token=[redacted] yyy");
    }

    #[test]
    fn remotes_lose_embedded_credentials() {
        assert_eq!(clean_remote("https://u:p@github.com/a/b.git"), "https://github.com/a/b.git");
        assert_eq!(clean_remote("git@github.com:a/b.git"), "git@github.com:a/b.git");
    }

    #[test]
    fn clip_cuts_on_a_word() {
        assert_eq!(clip("  short  ", 10), "short");
        assert_eq!(clip("one two three four five", 12), "one two thr…");
        assert_eq!(clip("abcdefghi jkl mno", 12), "abcdefghi…");
        assert_eq!(clip("abcdefghijklmnop", 6), "abcde…");
    }
}

use std::path::{Path, PathBuf};

/// Where to look and what is allowed. Build it with [`Config::from_env`] in the engine, or
/// [`Config::for_home`] in tests; every field can be overridden afterwards.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Config {
    /// Claude Code config directories, each holding `projects/`. Default: `$CLAUDE_CONFIG_DIR`
    /// (comma-separated), else `$XDG_CONFIG_HOME/claude` (or `~/.config/claude`) and `~/.claude`.
    pub claude_dirs: Vec<PathBuf>,
    /// Codex homes, each holding `sessions/` and `archived_sessions/`. Default: `$CODEX_HOME`
    /// (comma-separated), else `~/.codex`.
    pub codex_homes: Vec<PathBuf>,
    /// Gemini CLI recording roots. Default: `$GEMINI_DATA_DIR` (comma-separated), else `~/.gemini/tmp`.
    pub gemini_roots: Vec<PathBuf>,
    /// Sotto's own usage log. Default: `<sotto config dir>/usage/sotto.jsonl`.
    pub sotto_log: Option<PathBuf>,
    /// Where the Claude status-line capture lives. Default: `<sotto config dir>/usage`.
    pub state_dir: Option<PathBuf>,
    /// Opt-in: read Claude's plan meters from Anthropic's OAuth usage endpoint with Claude Code's
    /// own stored sign-in. Off by default; see RESEARCH.md ("experimental").
    pub claude_oauth_limits: bool,
}

fn split_paths(value: &str, home: &Path) -> Vec<PathBuf> {
    value
        .split(',')
        .map(str::trim)
        .filter(|part| !part.is_empty())
        .map(|part| match part.strip_prefix("~/") {
            Some(rest) => home.join(rest),
            None => PathBuf::from(part),
        })
        .collect()
}

impl Config {
    /// Defaults for a home directory, ignoring the environment.
    pub fn for_home(home: &Path) -> Self {
        let sotto = home.join(".config").join("sotto").join("usage");
        Self {
            claude_dirs: vec![home.join(".config").join("claude"), home.join(".claude")],
            codex_homes: vec![home.join(".codex")],
            gemini_roots: vec![home.join(".gemini").join("tmp")],
            sotto_log: Some(sotto.join("sotto.jsonl")),
            state_dir: Some(sotto),
            claude_oauth_limits: false,
        }
    }

    /// Defaults from `HOME` and the agents' own environment variables (`CLAUDE_CONFIG_DIR`,
    /// `CODEX_HOME`, `GEMINI_DATA_DIR`, `XDG_CONFIG_HOME`, `SOTTO_CONFIG_DIR`).
    pub fn from_env() -> Self {
        let var = |name: &str| std::env::var(name).ok().filter(|v| !v.trim().is_empty());
        let home = var("HOME").map(PathBuf::from).unwrap_or_default();
        let mut config = Self::for_home(&home);
        let xdg = var("XDG_CONFIG_HOME").map(PathBuf::from);
        if let Some(xdg) = &xdg {
            config.claude_dirs[0] = xdg.join("claude");
        }
        if let Some(dirs) = var("CLAUDE_CONFIG_DIR") {
            // Users sometimes point it at `projects/` itself (ccusage #2107).
            config.claude_dirs = split_paths(&dirs, &home)
                .into_iter()
                .map(|dir| match dir.file_name() {
                    Some(name) if name == "projects" => dir.parent().map(Path::to_path_buf).unwrap_or(dir),
                    _ => dir,
                })
                .collect();
        }
        if let Some(homes) = var("CODEX_HOME") {
            config.codex_homes = split_paths(&homes, &home);
        }
        if let Some(roots) = var("GEMINI_DATA_DIR") {
            config.gemini_roots = split_paths(&roots, &home);
        }
        let sotto = var("SOTTO_CONFIG_DIR")
            .map(PathBuf::from)
            .or_else(|| xdg.map(|xdg| xdg.join("sotto")))
            .unwrap_or_else(|| home.join(".config").join("sotto"))
            .join("usage");
        config.sotto_log = Some(sotto.join("sotto.jsonl"));
        config.state_dir = Some(sotto);
        config
    }
}

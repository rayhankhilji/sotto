//! Incremental scanning: discover log files, read only bytes appended since the last refresh,
//! parse them on all cores, then merge the events in a fixed order.
//!
//! A JSONL file is remembered by its length, inode and the offset after its last complete line.
//! A file that shrank, was replaced or vanished makes its agent re-read from scratch, because
//! records de-duplicate across files and the only correct way to forget one file is to rebuild.

use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io::{self, BufRead, BufReader, Read, Seek, SeekFrom};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Instant, SystemTime};

use crate::config::Config;
use crate::record::{Agent, AgentRecords, Event, Interner};
use crate::sources::{claude, codex, gemini, sotto};

/// Largest whole-document file read into memory (older Gemini CLI `.json` recordings).
const MAX_DOCUMENT_BYTES: u64 = 64 * 1024 * 1024;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Format {
    /// Append-only JSONL, read incrementally.
    Lines,
    /// zstd-compressed JSONL, read whole.
    Zstd,
    /// One JSON document, read whole.
    Document,
}

#[derive(Clone, Debug)]
enum Context {
    Claude(Arc<claude::FileInfo>),
    Codex,
    Gemini(String),
    Sotto,
}

#[derive(Clone, Debug)]
enum ParserState {
    Claude(claude::FileState),
    Codex(codex::FileState),
    Gemini(gemini::FileState),
    None,
}

impl Context {
    fn fresh_state(&self) -> ParserState {
        match self {
            Context::Claude(_) => ParserState::Claude(claude::FileState::default()),
            Context::Codex => ParserState::Codex(codex::FileState::default()),
            Context::Gemini(_) => ParserState::Gemini(gemini::FileState::default()),
            Context::Sotto => ParserState::None,
        }
    }
}

/// Where a file was found, which decides how its parser context is built.
enum Origin {
    Claude(Arc<PathBuf>),
    Codex,
    Gemini(Arc<PathBuf>),
    Sotto,
}

struct Found {
    agent: Agent,
    /// Identity across compression: `rollout.jsonl.zst` and `rollout.jsonl` are one file.
    key: PathBuf,
    path: PathBuf,
    format: Format,
    origin: Origin,
    len: u64,
    mtime: Option<SystemTime>,
    ino: u64,
}

struct Remembered {
    agent: Agent,
    path: PathBuf,
    format: Format,
    context: Context,
    len: u64,
    mtime: Option<SystemTime>,
    ino: u64,
    offset: u64,
    state: ParserState,
}

/// What one refresh did.
#[derive(Clone, Debug, Default, PartialEq, Eq, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RefreshReport {
    /// True when any total, record or plan-limit reading changed.
    pub changed: bool,
    /// Increments whenever `changed` is true; clients can compare it to skip re-rendering.
    pub generation: u64,
    pub files_seen: usize,
    pub files_read: usize,
    pub bytes_read: u64,
    pub lines_skipped_malformed: u64,
    /// Agents whose logs were re-read from scratch (a file shrank, vanished or was replaced).
    pub rebuilt: Vec<Agent>,
    pub duration_ms: u64,
}

/// All records plus the latest plan-limit reading from Codex rollouts.
#[derive(Default)]
pub(crate) struct Store {
    pub(crate) names: Interner,
    pub(crate) agents: [AgentRecords; 4],
    pub(crate) codex_limits: Option<codex::LimitsSeen>,
    pub(crate) generation: u64,
}

impl Store {
    pub(crate) fn records(&self, agent: Agent) -> &AgentRecords {
        &self.agents[agent.index()]
    }

    pub(crate) fn names_lookup(&self, name: &str) -> Option<crate::record::Sym> {
        self.names.lookup(name)
    }
}

#[derive(Default)]
pub(crate) struct Scanner {
    files: HashMap<PathBuf, Remembered>,
    project_roots: HashMap<PathBuf, String>,
}

#[derive(Default)]
struct JobOutput {
    events: Vec<Event>,
    limits: Vec<codex::LimitsSeen>,
    offset: u64,
    bytes: u64,
    malformed: u64,
    state: Option<ParserState>,
}

struct Job {
    key: PathBuf,
    path: PathBuf,
    format: Format,
    context: Context,
    offset: u64,
    state: ParserState,
}

fn stat(meta: &fs::Metadata) -> (u64, Option<SystemTime>, u64) {
    #[cfg(unix)]
    let ino = std::os::unix::fs::MetadataExt::ino(meta);
    #[cfg(not(unix))]
    let ino = 0;
    (meta.len(), meta.modified().ok(), ino)
}

/// Depth-first walk; calls `visit` with every regular file (symlinks to files included).
/// Symlinked directories are not followed.
fn walk(dir: &Path, visit: &mut dyn FnMut(PathBuf, &fs::Metadata)) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        if kind.is_dir() {
            walk(&entry.path(), visit);
            continue;
        }
        let meta = if kind.is_symlink() {
            fs::metadata(entry.path())
        } else {
            entry.metadata()
        };
        if let Ok(meta) = meta
            && meta.is_file()
        {
            visit(entry.path(), &meta);
        }
    }
}

fn has_extension(path: &Path, ext: &str) -> bool {
    path.extension().is_some_and(|e| e == ext)
}

impl Scanner {
    fn gemini_project(&mut self, root: &Path, path: &Path) -> String {
        let Some(slug) = path.strip_prefix(root).ok().and_then(|rel| rel.iter().next()) else {
            return String::new();
        };
        let dir = root.join(slug);
        if let Some(project) = self.project_roots.get(&dir) {
            return project.clone();
        }
        let project = fs::read_to_string(dir.join(".project_root"))
            .ok()
            .map(|text| text.trim().to_string())
            .filter(|text| !text.is_empty())
            .unwrap_or_else(|| {
                // Older versions name the directory by a SHA-256 of the path; that says nothing.
                let slug = slug.to_string_lossy();
                if slug.len() == 64 && slug.bytes().all(|b| b.is_ascii_hexdigit()) {
                    String::new()
                } else {
                    slug.into_owned()
                }
            });
        self.project_roots.insert(dir, project.clone());
        project
    }

    /// Parser context for a file seen for the first time.
    fn context(&mut self, found: &Found) -> Context {
        match &found.origin {
            Origin::Claude(root) => Context::Claude(Arc::new(claude::file_info(root, &found.path))),
            Origin::Codex => Context::Codex,
            Origin::Gemini(root) => Context::Gemini(self.gemini_project(root, &found.path)),
            Origin::Sotto => Context::Sotto,
        }
    }

    fn discover(config: &Config) -> Vec<Found> {
        let mut found = Vec::new();
        let mut push = |agent, key: PathBuf, path: PathBuf, meta: &fs::Metadata, format, origin| {
            let (len, mtime, ino) = stat(meta);
            found.push(Found {
                agent,
                key,
                path,
                format,
                origin,
                len,
                mtime,
                ino,
            });
        };
        let mut seen_claude_roots = HashSet::new();
        for dir in &config.claude_dirs {
            let root = Arc::new(dir.join("projects"));
            if !seen_claude_roots.insert(root.clone()) {
                continue;
            }
            walk(&root, &mut |path, meta| {
                if has_extension(&path, "jsonl") {
                    let origin = Origin::Claude(root.clone());
                    push(Agent::ClaudeCode, path.clone(), path, meta, Format::Lines, origin);
                }
            });
        }
        for home in &config.codex_homes {
            for sub in ["sessions", "archived_sessions"] {
                walk(&home.join(sub), &mut |path, meta| {
                    let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("");
                    if !name.starts_with("rollout-") {
                        return;
                    }
                    if name.ends_with(".jsonl") {
                        push(
                            Agent::Codex,
                            path.clone(),
                            path,
                            meta,
                            Format::Lines,
                            Origin::Codex,
                        );
                    } else if name.ends_with(".jsonl.zst") {
                        let key = path.with_extension("");
                        push(Agent::Codex, key, path, meta, Format::Zstd, Origin::Codex);
                    }
                });
            }
        }
        for root in &config.gemini_roots {
            let root = Arc::new(root.clone());
            walk(&root, &mut |path, meta| {
                let in_chats = path.iter().any(|part| part == "chats");
                let format = if has_extension(&path, "json") {
                    Format::Document
                } else if has_extension(&path, "jsonl") {
                    Format::Lines
                } else {
                    return;
                };
                if in_chats {
                    push(
                        Agent::GeminiCli,
                        path.clone(),
                        path,
                        meta,
                        format,
                        Origin::Gemini(root.clone()),
                    );
                }
            });
        }
        if let Some(log) = &config.sotto_log
            && let Ok(meta) = fs::metadata(log)
            && meta.is_file()
        {
            push(
                Agent::Sotto,
                log.clone(),
                log.clone(),
                &meta,
                Format::Lines,
                Origin::Sotto,
            );
        }
        // A plain rollout wins over its compressed copy while both exist (ccusage #1890).
        let plain: HashSet<PathBuf> = found
            .iter()
            .filter(|f| f.format == Format::Lines && f.agent == Agent::Codex)
            .map(|f| f.key.clone())
            .collect();
        found.retain(|f| f.format != Format::Zstd || !plain.contains(&f.key));
        found.sort_by(|a, b| a.key.cmp(&b.key));
        found
    }

    pub(crate) fn refresh(&mut self, config: &Config, store: &mut Store) -> RefreshReport {
        let started = Instant::now();
        let found = Self::discover(config);
        let mut report = RefreshReport {
            files_seen: found.len(),
            ..RefreshReport::default()
        };

        // Which agents must start over.
        let present: HashSet<&PathBuf> = found.iter().map(|f| &f.key).collect();
        let mut rebuild = [false; 4];
        for (key, old) in &self.files {
            if !present.contains(key) {
                rebuild[old.agent.index()] = true;
            }
        }
        for f in &found {
            let Some(old) = self.files.get(&f.key) else {
                continue;
            };
            let replaced = old.path != f.path || old.ino != f.ino;
            let changed_whole = old.format != Format::Lines && (old.len != f.len || old.mtime != f.mtime);
            if replaced || changed_whole || f.len < old.offset {
                rebuild[f.agent.index()] = true;
            }
        }
        for agent in Agent::ALL {
            if rebuild[agent.index()] {
                report.rebuilt.push(agent);
                report.changed |= !store.agents[agent.index()].records.is_empty();
                store.agents[agent.index()].clear();
                if agent == Agent::Codex {
                    report.changed |= store.codex_limits.take().is_some();
                }
                self.files.retain(|_, r| r.agent != agent);
            }
        }

        // Read what is new.
        let mut jobs = Vec::new();
        for f in &found {
            match self.files.get_mut(&f.key) {
                Some(old) if old.len == f.len => {
                    old.mtime = f.mtime;
                }
                Some(old) => {
                    old.len = f.len;
                    old.mtime = f.mtime;
                    jobs.push(Job {
                        key: f.key.clone(),
                        path: f.path.clone(),
                        format: f.format,
                        context: old.context.clone(),
                        offset: old.offset,
                        state: std::mem::replace(&mut old.state, ParserState::None),
                    });
                }
                None => {
                    let context = self.context(f);
                    self.files.insert(
                        f.key.clone(),
                        Remembered {
                            agent: f.agent,
                            path: f.path.clone(),
                            format: f.format,
                            context: context.clone(),
                            len: f.len,
                            mtime: f.mtime,
                            ino: f.ino,
                            offset: 0,
                            state: context.fresh_state(),
                        },
                    );
                    jobs.push(Job {
                        key: f.key.clone(),
                        path: f.path.clone(),
                        format: f.format,
                        offset: 0,
                        state: context.fresh_state(),
                        context,
                    });
                }
            }
        }
        report.files_read = jobs.len();
        let outputs = run_jobs(&jobs);

        // Merge in path order so de-duplication is deterministic.
        for (job, output) in jobs.into_iter().zip(outputs) {
            let agent = self.files[&job.key].agent;
            report.bytes_read += output.bytes;
            report.lines_skipped_malformed += output.malformed;
            let records = &mut store.agents[agent.index()];
            for event in output.events {
                report.changed |= records.ingest(event, &mut store.names);
            }
            for seen in output.limits {
                if store.codex_limits.as_ref().is_none_or(|old| seen.ts > old.ts) {
                    store.codex_limits = Some(seen);
                    report.changed = true;
                }
            }
            if let Some(remembered) = self.files.get_mut(&job.key) {
                remembered.offset = output.offset;
                remembered.state = output.state.unwrap_or(job.state);
            }
        }
        if report.changed {
            store.generation += 1;
        }
        report.generation = store.generation;
        report.duration_ms = started.elapsed().as_millis() as u64;
        report
    }
}

fn run_jobs(jobs: &[Job]) -> Vec<JobOutput> {
    if jobs.is_empty() {
        return Vec::new();
    }
    let threads = std::thread::available_parallelism()
        .map_or(1, |n| n.get())
        .min(jobs.len())
        .max(1);
    let results: Vec<Mutex<Option<JobOutput>>> = jobs.iter().map(|_| Mutex::new(None)).collect();
    let next = AtomicUsize::new(0);
    std::thread::scope(|scope| {
        for _ in 0..threads {
            scope.spawn(|| {
                loop {
                    let i = next.fetch_add(1, Ordering::Relaxed);
                    let Some(job) = jobs.get(i) else {
                        break;
                    };
                    let output = read_job(job).unwrap_or_else(|_| JobOutput {
                        offset: job.offset,
                        ..JobOutput::default()
                    });
                    *results[i].lock().unwrap_or_else(|e| e.into_inner()) = Some(output);
                }
            });
        }
    });
    results
        .into_iter()
        .map(|slot| {
            slot.into_inner()
                .unwrap_or_else(|e| e.into_inner())
                .unwrap_or_default()
        })
        .collect()
}

fn read_job(job: &Job) -> io::Result<JobOutput> {
    let mut out = JobOutput {
        offset: job.offset,
        ..JobOutput::default()
    };
    let mut state = job.state.clone();
    match job.format {
        Format::Document => {
            let file = File::open(&job.path)?;
            let mut bytes = Vec::new();
            file.take(MAX_DOCUMENT_BYTES).read_to_end(&mut bytes)?;
            out.bytes = bytes.len() as u64;
            out.offset = bytes.len() as u64;
            let Context::Gemini(project) = &job.context else {
                return Ok(out);
            };
            match gemini::parse_document(&bytes, project) {
                Ok(events) => out.events = events,
                Err(()) => out.malformed += 1,
            }
        }
        Format::Zstd => {
            let file = File::open(&job.path)?;
            let compressed = file.metadata()?.len();
            let decoder =
                ruzstd::decoding::StreamingDecoder::new(BufReader::new(file)).map_err(io::Error::other)?;
            let mut reader = BufReader::with_capacity(256 * 1024, decoder);
            // A truncated frame still yields the lines before it.
            let _ = read_lines(&mut reader, true, &job.context, &mut state, &mut out);
            out.offset = compressed;
            out.bytes = compressed;
        }
        Format::Lines => {
            let mut file = File::open(&job.path)?;
            file.seek(SeekFrom::Start(job.offset))?;
            let mut reader = BufReader::with_capacity(256 * 1024, file);
            let consumed = read_lines(&mut reader, false, &job.context, &mut state, &mut out)?;
            out.offset = job.offset + consumed;
            out.bytes = consumed;
        }
    }
    out.state = Some(state);
    Ok(out)
}

/// Reads complete lines; returns the bytes consumed. A trailing line without a newline is left for
/// the next refresh (the writer may be mid-line) unless `to_end` is set.
fn read_lines(
    reader: &mut impl BufRead,
    to_end: bool,
    context: &Context,
    state: &mut ParserState,
    out: &mut JobOutput,
) -> io::Result<u64> {
    let mut line = Vec::with_capacity(64 * 1024);
    let mut consumed = 0u64;
    loop {
        line.clear();
        let n = reader.read_until(b'\n', &mut line)?;
        if n == 0 {
            break;
        }
        let complete = line.last() == Some(&b'\n');
        if !complete && !to_end {
            break;
        }
        consumed += n as u64;
        let text = trim_line(&line);
        if text.is_empty() {
            continue;
        }
        parse_into(text, context, state, out);
    }
    Ok(consumed)
}

fn trim_line(line: &[u8]) -> &[u8] {
    let end = line
        .iter()
        .rposition(|b| !b.is_ascii_whitespace())
        .map_or(0, |i| i + 1);
    &line[..end]
}

fn parse_into(line: &[u8], context: &Context, state: &mut ParserState, out: &mut JobOutput) {
    match (context, state) {
        (Context::Claude(info), ParserState::Claude(state)) => match claude::parse_line(info, state, line) {
            claude::Parsed::Usage(event) => out.events.push(event),
            claude::Parsed::Skip => {}
            claude::Parsed::Malformed => out.malformed += 1,
        },
        (Context::Codex, ParserState::Codex(state)) => match codex::parse_line(state, line) {
            codex::Parsed::Usage(event, limits) => {
                out.events.push(event);
                out.limits.extend(limits);
            }
            codex::Parsed::Limits(limits) => out.limits.push(limits),
            codex::Parsed::Skip => {}
            codex::Parsed::Malformed => out.malformed += 1,
        },
        (Context::Gemini(project), ParserState::Gemini(state)) => {
            match gemini::parse_line(state, project, line) {
                gemini::Parsed::Usage(event) => out.events.push(event),
                gemini::Parsed::Skip => {}
                gemini::Parsed::Malformed => out.malformed += 1,
            }
        }
        (Context::Sotto, _) => match sotto::parse_line(line) {
            sotto::Parsed::Usage(event) => out.events.push(event),
            sotto::Parsed::Malformed => out.malformed += 1,
        },
        _ => {}
    }
}

//! Deterministic candidate selection: which lexicon terms the utterance reaches for, weighted by the repo
//! stack. No model, no IO.

use super::lexicon::{Lexicon, LexiconEntry};
use super::text::{contains_sequence, content_stems, stem, stems, tokens};
use crate::contracts::{ContextPack, Role};
use crate::js;
use std::collections::{HashMap, HashSet};
use std::sync::{Arc, LazyLock, Mutex};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Via {
    Utterance,
    Context,
}

/// A lexicon entry the utterance plausibly reaches for, with the words that matched.
#[derive(Clone, Debug)]
pub struct Candidate<'a> {
    pub entry: &'a LexiconEntry,
    pub score: f64,
    /// The alias or term that matched, as written in the lexicon.
    pub matched: String,
    pub via: Via,
}

struct Phrase {
    text: String,
    stems: Vec<String>,
    content: Vec<String>,
}

struct IndexedEntry {
    phrases: Vec<Phrase>,
    stack: Vec<String>,
    /// Every content stem across term and aliases, in first-seen order.
    words: Vec<String>,
    word_set: HashSet<String>,
}

struct Index {
    entries: Vec<IndexedEntry>,
    rarity: HashMap<String, f64>,
}

/// "three.js", "threejs" and "Three" meet; "@react-three/fiber" and "react-three-fiber" meet.
pub fn stack_key(name: &str) -> String {
    let lower = name.to_lowercase();
    let lower = lower.strip_prefix('@').unwrap_or(&lower);
    let lower = lower.strip_suffix(".js").or_else(|| lower.strip_suffix("js")).unwrap_or(lower);
    lower.chars().filter(|c| c.is_ascii_lowercase() || c.is_ascii_digit()).collect()
}

/// Indexes by the address and length of the lexicon slice they were built from.
type IndexCache = Mutex<Vec<(usize, usize, Arc<Index>)>>;
static INDEX_CACHE: LazyLock<IndexCache> = LazyLock::new(|| Mutex::new(Vec::new()));

fn index(lexicons: &[Lexicon]) -> Arc<Index> {
    let key = (lexicons.as_ptr() as usize, lexicons.len());
    let mut cache = INDEX_CACHE.lock().unwrap_or_else(|e| e.into_inner());
    if let Some((_, _, idx)) = cache.iter().find(|(p, l, _)| (*p, *l) == key) {
        return idx.clone();
    }
    let mut out = Vec::new();
    for lex in lexicons {
        for entry in &lex.entries {
            let mut seen = HashSet::new();
            let mut phrases = Vec::new();
            for text in std::iter::once(&entry.term).chain(&entry.aliases) {
                if !seen.insert(text.to_lowercase()) {
                    continue;
                }
                phrases.push(Phrase { text: text.clone(), stems: stems(text), content: content_stems(text) });
            }
            let mut words = Vec::new();
            let mut word_set = HashSet::new();
            for w in phrases.iter().flat_map(|p| &p.content) {
                if word_set.insert(w.clone()) {
                    words.push(w.clone());
                }
            }
            out.push(IndexedEntry {
                phrases,
                stack: entry.stack_hints.iter().map(|s| stack_key(s)).collect(),
                words,
                word_set,
            });
        }
    }
    let mut df: HashMap<String, usize> = HashMap::new();
    for e in &out {
        for w in &e.words {
            *df.entry(w.clone()).or_default() += 1;
        }
    }
    let n = out.len().max(2) as f64;
    let rarity = df.into_iter().map(|(w, count)| (w, (n / count as f64).ln().max(0.01) / n.ln())).collect();
    let built = Arc::new(Index { entries: out, rarity });
    // Only the built-in lexicons are long-lived; a few test sets at most.
    if cache.len() > 8 {
        cache.remove(0);
    }
    cache.push((key.0, key.1, built.clone()));
    built
}

const BAG_THRESHOLD: f64 = 1.5;

/// Bag-of-words fallback for phrasings no alias anticipated: sums the rarity of the entry's words the user said.
fn bag_score(said: &HashSet<String>, item: &IndexedEntry, rarity: &HashMap<String, f64>) -> f64 {
    let mut total = 0.0;
    let mut hits = 0;
    for w in &item.words {
        if !said.contains(w) {
            continue;
        }
        total += rarity.get(w).copied().unwrap_or(0.0);
        hits += 1;
    }
    if hits >= 2 && total >= BAG_THRESHOLD { total } else { 0.0 }
}

/// All content stems of `phrase` occur within a window no wider than the phrase plus `slack` tokens.
fn loose_match(hay: &[String], phrase: &Phrase, slack: usize) -> bool {
    if phrase.content.len() < 2 {
        return false;
    }
    let width = phrase.stems.len() + slack;
    let first = &phrase.content[0];
    for i in 0..hay.len() {
        if hay[i] != *first {
            continue;
        }
        let lo = (i + 1).saturating_sub(width);
        let hi = (i + width).min(hay.len());
        let window: HashSet<&String> = hay[lo..hi].iter().collect();
        if phrase.content.iter().all(|w| window.contains(w)) {
            return true;
        }
    }
    false
}

fn phrase_score(hay: &[String], phrase: &Phrase) -> f64 {
    if phrase.stems.is_empty() || phrase.content.is_empty() {
        return 0.0;
    }
    if contains_sequence(hay, &phrase.stems) {
        return 2.0 + phrase.content.len() as f64;
    }
    if loose_match(hay, phrase, 3) {
        return 1.0 + phrase.content.len() as f64 * 0.5;
    }
    0.0
}

pub fn retrieve<'a>(utterance: &str, context: &ContextPack, lexicons: &'a [Lexicon]) -> Vec<Candidate<'a>> {
    retrieve_limit(utterance, context, lexicons, 10)
}

pub fn retrieve_limit<'a>(
    utterance: &str,
    context: &ContextPack,
    lexicons: &'a [Lexicon],
    limit: usize,
) -> Vec<Candidate<'a>> {
    let said = stems(utterance);
    let said_words: HashSet<String> = content_stems(utterance).into_iter().collect();
    let idx = index(lexicons);
    let around = context_text(context);
    let around_stems = if around.is_empty() { Vec::new() } else { stems(&around) };
    let stack: HashSet<String> =
        context.repo.as_ref().map(|r| r.stack.iter().map(|s| stack_key(s)).collect()).unwrap_or_default();
    let all_entries = lexicons.iter().flat_map(|l| &l.entries);

    let mut out = Vec::new();
    for (item, entry) in idx.entries.iter().zip(all_entries) {
        let mut best = 0.0;
        let mut matched = String::new();
        let mut via = Via::Utterance;
        for phrase in &item.phrases {
            let s = phrase_score(&said, phrase);
            if s > best {
                best = s;
                matched = phrase.text.clone();
                via = Via::Utterance;
            }
        }
        if best == 0.0 {
            let bag = bag_score(&said_words, item, &idx.rarity);
            if bag > 0.0 {
                best = bag;
                let mut seen = Vec::<String>::new();
                for t in tokens(utterance) {
                    if item.word_set.contains(&stem(&t)) && !seen.contains(&t) {
                        seen.push(t);
                    }
                }
                matched = seen.join(" ");
            }
        }
        if best == 0.0 && !around_stems.is_empty() {
            for phrase in &item.phrases {
                // Context only counts on an exact phrase hit, at a discount: the user didn't say it.
                if !phrase.content.is_empty() && contains_sequence(&around_stems, &phrase.stems) {
                    let s = (2.0 + phrase.content.len() as f64) * 0.4;
                    if s > best {
                        best = s;
                        matched = phrase.text.clone();
                        via = Via::Context;
                    }
                }
            }
        }
        if best == 0.0 {
            continue;
        }
        if item.stack.iter().any(|h| stack.contains(h)) {
            best = best * 1.3 + 0.5;
        }
        out.push(Candidate { entry, score: (best * 100.0).round() / 100.0, matched, via });
    }
    out.sort_by(|a, b| {
        b.score
            .partial_cmp(&a.score)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then_with(|| js::locale_compare(&a.entry.id, &b.entry.id))
    });
    out.truncate(limit);
    out
}

/// Context the user is reacting to: their selection, the agent's most recent turn and the request before it.
fn context_text(context: &ContextPack) -> String {
    let mut parts: Vec<&str> = Vec::new();
    if let Some(sel) = context.selection.as_deref().filter(|s| !s.is_empty()) {
        parts.push(sel);
    }
    let turns = context.session.as_ref().map(|s| s.recent_turns.as_slice()).unwrap_or_default();
    let mut want_user = true;
    let mut want_assistant = true;
    for turn in turns.iter().rev() {
        if !want_user && !want_assistant {
            break;
        }
        let wanted = match turn.role {
            Role::User => std::mem::take(&mut want_user),
            Role::Assistant => std::mem::take(&mut want_assistant),
            Role::Tool => false,
        };
        if wanted {
            parts.push(&turn.text);
        }
    }
    js::slice16(&parts.join("\n"), 0, 4000).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::core::builtin_lexicons;
    use crate::core::test_helpers::{pack, repo, session};

    fn ids(xs: &[Candidate]) -> Vec<String> {
        xs.iter().map(|c| c.entry.id.clone()).collect()
    }

    #[test]
    fn finds_the_term_behind_plain_words() {
        let got = retrieve(
            "I want the sunlight bouncing off the walls so it lights up the dark corner",
            &pack(),
            builtin_lexicons(),
        );
        assert!(ids(&got).contains(&"graphics/global-illumination".into()));
        assert_eq!(got.iter().find(|c| c.entry.id == "graphics/global-illumination").unwrap().via, Via::Utterance);
    }

    #[test]
    fn matches_across_word_forms_and_small_gaps() {
        let got = retrieve("can we bake all of the lighting ahead of time", &pack(), builtin_lexicons());
        assert!(ids(&got).contains(&"graphics/baked-lighting".into()));
    }

    /// Offline-first for one user is a local store and a sync queue, not a CRDT: only concurrent edits are.
    #[test]
    fn crdt_sync_needs_concurrent_edits_not_just_offline() {
        let has = |u: &str| ids(&retrieve(u, &pack(), builtin_lexicons())).contains(&"backend/crdt-sync".to_string());
        assert!(!has(
            "the notes app should work offline, save notes locally and sync when you're back online, and show a little banner when you're offline"
        ));
        assert!(!has("make it work offline and sync later"));
        assert!(has("two people should be able to edit the same note together live, google docs style editing"));
        assert!(has("merge changes from two devices without losing either"));
    }

    #[test]
    fn returns_nothing_without_field_vocabulary() {
        assert!(retrieve("rename the variable to count", &pack(), builtin_lexicons()).is_empty());
    }

    #[test]
    fn stack_hints_lift_terms_that_apply() {
        let score =
            |xs: &[Candidate]| xs.iter().find(|c| c.entry.id == "graphics/pixel-perfect").map_or(0.0, |c| c.score);
        let plain = retrieve("the pixel art looks blurry", &pack(), builtin_lexicons());
        let mut p = pack();
        p.repo = Some(repo(&["phaser", "vite"]));
        let phaser = retrieve("the pixel art looks blurry", &p, builtin_lexicons());
        assert!(score(&phaser) > score(&plain));
    }

    #[test]
    fn context_hits_count_but_less() {
        let mut ctx = pack();
        ctx.session = Some(session(&[(Role::Assistant, "I added shadow maps to the sun light.")]));
        let got = retrieve("make them softer", &ctx, builtin_lexicons());
        let hit = got.iter().find(|c| c.entry.id == "graphics/shadow-mapping").unwrap();
        assert_eq!(hit.via, Via::Context);
        let direct = retrieve("the shadow maps should be softer", &pack(), builtin_lexicons());
        assert!(hit.score < direct.iter().find(|c| c.entry.id == "graphics/shadow-mapping").unwrap().score);
    }

    #[test]
    fn deterministic_and_capped() {
        let u =
            "particles sparks smoke glow bloom fog haze sky shadows reflections on the floor jagged edges pixel art";
        let a = retrieve(u, &pack(), builtin_lexicons());
        assert!(a.len() <= 10);
        assert_eq!(ids(&retrieve(u, &pack(), builtin_lexicons())), ids(&a));
    }

    #[test]
    fn stack_names_normalise() {
        assert_eq!(stack_key("three.js"), stack_key("threejs"));
        assert_eq!(stack_key("@react-three/fiber"), stack_key("react-three-fiber"));
        assert_eq!(stack_key("Next.js"), "next");
    }
}

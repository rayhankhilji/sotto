# What the best showcase prompts actually do

Source: the 113 project pages listed in https://developers.openai.com/showcase/llms.txt, fetched 2026-12-14/15 and parsed into `showcase.jsonl`. Counts come from `scripts/code_patterns.py`, which uses conservative regexes. Each pattern was then checked by hand on the matches. Where the hand count differs from the regex count, both are given.

## 1. What the corpus is (read this before trusting any number)

| Item | Count |
|---|---|
| Projects | 113 |
| Projects with a "starter prompt" (the Codex deeplink behind "Copy starter prompt") | 91 |
| ...of which are real build briefs (set **A**) | **82** |
| ...of which are "download the zip, follow the README" setup boilerplate (Facet, Folio, Loupe, Lumen, Ridge Pack, Signal, Tempo, Ticker, Trips) | 9 |
| Projects with no prompts at all (images and captions only) | 29 |
| Step-prompt strings on the pages | 432 |
| ...that repeat the starter prompt | 83 |
| ...that are templated summaries, not prompts (`"Implement this next project iteration while preserving the parts of the existing experience that still work: <summary of what was done>"`) | 193 (33 projects) |
| ...that are real follow-up prompts (set **B**) | **156** (35 projects) |

Caveats that change how far the numbers can be trusted:

- **Many prompts are retrospective rewrites.** The pages label each step with `evidence`. For set B the labels are: `reconstructed` 84, `exact` 39, unlabelled 21, `unavailable` 12. The Afterlight page says: "Here's the prompt I'd start with today, followed by prompts adapted from our conversation." So these prompts show how expert builders *want* to phrase a request. They are not a log of what was actually typed.
- **The 193 templated "iteration" entries are editorial summaries.** They were left out of all counts. Sotto should not use them as examples.
- **A few people wrote most of it.** One author wrote 32 of the 82 build briefs and another wrote 15. Several briefs share a house template word for word: the 3D-experience opener appears 3 times, the "complete, polished, interactive landing page" opener 4 times, and the gpt-5.6 "run build and lint, then verify ... with no console errors" closer about 9 times. This pushes up the counts for platform constraints, accessibility and verification.
- **This is a vendor showcase.** It shows successes curated by OpenAI for OpenAI models. There are no failed prompts to compare against, so no pattern here is *proven* to cause a better result. Treat the patterns as consistent expert practice, not as measured effects.
- **Prompt length did not track the number of later iterations.** Starters of 30 words or fewer had a median of 5 later steps; longer starters had a median of 4. So the data cannot show that "longer is better".

Length: build briefs have a median of 100 words (IQR 56 to 186, range 9 to 957). Real follow-ups have a median of 35 to 40 words; the unlabelled, probably verbatim, chat follow-ups have a median of 21.

## 2. Ranked patterns in build briefs (set A, n = 82)

Ranking weighs how often a pattern appears and how consistently the strongest briefs use it. Percentages are of 82.

### P1. Outcome first: the artifact and its medium in sentence one. 80/82 (98%) by hand; regex 76

Almost every brief opens with a verb, the thing to make, and where it runs. 14 also give it a proper name in the first line (regex lower bound).

- "Build me the most photorealistic first-person experience you can get running in a browser." [Afterlight](https://developers.openai.com/showcase/afterlight)
- "Build “Glass Towers,” a minimalist 3D browser game about balancing translucent objects." [Glass Towers](https://developers.openai.com/showcase/glass-towers)
- "The jellyfish is the entire experience." [Abyss](https://developers.openai.com/showcase/abyss) (16 words in total)

The two exceptions are a rambling voice-style note ([Light & Matter](https://developers.openai.com/showcase/light-and-matter): "You can have a sample where you have an fps controller and browse a sort of museum of visual effect exhibits. Materials and vfx") and a source-list-first brief ([Codex 101](https://developers.openai.com/showcase/codex-101)).

### P2. Concrete sensory specifics instead of adjectives. 48/82 (59%)

The specifics are light (24), materials (28), named colours or palette (24) and sound (6). The best briefs describe what you would *see or hear*, not how good it should be.

- "Low sunlight comes through the broken windows and holes in the roof. I want to see it hit the wet tiles and light up a wall the sun never touches." [Afterlight](https://developers.openai.com/showcase/afterlight)
- "I want low orange light coming through the trees and ferns thick enough that it feels worth leaving the path. ... Let me find it by following the crackle." [Forest Walks](https://developers.openai.com/showcase/forest-walks)
- "warm ivory, midnight blue, old gold, botanical and astronomical ornament, and tactile cards." [Asterism](https://developers.openai.com/showcase/asterism)

### P3. Very little jargon, placed where it changes the build. Median 1 distinct technical term per brief

This was measured with a lexicon of about 90 rendering, web-stack and domain terms. **30/82 briefs use none. 73/82 use three or fewer.** The terms that do appear are the ones that change the architecture: "HDR and a global illumination system built from first principles", "bake", "procedural", "Use Blender for the monuments", "physically based materials". Effects are usually described as what the viewer experiences, not by their rendering name:

| Plain description used | What a graphics engineer would call it |
|---|---|
| "light up a wall the sun never touches" ([Afterlight](https://developers.openai.com/showcase/afterlight)) | indirect / bounced illumination |
| "let daylight come through the stained glass in visible shafts" ([Notre-Damn](https://developers.openai.com/showcase/notre-damn)) | volumetric light shafts |
| "droplets on the camera" ([Sunwake](https://developers.openai.com/showcase/sunwake)) | lens / screen-space water effects |
| "Give the camera weight, as though it's in the water with her" ([The Little Door](https://developers.openai.com/showcase/the-little-door)) | camera inertia / secondary motion |
| "Work out what you can bake ahead of time and what needs to react as I move" ([Afterlight](https://developers.openai.com/showcase/afterlight)) | precomputed vs realtime lighting split. One term ("bake"), and the decision is left to the model |

Jargon is dense only when it *is* the subject. The [Living Cell](https://developers.openai.com/showcase/living-cell-cross-section) brief (10 lexicon hits: "phospholipid bilayer", "kinesin-like walking motor proteins", "folded cristae") names what must appear on screen. The one brief that prescribes the whole stack ([Forged in Silence](https://developers.openai.com/showcase/forged-in-silence), 14 hits, exact folder tree) was a scaffold step from a plan the author had researched separately.

**Implication for Sotto:** add a technical term only when it fixes an architectural choice the user implied, such as realtime vs pre-rendered, procedural vs authored, or a named engine. Otherwise keep the user's own experiential wording.

### P4. Scope by contrast and anti-goals. 35/82 (43%)

29 briefs use negative constraints and 23 use contrastive framing ("rather than", "instead of", "not a"). The negatives are aimed at the *predictable cliché* for that theme, not at generic bad behaviour.

- "The result should feel like a visual experiment, not a scientific dashboard." [Biome Lab](https://developers.openai.com/showcase/biome-lab)
- "Favor readable biological mechanisms over an arbitrary cloud of spheres." [Living Cell](https://developers.openai.com/showcase/living-cell-cross-section)
- "Absolutely no petrol station, pumps, cars, drive-through, gamified bouquet builder, petrol puns or convoluted metaphors. Make buying flowers straightforward." [Petal to the Metal](https://developers.openai.com/showcase/petal-to-the-metal)
- "No hidden titles, mystery purchases, redactions, evidence clues, games or detective gimmicks." [The Plot Thickens](https://developers.openai.com/showcase/the-plot-thickens) (a detective-themed bookshop, which still has to work as a bookshop)

### P5. Experience or feeling target. 29/82 (35%)

These say how the result should feel to use, often in first person (13/82: "I want", "Let me", "I'm imagining").

- "I want to feel like I'm walking through this place with a body camera. Let me walk right up to things, look down at my feet, and turn around." [Afterlight](https://developers.openai.com/showcase/afterlight)
- "The experience should make the player feel trapped inside an infinite, deteriorating data center." [Backroom Center: Corrupted](https://developers.openai.com/showcase/backroom-center-corrupted)
- "Make it colorful, fast, slightly chaotic, and easy to understand within a few seconds." [Codex Pet Arena](https://developers.openai.com/showcase/codex-pet-arena)

### P6. One or two decisive method hints, not a step list. 31/82 (38%)

- "Study real photos for scale, materials, and light. Build the scene in code." [Afterlight](https://developers.openai.com/showcase/afterlight)
- "Aim for procedural geometry without imported sprites or models." [Sunwake](https://developers.openai.com/showcase/sunwake)
- "Use procedural noise and lightweight approximations; do not require external terrain data or an API." [Terrain Mixer](https://developers.openai.com/showcase/terrain-mixer)
- "Build the game modularly so we can change the world, characters, and mechanics easily." [Little Ritual](https://developers.openai.com/showcase/little-ritual)

Full step-by-step prescription is rare: 1/82 ([Forged in Silence](https://developers.openai.com/showcase/forged-in-silence)).

### P7. Verification named against the specific product, placed last. 23/82 starters (28%), 43/156 follow-ups (28%)

Verification is the last thing in the brief: the median position of its first mention is 90% of the way through the text, and 14/82 briefs *end* on a verification sentence. The strong versions list the actual flows to exercise, not "test it":

- "Run build and lint, then play several runs in the browser to verify collisions, scoring, failure, and restart with no console errors." [Glass Towers](https://developers.openai.com/showcase/glass-towers)
- "Verify camera bounds, clipping, labels, room mapping, sun/compass consistency, export and state restoration." [Courtyard House](https://developers.openai.com/showcase/courtyard-house)
- "Test these workflows against local D1:" followed by a bulleted list: "Submit an idea", "Confirm it appears in My Ideas", "Upvote an idea", "Confirm a duplicate vote is rejected", ... [Idea Intake](https://developers.openai.com/showcase/idea-intake)

Note how concentrated this is: 9 of the 13 gpt-5.6 briefs, which share one author template, carry it. Only 1 of the 20 gpt-6.3-astra briefs does. In the gpt-6.3 era, verification moves into the follow-up turns (see F3/F4 below).

### P8. An observable quality bar. 18/82 (22%)

These turn "make it good" into something a reviewer could check.

- "The view back into the room should be just as convincing as the opening shot." [Afterlight](https://developers.openai.com/showcase/afterlight)
- "This should be a complete, confident typography site that would be compelling even as a still image." [Type Field](https://developers.openai.com/showcase/type-field)
- "Sun direction, shadows through openings and the diagram compass must agree." [Courtyard House](https://developers.openai.com/showcase/courtyard-house)
- "Target >=55 FPS and clamp devicePixelRatio <= 2." [London Dream Railway](https://developers.openai.com/showcase/london-train)
- "don't stop until the visuals match the boards at 95% accuracy." [Two Taps](https://developers.openai.com/showcase/two-taps) (follow-up)

### P9. Truthfulness guards for anything factual. 19/82 (23%)

- "Do not invent research findings, exact species ranges or live sensor data." [Below the Surface](https://developers.openai.com/showcase/below-the-surface)
- "Use simplified lighting if necessary, but do not invent energy-use or daylight-compliance metrics." [Courtyard House](https://developers.openai.com/showcase/courtyard-house)
- "Use the real name when we can verify it. Leave unidentified shops unsigned." [Paris Atlas](https://developers.openai.com/showcase/paris-atlas) (follow-up)

### P10. Reference first: a concept image or mockup before code. 13/82 starters (16%), plus 27/82 that cite references or research

In the gpt-6/6.3 projects the *starter* is often only a concept-image request ([Hollowflux](https://developers.openai.com/showcase/hollowflux), [Sunwake](https://developers.openai.com/showcase/sunwake), [Void Explorer](https://developers.openai.com/showcase/void-explorer), [Velocity Loop](https://developers.openai.com/showcase/velocity-loop)). The next turn then builds from it, for example "Build a playable first slice from the attached First Light Voyage and Glass Between Storms concepts." ([Sunwake](https://developers.openai.com/showcase/sunwake)). Examples of the request:

- "Aim for the atmosphere of Animal Well and the systemic variety of Caves of Qud, without ASCII." [Hollowflux](https://developers.openai.com/showcase/hollowflux)
- "Treat the approved top view as the authority for the silhouette and proportions, with the front view as supporting reference." [Void Explorer](https://developers.openai.com/showcase/void-explorer) (follow-up)

### P11. Staged scope: core loop first, polish later. 18/82 (22%)

- "Start with a fun core: responsive movement and jumping, a scrolling arena, simple platforms, collectible tokens ... Then add growth up to 3×, attacks ..." [Codex Pet Arena](https://developers.openai.com/showcase/codex-pet-arena)
- "Focus on atmosphere rather than objectives or combat." [Backroom Center: Corrupted](https://developers.openai.com/showcase/backroom-center-corrupted)
- "begin with a playable version that we can improve through repeated feedback." [Little Ritual](https://developers.openai.com/showcase/little-ritual)

### P12. Platform and accessibility constraints. 23/82 platform, 28/82 accessibility (mostly from templates)

Examples: "single self-contained index.html that works offline", "No backend or real payment flow is required", "keyboard controls, and reduced motion". These are real and useful constraints, but they come almost entirely from three house templates.

### P13. Explicit creative delegation. 7/82 (9%)

- "You decide what happens between those moments and how they flow together." [The Little Door](https://developers.openai.com/showcase/the-little-door)
- "Take creative ownership of everything. Experiment, render previews, critique your own work and refine it until it feels exceptional. Surprise me." [Vesper House](https://developers.openai.com/showcase/vesper-house)

### P14. Ask questions or plan first. About 3/82 by hand (regex 8 picks up incidental uses of "plan")

- "Ask me questions to refine the concept, then we'll put together a plan." [The Bell Pond](https://developers.openai.com/showcase/the-bell-pond)

## 3. Patterns in follow-up turns (set B, n = 156)

| # | Pattern | Count | Example |
|---|---|---|---|
| F1 | **Preserve what works** ("keep", "preserve", "without changing") | 64 (41%) | "Test the encounter again while preserving the existing fluid interactions." [Hollowflux](https://developers.openai.com/showcase/hollowflux) |
| F2 | **First person, describing the experience** | 40 (26%), but 34 of the 40 are `reconstructed` and 0 are `exact` | "I want to walk right up to a chipped tile and see how it catches the light." [Afterlight](https://developers.openai.com/showcase/afterlight) |
| F3 | **Verification inside the request** | 43 (28%) | "Play through an encounter to check that rewards are recorded correctly." [Hollowflux](https://developers.openai.com/showcase/hollowflux) |
| F4 | **The test written as a concrete user scenario** | (hand-picked; frequent in Bay, Mouthful, Paris Atlas) | "Test holding two keys and lifting just one finger. The other key should stay down. Then type “sad” in the phrase field without triggering A, S or D." [Mouthful](https://developers.openai.com/showcase/mouthful) |
| F5 | **Symptom before the fix** | 17 (11%, regex lower bound) | "The wall textures repeat. I can see the same worn patch all the way down the hall." [Afterlight](https://developers.openai.com/showcase/afterlight); "Having to click repeatedly to rotate them one step at a time is tedious." [The Bell Pond](https://developers.openai.com/showcase/the-bell-pond) |
| F6 | **Controlled comparison**: fixed viewpoint, A/B | 11 (7%) | "Show me the wall under the windows both ways, with the camera and exposure held fixed." [Afterlight](https://developers.openai.com/showcase/afterlight); "Show me a repaired street from the same viewpoint, then run the check across the city so we can see whether the fix holds everywhere." [Paris Atlas](https://developers.openai.com/showcase/paris-atlas) |
| F7 | **One idea per turn, short** | median 35 to 40 words; raw chat median 21 | "Make it life-size. I want to be able to walk into the garden like a glasshouse." [Moon Garden](https://developers.openai.com/showcase/moon-garden) |

## 4. The order the parts appear in

This is the median position, as a fraction of the brief, where each element first appears in set A:

`outcome (0.00)` → `platform constraint (0.07, template)` → `first-person framing / method hint (0.18-0.19)` → `materials (0.25)` → `palette (0.33)` → `feeling target / quality bar (0.40)` → `light (0.43)` → `accessibility (0.48)` → `negative constraints (0.49)` → `scope priority (0.53)` → `contrastive scope (0.57)` → `verification (0.90)`

This gives a natural template: **outcome → the experience in concrete senses → the one or two method decisions → what it must *not* turn into → how to check it.**

## 5. Anti-patterns: what the top prompts avoid

| Anti-pattern | Evidence |
|---|---|
| **Persona or role-play** ("You are a world-class ...") | **0/82 briefs, 0/156 follow-ups.** Vendor docs still recommend a role for *system prompts in API apps* (see model-profiles.md), but builders' task prompts to coding agents never use one. |
| **Chain-of-thought incantations** ("think step by step", "think hard") | 0/82. Both Anthropic and OpenAI now point to the effort/reasoning parameter instead (see model-profiles.md). |
| **Shouted emphasis** (CRITICAL / IMPORTANT / MUST / NEVER in caps) | 0/82. The only all-caps word used for emphasis is "The SAME koi" ([After the Rain](https://developers.openai.com/showcase/after-the-rain)), which pins the identity of an object across shots. |
| **Unanchored hype** | Quality adjectives are *common*: 40/82 use one ("polished" 15, "cinematic" 12, "beautiful" 12, "realistic" 12). 32 of those 40 also give concrete specifics or a checkable bar. The 8 that do not ([Golden Gate](https://developers.openai.com/showcase/golden-gate-flight-experience)-style one-liners such as "Make the 3D visualization highly realistic.") are the thinnest briefs in the corpus. The honest rule: hype is tolerated, but never on its own. |
| **Micromanaged implementation steps** | 1/82. Builders state outcomes and leave the how to the model unless a choice changes the architecture (P6). |
| **Few-shot output examples** | Essentially absent: 8/82 use "such as / for example" for inline illustration, none give input→output examples. References are images (follow-ups such as "using the attached concept art as visual references"; 9 follow-up turns carry image attachments) or real-world sources (photos, floor plans, timetables). |
| **Restating the template boilerplate as if it were the prompt** | 193 templated "Implement this next project iteration..." entries. Do not mine them. |

## 6. What this means for the compiler

1. Always lead with a one-sentence outcome: the artifact, the medium, and a name if the user gave one.
2. Turn the user's ramble into **sensory, observable specifics**. Keep their vivid phrases word for word. That is the main thing these prompts do.
3. Add **at most one to three precise technical terms**, and only where they settle an architectural choice the user implied.
4. Name the **cliché to avoid** for the domain ("not a dashboard", "no gimmicks") when the theme invites one.
5. End with **verification phrased against this product's actual flows**, plus a quality bar the user would recognise ("the view back should be as convincing as the opening shot").
6. For follow-ups: symptom → requested change → what to preserve → how to show it to me (same viewpoint / A-B).
7. Do not add a persona, "think step by step", or caps emphasis. Set reasoning effort through the target's parameter, not in the prompt text (see model-profiles.md).

# Work types: what a specialist always specifies

Read 2026-12-16 unless marked. For each kind of work: the cues that identify it in a ramble, what an expert's brief always pins down, the clause Sotto adds when the ramble leaves it open, and the one question worth asking. `catalog/work-types.json` is built from this file; every entry there cites a section here.

**How the clauses avoid inventing facts.** Sotto must not make up a frame rate, a minimum iOS version or a tolerance (SOTTO.md §1, rule 3; `research/prompt-patterns.md` §5). So a missing specific becomes either (a) the one clarifying question, when two answers would build different things, or (b) a "match what the project already uses and tell me what you assumed" clause. The clause names the decision; it never picks the value.

**Round 2 (2026-12-16): what the tool can see, and what a specialist would suggest.**

- *Three phrasings per clause.* "Match what the project already uses" only works where the tool can open the project. Each clause now has three phrasings, picked by what the tool sees. With a repo whose stack is identified, it defers to the project. With a repo whose stack isn't identified, it defers and asks the agent to say what it picked if the project has nothing yet. With no repo (a chat tab, or no project yet), it asks the model to choose sensible defaults and state them. Any value in a no-repo default is marked "for example": GPT-6.3 reads a named tool as a requirement unless it is marked as an example (`research/targets/providers/openai.md`, Tool use). In the user's project the clause still never picks a value.
- *Specialist checklists.* Each section below ends with a checklist: what a specialist in that work would suggest, whatever the request. The extraction call gets the checklist of the matched work type, plus what a specialist states that the ramble and the repo's stack don't. It returns two to four suggestions applied to this request. Those are rendered under "Specialist suggestions, not my requirements", never in "In my words" or "Done when". Typical starting values are allowed there (about 0.1 s of coyote time [53][54]) because they are labelled as suggestions. When the cues find no work type, the same call picks one id from the catalog, or none.
- *Read-only requests.* "Tell me what you find before fixing anything", "don't change anything" and "I just want an explanation" make any request read-only. Clauses and deliverables about changing code are left out (the research section's rule, generalised).

Evidence levels: **vendor** = a platform or standards body says so; **corpus** = the 82 showcase briefs (`research/prompt-patterns.md`); **practice** = established practitioner convention with a reference, weaker than vendor guidance.

## game

- Cues: game, level, player, enemy, boss, sprite, platformer, controller, gamepad, jump, physics, "feel", Unity, Godot, Unreal, Phaser, Bevy, fps (frames), hitbox, spawn.
- Specialist specifies: engine or runtime (Godot, Unity, Unreal, browser/three.js); target frame rate and platform; input devices and controls; game feel (responsiveness, weight, feedback on hits); win/lose loop; art direction.
- Evidence: game feel is the real-time control of a virtual object plus polish and feedback (practice) [1]; engines publish frame-budget guidance and profiling as the first performance step (vendor) [2][3]; the showcase's best briefs end with a measurable bar such as ">= 55 fps" (corpus) [4]; for code-driven motion, ask the model to check motion between frames, e.g. a foot stays planted until the next step (vendor) [5].
- Clause when missing: "Use the engine and target frame rate this project already uses; if there isn't one yet, say what you picked and why." Done-when: "it holds the target frame rate on the target device during the busiest scene."
- Question: "Which engine and platform is this for?" (asked only when the repo shows no engine).
- Checklist (suggestions, never requirements): Jump feel: separate rise and fall gravity (fall faster), cut the jump short on early release, about 0.1 s of coyote time and a short jump buffer. Keep tuning values (speeds, gravity, timings) as named constants in one place. Feedback on actions: squash and stretch, dust or particles, screen shake or hit-stop, sound. Scale movement by frame time, or use a fixed physics step, so it plays the same at any frame rate. Telegraph enemy attacks with a wind-up and leave a recovery window.
- With no repo: "No engine or frame rate is set: pick sensible defaults (for example one HTML file with a canvas, aiming for 60 fps) and say what you chose." "Wire up keyboard controls by default (and touch if it should run on phones), and list the controls."

## realtime-graphics

- Cues: shader, GLSL, WGSL, HLSL, WebGL, WebGPU, three.js, lighting, bloom, shadows, post-processing, particles, VFX, raymarch.
- Specialist specifies: realtime vs baked; target hardware and frame budget; renderer/API; the look described as what the viewer sees.
- Evidence: jargon is rare in strong briefs and appears where it settles an architecture choice (baked vs realtime, procedural vs authored) (corpus) [4]; Sotto's graphics lexicon (lexicons/graphics.json) carries the vetted terms [6]; verify three.js scenes with screenshots (vendor) [7].
- Clause when missing: "Keep it realtime on the hardware this already targets; tell me the frame cost of the effect."
- Question: "Does this need to run live every frame, or can it be baked?"
- Checklist (suggestions, never requirements): Decide baked versus realtime first; budget the effect in milliseconds per frame on the target hardware. Expose quality settings (resolution scale, sample counts) with a fallback for weak GPUs. Check it with screenshots from fixed camera positions. Watch draw calls, overdraw and shader variants.
- With no repo: "Make it run live, for example with WebGL in the browser at 60 fps on a mid-range laptop, say what you assumed, and tell me what the effect costs per frame."

## swe-feature

- Cues: add, build, feature, endpoint, page, screen, button, flag, support for, integrate, "so that users can".
- Specialist specifies: the outcome and where it runs; the files or modules involved; existing patterns to follow; boundaries; how to verify.
- Evidence: Goal / Context / Constraints / Done when (vendor) [8]; reference existing code or patterns so the agent reuses them (vendor) [9]; name the file, the symptom and what done looks like (vendor) [10].
- Clause when missing: "Follow the patterns already used for similar features in this codebase."
- Question: none by default; the gate asks only when two readings build different things.
- Checklist (suggestions, never requirements): Reuse the existing patterns and components for similar features. Handle permissions, empty input and failures, not only the happy path. Add a test that exercises the new path. Keep the change small; call out any migration or config it needs.
- With no repo: "If you need to see my existing code to fit this in, say which parts; otherwise state what you assumed about it."

## bug-fix

- Cues: bug, broken, crash, error, exception, fails, doesn't work, regression, stack trace, "it used to", wrong, flaky.
- Specialist specifies: the symptom and how to reproduce; expected vs actual; where it likely lives; a failing test or repro first; what must not change.
- Evidence: "write a failing test that reproduces it, then fix it" (vendor) [10]; follow-ups take the shape symptom → change → keep → show me (corpus) [4].
- Clause when missing: "Reproduce it first (a failing test if the project has tests), then fix the cause, not the symptom."
- Question: "What do you see when it breaks, and what did you expect?" (only when the ramble gives no symptom).
- Checklist (suggestions, never requirements): Reproduce it first, ideally as a failing test, with expected versus actual. Shrink the repro to the smallest input or steps that still fail. If it used to work, find the change that broke it (recent commits, or `git bisect run` with the repro). Fix the root cause and check for the same pattern elsewhere. Keep a regression test. For intermittent bugs, rerun it in a loop to reproduce it, and suspect races, test order, retries, caching and time zones.
- Round 3 (2026-12-17): the clause also asks for the steps and expected versus actual, and to say what is needed rather than guess when the ramble isn't enough to reproduce it; `git bisect` binary-searches history for the commit that introduced a bug, and `git bisect run` automates it with a script's exit code (vendor) [55].
- With no repo: "Name the most likely cause first and how to confirm it, then give the fix; if what I said isn't enough to pin it down, say what you need from me (the steps, the full error, versions)."
- In a chat (no file tools): "Reply with the fixed code in full for whatever you change, and say what to paste if you need more of my code."

## refactor

- Cues: refactor, clean up, restructure, extract, rename, split, simplify, deduplicate, tidy, move into.
- Specialist specifies: behaviour must not change; the boundary of the change; how equivalence is checked (existing tests pass unchanged).
- Evidence: refactoring is a behaviour-preserving transformation (practice) [11]; avoid unnecessary abstraction, reuse existing logic (vendor) [12]; Fable 5.2 widens scope when told it owns the code, so say the boundary (vendor) [13].
- Clause: "Behaviour stays the same: existing tests pass without edits, and public interfaces don't change."
- Question: none.
- Checklist (suggestions, never requirements): Behaviour stays identical; existing tests pass without edits. Small steps that each keep the build green. Keep public interfaces stable, or list every caller changed.
- With no repo: "Behaviour stays the same: keep every public function, its inputs and its outputs as they are."

## production-change

- Cues: production, prod, live users, customers, migration, schema, backfill, deploy, rollout, rollback, feature flag, backwards compatible, breaking change, SLA, on-call.
- Specialist specifies: tests; data migrations done online (expand, migrate, contract); rollout and rollback; no breaking changes to public APIs; small reviewable changes; observability.
- Evidence: online migrations in four steps: dual-write, switch reads, switch writes, remove old (practice, Stripe) [14]; parallel change / expand-contract (practice) [15]; canary a partial, time-limited deployment against a control on user-visible metrics, roll back on divergence (vendor, Google SRE) [16]; small CLs (practice, Google) [17].
- Clause: "This runs in production: keep changes backward compatible, make any data migration online and reversible, and add tests for the new path. Tell me how to roll it back."
- Question: "Is this behind a flag, or does it go to everyone at once?" (when the ramble touches a deploy and says nothing).
- Checklist (suggestions, never requirements): Expand, migrate, then contract for schema and interface changes; backfill in batches that can resume while it stays online. Ship behind a flag that works as a kill switch, or as a canary compared against the rest on error rate and latency. Run one canary at a time, start small and widen in stages. Name the metric and threshold that trigger a rollback, and check the rollback path works before you need it. Stay backward compatible and add logs or metrics for the new path.
- Round 3 (2026-12-17): the clause names expand-migrate-contract and asks which metric would trigger a rollback. Parallel change: expand, migrate, contract (practice) [56]; the SRE workbook: canary against a control on a small set of user-visible metrics (SLIs), "only one canary deployment at a time", multiple stages, a rollback path ready (vendor) [57].

## research

- Cues: research, compare, investigate, analyse, find out, which is best, survey, pros and cons, report, sources, evidence, benchmark, "look into".
- Specialist specifies: the question; scope and time frame; source types wanted; output shape; whether to edit files (usually not).
- Evidence: the deep-research example asks for specific figures, reliable current sources, inline citations and purpose (vendor) [18]; say explicitly that no files should be edited for research-only work (vendor, Amp) [19].
- Clause: "This is research: don't change any files. Cite a source for each claim and say what you couldn't verify."
- Question: "What will you use the answer for?" (only when the scope is open-ended).
- Checklist (suggestions, never requirements): State the question and the time frame; prefer primary, recent sources. Cite each claim, separate fact from opinion and say what couldn't be verified. End with a recommendation and its trade-offs, in a comparison table where it helps.
- With no repo: "Cite a source for each claim and say what you couldn't verify."
- In a chat (no file tools): "Reply with the findings in full: the answer first, then the evidence with sources."

## apple-app

- Cues: iOS, iPhone, iPad, macOS app, Mac app, SwiftUI, UIKit, AppKit, Xcode, App Store, TestFlight, watchOS, visionOS, widget, HIG.
- Specialist specifies: SwiftUI vs UIKit/AppKit; minimum OS version; Human Interface Guidelines conformance; App Store review constraints (completeness, minimum functionality, privacy and data collection, in-app purchase rules); accessibility (Dynamic Type, VoiceOver).
- Evidence: HIG (vendor) [20]; App Store Review Guidelines sections App Completeness, Minimum Functionality, Data Collection and Storage, In-App Purchase (vendor) [21]; SwiftUI docs (vendor) [22].
- Clause when missing: "Use the UI framework and minimum OS version the project already targets; follow the HIG and keep it within App Store review rules."
- Question: "SwiftUI or UIKit, and what's the oldest iOS it has to run on?" (only for a new app).
- Checklist (suggestions, never requirements): Support Dynamic Type, VoiceOver labels and dark mode. Follow the HIG for navigation and controls; use SF Symbols. App Store review: permission strings and privacy details, no placeholder content. Widgets: a timeline with a refresh policy, glanceable at a small size.
- With no repo: "Unless I said otherwise, use SwiftUI with a recent minimum OS (for example iOS 17 or macOS 14) and say which, follow Apple's Human Interface Guidelines, and keep it within App Store review rules."

## android-app

- Cues: Android, Kotlin, Jetpack Compose, Play Store, APK, Material.
- Specialist specifies: Compose vs Views; min SDK; Material design; Play policy.
- Evidence: Android design guidance and Material 3 (vendor) [23][24].
- Clause: "Use the UI toolkit and min SDK the project already uses; follow Material guidance."
- Question: none.
- Checklist (suggestions, never requirements): Jetpack Compose with Material 3 for new UI; keep Views where a screen already uses them. Keep state across rotation in a ViewModel, and across process death with SavedStateHandle or rememberSaveable. For offline work, make the local database (Room) the single source of truth: write locally first and sync with WorkManager under a network constraint, with backoff. Handle window insets, the keyboard, and small phones as well as tablets and foldables. Ask for runtime permissions only when needed and respect background limits. Content descriptions, TalkBack order and touch targets of at least 48 dp.
- Round 3 (2026-12-17): the clause asks the agent to check the build files for the toolkit and SDK levels and say what it found, instead of a bare "use what the project uses". Offline-first: "The local data source is the canonical source of truth", writes go local first ("lazy writes"), sync is persistent work for WorkManager with a `NetworkType.CONNECTED` constraint and exponential backoff, "last write wins" is the common conflict rule (vendor) [58]; ViewModel survives configuration changes but not process death, so use SavedStateHandle / rememberSaveable for small UI state and local storage for app data (vendor) [59]; 48 dp touch targets (vendor) [24].
- With no repo: "Unless I said otherwise, use Jetpack Compose with Material components and a recent min SDK (for example API 26), and say which you chose."

## web-frontend

- Cues: website, landing page, React, Next.js, Vue, Svelte, CSS, Tailwind, component, responsive, dark mode, layout, UI, dashboard.
- Specialist specifies: framework and styling system in use; responsive breakpoints; empty/loading/error states; accessibility (WCAG); the specific visual direction and the patterns to avoid; performance (Core Web Vitals).
- Evidence: name the specific patterns to avoid rather than "avoid a generic AI look" (vendor) [25]; build the usable experience as the first screen, verify with screenshots (vendor) [7]; require error, empty and loading states (vendor, v0) [26]; WCAG (standard) [27]; Core Web Vitals (vendor) [28].
- Clause: "Cover the empty, loading and error states, and check it at phone and desktop widths."
- Question: none by default.
- Checklist (suggestions, never requirements): Empty, loading and error states; check phone and desktop widths. Semantic HTML, keyboard focus and WCAG AA contrast. Avoid layout shift and lazy-load heavy assets (Core Web Vitals). Name the visual direction and the generic patterns to avoid. Virtualise long lists and tables, and memoise rows, so scrolling stays smooth.

## backend-api

- Cues: API, endpoint, server, database, SQL, Postgres, auth, webhook, queue, cache, REST, GraphQL, rate limit.
- Specialist specifies: data model and migrations; auth and authorisation; idempotency and error contract; input validation; logging without secrets.
- Evidence: backend lexicon sources (OWASP SQL injection and logging cheat sheets) (standard) [29]; OWASP Top 10 (standard) [30].
- Clause: "Validate input at the boundary and keep secrets out of logs."
- Question: none.
- Checklist (suggestions, never requirements): Validate input at the boundary with one error format and correct status codes. Make retries and webhooks idempotent; verify webhook signatures. Authorise per resource; keep secrets and personal data out of logs. Add indexes and migrations for new queries.

## data-ml

- Cues: model training, dataset, fine-tune, eval, accuracy, precision, recall, pandas, notebook, feature, embedding, classifier, pipeline.
- Specialist specifies: the metric that defines success; data splits and leakage; baseline to beat; reproducibility (seeds, versions).
- Evidence: Rules of ML: design and implement metrics first; a simple baseline before complex models (vendor, Google) [31].
- Clause: "Say which metric decides success and compare against a simple baseline; keep train and test data separate."
- Question: "What number tells you it worked?"
- Checklist (suggestions, never requirements): Pick the success metric first and compare with a simple baseline. Check for leakage between training and validation data; split by time for time-ordered data. Fix seeds and record versions so results reproduce. Break errors down by segment, not only the overall number.

## data-viz

- Cues: chart, graph, plot, dashboard, visualisation, axis, legend, d3, scrollytelling, heatmap.
- Specialist specifies: the question the chart answers; chart type; encoding; interaction; data source.
- Evidence: Sotto's dataviz lexicon (lexicons/dataviz.json) [32].
- Clause: none beyond the general rules.
- Question: none.
- Checklist (suggestions, never requirements): Start from the question the chart answers and pick the chart for it (bars to compare, lines for trends). Label axes with units, start bars at zero, and label lines directly when there are few. Use a colour-blind-safe palette and highlight the series that matters.
- With no repo: "If you don't have my data, ask for its columns, or say what shape you assumed and where my data plugs in."

## infra-devops

- Cues: Terraform, Kubernetes, Docker, CI, pipeline, GitHub Actions, deploy, AWS, GCP, cluster, helm, infra, DNS, certificates.
- Specialist specifies: environment (staging vs prod); plan/dry-run before apply; rollout strategy; blast radius; secrets handling.
- Evidence: Terraform `plan` before apply (vendor) [33]; Kubernetes Deployments roll out and roll back declaratively (vendor) [34]; canarying (vendor) [16].
- Clause: "Show me the plan or dry run before applying anything, and don't touch production without asking."
- Question: "Staging or production?"
- Checklist (suggestions, never requirements): Plan or dry run before apply, and apply the reviewed plan (a saved plan file), not a fresh one; staging before production. Keep secrets in the secret store, never in the repo, plan files or logs. Give anything new least-privilege access. Roll out gradually with health checks, know the rollback command, and say which metric or alert shows it is healthy. Pin versions of images, providers and actions. Say what it adds to the bill.
- Round 3 (2026-12-17): the clause names the dry-run tools and asks to see the diff. `terraform plan -out=FILE` saves the reviewed plan for `terraform apply`; saved plans hold sensitive values in cleartext; re-check a speculative plan before applying (vendor) [60]; canary stages and SLIs [57].
- With no repo: "Assume staging unless I said otherwise: give me the plan and a dry-run command before anything that applies changes, and flag anything that touches production."

## video

- Cues: video, clip, shot, scene, edit, reel, trailer, b-roll, storyboard, Remotion, After Effects, Sora, Veo, timeline, voiceover, frames.
- Specialist specifies: duration; aspect ratio and resolution; shot list (framing, one camera move and one action per shot); pacing in beats; lighting and palette anchors; audio and dialogue; output format.
- Evidence: set duration, size and model as parameters, not prose; short clips follow instructions better; structure as a storyboard (scene, camera, action beats, lighting, palette); one camera move and one action per shot; dialogue in its own block (vendor, OpenAI Sora 2) [35]; subject, action, scene, style, camera motion, ambiance, audio as separate elements; describe what to exclude rather than "no …" (vendor, Google Veo) [36]; Remotion videos are React compositions with fps, duration in frames, width and height (vendor) [37].
- Clause when missing: "Duration and aspect ratio aren't set: ask me before rendering, or use the project's existing composition settings."
- Question: "How long, and what shape: 16:9, 9:16 or square?"
- Checklist (suggestions, never requirements): Settle duration, aspect ratio (9:16 vertical, 16:9 web, 1:1 square), resolution and frame rate first. Write a shot list: per shot, framing, one camera move and one action, timed in beats. Anchor the lighting and palette; describe what to leave out plainly. Plan the audio: music, effects, voice-over and captions for viewing with the sound off.
- With no repo: "If the duration or aspect ratio isn't given above, propose them (for example 9:16 for phones or 16:9 for the web) with a shot list before anything is rendered."
- In a chat (no file tools): "Reply with the full shot list (duration, framing, camera move and action per shot) ready for a video tool, plus complete code if this is a code-built video."

## brand-design

- Cues: brand, logo, identity, palette, typography, font, style guide, mood board, design system, tokens, visual language, wordmark.
- Specialist specifies: brand attributes in concrete terms; palette; type; the clichés to avoid by name; where it will be used; deliverable formats.
- Evidence: name the specific patterns to avoid (vendor) [25]; give one or two visual references or a short DESIGN.md of type, palette and layout rules (vendor, Google) [38]; Factory Droid loads DESIGN.md on every turn (vendor) [39]; Anthropic's frontend-design skill write-up (vendor) [40]; Lovable: set the design direction early with tone words, fonts and patterns (vendor) [41].
- Clause: "Name the visual references and the clichés to avoid; keep every value in the design tokens."
- Question: "Where will this be seen first: app, site, print or social?"
- Checklist (suggestions, never requirements): Turn adjectives into two or three named visual references and the clichés to avoid. A palette with roles (primary, accent, neutrals) and contrast checks; a type pairing with a scale. Show it in use: app icon, social card, site header, and at small sizes. Deliver named tokens and vector files (SVG).
- With no repo: "If visual references or clichés to avoid aren't given above, propose two or three of each and check them with me; give every colour, type size and spacing value as a named token."
- In a chat (no file tools): "Reply with the whole direction: references, palette and type as named values, and where each is used."

## 3d-modelling

- Cues: Blender, mesh, model, topology, UV, rig, texture, low poly, sculpt, glTF, GLB, FBX, USDZ, polycount, normal map.
- Specialist specifies: units and real-world scale; poly budget; topology needs (animation vs static); UVs and textures; export format and target engine.
- Evidence: Blender scene units (vendor) [42]; glTF as the runtime delivery format (standard) [43]; Sotto's 3D lexicon (lexicons/3d.json) [44].
- Clause when missing: "Model at real-world scale in metres, and export in the format the target engine already uses."
- Question: "What will it be used in, and how many polygons can it afford?"
- Checklist (suggestions, never requirements): Real-world scale in metres, origin at the base, transforms applied. A polygon budget for the target, with clean topology where it deforms. Non-overlapping UVs, stated texture sizes and PBR maps; LODs for games. Export glTF/GLB (or the engine's format) and check it in the target engine.
- With no repo: "Model at real-world scale in metres, and export glTF (.glb) unless I named another format."

## cad

- Cues: CAD, part, enclosure, bracket, tolerance, mm, inch, fillet, chamfer, extrude, sketch, constraint, STEP, STL, 3D print, CNC, OpenSCAD, CadQuery, Fusion, Onshape, SolidWorks, clearance, wall thickness.
- Specialist specifies: units; dimensions and tolerances (fits, clearances); constraints between features; manufacturing method (FDM print, CNC, injection); material; output file format (STEP for exchange, STL for printing).
- Evidence: engineering tolerance and GD&T define allowed variation (standard) [45][46]; STEP is ISO 10303 (standard) [47]; code-CAD tools CadQuery and OpenSCAD are parametric scripts (vendor) [48][49].
- Clause when missing: "Units and tolerances aren't stated: keep every dimension a named parameter and ask before assuming a fit or clearance."
- Question: "What units, and how will it be made: printed, machined or moulded?"
- Checklist (suggestions, never requirements): Units, with every dimension a named parameter. Tolerances and fits: clearance for screws and mating parts (FDM prints need extra). Let the manufacturing method set wall thickness, overhangs, fillets and draft. Export STEP for exchange and STL or 3MF for printing; check hole positions against the real part's datasheet.

## audio

- Cues: sound, audio, music, synth, sample, loop, reverb, Web Audio, latency, mix, footsteps, SFX, MIDI.
- Specialist specifies: realtime vs offline; latency budget; sample rate; the sound described as heard.
- Evidence: Sotto's audio lexicon (lexicons/audio.json, MDN Web Audio sources) [50].
- Clause: none beyond the general rules.
- Question: none.
- Checklist (suggestions, never requirements): Keep the audio thread free of allocation, locks and I/O; size buffers for the latency budget. Ramp parameter changes to avoid clicks and zipper noise. State the sample rate and channel layout; leave headroom or add a limiter to avoid clipping.

## writing-docs

- Cues: docs, README, documentation, write-up, blog post, tutorial, guide, changelog, release notes, explain.
- Specialist specifies: reader; document type (tutorial, how-to, reference, explanation); length; tone.
- Evidence: Diátaxis's four documentation types (practice) [51].
- Clause: "Write for [reader] as a [type]; keep it to what that reader needs." (filled only from the ramble).
- Question: "Who will read it?"
- Checklist (suggestions, never requirements): Name the reader and the doc type (tutorial, how-to, reference or explanation). Steps the reader can copy and run in order, with the expected output. Keep to what that reader needs and link out for the rest.
- In a chat (no file tools): "Reply with the whole document, ready to paste; if you need the current version, ask me for it first."

## llm-app

- Cues: prompt, agent, LLM, RAG, embeddings, tool calling, system prompt, eval, model, chatbot, MCP.
- Specialist specifies: model and provider; evaluation set and metric; latency and cost budget; failure handling.
- Evidence: vendors put evals and a check to run first (vendor) [8][10]; model-specific behaviour differs (research/model-profiles.md).
- Clause: "Add a small eval set and report how the change scores on it."
- Question: none.
- Checklist (suggestions, never requirements): Build a small eval set from real failures and score every change on it. Answer only from retrieved sources and decline when they don't cover the question. Track cost and latency per request; route easy cases to a cheaper model. Log the model, prompt version and inputs (without personal data).
- With no repo: "Give me a small eval set (inputs and what a good answer looks like) to check the change against."

## security

- Cues: security, vulnerability, XSS, CSRF, injection, auth bypass, secrets, audit, pentest, CVE.
- Specialist specifies: threat model and scope; what is in bounds; no destructive testing on live systems; report format.
- Evidence: OWASP Top 10 (standard) [30]; Haiku 5.5 safety classifiers decline high-risk dual-use cyber work while finding vulnerabilities in source code is allowed (vendor) [52].
- Clause: "Stay within this repo; report findings with file and line, and don't run anything against live systems."
- Question: none.
- Checklist (suggestions, never requirements): Set the scope, then map entry points, data flows and trust boundaries before hunting for bugs. Walk each trust boundary with STRIDE. Check broken access control first, then injection, secrets in code and logs, and vulnerable dependencies (OWASP Top 10). Rank findings by likelihood and impact, and give each a response: fix, mitigate or accept. Report each finding with location, severity, how it could be exploited and the fix, and say how to test the fix.
- Round 3 (2026-12-17): the clause opens with a short threat model and asks for severity. OWASP's threat modeling cheat sheet: model the system with data flows, stores and trust boundaries ("often where attacks occur"), use STRIDE per element, rank threats by likelihood and impact, give "each threat identified earlier" a response, and make mitigations testable (standard) [61]; broken access control is first in the OWASP Top 10 [30].
- With no repo: "Review only the code I share and don't test anything against live systems. Start with a short threat model (entry points, trust boundaries, what an attacker would want), then report each finding with where it is, severity, how it could be exploited and the fix."

## Sources

1. https://en.wikipedia.org/wiki/Game_feel (read 2026-12-16)
2. https://docs.godotengine.org/en/stable/tutorials/performance/index.html (URL checked 2026-12-16)
3. https://docs.unity3d.com/Manual/BestPracticeUnderstandingPerformanceInUnity.html (URL checked 2026-12-16)
4. research/prompt-patterns.md (corpus, 2026-12-14/15)
5. https://developers.openai.com/api/docs/guides/latest-model/gpt-6.3-astra#code-driven-animation (read 2026-12-14/15)
6. lexicons/graphics.json (repo)
7. https://developers.openai.com/api/docs/guides/frontend-prompt (read 2026-12-14/15)
8. https://learn.chatgpt.com/guides/best-practices (read 2026-12-14/15)
9. https://docs.devin.ai/essential-guidelines/instructing-devin-effectively (read 2026-12-16)
10. https://code.claude.com/docs/en/best-practices (read 2026-12-14/15)
11. https://refactoring.com/ (URL checked 2026-12-16)
12. https://developers.openai.com/api/docs/guides/latest-model/gpt-6.2-astra#coding-style (read 2026-12-14/15)
13. https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-fable-5-2 (read 2026-12-14/15)
14. https://stripe.com/blog/online-migrations (read 2026-12-16)
15. https://martinfowler.com/bliki/ParallelChange.html (URL checked 2026-12-16)
16. https://sre.google/workbook/canarying-releases/ (read 2026-12-16)
17. https://google.github.io/eng-practices/review/developer/small-cls.html (URL checked 2026-12-16)
18. https://developers.openai.com/api/docs/guides/deep-research (read 2026-12-16)
19. https://ampcode.com/docs/prompting (read 2026-12-16)
20. https://developer.apple.com/design/human-interface-guidelines (URL checked 2026-12-16)
21. https://developer.apple.com/app-store/review/guidelines/ (section titles confirmed in page HTML, 2026-12-16)
22. https://developer.apple.com/documentation/swiftui (URL checked 2026-12-16)
23. https://developer.android.com/design (URL checked 2026-12-16)
24. https://m3.material.io/ (URL checked 2026-12-16)
25. https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-opus-5-5#frontend-design-defaults (read 2026-12-14/15)
26. https://v0.app/docs/text-prompting (read 2026-12-16)
27. https://www.w3.org/WAI/standards-guidelines/wcag/ (URL checked 2026-12-16)
28. https://web.dev/articles/vitals (URL checked 2026-12-16)
29. lexicons/backend.json (repo)
30. https://owasp.org/www-project-top-ten/ (URL checked 2026-12-16)
31. https://developers.google.com/machine-learning/guides/rules-of-ml (URL checked 2026-12-16)
32. lexicons/dataviz.json (repo)
33. https://developer.hashicorp.com/terraform/cli/commands/plan (URL checked 2026-12-16)
34. https://kubernetes.io/docs/concepts/workloads/controllers/deployment/ (URL checked 2026-12-16)
35. https://developers.openai.com/cookbook/examples/sora/sora2_prompting_guide (read 2026-12-16)
36. https://docs.cloud.google.com/vertex-ai/generative-ai/docs/video/video-gen-prompt-guide (read 2026-12-16)
37. https://www.remotion.dev/docs/ (URL checked 2026-12-16)
38. https://aistudio.google.com/learn/gemini-4-carbon-developer-guide (read 2026-12-14/15)
39. https://docs.factory.com/cli/configuration/agents-md (read 2026-12-16)
40. https://claude.com/resources/articles/improving-frontend-design-through-skills (URL checked 2026-12-16)
41. https://docs.lovable.dev/prompting/prompting-one (read 2026-12-16)
42. https://docs.blender.org/manual/en/latest/scene_layout/scene/properties.html (URL checked 2026-12-16)
43. https://www.khronos.org/gltf/ (URL checked 2026-12-16)
44. lexicons/3d.json (repo)
45. https://en.wikipedia.org/wiki/Engineering_tolerance (URL checked 2026-12-16)
46. https://en.wikipedia.org/wiki/Geometric_dimensioning_and_tolerancing (URL checked 2026-12-16)
47. https://en.wikipedia.org/wiki/ISO_10303 (URL checked 2026-12-16)
48. https://cadquery.readthedocs.io/en/latest/ (URL checked 2026-12-16)
49. https://openscad.org/documentation.html (URL checked 2026-12-16)
50. lexicons/audio.json (repo)
51. https://diataxis.fr/ (URL checked 2026-12-16)
52. https://platform.claude.com/docs/en/build-with-claude/prompt-engineering/prompting-claude-haiku-5-5#safeguard-refusals (read 2026-12-16)
53. https://maddymakesgames.com/articles/celeste_and_forgiveness/ (Maddy Thorson, "Celeste & Forgiveness": coyote time and jump buffering; search result summary, 2026-12-16; practice)
54. https://celestegame.fandom.com/ (fan wiki: Celeste's coyote window is 5 frames, about 0.08 s at 60 fps; search result, 2026-12-16; third party)
55. https://git-scm.com/docs/git-bisect (read 2026-12-17)
56. https://martinfowler.com/bliki/ParallelChange.html (read 2026-12-17; practice)
57. https://sre.google/workbook/canarying-releases/ (read 2026-12-17)
58. https://developer.android.com/topic/architecture/data-layer/offline-first (read 2026-12-17)
59. https://developer.android.com/topic/libraries/architecture/saving-states (read 2026-12-17)
60. https://developer.hashicorp.com/terraform/cli/commands/plan (read 2026-12-17)
61. https://cheatsheetseries.owasp.org/cheatsheets/Threat_Modeling_Cheat_Sheet.html (read 2026-12-17)

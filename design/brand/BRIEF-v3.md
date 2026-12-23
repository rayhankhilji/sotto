# Brand v3: Loose → Precise

Owner: orchestrator. Source: the user's Delightful board "sotto" (15 references, saved locally at
`/tmp/claude-0/s/388841438834/scratchpad/delight/full/*.png`, contact sheets `delight/sheet0-3.png`). This brief
supersedes BRAND.md's palette, type scale and illustration rules; it keeps the name, the hairpin mark, the yellow
point, the instrument UI structure and the motion system of DIRECTION-v2.

## What the board says (read across all 15, not one at a time)

1. **One primitive, a whole system.** Context.dev builds everything from a dot field that lights up; Bottega
   draws a full pictogram set from dots; USDC renders illustrations as parallel-line halftones; HK Vitals gives
   every product its own line pattern; Wavelength turns stripes and routes into tiles; OpenCultures sets type and
   shapes from one pixel block. The brands are memorable because one mark-making rule produces everything.
2. **Warm, earthy neutrals, not cold grey.** Horizn (espresso, walnut, umber, oak, clay, linen), Heidi
   (meadow, cream yellow), OpenCoreOS (warm paper, near-black, one orange), Modernvivo (beige, olive-chartreuse,
   orange), OpenCultures (khaki). Our v2 graphite reads as "dev tool default"; these read as made by people.
3. **Confident, oversized type with one custom move.** Heidi's giant name, Horizn's H drawn as an X, Bloop's
   chunky lockup, Modernvivo's heavy grotesk with mono body. One letterform does something no font does.
4. **Highlighter tags for facts.** Modernvivo marks data with solid colour boxes behind mono text ("100%
   deterministic", "1,696 conditions"). We already mean exactly this with yellow: "what Sotto added".
5. **Playful, owned icon and illustration systems.** Common Room's icon family, Bottega's pictograms, Surety's
   bowling lane, Cash App's object world, Bloop's mascot-like mark: a brand you could pick out from one icon.
6. **Dry, witty lines.** "Let it run. We'll cover the rest." "Every study. Every variable. Every result."
   "0 papers read by you."

What we leave: Lumora's grainy gradients (that is the AI-site look), Bloop's toy palette, Cash App's 3D
renders (heavy, off-brand for a lean tool).

## The idea: everything goes from loose to precise

The product turns rambling into a precise brief. The brand draws that, with **one primitive: the line, ending
in a point.**

- **Loose** = a line that wanders: wavy, tangled, uneven spacing (your voice, your idea).
- **Precise** = the same lines straightened, parallel, evenly spaced, converging on one **yellow point** (the
  brief your agent gets). The hairpin mark is the shortest version of this: two lines meeting at a point.

Every surface uses this rule: icons, patterns, illustrations, the app icon, motion, even data tags. Nothing is
drawn any other way.

## System

**Mark.** The hairpin + yellow point, refined: arms with rounded terminals at the line weight, the point a full
circle at 1.7× line weight. Mono variants (ink on paper, paper on ink). Never boxed in a gradient.

**Wordmark.** "sotto" in Host Grotesk ExtraBold (800), tracking −4%, lowercase. The custom move: the two t's
share **one crossbar** drawn as a single line that tapers from full weight to a point over the second t,
ending in the yellow point (a decrescendo across the word). That is our Horizn H.

**Palette, warm and precise.**

- Ink `#1B1613` (espresso, replaces graphite as the dark), Walnut `#3A2F29`, Umber `#6B5C53`, Clay `#B5A79C`,
  Linen `#E9E3D9`, Paper `#F6F3EC`.
- Signal `#FFD43D`: the point, what Sotto added, highlighter tags. Still the only colour in the product UI.
- **Field colours** for the lexicon fields (graphics, 3d, motion, audio, web, mobile, backend, dataviz), used in
  patterns, illustrations, lexicon chips and the site, never on controls: Ember `#EE6A2C`, Periwinkle
  `#8A86EE`, Mint `#5DD6A8`, Olive `#A3A12A`, Sky `#4AA8F0`, Rose `#EF8DB4`, Moss `#4E7A4A`, Ochre `#D69A2A`.
  (Tune for contrast on Paper and Ink; record the final values in tokens.)
- The instrument overlay becomes Ink (warm espresso) instead of graphite; same alphas.

**Type.** Host Grotesk for display (700–800, huge, tight) and text (400/500). Spline Sans Mono for prompts,
labels, tags, numbers (labels uppercase 11 with +6% tracking, like OpenCoreOS/Modernvivo captions). SF Pro stays
for macOS app chrome. No serif (Wispr owns the editorial serif in this category).

**Highlighter tags.** Signal box behind mono text, ink text, 2 px radius, used for facts and additions: "2 terms
added", "0 model calls", "your words kept", "3 s". Field-colour tags only in lexicon contexts.

**Field patterns.** Each lexicon field gets a line pattern built from the loose→precise rule (HK Vitals-style
tiles): e.g. graphics = rays converging to a light point; 3d = perspective rules to a vanishing point; motion =
easing curves that settle; audio = a waveform that decays into a line; web = nested rounded-rect contours;
mobile = stacked rounded bars; backend = orthogonal routes merging; dataviz = a dot field resolving into a
line. Used on lexicon cards, site sections, onboarding, social images.

**Icons.** A custom set on a 24 grid, 1.75 stroke (scales to 1.5 at 16), rounded caps, built from lines and one
optional point (the point is the only filled element and the only place yellow may appear): talk key,
listening, compile, insert, insert-as-said, retarget, repo/context, lexicon, history, local model, cloud, key,
privacy, settings, question, error, plus four agent glyphs drawn generically (no third-party logos). Menu-bar
template variants at 16/18 pt.

**App icon.** macOS 26 squircle. Ink ground; a field of loose wavy lines entering from the left that straighten
and converge into the hairpin, ending in the yellow point; built as layers for Icon Composer (background,
lines, point) so Liquid Glass can separate them. Also a Paper variant.

**Motion vocabulary** (on top of DIRECTION-v2 springs): **Untangle** (wavy lines straighten into parallel
rules, `snappy`), **Converge** (rules meet at the point, `morph`), **Mark** (highlighter sweep, ease.out),
**Light up** (dot-field cells fill to show context found, 12 ms stagger). Logo animation: one loose scribble
untangles, splits into the two hairpin arms, the point drops in on `pop`.

**Voice.** Short, dry, precise, one turn of wit per section, never hype. Lines to try: "Say it loosely. Send it
precisely." · "You ramble. Your agent gets a brief." · "Talk like you think. Ship like you planned." ·
"0 prompts written by you."

## Anti-slop rules (binding)

No purple/blue gradients, no grain-gradient blobs, no glassmorphism cards, no 3D chrome, no emoji, no sparkle
icons, no "AI" glyphs, no stock photos, no generic isometric illustrations, no centred-everything hero with a
gradient headline. Every graphic must be explainable by the loose→precise rule.

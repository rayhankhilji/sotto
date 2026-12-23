// Motion core for the instrument prototype: a damped spring that matches SwiftUI's
// .spring(response:dampingFraction:), a cubic-bezier tween, and the dictation cleaner ported from
// apps/mac (SottoKit/Text/TextTools.swift). Plain script: the page loads it with <script>, tests require it.
((root, factory) => {
  const api = factory();
  root.SottoMotion = api;
  if (typeof module === "object" && module?.exports) module.exports = api;
})(globalThis, () => {
  /**
   * SwiftUI spring, mass 1: stiffness (2π/response)², damping 4π·dampingFraction/response.
   * Integrated with semi-implicit Euler at ≤ 1/1000 s substeps, so it is interruptible: changing
   * `target` mid-flight keeps position and velocity, exactly like SwiftUI retargeting.
   */
  class Spring {
    constructor(value, params) {
      this.value = value;
      this.target = value;
      this.velocity = 0;
      this.set(params);
    }
    set(params) {
      this.k = ((2 * Math.PI) / params.response) ** 2;
      this.c = (4 * Math.PI * params.dampingFraction) / params.response;
      return this;
    }
    to(target, params) {
      if (params) this.set(params);
      this.target = target;
      return this;
    }
    snap(value) {
      this.value = value;
      this.target = value;
      this.velocity = 0;
      return this;
    }
    get resting() {
      return Math.abs(this.target - this.value) < 1e-3 && Math.abs(this.velocity) < 1e-2;
    }
    step(dt) {
      if (this.resting) {
        this.value = this.target;
        this.velocity = 0;
        return this.value;
      }
      const n = Math.max(1, Math.ceil(dt * 1000));
      const h = dt / n;
      for (let i = 0; i < n; i++) {
        const a = -this.k * (this.value - this.target) - this.c * this.velocity;
        this.velocity += a * h;
        this.value += this.velocity * h;
      }
      return this.value;
    }
  }

  /** CSS cubic-bezier(x1, y1, x2, y2) as a function of progress 0..1. */
  function bezier(x1, y1, x2, y2) {
    const cx = 3 * x1;
    const bx = 3 * (x2 - x1) - cx;
    const ax = 1 - cx - bx;
    const cy = 3 * y1;
    const by = 3 * (y2 - y1) - cy;
    const ay = 1 - cy - by;
    const sx = (t) => ((ax * t + bx) * t + cx) * t;
    const sy = (t) => ((ay * t + by) * t + cy) * t;
    const dx = (t) => (3 * ax * t + 2 * bx) * t + cx;
    return (p) => {
      if (p <= 0) return 0;
      if (p >= 1) return 1;
      let t = p;
      for (let i = 0; i < 8; i++) {
        const err = sx(t) - p;
        const d = dx(t);
        if (Math.abs(err) < 1e-6 || Math.abs(d) < 1e-6) break;
        t -= err / d;
      }
      return sy(Math.min(1, Math.max(0, t)));
    };
  }

  /** A fixed-duration tween on the same clock as the springs. */
  class Tween {
    constructor(value) {
      this.value = value;
      this.from = value;
      this.target = value;
      this.start = 0;
      this.duration = 0;
      this.delay = 0;
      this.ease = (p) => p;
    }
    to(target, now, duration, ease, delay = 0) {
      this.from = this.value;
      this.target = target;
      this.start = now;
      this.duration = duration;
      this.delay = delay;
      this.ease = ease;
      return this;
    }
    snap(value) {
      this.value = value;
      this.from = value;
      this.target = value;
      this.duration = 0;
      return this;
    }
    sample(now) {
      const t = now - this.start - this.delay;
      if (t <= 0) return this.from === this.target ? this.value : this.from;
      const p = this.duration <= 0 ? 1 : Math.min(1, t / this.duration);
      this.value = this.from + (this.target - this.from) * this.ease(p);
      return this.value;
    }
  }

  const FILLERS = new Set(["um", "umm", "uh", "uhh", "uhm", "erm", "er", "hmm", "mm"]);
  const PUNCT = /^[\p{P}]+|[\p{P}]+$/gu;

  /** Port of DictationCleaner.clean: the words as said, minus speech noise. */
  function cleanDictation(text) {
    const words = [];
    for (const token of text.split(/\s+/).filter(Boolean)) {
      const bare = token.toLowerCase().replace(PUNCT, "");
      if (FILLERS.has(bare)) {
        const last = token[token.length - 1] ?? "";
        if (".?!".includes(last) && words.length) {
          const prev = words.pop() ?? "";
          words.push(prev.replace(/[,;]+$/, "") + last);
        }
        continue;
      }
      words.push(token);
    }
    let out = words.join(" ");
    for (const p of [",", ".", "?", "!", ";", ":"]) out = out.split(` ${p}`).join(p);
    out = out.split(",,").join(",");
    if (out.startsWith(",")) out = out.slice(1).trim();
    if (out && out[0] !== out[0].toUpperCase()) out = out[0].toUpperCase() + out.slice(1);
    return out;
  }

  /** Deterministic PRNG (mulberry32), so autoplay and recordings are identical run to run. */
  function rng(seed) {
    let a = seed >>> 0;
    return () => {
      a = (a + 0x6d2b79f5) >>> 0;
      let t = a;
      t = Math.imul(t ^ (t >>> 15), t | 1);
      t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
      return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
    };
  }

  /**
   * A speech-like loudness track for an utterance, sampled at `hz`: syllable bumps inside each word,
   * short gaps between words, longer pauses at commas and full stops, quieter fillers, a noise floor.
   * Returns the samples and when each word ends (seconds), so the transcript can follow the voice.
   */
  function speechEnvelope(utterance, { rate = 1, hz = 30, seed = 7 } = {}) {
    const rand = rng(seed);
    const words = utterance.split(/\s+/).filter(Boolean);
    const segs = [];
    let t = 0.12 / rate;
    const ends = [];
    for (const w of words) {
      const bare = w.toLowerCase().replace(PUNCT, "");
      const syll = Math.max(
        1,
        Math.round(
          bare
            .replace(/[^aeiouy]+/g, " ")
            .trim()
            .split(" ").length,
        ),
      );
      const filler = FILLERS.has(bare) || bare === "ok" || bare === "so";
      const dur = (0.1 + 0.11 * syll + (filler ? 0.12 : 0)) / rate;
      const amp = filler ? 0.32 + 0.1 * rand() : 0.55 + 0.4 * rand();
      segs.push({ t0: t, t1: t + dur, syll, amp });
      t += dur;
      ends.push(t);
      const last = w[w.length - 1];
      t += (/[.?!]/.test(last) ? 0.42 : /[,;]/.test(last) ? 0.24 : 0.035 + 0.05 * rand()) / rate;
    }
    const total = t + 0.25 / rate;
    const n = Math.ceil(total * hz);
    const raw = new Float32Array(n);
    let s = 0;
    for (let i = 0; i < n; i++) {
      const time = i / hz;
      while (s < segs.length - 1 && time > segs[s].t1) s++;
      const g = segs[s];
      let v = 0.025 + 0.02 * rand();
      if (time >= g.t0 && time <= g.t1) {
        const p = (time - g.t0) / (g.t1 - g.t0);
        const bump = Math.sin(Math.PI * ((p * g.syll) % 1)) ** 2;
        v += g.amp * (0.35 + 0.65 * bump) * (0.85 + 0.3 * rand());
      }
      raw[i] = v;
    }
    // Attack 40 ms, release 160 ms, like the app's RMS smoothing.
    const out = new Float32Array(n);
    const att = 1 - Math.exp(-1 / (0.04 * hz));
    const rel = 1 - Math.exp(-1 / (0.16 * hz));
    let y = 0;
    for (let i = 0; i < n; i++) {
      const x = raw[i];
      y += (x - y) * (x > y ? att : rel);
      out[i] = Math.min(1, y ** 0.8 * 1.15);
    }
    return { samples: out, hz, wordEnds: ends, words, duration: total };
  }

  /**
   * Marks the user's own words in a compiled prompt: runs of at least `min` consecutive words that
   * appear in the same order in what they said (case and punctuation ignored). Returns [start, end)
   * character ranges in `prompt`. Display only: the compiler's fidelity check is the real guarantee.
   */
  function verbatimRanges(said, prompt, min = 3) {
    const norm = (w) => w.toLowerCase().replace(/[^\p{L}\p{N}']+/gu, "");
    const spoken = said.split(/\s+/).map(norm).filter(Boolean);
    const words = [...prompt.matchAll(/\S+/g)].map((m) => ({
      w: norm(m[0]),
      start: m.index,
      end: m.index + m[0].length,
    }));
    const ranges = [];
    let i = 0;
    while (i < words.length) {
      let best = 0;
      for (let j = 0; j < spoken.length; j++) {
        let k = 0;
        while (
          i + k < words.length &&
          j + k < spoken.length &&
          words[i + k].w &&
          words[i + k].w === spoken[j + k]
        )
          k++;
        if (k > best) best = k;
      }
      if (best >= min) {
        ranges.push([words[i].start, words[i + best - 1].end]);
        i += best;
      } else i++;
    }
    return ranges;
  }

  return { Spring, Tween, bezier, cleanDictation, speechEnvelope, rng, verbatimRanges };
});

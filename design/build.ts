/**
 * Token generator.
 *
 * Direction v4 (current): design/tokens.json →
 *   apps/mac/Sources/SottoKit/Theme/Tokens.generated.swift   plain Swift values, no SwiftUI, Linux-testable
 *   design/app/v4/tokens.css                                 the mockups and the prototype
 *
 * Legacy v3 (until mac moves off it): design/explorations/v3/tokens-v3.json →
 *   design/web/tokens.css   (the frozen site's copy, rayhankhilji/sotto-app)
 *   apps/mac/Sources/SottoUI/Theme/Tokens.generated.swift
 *
 *   bun design/build.ts          write every output
 *   bun design/build.ts --check  exit 1 if any output is stale
 */
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";

// ---------- parsing ----------

export type TokenType =
  | "color"
  | "dimension"
  | "fontFamily"
  | "fontWeight"
  | "typography"
  | "shadow"
  | "duration"
  | "cubicBezier"
  | "spring"
  | "gradient"
  | "blur"
  | "number";

const TYPES: readonly TokenType[] = [
  "color",
  "dimension",
  "fontFamily",
  "fontWeight",
  "typography",
  "shadow",
  "duration",
  "cubicBezier",
  "spring",
  "gradient",
  "blur",
  "number",
];

export interface RawToken {
  path: string[];
  type: TokenType;
  value: unknown;
  description?: string;
}

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function asType(v: unknown, at: string): TokenType {
  const found = TYPES.find((t) => t === v);
  if (!found) throw new Error(`${at}: unknown $type ${JSON.stringify(v)}`);
  return found;
}

/** Walks the DTCG tree, inheriting $type from groups. */
export function flatten(tree: unknown, path: string[] = [], inherited?: TokenType): RawToken[] {
  if (!isRecord(tree)) throw new Error(`${path.join(".") || "root"}: expected an object`);
  const type = tree.$type === undefined ? inherited : asType(tree.$type, path.join("."));
  if ("$value" in tree) {
    if (!type) throw new Error(`${path.join(".")}: token has no $type`);
    const description = typeof tree.$description === "string" ? tree.$description : undefined;
    return [{ path, type, value: tree.$value, ...(description === undefined ? {} : { description }) }];
  }
  const out: RawToken[] = [];
  for (const [key, child] of Object.entries(tree)) {
    if (key.startsWith("$")) continue;
    out.push(...flatten(child, [...path, key], type));
  }
  return out;
}

const ALIAS = /^\{([^}]+)\}$/;

/** Replaces "{a.b.c}" references (also inside composite values) with the referenced token's value. */
export function resolve(tokens: RawToken[]): RawToken[] {
  const byPath = new Map(tokens.map((t) => [t.path.join("."), t]));
  const lookup = (ref: string, seen: string[]): unknown => {
    if (seen.includes(ref)) throw new Error(`alias cycle: ${[...seen, ref].join(" -> ")}`);
    const target = byPath.get(ref);
    if (!target)
      throw new Error(`unknown alias {${ref}}${seen.length ? ` in ${seen[seen.length - 1]}` : ""}`);
    return deep(target.value, [...seen, ref]);
  };
  const deep = (v: unknown, seen: string[]): unknown => {
    if (typeof v === "string") {
      const m = ALIAS.exec(v);
      return m?.[1] ? lookup(m[1], seen) : v;
    }
    if (Array.isArray(v)) return v.map((x) => deep(x, seen));
    if (isRecord(v)) return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, deep(x, seen)]));
    return v;
  };
  return tokens.map((t) => ({ ...t, value: deep(t.value, [t.path.join(".")]) }));
}

// ---------- typed values ----------

export interface RGBA {
  r: number;
  g: number;
  b: number;
  a: number;
}

export function parseColor(v: unknown, at: string): RGBA {
  if (typeof v !== "string" || !/^#([0-9a-f]{6}|[0-9a-f]{8})$/i.test(v)) {
    throw new Error(`${at}: colour must be #RRGGBB or #RRGGBBAA, got ${JSON.stringify(v)}`);
  }
  const n = (i: number) => Number.parseInt(v.slice(i, i + 2), 16);
  return { r: n(1), g: n(3), b: n(5), a: v.length === 9 ? Math.round((n(7) / 255) * 1000) / 1000 : 1 };
}

export function parseDimension(v: unknown, at: string): number {
  if (!isRecord(v) || typeof v.value !== "number" || (v.unit !== "px" && v.unit !== "rem")) {
    throw new Error(`${at}: dimension must be { value: number, unit: "px" }`);
  }
  if (v.unit !== "px") throw new Error(`${at}: only px is used in Sotto tokens`);
  return v.value;
}

export function parseDuration(v: unknown, at: string): number {
  if (!isRecord(v) || typeof v.value !== "number" || v.unit !== "ms") {
    throw new Error(`${at}: duration must be { value: number, unit: "ms" }`);
  }
  return v.value;
}

export function parseBezier(v: unknown, at: string): [number, number, number, number] {
  if (!Array.isArray(v) || v.length !== 4 || !v.every((x) => typeof x === "number")) {
    throw new Error(`${at}: cubicBezier must be four numbers`);
  }
  const [a, b, c, d] = v as number[];
  if (a === undefined || b === undefined || c === undefined || d === undefined) throw new Error(at);
  if (a < 0 || a > 1 || c < 0 || c > 1) throw new Error(`${at}: x control points must be within 0..1`);
  return [a, b, c, d];
}

/** Where blur-in content starts (or blur-out content ends): blur radius in points, opacity, scale. */
export interface Blur {
  radius: number;
  opacity: number;
  scale: number;
}

export function parseBlur(v: unknown, at: string): Blur {
  if (!isRecord(v)) throw new Error(`${at}: blur must be { radius, opacity, scale }`);
  const { radius, opacity, scale } = v;
  if (typeof radius !== "number" || radius < 0 || radius > 40) throw new Error(`${at}: radius must be 0..40`);
  if (typeof opacity !== "number" || opacity < 0 || opacity > 1)
    throw new Error(`${at}: opacity must be 0..1`);
  if (typeof scale !== "number" || scale < 0.5 || scale > 1.5)
    throw new Error(`${at}: scale must be 0.5..1.5`);
  return { radius, opacity, scale };
}

export function parseGradient(v: unknown, at: string): RGBA[] {
  if (!Array.isArray(v) || v.length < 2) throw new Error(`${at}: gradient must be two or more colours`);
  return v.map((c, i) => parseColor(c, `${at}[${i}]`));
}

export function parseNumber(v: unknown, at: string): number {
  if (typeof v !== "number" || !Number.isFinite(v)) throw new Error(`${at}: number expected`);
  return v;
}

/** One v3 overlay token; the overlay group mixes colours with the rim, blur and a few scalars. */
export type OverlayValue =
  | { kind: "color"; value: RGBA }
  | { kind: "gradient"; value: RGBA[] }
  | { kind: "blur"; value: Blur }
  | { kind: "dimension"; value: number }
  | { kind: "duration"; value: number }
  | { kind: "number"; value: number };

/**
 * A SwiftUI spring, `.spring(duration:bounce:)`, plus the cubic-bezier the web falls back to without
 * linear(). For bounce ≥ 0 SwiftUI defines it as `.spring(response: duration, dampingFraction: 1 - bounce)`;
 * `response` and `dampingFraction` are kept so the step response (and the JS integrator) use one formula.
 */
export interface Spring {
  duration: number;
  bounce: number;
  response: number;
  dampingFraction: number;
  fallback: [number, number, number, number];
}

export function parseSpring(v: unknown, at: string): Spring {
  if (!isRecord(v)) throw new Error(`${at}: spring must be { duration, bounce, fallback }`);
  const { duration, bounce } = v;
  if (typeof duration !== "number" || duration <= 0 || duration > 2) {
    throw new Error(`${at}: duration must be seconds in (0, 2]`);
  }
  if (typeof bounce !== "number" || bounce < 0 || bounce >= 1) {
    throw new Error(`${at}: bounce must be in [0, 1)`);
  }
  return {
    duration,
    bounce,
    response: duration,
    dampingFraction: 1 - bounce,
    fallback: parseBezier(v.fallback, `${at}.fallback`),
  };
}

/**
 * Unit step response of a SwiftUI spring (mass 1, from 0 to 1, at rest), sampled at `dt` seconds
 * until it settles: |1 - x| and |v| both under `epsilon`. Exact closed form for the underdamped
 * and critically damped cases, so the web curve and SwiftUI agree.
 */
export function springStep(s: Spring, dt = 1 / 240, epsilon = 0.001): { t: number; x: number }[] {
  const w0 = (2 * Math.PI) / s.response;
  const z = s.dampingFraction;
  const pos = (t: number): number => {
    if (z >= 1) return 1 - (1 + w0 * t) * Math.exp(-w0 * t);
    const wd = w0 * Math.sqrt(1 - z * z);
    return 1 - Math.exp(-z * w0 * t) * (Math.cos(wd * t) + ((z * w0) / wd) * Math.sin(wd * t));
  };
  const out: { t: number; x: number }[] = [];
  for (let i = 0; i < 10_000; i++) {
    const t = i * dt;
    const x = pos(t);
    out.push({ t, x });
    const v = (pos(t + dt) - x) / dt;
    if (i > 0 && Math.abs(1 - x) < epsilon && Math.abs(v) < epsilon * w0) break;
  }
  return out;
}

/** Seconds until a spring is within `epsilon` (default 1% of its travel) of rest. */
export function springSettle(s: Spring, epsilon = 0.01): number {
  const samples = springStep(s, 1 / 1000, epsilon);
  return samples[samples.length - 1]?.t ?? 0;
}

/** A CSS linear() easing that traces the spring over its settle time, plus that duration in ms. */
export function springLinear(s: Spring, points = 40): { easing: string; stops: string[]; ms: number } {
  // 0.2% of the travel: below a pixel for anything the overlay moves, so the snap to 1 is invisible.
  const samples = springStep(s, 1 / 1000, 0.002);
  const end = samples[samples.length - 1]?.t ?? 1;
  const stops: string[] = [];
  for (let i = 0; i <= points; i++) {
    const target = (end * i) / points;
    const sample = samples[Math.min(samples.length - 1, Math.round(target * 1000))];
    const x = i === points ? 1 : (sample?.x ?? 1);
    const at = i === 0 || i === points ? "" : ` ${num((i / points) * 100)}%`;
    stops.push(`${num(x)}${at}`);
  }
  return { easing: `linear(${stops.join(", ")})`, stops, ms: Math.round((end * 1000) / 10) * 10 };
}

export function parseFamily(v: unknown, at: string): string[] {
  const list = typeof v === "string" ? [v] : v;
  if (!Array.isArray(list) || list.length === 0 || !list.every((x) => typeof x === "string")) {
    throw new Error(`${at}: fontFamily must be a string or a list of strings`);
  }
  return list as string[];
}

export function parseWeight(v: unknown, at: string): number {
  if (typeof v !== "number" || v < 100 || v > 900) throw new Error(`${at}: fontWeight must be 100..900`);
  return v;
}

export interface Typography {
  family: string[];
  size: number;
  weight: number;
  lineHeight: number;
  tracking: number;
}

export function parseTypography(v: unknown, at: string): Typography {
  if (!isRecord(v)) throw new Error(`${at}: typography must be an object`);
  if (typeof v.lineHeight !== "number") throw new Error(`${at}: lineHeight must be a unitless number`);
  return {
    family: parseFamily(v.fontFamily, `${at}.fontFamily`),
    size: parseDimension(v.fontSize, `${at}.fontSize`),
    weight: parseWeight(v.fontWeight, `${at}.fontWeight`),
    lineHeight: v.lineHeight,
    tracking: parseDimension(v.letterSpacing, `${at}.letterSpacing`),
  };
}

export interface ShadowLayer {
  color: RGBA;
  x: number;
  y: number;
  blur: number;
  spread: number;
}

export function parseShadow(v: unknown, at: string): ShadowLayer[] {
  const layers = Array.isArray(v) ? v : [v];
  return layers.map((l, i) => {
    const p = `${at}[${i}]`;
    if (!isRecord(l)) throw new Error(`${p}: shadow layer must be an object`);
    return {
      color: parseColor(l.color, `${p}.color`),
      x: parseDimension(l.offsetX, `${p}.offsetX`),
      y: parseDimension(l.offsetY, `${p}.offsetY`),
      blur: parseDimension(l.blur, `${p}.blur`),
      spread: parseDimension(l.spread, `${p}.spread`),
    };
  });
}

// ---------- the model the generators use ----------

export interface Model {
  /** Semantic colour roles, keyed by role, each with a light and dark value. */
  colors: { role: string; light: RGBA; dark: RGBA; description?: string }[];
  families: { name: string; stack: string[] }[];
  type: { name: string; style: Typography }[];
  space: { name: string; value: number }[];
  radius: { name: string; value: number }[];
  shadow: { name: string; layers: ShadowLayer[] }[];
  duration: { name: string; ms: number }[];
  easing: { name: string; bezier: [number, number, number, number] }[];
  spring: { name: string; spring: Spring; description?: string }[];
  /** Direction v3 main window: light and dark pairs, like `colors`. */
  window: { role: string; light: RGBA; dark: RGBA; description?: string }[];
  /** Direction v3 overlay: pure black, one value for both appearances. */
  overlay: ({ role: string; description?: string } & OverlayValue)[];
  /** Per-agent tints (§11), light and dark pairs. */
  agent: { role: string; light: RGBA; dark: RGBA; description?: string }[];
  /** Dark-mode text glow (§10); light mode has none. */
  glow: { name: string; layers: ShadowLayer[] }[];
  /** Flat value groups with one value for both appearances: bloom (§11), aura (§11), meter (§15). */
  groups: { name: string; values: ({ role: string; description?: string } & OverlayValue)[] }[];
}

/** The flat value groups, in output order. */
export const VALUE_GROUPS = ["bloom", "aura", "meter"] as const;

function overlayValue(t: RawToken, at: string): OverlayValue {
  switch (t.type) {
    case "color":
      return { kind: "color", value: parseColor(t.value, at) };
    case "gradient":
      return { kind: "gradient", value: parseGradient(t.value, at) };
    case "blur":
      return { kind: "blur", value: parseBlur(t.value, at) };
    case "dimension":
      return { kind: "dimension", value: parseDimension(t.value, at) };
    case "duration":
      return { kind: "duration", value: parseDuration(t.value, at) };
    case "number":
      return { kind: "number", value: parseNumber(t.value, at) };
    default:
      throw new Error(`${at}: value tokens are colour, gradient, blur, dimension, duration or number`);
  }
}

export function buildModel(json: unknown): Model {
  const tokens = resolve(flatten(json));
  const group = (head: string, sub?: string) =>
    tokens.filter((t) => t.path[0] === head && (sub === undefined || t.path[1] === sub));
  const leaf = (t: RawToken) => t.path[t.path.length - 1] ?? "";
  const at = (t: RawToken) => t.path.join(".");

  const pairs = (head: string) => {
    const light = new Map(group(head, "light").map((t) => [leaf(t), t]));
    const dark = new Map(group(head, "dark").map((t) => [leaf(t), t]));
    const missing = [
      ...[...light.keys()].filter((k) => !dark.has(k)).map((k) => `${head}.dark.${k}`),
      ...[...dark.keys()].filter((k) => !light.has(k)).map((k) => `${head}.light.${k}`),
    ];
    if (missing.length)
      throw new Error(`colour roles must exist in both modes; missing ${missing.join(", ")}`);
    return [...light.entries()].map(([role, l]) => {
      const d = dark.get(role);
      if (!d) throw new Error(`${head}.dark.${role} missing`);
      return {
        role,
        light: parseColor(l.value, at(l)),
        dark: parseColor(d.value, at(d)),
        ...(l.description === undefined ? {} : { description: l.description }),
      };
    });
  };
  const colors = pairs("color");
  const values = (head: string) =>
    group(head).map((t) => ({
      role: leaf(t),
      ...overlayValue(t, at(t)),
      ...(t.description === undefined ? {} : { description: t.description }),
    }));

  return {
    colors,
    families: group("font", "family").map((t) => ({ name: leaf(t), stack: parseFamily(t.value, at(t)) })),
    type: group("type").map((t) => ({ name: leaf(t), style: parseTypography(t.value, at(t)) })),
    space: group("space").map((t) => ({ name: leaf(t), value: parseDimension(t.value, at(t)) })),
    radius: group("radius").map((t) => ({ name: leaf(t), value: parseDimension(t.value, at(t)) })),
    shadow: group("shadow").map((t) => ({ name: leaf(t), layers: parseShadow(t.value, at(t)) })),
    duration: group("duration").map((t) => ({ name: leaf(t), ms: parseDuration(t.value, at(t)) })),
    easing: group("easing").map((t) => ({ name: leaf(t), bezier: parseBezier(t.value, at(t)) })),
    spring: group("spring").map((t) => ({
      name: leaf(t),
      spring: parseSpring(t.value, at(t)),
      ...(t.description === undefined ? {} : { description: t.description }),
    })),
    window: pairs("window"),
    overlay: values("overlay"),
    agent: pairs("agent"),
    glow: group("glow").map((t) => ({ name: leaf(t), layers: parseShadow(t.value, at(t)) })),
    groups: VALUE_GROUPS.map((name) => ({ name, values: values(name) })),
  };
}

// ---------- contrast (WCAG 2.x) ----------

function channel(c: number): number {
  const s = c / 255;
  return s <= 0.04045 ? s / 12.92 : ((s + 0.055) / 1.055) ** 2.4;
}

export function luminance(c: RGBA): number {
  return 0.2126 * channel(c.r) + 0.7152 * channel(c.g) + 0.0722 * channel(c.b);
}

/** Composites a translucent colour over an opaque one. */
export function over(top: RGBA, bottom: RGBA): RGBA {
  const mix = (t: number, b: number) => Math.round(t * top.a + b * (1 - top.a));
  return { r: mix(top.r, bottom.r), g: mix(top.g, bottom.g), b: mix(top.b, bottom.b), a: 1 };
}

export function contrast(fg: RGBA, bg: RGBA): number {
  const f = luminance(over(fg, bg));
  const b = luminance(bg);
  const [hi, lo] = f > b ? [f, b] : [b, f];
  return (hi + 0.05) / (lo + 0.05);
}

// ---------- generators ----------

const HEADER =
  "Generated by design/build.ts from design/explorations/v3/tokens-v3.json (legacy v3). Do not edit by hand.";

const kebab = (s: string) => s.replace(/([a-z0-9])([A-Z])/g, "$1-$2").toLowerCase();
const num = (n: number) => String(Math.round(n * 1000) / 1000);

export function cssColor(c: RGBA): string {
  const hex = (n: number) => n.toString(16).padStart(2, "0");
  if (c.a === 1) return `#${hex(c.r)}${hex(c.g)}${hex(c.b)}`;
  return `rgb(${c.r} ${c.g} ${c.b} / ${num(c.a)})`;
}

function cssFamily(stack: string[]): string {
  return stack.map((f) => (/^[a-z-]+$/i.test(f) && !f.includes(" ") ? f : `"${f}"`)).join(", ");
}

function cssShadow(layers: ShadowLayer[]): string {
  return layers.map((l) => `${l.x}px ${l.y}px ${l.blur}px ${l.spread}px ${cssColor(l.color)}`).join(", ");
}

/** text-shadow syntax: no spread. */
function cssTextShadow(layers: ShadowLayer[]): string {
  return layers.map((l) => `${l.x}px ${l.y}px ${l.blur}px ${cssColor(l.color)}`).join(", ");
}

function cssValues(prefix: string, values: Model["overlay"]): string[] {
  const lines: string[] = [];
  for (const o of values) {
    const name = `--${prefix}-${kebab(o.role)}`;
    if (o.kind === "color") lines.push(`  ${name}: ${cssColor(o.value)};`);
    else if (o.kind === "gradient")
      lines.push(
        prefix === "overlay"
          ? // closed loop for conic-gradient(from <angle>, var(--overlay-rim))
            `  ${name}: ${[...o.value, o.value[0] as RGBA].map(cssColor).join(", ")};`
          : `  ${name}: ${o.value.map(cssColor).join(", ")};`,
      );
    else if (o.kind === "blur")
      lines.push(
        `  ${name}-radius: ${num(o.value.radius)}px;`,
        `  ${name}-opacity: ${num(o.value.opacity)};`,
        `  ${name}-scale: ${num(o.value.scale)};`,
      );
    else if (o.kind === "dimension") lines.push(`  ${name}: ${num(o.value)}px;`);
    else if (o.kind === "duration") lines.push(`  ${name}: ${o.value}ms;`);
    else lines.push(`  ${name}: ${num(o.value)};`);
  }
  return lines;
}

export function renderCss(m: Model): string {
  const lines: string[] = [`/* ${HEADER} */`, ""];
  const colorVars = (mode: "light" | "dark", indent: string) => [
    ...m.colors.map((c) => `${indent}--color-${kebab(c.role)}: ${cssColor(c[mode])};`),
    ...m.window.map((c) => `${indent}--window-${kebab(c.role)}: ${cssColor(c[mode])};`),
    ...m.agent.map((c) => `${indent}--agent-${kebab(c.role)}: ${cssColor(c[mode])};`),
    ...m.glow.map(
      (g) => `${indent}--glow-${kebab(g.name)}: ${mode === "dark" ? cssTextShadow(g.layers) : "none"};`,
    ),
  ];

  lines.push(":root {", "  color-scheme: light dark;");
  lines.push(...colorVars("light", "  "));
  for (const f of m.families) lines.push(`  --font-${kebab(f.name)}: ${cssFamily(f.stack)};`);
  for (const t of m.type) {
    const s = t.style;
    const fam = m.families.find((f) => f.stack.join() === s.family.join());
    const family = fam ? `var(--font-${kebab(fam.name)})` : cssFamily(s.family);
    lines.push(`  --type-${kebab(t.name)}: ${s.weight} ${num(s.size)}px / ${num(s.lineHeight)} ${family};`);
    lines.push(`  --type-${kebab(t.name)}-tracking: ${num(s.tracking)}px;`);
  }
  for (const s of m.space) lines.push(`  --space-${s.name}: ${s.value}px;`);
  for (const r of m.radius) lines.push(`  --radius-${r.name}: ${r.value}px;`);
  for (const s of m.shadow) lines.push(`  --shadow-${kebab(s.name)}: ${cssShadow(s.layers)};`);
  for (const d of m.duration) lines.push(`  --duration-${kebab(d.name)}: ${d.ms}ms;`);
  for (const e of m.easing)
    lines.push(`  --ease-${kebab(e.name)}: cubic-bezier(${e.bezier.map(num).join(", ")});`);
  lines.push(...cssValues("overlay", m.overlay));
  for (const g of m.groups) lines.push(...cssValues(g.name, g.values));
  for (const s of m.spring) {
    const { stops, ms } = springLinear(s.spring);
    // One stop per line, as Biome formats a long CSS value.
    lines.push(
      `  --spring-${kebab(s.name)}: linear(`,
      ...stops.map((x, i) => `    ${x}${i < stops.length - 1 ? "," : ""}`),
      "  );",
    );
    lines.push(`  --spring-${kebab(s.name)}-duration: ${ms}ms;`);
  }
  lines.push("}", "");
  if (m.spring.length) {
    lines.push("@supports not (transition-timing-function: linear(0, 1)) {", "  :root {");
    for (const s of m.spring)
      lines.push(`    --spring-${kebab(s.name)}: cubic-bezier(${s.spring.fallback.map(num).join(", ")});`);
    lines.push("  }", "}", "");
  }

  lines.push("@media (prefers-color-scheme: dark) {", '  :root:not([data-theme="light"]) {');
  lines.push("    color-scheme: dark;", ...colorVars("dark", "    "), "  }", "}", "");
  lines.push(':root[data-theme="dark"] {', "  color-scheme: dark;", ...colorVars("dark", "  "), "}", "");
  lines.push(':root[data-theme="light"] {', "  color-scheme: light;", "}", "");
  lines.push("@media (prefers-reduced-motion: reduce) {", "  :root {");
  for (const d of m.duration) lines.push(`    --duration-${kebab(d.name)}: 0ms;`);
  for (const s of m.spring) lines.push(`    --spring-${kebab(s.name)}-duration: 0ms;`);
  lines.push("  }", "}", "");
  return lines.join("\n");
}

const swiftIdent = (s: string) => (/^[0-9]/.test(s) ? `pt${s}` : s);
const swiftColor = (c: RGBA) => `RGBA(${num(c.r / 255)}, ${num(c.g / 255)}, ${num(c.b / 255)}, ${num(c.a)})`;
const swiftString = (s: string) => JSON.stringify(s);
const fontEnum: Record<number, string> = {
  100: "ultraLight",
  200: "thin",
  300: "light",
  400: "regular",
  500: "medium",
  600: "semibold",
  700: "bold",
  800: "heavy",
  900: "black",
};

function swiftValues(values: Model["overlay"]): string[] {
  const o: string[] = [];
  for (const v of values) {
    if (v.description) o.push(`        /// ${v.description}`);
    const decl = `        public static let ${v.role}`;
    if (v.kind === "color") o.push(`${decl} = ${swiftColor(v.value)}`);
    else if (v.kind === "gradient") o.push(`${decl}: [RGBA] = [${v.value.map(swiftColor).join(", ")}]`);
    else if (v.kind === "blur")
      o.push(
        `${decl} = BlurParams(radius: ${num(v.value.radius)}, opacity: ${num(v.value.opacity)}, scale: ${num(v.value.scale)})`,
      );
    else if (v.kind === "duration") o.push(`${decl}: Double = ${num(v.value / 1000)}`);
    else o.push(`${decl}: Double = ${num(v.value)}`);
  }
  return o;
}

export function renderSwift(m: Model): string {
  const o: string[] = [];
  o.push(
    `// ${HEADER}`,
    "// Pure values compile everywhere; the SwiftUI bridge at the bottom is macOS only.",
    "",
  );
  o.push(
    "#if canImport(SwiftUI) && canImport(AppKit)",
    "import AppKit",
    "import CoreText",
    "import SwiftUI",
    "#endif",
    "",
  );
  o.push("public enum SottoTokens {");
  o.push("    /// sRGB components, 0...1.");
  o.push("    public struct RGBA: Sendable, Equatable {");
  o.push("        public let red, green, blue, alpha: Double");
  o.push("        public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double) {");
  o.push(
    "            self.red = red",
    "            self.green = green",
    "            self.blue = blue",
    "            self.alpha = alpha",
  );
  o.push("        }", "    }", "");
  o.push("    public struct ColorPair: Sendable, Equatable {");
  o.push("        public let light: RGBA", "        public let dark: RGBA", "    }", "");
  o.push("    public struct TextStyle: Sendable, Equatable {");
  o.push("        /// First entry is the face to use; the rest are web fallbacks.");
  o.push(
    "        public let family: String",
    "        public let size: Double",
    "        public let weight: Int",
  );
  o.push("        /// Line height as a multiple of size.", "        public let lineHeight: Double");
  o.push("        /// Letter spacing in points.", "        public let tracking: Double", "    }", "");
  o.push("    public struct Shadow: Sendable, Equatable {");
  o.push("        public let color: RGBA", "        public let x, y, blur, spread: Double", "    }", "");
  o.push("    public struct Bezier: Sendable, Equatable {");
  o.push("        public let x1, y1, x2, y2: Double", "    }", "");
  o.push("    /// SwiftUI spring parameters: `.spring(duration:bounce:)`.");
  o.push("    public struct SpringParams: Sendable, Equatable {");
  o.push("        public let duration, bounce: Double");
  o.push("        /// The same spring as `.spring(response:dampingFraction:)` (bounce ≥ 0).");
  o.push("        public var response: Double { duration }");
  o.push("        public var dampingFraction: Double { 1 - bounce }", "    }", "");
  o.push(
    "    /// Where blur-in content starts (blur-out content ends): blur radius in points, opacity, scale.",
  );
  o.push("    public struct BlurParams: Sendable, Equatable {");
  o.push("        public let radius, opacity, scale: Double", "    }", "");

  o.push("    public enum Colors {");
  for (const c of m.colors) {
    if (c.description) o.push(`        /// ${c.description}`);
    o.push(
      `        public static let ${c.role} = ColorPair(light: ${swiftColor(c.light)}, dark: ${swiftColor(c.dark)})`,
    );
  }
  o.push("    }", "");

  o.push("    public enum FontFamily {");
  for (const f of m.families)
    o.push(`        public static let ${f.name} = ${swiftString(f.stack[0] ?? "")}`);
  o.push("    }", "");

  o.push("    public enum Typography {");
  for (const t of m.type) {
    const s = t.style;
    o.push(
      `        public static let ${t.name} = TextStyle(family: ${swiftString(s.family[0] ?? "")}, size: ${num(s.size)}, weight: ${s.weight}, lineHeight: ${num(s.lineHeight)}, tracking: ${num(s.tracking)})`,
    );
  }
  o.push("    }", "");

  o.push("    /// Points, on a 4 pt grid.", "    public enum Space {");
  for (const s of m.space) o.push(`        public static let ${swiftIdent(s.name)}: Double = ${s.value}`);
  o.push("    }", "");
  o.push("    public enum Radius {");
  for (const r of m.radius) o.push(`        public static let ${swiftIdent(r.name)}: Double = ${r.value}`);
  o.push("    }", "");
  o.push("    public enum Shadows {");
  for (const s of m.shadow) {
    const layers = s.layers
      .map(
        (l) =>
          `Shadow(color: ${swiftColor(l.color)}, x: ${l.x}, y: ${l.y}, blur: ${l.blur}, spread: ${l.spread})`,
      )
      .join(", ");
    o.push(`        public static let ${s.name}: [Shadow] = [${layers}]`);
  }
  o.push("    }", "");
  o.push(
    "    /// Seconds. Respect Reduce Motion: collapse to 0 or a cross-fade.",
    "    public enum Duration {",
  );
  for (const d of m.duration) o.push(`        public static let ${d.name}: Double = ${num(d.ms / 1000)}`);
  o.push("    }", "");
  o.push("    public enum Easing {");
  for (const e of m.easing) {
    const [x1, y1, x2, y2] = e.bezier.map(num);
    o.push(`        public static let ${e.name} = Bezier(x1: ${x1}, y1: ${y1}, x2: ${x2}, y2: ${y2})`);
  }
  o.push("    }", "");
  o.push(
    "    /// Direction v3 main window (sidebar, inset content panel, cards, settings sheet). Follows the appearance.",
    "    public enum Window {",
  );
  for (const c of m.window) {
    if (c.description) o.push(`        /// ${c.description}`);
    o.push(
      `        public static let ${c.role} = ColorPair(light: ${swiftColor(c.light)}, dark: ${swiftColor(c.dark)})`,
    );
  }
  o.push("    }", "");
  o.push(
    "    /// Direction v3 overlay (pill, card, question, error). Pure black, the same in light and dark mode.",
    "    /// Durations in seconds, dimensions in points.",
    "    public enum Overlay {",
  );
  o.push(...swiftValues(m.overlay));
  o.push("    }", "");
  o.push(
    "    /// Per-agent tints (§11): the agent chip, the history accent rule, the aura choice. Text-safe on cards.",
    "    public enum Agent {",
  );
  for (const c of m.agent) {
    if (c.description) o.push(`        /// ${c.description}`);
    o.push(
      `        public static let ${c.role} = ColorPair(light: ${swiftColor(c.light)}, dark: ${swiftColor(c.dark)})`,
    );
  }
  o.push("    }", "");
  o.push(
    "    /// Dark mode only (§10): display text (headline, stat numbers, card titles). Light mode never glows.",
    "    public enum Glow {",
  );
  for (const g of m.glow) {
    const layers = g.layers
      .map(
        (l) =>
          `Shadow(color: ${swiftColor(l.color)}, x: ${l.x}, y: ${l.y}, blur: ${l.blur}, spread: ${l.spread})`,
      )
      .join(", ");
    o.push(`        public static let ${g.name}: [Shadow] = [${layers}]`);
  }
  o.push("    }", "");
  const groupDocs: Record<string, string> = {
    bloom: "Accent bloom (§11): one radial bloom behind the top of Home and the Settings sheet.",
    aura: "Aura images (§11): tiny JPEGs blurred and saturated at draw time, under a black gradient.",
    meter:
      "Pill meter (§15): eight bars, each on `Spring.Params.meter` towards a smoothed band of the signal.",
  };
  for (const g of m.groups) {
    o.push(`    /// ${groupDocs[g.name] ?? g.name} Durations in seconds, dimensions in points.`);
    o.push(`    public enum ${g.name[0]?.toUpperCase()}${g.name.slice(1)} {`);
    o.push(...swiftValues(g.values));
    o.push("    }", "");
  }
  const display = m.families.find((f) => f.name === "display");
  if (display) {
    o.push(
      "    /// The display face (§13): bundle `design/fonts/syne/Syne-Variable-Subset.ttf` (OFL 1.1, Latin subset) and",
      "    /// call `register(in:)` once at launch; `Typography.headline` and `.stat` then resolve by family name.",
      "    public enum DisplayFont {",
      `        public static let family = ${swiftString(display.stack[0] ?? "")}`,
      `        public static let resource = "Syne-Variable-Subset"`,
      `        public static let fileExtension = "ttf"`,
      "    }",
      "",
    );
  }
  o.push(
    "    /// Springs. `SottoTokens.Spring.morph` etc. are SwiftUI `Animation`s (macOS); the raw values live in `Params`.",
    "    public enum Spring {",
    "        public enum Params {",
  );
  for (const s of m.spring) {
    if (s.description) o.push(`            /// ${s.description}`);
    o.push(
      `            public static let ${s.name} = SpringParams(duration: ${num(s.spring.duration)}, bounce: ${num(s.spring.bounce)})`,
    );
  }
  o.push("        }", "    }", "}", "");

  o.push("#if canImport(SwiftUI) && canImport(AppKit)");
  o.push("extension SottoTokens.RGBA {");
  o.push("    public var nsColor: NSColor {");
  o.push(
    "        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))",
  );
  o.push("    }", "");
  o.push("    public var color: Color { Color(nsColor: nsColor) }", "}", "");
  o.push("extension SottoTokens.ColorPair {");
  o.push("    /// Resolves per appearance, so it follows the system and per-window overrides.");
  o.push("    public var nsColor: NSColor {");
  o.push("        let light = self.light.nsColor");
  o.push("        let dark = self.dark.nsColor");
  o.push("        return NSColor(name: nil) { appearance in");
  o.push("            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light");
  o.push("        }", "    }", "");
  o.push("    public var color: Color { Color(nsColor: nsColor) }", "}", "");
  o.push("extension SottoTokens.TextStyle {");
  o.push("    public var fontWeight: Font.Weight {");
  o.push("        switch weight {");
  for (const [w, name] of Object.entries(fontEnum)) o.push(`        case ${w}: .${name}`);
  o.push("        default: .regular", "        }", "    }", "");
  o.push("    /// The family must be registered (bundled fonts) except for the system face.");
  o.push("    public var font: Font {");
  o.push(
    `        family == ${swiftString(m.families.find((f) => f.name === "system")?.stack[0] ?? "-apple-system")}`,
  );
  o.push("            ? .system(size: size, weight: fontWeight)");
  o.push("            : .custom(family, fixedSize: size).weight(fontWeight)");
  o.push("    }", "", "    /// Extra space between lines for SwiftUI's .lineSpacing.");
  o.push("    public var lineSpacing: Double { size * lineHeight - size * 1.2 }", "}", "");
  o.push("extension SottoTokens.Bezier {");
  o.push("    public func animation(duration: Double) -> Animation {");
  o.push("        .timingCurve(x1, y1, x2, y2, duration: duration)", "    }", "}", "");
  o.push("extension SottoTokens.SpringParams {");
  o.push("    public var animation: Animation { .spring(duration: duration, bounce: bounce) }");
  o.push("}", "");
  if (display) {
    o.push("extension SottoTokens.DisplayFont {");
    o.push(
      "    /// Registers the bundled display face for this process, from the bundle's resources or their Fonts",
    );
    o.push("    /// folder. Returns false if the file is missing.");
    o.push("    @discardableResult");
    o.push("    public static func register(in bundle: Bundle = .main) -> Bool {");
    o.push(
      "        let found = bundle.url(forResource: resource, withExtension: fileExtension)",
      '            ?? bundle.url(forResource: resource, withExtension: fileExtension, subdirectory: "Fonts")',
    );
    o.push("        guard let url = found else { return false }");
    o.push("        var error: Unmanaged<CFError>?");
    o.push("        return CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error)");
    o.push("    }", "}", "");
  }
  o.push("extension SottoTokens.Spring {");
  for (const s of m.spring)
    o.push(`    public static var ${s.name}: Animation { Params.${s.name}.animation }`);
  o.push("}");
  o.push("#endif", "");
  return o.join("\n");
}

// ---------- Direction v4 ----------

/** A v4 text style. Line height is absolute, in points. */
export interface TextStyleV4 {
  face: "text" | "display" | "mono";
  family: string[];
  size: number;
  lineHeight: number;
  weight: number;
}

export interface ModelV4 {
  accent: { value: RGBA; provisional: boolean };
  colors: { role: string; light: RGBA; dark: RGBA; description?: string }[];
  families: { name: string; stack: string[] }[];
  type: { name: string; style: TextStyleV4; description?: string }[];
  space: number[];
  radius: { name: string; value: number; description?: string }[];
  stroke: { name: string; value: number; description?: string }[];
  layout: { name: string; value: number; description?: string }[];
  overlay: ({ role: string; description?: string } & OverlayValue)[];
  meter: ({ role: string; description?: string } & OverlayValue)[];
  duration: { name: string; ms: number; description?: string }[];
  easing: { name: string; bezier: [number, number, number, number] }[];
  spring: { name: string; spring: Spring; description?: string }[];
}

/** DIRECTION-v4 §4: the spacing scale. Nothing else. */
export const SPACE_SCALE = [2, 4, 6, 8, 12, 16, 20, 24, 32, 40, 48] as const;

function parseTypographyV4(v: unknown, at: string, families: ModelV4["families"]): TextStyleV4 {
  if (!isRecord(v)) throw new Error(`${at}: typography must be an object`);
  const family = parseFamily(v.fontFamily, `${at}.fontFamily`);
  const face = families.find((f) => f.stack.join() === family.join())?.name;
  if (face !== "text" && face !== "display" && face !== "mono")
    throw new Error(`${at}: fontFamily must be font.family.text, .display or .mono`);
  const size = parseDimension(v.fontSize, `${at}.fontSize`);
  if (face === "text" && size >= 20) throw new Error(`${at}: SF Pro Display from 20 pt (v4 §5)`);
  if (face === "display" && size < 20) throw new Error(`${at}: SF Pro Text below 20 pt (v4 §5)`);
  if (parseDimension(v.letterSpacing, `${at}.letterSpacing`) !== 0)
    throw new Error(`${at}: letter-spacing is the system default (v4 §5)`);
  return {
    face,
    family,
    size,
    lineHeight: parseDimension(v.lineHeight, `${at}.lineHeight`),
    weight: parseWeight(v.fontWeight, `${at}.fontWeight`),
  };
}

export function buildModelV4(json: unknown): ModelV4 {
  const tokens = resolve(flatten(json));
  const group = (head: string, sub?: string) =>
    tokens.filter((t) => t.path[0] === head && (sub === undefined || t.path[1] === sub));
  const leaf = (t: RawToken) => t.path[t.path.length - 1] ?? "";
  const at = (t: RawToken) => t.path.join(".");
  const desc = (t: RawToken) => (t.description === undefined ? {} : { description: t.description });
  const dims = (head: string) =>
    group(head).map((t) => ({ name: leaf(t), value: parseDimension(t.value, at(t)), ...desc(t) }));

  const light = new Map(group("color", "light").map((t) => [leaf(t), t]));
  const dark = new Map(group("color", "dark").map((t) => [leaf(t), t]));
  const missing = [
    ...[...light.keys()].filter((k) => !dark.has(k)).map((k) => `color.dark.${k}`),
    ...[...dark.keys()].filter((k) => !light.has(k)).map((k) => `color.light.${k}`),
  ];
  if (missing.length) throw new Error(`colour roles must exist in both modes; missing ${missing.join(", ")}`);
  const colors = [...dark.entries()].map(([role, d]) => {
    const l = light.get(role);
    if (!l) throw new Error(`color.light.${role} missing`);
    return { role, light: parseColor(l.value, at(l)), dark: parseColor(d.value, at(d)), ...desc(d) };
  });

  const accentToken = tokens.find((t) => at(t) === "palette.accent");
  if (!accentToken) throw new Error("palette.accent missing");
  const families = group("font", "family").map((t) => ({
    name: leaf(t),
    stack: parseFamily(t.value, at(t)),
  }));
  const space = dims("space").map((s) => s.value);
  if (space.join() !== SPACE_SCALE.join())
    throw new Error(`space must be exactly ${SPACE_SCALE.join(", ")} (v4 §4), got ${space.join(", ")}`);
  const values = (head: string) =>
    group(head).map((t) => ({ role: leaf(t), ...overlayValue(t, at(t)), ...desc(t) }));

  return {
    accent: {
      value: parseColor(accentToken.value, "palette.accent"),
      provisional: /PROVISIONAL/.test(accentToken.description ?? ""),
    },
    colors,
    families,
    type: group("type").map((t) => ({
      name: leaf(t),
      style: parseTypographyV4(t.value, at(t), families),
      ...desc(t),
    })),
    space,
    radius: dims("radius"),
    stroke: dims("stroke"),
    layout: dims("layout"),
    overlay: values("overlay"),
    meter: values("meter"),
    duration: group("duration").map((t) => ({
      name: leaf(t),
      ms: parseDuration(t.value, at(t)),
      ...desc(t),
    })),
    easing: group("easing").map((t) => ({ name: leaf(t), bezier: parseBezier(t.value, at(t)) })),
    spring: group("spring").map((t) => ({ name: leaf(t), spring: parseSpring(t.value, at(t)), ...desc(t) })),
  };
}

const HEADER_V4 = "Generated by design/build.ts from design/tokens.json (Direction v4). Do not edit by hand.";

/** CSS custom properties: --bg-base, --text-primary, --space-16, --r-md, --t-body, --l-sidebar-width, … */
export function renderCssV4(m: ModelV4): string {
  const o: string[] = [`/* ${HEADER_V4} */`, ""];
  const colors = (mode: "light" | "dark", indent: string) =>
    m.colors.map((c) => `${indent}--${kebab(c.role)}: ${cssColor(c[mode])};`);
  o.push(":root {", "  color-scheme: light dark;", ...colors("light", "  "));
  for (const f of m.families) o.push(`  --font-${f.name}: ${cssFamily(f.stack)};`);
  for (const t of m.type) {
    const s = t.style;
    o.push(`  --t-${t.name}: ${s.weight} ${num(s.size)}px / ${num(s.lineHeight)}px var(--font-${s.face});`);
  }
  for (const s of m.space) o.push(`  --space-${s}: ${s}px;`);
  for (const r of m.radius) o.push(`  --r-${r.name}: ${num(r.value)}px;`);
  for (const s of m.stroke) o.push(`  --stroke-${kebab(s.name)}: ${num(s.value)}px;`);
  for (const l of m.layout) o.push(`  --l-${kebab(l.name)}: ${num(l.value)}px;`);
  o.push(...cssValues("overlay", m.overlay), ...cssValues("meter", m.meter));
  for (const d of m.duration) o.push(`  --duration-${kebab(d.name)}: ${d.ms}ms;`);
  for (const e of m.easing)
    o.push(`  --ease-${kebab(e.name)}: cubic-bezier(${e.bezier.map(num).join(", ")});`);
  for (const s of m.spring) {
    const { stops, ms } = springLinear(s.spring);
    o.push(
      `  --spring-${kebab(s.name)}: linear(`,
      ...stops.map((x, i) => `    ${x}${i < stops.length - 1 ? "," : ""}`),
      "  );",
      `  --spring-${kebab(s.name)}-duration: ${ms}ms;`,
    );
  }
  o.push("}", "");
  o.push(':root[data-theme="dark"] {', "  color-scheme: dark;", ...colors("dark", "  "), "}", "");
  o.push(':root[data-theme="light"] {', "  color-scheme: light;", "}", "");
  o.push("@media (prefers-reduced-motion: reduce) {", "  :root {");
  for (const d of m.duration) o.push(`    --duration-${kebab(d.name)}: 0ms;`);
  for (const s of m.spring) o.push(`    --spring-${kebab(s.name)}-duration: 0ms;`);
  o.push("  }", "}", "");
  return o.join("\n");
}

const swiftDoc = (indent: string, d?: string) => (d ? [`${indent}/// ${d}`] : []);

export function renderSwiftV4(m: ModelV4): string {
  const o: string[] = [];
  const I = "    ";
  const II = "        ";
  o.push(
    `// ${HEADER_V4}`,
    "// Plain values: no SwiftUI, no AppKit, so SottoKit builds and tests on Linux. SottoUI maps them to Color,",
    "// Font and Animation in Theme.swift. Every colour, radius, size and gap in the app comes from here.",
    "",
    "public enum Tokens {",
    `${I}/// sRGB components, 0...1.`,
    `${I}public struct RGBA: Sendable, Hashable {`,
    `${II}public let red, green, blue, alpha: Double`,
    `${II}public init(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) {`,
    `${II}    self.red = red`,
    `${II}    self.green = green`,
    `${II}    self.blue = blue`,
    `${II}    self.alpha = alpha`,
    `${II}}`,
    `${I}}`,
    "",
    `${I}/// One role, resolved per appearance.`,
    `${I}public struct ColorPair: Sendable, Hashable {`,
    `${II}public let light: RGBA`,
    `${II}public let dark: RGBA`,
    `${II}public func resolve(dark isDark: Bool) -> RGBA { isDark ? dark : light }`,
    `${I}}`,
    "",
    `${I}/// SF Pro Text below 20 pt, SF Pro Display from 20 pt, SF Mono for code. Tabular figures for numbers.`,
    `${I}public enum Face: String, Sendable { case text, display, mono }`,
    "",
    `${I}public struct TextStyle: Sendable, Hashable {`,
    `${II}public let face: Face`,
    `${II}/// Points.`,
    `${II}public let size: Double`,
    `${II}/// Points, absolute (not a multiple).`,
    `${II}public let lineHeight: Double`,
    `${II}/// CSS weight: 400 regular, 500 medium, 600 semibold.`,
    `${II}public let weight: Int`,
    `${II}/// Extra leading over the face's default (1.2 × size) for SwiftUI's \`.lineSpacing\`; may be negative.`,
    `${II}public var lineSpacing: Double { lineHeight - size * 1.2 }`,
    `${I}}`,
    "",
    `${I}/// SwiftUI \`.spring(duration:bounce:)\`; the same as \`.spring(response: duration, dampingFraction: 1 - bounce)\`.`,
    `${I}public struct SpringParams: Sendable, Hashable {`,
    `${II}public let duration, bounce: Double`,
    `${I}}`,
    "",
    `${I}/// Where blur-in content starts (blur-out content ends): blur radius in points, opacity, scale.`,
    `${I}public struct BlurParams: Sendable, Hashable {`,
    `${II}public let radius, opacity, scale: Double`,
    `${I}}`,
    "",
    `${I}/// The accent is ${m.accent.provisional ? "provisional: the value may change once the comparison is decided" : "final"}.`,
    `${I}public static let accentIsProvisional = ${m.accent.provisional}`,
    "",
    `${I}/// Colour roles (DIRECTION-v4 §1–2). Hierarchy: bgBase < bgPanel < bgRaised < bgControl < bgSelected.`,
    `${I}public enum Colors {`,
  );
  for (const c of m.colors) {
    o.push(...swiftDoc(II, c.description));
    o.push(
      `${II}public static let ${c.role} = ColorPair(light: ${swiftColor(c.light)}, dark: ${swiftColor(c.dark)})`,
    );
  }
  o.push(`${I}}`, "", `${I}/// The type scale (§5).`, `${I}public enum Typography {`);
  for (const t of m.type) {
    const s = t.style;
    o.push(...swiftDoc(II, t.description));
    o.push(
      `${II}public static let ${t.name} = TextStyle(face: .${s.face}, size: ${num(s.size)}, lineHeight: ${num(s.lineHeight)}, weight: ${s.weight})`,
    );
  }
  o.push(
    `${I}}`,
    "",
    `${I}/// The 4 pt spacing scale (§4), in points. Nothing else.`,
    `${I}public enum Space {`,
  );
  for (const s of m.space) o.push(`${II}public static let pt${s}: Double = ${s}`);
  o.push(
    `${I}}`,
    "",
    `${I}/// One concentric family (§3), continuous corners. Nested radius = outer − inset, floored at xs.`,
  );
  o.push(`${I}public enum Radius {`);
  for (const r of m.radius) {
    o.push(...swiftDoc(II, r.description));
    o.push(`${II}public static let ${r.name}: Double = ${num(r.value)}`);
  }
  o.push(
    `${II}/// The concentric rule: the radius of a shape inset \`inset\` points inside one of radius \`outer\`.`,
    `${II}public static func nested(in outer: Double, inset: Double) -> Double { max(xs, outer - inset) }`,
    `${I}}`,
    "",
    `${I}/// Stroke widths, in points.`,
    `${I}public enum Stroke {`,
  );
  for (const s of m.stroke) {
    o.push(...swiftDoc(II, s.description));
    o.push(`${II}public static let ${s.name}: Double = ${num(s.value)}`);
  }
  o.push(`${I}}`, "", `${I}/// Component measures (§4, §6, §8), in points.`, `${I}public enum Layout {`);
  for (const l of m.layout) {
    o.push(...swiftDoc(II, l.description));
    o.push(`${II}public static let ${l.name}: Double = ${num(l.value)}`);
  }
  o.push(
    `${I}}`,
    "",
    `${I}/// The overlay: black in both appearances. Durations in seconds, dimensions in points.`,
    `${I}public enum Overlay {`,
  );
  o.push(...swiftValues(m.overlay));
  o.push(
    `${I}}`,
    "",
    `${I}/// The pill meter: eight bars on \`Springs.meter\`. Durations in seconds, dimensions in points.`,
  );
  o.push(`${I}public enum Meter {`, ...swiftValues(m.meter), `${I}}`, "");
  o.push(
    `${I}/// Seconds. Window ≤ 0.45, overlay ≤ 0.6. Under Reduce Motion, 0 or a cross-fade.`,
    `${I}public enum Duration {`,
  );
  for (const d of m.duration) {
    o.push(...swiftDoc(II, d.description));
    o.push(`${II}public static let ${d.name}: Double = ${num(d.ms / 1000)}`);
  }
  o.push(
    `${I}}`,
    "",
    `${I}/// Springs (§9). Map with \`.spring(duration:bounce:)\`.`,
    `${I}public enum Springs {`,
  );
  for (const s of m.spring) {
    o.push(...swiftDoc(II, s.description));
    o.push(
      `${II}public static let ${s.name} = SpringParams(duration: ${num(s.spring.duration)}, bounce: ${num(s.spring.bounce)})`,
    );
  }
  o.push(`${I}}`, "}", "");
  return o.join("\n");
}

// ---------- IO ----------

const ROOT = join(import.meta.dir, "..");
export const OUTPUTS = {
  css: join(ROOT, "design/web/tokens.css"),
  swift: join(ROOT, "apps/mac/Sources/SottoUI/Theme/Tokens.generated.swift"),
  v4Css: join(ROOT, "design/app/v4/tokens.css"),
  v4Swift: join(ROOT, "apps/mac/Sources/SottoKit/Theme/Tokens.generated.swift"),
} as const;

export const TOKENS_V4 = join(import.meta.dir, "tokens.json");
export const TOKENS_V3 = join(import.meta.dir, "explorations/v3/tokens-v3.json");

export function loadV4(): ModelV4 {
  return buildModelV4(JSON.parse(readFileSync(TOKENS_V4, "utf8")));
}

export function generate(): Record<keyof typeof OUTPUTS, string> {
  const legacy = buildModel(JSON.parse(readFileSync(TOKENS_V3, "utf8")));
  const v4 = loadV4();
  return {
    css: renderCss(legacy),
    swift: renderSwift(legacy),
    v4Css: renderCssV4(v4),
    v4Swift: renderSwiftV4(v4),
  };
}

if (import.meta.main) {
  const out = generate();
  const check = process.argv.includes("--check");
  let stale = false;
  for (const key of ["css", "swift", "v4Css", "v4Swift"] as const) {
    const file = OUTPUTS[key];
    let current = "";
    try {
      current = readFileSync(file, "utf8");
    } catch {
      current = "";
    }
    if (current === out[key]) continue;
    if (check) {
      console.error(`stale: ${file}. Run: bun design/build.ts`);
      stale = true;
    } else {
      mkdirSync(dirname(file), { recursive: true });
      writeFileSync(file, out[key]);
      console.log(`wrote ${file}`);
    }
  }
  if (stale) process.exit(1);
}

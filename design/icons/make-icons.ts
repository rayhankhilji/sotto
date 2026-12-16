/**
 * Design's icon build (DIRECTION-v3 §12). Two sets:
 *
 * - Brand marks, from Simple Icons (CC0, https://simpleicons.org), pinned in `design/icons/package.json`. They identify
 *   an agent or an app and nothing else; in the Mac app the real installed app icon wins. We never redraw a mark that
 *   Simple Icons doesn't have: those brands are listed in `brands.json` under `missing` and fall back to the app icon
 *   or the agent's tint.
 * - Sotto's own UI icons, `ui-icons.ts`: 20 pt line icons, 1.5 pt stroke (DIRECTION-v4 §8).
 *
 * `bun install --cwd design/icons && bun design/icons/make-icons.ts` refreshes the brand snapshot from the package and
 * writes everything; without the package installed it rebuilds from the committed snapshot (`brand/brands.json`).
 * `--check` fails if any output is stale. Outputs: `brand/*.svg`, `brand/sprite.svg`, `brand/brands.json`, `ui/*.svg`,
 * `ui/sprite.svg`, and `swift/SottoIcons.generated.swift` (SwiftUI paths for both sets).
 */
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { parse, type Seg } from "./svgpath.ts";
import { UI_ICONS } from "./ui-icons.ts";

const DIR = import.meta.dir;
export const UI_BOX = 20;
export const UI_STROKE = 1.5;
export const BRAND_BOX = 24;

/** The marks Sotto shows, by Simple Icons slug, and why. */
export const BRAND_USES: Record<string, string> = {
  claude: "Agent: Claude Code",
  anthropic: "Agent: Claude Code (the maker's mark, for small sizes)",
  cursor: "Agent: Cursor",
  googlegemini: "Agent: Gemini",
  githubcopilot: "Agent: GitHub Copilot",
  windsurf: "Agent: Windsurf",
  openrouter: "Models: OpenRouter",
  ollama: "Models: Ollama",
  mistralai: "Models: Mistral",
  github: "Set-up: connect GitHub",
  ghostty: "Target app",
  iterm2: "Target app",
  warp: "Target app",
  zedindustries: "Target app: Zed",
  xcode: "Target app",
  jetbrains: "Target app",
  vscodium: "Target app",
  sublimetext: "Target app",
  neovim: "Target app",
  notion: "Target app",
  linear: "Target app",
  obsidian: "Target app",
  raycast: "Target app",
  figma: "Target app",
  googlechrome: "Target app",
  safari: "Target app",
  arc: "Target app",
  firefoxbrowser: "Target app",
  discord: "Target app",
  gmail: "Target app",
  apple: "Target app: Notes, Mail and other Apple apps",
};

/** Brands Sotto would show that Simple Icons doesn't carry (their owners' guidelines keep them out). Never drawn. */
export const MISSING: Record<string, string> = {
  openai: "Codex and ChatGPT: the installed app icon, else the Codex tint",
  visualstudiocode: "VS Code: the installed app icon",
  slack: "Slack: the installed app icon",
  terminal: "macOS Terminal: the installed app icon",
  messages: "Messages: the installed app icon",
};

type Brand = {
  slug: string;
  title: string;
  hex: string;
  source: string;
  guidelines?: string;
  path: string;
  use: string;
};
type Snapshot = {
  package: string;
  version: string;
  license: string;
  brands: Brand[];
  missing: Record<string, string>;
};

const r = (n: number) => String(Math.round(n * 1000) / 1000);

/** Absolute M/L/C/Z with every token space-separated: the form the Swift interpreter reads. */
export function normalized(d: string): string {
  return parse(d)
    .map((s: Seg) =>
      s.op === "Z"
        ? "Z"
        : s.op === "C"
          ? `C ${r(s.x1)} ${r(s.y1)} ${r(s.x2)} ${r(s.y2)} ${r(s.x)} ${r(s.y)}`
          : `${s.op} ${r(s.x)} ${r(s.y)}`,
    )
    .join(" ");
}

async function freshSnapshot(): Promise<Snapshot | null> {
  const pkgPath = join(DIR, "node_modules/simple-icons/package.json");
  if (!existsSync(pkgPath)) return null;
  const version = (JSON.parse(readFileSync(pkgPath, "utf8")) as { version: string }).version;
  const spec = "simple-icons"; // a variable keeps tsc from needing the package
  const mod = (await import(spec)) as Record<
    string,
    { title: string; slug: string; hex: string; source: string; path: string; guidelines?: string }
  >;
  const byslug = new Map(
    Object.values(mod)
      .filter((i) => i && typeof i === "object" && "slug" in i)
      .map((i) => [i.slug, i]),
  );
  const brands: Brand[] = Object.entries(BRAND_USES).map(([slug, use]) => {
    const i = byslug.get(slug);
    if (!i) throw new Error(`simple-icons ${version} has no "${slug}"`);
    return {
      slug,
      title: i.title,
      hex: i.hex,
      source: i.source,
      ...(i.guidelines ? { guidelines: i.guidelines } : {}),
      path: i.path,
      use,
    };
  });
  for (const slug of Object.keys(MISSING))
    if (byslug.has(slug)) throw new Error(`simple-icons now has "${slug}": move it to BRAND_USES`);
  return { package: "simple-icons", version, license: "CC0-1.0", brands, missing: MISSING };
}

const camel = (slug: string) => slug.replace(/[^a-z0-9]+(.)/g, (_, c: string) => c.toUpperCase());
const esc = (s: string) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/"/g, "&quot;");

function uiSvg(name: string, d: string) {
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${UI_BOX} ${UI_BOX}" width="${UI_BOX}" height="${UI_BOX}" fill="none" stroke="currentColor" stroke-width="${UI_STROKE}" stroke-linecap="round" stroke-linejoin="round"><title>${esc(name)}</title><path d="${d}"/></svg>\n`;
}

function brandSvg(b: Brand) {
  return `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${BRAND_BOX} ${BRAND_BOX}" role="img"><title>${esc(b.title)}</title><path fill="#${b.hex}" d="${b.path}"/></svg>\n`;
}

function sprite(kind: string, symbols: string[]) {
  return `<svg xmlns="http://www.w3.org/2000/svg" style="display:none"><title>Sotto ${kind} icons</title>\n${symbols.join("\n")}\n</svg>\n`;
}

function swift(snap: Snapshot) {
  const ui = Object.entries(UI_ICONS);
  const L: string[] = [];
  L.push(
    `// Generated by design/icons/make-icons.ts. Do not edit: change design/icons/ui-icons.ts or the pinned Simple Icons.`,
    `// UI icons: Sotto's own (DIRECTION-v4 §8). Brand marks: Simple Icons ${snap.version} (CC0-1.0), to identify only;`,
    `// the installed app icon wins. Brands Simple Icons lacks (${Object.keys(snap.missing).join(", ")}) are never drawn.`,
    "import SwiftUI",
    "",
    "/// Draws absolute path data (M, L, C, Z, space-separated) from a square box into a rect, centred.",
    "enum SottoPathData {",
    "    static func path(_ data: String, box: CGFloat, in rect: CGRect) -> Path {",
    "        let s = min(rect.width, rect.height) / box",
    "        let ox = rect.midX - box * s / 2",
    "        let oy = rect.midY - box * s / 2",
    "        var path = Path()",
    '        var op: Substring = ""',
    "        var v: [CGFloat] = []",
    "        func pt(_ i: Int) -> CGPoint { CGPoint(x: ox + v[i] * s, y: oy + v[i + 1] * s) }",
    "        func flush() {",
    "            switch op {",
    '            case "M" where v.count == 2: path.move(to: pt(0))',
    '            case "L" where v.count == 2: path.addLine(to: pt(0))',
    '            case "C" where v.count == 6: path.addCurve(to: pt(4), control1: pt(0), control2: pt(2))',
    "            default: return",
    "            }",
    "            v.removeAll(keepingCapacity: true)",
    "        }",
    '        for token in data.split(separator: " ") {',
    "            if let n = Double(token) {",
    "                v.append(CGFloat(n))",
    "                flush()",
    '            } else if token == "Z" {',
    "                path.closeSubpath()",
    "            } else {",
    "                op = token",
    "                v.removeAll(keepingCapacity: true)",
    "            }",
    "        }",
    "        return path",
    "    }",
    "}",
    "",
    `/// Sotto's UI icons: a ${UI_BOX} pt grid, stroked at ${UI_STROKE} pt with round caps and joins (scale the stroke with the size).`,
    "enum SottoIcon: String, CaseIterable, Sendable {",
    `    case ${ui.map(([n]) => n).join(", ")}`,
    "",
    `    static let box: CGFloat = ${UI_BOX}`,
    `    static let lineWidth: CGFloat = ${UI_STROKE}`,
    "",
    "    /// Where the icon is used.",
    "    var use: String {",
    "        switch self {",
    ...ui.map(([n, i]) => `        case .${n}: ${JSON.stringify(i.use)}`),
    "        }",
    "    }",
    "",
    "    var data: String {",
    "        switch self {",
    ...ui.map(([n, i]) => `        case .${n}: "${normalized(i.d)}"`),
    "        }",
    "    }",
    "}",
    "",
    "struct SottoIconShape: Shape {",
    "    let icon: SottoIcon",
    "    func path(in rect: CGRect) -> Path { SottoPathData.path(icon.data, box: SottoIcon.box, in: rect) }",
    "}",
    "",
    "/// A UI icon at `size` points, in the current foreground style.",
    "struct SottoIconImage: View {",
    "    let icon: SottoIcon",
    `    var size: CGFloat = ${UI_BOX}`,
    "",
    "    var body: some View {",
    "        SottoIconShape(icon: icon)",
    "            .stroke(style: StrokeStyle(lineWidth: SottoIcon.lineWidth * size / SottoIcon.box, lineCap: .round, lineJoin: .round))",
    "            .frame(width: size, height: size)",
    "            .accessibilityHidden(true)",
    "    }",
    "}",
    "",
    `/// Brand marks from Simple Icons ${snap.version} (CC0-1.0) on a ${BRAND_BOX} pt grid, filled. Only to identify an agent or app.`,
    "enum SottoBrand: String, CaseIterable, Sendable {",
    `    case ${snap.brands.map((b) => camel(b.slug)).join(", ")}`,
    "",
    `    static let box: CGFloat = ${BRAND_BOX}`,
    "",
    "    var title: String {",
    "        switch self {",
    ...snap.brands.map((b) => `        case .${camel(b.slug)}: ${JSON.stringify(b.title)}`),
    "        }",
    "    }",
    "",
    "    /// The brand's own colour, 0xRRGGBB. Show the mark in it or in the text colour, never recoloured otherwise.",
    "    var hex: UInt32 {",
    "        switch self {",
    ...snap.brands.map((b) => `        case .${camel(b.slug)}: 0x${b.hex}`),
    "        }",
    "    }",
    "",
    "    var data: String {",
    "        switch self {",
    ...snap.brands.map((b) => `        case .${camel(b.slug)}: "${normalized(b.path)}"`),
    "        }",
    "    }",
    "}",
    "",
    "struct SottoBrandShape: Shape {",
    "    let brand: SottoBrand",
    "    func path(in rect: CGRect) -> Path { SottoPathData.path(brand.data, box: SottoBrand.box, in: rect) }",
    "}",
    "",
  );
  return L.join("\n");
}

export function outputs(snap: Snapshot): Map<string, string> {
  const out = new Map<string, string>();
  for (const b of snap.brands) out.set(`brand/${b.slug}.svg`, brandSvg(b));
  out.set(
    "brand/sprite.svg",
    sprite(
      "brand",
      snap.brands.map(
        (b) =>
          `<symbol id="brand-${b.slug}" viewBox="0 0 ${BRAND_BOX} ${BRAND_BOX}"><title>${esc(b.title)}</title><path d="${b.path}"/></symbol>`,
      ),
    ),
  );
  out.set("brand/brands.json", `${JSON.stringify(snap, null, 2)}\n`);
  for (const [name, i] of Object.entries(UI_ICONS)) out.set(`ui/${name}.svg`, uiSvg(name, i.d));
  out.set(
    "ui/sprite.svg",
    sprite(
      "UI",
      Object.entries(UI_ICONS).map(
        ([name, i]) =>
          `<symbol id="icon-${name}" viewBox="0 0 ${UI_BOX} ${UI_BOX}" fill="none" stroke="currentColor" stroke-width="${UI_STROKE}" stroke-linecap="round" stroke-linejoin="round"><title>${esc(name)}</title><path d="${i.d}"/></symbol>`,
      ),
    ),
  );
  out.set("swift/SottoIcons.generated.swift", swift(snap));
  return out;
}

export function committedSnapshot(): Snapshot {
  return JSON.parse(readFileSync(join(DIR, "brand/brands.json"), "utf8")) as Snapshot;
}

if (import.meta.main) {
  const check = process.argv.includes("--check");
  const snap = (!check && (await freshSnapshot())) || committedSnapshot();
  const out = outputs(snap);
  const stale: string[] = [];
  for (const [rel, text] of out) {
    const file = join(DIR, rel);
    const old = existsSync(file) ? readFileSync(file, "utf8") : null;
    if (old === text) continue;
    stale.push(rel);
    if (!check) {
      mkdirSync(join(file, ".."), { recursive: true });
      writeFileSync(file, text);
    }
  }
  // A brand or UI icon that was removed leaves a stale SVG behind.
  for (const sub of ["brand", "ui"]) {
    const dir = join(DIR, sub);
    if (!existsSync(dir)) continue;
    for (const f of readdirSync(dir)) if (!out.has(`${sub}/${f}`)) stale.push(`${sub}/${f} (orphan)`);
  }
  if (check && stale.length) {
    console.error(`design/icons is stale: ${stale.join(", ")}. Run bun design/icons/make-icons.ts`);
    process.exit(1);
  }
  console.log(
    check ? "design/icons up to date" : `wrote ${stale.length} file(s); Simple Icons ${snap.version}`,
  );
}

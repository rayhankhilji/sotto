import { readdir, stat } from "node:fs/promises";
import { join } from "node:path";

/**
 * npm packages that say what is being built, most specific first. Order matters: the compiler
 * reads stack[0] as the strongest signal ("react-three-fiber" says more than "react").
 */
const NPM: [dep: string, label: string][] = [
  ["@react-three/fiber", "react-three-fiber"],
  ["@react-three/drei", "drei"],
  ["three", "three.js"],
  ["babylonjs", "babylon.js"],
  ["@babylonjs/core", "babylon.js"],
  ["playcanvas", "playcanvas"],
  ["phaser", "phaser"],
  ["pixi.js", "pixi.js"],
  ["p5", "p5.js"],
  ["matter-js", "matter.js"],
  ["@dimforge/rapier3d", "rapier"],
  ["@dimforge/rapier3d-compat", "rapier"],
  ["cannon-es", "cannon-es"],
  ["tone", "tone.js"],
  ["howler", "howler.js"],
  ["d3", "d3"],
  ["chart.js", "chart.js"],
  ["mapbox-gl", "mapbox-gl"],
  ["maplibre-gl", "maplibre-gl"],
  ["gsap", "gsap"],
  ["framer-motion", "framer-motion"],
  ["motion", "motion"],
  ["remotion", "remotion"],
  ["expo", "expo"],
  ["react-native", "react-native"],
  ["electron", "electron"],
  ["@tauri-apps/api", "tauri"],
  ["next", "next.js"],
  ["@remix-run/react", "remix"],
  ["react-router", "react-router"],
  ["astro", "astro"],
  ["@sveltejs/kit", "sveltekit"],
  ["svelte", "svelte"],
  ["nuxt", "nuxt"],
  ["vue", "vue"],
  ["solid-js", "solid"],
  ["react", "react"],
  ["tailwindcss", "tailwind"],
  ["hono", "hono"],
  ["express", "express"],
  ["fastify", "fastify"],
  ["@modelcontextprotocol/sdk", "mcp"],
  ["prisma", "prisma"],
  ["drizzle-orm", "drizzle"],
  ["vite", "vite"],
  ["webpack", "webpack"],
  ["typescript", "typescript"],
];

const PYTHON: [dep: string, label: string][] = [
  ["bpy", "blender"],
  ["torch", "pytorch"],
  ["jax", "jax"],
  ["tensorflow", "tensorflow"],
  ["pygame", "pygame"],
  ["fastapi", "fastapi"],
  ["django", "django"],
  ["flask", "flask"],
  ["streamlit", "streamlit"],
  ["pandas", "pandas"],
  ["numpy", "numpy"],
];

const CARGO: [dep: string, label: string][] = [
  ["bevy", "bevy"],
  ["macroquad", "macroquad"],
  ["wgpu", "wgpu"],
  ["tauri", "tauri"],
  ["leptos", "leptos"],
  ["axum", "axum"],
  ["tokio", "tokio"],
];

/** Detect the stack from manifest files at the project root. Pure reads, no subprocesses. */
export async function detectStack(root: string, entries: string[]): Promise<string[]> {
  const has = (name: string) => entries.includes(name);
  const found: string[] = [];
  const add = (label: string) => {
    if (!found.includes(label)) found.push(label);
  };

  // Engines and tools first: they decide the most.
  if (has("project.godot")) add("godot");
  if (has("ProjectSettings") && has("Assets")) add("unity");
  if (entries.some((e) => e.endsWith(".uproject"))) add("unreal");
  if (has("blender_manifest.toml") || (await usesBpy(root, entries))) add("blender");

  if (has("package.json")) {
    const pkg = await readJson(join(root, "package.json"));
    const deps = { ...record(pkg?.dependencies), ...record(pkg?.devDependencies) };
    for (const [dep, label] of NPM) if (dep in deps) add(label);
  }
  if (has("Cargo.toml")) {
    const cargo = await readText(join(root, "Cargo.toml"));
    for (const [dep, label] of CARGO) if (new RegExp(`^\\s*${dep}\\s*=`, "m").test(cargo)) add(label);
    add("rust");
  }
  if (has("pyproject.toml") || has("requirements.txt") || has("setup.py")) {
    const text =
      (await readText(join(root, "pyproject.toml"))) + (await readText(join(root, "requirements.txt")));
    for (const [dep, label] of PYTHON)
      if (new RegExp(`(^|["'\\s])${dep}([<>=~!\\[\\s"',]|$)`, "m").test(text)) add(label);
    add("python");
  }
  if (has("go.mod")) add("go");
  if (has("Package.swift")) add("swiftpm");
  if (entries.some((e) => e.endsWith(".xcodeproj") || e.endsWith(".xcworkspace"))) add("xcode");
  if (has("Package.swift") || found.includes("xcode")) add("swift");
  if (has("pubspec.yaml")) add("flutter");
  if (has("build.gradle") || has("build.gradle.kts") || has("settings.gradle.kts")) add("gradle");
  if (has("CMakeLists.txt")) add("cmake");
  if (has("Gemfile")) add("ruby");
  if (has("composer.json")) add("php");
  if (has("deno.json") || has("deno.jsonc")) add("deno");
  if (has("bun.lock") || has("bun.lockb")) add("bun");
  if (has("package.json") && !found.includes("typescript")) add("javascript");
  return found;
}

/** Blender add-ons and scripts import bpy; look only at top-level .py files to stay fast. */
async function usesBpy(root: string, entries: string[]): Promise<boolean> {
  const scripts = entries.filter((e) => e.endsWith(".py")).slice(0, 12);
  for (const script of scripts) {
    if (/^\s*(import bpy|from bpy\b)/m.test(await readText(join(root, script), 8000))) return true;
  }
  if (entries.some((e) => e.endsWith(".blend"))) return true;
  return false;
}

export async function listDir(dir: string): Promise<string[]> {
  try {
    return await readdir(dir);
  } catch {
    return [];
  }
}

/**
 * Up to `max` characters of a regular file, else "". Repos are untrusted: a symlink to a pipe, a device or
 * /dev/stdin (the daemon's RPC channel) would block or never end, so anything but a plain file is skipped.
 */
export async function readText(path: string, max = 200_000): Promise<string> {
  try {
    if (!(await stat(path)).isFile()) return "";
    const file = Bun.file(path);
    if (file.size > max) return await file.slice(0, max).text();
    return await file.text();
  } catch {
    return "";
  }
}

async function readJson(path: string): Promise<Record<string, unknown> | undefined> {
  try {
    const value = JSON.parse(await readText(path)) as unknown;
    return value && typeof value === "object" ? (value as Record<string, unknown>) : undefined;
  } catch {
    return undefined;
  }
}

function record(value: unknown): Record<string, unknown> {
  return value && typeof value === "object" ? (value as Record<string, unknown>) : {};
}

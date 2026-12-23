//! The stack, from manifest files at the project root. Pure reads, no subprocesses.

use super::fs::{READ_MAX, join, read_text};
use crate::js;
use serde_json::Value;

/// npm packages that say what is being built, most specific first. The compiler reads stack[0] as the
/// strongest signal ("react-three-fiber" says more than "react").
const NPM: [(&str, &str); 47] = [
    ("@react-three/fiber", "react-three-fiber"),
    ("@react-three/drei", "drei"),
    ("three", "three.js"),
    ("babylonjs", "babylon.js"),
    ("@babylonjs/core", "babylon.js"),
    ("playcanvas", "playcanvas"),
    ("phaser", "phaser"),
    ("pixi.js", "pixi.js"),
    ("p5", "p5.js"),
    ("matter-js", "matter.js"),
    ("@dimforge/rapier3d", "rapier"),
    ("@dimforge/rapier3d-compat", "rapier"),
    ("cannon-es", "cannon-es"),
    ("tone", "tone.js"),
    ("howler", "howler.js"),
    ("d3", "d3"),
    ("chart.js", "chart.js"),
    ("mapbox-gl", "mapbox-gl"),
    ("maplibre-gl", "maplibre-gl"),
    ("gsap", "gsap"),
    ("framer-motion", "framer-motion"),
    ("motion", "motion"),
    ("remotion", "remotion"),
    ("expo", "expo"),
    ("react-native", "react-native"),
    ("electron", "electron"),
    ("@tauri-apps/api", "tauri"),
    ("next", "next.js"),
    ("@remix-run/react", "remix"),
    ("react-router", "react-router"),
    ("astro", "astro"),
    ("@sveltejs/kit", "sveltekit"),
    ("svelte", "svelte"),
    ("nuxt", "nuxt"),
    ("vue", "vue"),
    ("solid-js", "solid"),
    ("react", "react"),
    ("tailwindcss", "tailwind"),
    ("hono", "hono"),
    ("express", "express"),
    ("fastify", "fastify"),
    ("@modelcontextprotocol/sdk", "mcp"),
    ("prisma", "prisma"),
    ("drizzle-orm", "drizzle"),
    ("vite", "vite"),
    ("webpack", "webpack"),
    ("typescript", "typescript"),
];

const PYTHON: [(&str, &str); 11] = [
    ("bpy", "blender"),
    ("torch", "pytorch"),
    ("jax", "jax"),
    ("tensorflow", "tensorflow"),
    ("pygame", "pygame"),
    ("fastapi", "fastapi"),
    ("django", "django"),
    ("flask", "flask"),
    ("streamlit", "streamlit"),
    ("pandas", "pandas"),
    ("numpy", "numpy"),
];

const CARGO: [(&str, &str); 7] = [
    ("bevy", "bevy"),
    ("macroquad", "macroquad"),
    ("wgpu", "wgpu"),
    ("tauri", "tauri"),
    ("leptos", "leptos"),
    ("axum", "axum"),
    ("tokio", "tokio"),
];

pub fn detect_stack(root: &str, entries: &[String]) -> Vec<String> {
    let has = |name: &str| entries.iter().any(|e| e == name);
    let mut found: Vec<String> = Vec::new();
    let mut add = |label: &str| {
        if !found.iter().any(|f| f == label) {
            found.push(label.to_string());
        }
    };

    // Engines and tools first: they decide the most.
    if has("project.godot") {
        add("godot");
    }
    if has("ProjectSettings") && has("Assets") {
        add("unity");
    }
    if entries.iter().any(|e| e.ends_with(".uproject")) {
        add("unreal");
    }
    if has("blender_manifest.toml") || uses_bpy(root, entries) {
        add("blender");
    }
    if has("package.json") {
        let pkg: Option<Value> = serde_json::from_str(&read_text(&join(&[root, "package.json"]), READ_MAX)).ok();
        let deps = |key: &str| pkg.as_ref().and_then(|p| p.get(key)).and_then(Value::as_object).cloned();
        let (dependencies, dev) = (deps("dependencies"), deps("devDependencies"));
        let listed = |dep: &str| dependencies.iter().chain(dev.iter()).any(|d| d.contains_key(dep));
        for (dep, label) in NPM {
            if listed(dep) {
                add(label);
            }
        }
    }
    if has("Cargo.toml") {
        let cargo = read_text(&join(&[root, "Cargo.toml"]), READ_MAX);
        for (dep, label) in CARGO {
            if js::re(&format!(r"(?mR)^\s*{dep}\s*=")).is_match(&cargo) {
                add(label);
            }
        }
        add("rust");
    }
    if has("pyproject.toml") || has("requirements.txt") || has("setup.py") {
        let text = read_text(&join(&[root, "pyproject.toml"]), READ_MAX)
            + &read_text(&join(&[root, "requirements.txt"]), READ_MAX);
        for (dep, label) in PYTHON {
            if js::re(&format!(r#"(?mR)(^|["'\s]){dep}([<>=~!\[\s"',]|$)"#)).is_match(&text) {
                add(label);
            }
        }
        add("python");
    }
    if has("go.mod") {
        add("go");
    }
    if has("Package.swift") {
        add("swiftpm");
    }
    let xcode = entries.iter().any(|e| e.ends_with(".xcodeproj") || e.ends_with(".xcworkspace"));
    if xcode {
        add("xcode");
    }
    if has("Package.swift") || xcode {
        add("swift");
    }
    if has("pubspec.yaml") {
        add("flutter");
    }
    if has("build.gradle") || has("build.gradle.kts") || has("settings.gradle.kts") {
        add("gradle");
    }
    if has("CMakeLists.txt") {
        add("cmake");
    }
    if has("Gemfile") {
        add("ruby");
    }
    if has("composer.json") {
        add("php");
    }
    if has("deno.json") || has("deno.jsonc") {
        add("deno");
    }
    if has("bun.lock") || has("bun.lockb") {
        add("bun");
    }
    if has("package.json") && !found.iter().any(|f| f == "typescript") {
        found.push("javascript".into());
    }
    found
}

/// Blender add-ons and scripts import bpy; look only at top-level .py files to stay fast.
fn uses_bpy(root: &str, entries: &[String]) -> bool {
    for script in entries.iter().filter(|e| e.ends_with(".py")).take(12) {
        if js::re(r"(?mR)^\s*(import bpy|from bpy\b)").is_match(&read_text(&join(&[root, script]), 8000)) {
            return true;
        }
    }
    entries.iter().any(|e| e.ends_with(".blend"))
}

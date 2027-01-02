// Lightweight check for the shared Monaco language map.
// Run: bun scripts/check-monaco-language.ts
import { EXTRA_MONACO_LANGUAGES, languageForPath } from "../src/components/monacoLanguage";
// Monaco's own Monarch compiler (pure JS, no DOM): proves the extra
// tokenizers compile instead of failing silently in the browser.
// @ts-expect-error untyped monaco internal
import { compile } from "../node_modules/monaco-editor/esm/vs/editor/standalone/common/monarch/monarchCompile.js";

const cases: Record<string, string> = {
  "src/main.ml": "fsharp",
  "src/main.mli": "fsharp",
  "a/b.c": "c",
  "a/b.h": "c",
  "a/b.cpp": "cpp",
  "a/b.hpp": "cpp",
  "Cargo.toml": "toml",
  "config.toml": "toml",
  "query.sql": "sql",
  "index.php": "php",
  "app.rb": "ruby",
  "App.swift": "swift",
  "Main.kt": "kotlin",
  "Main.scala": "scala",
  "init.lua": "lua",
  "script.pl": "perl",
  "plot.r": "r",
  "sim.jl": "julia",
  "lib.ex": "elixir",
  "core.clj": "clojure",
  "App.vue": "html",
  "App.svelte": "html",
  "styles.scss": "scss",
  "styles.less": "less",
  "Dockerfile": "dockerfile",
  "Dockerfile.dev": "dockerfile",
  "api.dockerfile": "dockerfile",
  "Makefile": "makefile",
  "GNUmakefile": "makefile",
  "CMakeLists.txt": "cmake",
  "build.cmake": "cmake",
  "app.ini": "ini",
  ".env": "ini",
  ".env.local": "ini",
  "change.diff": "diff",
  "change.patch": "diff",
  "Main.hs": "haskell",
  "server.erl": "erlang",
  "main.ts": "typescript",
  "main.tsx": "typescript",
  "main.mjs": "javascript",
  "data.json": "json",
  "README.md": "markdown",
  "run.sh": "shell",
  "run.zsh": "shell",
  "main.py": "python",
  "main.rs": "rust",
  "main.go": "go",
  "Main.java": "java",
  "doc.xml": "xml",
  "conf.yaml": "yaml",
  "notes.txt": "plaintext",
  "archive.tar.gz": "plaintext",
  "LICENSE": "plaintext",
  "C:\\work\\src\\main.ml": "fsharp"
};

let failures = 0;
for (const [path, expected] of Object.entries(cases)) {
  const actual = languageForPath(path);
  if (actual !== expected) {
    failures += 1;
    console.error(`FAIL ${path}: expected ${expected}, got ${actual}`);
  }
}
if (failures > 0) {
  console.error(`monaco language check: ${failures} failure(s)`);
  process.exit(1);
}
for (const [id, monarch] of Object.entries(EXTRA_MONACO_LANGUAGES)) {
  compile(id, monarch);
}
console.log(
  `monaco language check ok (${Object.keys(cases).length} cases, ` +
    `${Object.keys(EXTRA_MONACO_LANGUAGES).length} extra Monarch languages compile)`
);

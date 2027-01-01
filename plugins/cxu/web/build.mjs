// Reproducible single-file build for the copied cxu web front-end.
//
// Source layout (copied verbatim from codex-react-ui apps/web, user is the
// cxu author and ordered the direct copy; see README-COPY.md):
//   src/            <- apps/web/src
//   shared/         <- packages/shared/src        (@codex-ui/shared)
//   sdk-frontend/   <- sdk-frontend/              (@cxu/sdk-frontend)
//   frontends/      <- frontends/ (minus relay-config, not imported by web)
//   public/         <- apps/web/public (icons / vendor-logos inlined below)
//   index.html, package.json, tsconfig.json, scripts/ <- apps/web
//
// Output: assets/index.html — one self-contained file, JS+CSS inlined, no
// external requests. Everything the original served as separate assets is
// inlined instead of code-split, because the ococ backend serves only this
// file:
//   - dynamic imports (Monaco, three, xterm, SettingsDrawer, ...) are
//     bundled into the main script (esbuild without splitting);
//   - the five Monaco workers (editor/ts/css/html/json) are bundled and
//     embedded as strings; monacoSetup.ts is rewritten at build time (the
//     copied source stays verbatim) to start them from Blob URLs;
//   - /icons/* references found in the bundle and every
//     /vendor-logos/*.svg become data: URIs (VendorLogo.tsx rewritten at
//     build time to look slugs up in the embedded map);
//   - the Google Fonts link is replaced by the same families vendored in
//     public/fonts/ (JetBrains Mono / Manrope / Plus Jakarta Sans variable
//     woff2 subsets, OFL; inlined as data: URIs below), manifest /
//     apple-touch-icon links are dropped, the PWA
//     install-prompt listener is inlined, the favicon/preload icon become
//     data: URIs.
// Known same-origin runtime references that remain by design: /api/*,
// /ws and the PWA service worker registration (/sw.js, fails soft where
// the backend does not serve it).
//
// Usage: bun install (or npm install) && node build.mjs
import { build } from "esbuild";
import { createHash } from "node:crypto";
import { existsSync, mkdirSync, readFileSync, readdirSync, statSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";

const webRoot = dirname(fileURLToPath(import.meta.url));
const read = (rel) => readFileSync(join(webRoot, rel), "utf8");

// --- import aliasing -------------------------------------------------------
// @codex-ui/shared and @cxu/sdk-frontend map to the copied trees. The
// relative escapes into frontends/ + sdk-frontend/ in src/ (55 import
// lines in 19 files, which pointed at the cxu repo root) were mechanically
// rewritten to the correct relative paths in this layout so tsc passes;
// the resolver below also maps any such specifier to the copies here.
function resolveFile(base) {
  const stem = base.endsWith(".js") ? base.slice(0, -3) : base;
  for (const cand of [base, stem + ".ts", stem + ".tsx", stem + ".js", stem + ".json", join(stem, "index.ts"), join(stem, "index.tsx")]) {
    if (existsSync(cand) && statSync(cand).isFile()) return cand;
  }
  return null;
}

const aliasPlugin = {
  name: "cxu-copy-alias",
  setup(b) {
    b.onResolve({ filter: /^@codex-ui\/shared$/ }, () => ({ path: join(webRoot, "shared/index.ts") }));
    b.onResolve({ filter: /^@cxu\/sdk-frontend(\/(feature|web))?$/ }, (args) => ({
      path: join(webRoot, "sdk-frontend/src", args.path.endsWith("/feature") ? "feature.ts" : args.path.endsWith("/web") ? "web.ts" : "index.ts"),
    }));
    b.onResolve({ filter: /(^|\/)(frontends|sdk-frontend)\// }, (args) => {
      if (!args.path.startsWith(".")) return undefined;
      const m = args.path.match(/((?:frontends|sdk-frontend)\/.*)$/);
      if (!m) return undefined;
      const resolved = resolveFile(join(webRoot, m[1]));
      return resolved ? { path: resolved } : undefined;
    });
    // Build-time rewrites for single-file serving (copied sources untouched).
    b.onLoad({ filter: /src\/components\/monacoSetup\.ts$/ }, (args) => {
      let src = readFileSync(args.path, "utf8");
      const before = src;
      src = src
        .replace('const editorWorkerUrl = "/assets/editor.worker.js";', 'const editorWorkerKey = "editor";')
        .replace(/const languageWorkerUrls: Record<string, string> = \{[^}]*\};/,
          'const languageWorkerKeys: Record<string, string> = { typescript: "ts", javascript: "ts", css: "css", scss: "css", less: "css", html: "html", handlebars: "html", razor: "html", json: "json" };')
        .replace('return new Worker(languageWorkerUrls[label] ?? editorWorkerUrl, { type: "module" });',
          'const source = (globalThis as any).__CXU_MONACO_WORKERS__?.[languageWorkerKeys[label] ?? editorWorkerKey] ?? "";\n      return new Worker(URL.createObjectURL(new Blob([source], { type: "text/javascript" })));');
      if (src === before || src.includes("/assets/") && src.includes(".worker.js")) {
        throw new Error("monacoSetup.ts rewrite did not apply; upstream shape changed");
      }
      return { contents: src, loader: "ts" };
    });
    b.onLoad({ filter: /src\/components\/VendorLogo\.tsx$/ }, (args) => {
      let src = readFileSync(args.path, "utf8");
      const before = src;
      src = src.replace("src={`/vendor-logos/${slug}.svg`}",
        "src={(globalThis as any).__CXU_VENDOR_LOGOS__?.[slug] ?? `/vendor-logos/${slug}.svg`}");
      if (src === before) throw new Error("VendorLogo.tsx rewrite did not apply; upstream shape changed");
      return { contents: src, loader: "tsx" };
    });
  },
};

const common = {
  bundle: true,
  minify: true,
  platform: "browser",
  target: "es2022",
  format: "iife",
  // Copied sources use the automatic JSX runtime (tsconfig jsx: react-jsx)
  // and most .tsx files do not import React. esbuild defaults to the
  // classic transform, which emits bare React.createElement and crashes
  // at boot with "React is not defined" (0.1.233).
  jsx: "automatic",
  write: false,
  outdir: join(webRoot, "dist"),
  charset: "utf8",
  legalComments: "none",
  sourcemap: false,
  define: { "process.env.NODE_ENV": '"production"' },
  loader: {
    ".eot": "dataurl", ".gif": "dataurl", ".jpg": "dataurl", ".jpeg": "dataurl",
    ".png": "dataurl", ".svg": "dataurl", ".ttf": "dataurl", ".webp": "dataurl",
    ".woff": "dataurl", ".woff2": "dataurl",
  },
  plugins: [aliasPlugin],
  logLevel: "warning",
};

const stripSourceMapMarkers = (code) =>
  code.replace(/\/\*[#@]\s*sourceMappingURL\s*=[^*]*\*\//g, "").replace(/\/\/[#@]\s*sourceMappingURL\s*=.*$/gm, "");

// --- Monaco workers ---------------------------------------------------------
const workerEntries = [
  ["editor", "src/editor.worker.ts"],
  ["ts", "src/ts.worker.ts"],
  ["css", "src/css.worker.ts"],
  ["html", "src/html.worker.ts"],
  ["json", "src/json.worker.ts"],
];
const workers = {};
for (const [key, entry] of workerEntries) {
  const result = await build({ ...common, entryPoints: [join(webRoot, entry)] });
  workers[key] = stripSourceMapMarkers(result.outputFiles[0].text);
  console.log(`worker ${key}: ${workers[key].length} B`);
}

// --- main bundle ------------------------------------------------------------
const main = await build({ ...common, entryPoints: [join(webRoot, "src/main.tsx")] });
let js = "", css = "";
for (const f of main.outputFiles) {
  if (f.path.endsWith(".css")) css = f.text;
  else js = stripSourceMapMarkers(f.text);
}
if (!js) throw new Error("esbuild produced no JS bundle");
console.log(`main js: ${js.length} B, css: ${css.length} B`);

// --- inline /icons/* references ---------------------------------------------
const dataUri = (rel) => {
  const buf = readFileSync(join(webRoot, "public", rel));
  if (rel.endsWith(".svg")) return "data:image/svg+xml," + encodeURIComponent(buf.toString("utf8"));
  if (rel.endsWith(".png")) return "data:image/png;base64," + buf.toString("base64");
  throw new Error(`no data-uri rule for ${rel}`);
};
const iconRefs = [...new Set([...js.matchAll(/\/icons\/[A-Za-z0-9._-]+/g)].map((m) => m[0]))].sort();
let iconsInlined = 0;
for (const ref of iconRefs) {
  const rel = ref.slice(1);
  if (!existsSync(join(webRoot, "public", rel))) {
    console.warn(`icon reference not in public/, left as-is: ${ref}`);
    continue;
  }
  js = js.split(ref).join(dataUri(rel));
  iconsInlined++;
}
console.log(`icons inlined: ${iconsInlined}/${iconRefs.length}`);

const vendorLogos = {};
for (const name of readdirSync(join(webRoot, "public/vendor-logos")).sort()) {
  if (name.endsWith(".svg")) vendorLogos[name.slice(0, -4)] = dataUri(join("vendor-logos", name));
}
console.log(`vendor logos inlined: ${Object.keys(vendorLogos).length}`);

// --- inline original web fonts ----------------------------------------------
// index.html loads JetBrains Mono / Manrope / Plus Jakarta Sans from Google
// Fonts; the single file must not fetch them, so public/fonts/fonts.css
// carries the identical @font-face rules (subsets, weights, unicode-ranges)
// pointing at vendored woff2 files, inlined here as data: URIs.
let fontCss = read("public/fonts/fonts.css");
let fontsInlined = 0;
fontCss = fontCss.replace(/url\(\/fonts\/([A-Za-z0-9._-]+)\)/g, (_m, name) => {
  const buf = readFileSync(join(webRoot, "public/fonts", name));
  fontsInlined++;
  return `url(data:font/woff2;base64,${buf.toString("base64")})`;
});
if (!fontsInlined || fontCss.includes("/fonts/")) {
  throw new Error(`font inlining failed: ${fontsInlined} faces`);
}
console.log(`fonts inlined: ${fontsInlined} faces, css ${fontCss.length} B`);

// --- assemble index.html ------------------------------------------------------
const buildId = createHash("sha256").update(js).update(css).digest("hex").slice(0, 12);
const globals =
  `window.__CXU_MONACO_WORKERS__=${JSON.stringify(workers)};` +
  `window.__CXU_VENDOR_LOGOS__=${JSON.stringify(vendorLogos)};`;
const escapeScript = (code) => code.replace(/<\/script>/gi, "<\\/script>");

let html = read("index.html");
const mustReplace = (pattern, replacement, label) => {
  const next = html.replace(pattern, replacement);
  if (next === html) throw new Error(`index.html transform did not apply: ${label}`);
  html = next;
};
mustReplace(/\s*<link rel="manifest"[^>]*>/, "", "manifest");
mustReplace(/\s*<link rel="apple-touch-icon"[^>]*>/, "", "apple-touch-icon");
mustReplace(/<link rel="icon" href="\/icons\/icon\.svg"[^>]*>/,
  () => `<link rel="icon" href="${dataUri("icons/icon.svg")}" type="image/svg+xml" />`, "favicon");
mustReplace(/\s*<link rel="preconnect" href="https:\/\/fonts\.googleapis\.com">/, "", "fonts preconnect");
mustReplace(/\s*<link rel="preconnect" href="https:\/\/fonts\.gstatic\.com" crossorigin>/, "", "fonts preconnect 2");
mustReplace(/\s*<link href="https:\/\/fonts\.googleapis\.com[^>]*>/, "", "google fonts");
mustReplace(/<script src="\/install-prompt-listener\.js" defer><\/script>/,
  () => `<script>${escapeScript(read("public/install-prompt-listener.js"))}</script>`, "install-prompt");
mustReplace(/<img class="app-preload__icon" src="\/icons\/icon\.svg" alt="" \/>/,
  () => `<img class="app-preload__icon" src="${dataUri("icons/icon.svg")}" alt="" />`, "preload icon");
mustReplace(/\s*<script type="module" src="\/src\/main\.tsx"><\/script>\s*/, "\n", "entry script");
mustReplace("</head>",
  () => `    <meta name="codex-react-ui-build" content="${buildId}" />\n    <style>${fontCss}</style>\n    <style>${css}</style>\n  </head>`, "css inline");
mustReplace("</body>",
  () => `    <script>${escapeScript(globals)}</script>\n    <script>${escapeScript(js)}</script>\n  </body>`, "js inline");

// No external (or same-origin file) subresource references may remain in
// markup: every src=/href= must be a data: URI or an in-page anchor.
const markup = html.slice(0, html.indexOf("<script>window.__CXU_MONACO_WORKERS__"));
const badRefs = [...markup.matchAll(/\b(?:src|href)="([^"]*)"/g)]
  .map((m) => m[1])
  .filter((v) => !v.startsWith("data:") && !v.startsWith("#"));
if (badRefs.length) throw new Error(`external subresource references remain: ${badRefs.slice(0, 10).join(", ")}`);

const out = join(webRoot, "assets/index.html");
mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, html);
const bytes = (s) => Buffer.byteLength(s, "utf8");
console.log(
  `assets/index.html ${bytes(html)} B, gzip ${gzipSync(html).length} B ` +
  `(js ${bytes(js)} B, css ${bytes(css)} B, workers ${Object.values(workers).reduce((n, s) => n + bytes(s), 0)} B, build ${buildId})`
);

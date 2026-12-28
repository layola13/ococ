// Reproducible front-end build: React source -> single-file
// assets/index.html (JS+CSS inlined, zero external requests).
// Build-time only; the plugin package ships the precompiled
// asset and runs with no Bun/Node.
import { build } from "esbuild";
import { readFileSync, writeFileSync, mkdirSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { gzipSync } from "node:zlib";

const here = dirname(fileURLToPath(import.meta.url));
const result = await build({
  entryPoints: [join(here, "src/main.jsx")],
  bundle: true,
  minify: true,
  format: "iife",
  target: ["es2020"],
  jsx: "automatic",
  charset: "utf8",
  define: { "process.env.NODE_ENV": '"production"' },
  write: false,
  outdir: join(here, "dist"),
  logLevel: "info",
});
let js = "", css = "";
for (const f of result.outputFiles) {
  if (f.path.endsWith(".css")) css = f.text;
  else js = f.text;
}
if (!js) throw new Error("esbuild produced no JS bundle");
const template = readFileSync(join(here, "index.template.html"), "utf8");
const html = template
  .replace("/*__CXU_WEB_CSS__*/", () => css)
  .replace("/*__CXU_WEB_JS__*/", () => js.replace(/<\/script>/g, "<\\/script>"));
const out = join(here, "..", "assets", "index.html");
mkdirSync(dirname(out), { recursive: true });
writeFileSync(out, html);
console.log(`assets/index.html ${html.length} B, gzip ${gzipSync(html).length} B (js ${js.length} B, css ${css.length} B)`);

# cxu web front-end copy (stage 1)

Direct copy of the cxu (codex-react-ui) web front-end into the ococ cxu
plugin, ordered by the user (cxu author) on 2026-12-30. This stage only
copies the front-end and builds the single-file asset; adapting it to the
ococ backend (`/cxu-web/api/*` etc.) is a later stage. The front-end still
speaks the original cxu `/api/*` + `/ws` contract.

## Layout (source -> here)

| cxu repo | here |
| --- | --- |
| `apps/web/src` | `src/` |
| `apps/web/index.html`, `package.json`, `tsconfig.json`, `scripts/` | same names |
| `packages/shared/src` | `shared/` (`@codex-ui/shared`) |
| `sdk-frontend/` | `sdk-frontend/` (`@cxu/sdk-frontend`) |
| `frontends/*` (except `relay-config`, not imported by web) | `frontends/` |
| `apps/web/public` | `public/` (icons/vendor-logos inlined at build) |

`sdk-frontend/`, `frontends/` and `public/` were not in the original copy
list but `src/` imports them (plugin catalog, jev, free-mode, vmtool,
enhance, muse waterfall helpers; `/icons/*`, `/vendor-logos/*`), so they
are copied too — without them the front-end does not build.

Adjustments, everything else verbatim:

- 55 import lines in 19 files under `src/` that escaped to the cxu repo
  root (`../../../../../frontends/...`, `../../../../sdk-frontend/...`)
  rewritten to the correct relative paths in this layout.
- `package.json`: name/scripts adapted, `@codex-ui/shared` file dependency
  dropped (alias instead), `esbuild` added as devDependency. Dependency
  versions are the original ranges; `bun.lock` pins what was installed.
- `tsconfig.json`: standalone (base config inlined), `paths` for
  `@codex-ui/shared` / `@cxu/sdk-frontend*`, bun types dropped.
  `tsc -p tsconfig.json --noEmit` passes.
- `scripts/` is the original Bun/esbuild multi-file build + preview,
  kept for reference; the single-file build is `build.mjs`.

## Build

```sh
bun install        # or npm install; node_modules/ is gitignored
node build.mjs     # -> assets/index.html (single file, no external refs)
```

`build.mjs` inlines JS+CSS, bundles dynamic imports (Monaco, three,
xterm, SettingsDrawer) into the main script instead of code-splitting,
embeds the five Monaco workers as strings started from Blob URLs
(`monacoSetup.ts` rewritten at build time only), turns `/icons/*` and
`/vendor-logos/*.svg` into data: URIs, inlines the PWA install-prompt
listener, replaces the Google Fonts link with the same families vendored
in `public/fonts/` (JetBrains Mono / Manrope / Plus Jakarta Sans variable
woff2 subsets, OFL 1.1, inlined as data: URIs), and drops manifest /
apple-touch-icon. See the header comment in `build.mjs`.

Sizes at copy time: `assets/index.html` 20,360,273 B (gzip ~5.20 MB),
of which main JS ~10.2 MB (icons inlined), CSS ~0.37 MB and the Monaco
worker strings ~9.3 MB (ts ~6.9 / css ~1.1 / html ~0.7 / json ~0.4 /
editor ~0.3 MB), plus vendor logos/markup. Nothing was code-split or dropped
for size; the worker sources are strings, parsed only when Monaco opens.

## Residuals / next stage

- Runtime contract is still cxu's: `/api/*`, `/ws`, PWA `/sw.js`
  registration (fails soft where unserved), provider icon paths beyond
  the 17 bundle-referenced `/icons/*` (backend data may name others in
  `public/icons/`; only referenced ones are inlined).
- Fonts embedded (2027-01-01, user: cxu-web font differed from the
  original): the Google Fonts families are vendored under `public/fonts/`
  and inlined; CJK still falls back to the system stack, as in the
  original (these families have no CJK subset).
- No backend wiring, no packaging change: `plugins/cxu-web/` (previous
  hand-written front-end) is untouched by this stage.

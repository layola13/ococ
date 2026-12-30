ococ 0.1.233 (linux-x64, GitHub Actions built)

- cxu-web front-end is now the copied cxu web UI itself
  (stage 1): codex-react-ui apps/web copied verbatim into
  plugins/cxu/web (src, shared, sdk-frontend, frontends,
  public), built by web/build.mjs (esbuild) into a single
  self-contained web/assets/index.html (~20 MB, JS/CSS
  inlined, monaco/three/xterm bundled, workers and icons
  embedded, no external refs). The cxu plugin package ships
  web/assets/index.html and packaging fails if it is missing.
- cxu-web backend adapter (stage 2): serve prefers the cxu
  plugin asset (fallback: previous cxu-web asset); HTTP boot
  chain (/api/session, engine/start, providers with keys
  stripped, preferences, workspace/roots, settings stubs,
  system metrics/version, thread-runtime) and WS /cxu-web/ws
  RPC (config/model/thread/turn mapped onto ococ handlers
  in-process, bus events translated to turn/item/tokenUsage
  notifications). Root paths are taken over only when
  cxu-web is enabled and a cxu credential is present; native
  behavior otherwise. Panel stubs return empty shapes, listed
  in docs/CXU-WEB.md section 10 (no fake data). Browser
  real-device retest pending.
- Sidebar Token usage detail: totals plus per-model rows,
  accordion fold persisted.
- Includes serve query-decode parity since 0.1.232
  (model.list types bracket array/object, session.list
  bracket scalar).

Lite16/lite10 bumped to 0.1.233 (version only; lite content is the
0.1.214 sync).

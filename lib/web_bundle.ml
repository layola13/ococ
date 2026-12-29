(* Embedded web UI bundle, generated from web/ by
   release/embed_web.ml — do not edit by hand. Regenerate with:
     ocaml release/embed_web.ml
   Dependency-free HTML/CSS/JS (see web/README.md): the whole
   bundle is tens of kilobytes, served same-origin by
   Http_server.web_ui_response; nothing is downloaded at
   runtime. An explicit OPENCODE_WEB_DIR bundle wins over
   these bytes. *)

let total_bytes = 84633

let files : (string * string) list =
  [
    ("assets/app.css", {webbundle|:root{
  --bg:#0b0d10;--panel:#11141a;--panel2:#171b23;--border:#242a35;
  --text:#e6e9ef;--muted:#8b94a5;--accent:#f59e0b;--accent2:#38bdf8;
  --user:#1d2735;--danger:#f87171;--ok:#34d399;
  --mono:ui-monospace,SFMono-Regular,Menlo,Consolas,monospace;
  --sans:system-ui,-apple-system,"Segoe UI",Roboto,"Noto Sans",sans-serif;
}
*{box-sizing:border-box}
html,body,#root{height:100%}
body{margin:0;background:var(--bg);color:var(--text);font-family:var(--sans);font-size:14px}
button{font:inherit;color:inherit;background:var(--panel2);border:1px solid var(--border);
  border-radius:8px;padding:6px 12px;cursor:pointer}
button:hover{border-color:var(--muted)}
button:disabled{opacity:.45;cursor:default}
button.primary{background:var(--accent);border-color:var(--accent);color:#111;font-weight:600}
select,input[type=text],textarea{background:var(--panel2);color:var(--text);
  border:1px solid var(--border);border-radius:8px;padding:6px 8px;font:inherit}
a{color:var(--accent2)}
/* preload splash (shell paints before app.js runs) */
.preload{min-height:100vh;display:grid;place-items:center}
.preload-panel{display:grid;justify-items:center;gap:12px;padding:24px}
.preload-icon{width:44px;height:44px}
.preload-title{margin:0;font-size:20px;font-weight:700}
.preload-status{margin:0;color:var(--muted)}
.preload-bar{width:min(220px,58vw);height:4px;border-radius:999px;background:var(--panel2);overflow:hidden}
.preload-bar span{display:block;height:100%;width:42%;border-radius:inherit;background:var(--accent);
  animation:preload-slide 1.25s ease-in-out infinite}
@keyframes preload-slide{0%{transform:translateX(-115%)}50%{transform:translateX(70%)}100%{transform:translateX(255%)}}
/* layout */
.layout{display:grid;grid-template-columns:280px 1fr;height:100vh}
.sidebar{background:var(--panel);border-right:1px solid var(--border);
  display:flex;flex-direction:column;min-height:0}
.sidebar-head{padding:14px;border-bottom:1px solid var(--border);display:grid;gap:10px}
.brand{display:flex;align-items:center;gap:9px;font-weight:700;font-size:16px}
.brand img{width:24px;height:24px}
.brand .version{color:var(--muted);font-weight:400;font-size:12px}
.status{display:flex;align-items:center;gap:7px;color:var(--muted);font-size:12px}
.dot{width:8px;height:8px;border-radius:50%;background:var(--danger);flex:none}
.dot.on{background:var(--ok)}
.session-list{overflow-y:auto;padding:8px;flex:1;min-height:0}
.session-item{display:flex;gap:6px;align-items:center;width:100%;text-align:left;
  background:transparent;border:1px solid transparent;border-radius:9px;padding:8px 9px;margin-bottom:2px}
.session-item:hover{background:var(--panel2)}
.session-item.active{background:var(--panel2);border-color:var(--border)}
.session-item .title{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.session-item .when{color:var(--muted);font-size:11px;flex:none}
.session-item .del{flex:none;padding:2px 7px;border:none;background:transparent;color:var(--muted)}
.session-item .del:hover{color:var(--danger)}
.empty{color:var(--muted);padding:16px 10px;text-align:center}
.main{display:flex;flex-direction:column;min-width:0;min-height:0}
.topbar{display:flex;align-items:center;gap:10px;padding:10px 16px;
  border-bottom:1px solid var(--border);background:var(--panel);flex-wrap:wrap}
.topbar .session-title{font-weight:600;flex:1;min-width:120px;overflow:hidden;
  text-overflow:ellipsis;white-space:nowrap}
.topbar .meta{color:var(--muted);font-size:12px;font-family:var(--mono)}
.messages{flex:1;overflow-y:auto;padding:20px 16px;min-height:0}
.messages-inner{max-width:860px;margin:0 auto;display:grid;gap:14px}
.msg{border:1px solid var(--border);border-radius:12px;padding:12px 14px;background:var(--panel)}
.msg.user{background:var(--user)}
.msg .role{font-size:11px;text-transform:uppercase;letter-spacing:.08em;color:var(--muted);
  margin-bottom:7px;display:flex;gap:8px;align-items:center}
.msg .role .copy{margin-left:auto;padding:1px 8px;font-size:11px}
.msg .body{white-space:pre-wrap;word-break:break-word;line-height:1.55}
.msg .body code{font-family:var(--mono);font-size:.92em;background:var(--panel2);
  padding:1px 5px;border-radius:5px}
.msg .body pre{background:#0d1015;border:1px solid var(--border);border-radius:9px;
  padding:10px 12px;overflow-x:auto;white-space:pre}
.msg .body pre code{background:none;padding:0}
.part{margin-top:9px;border:1px solid var(--border);border-radius:9px;background:var(--panel2)}
.part summary{cursor:pointer;padding:7px 11px;color:var(--muted);font-family:var(--mono);font-size:12px}
.part .part-body{padding:0 11px 10px;white-space:pre-wrap;word-break:break-word;
  font-family:var(--mono);font-size:12px;line-height:1.5;max-height:320px;overflow:auto}
.part.reasoning{border-style:dashed}
.banner{max-width:860px;margin:0 auto 12px;border:1px solid var(--accent);border-radius:12px;
  padding:12px 14px;background:#221a0c;display:grid;gap:9px}
.banner .actions{display:flex;gap:8px;flex-wrap:wrap}
.banner code{font-family:var(--mono);font-size:12px;word-break:break-all}
.banner .diff-file{display:grid;gap:6px}
.banner .diff-head{display:flex;gap:8px;align-items:baseline;flex-wrap:wrap;
  font-family:var(--mono);font-size:12px}
.banner .diff{margin:0;background:#0d1015;border:1px solid var(--border);
  border-radius:9px;padding:8px 10px;overflow:auto;max-height:320px;
  font-family:var(--mono);font-size:12px;line-height:1.5}
.banner .diff-line{display:block;white-space:pre}
.banner .diff-add{color:var(--ok)}
.banner .diff-del{color:var(--danger)}
.banner .diff-hunk{color:var(--accent2)}
.error-banner{border-color:var(--danger);background:#251114}
.banner fieldset{border:1px solid var(--border);border-radius:9px;display:grid;gap:7px;padding:10px 12px}
.banner legend{padding:0 4px}
.banner .choice{display:flex;gap:8px;align-items:baseline;cursor:pointer}
.composer{border-top:1px solid var(--border);background:var(--panel);padding:12px 16px}
.composer-inner{max-width:860px;margin:0 auto;display:grid;gap:9px}
.composer textarea{width:100%;min-height:56px;max-height:200px;resize:vertical;line-height:1.5}
.composer-row{display:flex;gap:8px;align-items:center;flex-wrap:wrap}
.composer-row select{max-width:300px}
.composer-row .spacer{flex:1}
.hint{color:var(--muted);font-size:12px}
@media (max-width:760px){
  .layout{grid-template-columns:1fr}
  .sidebar{display:none}
  .sidebar.open{display:flex;position:fixed;inset:0 auto 0 0;width:280px;z-index:20}
}
/* light scheme: explicit toggle wins, system preference otherwise */
@media (prefers-color-scheme:light){
  :root:not([data-theme=dark]){
    --bg:#fafafa;--panel:#fff;--panel2:#f1f3f6;--border:#dde2ea;
    --text:#171b23;--muted:#5b6577;--user:#e8effc;--danger:#c62f3b;--ok:#0a7d55;
  }
}
:root[data-theme=light]{
  --bg:#fafafa;--panel:#fff;--panel2:#f1f3f6;--border:#dde2ea;
  --text:#171b23;--muted:#5b6577;--user:#e8effc;--danger:#c62f3b;--ok:#0a7d55;
}
.msg .body pre,.banner .diff{background:var(--panel2)}
.banner{background:var(--panel2)}
.error-banner{background:var(--panel2)}
/* side panel: files / diff / terminal / settings */
.panel{width:440px;max-width:92vw;border-left:1px solid var(--border);
  background:var(--panel);display:flex;flex-direction:column;min-height:0}
.panel[hidden]{display:none}
.panel-head{display:flex;align-items:center;gap:8px;padding:10px 14px;
  border-bottom:1px solid var(--border);font-weight:600}
.panel-head .spacer{flex:1}
.panel-body{flex:1;overflow:auto;padding:12px 14px;min-height:0;display:grid;
  align-content:start;gap:10px}
.panel-body pre.file-view{margin:0;white-space:pre;overflow:auto;
  font-family:var(--mono);font-size:12px;line-height:1.5}
.file-row{display:flex;gap:8px;align-items:center;width:100%;text-align:left;
  background:transparent;border:1px solid transparent;border-radius:8px;padding:6px 8px}
.file-row:hover{background:var(--panel2)}
.file-row .kind{color:var(--muted);font-size:11px;flex:none;width:34px}
.file-row .path{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;
  white-space:nowrap;font-family:var(--mono);font-size:12px}
.crumbs{display:flex;gap:6px;align-items:center;flex-wrap:wrap;
  font-family:var(--mono);font-size:12px;color:var(--muted)}
.diff-file{display:grid;gap:6px}
.diff-head{display:flex;gap:8px;align-items:baseline;flex-wrap:wrap;
  font-family:var(--mono);font-size:12px}
.diff{margin:0;background:var(--panel2);border:1px solid var(--border);
  border-radius:9px;padding:8px 10px;overflow:auto;max-height:420px;
  font-family:var(--mono);font-size:12px;line-height:1.5}
.diff-line{display:block;white-space:pre}
.diff-add{color:var(--ok)} .diff-del{color:var(--danger)}
.diff-hunk{color:var(--accent2)}
.term{background:#0b0d10;color:#e6e9ef;border:1px solid var(--border);
  border-radius:9px;padding:10px;font-family:var(--mono);font-size:12px;
  line-height:1.45;white-space:pre-wrap;word-break:break-all;overflow:auto;
  min-height:300px;max-height:70vh;outline:none}
.term:focus{border-color:var(--accent)}
.settings-form{display:grid;gap:12px}
.settings-form label{display:grid;gap:5px;font-size:13px}
.settings-form input,.settings-form select{width:100%}
/* composer attachments + @mention completion */
.chips{display:flex;gap:7px;flex-wrap:wrap}
.chips:empty{display:none}
.chip{display:inline-flex;gap:6px;align-items:center;background:var(--panel2);
  border:1px solid var(--border);border-radius:999px;padding:3px 6px 3px 11px;
  font-size:12px;max-width:280px}
.chip .name{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.chip button{border:none;background:transparent;padding:0 5px;color:var(--muted)}
.chip img{width:22px;height:22px;object-fit:cover;border-radius:5px}
.mention-box{position:relative}
.mention-list{position:absolute;left:0;right:0;bottom:calc(100% + 6px);z-index:30;
  background:var(--panel);border:1px solid var(--border);border-radius:10px;
  overflow:hidden;box-shadow:0 10px 30px rgba(0,0,0,.35)}
.mention-list[hidden]{display:none}
.mention-item{display:flex;gap:8px;width:100%;text-align:left;border:none;
  background:transparent;border-radius:0;padding:8px 11px;
  font-family:var(--mono);font-size:12px}
.mention-item.active,.mention-item:hover{background:var(--panel2)}
.attachments{display:flex;gap:8px;flex-wrap:wrap;margin-top:8px}
.attachments img{max-width:220px;max-height:160px;border-radius:9px;
  border:1px solid var(--border)}
.msg .role button{padding:1px 8px;font-size:11px}
.msg .meta-line{color:var(--muted);font-size:12px;margin-top:8px}
@media (max-width:1100px){
  .panel{position:fixed;inset:0 0 0 auto;z-index:25}
}
|webbundle});
    ("assets/app.js", {webbundle|// OpenCode web UI — a dependency-free bundle served by `opencode serve`
// itself (embedded in the binary, or from a web/ directory beside it).
// No runtime downloads: every asset and API call is same-origin.
//
// Backend contract (opencode v2 serve API, the same flow external v2
// clients use):
//   POST /api/session                 create session {title, agent, model}
//   GET  /api/session                 list sessions
//   GET  /api/session/:id/message     authoritative history; the newest
//                                     page loads with ?order=desc&limit=200
//                                     and older pages follow cursor.next
//                                     (the cursor carries the order, so
//                                     next walks towards older messages)
//   POST /api/session/:id/model       switch model {model:{providerID,id}}
//   POST /api/session/:id/agent       switch agent {agent}
//   GET  /api/event                   SSE feed; subscribe BEFORE prompting
//   POST /api/session/:id/prompt      admit a prompt {text}; execution is
//                                     scheduled, progress arrives as
//                                     session.text.delta /
//                                     session.reasoning.delta /
//                                     session.tool.* /
//                                     session.message.content.updated and
//                                     the turn ends with
//                                     session.execution.succeeded|failed|
//                                     interrupted, after which the final
//                                     message is read back from
//                                     GET /api/session/:id/message.
//   POST /api/session/:id/interrupt   stop the running turn
//   POST /api/session/:id/compact     compact the session
//   POST /api/session/:id/permission/:requestID/reply  {decision}
//   POST /api/session/:id/form/:formID/reply           {answer}
//   GET  /api/model, /api/model/default, /api/agent, /api/info
//   prompt files: [{uri: data:…|file:…, name, mention?}] attachments
//     and @file mentions; model ref carries variant when picked
//   GET  /api/fs/list?path=, /api/fs/find?query=, /api/fs/read/<path>
//   GET  /api/session/:id/diff          turn diff (FileDiff.Info[])
//   PATCH /api/session/:id {title|archived}, POST …/fork {before?},
//   POST …/revert/stage {messageID}, DELETE …/revert,
//   POST …/revert/commit, GET /api/experimental/session/:id/export
//   POST /api/pty {size}, POST /api/pty/:id/connect-token
//     (x-opencode-ticket: 1), WS /api/pty/:id/connect?ticket=&cursor=
//     (text frames = output, \0{cursor} binary meta, input = raw keys),
//   PUT  /api/pty/:id {size:{cols,rows}}, DELETE /api/pty/:id
//   GET  /api/config (entry array), PATCH /api/experimental/config

const $ = (sel, root = document) => root.querySelector(sel);
const esc = (s) =>
  String(s ?? "").replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

const state = {
  sessions: [],
  sessionId: null,
  models: [],
  agents: [],
  // Loaded history for the open session, chronological. Older pages
  // prepend via historyCursor (cursor.next of the oldest loaded
  // page); hasOlder goes false on a short/empty page so scrolling
  // to the top never loops.
  messages: [],
  historySessionId: null,
  historyCursor: null,
  hasOlder: false,
  loadingOlder: false,
  running: false,
  sending: false,
  liveText: "",
  liveReasoning: "",
  liveTools: new Map(),
  connected: false,
  version: "",
  directory: "",
  // Composer attachments (data: URIs read locally) and @file
  // mentions picked from completion; both ride prompt files[].
  attachments: [],
  mentionedPaths: new Set(),
  mentionItems: [],
  mentionIndex: 0,
  panelMode: null,
  fileDir: "",
  term: null,
};

// --- auth: Basic "opencode:<password>" when the server requires it ---
// URL credentials (boot.js extractUrlAuth): #pair=<code> redeems via
// GET /auth/connect/<code>, #token= / ?auth_token= / ?password= are
// direct tokens. They are stripped from the URL before anything
// else runs, then persisted in the original storage shape
// (opencode-rune.signin / opencode-rune.session-token, JSON maps
// keyed by server origin) so this bundle and the original bundle
// share a sign-in on the same origin.
const SIGNIN_KEY = "opencode-rune.signin";
const SESSION_TOKEN_KEY = "opencode-rune.session-token";
function readTokenMap(storage, key) {
  try {
    const raw = storage.getItem(key);
    const parsed = raw ? JSON.parse(raw) : null;
    return parsed && typeof parsed === "object" ? parsed : {};
  } catch { return {}; }
}
function storedPassword() {
  const origin = location.origin;
  return readTokenMap(localStorage, SIGNIN_KEY)[origin]
    || readTokenMap(sessionStorage, SESSION_TOKEN_KEY)[origin]
    || sessionStorage.getItem("opencode-web-password")
    || null;
}
function storePassword(pw, persistent) {
  const storage = persistent ? localStorage : sessionStorage;
  const key = persistent ? SIGNIN_KEY : SESSION_TOKEN_KEY;
  const map = readTokenMap(storage, key);
  map[location.origin] = pw;
  try { storage.setItem(key, JSON.stringify(map)); } catch { /* private mode */ }
}
function decodeAuthToken(raw) {
  if (raw === null) return null;
  try {
    const norm = raw.trim().replace(/ /g, "+").replace(/-/g, "+").replace(/_/g, "/");
    const pad = norm.padEnd(norm.length + (4 - norm.length % 4) % 4, "=");
    const decoded = new TextDecoder("utf-8", { fatal: true })
      .decode(Uint8Array.from(atob(pad), (c) => c.charCodeAt(0)));
    const colon = decoded.indexOf(":");
    return colon >= 0 ? decoded.slice(colon + 1) : raw;
  } catch { return raw; }
}
function extractUrlAuth() {
  const params = new URLSearchParams(location.search);
  const body = location.hash.startsWith("#") ? location.hash.slice(1) : "";
  const hashParams = new URLSearchParams(body);
  const pairCode = hashParams.get("pair")?.trim() || null;
  const hashToken = hashParams.get("token")?.trim() || null;
  const queryPassword = params.get("password")?.trim() || null;
  const queryAuthToken = decodeAuthToken(params.get("auth_token"))?.trim() || null;
  if (hashParams.has("pair") || hashParams.has("token")
      || params.has("password") || params.has("auth_token")) {
    params.delete("password");
    params.delete("auth_token");
    const kept = body.split("&").filter((part) => {
      if (!part) return false;
      const rawKey = part.includes("=") ? part.slice(0, part.indexOf("=")) : part;
      let k = rawKey;
      try { k = decodeURIComponent(rawKey.replace(/\+/g, " ")); } catch { /* keep raw */ }
      return k !== "pair" && k !== "token";
    });
    const qs = params.toString();
    try {
      history.replaceState(null, "",
        `${location.pathname}${qs ? `?${qs}` : ""}${kept.length ? `#${kept.join("&")}` : ""}`);
    } catch { /* sandboxed frame */ }
  }
  return { pairCode, directToken: hashToken ?? queryAuthToken ?? queryPassword };
}
const initialUrlAuth = extractUrlAuth();
async function redeemUrlAuth() {
  if (initialUrlAuth.directToken) {
    storePassword(initialUrlAuth.directToken, true);
    return;
  }
  const code = initialUrlAuth.pairCode;
  if (!code || !/^[A-Za-z0-9_-]+$/.test(code)) return;
  try {
    const res = await fetch(`/auth/connect/${encodeURIComponent(code)}`,
      { headers: { Accept: "application/json" } });
    if (!res.ok) return;
    const body = await res.json().catch(() => null);
    const token = body?.token || body?.data?.token;
    if (token) storePassword(token, true);
  } catch { /* pairing link expired or server unreachable */ }
}
function authToken() {
  const pw = storedPassword();
  return pw ? btoa("opencode:" + pw) : null;
}
async function api(path, options = {}) {
  // raw: return the whole {data, cursor} envelope instead of
  // unwrapping data (paginated endpoints need the cursor).
  const { raw = false, ...init } = options;
  const headers = { ...(init.headers || {}) };
  const token = authToken();
  if (token) headers.Authorization = "Basic " + token;
  if (init.body !== undefined) headers["Content-Type"] = "application/json";
  let res = await fetch(path, {
    ...init,
    headers,
    body: init.body !== undefined ? JSON.stringify(init.body) : undefined,
  });
  if (res.status === 401) {
    const pw = window.prompt("This OpenCode server requires a password:");
    if (pw) {
      storePassword(pw, false);
      return api(path, options);
    }
  }
  if (!res.ok) {
    let detail = res.statusText;
    try {
      const body = await res.json();
      detail = body?.error?.message || body?.message || JSON.stringify(body);
    } catch { /* keep statusText */ }
    throw new Error(`${init.method || "GET"} ${path} failed (${res.status}): ${detail}`);
  }
  if (res.status === 204) return null;
  const body = await res.json().catch(() => null);
  if (raw) return body;
  // v2 responses wrap payloads in {data: ...} (list endpoints also
  // carry {location, data}); unwrap one level when present.
  return body && typeof body === "object" && "data" in body ? body.data : body;
}

// Plain-text GET (fs/read): same auth, no JSON unwrap.
async function apiText(path) {
  const token = authToken();
  const res = await fetch(path, {
    headers: token ? { Authorization: "Basic " + token } : {},
  });
  if (res.status === 401) {
    const pw = window.prompt("This OpenCode server requires a password:");
    if (pw) { storePassword(pw, false); return apiText(path); }
  }
  if (!res.ok) throw new Error(`GET ${path} failed (${res.status})`);
  return res.text();
}

// --- rendering -------------------------------------------------------
function renderInline(escaped) {
  return escaped
    .replace(/`([^`\n]+)`/g, "<code>$1</code>")
    .replace(/\*\*([^*\n]+)\*\*/g, "<strong>$1</strong>")
    .replace(/(^|[^*])\*([^*\n]+)\*/g, "$1<em>$2</em>")
    // Links: http(s) only, already escaped so no quote breakout.
    .replace(/\[([^\]\n]+)\]\((https?:\/\/[^\s)]+)\)/g,
      '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>');
}
function renderMarkdown(text) {
  // Safe subset: fenced code, headings, lists, blockquotes, hr,
  // inline code/bold/italic/links. Everything is escaped first;
  // no raw HTML from model output ever reaches the DOM.
  const parts = String(text ?? "").split(/```/);
  return parts
    .map((part, i) => {
      if (i % 2 === 1) {
        const nl = part.indexOf("\n");
        const code = nl >= 0 ? part.slice(nl + 1) : part;
        return `<pre><code>${esc(code.replace(/\n$/, ""))}</code></pre>`;
      }
      const out = [];
      let list = null;
      const closeList = () => { if (list) { out.push(`</${list}>`); list = null; } };
      for (const line of part.split("\n")) {
        const heading = line.match(/^(#{1,4})\s+(.*)$/);
        const bullet = line.match(/^\s*[-*]\s+(.*)$/);
        const numbered = line.match(/^\s*\d+[.)]\s+(.*)$/);
        if (heading) {
          closeList();
          const level = heading[1].length + 2;
          out.push(`<h${level}>${renderInline(esc(heading[2]))}</h${level}>`);
        } else if (bullet || numbered) {
          const kind = bullet ? "ul" : "ol";
          if (list !== kind) { closeList(); out.push(`<${kind}>`); list = kind; }
          out.push(`<li>${renderInline(esc((bullet || numbered)[1]))}</li>`);
        } else if (/^\s*(-{3,}|\*{3,})\s*$/.test(line)) {
          closeList(); out.push("<hr/>");
        } else if (/^>\s?/.test(line)) {
          closeList();
          out.push(`<blockquote>${renderInline(esc(line.replace(/^>\s?/, "")))}</blockquote>`);
        } else {
          closeList();
          out.push(renderInline(esc(line)));
        }
      }
      closeList();
      return out.join("\n");
    })
    .join("");
}

function fileChipHtml(file) {
  if (!file || typeof file !== "object") return "";
  const name = file.name || file.mention?.text || "file";
  const mime = file.mime || "";
  // Stored attachments carry base64 data; render images inline,
  // everything else as a named chip.
  if (mime.startsWith("image/") && file.data)
    return `<span class="chip"><img alt="${esc(name)}"
      src="data:${esc(mime)};base64,${esc(file.data)}"/>
      <span class="name">${esc(name)}</span></span>`;
  return `<span class="chip"><span class="name">${esc(name)}</span></span>`;
}
function attachmentsHtml(message) {
  const files = Array.isArray(message.files) ? message.files : [];
  const agents = Array.isArray(message.agents) ? message.agents : [];
  const skills = Array.isArray(message.skills) ? message.skills : [];
  if (!files.length && !agents.length && !skills.length) return "";
  return `<div class="attachments">${files.map(fileChipHtml).join("")}
    ${agents.map((a) => `<span class="chip"><span class="name">@${esc(a.name || "agent")}</span></span>`).join("")}
    ${skills.map((a) => `<span class="chip"><span class="name">/${esc(a.name || a.id || "skill")}</span></span>`).join("")}
    </div>`;
}
function toolContentHtml(content) {
  if (!Array.isArray(content)) return "";
  return content.map((item) => {
    if (!item || typeof item !== "object") return "";
    if (item.type === "text") return `<div class="part-body">${esc(item.text || "")}</div>`;
    if (item.type === "file" || item.mime || item.data) return fileChipHtml(item);
    return `<div class="part-body">${esc(JSON.stringify(item, null, 2))}</div>`;
  }).join("");
}
function partHtml(part) {
  if (!part || typeof part !== "object") return "";
  if (part.type === "text") return `<div class="body">${renderMarkdown(part.text)}</div>`;
  if (part.type === "reasoning")
    return `<details class="part reasoning"><summary>reasoning</summary><div class="part-body">${esc(part.text)}</div></details>`;
  if (part.type === "compaction")
    return `<div class="meta-line">compaction checkpoint${part.text ? `: ${esc(part.text.slice(0, 200))}` : ""}</div>`;
  if (part.type === "tool") {
    const name = part.tool || part.name || part.state?.name || "tool";
    const input = part.state?.input ?? part.input;
    const output = part.state?.output;
    const error = part.state?.error;
    const status = part.state?.status || "";
    let inner = "";
    if (input !== undefined && !(typeof input === "object" && !Object.keys(input).length))
      inner += `<div class="part-body">${esc(typeof input === "string" ? input : JSON.stringify(input, null, 2))}</div>`;
    if (output) inner += `<div class="part-body">${esc(typeof output === "string" ? output : JSON.stringify(output, null, 2))}</div>`;
    inner += toolContentHtml(part.state?.content);
    if (error) inner += `<div class="part-body">${esc(typeof error === "string" ? error : error.message || JSON.stringify(error, null, 2))}</div>`;
    return `<details class="part"><summary>${esc(name)}${status ? " · " + esc(status) : ""}</summary>${inner}</details>`;
  }
  if (part.type === "subtask")
    return `<details class="part"><summary>subtask · ${esc(part.agent || "agent")}</summary><div class="part-body">${esc(part.description || part.prompt || "")}</div></details>`;
  if (part.type === "file" || part.type === "image") return fileChipHtml(part);
  return "";
}

function messageHtml(message) {
  const role = message.type || message.role || "system";
  if (role === "user") {
    const text = message.text ?? (message.content || []).map((p) => p.text || "").join("");
    const actions = message.id
      ? `<span style="margin-left:auto"></span>
         <button data-fork="${esc(message.id)}" title="Fork before this message">fork</button>
         <button data-revert="${esc(message.id)}" title="Revert to before this message">revert</button>`
      : "";
    return `<div class="msg user"><div class="role">you${actions}</div>
      <div class="body">${renderMarkdown(text)}</div>${attachmentsHtml(message)}</div>`;
  }
  if (role === "assistant") {
    const parts = Array.isArray(message.content) ? message.content : message.parts || [];
    const text = parts.filter((p) => p.type === "text").map((p) => p.text || "").join("");
    const model = message.model
      ? `${message.model.providerID}/${message.model.id}${message.model.variant ? " · " + message.model.variant : ""}` : "";
    const meta = [];
    if (message.agent) meta.push(message.agent);
    if (typeof message.cost === "number" && message.cost > 0)
      meta.push("$" + message.cost.toFixed(4));
    const tokens = message.tokens;
    if (tokens && (tokens.input || tokens.output))
      meta.push(`${tokens.input || 0} in · ${tokens.output || 0} out`);
    if (message.snapshot?.files?.length)
      meta.push(`${message.snapshot.files.length} file(s) changed`);
    const error = message.error
      ? `<div class="meta-line" style="color:var(--danger)">${esc(message.error.message || message.error.type || "error")}</div>` : "";
    const retry = message.retry
      ? `<div class="meta-line">retry ${esc(message.retry.attempt)}: ${esc(message.retry.error?.message || "")}</div>` : "";
    return `<div class="msg assistant"><div class="role">assistant${model ? `<span>${esc(model)}</span>` : ""}
      <button class="copy" data-copy="${esc(text)}" title="Copy answer">copy</button></div>
      ${parts.map(partHtml).join("") || '<div class="body"></div>'}
      ${error}${retry}
      ${meta.length ? `<div class="meta-line">${esc(meta.join(" · "))}</div>` : ""}</div>`;
  }
  if (role === "compaction") {
    const status = message.status || {};
    const summary = status.summary || message.summary || "";
    return `<div class="msg"><div class="role">compaction · ${esc(message.reason || "")}</div>
      ${summary ? `<details class="part"><summary>summary</summary><div class="part-body">${esc(summary)}</div></details>` : ""}
      ${status.error ? `<div class="meta-line" style="color:var(--danger)">${esc(status.error.message || "failed")}</div>` : ""}</div>`;
  }
  if (role === "shell")
    return `<div class="msg"><div class="role">shell · ${esc(message.status || "")}</div>
      <div class="body"><code>${esc(message.command || "")}</code></div>
      ${message.output?.output ? `<details class="part"><summary>output</summary><div class="part-body">${esc(message.output.output)}</div></details>` : ""}</div>`;
  if (role === "agent-switched")
    return `<div class="meta-line" style="text-align:center">agent → ${esc(message.agent || "")}</div>`;
  if (role === "model-switched")
    return `<div class="meta-line" style="text-align:center">model → ${esc(message.model ? message.model.providerID + "/" + message.model.id : "")}</div>`;
  if (role === "skill")
    return `<div class="msg"><div class="role">skill · ${esc(message.name || message.skill || "")}</div>
      <details class="part"><summary>content</summary><div class="part-body">${esc(message.text || "")}</div></details></div>`;
  if (role === "idle" && message.error)
    return `<div class="msg"><div class="role">idle · ${esc(message.outcome || "")}</div>
      <div class="body" style="color:var(--danger)">${esc(message.error.message || "")}</div></div>`;
  if (role === "system" || role === "synthetic")
    return `<div class="msg"><div class="role">${esc(role)}</div><div class="body">${renderMarkdown(message.text || "")}</div></div>`;
  return "";
}

function shellHtml() {
  return `
  <div class="layout">
    <aside class="sidebar" id="sidebar">
      <div class="sidebar-head">
        <div class="brand"><img src="/icons/icon.svg" alt="" />OpenCode
          <span class="version" id="version"></span></div>
        <div class="status"><span class="dot" id="conn-dot"></span>
          <span id="conn-text">connecting…</span></div>
        <button class="primary" id="new-session">+ New session</button>
        <input type="text" id="session-search" placeholder="Filter sessions" />
      </div>
      <div class="session-list" id="session-list"></div>
    </aside>
    <main class="main">
      <div class="topbar">
        <button id="menu" aria-label="Sessions">☰</button>
        <span class="session-title" id="session-title">New session</span>
        <span class="meta" id="session-meta"></span>
        <button id="rename" title="Rename session">Rename</button>
        <button id="fork" title="Fork session">Fork</button>
        <button id="export" title="Download session JSON">Export</button>
        <button id="archive" title="Archive session">Archive</button>
        <button id="compact" title="Compact session context">Compact</button>
        <button id="panel-files" title="File browser">Files</button>
        <button id="panel-diff" title="Turn diff / review">Diff</button>
        <button id="panel-terminal" title="Terminal">Terminal</button>
        <button id="panel-settings" title="Settings">Settings</button>
      </div>
      <div class="messages" id="messages"><div class="messages-inner" id="messages-inner"></div></div>
      <div class="composer"><div class="composer-inner">
        <div id="banners"></div>
        <div class="chips" id="chips"></div>
        <div class="mention-box">
          <div class="mention-list" id="mention-list" hidden></div>
          <textarea id="prompt" placeholder="Ask anything…  @file to mention, Enter to send, Shift+Enter for a new line"></textarea>
        </div>
        <div class="composer-row">
          <button id="attach" title="Attach files (or drop / paste)">Attach</button>
          <input type="file" id="attach-input" multiple hidden />
          <select id="agent" title="Agent"></select>
          <select id="model" title="Model"></select>
          <select id="variant" title="Model variant" hidden></select>
          <span class="spacer"></span>
          <span class="hint" id="run-state"></span>
          <button id="interrupt" hidden>Stop</button>
          <button id="steer" hidden title="Inject before the next model call">Steer</button>
          <button class="primary" id="send">Send</button>
        </div>
      </div></div>
    </main>
    <aside class="panel" id="panel" hidden>
      <div class="panel-head"><span id="panel-title"></span>
        <span class="spacer"></span>
        <button id="panel-close" title="Close panel">✕</button></div>
      <div class="panel-body" id="panel-body"></div>
    </aside>
  </div>`;
}

function renderSessions() {
  const filter = ($("#session-search")?.value || "").toLowerCase();
  const list = state.sessions.filter(
    (s) => !filter || (s.title || s.id).toLowerCase().includes(filter));
  $("#session-list").innerHTML = list.length
    ? list.map((s) => `
      <div class="session-item ${s.id === state.sessionId ? "active" : ""}" data-session="${esc(s.id)}">
        <span class="title" title="${esc(s.title || s.id)}">${esc(s.title || "Untitled session")}</span>
        <span class="when">${s.time?.updated ? new Date(s.time.updated).toLocaleDateString() : ""}</span>
        <button class="del" data-delete="${esc(s.id)}" title="Delete session">✕</button>
      </div>`).join("")
    : `<div class="empty">No sessions yet.<br/>Send a prompt to start one.</div>`;
  const current = state.sessions.find((s) => s.id === state.sessionId);
  $("#session-title").textContent = current?.title || (state.sessionId ? "Session" : "New session");
  $("#session-meta").textContent = state.directory || "";
}

function renderMessages(messages) {
  $("#messages-inner").innerHTML =
    messages.map(messageHtml).join("") ||
    `<div class="empty">No messages yet. Ask the agent to do something in
     ${esc(state.directory || "this project")}.</div>`;
  scrollToBottom();
}

function renderLive() {
  let live = $("#live");
  if (!state.running && !state.liveText && !state.liveReasoning && state.liveTools.size === 0) {
    live?.remove();
    return;
  }
  if (!live) {
    live = document.createElement("div");
    live.id = "live";
    live.className = "msg assistant";
    $("#messages-inner").appendChild(live);
  }
  const tools = [...state.liveTools.values()]
    .map((t) => `<details class="part" open><summary>${esc(t.name)} · ${esc(t.status)}</summary>
      ${t.input ? `<div class="part-body">${esc(t.input)}</div>` : ""}</details>`)
    .join("");
  live.innerHTML = `<div class="role">assistant · working…</div>
    ${state.liveReasoning ? `<details class="part reasoning"><summary>reasoning</summary><div class="part-body">${esc(state.liveReasoning)}</div></details>` : ""}
    ${state.liveText ? `<div class="body">${renderMarkdown(state.liveText)}</div>` : ""}
    ${tools}`;
  scrollToBottom();
}

function scrollToBottom() {
  const box = $("#messages");
  if (box) box.scrollTop = box.scrollHeight;
}

function setRunning(running) {
  state.running = running;
  $("#interrupt").hidden = !running;
  $("#steer").hidden = !running;
  // While a turn runs the composer stays live: Send queues the
  // prompt (delivery "queue"), Steer injects it before the next
  // model call (delivery "steer"), like the TUI inbox.
  $("#send").textContent = running ? "Queue" : "Send";
  $("#run-state").textContent = running ? "running…" : "";
  if (!running) {
    state.liveText = "";
    state.liveReasoning = "";
    state.liveTools.clear();
    renderLive();
  }
}

function banner(html, kind = "") {
  const el = document.createElement("div");
  el.className = "banner " + kind;
  el.innerHTML = html;
  $("#banners").appendChild(el);
  return el;
}
function errorBanner(message) {
  const el = banner(`<div>${esc(message)}</div>
    <div class="actions"><button data-dismiss>Dismiss</button></div>`, "error-banner");
  el.querySelector("[data-dismiss]").onclick = () => el.remove();
}

// --- data ------------------------------------------------------------
async function loadSessions() {
  // Tier-0 list shape (boot.js): root sessions only, unarchived,
  // newest first — subagent/archived rows never pollute the list.
  const sessions = await api(
    "/api/session?parentID=null&archived=false&order=desc&limit=500");
  state.sessions = Array.isArray(sessions) ? sessions : [];
  state.sessions.sort((a, b) => (b.time?.updated || 0) - (a.time?.updated || 0));
  renderSessions();
}

const PAGE_LIMIT = 200;

async function loadMessages() {
  if (!state.sessionId) {
    state.messages = [];
    state.historySessionId = null;
    state.historyCursor = null;
    state.hasOlder = false;
    return renderMessages([]);
  }
  const sessionId = state.sessionId;
  // Newest page first: order=desc returns the latest PAGE_LIMIT
  // messages (newest first); reverse for chronological rendering.
  // Older pages follow cursor.next, which walks towards older
  // messages under desc order (cursor.previous would walk newer).
  const page = await api(
    `/api/session/${encodeURIComponent(sessionId)}/message?order=desc&limit=${PAGE_LIMIT}`,
    { raw: true });
  if (state.sessionId !== sessionId) return; // switched meanwhile
  const data = Array.isArray(page?.data) ? page.data : [];
  state.messages = [...data].reverse();
  state.historySessionId = sessionId;
  state.historyCursor = page?.cursor?.next || null;
  // cursor.next is present on every non-empty page; only a full
  // page can have an older one behind it.
  state.hasOlder = data.length >= PAGE_LIMIT && !!state.historyCursor;
  renderMessages(state.messages);
}

async function loadOlderMessages() {
  if (!state.sessionId || state.sessionId !== state.historySessionId ||
      !state.hasOlder || state.loadingOlder || !state.historyCursor) return;
  const sessionId = state.sessionId;
  const cursor = state.historyCursor;
  state.loadingOlder = true;
  const box = $("#messages");
  const prevHeight = box.scrollHeight;
  const prevTop = box.scrollTop;
  try {
    const page = await api(
      `/api/session/${encodeURIComponent(sessionId)}/message?limit=${PAGE_LIMIT}&cursor=${encodeURIComponent(cursor)}`,
      { raw: true });
    if (state.sessionId !== sessionId) return;
    const data = Array.isArray(page?.data) ? page.data : [];
    const known = new Set(state.messages.map((m) => m.id).filter(Boolean));
    const older = [...data].reverse().filter((m) => !m.id || !known.has(m.id));
    state.historyCursor = page?.cursor?.next || null;
    // A short page, or one with nothing new after dedupe, is the
    // start of history: stop instead of re-requesting it forever.
    state.hasOlder =
      data.length >= PAGE_LIMIT && older.length > 0 && !!state.historyCursor;
    if (!older.length) return;
    state.messages = older.concat(state.messages);
    $("#messages-inner").insertAdjacentHTML(
      "afterbegin", older.map(messageHtml).join(""));
    // Keep the previously visible message where it was.
    box.scrollTop = prevTop + (box.scrollHeight - prevHeight);
  } catch (e) {
    state.hasOlder = false;
    errorBanner(e.message);
  } finally {
    state.loadingOlder = false;
  }
}

// Deep link (boot.js): ?session=ses_... opens that session; the
// legacy /server/<key>/session/<id> path rewrites to the same.
// Switching sessions keeps the URL shareable via pushState.
function deepLinkSessionId() {
  const fromQuery = new URLSearchParams(location.search).get("session");
  if (fromQuery) return fromQuery;
  const match = location.pathname.match(
    /(?:^|\/)session\/(ses_[A-Za-z0-9_-]+)(?:\/|$)/);
  return match ? match[1] : null;
}
function syncSessionUrl(id) {
  const params = new URLSearchParams(location.search);
  if (id) params.set("session", id);
  else params.delete("session");
  const qs = params.toString();
  try {
    history.pushState(null, "", `${location.pathname}${qs ? `?${qs}` : ""}`);
  } catch { /* sandboxed frame */ }
}

async function selectSession(id, { push = true } = {}) {
  state.sessionId = id;
  if (push) syncSessionUrl(id);
  setRunning(false);
  renderSessions();
  syncSelectorsFromSession();
  $("#sidebar").classList.remove("open");
  try { await loadMessages(); } catch (e) { errorBanner(e.message); }
  restorePending(id);
  revertBanner(state.sessions.find((s) => s.id === id)?.revert);
}

async function loadCatalog() {
  const [info, models, defaultModel, agents] = await Promise.allSettled([
    api("/api/info"), api("/api/model"), api("/api/model/default"), api("/api/agent"),
  ]);
  if (info.status === "fulfilled" && info.value) {
    state.version = info.value.version || "";
    state.directory = info.value.directory || info.value.location?.directory || "";
    $("#version").textContent = state.version;
  }
  state.models = models.status === "fulfilled" && Array.isArray(models.value) ? models.value : [];
  const def = defaultModel.status === "fulfilled" ? defaultModel.value : null;
  $("#model").innerHTML = state.models.length
    ? state.models.map((m) => {
        const value = `${m.providerID}/${m.id}`;
        const selected = def && def.providerID === m.providerID && def.id === m.id ? " selected" : "";
        return `<option value="${esc(value)}"${selected}>${esc(m.name || value)}</option>`;
      }).join("")
    : `<option value="">default model</option>`;
  renderVariants(def?.variant);
  state.agents = agents.status === "fulfilled" && Array.isArray(agents.value) ? agents.value : [];
  $("#agent").innerHTML = state.agents.length
    ? state.agents.map((a) =>
        `<option value="${esc(a.id || a.name)}">${esc(a.name || a.id)}</option>`).join("")
    : `<option value="">build</option>`;
}

function renderVariants(preferred) {
  const model = state.models.find(
    (m) => `${m.providerID}/${m.id}` === $("#model").value);
  const variants = Array.isArray(model?.variants) ? model.variants : [];
  const select = $("#variant");
  select.hidden = variants.length === 0;
  select.innerHTML = `<option value="">default variant</option>` +
    variants.map((v) => `<option value="${esc(v.id)}">${esc(v.id)}</option>`).join("");
  if (preferred && variants.some((v) => v.id === preferred))
    select.value = preferred;
}
function selectedModel() {
  const value = $("#model").value;
  const slash = value.indexOf("/");
  if (slash < 0) return undefined;
  const model = { providerID: value.slice(0, slash), id: value.slice(slash + 1) };
  const variant = $("#variant").value;
  if (variant) model.variant = variant;
  return model;
}

// Point the dropdowns at the open session's agent/model, so they
// only diverge when the user actually changes them. A value with
// no matching option leaves the select empty, which sendPrompt
// treats as "keep the session's".
function syncSelectorsFromSession() {
  const session = state.sessions.find((s) => s.id === state.sessionId);
  if (!session) return;
  if (session.agent) $("#agent").value = session.agent;
  if (session.model) {
    $("#model").value = `${session.model.providerID}/${session.model.id}`;
    renderVariants(session.model.variant);
  }
}

// Apply dropdown changes to an existing session before prompting
// (agent first, then model, like the CLI switch order). Throws on
// failure so the prompt is not sent with the old selection.
async function syncSessionSelection(sessionId) {
  const session = state.sessions.find((s) => s.id === sessionId);
  const agent = $("#agent").value;
  if (agent && session?.agent !== agent) {
    await api(`/api/session/${encodeURIComponent(sessionId)}/agent`,
      { method: "POST", body: { agent } });
    if (session) session.agent = agent;
  }
  const model = selectedModel();
  const current = session?.model;
  if (model && (!current || current.providerID !== model.providerID ||
                current.id !== model.id ||
                (current.variant || "") !== (model.variant || ""))) {
    await api(`/api/session/${encodeURIComponent(sessionId)}/model`,
      { method: "POST", body: { model } });
    if (session) session.model = model;
  }
}

async function ensureSession(firstPrompt) {
  if (state.sessionId) return state.sessionId;
  const body = { title: firstPrompt.slice(0, 60) || "New session" };
  const model = selectedModel();
  if (model) body.model = model;
  const agent = $("#agent").value;
  if (agent) body.agent = agent;
  const created = await api("/api/session", { method: "POST", body });
  if (!created?.id) throw new Error("session creation returned no id");
  state.sessionId = created.id;
  await loadSessions();
  return created.id;
}


// --- attachments + @file mentions ------------------------------------
// Attachments read locally as data: URIs; @mentions picked from
// fs/find completion ride as file: URIs with a mention range, the
// same PromptInput.FileAttachment shape the TUI sends.
function renderChips() {
  $("#chips").innerHTML = state.attachments.map((file, i) => `
    <span class="chip">${file.mime?.startsWith("image/")
      ? `<img alt="" src="${esc(file.uri)}"/>` : ""}
      <span class="name">${esc(file.name)}</span>
      <button data-unattach="${i}" title="Remove">✕</button></span>`).join("");
}
function addAttachmentFiles(fileList) {
  for (const file of fileList) {
    if (file.size > 20 * 1024 * 1024) {
      errorBanner(`${file.name} exceeds the 20 MiB attachment limit.`);
      continue;
    }
    const reader = new FileReader();
    reader.onload = () => {
      state.attachments.push(
        { name: file.name, mime: file.type, uri: String(reader.result) });
      renderChips();
    };
    reader.readAsDataURL(file);
  }
}
function mentionFiles(text) {
  const files = [];
  for (const path of state.mentionedPaths) {
    const needle = "@" + path;
    let at = text.indexOf(needle);
    while (at >= 0) {
      const absolute = state.directory
        ? state.directory.replace(/\/$/, "") + "/" + path : path;
      files.push({
        uri: "file://" + absolute.split("/").map(encodeURIComponent).join("/"),
        name: path,
        mention: { start: at, end: at + needle.length, text: needle },
      });
      at = text.indexOf(needle, at + needle.length);
    }
  }
  return files;
}
let mentionTimer = null;
function hideMentions() {
  $("#mention-list").hidden = true;
  state.mentionItems = [];
}
async function updateMentions() {
  const input = $("#prompt");
  const before = input.value.slice(0, input.selectionStart);
  const match = before.match(/(?:^|\s)@([^\s@]*)$/);
  if (!match) return hideMentions();
  const query = match[1];
  clearTimeout(mentionTimer);
  mentionTimer = setTimeout(async () => {
    try {
      const found = await api(
        `/api/fs/find?query=${encodeURIComponent(query)}&limit=20`);
      state.mentionItems = (Array.isArray(found) ? found : [])
        .filter((entry) => entry.path && entry.path !== "/");
      state.mentionIndex = 0;
      const list = $("#mention-list");
      if (!state.mentionItems.length) return hideMentions();
      list.innerHTML = state.mentionItems.map((entry, i) => `
        <button class="mention-item ${i === 0 ? "active" : ""}"
          data-mention="${esc(entry.path)}">
          <span>${entry.type === "directory" ? "dir" : "file"}</span>
          <span>${esc(entry.path)}</span></button>`).join("");
      list.hidden = false;
    } catch { hideMentions(); }
  }, 120);
}
function pickMention(path) {
  const input = $("#prompt");
  const before = input.value.slice(0, input.selectionStart);
  const after = input.value.slice(input.selectionStart);
  const replaced = before.replace(/@([^\s@]*)$/, "@" + path + " ");
  input.value = replaced + after;
  const cursor = replaced.length;
  input.setSelectionRange(cursor, cursor);
  if (!path.endsWith("/")) state.mentionedPaths.add(path);
  hideMentions();
  input.focus();
}

async function sendPrompt(delivery) {
  const input = $("#prompt");
  const text = input.value.trim();
  if ((!text && !state.attachments.length) || state.sending) return;
  const files = [
    ...state.attachments.map((f) => ({ uri: f.uri, name: f.name })),
    ...mentionFiles(input.value),
  ];
  // Idle send starts a turn (steer is the admission default);
  // while running, Send queues and Steer injects.
  const mode = delivery || (state.running ? "queue" : "steer");
  input.value = "";
  state.sending = true;
  let promptStarted = false;
  try {
    const existing = !!state.sessionId;
    const sessionId = await ensureSession(text);
    // A newly created session already carries the dropdown values;
    // an existing one needs an explicit switch first.
    if (existing) await syncSessionSelection(sessionId);
    // Optimistic user bubble; the authoritative history replaces it
    // when the turn reaches a terminal execution event.
    const inner = $("#messages-inner");
    if (inner.querySelector(".empty")) inner.innerHTML = "";
    inner.insertAdjacentHTML("beforeend",
      `<div class="msg user"><div class="role">you${mode === "queue" ? " · queued" : ""}</div><div class="body">${renderMarkdown(text)}</div>
       ${files.length ? `<div class="attachments">${files.map((f) => `<span class="chip"><span class="name">${esc(f.name || "file")}</span></span>`).join("")}</div>` : ""}</div>`);
    setRunning(true);
    renderLive();
    scrollToBottom();
    // The event feed is subscribed once at startup, i.e. always
    // before the prompt is admitted, so no delta can be missed.
    promptStarted = true;
    await api(`/api/session/${encodeURIComponent(sessionId)}/prompt`, {
      method: "POST",
      body: { text, delivery: mode, ...(files.length ? { files } : {}) },
    });
    state.attachments = [];
    state.mentionedPaths.clear();
    renderChips();
  } catch (e) {
    if (!state.running) setRunning(false);
    // Nothing was admitted (e.g. the model/agent switch failed):
    // give the text back instead of losing it.
    if (!promptStarted && !input.value) input.value = text;
    errorBanner(e.message);
  } finally {
    state.sending = false;
  }
}

// --- side panel: files / diff / terminal / settings -----------------
function openPanel(mode, title) {
  state.panelMode = mode;
  $("#panel-title").textContent = title;
  $("#panel").hidden = false;
}
function closePanel() {
  state.panelMode = null;
  $("#panel").hidden = true;
  closeTerminal();
}
function diffFilesHtml(files) {
  if (!Array.isArray(files) || files.length === 0)
    return `<div class="empty">No file changes in the latest turn.</div>`;
  return files.map((file) => {
    const patch = typeof file?.patch === "string" ? file.patch : "";
    const lines = patch
      ? patch.replace(/\n$/, "").split("\n").map((line) => {
          const kind =
            line.startsWith("+") && !line.startsWith("+++") ? "diff-add"
            : line.startsWith("-") && !line.startsWith("---") ? "diff-del"
            : line.startsWith("@@") ? "diff-hunk" : "";
          return `<span class="diff-line ${kind}">${esc(line) || " "}</span>`;
        }).join("")
      : "";
    return `<div class="diff-file">
      <div class="diff-head"><code>${esc(file?.file || "")}</code>
        ${file?.status ? `<span class="hint">${esc(file.status)}</span>` : ""}
        <span class="diff-add">+${esc(file?.additions ?? 0)}</span>
        <span class="diff-del">-${esc(file?.deletions ?? 0)}</span></div>
      ${lines ? `<pre class="diff">${lines}</pre>` : ""}
    </div>`;
  }).join("");
}
async function loadDiffPanel() {
  openPanel("diff", "Diff");
  const body = $("#panel-body");
  if (!state.sessionId) {
    body.innerHTML = `<div class="empty">Open a session first.</div>`;
    return;
  }
  body.innerHTML = `<div class="hint">Loading diff…</div>`;
  try {
    const files = await api(
      `/api/session/${encodeURIComponent(state.sessionId)}/diff`);
    body.innerHTML =
      `<div><button id="diff-refresh">Refresh</button></div>` +
      diffFilesHtml(files);
    $("#diff-refresh").onclick = loadDiffPanel;
  } catch (e) { body.innerHTML = ""; errorBanner(e.message); }
}

async function loadFilesPanel(path = state.fileDir) {
  openPanel("files", "Files");
  state.fileDir = path;
  const body = $("#panel-body");
  body.innerHTML = `<div class="hint">Loading…</div>`;
  try {
    const entries = await api(
      `/api/fs/list${path ? `?path=${encodeURIComponent(path)}` : ""}`);
    const parent = path.replace(/\/$/, "").split("/").slice(0, -1).join("/");
    body.innerHTML = `
      <div class="crumbs"><button id="file-up" ${path ? "" : "disabled"}>↑</button>
        <span>${esc(state.directory || "")}${path ? "/" + esc(path.replace(/\/$/, "")) : ""}</span></div>
      <input type="text" id="file-search" placeholder="Search files…" />
      <div id="file-entries">${fileEntriesHtml(entries)}</div>`;
    $("#file-up").onclick = () => loadFilesPanel(parent);
    let timer = null;
    $("#file-search").oninput = (e) => {
      clearTimeout(timer);
      timer = setTimeout(async () => {
        const query = e.target.value.trim();
        if (!query) return loadFilesPanel(state.fileDir);
        try {
          const found = await api(
            `/api/fs/find?query=${encodeURIComponent(query)}&limit=50`);
          $("#file-entries").innerHTML = fileEntriesHtml(
            (found || []).filter((entry) => entry.path !== "/"));
        } catch (err) { errorBanner(err.message); }
      }, 150);
    };
  } catch (e) { body.innerHTML = ""; errorBanner(e.message); }
}
function fileEntriesHtml(entries) {
  if (!Array.isArray(entries) || !entries.length)
    return `<div class="empty">Nothing here.</div>`;
  return entries.map((entry) => `
    <button class="file-row" data-file="${esc(entry.path)}"
      data-kind="${esc(entry.type)}">
      <span class="kind">${entry.type === "directory" ? "dir" : "file"}</span>
      <span class="path">${esc(entry.path)}</span></button>`).join("");
}
async function viewFile(path) {
  openPanel("files", path);
  const body = $("#panel-body");
  body.innerHTML = `<div class="hint">Loading…</div>`;
  try {
    const encoded = path.split("/").map(encodeURIComponent).join("/");
    const text = await apiText(`/api/fs/read/${encoded}`);
    const binary = text.includes("\0");
    body.innerHTML = `
      <div class="crumbs"><button id="file-back">← Files</button>
        <span>${esc(path)}</span></div>
      <div><button id="file-mention">Mention in prompt</button></div>
      ${binary ? `<div class="empty">Binary file.</div>`
        : `<pre class="file-view">${esc(text.slice(0, 200000))}</pre>`}`;
    $("#file-back").onclick = () => loadFilesPanel(state.fileDir);
    $("#file-mention").onclick = () => {
      const input = $("#prompt");
      input.value += (input.value && !input.value.endsWith(" ") ? " " : "")
        + "@" + path + " ";
      state.mentionedPaths.add(path);
      input.focus();
    };
  } catch (e) { body.innerHTML = ""; errorBanner(e.message); }
}

// Terminal: a real PTY over the connect websocket. Output is
// ANSI-stripped into a <pre> (no emulator dependency); keys typed
// while it is focused go to the PTY verbatim.
function stripAnsi(text) {
  return text
    .replace(/\x1b\][^\x07\x1b]*(\x07|\x1b\\)/g, "")
    .replace(/\x1b\[[0-9;?]*[ -/]*[@-~]/g, "")
    .replace(/\x1b[@-Z\\-_]/g, "");
}
function termAppend(chunk) {
  const term = state.term;
  if (!term) return;
  let text = stripAnsi(chunk).replace(/\r\n/g, "\n");
  for (const ch of text) {
    if (ch === "\r") {
      const nl = term.text.lastIndexOf("\n");
      term.text = term.text.slice(0, nl + 1);
    } else if (ch === "\x7f" || ch === "\b") {
      term.text = term.text.slice(0, -1);
    } else if (ch >= " " || ch === "\n" || ch === "\t") {
      term.text += ch;
    }
  }
  if (term.text.length > 200000) term.text = term.text.slice(-200000);
  const el = $("#term-output");
  if (el) { el.textContent = term.text; el.scrollTop = el.scrollHeight; }
}
function closeTerminal() {
  if (!state.term) return;
  const term = state.term;
  state.term = null;
  try { term.ws?.close(); } catch { /* already closed */ }
  if (term.id)
    api(`/api/pty/${encodeURIComponent(term.id)}`, { method: "DELETE" })
      .catch(() => {});
}
async function loadTerminalPanel() {
  if (state.term) { openPanel("terminal", "Terminal"); return; }
  openPanel("terminal", "Terminal");
  const body = $("#panel-body");
  body.innerHTML = `<div class="hint">Starting terminal…</div>`;
  try {
    const cols = 100, rows = 30;
    const created = await api("/api/pty",
      { method: "POST", body: { size: { cols, rows } } });
    const id = created?.id;
    if (!id) throw new Error("terminal creation returned no id");
    const token = await api(`/api/pty/${encodeURIComponent(id)}/connect-token`,
      { method: "POST", headers: { "x-opencode-ticket": "1" }, body: {} });
    const scheme = location.protocol === "https:" ? "wss:" : "ws:";
    const ws = new WebSocket(
      `${scheme}//${location.host}/api/pty/${encodeURIComponent(id)}/connect` +
      `?ticket=${encodeURIComponent(token.ticket)}&cursor=0`);
    ws.binaryType = "arraybuffer";
    state.term = { id, ws, text: "", cursor: 0, decoder: new TextDecoder() };
    body.innerHTML = `
      <div class="hint">Click the terminal and type. Ctrl+C interrupts.</div>
      <pre class="term" id="term-output" tabindex="0"></pre>
      <div><button id="term-close">Close terminal</button></div>`;
    const output = $("#term-output");
    ws.onmessage = (message) => {
      if (typeof message.data === "string") return termAppend(message.data);
      const bytes = new Uint8Array(message.data);
      if (bytes[0] === 0) {
        try {
          state.term.cursor =
            JSON.parse(new TextDecoder().decode(bytes.slice(1))).cursor;
        } catch { /* meta frame */ }
      } else termAppend(state.term.decoder.decode(bytes, { stream: true }));
    };
    ws.onclose = () => termAppend("\n[terminal closed]\n");
    output.addEventListener("keydown", (e) => {
      if (ws.readyState !== WebSocket.OPEN) return;
      let data = null;
      if (e.key === "Enter") data = "\r";
      else if (e.key === "Backspace") data = "\x7f";
      else if (e.key === "Tab") data = "\t";
      else if (e.key === "ArrowUp") data = "\x1b[A";
      else if (e.key === "ArrowDown") data = "\x1b[B";
      else if (e.key === "ArrowRight") data = "\x1b[C";
      else if (e.key === "ArrowLeft") data = "\x1b[D";
      else if (e.ctrlKey && e.key.length === 1)
        data = String.fromCharCode(e.key.toUpperCase().charCodeAt(0) - 64);
      else if (e.key.length === 1 && !e.metaKey) data = e.key;
      if (data !== null) { e.preventDefault(); ws.send(data); }
    });
    $("#term-close").onclick = () => { closeTerminal(); closePanel(); };
    output.focus();
  } catch (e) { body.innerHTML = ""; errorBanner(e.message); }
}

function themeChoice() {
  return localStorage.getItem("opencode-web-theme") || "system";
}
function applyTheme(choice) {
  if (choice === "light" || choice === "dark")
    document.documentElement.dataset.theme = choice;
  else delete document.documentElement.dataset.theme;
}
async function loadSettingsPanel() {
  openPanel("settings", "Settings");
  const body = $("#panel-body");
  body.innerHTML = `<div class="hint">Loading settings…</div>`;
  let info = {};
  try {
    const entries = await api("/api/config");
    for (const entry of Array.isArray(entries) ? entries : [])
      if (entry?.info) info = { ...info, ...entry.info };
  } catch (e) { errorBanner(e.message); }
  const permission = typeof info.permission === "object" && info.permission
    ? info.permission : {};
  const permSelect = (key) => `
    <label>Permission: ${key}
      <select id="set-perm-${key}">
        ${["", "allow", "ask", "deny"].map((v) =>
          `<option value="${v}"${(permission[key] || "") === v ? " selected" : ""}>${v || "(default)"}</option>`).join("")}
      </select></label>`;
  body.innerHTML = `
    <form class="settings-form" id="settings-form">
      <label>Theme
        <select id="set-theme">
          ${["system", "light", "dark"].map((v) =>
            `<option value="${v}"${themeChoice() === v ? " selected" : ""}>${v}</option>`).join("")}
        </select></label>
      <label>Default model (provider/model)
        <input type="text" id="set-model" value="${esc(
          typeof info.model === "string" ? info.model
          : info.model ? `${info.model.providerID}/${info.model.id}` : "")}"/></label>
      <label>Default agent
        <select id="set-agent"><option value="">(default)</option>
          ${state.agents.map((a) => `<option value="${esc(a.id || a.name)}"${
            info.default_agent === (a.id || a.name) ? " selected" : ""}>${esc(a.name || a.id)}</option>`).join("")}
        </select></label>
      <label>Share
        <select id="set-share">
          ${["", "manual", "auto", "disabled"].map((v) =>
            `<option value="${v}"${(info.share || "") === v ? " selected" : ""}>${v || "(default)"}</option>`).join("")}
        </select></label>
      ${["bash", "edit", "webfetch", "external_directory"].map(permSelect).join("")}
      <div><button class="primary" type="submit">Save settings</button></div>
      <div class="hint">Saved to the server config
        (PATCH /api/experimental/config); theme is local to this browser.</div>
    </form>`;
  $("#set-theme").onchange = (e) => {
    localStorage.setItem("opencode-web-theme", e.target.value);
    applyTheme(e.target.value);
  };
  $("#settings-form").onsubmit = async (e) => {
    e.preventDefault();
    const patch = {};
    const model = $("#set-model").value.trim();
    patch.model = model || null;
    patch.default_agent = $("#set-agent").value || null;
    patch.share = $("#set-share").value || null;
    const perms = {};
    for (const key of ["bash", "edit", "webfetch", "external_directory"]) {
      const value = $(`#set-perm-${key}`).value;
      if (value) perms[key] = value;
    }
    if (Object.keys(perms).length) patch.permission = perms;
    try {
      await api("/api/experimental/config", { method: "PATCH", body: patch });
      banner(`<div>Settings saved.</div>
        <div class="actions"><button data-dismiss>Dismiss</button></div>`)
        .querySelector("[data-dismiss]").onclick = (ev) =>
          ev.target.closest(".banner").remove();
    } catch (err) { errorBanner(err.message); }
  };
}

// --- session actions: rename / fork / export / archive / revert ----
async function renameSession() {
  if (!state.sessionId) return;
  const current = state.sessions.find((s) => s.id === state.sessionId);
  const title = window.prompt("Session title:", current?.title || "");
  if (!title?.trim()) return;
  try {
    await api(`/api/session/${encodeURIComponent(state.sessionId)}`,
      { method: "PATCH", body: { title: title.trim() } });
    await loadSessions();
  } catch (e) { errorBanner(e.message); }
}
async function forkSession(before) {
  if (!state.sessionId) return;
  try {
    const forked = await api(
      `/api/session/${encodeURIComponent(state.sessionId)}/fork`,
      { method: "POST", body: before ? { before } : {} });
    await loadSessions();
    if (forked?.id) await selectSession(forked.id);
  } catch (e) { errorBanner(e.message); }
}
async function exportSession() {
  if (!state.sessionId) return;
  try {
    const data = await api(
      `/api/experimental/session/${encodeURIComponent(state.sessionId)}/export`);
    const blob = new Blob([JSON.stringify(data, null, 2)],
      { type: "application/json" });
    const link = document.createElement("a");
    link.href = URL.createObjectURL(blob);
    link.download = `${state.sessionId}.json`;
    link.click();
    URL.revokeObjectURL(link.href);
  } catch (e) { errorBanner(e.message); }
}
async function archiveSession() {
  if (!state.sessionId) return;
  try {
    await api(`/api/session/${encodeURIComponent(state.sessionId)}`,
      { method: "PATCH", body: { archived: true } });
    state.sessionId = null;
    syncSessionUrl(null);
    await loadSessions();
    renderMessages([]);
  } catch (e) { errorBanner(e.message); }
}
function revertBanner(revert) {
  if (!revert || document.querySelector("[data-revert-banner]")) return;
  const el = banner(`<div><strong>Revert staged</strong> to before
    <code>${esc(revert.messageID || "")}</code>
    ${revert.files?.length ? `(${revert.files.length} file(s))` : ""}</div>
    <div class="actions">
      <button class="primary" data-revert-restore>Restore (clear)</button>
      <button data-revert-commit>Commit revert</button>
    </div>`);
  el.dataset.revertBanner = "1";
  const act = async (path, method) => {
    el.remove();
    try {
      await api(path, { method, body: method === "POST" ? {} : undefined });
      await loadSessions();
      await loadMessages();
    } catch (e) { errorBanner(e.message); }
  };
  el.querySelector("[data-revert-restore]").onclick = () =>
    act(`/api/session/${encodeURIComponent(state.sessionId)}/revert`, "DELETE");
  el.querySelector("[data-revert-commit]").onclick = () =>
    act(`/api/session/${encodeURIComponent(state.sessionId)}/revert/commit`, "POST");
}
async function stageRevert(messageId) {
  if (!state.sessionId) return;
  try {
    const revert = await api(
      `/api/session/${encodeURIComponent(state.sessionId)}/revert/stage`,
      { method: "POST", body: { messageID: messageId } });
    await loadSessions();
    revertBanner(revert);
  } catch (e) { errorBanner(e.message); }
}

// --- live events -----------------------------------------------------
function onEvent(event) {
  const type = event.type || "";
  const data = event.data || event.properties || {};
  const sessionId = data.sessionID || data.sessionId || data.form?.sessionID;
  if (type === "server.connected") return;
  if (type === "session.created" || type === "session.updated" || type === "session.deleted") {
    loadSessions().catch(() => {});
    return;
  }
  if (type === "permission.asked") return permissionBanner(data);
  if (type === "form.created") return formBanner(data.form || data);
  if (!state.sessionId || (sessionId && sessionId !== state.sessionId)) return;
  switch (type) {
    case "session.execution.started":
      if (!state.running) setRunning(true);
      break;
    case "session.text.delta":
      state.liveText += data.delta || "";
      renderLive();
      break;
    case "session.reasoning.delta":
      state.liveReasoning += data.delta || "";
      renderLive();
      break;
    case "session.message.content.updated": {
      const text = (data.content || [])
        .filter((p) => p.type === "text").map((p) => p.text || "").join("");
      if (text.length > state.liveText.length) state.liveText = text;
      renderLive();
      break;
    }
    case "session.tool.input.started":
      state.liveTools.set(data.id, { name: data.name || "tool", status: "running", input: "" });
      renderLive();
      break;
    case "session.tool.called": {
      const tool = state.liveTools.get(data.id) || { name: "tool" };
      tool.status = "running";
      tool.input = typeof data.input === "string" ? data.input : JSON.stringify(data.input ?? {}, null, 2);
      state.liveTools.set(data.id, tool);
      renderLive();
      break;
    }
    case "session.tool.success":
    case "session.tool.failed": {
      const tool = state.liveTools.get(data.id);
      if (tool) tool.status = type.endsWith("success") ? "completed" : "failed";
      renderLive();
      break;
    }
    case "session.execution.succeeded":
    case "session.execution.interrupted":
      finishTurn();
      break;
    case "session.execution.failed":
      finishTurn(data.error?.message || "The turn failed.");
      break;
  }
}

async function finishTurn(error) {
  setRunning(false);
  if (error) errorBanner(error);
  // Authoritative reconcile: streamed deltas are a preview, the
  // stored message list is the truth.
  try { await loadMessages(); } catch (e) { errorBanner(e.message); }
  loadSessions().catch(() => {});
  if (state.panelMode === "diff") loadDiffPanel();
}

// metadata.files (FileDiff.Info[]) rides along on edit-like
// permission asks: show each file's patch so the approval is
// informed. Absent/empty metadata renders nothing extra.
function permissionDiffHtml(data) {
  const files = data.metadata?.files;
  if (!Array.isArray(files) || files.length === 0) return "";
  return diffFilesHtml(files);
}

function permissionBanner(data) {
  const requestId = data.id;
  const sessionId = data.sessionID || state.sessionId;
  if (!requestId || !sessionId) return;
  if (document.querySelector(`[data-permission="${CSS.escape(requestId)}"]`)) return;
  const what = data.action || data.permission || "tool call";
  const resources = (data.resources || []).join(", ");
  const el = banner(`<div><strong>Permission requested:</strong> ${esc(what)}
    ${resources ? `<br/><code>${esc(resources)}</code>` : ""}</div>
    ${permissionDiffHtml(data)}
    <div class="actions">
      <button class="primary" data-decision="once">Allow once</button>
      <button data-decision="always">Always allow</button>
      <button data-decision="reject">Reject</button>
    </div>`);
  el.dataset.permission = requestId;
  el.querySelectorAll("[data-decision]").forEach((button) => {
    button.onclick = async () => {
      el.remove();
      try {
        await api(`/api/session/${encodeURIComponent(sessionId)}/permission/${encodeURIComponent(requestId)}/reply`,
          { method: "POST", body: { decision: button.dataset.decision } });
      } catch (e) { errorBanner(e.message); }
    };
  });
}

// Form fields (schema/form.ts): string with options is a select,
// multiselect is checkboxes, boolean/number/integer keep their
// types in the answer; a custom select also takes a typed value
// under <key>_custom. Hidden fields are not rendered.
function formFieldHtml(f) {
  if (f.hidden) return "";
  const label = esc(f.title || f.label || f.key);
  const desc = f.description ? `<div class="hint">${esc(f.description)}</div>` : "";
  const options = Array.isArray(f.options) ? f.options : [];
  if (f.type === "multiselect" || (f.type === "string" && options.length)) {
    const kind = f.type === "multiselect" ? "checkbox" : "radio";
    const picked = new Set(
      Array.isArray(f.default) ? f.default : f.default ? [f.default] : []);
    const choices = options.map((o) => `<label class="choice">
      <input type="${kind}" name="form-${esc(f.key)}" data-choice="${esc(f.key)}"
        value="${esc(o.value)}"${picked.has(o.value) ? " checked" : ""}/>
      ${esc(o.label || o.value)}${o.description ? ` <span class="hint">${esc(o.description)}</span>` : ""}
    </label>`).join("");
    const custom = f.custom
      ? `<input type="text" data-field="${esc(f.key)}_custom" placeholder="Other…" style="width:100%"/>`
      : "";
    return `<fieldset><legend>${label}</legend>${desc}${choices}${custom}</fieldset>`;
  }
  if (f.type === "boolean")
    return `<label class="choice"><input type="checkbox" data-field="${esc(f.key)}"
      data-type="boolean"${f.default ? " checked" : ""}/> ${label}</label>${desc}`;
  const inputType = f.type === "number" || f.type === "integer" ? "number" : "text";
  return `<label>${label}${desc}
    <input type="${inputType}" data-field="${esc(f.key)}" data-type="${esc(f.type || "string")}"
      value="${esc(f.default ?? "")}" style="width:100%"/></label>`;
}
function formBanner(form) {
  const formId = form.id;
  const sessionId = form.sessionID || state.sessionId;
  const fields = Array.isArray(form.fields) ? form.fields : [];
  if (!formId || !sessionId || fields.length === 0) return;
  if (document.querySelector(`[data-form="${CSS.escape(formId)}"]`)) return;
  const el = banner(`<div><strong>${esc(form.title || "Question")}</strong></div>
    ${fields.map(formFieldHtml).join("")}
    <div class="actions"><button class="primary" data-submit>Answer</button>
    <button data-cancel>Cancel</button></div>`);
  el.dataset.form = formId;
  el.querySelector("[data-submit]").onclick = async () => {
    const answer = {};
    for (const f of fields) {
      if (f.hidden) continue;
      const choices = [...el.querySelectorAll(`[data-choice="${CSS.escape(f.key)}"]:checked`)]
        .map((input) => input.value);
      if (f.type === "multiselect") { answer[f.key] = choices; continue; }
      if (choices.length) { answer[f.key] = choices[0]; continue; }
    }
    el.querySelectorAll("[data-field]").forEach((input) => {
      const key = input.dataset.field;
      if (input.dataset.type === "boolean") answer[key] = input.checked;
      else if (input.dataset.type === "number" || input.dataset.type === "integer")
        answer[key] = input.value === "" ? null : Number(input.value);
      else if (input.value !== "" || !(key.replace(/_custom$/, "") in answer))
        answer[key] = input.value;
    });
    el.remove();
    try {
      await api(`/api/session/${encodeURIComponent(sessionId)}/form/${encodeURIComponent(formId)}/reply`,
        { method: "POST", body: { answer } });
    } catch (e) { errorBanner(e.message); }
  };
  el.querySelector("[data-cancel]").onclick = async () => {
    el.remove();
    try {
      await api(`/api/session/${encodeURIComponent(sessionId)}/form/${encodeURIComponent(formId)}`,
        { method: "DELETE" });
    } catch (e) { errorBanner(e.message); }
  };
}

// Pending permission/form asks survive a reload: the SSE banner
// is only the live path, the list endpoints are the truth.
async function restorePending(sessionId) {
  if (!sessionId) return;
  const [permissions, forms] = await Promise.allSettled([
    api(`/api/session/${encodeURIComponent(sessionId)}/permission`),
    api(`/api/session/${encodeURIComponent(sessionId)}/form`),
  ]);
  if (state.sessionId !== sessionId) return;
  if (permissions.status === "fulfilled" && Array.isArray(permissions.value))
    permissions.value.forEach((p) => permissionBanner({ ...p, sessionID: sessionId }));
  if (forms.status === "fulfilled" && Array.isArray(forms.value))
    forms.value.forEach((f) => formBanner({ ...f, sessionID: sessionId }));
}

function subscribeEvents() {
  const token = authToken();
  const url = "/api/event" + (token ? `?auth_token=${encodeURIComponent(token)}` : "");
  const source = new EventSource(url);
  source.onopen = () => {
    state.connected = true;
    $("#conn-dot").classList.add("on");
    $("#conn-text").textContent = "connected";
  };
  source.onerror = () => {
    state.connected = false;
    $("#conn-dot").classList.remove("on");
    $("#conn-text").textContent = "reconnecting…";
    // EventSource retries on its own; if auth appeared meanwhile,
    // rebuild the subscription with the token attached.
    if (authToken() && !url.includes("auth_token")) {
      source.close();
      subscribeEvents();
    }
  };
  source.onmessage = (message) => {
    try { onEvent(JSON.parse(message.data)); } catch { /* keep-alive */ }
  };
}

// --- boot ------------------------------------------------------------
async function boot() {
  applyTheme(themeChoice());
  if ("serviceWorker" in navigator && window.isSecureContext)
    navigator.serviceWorker.register("/sw.js").catch(() => {});
  $("#root").innerHTML = shellHtml();
  $("#new-session").onclick = () => selectSession(null);
  $("#messages").addEventListener("scroll", () => {
    if ($("#messages").scrollTop < 240) loadOlderMessages();
  });
  $("#session-search").oninput = renderSessions;
  $("#menu").onclick = () => $("#sidebar").classList.toggle("open");
  $("#send").onclick = () => sendPrompt();
  $("#steer").onclick = () => sendPrompt("steer");
  $("#prompt").addEventListener("keydown", (e) => {
    if (!$("#mention-list").hidden && state.mentionItems.length) {
      if (e.key === "ArrowDown" || e.key === "ArrowUp") {
        e.preventDefault();
        const delta = e.key === "ArrowDown" ? 1 : -1;
        state.mentionIndex = (state.mentionIndex + delta +
          state.mentionItems.length) % state.mentionItems.length;
        [...$("#mention-list").children].forEach((el, i) =>
          el.classList.toggle("active", i === state.mentionIndex));
        return;
      }
      if ((e.key === "Enter" || e.key === "Tab") && !e.isComposing) {
        e.preventDefault();
        pickMention(state.mentionItems[state.mentionIndex].path);
        return;
      }
      if (e.key === "Escape") { hideMentions(); return; }
    }
    if (e.key === "Enter" && !e.shiftKey && !e.isComposing) {
      e.preventDefault();
      sendPrompt();
    }
  });
  window.addEventListener("popstate", () => {
    const id = deepLinkSessionId();
    if (id !== state.sessionId) selectSession(id, { push: false });
  });
  $("#interrupt").onclick = async () => {
    if (!state.sessionId) return;
    try {
      await api(`/api/session/${encodeURIComponent(state.sessionId)}/interrupt`,
        { method: "POST", body: {} });
    } catch (e) { errorBanner(e.message); }
  };
  $("#compact").onclick = async () => {
    if (!state.sessionId) return;
    try {
      await api(`/api/session/${encodeURIComponent(state.sessionId)}/compact`,
        { method: "POST", body: {} });
      await loadMessages();
    } catch (e) { errorBanner(e.message); }
  };
  $("#panel-files").onclick = () => loadFilesPanel();
  $("#panel-diff").onclick = loadDiffPanel;
  $("#panel-terminal").onclick = loadTerminalPanel;
  $("#panel-settings").onclick = loadSettingsPanel;
  $("#panel-close").onclick = closePanel;
  $("#panel-body").addEventListener("click", (e) => {
    const row = e.target.closest("[data-file]");
    if (!row) return;
    if (row.dataset.kind === "directory") loadFilesPanel(row.dataset.file);
    else viewFile(row.dataset.file);
  });
  $("#rename").onclick = renameSession;
  $("#fork").onclick = () => forkSession();
  $("#export").onclick = exportSession;
  $("#archive").onclick = archiveSession;
  $("#model").onchange = () => renderVariants();
  $("#attach").onclick = () => $("#attach-input").click();
  $("#attach-input").onchange = (e) => {
    addAttachmentFiles(e.target.files);
    e.target.value = "";
  };
  $("#chips").addEventListener("click", (e) => {
    const remove = e.target.closest("[data-unattach]");
    if (!remove) return;
    state.attachments.splice(Number(remove.dataset.unattach), 1);
    renderChips();
  });
  document.addEventListener("paste", (e) => {
    if (e.clipboardData?.files?.length) addAttachmentFiles(e.clipboardData.files);
  });
  document.addEventListener("dragover", (e) => e.preventDefault());
  document.addEventListener("drop", (e) => {
    e.preventDefault();
    if (e.dataTransfer?.files?.length) addAttachmentFiles(e.dataTransfer.files);
  });
  $("#prompt").addEventListener("input", updateMentions);
  $("#mention-list").addEventListener("mousedown", (e) => {
    const item = e.target.closest("[data-mention]");
    if (item) { e.preventDefault(); pickMention(item.dataset.mention); }
  });
  $("#session-list").addEventListener("click", async (e) => {
    const del = e.target.closest("[data-delete]");
    if (del) {
      e.stopPropagation();
      try {
        await api(`/api/session/${encodeURIComponent(del.dataset.delete)}`, { method: "DELETE" });
        if (state.sessionId === del.dataset.delete) state.sessionId = null;
        await loadSessions();
        renderMessages([]);
      } catch (err) { errorBanner(err.message); }
      return;
    }
    const item = e.target.closest("[data-session]");
    if (item) selectSession(item.dataset.session);
  });
  $("#messages-inner").addEventListener("click", async (e) => {
    const fork = e.target.closest("[data-fork]");
    if (fork) return forkSession(fork.dataset.fork);
    const revert = e.target.closest("[data-revert]");
    if (revert) return stageRevert(revert.dataset.revert);
    const copy = e.target.closest("[data-copy]");
    if (!copy) return;
    try {
      await navigator.clipboard.writeText(copy.dataset.copy);
      copy.textContent = "✓";
      setTimeout(() => { copy.textContent = "copy"; }, 1200);
    } catch { /* clipboard unavailable */ }
  });

  await redeemUrlAuth();
  subscribeEvents();
  try {
    await loadCatalog();
    await loadSessions();
    const linked = deepLinkSessionId();
    if (linked) await selectSession(linked, { push: false });
    else if (state.sessions.length)
      await selectSession(state.sessions[0].id, { push: false });
    else renderMessages([]);
  } catch (e) {
    errorBanner("Could not reach the OpenCode API: " + e.message);
    renderMessages([]);
  }
  $("#prompt").focus();
}

boot();
|webbundle});
    ("icons/icon.svg", {webbundle|<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 64"><rect width="64" height="64" rx="14" fill="#11141a"/><path d="M22 18v28h20V18H22zm6 6h8v16h-8V24z" fill="#f59e0b"/></svg>
|webbundle});
    ("index.html", {webbundle|<!doctype html>
<html lang="en">
  <head>
    <meta charset="utf-8" />
    <meta name="referrer" content="no-referrer" />
    <meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover,interactive-widget=resizes-visual" />
    <meta name="color-scheme" content="light dark" />
    <link rel="manifest" href="/manifest.webmanifest" crossorigin="use-credentials" />
    <link rel="icon" href="/icons/icon.svg" type="image/svg+xml" />
    <meta name="theme-color" media="(prefers-color-scheme: light)" content="#fafafa" />
    <meta name="theme-color" media="(prefers-color-scheme: dark)" content="#080808" />
    <meta name="mobile-web-app-capable" content="yes" />
    <meta name="apple-mobile-web-app-capable" content="yes" />
    <meta name="apple-mobile-web-app-title" content="OpenCode" />
    <meta name="apple-mobile-web-app-status-bar-style" content="black-translucent" />
    <title>OpenCode</title>
    <link rel="stylesheet" href="/assets/app.css" />
  </head>
  <body>
    <div id="root">
      <div class="preload" role="status" aria-live="polite" aria-label="Loading OpenCode">
        <div class="preload-panel">
          <img class="preload-icon" src="/icons/icon.svg" alt="" />
          <p class="preload-title">OpenCode</p>
          <p class="preload-status">Connecting to the local server…</p>
          <div class="preload-bar"><span></span></div>
        </div>
      </div>
    </div>
    <noscript>You need to enable JavaScript to run this app.</noscript>
    <script type="module" src="/assets/app.js"></script>
  </body>
</html>
|webbundle});
    ("manifest.webmanifest", {webbundle|{"background_color":"#fafafa","display":"standalone","display_override":["standalone","minimal-ui"],"icons":[{"purpose":"any","sizes":"any","src":"icons/icon.svg","type":"image/svg+xml"}],"id":"./","name":"OpenCode","orientation":"any","scope":"./","short_name":"OpenCode","shortcuts":[{"name":"New session","short_name":"New","url":"./"}],"start_url":"./","theme_color":"#fafafa","user_preferences":{"color_scheme_dark":{"background_color":"#080808","theme_color":"#080808"}}}|webbundle});
    ("sw.js", {webbundle|// Lite service worker: cache the app shell only. API and event
// traffic is always network; navigations are network-first so a
// new server bundle wins, with the cached shell as offline fallback.
const CACHE = "opencode-web-v1";
const SHELL = ["/", "/index.html", "/assets/app.js", "/assets/app.css",
  "/manifest.webmanifest", "/icons/icon.svg"];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(CACHE).then((cache) => cache.addAll(SHELL))
      .then(() => self.skipWaiting()));
});
self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(
        keys.filter((key) => key !== CACHE).map((key) => caches.delete(key))))
      .then(() => self.clients.claim()));
});
self.addEventListener("fetch", (event) => {
  const url = new URL(event.request.url);
  if (event.request.method !== "GET" || url.origin !== self.location.origin)
    return;
  if (url.pathname.startsWith("/api/") || url.pathname.startsWith("/auth/"))
    return; // live data: network only
  if (event.request.mode === "navigate") {
    event.respondWith(
      fetch(event.request).catch(() => caches.match("/index.html")));
    return;
  }
  if (url.pathname.startsWith("/assets/") || url.pathname.startsWith("/icons/")) {
    event.respondWith(
      caches.match(event.request).then((hit) => hit || fetch(event.request)
        .then((res) => {
          const copy = res.clone();
          caches.open(CACHE).then((cache) => cache.put(event.request, copy));
          return res;
        })));
  }
});
|webbundle});
  ]

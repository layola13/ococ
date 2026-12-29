# Transcript file-path click preview

User addition (2026-12-29, for 0.1.214); not in the original
v2.6.6. File paths in assistant answers are clickable and open
a preview, locally in the TUI or in the browser when the
terminal lives in a web container.

## What paints as a link

- Bare relative paths (`ocb1/deliverables/x/REPORT.md`), bare
  filenames (`speech.mp4`), absolute paths, `~/...` paths,
  markdown link/image targets (`[clip](speech.mp4)`), code
  spans holding exactly one path, and reference-style link
  usages (`[the report][r]`, `[r][]`, `[r]`, images included)
  whose definition (`[r]: path/to/file.md`, optional title,
  destination or title on the next line) names an existing
  file. Definitions are collected over the whole answer
  (first definition wins, labels match case-insensitively
  with whitespace collapsed), so a usage may precede its
  definition and may sit in a heading, list, quote or table
  cell. Table cells link inline, reference, bare and
  code-span paths exactly like prose, with the grid layout
  unchanged.
- Relative paths resolve against the session directory.
- **Only existing regular files paint.** A path-shaped mention
  of a missing file stays plain text (no misleading links);
  `/files <path>` on a missing file shows a visible
  "File not found" toast instead.
- URLs, versions (`1.2.3`) and fenced code never link. An
  undefined reference never links (it conceals as before);
  a definition inside fenced code, an HTML block, a table
  row or a footnote body does not count, and the definition
  line itself stays verbatim and is not clickable.

## Opening a preview

- Mouse: plain click (press+release on the path, no modifiers)
  on the painted path.
- Keyboard: `/files` lists existing files mentioned in this
  conversation, newest first (`j`/`k` + Enter, Esc closes);
  `/files <path>` opens one directly. Leader key: `ctrl+x z`
  (`file.preview` keybind, rebindable; `z` was free in both the
  keybind definitions and the hardcoded palette shortcuts —
  `ctrl+x v` is tabs.toggle).
- Panel keys: `j`/`k`/arrows/PageUp/PageDown scroll, `o` opens
  externally (`xdg-open` / `open` / `start`, failure toasts),
  Esc returns to the conversation untouched.

## Local preview

- Markdown/text/code: structured plain text in a scrollable
  panel (headings and code fences stay recognizable), capped
  at 2 MiB with a truncation note.
- Images: the existing image preview dialog.
- Video/audio/binary: name, path, MIME type and size, with
  external open on `o`.

## Web containers (Google Cloud Shell / Codespaces / Gitpod)

Detection reuses `Image_web_preview` (`CLOUD_SHELL`/`WEB_HOST`,
Codespaces, Gitpod env). On click, only the clicked file is
registered behind a random token and a loopback listener owned
by the TUI process serves it (the TUI and the background serve
are different processes, so a registry in one is invisible to
the other); the panel shows the proxy URL as plain text
(`https://<port>-<WEB_HOST>/file-preview/<id>?token=...` on
Cloud Shell) and also tries to open it. The same route family
answers on the serve port (`/file-preview/...` beside
`/image-preview/...`).

- Markdown renders to HTML, text/code shows as plain text,
  images/videos/audio use the browser's native elements
  (`<video controls>` etc.), binary offers a download.
- Wrong token or unknown id: 403. Extra path segments
  (traversal shapes): 404 — the request never carries a file
  path, only the registered id. Missing file: visible 404.
- Media streams from disk (never whole-file in memory on the
  listener); the raw route refuses files over 512 MiB.
- The image preview dialog likewise registers its shown image
  files in a container and surfaces the gallery URL under the
  image (the earlier auto-URL residual).

## Safety

- Read-only everywhere; only explicitly clicked/registered
  files serve, under a per-preview random token.
- Sensitive files are refused visibly, never shown, locally
  and over the web route: `.env*`, `*.key`, `*.pem`, `*.p12`,
  `id_rsa`/`id_ed25519`/`id_ecdsa`, `.netrc`, `credentials*`,
  and any name containing `secret`, `token`, `password`,
  `passwd`, `private_key`, `api_key`/`apikey`, `access_key`.
  (A bare `.env` mention has no known extension and does not
  paint; `/files .env` shows the refusal.)
- Text cap 2 MiB, media cap 512 MiB, both stated in the UI.

## Residuals

- Reference label matching case-folds ASCII only (CommonMark
  folds Unicode); a definition whose label needs non-ASCII
  case folding to match its usage does not link.
- No OSC8 bytes in the panel: the cell renderer strips them
  (notty cells carry no hyperlink); the plain URL is
  terminal-linkified and app-clickable, matching the existing
  ui/link.tsx handling.
- Browser real-device behavior in actual Cloud Shell /
  Codespaces / Gitpod is unverified; verified with simulated
  env against the loopback listener and the serve route.
- Registrations live for the process lifetime (ids are
  unguessable-token gated); no expiry yet.

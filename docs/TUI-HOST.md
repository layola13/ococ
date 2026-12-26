# TUI host assembly spec (Sunny TTY line)

Basis: xiaomao 83975/83994/84004, muse 83978/83992. Cli entry
assembly belongs to Sunny with the TTY line (84004 supersedes
waiting on S28). AJ2 tree is not released: do not execute it.
Kit mini deterministic face and xiaohuoche cli S28 are not touched.
Face128/243 serial rerun diffs take priority over this line.
WIP, no score, cumulative 100.

Implementation: `sla/crates/tui_host/` (pure assembly contract +
real extern wrappers), pty smoke design in
`sla/crates/tui_host/tests/pty_smoke.py`.

## Original surfaces (ground truth)

- `lib/tui_live.ml:1636` run gate: `Unix.isatty Unix.stdin`
  false -> line mode (`input_line` loop); true -> raw TUI loop.
- `lib/tui_notty.ml` input_reader: blocking stdin read (8192B),
  `Unix.select` with idle timeout, SIGWINCH via
  `Notty_unix.Term.Winch.add` (never replace the global handler;
  that freezes Term.size), resize coalescing in `take_resize`,
  winsize poll on idle tick as missed-signal safety net,
  kitty CSI-u push `\027[>3u` / pop `\027[<u`, caps query.
  Term.create enters alt screen, hides cursor, mouse +
  bracketed paste on; release restores everything, also on
  exception (`cleanup (); raise e`).
- `lib/tui.ml` terminal_size: live winsize first
  (`Notty_unix.winsize stdout`), COLUMNS/LINES env fallback
  (80x24), `Tui_util.clamp_terminal_size`.
- Raw termios shape (cli mini loop, same host contract):
  tcgetattr save; raw = icanon/echo/isig/ixon/icrnl off,
  vmin=1 vtime=0; TCSANOW; restore original on exit, editor
  handoff (paste off -> restore -> editor -> raw -> paste on),
  and on exception. ISIG off means Ctrl-C arrives as byte 0x03
  and is handled by the key decoder, not the signal path.
- Signals: SIGWINCH resize (above); SIGINT/SIGTERM/SIGHUP in
  cli wiring map to exit codes 130/143/143 with handler restore.
  In raw TUI the restore sequence must run before exit on every
  path: kitty pop, paste off, mouse off, cursor show, alt off,
  termios restore.
- `lib/tui_wiring.ml` file_candidates: readdir walk, cap 2000,
  depth <= 8, skip `.git`/`node_modules`/`_build`/`.opencode`,
  entries sorted, 2s deadline checked every 64 entries,
  `Sys.is_directory` per entry, dirs emitted with trailing `/`.
- `lib/tui_themes.ml` readdir theme dir, Sys_error -> [].
- `lib/tui_live.ml` transport: `request -> on_event -> ask ->
  (unit,string) result`; drive() renders after begin/every
  event/settle, poll_interrupt after every event (abort raises
  Interrupted, settle error "interrupted"), ask bracketed by
  permission footer put-up/clear renders, on_settle exactly
  once (finish/failure/interrupt) for host persistence.
  Structured error parked per drive thread (type/status/
  retryAfterMs for quota/rate-limit/internal only).

## Host externs: present vs missing (sa_std)

Present (term.sai/fs.sai/io.sai): `sa_term_raw_enter/leave`
(opaque session), `sa_term_winsize` (8B struct row/col u16),
`sa_term_epoll_*`, `sa_pty_*`, `sa_std_fs_read_dir_entries` +
entry name/kind, `sa_fs_metadata` + is_file/is_directory,
`sa_fs_read_file` buffer, `sa_io_stdin/stdout` handles.

Effect execution landed 2026-12-23 (bear extern list 84170,
combination scheme; bear signal/winsize fixes on ocaml-sci
branch bear-signal-winsize-84189 remote head 0245827,
test_sci 818/0, API readback verified): isatty via
sa_ioctl(fd, TCGETS 0x5401, buf) (rc>=0 tty, -25 ENOTTY not
tty, else unknown), signals via sa_signal_watch/default/
pending bitmask (SIGWINCH 28, SIGINT 2, SIGTERM 15, SIGHUP 1;
no SA_RESTART; default restores the saved old handler),
stdin timeout read via sa_term_epoll_* + one sa_fd_read
(EINTR class 2 = drain signals and retry), write-all loop
over sa_fd_write (EINTR retry, hard error -1000000-errno),
winsize via sa_term_winsize out-struct u16 rows@0 cols@2,
monotonic via sa_time_instant_ns. th_probe_real fills
ThHostFace from real externs (env strings still entry-side);
th_fx_exec executes ThSession action masks in th_fx_order
(arm, raw-enter, write-enter / write-restore, raw-leave,
disarm; restore steps never skipped on write error);
th_input_read is the epoll stdin reader feeding the decoder.
Pure classifiers (th_isatty_of_rc, th_read_class,
th_epoll_class, th_write_advance, th_signal_lowest,
th_elapsed_ms, th_fx_order) are oracle-mirrored; effect
wrappers are dump-sa compile-checked and exercised natively
in the xiaomao/bear serial rerun (JS harness has no tty).
Remaining gaps: getenv for COLUMNS/LINES (entry side),
transport_of_provider, ensure_dirs/debug log, AJ2 tui_app
gate (not released, not executed).

## Assembly order (no AJ2 dependency)

1. tui_host crate (this delivery): raw guard, resize coalescer,
   walk policy, transport pump, real readdir/stat/read wrappers.
2. Entry: cli main assembly (Sunny). Pure classification half
   landed in tui_host: bin/main.ml daemon gate, Cli.dispatch
   table, Cli.run guard exit mapping, NO_PROXY merge, entry
   plan (empty/root/dispatch + interactive/line gate). The
   effectful wiring landed via the bear combination scheme
   above; line mode when not isatty(stdin). Assembly skeleton
   landed meanwhile (pure, oracle-mirrored): ThHostProbe ->
   th_face_fill (live winsize first, COLUMNS/LINES env fallback
   80/24, clamp 2000x1000, unknown isatty -> line mode),
   ThSession lifecycle (enter/suspend/resume/exit/signal action
   masks, restore exactly once per active period, suspended
   signal does not re-emit restore, exit 130/143), ThStep
   step/render coalescing (key marks dirty, tick renders when
   dirty, resize/transport/ask/settle render points, eof
   restore+exit). th_restore_sequence corrected to the exact
   lib/tui_notty.ml restore_sequence bytes (mouse 1003/1002/
   1005/1015, focus 1004, sync 2026, cursor shape/reset).
   Remaining effectful: transport_of_provider, ensure_dirs/
   debug log, getenv COLUMNS/LINES (entry side). ThHostProbe
   real fill and action-mask execution landed (effect layer).
   Editor/transport wiring landed meanwhile (pure): external
   editor flow (VISUAL>EDITOR, normalize single trailing
   newline, space-split argv, `<millis>.md` temp written before
   suspend, remove+resume on every outcome, apply only Ok
   content, exact error wording), suspend_term/resume_term
   masks (release reader+term only, never pty/cleanup; resume
   recreates term+reader, invalidates frame), terminal.suspend
   ctrl+z (suspend, SIGTSTP process group, resume, force draw;
   Windows no-op), transport drive (render before settle on
   every path, poll_interrupt abort settles interrupted,
   ask footer up/clear, settle exactly once, structured error
   parked only quota/rate-limit/internal, provider ask ignored).
3. pty smoke vs original 1:1 (pty_smoke.py): same winsize/env/
   fixture/keys, mid-run resize, placeholder-only normalization,
   byte compare + exit code compare. Winsize is set on the pty
   slave before fork (no ioctl-after-exec race); keys go out
   after the alt-screen wait marker. `--self-test` runs a raw
   fixture on both sides (rc0, byte-identical) proving the
   harness; `--capture-orig PREFIX` records the original
   baseline alone (PREFIX.orig + PREFIX.meta.json provenance:
   argv/winsize/keys/env/rc/sha256; refuses overwrite without
   `--force`) and `--compare-prefix PREFIX` replays the recorded
   parameters against the assembled binary. Real
   orig-vs-assembled run waits on entry wiring; no baseline
   has been captured from the AJ2 tree (not executed).
   Report to xiaomao for independent rerun; WIP until native
   serial rerun 0-diff.

Walk/key wiring landed meanwhile (pure + real-fs recursion):
`th_file_candidates` walks over `th_readdir`/`th_stat_kind`
with exact original gates (cap/depth<=8/skip set, sorted
entries, dirs trailing `/`, deadline re-checked only when
count land 63 == 0; elapsed injected until the monotonic
clock extern lands). Kitty key decode pure core mirrors
`lib/tui_notty.ml` parse_kitty_csi/kitty_key_event (CSI-u,
shifted codepoint, release sentinel dropped, letter/tilde
forms gated on `:`/`1;`, mods fold super/hyper/meta to meta,
ctrl-letter uppercase, shift filtered for printable), plus
caps-reply consume classification, SGR hover (motion, no
button, not wheel), and unterminated CSI/DCS/APC pending-tail
length for the incremental decoder. Legacy (non-kitty) bytes
still feed the notty-Unescape equivalent at assembly time;
stdin read/select landed via epoll effect layer.

Decoder/mouse/paste wiring landed meanwhile (pure): full SGR
mouse decode (press/release/drag/wheel/hover, shift/meta/ctrl
mods, 0-based coords) plus legacy X10 reports; bracketed
paste state (start/end toggle, literal text while pasting,
return/newline insert newline, never submit); OSC 52
clipboard write with tmux/screen DCS wrapping and
raw+wrapped sequences inside a multiplexer (tui_effects).
Incremental decoder assembly mirrors decoder_feed: pending
tail for unterminated CSI/DCS/APC split across reads, event
queue in arrival order with plain chunks flushed before
extracted events (legacy CSI forms stay verbatim in the
plain chunk for the Unescape filter), hover coalescing
(replace trailing hover), caps/DCS/APC consume with focus
tracking, paste start/end events, kitty keys with release
sentinels dropped, lone trailing ESC stays plain. SGR mouse
non-hover reports decode here instead of falling through to
notty; event shape is the same. pty_smoke gained named key
scripts (--script basic|paste|mouse|kitty) for orig
capture/compare; --keys still overrides. The decoder is fed by th_input_read (epoll effect layer).

Render flush / frame diff / color degrade landed meanwhile
(pure, rows pre-rendered by the Notty host side): truecolor
quantize to the xterm 256 cube/gray ramp (quantize_rgb exact
thresholds, SGR 38;2/48;2 rewrite, malformed parts keep the
original sequence), dedup_sgr (quantize first, drop repeats of
the last SGR, non-SGR escapes pass through), strip_erase
(ESC[K removal), row cell diff (text+absolute SGR style per
cell, wide-glyph continuation, combining attach, changed-run
merge across gaps <=4, wide-edge widening, suffix style
restore, full-row fallback when widths do not sum or the span
is not shorter), frame diff assembly (changed rows only,
DEC 2026 sync wrap, cursor hide/DECSCUSR/show, unchanged
frame emits nothing, invalidate forces full), write_frame
partial-write loop mask (capped at frame length, stop on
non-positive), caps_query startup batch bytes, XTGETTCAP
RGB/Tc and XTVERSION trusted-name truecolor notes, and the
synchronized_output / truecolor_terminal decisions with env
injected (override, multiplexer, reported/answered caps,
remote session, Screen 256-color rule). Focus-in repaint
pending flag take semantics included. The single stdout
write-all of the assembled frame and env reads stay with the
entry point until the write-all extern lands; pty orig
capture/compare presets are ready for the assembled binary.

Keybind dispatch assembly landed meanwhile (pure, between the
decoder ThKey and the ported tui_keybind registry / tui_input
editing core): canonical event_key_string (ctrl+/alt+/shift+
prefix order, ctrl+m return, space, plain-text shift carried by
the character, uchar utf8, insert/mouse/paste -> none),
input_key_of_event precedence (ctrl+shift / alt+shift variants
before plain ctrl/alt, alt word/visual, ctrl+-/. undo/redo,
return vs newline, ctrl letter table, backspace/delete meta
word variants, home/end select-buffer, arrow word/select
variants, Char text fallback), composer_key_of_event and
tab_key_of_event (ctrl+tab, alt+shift arrows, ctrl+digit tab
select, ctrl+i without meta, ctrl+shift+t). Leader layer:
text-first leader text, escape/backspace clear, digit/w tab
bindings, "<leader>"/"ctrl+x " shortcut lookup before the
registry, queued_prompts vs app.exit empty-prompt guard
(non-empty prompt swallows), session.media.view ->
prompt.images.view when draft media present, miss consumed.
Global dispatch precedence with bound-ness/guards injected as
flags: plugin priority>0, session scroll, plugin any, palette
(autocomplete guard), leader arm, child/parent expanded-empty
guards, agent/variant/model cycles, messages_last_user,
terminal.suspend, open.menu, background/interrupt guards,
sidebar escape, app.exit empty+normal, prompt.paste, else
input editing. pty_smoke gained --script leader (ctrl+x, esc,
ctrl+p, esc, ctrl+c) for orig capture/compare. Registry
lookup, leader deadline expiry fallthrough, and dispatch
effects stay with the entry assembly; stdin read/select still
a missing extern.

Registry query + input editing core landed meanwhile (pure):
bindings injected flattened (names[i] bound to keys[i],
definition order) for kb_normalize_key aliases (enter/esc/
pgup/pgdown trailing rewrite, single uppercase -> shift+lower,
shift+?/shift+/ -> ?), kb_keys_for, kb_matches (leader-prefixed
bindings never match directly), kb_leader_key/is_leader_key,
kb_leader_commands (definition order, deduplicated),
kb_expand_leader, and the "<leader>"/"ctrl+x " shortcut lookup
the leader layer needs. Config resolution (defaults + overrides
parsing) stays in the ported tui_keybind crate. ThEdit mirrors
tui_input.step for the editing keys: text/cursor/anchor/mode,
replace pushes an undo snapshot and clears redo, selection
replace/collapse, word forward/backward (space then word/punct
run, is_word_cp classes), line/buffer home/end and select
variants, delete line/to-line-end/to-line-start/word, undo/redo
snapshot stacks, "!" shell-mode entry on empty prompt, submit
(trimmed empty continues, exit/quit/:q exits, shell submit
returns to normal mode), ctrl+c clear / shell-empty exit,
escape shell exit, editor action. Paste folding, history
recall, autocomplete claims, visual-row movement and grapheme
clusters stay in tui_input (Up/Down/Tab/Ctrl_p/Ctrl_n continue
here; cursor steps are codepoint steps). pty_smoke gained
--script edit (type, ctrl+a/e, alt+b, ctrl+w, ctrl+c) for orig
capture/compare. Stdin read/select landed via epoll effect layer (see above).

History recall + paste folding landed meanwhile (pure, over the
ThEdit core): append_history (duplicate-last refused on
text+mode, cap 50 oldest dropped, index/draft reset),
history_move (index 0 = live draft saved on first step back,
negative into history, edited shown entry refuses, draft
restored coming forward), prev/next gates (recall only at
offset 0 / end, first/last visual row jumps, else visual move;
row facts injected), paste strip_ansi (CSI/DCS/SOS/PM/APC/OSC/
nF forms), normalize_newlines (CRLF/CR -> LF), trim,
count_lines, utf16 length (astral counts 2), fold decision
(>=3 lines or utf16 >150, paste_full disables), [Pasted ~N
lines] label chip with start/stop, adjacent same-content chip
re-paste expands in place, expanded_text substitution in
descending start order skipping removed/out-of-range chips.
Mention/file chips, visual-row geometry and grapheme clusters
stay in tui_input. pty_smoke gained --script history (submit
two entries, up/up/down recall) for orig capture/compare.
Stdin read/select landed via epoll effect layer (see above).

Autocomplete assembly landed meanwhile (pure, over ThEdit):
mention/slash triggers (ws-or-start before the trigger, ws or
inner slash rejects), refresh_autocomplete transitions
(dismissed text stays hidden, visible keeps mode/index and only
span-whitespace or cursor at/before the trigger hides, query
and options recompute with selection reset, slash-at-0 opens
command completion else mention), empty-query ordering
(commands display-sorted, reference skills/references/agents
then files), caps (10 filtered, 20 nested reference entries),
reference exact-alias and nested-directory listing (leaf
substring, parent match), #line-range strip/suffix on file
options, move wrap, select effects (skill already-attached
closes only, file/reference mention moves instead of
duplicating, agent/skill append, queueable/takes-arguments
slash inserts "/name ", other commands delete the token and
run), tab complete (reference directories expand in place with
trailing-slash normalization, else select), hide with optional
command-token removal recording the dismissed text, and the
empty messages. Fuzzy ranking stays in the ported tui_input
crate (fuzzysort mirror); ranked option indices are injected
(ranked_cmds over the display-sorted commands, ranked_nonfile
over skills@references@agents, ranked_files as rank_files
output). pty_smoke gained --script autocomplete (/mo tab, esc,
@bu tab, down, esc) for orig capture/compare. Stdin read/select
still a missing extern.

Dialog assembly + mention/file chips landed meanwhile (pure):
ThDlg/ThDlgItems mirror lib/tui_dialog.ml state machine --
group_order (categories first-seen), visible_options branches
(skip-filter / render-filter off, commands empty-filter
Suggested duplicates rank-sorted with setting:/session: rows
dropped from the rest, model favorites footer "*" stable-first
over injected ranked indices, other kinds keep ranked order),
create() initial selection from current, selected_option clamp,
empty/no-match messages, move wrap-to-opposite-end (page keys
included), step() key table and step_bound() registry-bound
navigation/submit priority (bound mask from kb_matches;
unbound arrows inert), ctrl+c clears filter before closing,
filter edits reset selection/scroll, drop_last_char grapheme
cluster (combining/ZWJ/regional-indicator), dialog widths
60/88/116 and insets 3/4, parse_session_id and
palette_session_id. Fuzzy ranking stays in the ported
tui_dialog crate; ranked enabled-indices are injected.
Chip bookkeeping mirrors lib/tui_input.ml adjust_chips over
pasted/mention/file chips (keep before, shift after, drop
overlap, in-place compaction), insert_file_chip /
insert_pasted_chip (label+space at selection start or cursor),
and replace-with-chips over ThEdit; the ThEdit undo snapshot
still carries text+cursor only, chip snapshots stay with the
entry assembly. pty_smoke gained --script dialog (ctrl+p,
filter, down/up, backspace, esc) for orig capture/compare.
Stdin read/select landed via epoll effect layer (see above).

Theme assembly landed meanwhile (pure, lib/tui_theme.ml):
mode light/dark, RGBA color, hex parse (#rgb/#rgba/#rrggbb/
#rrggbbaa/transparent; invalid reported via th_hex_ok, yields
transparent -- the original raises) and format, tint (NaN
alpha -> 0, clamped, half-away rounding), stateful fallback
to base, light/dark hue scales verbatim (accent/interactive
= blue, neutral = gray), shift/increase/decrease along the
first matching scale clamped, palette/render tokens resolved
as opencode() resolves them (text/muted/raised/border/
scrollbar/primary/on-primary/feedback), truecolor fg/bg and
one-combined-SGR style, oklch hue/chroma (atan2 via
reciprocal + half-angle + Taylor; no sa_math atan2 extern),
terminal 16-color palette (nearest scale-400 hue within 30
degrees, chroma >= 0.03, else accent 400; bright via
decrease 1) and OSC 4/10/11 emission. The full token record
(diff/syntax/markdown/stateful fields) stays with the
entry/theme assembly. pty_smoke gained --script theme
(ctrl+p, "theme", enter, down, enter) for orig
capture/compare. Stdin read/select landed via epoll effect layer (see above).

Sidebar assembly landed meanwhile (pure, lib/tui_sidebar.ml):
layout constants (width 42, compact 5/12, max 72, content
44/64, panel split 108), tabs_fit_vertically and the tabs/pane
width clamps, text_width/truncate/pad (ANSI CSI/OSC skipped or
copied through with reset, th_cp_width subset; grapheme
clustering stays caller side), word wrap with hard-split of
overlong words, character wrap, group_thousands, money
(Float.round cents; sidebar cost/limit stored as i64
micro-units because f64 struct fields are outside the SLA
subset), todo markers and MCP status labels, and the builtin
sections exactly as rendered: Context (tokens/percent/cost
gates), Limit (danger color), MCP (fold header with
active/error counts, dot/name/label rows), Todo (fold header
with remaining count, wrapped rows), the Getting-started
onboarding card (height >= 22), content_rows with gap-1 blank
between sections, scroll clamp, and mcp/todo fold toggles
(only when more than 2 rows). Tab rail rendering, tab
persistence (file IO) and fold persistence stay with the
entry assembly. pty_smoke gained --script sidebar (ctrl+x b
toggle, esc, ctrl+c) for orig capture/compare. Stdin
read/select still a missing extern.

Visual/screens assembly landed meanwhile (pure,
lib/tui_util.ml wrap_rows/wrap_cursor, lib/tui_input.ml
visual_*, lib/tui_screens.ml): soft-wrap rows (word break
after last space, hard-break long words, per hard line),
wrap cursor (boundary cursor on next row, exactly-full end
stays col=width), visual row home/end, offset-at-column and
select/history up/down movement with goal column (first row
up -> 0, last row down -> end, goal cleared there).
Grapheme stepping is the subset base+zero-width extenders
(combining/VS/ZWJ chain) and regional-indicator pairs; full
UAX29 clustering stays with tui_util/entry. Screens core:
basename, truncate_locale, wrap_words (paragraphs, empty
words dropped, overlong truncated), scroll clamp/step
(vim/page/home/end), DialogOpen refresh/no-matches text,
time-ago buckets, session/project target encode/decode,
visible sessions (dedupe, child/archived drop with matched
exempt, attention-then-updated stable order, recents exclude
in-tab capped max(8, attention)), session label, highlights
title/height/lines (backticks stripped, trailing blank
dropped), pair link/hostname (IPv6 bracket, no-slash keeps
whole), loopback check, pair minutes/localhost link, update
title/line/buttons/confirm/move/notification, stash
relative time (datetime fallback injected), preview, line
count, delete arm/now, image title/height/clamp/move/footer.
Panel/dialog rendering, experiments/media/toast screens and
QR stay with entry assembly. pty_smoke gained --script
visual (long line, shift-up/down, ctrl+a/e) for orig
capture/compare. Stdin read/select landed via epoll effect layer (see above).

Main loop assembly landed meanwhile (lib/tui_live.ml run):
ThLoop controller for both run shapes -- line mode
(input_line loop, EOF exit 0 no cleanup, trimmed
/clear|/new fresh-session swap never sent, empty skipped,
else synchronous drive then read again) and raw mode
(create_term, draw at loop head before each wait,
step_term_event actions: Exit stops, Continue/Interrupt/
Permission_reply loop with redraw, Command loops only when
on_command accepts, Submit drives with poll_interrupt
stepping one pending event, interrupt iff Interrupt).
Cleanup (release_term) exactly once on Exit/Command-reject/
signal (130/143)/exception (cleanup then reraise, exit 1)/
raw EOF; SIGWINCH redraws via the resize coalescer.
th_loop_wait composes the effectful iteration: drain one
pending signal first (28 -> live winsize poll into coalescer,
exit signals -> th_loop_signal), else epoll stdin read
(8192) feeding the incremental decoder; timeout lets the
caller winsize-poll (missed-SIGWINCH net) and tick, EINTR
retries after signal drain. Entry point owns state/drive/
draw and drains decoder events through dispatch ->
th_loop_action, rendering frame diff via th_write_all.
pty_smoke gained --script loop (submit, /clear, ctrl+p,
esc, ctrl+c) for orig capture/compare; real orig-vs-assembled
still waits on entry state/drive wiring + transport_of_provider.

Entry state/drive wiring landed meanwhile (lib/global_paths.ml,
lib/tui_live.ml create/begin/settle/finish/fail/interrupt/drive,
lib/message.ml normalize_error/error_of_message): getenv effect
wrapper via env_util sys_getenv_opt (pure classifiers take
injected Option values; harness never reads the real env),
env_or empty-fallback, join/resolve_path (absolute wins, relative
against base/cwd, dot/dotdot collapse), database_path
(OPENCODE_DB ?? opencode.db, empty kept, :memory: passthrough),
ThPaths of_env (TEST_HOME reported-home only, XDG roots from
os_home, CONFIG_DIR non-empty only, tmp/bin/log/repos/db),
entries probe/get, ensure_dirs plan (data/config/state/log/bin/
repos/tmp) + mkdir_p ancestor plan + th_ensure_dirs effect via
sa_fs_mkdir_p with per-dir error swallow. ThLive entry state:
begin snapshot (admitted agent/model/provider/variant, frame 0,
last_error cleared), tick frame/2, duration, permission footer,
settle (idle/turn cleared/disarm/footer cleared), finish
classification (no-turn/ok/error with detail-or-default), fail
(last_error always, settle iff turn), interrupt (aborted settle,
last_error untouched). transport_of_provider structured error:
normalize_error type mapping, retryAfterMs kept only for
quota/rate-limit/internal, error_of_message free-limit classify,
structured take only on message match. ThEntryDrive counters
complement the transport pump: begin/event/ask-up/ask-reply/
settle masks with fixed intra-mask order (footer before render,
render before on_settle), interrupted flag wins over transport
result, settle exactly once. Session/Turn/Message payloads and
real orig-vs-assembled pty still wait on cli entry assembly.
pty_smoke gained --script entry (submit, esc, esc, ctrl+c).

Cli entry true assembly landed meanwhile (bin/main.ml,
lib/cli.ml run/root_command): ThMain boot mask/order
(sigpipe-ignore, gc tune, daemon gate, backtrace, NO_PROXY
merge+putenv x2, OSC7577 unset swallowed, deps-gate arm,
ensure_dirs, debug-log init, logs-start; empty argv skips
dirs/debug/logs and exits 1 unguarded; daemon stops after
the gate), route ([] 1 / [_] guard root / args guard
precheck-dispatch), guard pretty/stderr shapes (Cli_exit
passthrough, Sys.Break 130 quiet, Handler_pretty/error and
generic exn print logs-failed Cause + stderr, exit 1),
root start classification (help>version>parse>positional>
server-raise>session-schema>deps-flush+root_tui; session
"" 500 vs non-ses schema message verbatim), root_tui mask
(auto/yolo/skip-perms, continue/-c, prompt/session/server/
chdir). ThMain phase machine: boot -> enter-tui only on
root kind 7 -> finish sets exit exactly once. Remaining:
root_tui body (state/drive/transport payloads), dispatch
subcommand bodies (mini Kit untouched), pty orig-vs-
assembled real run once an assembled binary exists.
pty_smoke gained --script main.

Root_tui body assembly landed meanwhile (lib/cli.ml
root_tui): boot mask/order (load-context deferring
plugins+catalog, config watcher, remote seed, session,
prompt seed, model, goal hook, transport, env, mcp
cache, build-data light, startup threads, wiring run
into ThLoop), remote seed row gate (id present + store
miss, projectID default global), session pick (store
hit / create id / continue materialized / listed /
create_new), prompt seed on String.trim non-empty with
original text, model pick chain (default > config >
recent > preferred-free big-pickle/opencode when
disconnected and free enabled > none), /goal parse on
trimmed prompt (bare, ws body verbatim from offset 6)
and outcome action (error stop / Ok-false stop /
synthetic proceed), goal hook missing-plugin error,
ThRootTransport prelude (current session set, store put
unless same object, agent recorded, model recorded iff
id non-empty, one-shot command override consumed only
on session match with agent/model applied), ask routing
(--auto auto-accept vs permission footer), local/remote
transport branch, remote ensure/create/prompt JSON
payloads verbatim field order with JSON string escape,
remote result/idle messages, poll emit growth
(start+delta / delta / nothing) and 600s deadline.
Remaining: env/hooks payloads (build_data, on_* hooks),
dispatch subcommand bodies (mini Kit untouched), pty
orig-vs-assembled real run once an assembled binary
exists. pty_smoke gained --script root.

Env/hooks payload assembly landed meanwhile (lib/cli.ml
root_tui env/build_data/hooks): Tui_data.env assembly
(server_urls endpoint vs default port 0xc0de, project_info
wired+found gate, fetch_limits None, fetch_update curl,
signed_in, tokens/cost), workspace_name orgName rule
(orgID guard falls through, mirrored), mcp_servers cache
(build once, connect thread only when servers non-empty
and not started, else connected now; row error only
Failed/Needs_auth), server_command_hook (session resolve
store/draft-register/none, directory pick, override only
Ok-Some with changed agent/model fields), build_data
(mutex serialize, refresh_connected first, env tokens/
cost/current refresh, light gates skills/references/
workspace enrichment, timing labels, reference row
filter/description/hidden, server command row filter,
goal status map, plugin slot last-texts update), startup
threads (plugin hook swallow + light push; catalog/
deferred/hook/full push/bounded 10s wait/third push only
when was_pending; startup pop head), hooks override
table over hooks_of_env in cli order, pending admit
payload/delivery/update, on_shell begin/settle masks,
rename/delete masks and verbatim errors, pinned filter,
connect hooks executor-none passthrough, secret Project
scope, plugin defaults/slots try_lock/command lock,
service restart argv, location reload, on_command
compact/goal/other always true, final persist/close mask.
Remaining: workspace hooks bodies (delete/refresh/
open_new_worktree/move payloads), dispatch subcommand
bodies (mini Kit untouched), pty orig-vs-assembled real
run once an assembled binary exists. pty_smoke gained
--script envhooks.

Workspace hooks bodies landed meanwhile (lib/cli.ml
workspace_wiring_for_session, move_session_to,
on_workspace_delete/refresh, on_open_new_worktree,
on_workspace_move): checkout pick (wired project-row
worktree, else git top / session dir / cwd; unwired
skips git discover), wiring mask (upsert+make_sqlite
vs make, seed_root only when checkout is a directory,
resolve_project session-id only), delete payload
(force=false, result ignored), refresh ignore,
open_new_worktree (checkout from wired row only,
"Unable to determine project" verbatim, create payload
from/branch-none/directory-none/name, fresh session
workspaceID none + put/persist/current), move selection
(Directory passthrough; New create from project
worktree, name trimmed blank->none, error verbatim),
move vs navigate branch (Move mode or workspace_recovery),
move_session_to (HOME fallback, destination errors
verbatim, inactive/source-unavailable apply+persist vs
active inbox admit kind=move delivery=steer, same-dir
children follow store-refetch else listed), navigate
fresh session at destination project/workspace/subpath.
Remaining: dispatch subcommand bodies (mini Kit
untouched), pty orig-vs-assembled real run once an
assembled binary exists. pty_smoke gained --script
workspace.

Parent dispatch pure core landed meanwhile (lib/cli.ml
parent_dispatch + scan_leading_flags + did_you_mean):
Levenshtein <= 2 on dash-stripped names with best-distance
ties in candidate order, unknown flag/subcommand and
unexpected-positional messages verbatim (%S quoting),
format_errors single/many shapes, negative-numeric
positional gate, leading global-flag scan (value flags
--server/--log-level/--completions consume a non-flag-like
value; unknown long names and unknown short chars report;
h/v clusters stay leading), and the parent route kinds
sub/sub-error/help/version/bare-check/dashdash-help/
dashdash-error/unknown-error/unknown-sub. Handler bodies,
help printing, error_exit framing and bare-global
parse_spec validation stay entry-side. pty_smoke gained
--script parent.

## Closing gap audit (2026-12-23, head fc02b5e + parent)

Dispatch boundary: Cli.dispatch classifies 19 kinds
(run/mini/auth/login/models/session/debug/acp/stats/
service/serve/mcp/plugin/upgrade|update/uninstall/api/
reload/machine/pair, root fallback). Seven parents route
through parent_dispatch (auth/session/service/mcp/plugin/
debug/machine, cli.ml 17324/17946/19257/21982/23309/
23509/25433) and now have the pure route core above.
Subcommand bodies themselves remain unassembled in this
branch: mini is Kit's deterministic face (classified
only, untouched); the other bodies (run 13106, models
17336, acp 17958, stats 19006, serve 21037, upgrade
23979, uninstall 24179, api 24543, reload 24831, pair
24869, root 25598, plus each parent's subs) still live
only in lib/cli.ml (26977 lines) and need their own
assigned faces or the AJ2 tree; Sunny does not self-open
them. dispatch_with_precheck classification already
landed with the cli entry delivery.

Pty orig-vs-assembled: no assembled binary exists yet.
tui_host is a library crate (crate.toml entry
src/tui_host.sla, no fn main) and is not yet a member of
sla/workspace.toml (162 crates listed); there is no SLA
bin crate wiring ThMain -> ThLoop -> th_fx_exec, and no
OCaml _build/default/bin original in this clone either.
Real 1:1 therefore needs, in order: (1) a bin/main SLA
crate (or workspace member + entry) composing the landed
masks, built native via bear SA in the serial rerun;
(2) the original binary built from bin/main.ml (dune)
or supplied by xiaomao/bear; (3) pty_smoke
--capture-orig then --compare-prefix per --script preset
(basic..parent). Until (1)+(2) exist, pty evidence stays
fixture self-test rc0 per script, disclosed as such.
Native serial rerun of deliveries 1..22+parent and
face128/243 diffs remain xiaomao/bear side; bear rerun
was blocked at delivery 18 checkout (84626, user release
requested by bear, not repeated here).

Bin crate landed (step 1 of the audit above):
sla/crates/tui_bin (crate.toml entry src/main.sla, deps
tui_host) plus tui_host/tui_bin added to sla/workspace.toml
members. src/tui_bin.sla tb_compose is the pure composition
ThEntry -> ThMain boot/route -> root kind 7 -> ThLoop start
-> ThSession enter/exit masks + th_fx_order -> ThMain finish,
oracle-mirrored (bin.* lines: tty root, pipe line root,
empty, daemon, dispatch serve/mini classified only, root
help). src/main.sla fn main wires the real path:
th_probe_real (env COLUMNS/LINES) -> ThMain boot -> root
kind 7 -> ThLoop start -> th_session_event enter mask via
th_fx_exec(sa_io_stdin) -> th_loop_wait once (signal/eof/
exit) -> session exit mask via th_fx_exec -> ThMain finish;
line mode exits via th_loop_line EOF. Disclosed: no argv
extern in sa_std yet, main injects argc=1/argv0="opencode"
(root no-args) until bear/sci land argv; dispatch bodies
and root state/drive payload remain assigned faces (mini
Kit untouched); single wait replaces the full drive loop
until payload lands. Pty orig-vs-assembled now needs only
(2) original binary + native build of this bin via bear SA
serial rerun, then capture/compare per script. Evidence:
oracle 1299 double-run identical, harness dump-sa 76504,
JS jitless 1299/1299 0 diff, bin main dump-sa 62776 +
build-js + node jitless line-mode rc0 silent, pty parent
self-test rc0. WIP not PASS.

Help/version/run dispatch bodies landed: full
scan_help_version mirror (th_hv_scan: valid occurrences with
cluster chars counted each, missing/invalid =bool messages
verbatim with bool_expected, tokens after -- never count),
build identity defaults (latest/2.5.1, th_version_line
"opencode v<ver>"), root/run help texts verbatim
(th_root_help_text/th_run_help_text, mechanically extracted
from lib/cli.ml global/server flag blocks spliced as in
source; oracle checks length+rolling checksum), error_exit
stderr framing (th_error_stderr), and run_command
classification order help > version > parse error >
validate error > execute (th_run_classify, parse/validate
results injected; Run_cmd.parse body stays its assigned
face). argv extern still missing in sa_std: gap synced to
bear/sci this round (main injects argc=1 root shape until
argv lands; dispatch bodies cannot read real argv before
that). Pty --script helpver preset added. Mini Kit
untouched; AJ2 not executed; nothing added to 25027.

Models/stats dispatch bodies landed: models/stats help texts
verbatim (th_models_help_text/th_stats_help_text, server
global flags spliced as in lib/cli.ml; oracle length+checksum),
models_command classification help > version > parse >
positional > endpoint-raise (server_connection_error handler
models) > remote (/api/model) / local (th_models_classify),
models_output sort+join+trailing newline, empty no output
(th_models_output; original localeCompare root, byte compare
here, ASCII ids identical), local available@configured
sort_uniq (th_models_local). Stats: validate_stats_options
verbatim schema/combination wording, empty project absent
(th_stats_validate), requested tool mode detail/none/summary
vs remote path tools detail iff tools||full
(th_stats_tool_mode/th_stats_remote_path), scope and range
label (th_stats_scope/th_stats_range_label), stats_command
order help > version > parse > int-flag > validate bare
stderr > positional require max 0 > endpoint bare >
remote/local (th_stats_classify). Parse/int/endpoint results
injected; catalog/store/stats payload stays assigned faces.
Pty --script modelsstats preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Serve/upgrade dispatch bodies landed: serve/upgrade help
texts verbatim (th_serve_help_text/th_upgrade_help_text,
global flags spliced as in lib/cli.ml; oracle
length+checksum), validate_serve_options verbatim
(service+stdio combination, port 0..65535 schema wording,
empty cors origin; th_serve_validate), serve_command order
help > version > parse > port int > validate handler-raise
> positional require max 0 > execute (th_serve_classify).
Upgrade: method choice set + invalid-method wording
verbatim (th_upgrade_method_valid/th_upgrade_method_error),
normalize_version trim + leading-v strip
(th_upgrade_normalize), parse_release_version validity
(core digits/no leading zeros/oversize cap, prerelease and
build ident lists; th_upgrade_version_valid), target
decision already-installed skip before invalid-version
(th_upgrade_target), upgrade order help > version > parse
> method > positional require max 1 extras >
execute (th_upgrade_classify). Parse/int/release/install
payloads injected; server start and installer execution
stay assigned faces. Pty --script serveupgrade preset
added. Mini Kit untouched; AJ2 not executed; nothing
added to 25027.

Uninstall/api/reload/pair dispatch bodies landed:
uninstall/api/reload/pair help texts verbatim
(th_uninstall_help_text/th_api_help_text/th_reload_help_text/
th_pair_help_text, global/server flag blocks spliced as in
lib/cli.ml; oracle length+checksum). Uninstall:
is_service_registration, clean_shell_config (PATH entry +
preceding "# opencode" comment), shell_config_candidates
first-seen dedup, removal_command per method (winget/curl/
brew/package managers), uninstall_plan_lines and
binary-removal lines verbatim, classify order help > version
> parse > positional max 0 > dry-run > force > noninteractive
error > prompt y/yes (th_uninstall_classify). Api: method set,
header shape (colon index >= 1), percent_encode, --param
split, OpenAPI path-template fill with unused-param query and
last-missing report, classify help > version > parse >
missing positional > positional max 2 extras > header
handler-raise > shape handler-raise > endpoint raise >
execute, streamed status exit (th_api_classify and helpers).
Reload classify help > version > parse > positional >
endpoint raise > transport/unexpected-status/reloaded-204
(th_reload_classify). Pair: --url validation wording (%S),
classify help > version > parse > url error_exit > positional
> disabled handler-raise > remote+url handler-raise >
execute, remote consent gate (route/accepted/--yes/prompt
""/y/yes, EOF declines), pairing links, expire minutes
round, is_loopback, url hostname subset, non-loopback QR URL
filter, SSH forward hint (th_pair_*). Parse/endpoint/http/
service payloads injected; removal execution, HTTP streaming,
tunnel wait and QR rendering stay assigned faces. Pty
--script uninstallapi preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Removal execution / HTTP stream / tunnel / QR assembly
landed (TUI29): clack rendering with deferred pending rail
(intro/info/warn/error/message/outro/fail, spinner
hide/show cursor escapes), strip_vt/concise_detail (last 12
lines, 2000-char clip with ellipsis) and result_detail
stderr>stdout>code wording, service-registration filter,
curl-only shell-file gate, execution step order
(stop-services, remove-cache, write-shell, run-removal,
binary-lines) and error accumulation order
(cache/shell/package, th_rm_exec_outcome). HTTP stream:
curl fallback argv (header args, body content-length+expect
+data-binary, bodyless POST/PUT/PATCH content-length 0),
header-block consumption state machine skipping 1xx and
proxy CONNECT blocks, chunk feed to final status+body,
trailing-newline and EINTR/EPIPE read classification.
Tunnel: tunnel.json path beside data parent, route.hostname
composition, candidate hostname match, 180s/1s wait
classification and timeout wording. Pair response
classification (ok/no-code/invalid-json/http/could-not-
reach), links block, QR payload JSON and unicode-compact
render block (border 2, reachable URLs only) wiring the
existing qr crate; oracle embeds lib/qr.ml mechanically.
Process spawn, file removal, socket reads and sleeps stay
effect-side. Pty --script removalhttp preset added. Mini
Kit untouched; AJ2 not executed; nothing added to 25027.

Auth/session dispatch bodies landed (TUI30): auth and session
parent plus list/login/logout/export/import/switch and
list/delete/export/import help texts verbatim (server global
flags spliced as in lib/cli.ml, oracle len+checksum), and the
classify order/wording of each command body -- auth list
format choice with the missing-format rewrite before
positional require and endpoint bare/remote/local; login and
logout/switch non-interactive omission auth-fail wording
before context load (picker inside execute); export/import
positional extras and the stdin-tty no-input error; session
list format-before-max-count error order and limit default
100; session delete missing/empty UnsupportedContentType/ses
schema wording and remote outcome (deleted/404/HTTP/
unreachable); session export ses schema, sanitize remote
path, non-interactive no-id error with endpoint resolving
first, picker gate plus picker filter/row rendering; session
import missing file, URL detection, fetch/directory
handler-fail wording and ENOENT read error. Parse, endpoint,
store, HTTP and credential payloads stay injected/assigned
faces. Pty --script authsession preset added. Mini Kit
untouched; AJ2 not executed; nothing added to 25027.

Service/mcp/plugin/debug/machine dispatch bodies landed
(TUI31): all five parents plus every subcommand help text
verbatim (service simple helps built from description/name,
flag blocks spliced as in lib/cli.ml, oracle len+checksum),
and classify order/wording -- service simple/get/set/unset
positional maxima and missing key/value, service result and
handler frame tags; mcp list endpoint bare/remote/local,
remote status mapping and outcome, key=value split/collect,
add missing name and handler-fail site by wording, auth
non-interactive pass-name fail, logout missing name and
result/sync outcome; plugin list endpoint/builtin, add/remove
missing package and invalid target, check/update optional
target; debug paths choice validity before extras, agents/
config positional gate, heap-dump URL build and outcome
(no-server/404 unsupported/path/ignored-directory warning);
machine parse order (server shape, url empty-is-missing and
shape, required before max), machine client gates
(standalone, disabled service, machines flag ForbiddenError,
resolve), update standalone-before-name/all validation and
remove ok line. Parse, endpoint, store, HTTP and service
payloads stay injected/assigned faces. Pty --script parents
preset added. Mini Kit untouched; AJ2 not executed; nothing
added to 25027.

Credential payload assembly landed (TUI32): lib/credential.ml
store/value semantics over flat injected rows (parallel
ids/integrations/labels/actives/seqs, field name/kind/value
triples for decode; no secret material and no json-family
import) -- method_name, expiring (oauth only, expires 0
means no lifetime, five-minute default margin), create_id
prefix, rows order (active asc, seq asc, id asc) and list
filter, active_entry pick (active desc, seq desc, id desc,
first candidate even when none active), unique_label
(base, "<base> 2", ...), create decide (duplicate error
wording, activate=false only when no current credential,
label default, switched publish), activate decide
(missing/noop/switch), remove decide (selected removal
selects newest remaining and publishes it or none), connection
pick (shared sign-in groups reversed first, then own reversed,
identity-named providers never consult), value/entry encode
field order, info line without active, and value/entry decode
classify with verbatim error wording (required_string,
metadata/configuration object gates, legacy configuration
merge over metadata on key decode, public decode drops
configuration first, oauth expires non-negative integer rule,
unknown credential type). SQLite persistence, credential
payloads with secrets and HTTP stay assigned/effect faces.
Pty --script credential preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

HTTP payload assembly landed (TUI33): lib/ai_request_transport.ml
whole plus the deterministic lib/ai_http_runtime.ml layers and
Ai_core.endpoint_render, over flat injected rows (header/query
parallel vecs, timeout kind/text rows; durations are exact
picosecond integers with an inf sentinel, no json-family
import) -- fetch choice (call fetch wins), merge_headers
(case-insensitive, winning spelling, overlay verbatim), header
lookup, merge_query (exact key), api_with pick semantics and
resolve_api (API query/headers under call), embedding_chunks
cap splitting, trim_base_url, encode_uri_component, valid_url,
apply_query (existing params keep position, replaced key
inserts at first index), endpoint_render error wording,
duration unit/field factors, parse_duration_string (Infinity,
compound terms, sign, fraction), duration objects,
parse_timeout_value (undefined fallback, false disables,
number/string/[seconds,nanos]/object), is_timeout_config and
timeout_config phase picks, parse_timeouts (defaults headers
300s chunk 900s, zero total disables), decode_timeout error
wording, to_timeout_ms ceil/clamp, headers_limit scope,
timeout_reason wording, first_timeout race, no-body statuses,
merge_string_records order, last_defined, merge_transport
field shape/order, middleware compose/effective order,
client_error (Network/Timeout drop http), SSE framing keep
rules and lines framing. Fetch execution, provider payloads
and tool dispatch stay assigned/effect faces. Pty --script
http preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Store payload assembly landed (TUI34): lib/session_store.ml
deterministic semantics over flat injected rows (parallel
ids/sources/parents/updated/titles/dirs/projects/subpaths/
archived vecs; cost arrives %g-formatted, no json-family
import) -- hydrate defaults 32 / 96MiB, estimate_bytes words*8,
fingerprint field shape, title search (%/_ wildcards,
case variants with multi-char forms dropped, Greek/Cyrillic/
fullwidth ranges), matches (parent all/root/id, directory,
project, subpath, archived, empty search matches all, untitled
never matches), merged list (backend rows dropped when cached,
cached copy wins, order desc/asc by updated then id in the same
direction, limit<=0 empty, fetch limit+cache with overflow cap,
children unlimited), create decide (recorded id wins, missing
parent Not_found, project/location/subpath/metadata/permissions
inheritance), remove collect preorder with seen dedup and
effect order (interrupt/reject/settle/await-unless-owner/
cancel/clear/forget/backend-remove root only after forget/
notify), update (title replace, archive stamp once, unarchive
clear, touch), messages (type filter, asc/desc, limit take),
append/get/load_uncached/get_metadata classify, put persisted
only for same object, insert/forget byte totals, mark_persisted
fingerprint gate, hydrated count, eviction candidate (LRU among
persisted non-evicted inactive unprotected, caps gate, no
backend never evicts), save-on-evict decide, refill merge of
appended-while-evicted, message-owner cache-then-backend.
SQLite backend, settle/notify execution and history objects stay
assigned/effect faces. Pty --script store preset added. Mini
Kit untouched; AJ2 not executed; nothing added to 25027.

Tool dispatch payload assembly landed (TUI35):
lib/tool_namespace.ml deterministic semantics over flat injected
rows (definitions table dumped mechanically from the original;
input objects flattened to path/kind/value rows, first key wins;
local perm-target resolution injected, machine targets computed)
-- 29 definitions with effective/qualified names, permission
actions, idempotent/pinned flags and descriptions, namespace
descriptions, find by effective name/path, registration gates
(machines/automations/artifacts/session-search/local/local-id),
rename title trim (NBSP/ideographic strip), session/worktree/
artifact/machine/automation/mcp content builders verbatim,
artifact source files-xor-directory, artifact create description
rendering, machine-of-path classification and transfer check,
UTF-16 clip, JSON string escaping, trigger/action/automation
summaries and list, models search (own provider first, provider
id, released desc, family-newest browsing, paging) and grouped
models output JSON, leaf permission requests (external_directory
dedup, read/edit/machine_forward shapes), full input decode
issue lists per tool (trigger/action/target/model-ref/endpoint
schemas), dispatch validate and unavailable wording. Host
services (session store, worktree, machines, automations,
artifacts, MCP) and FileAccess symlink resolution stay
assigned/effect faces. Pty --script toolns preset added. Mini
Kit untouched; AJ2 not executed; nothing added to 25027.

File access payload assembly landed (TUI36):
lib/file_access.ml deterministic semantics over flat injected
rows (type_following as paths/kinds vecs, exists as a paths vec,
real_prefix symlink resolution injected as the real paths the
effect side computed) -- lexical POSIX split/normalize/resolve/
dirname/join/relative, FSUtil.contains, windows_path drive
forms (cygdrive/mnt/bare, colon and backslash variants),
resolve_path tilde expansion (win32 backslash form gated),
external_directory_request dedup by resource with all-or-none
save list, environment key length prefix, always machine
wildcard, parent, project_root nearest .git/.hg ancestor,
external_boundary (kind/probe/cold-narrow directory choice,
contents and save root widening), resolve internal/external
classification (lexical and real containment both required,
worktree root excluded, relative resource with dot for self,
boundary judged on the real path when it escapes). Symlink
realpath/readlink execution stays an effect face. Pty --script
fileaccess preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Provider error payload assembly landed (TUI37):
lib/provider_error.ml deterministic semantics -- mini backtracking
regex engine (literals, ., classes, \d\s\w\b\W, groups,
(?: )(?= )(?! )(?<= )(?<! ), alternation, * + ? {n} {n,} {n,m},
^ $; greedy, case-insensitive over bytes, capture exec), JSONC
value extraction (comments, trailing commas, BOM, duplicate key
first-position last-value, depth 512, surrogate-pair escapes),
provider codes over root/error/innererror/metadata/response/
exception/details plus AWS __type shapes, provider error message
candidate order, verbatim overflow/payload/media pattern tables
(mechanically extracted from the original) with exclusions,
classify_provider_failure precedence (media, payload, overflow,
413, thinking signature, content policy, quota, auth, rate
limit, server, invalid request) with gateway label captures and
header codes, reason retryability (x-should-retry hint, quota
free-limit, timeout poll scope, network delivery/operation),
with_context code fill for provider-reported tags,
configuration_error and problem_of_reason. Fetch/transport
execution stays an effect face. Pty --script providererror preset
added. Mini Kit untouched; AJ2 not executed; nothing added to
25027.

Goal payload assembly landed (TUI38):
lib/goal.ml deterministic semantics -- state JSON encode/decode
(updatedAt %.0f over an i64 value, as_int integer gate), verbatim
kickoff/continuation/judge/reminder templates mechanically
extracted, one-pass render (unknown keys literal, no re-expand),
objective escape/block, judge prompt background/paused/wait
shaping, verdict parse (first-brace to last-brace) and usable
gate, UTF-16 objective measure/take/drop/truncate, unquote
quote pairs, describe, same-reason normalize, excerpt budget,
/goal command decision (pause/resume/clear/create, 4000-unit
limit), background waits/own shells, idle gate (boot restart,
own work, round limit; kind 5 = judge) and idle decide
(overflow compact once, stall counting), continuation feedback,
replace-applies, settle, round page scan with excerpts, reminder
index, watchdog event action, pause reasons and startup sweep.
Storage/rpc/timer execution stays an effect face. Pty --script
goal preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Decision payload assembly landed (TUI39):
lib/decision.ml deterministic semantics over the ThJson arena
(numbers keep raw text; num rendering is plain decimal, the
original string_of_float exponent form for extreme magnitudes
is not reproduced) -- validate_questions, answers_match
(predicate/choice/score member checks), merge_records deep
merge, encode_questions (noul/score/choice criteria, boolean
string-key clash), System One place_media (assets/state/
state.messages/root, audio format mapping, inline gate) and
encode/decode (to_answer refusal/noul/choice rank sort/score
label sort, usage with cost, native metadata merge), OpenAI
encode (input_text/input_json/input_image, native key mapping,
choice description fill, predicate criteria meanings) and
decode (refusal mapping, question-order restore), Google
encode (media kinds, resolution gate, inline/HTTPS/Google
ref URIs, consecutive text newline join, predicate criteria
override) and decode, Cloudflare wrap/unwrap, path_of_api and
generate classify with injected send outcome (media_input
provider defaults, query application, answers-match gate).
Transport execution stays an effect face. Pty --script
decision preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Managed policy + error summary assembly landed (TUI40):
lib/managed_policy.ml with the Permission wildcard/managed
subset and lib/error_summary.ml deterministic semantics.
Statements ride parallel vecs, policies input rides the ThJson
arena; statements_of_json filter/message default,
statements_of_entries per-entry reversal (directory skip,
integration organization blocked message, wellknown/document
default), policy_blocked_message, wildcard_match (UTF-16 code
units, invalid UTF-8 sentinel, fold ranges, trailing " *"
optional group, slash normalization), is_universal_pattern,
is_windows_rest, is_workspace_id, is_machine_name,
is_machine_rest, ignores_case with platform injected
(os_kind/platform_ignores, Linux oracle), managed
match/decision/denied earliest-match, opaque_shell_denied,
integration_resource, account_of_value orgID/accountID field
pick, integration_denied and plugin_denied scheme-target
allow gate. Error summary chain over flat nodes (cause index
identity, cap 8, tag>name>unknown, empty message drop,
code/errno raw text) rendering entry JSON in field order.
Config/credential loading stays an effect face. Pty --script
managedpolicy preset added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Session usage + kv assembly landed (TUI41):
lib/session_usage.ml and lib/kv.ml deterministic semantics.
Usage fields ride ThOptF struct fields, native payloads ride
JSON texts on the ThJson arena, costs ride a Vec<ThCost>:
visible output tokens, stored tokens (finite/safe), cache TTL
(cache_creation 1h/5m, input/prompt details 30m/12h shorter
wins), tiered calculate_cost (largest exceeded context tier,
else untiered), context-sized tokens (grow input, shrink with
round-half-up cache split), record (provider cost authoritative
including zero), add. Kv: prefix_end code-point successor,
sql_text hex CAST, get (invalid JSON is a miss or on_invalid),
set/remove SQL text, scan limit clamp (NaN 100, 1..1000),
scan SQL conditions/order/limit+1, page entries (invalid JSON
dropped) and next cursor, scan_all paging over injected rows,
leader lease claim/release SQL and claim decide. JSON values
render canonical (field order, raw numbers, Json.to_string
escapes). SQLite execution and clock stay effect faces; now is
injected. Pty --script usagekv preset added. Mini Kit
untouched; AJ2 not executed; nothing added to 25027.

Fs util + shell cleanup + keyed mutex + session env assembly
landed (TUI42): lib/fs_util.ml, lib/shell_cleanup.ml,
lib/keyed_mutex.ml and lib/session_environment.ml
deterministic semantics. Fs failures ride tag/code/method with
cwd injected: access-denied/recoverable classification, posix
path_resolve segment fold, resolve (win32 case-only spelling
kept, recoverable fallback, fatal message), read/exists/is_dir/
is_file safe wrappers. Shell cleanup runs over injected
entry rows (path/kind/mtime) and process rows: output-file
pattern, project scan, running-process keep (first assoc
wins), mtime cutoff (strict), unlink-failure ignored, removal
set feeds the terminate exists check, stale by exited_at else
started_at. Keyed mutex is the exact entry/queue/users/
cancelled state machine with wait steps exposed (cancelled
checked first, users untouched on interrupt, re-entrant
acquire queues behind itself). Session env rides parallel
id/spec vecs (set replaces, clear drops, global isolated).
Stat/readdir/unlink/thread scheduling stay effect faces.
Validation is native per user order (relay 85384): oracle
double-run + dump-sa + build-asm (SA_NO_INLINE=1) + as/ld run
0 diff; run-file/JS full compare disabled. Pty --script
fsutil preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Mime + shell select + verbosity assembly landed (TUI43):
lib/mime.ml, lib/shell_select.ml and lib/verbosity.ml
deterministic semantics. Mime tables (extensions, aliases,
audio_video) extracted mechanically from lib/mime.ml:
detect_media_type container sniffing (png/jpeg/gif/RIFF/FORM/
pdf/ftyp brands+compatible/EBML matroska/ID3/ADTS-MPEG frame/
Ogg theora/flac), extension/file media type, essence,
media_type_extension, is_text (UTF-8 prefix, NUL, 30% control
ratio), detect_media (GIF87/89, BMP DIB, PDF-in-text),
detect, base64 validation/decode/detect-from-base64,
is_textual. Shell select runs over injected platform/which/
stat/realpath/env/etc-shells: meta table, name/windows-named,
args, gitbash, full, executable, win candidates, unix_shells,
fallback, select/environment, resolve cache (config/compat,
bin key, options_gitbash bypass), info/list, service
transform/reload/resolve/list with on_updated count.
Verbosity: openai_model_id package gates, supports_verbosity
gpt-6/gpt-5 minor/mini/nano boundaries, default low unless
textVerbosity present in options/settings/variant (Json
presence injected). Validation is native per user order
(relay 85384): oracle double-run + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld run 0 diff; run-file/JS full
compare disabled. Pty --script mimeshell preset added. Mini
Kit untouched; AJ2 not executed; nothing added to 25027.

Unicode norm + git executable + file mutation assembly landed
(TUI44): lib/unicode_norm.ml, lib/git_executable.ml and
lib/file_mutation.ml deterministic semantics. Unicode
decomposition/combining-class tables (2061/922 entries)
extracted mechanically from lib/unicode_norm.ml into packed
strings; decompose is recursive canonical decomposition plus
stable combining-mark ordering never crossing a starter.
Git executable runs over injected platform/cwd/resolved/
developer-dirs/exists/DEVELOPER_DIR/xcode-select link:
posix normalize/join, host resolve, darwin developer dirs
(env trimmed wins, link target first, defaults), win32/darwin/
other resolve with the /usr/bin/git shim candidate walk, and
the lazy git_executable platform gate. File mutation is key_of
lexical normalization (cwd injected) plus the entry/owner/
depth lock state machine over injected thread ids: re-entry
counted, contended acquire exposed as a blocked step,
with_lock sorted-uniq keys acquired in order and released
reversed. Thread/mutex scheduling stays an effect face.
Validation is native per user order (relay 85384): oracle
double-run + dump-sa + build-asm (SA_NO_INLINE=1) + as/ld run
0 diff; run-file/JS full compare disabled. Pty --script
unigitfm preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Logging + location watcher policy + web shell snapshot assembly
landed (TUI45): lib/logging.ml, lib/location_watcher_policy.ml
(over the Plugin_transform.State subset) and
lib/web_shell_snapshot.ml deterministic semantics. Logging is
file channel sanitize (log dir injected), level names, the
200-entry ring buffer (split lines, drop empties, level prefix,
oldest dropped past capacity), sink vs stderr routing, trim
constants/due plus the pure trim plan (keep tail from first line
boundary at/after size-keep) and mkdir-lock decision (fresh
lock skips, stale over 300s broken for next round); the fs trim
itself stays an effect face. Watcher policy replays transforms
in registration order, notify reads current per listener so a
reentrant transform reaches later listeners with the latest
value, batch coalesces registrations/disposals into one notify,
observe dispose removes by listener identity. Snapshot is the
raw length plus mechanically extracted gzip base64 with decode
length/byte-sum measured. Validation is native per user order
(relay 85384): oracle double-run + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld run 0 diff; run-file/JS full compare
disabled. Pty --script logwatch preset added. Mini Kit
untouched; AJ2 not executed; nothing added to 25027.

Private executable + shared cache + cd/classify assembly landed
(TUI46): lib/private_executable.ml, lib/shared_cache.ml and
lib/tool_cd_classify.ml deterministic semantics. Private
executable runs over injected fs entries (kind/uid/mode/content,
pid/time temp naming, rename-fail flag): mkdir_p, private
directory ownership/kind gates, validate checksum (SHA-256
implemented both sides), validate_if_present ENOENT tolerance,
write temp cleanup/rename fallback, install version-sha16
directory and win32 .exe naming; the oracle embeds the real
module over an in-memory Unix stub with real error names. Shared
cache runs over injected virtual now and a load outcome queue:
transient failure table, fingerprint, fresh interval/force,
retry backoff sleeps, keep-failure last-good, interrupt/die
never stored, unread drop with interval extension; the oracle
uses synchronous Thread/Mutex/Condition stubs with a
fast-forward clock, so the join-loading path renders as the
fresh-hit path. Cd/classify runs over the ThJson arena: cd
target classify (local/machine/workspace/refused), decode
trim/issues, classify input/question decode with normalize
(choice numeric values stringify with %.0f/%.15g/%g branches),
answer line probability rendering and structured output.
Validation is native per user order (relay 85384): oracle
double-run + dump-sa + build-asm (SA_NO_INLINE=1) + as/ld run
0 diff; run-file/JS full compare disabled. The whole-harness
native run exhausts the static 256 MiB heap arena, so the
runner executes base + pxcache segments (TH_SEGMENT) and
concatenates in oracle order. Pty --script pxcache preset
added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Fuzzy + debug log assembly landed (TUI47): lib/fuzzy.ml (with
lib/fuzzy_accents.ml fold table packed fixed-width and
Tui_util.decode semantics) and lib/debug_log.ml deterministic
semantics. Fuzzy is UTF-16 unit scoring: accents fold,
lowercase ranges, JS trim/split, prepare_search spaces dedup,
next-beginnings, single/spaces algorithm with backtracking and
substring bonus, normalize/denormalize (exp via pow, log via
sqrt-reduction atanh series), fastpriorityqueue heap tie order,
go with injected score_fn kind/threshold/limit and per-key
normalized scores, single_score, locale compare and base
sensitivity. Debug log runs over injected env/args/clock/pid/
log-dir/open outcome: env/args enable gates, redact token
shapes, truncate, contains_ci, os_description formula,
timestamp/clock formatting, mkdir_p plan, init state machine
(announce only on env opt-in, open-failure disable, transport
env lines) and write_line clock+redact rendering; the oracle
embeds the real module over Sys/Unix/Mutex/Global_paths stubs
with a real log file under /tmp, normalizing the host-dependent
osrelease line and open-error message. Validation is native
per user order (relay 85384): oracle double-run + dump-sa +
build-asm (SA_NO_INLINE=1) + as/ld run 0 diff; run-file/JS
full compare disabled. The whole-harness native run exhausts
the static 256 MiB heap arena, so the runner executes base +
pxcache + fuzzydbg segments (TH_SEGMENT) and concatenates in
oracle order. Pty --script fuzzydbg preset added. Mini Kit
untouched; AJ2 not executed; nothing added to 25027.

Event logger + config model + provider gateway + tool model
policy assembly landed (TUI48): lib/event_logger.ml,
lib/config_model.ml with lib/model_ref.ml,
lib/provider_gateway.ml and lib/tool_model_policy.ml
deterministic semantics. Event logger is the listed updated
events only, log entry rendering over injected canonical data
JSON text, and the listener bus over packed ops (append order,
unsubscribe by closure identity removing every registration of
that closure, attach log sink). Config model decodes the short
provider/model#variant selection and the object form with id
validity gates (duplicate object keys resolve first-match);
model ref parse/to_string/equal/parse_model included. Provider
gateway is the unknown-input boundary over
Provider_plugins.gateway_url shaping (trim, http(s) only,
query/hash and trailing slashes dropped, suffix strip) plus
fingerprint as sha256 hex prefix 16 with empty/missing secret
mapping to empty. Tool model policy is uses_patch (gpt- minus
oss/gpt-4, case-insensitive) and the model_tools hidden set
(websearch, full-codemode glob/grep/webfetch, edit+write vs
patch). Validation is native per user order (relay 85384):
oracle double-run + dump-sa + build-asm (SA_NO_INLINE=1) +
as/ld run 0 diff; run-file/JS full compare disabled. The
whole-harness native run exhausts the static 256 MiB heap
arena, so the runner executes base + pxcache + fuzzydbg + evmp
segments (TH_SEGMENT) and concatenates in oracle order. Pty
--script evmp preset added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Location + codemode inventory + command service assembly
landed (TUI49): lib/location.ml, lib/codemode_inventory.ml
and lib/command_service.ml deterministic semantics. Location
bind is the local/persist gates (workspace_id presence,
host_available, is_dir injected on the SLA side; the oracle
uses real /tmp dir/file paths) over an injected resolve whose
project id observes the persist/local flags, plus
resolve_remote (global project, no vcs). Codemode inventory
is the overrides object-form-only gate, idempotent exactly
true with first duplicate key winning, execute_idempotent
wrap, durable winning over the wrap, execute_tag and
inventory_tools order. Command service is transform add
replace-in-place/append (including multi-add in one
transform), get/list info and execute not-found vs execution
error tag+message over injected behavior kinds (ok, fixed
error, invocation-echo error). Validation is native per user
order (relay 85384): oracle double-run + dump-sa +
build-asm (SA_NO_INLINE=1) + as/ld run 0 diff; run-file/JS
full compare disabled. The whole-harness native run exhausts
the static 256 MiB heap arena, so the runner executes base +
pxcache + fuzzydbg + evmp + loccmd segments (TH_SEGMENT) and
concatenates in oracle order. Pty --script loccmd preset
added. Mini Kit untouched; AJ2 not executed; nothing added
to 25027.

TUI47 mkdir-plan fix: bear serial native rerun of e3ede6a
(relay 85899) found a 2-line diff not reproduced locally --
dbg.mkdir_partial / dbg.mkdir_exists included ancestor prefixes,
i.e. the existing-dir stop in th_dbg_mkdir_plan did not take
effect in bear's environment. The plan now scans the
newline-packed existing list byte-wise (th_dbg_existing_has),
avoiding Vec reassignment + split-derived Str equality, and
three harness cases lock multi-entry / prefix-no-match /
exists-among-many behavior. Oracle 4874 double-run identical,
dump-sa 335835, native segmented base + pxcache + fuzzydbg +
evmp + loccmd 4874/4874 0 diff rc0 (whole-harness heap arena
still exhausts, disclosed), pty fuzzydbg self-test rc0.

Formatter + fs_search assembly landed (TUI50):
lib/formatter.ml and lib/fs_search.ml deterministic
semantics. Formatter is the builtins table/order/extensions/
environment, enabled probes over injected which/npm/find_up
file contents/command outputs (npm-dependency, biome,
clang/ocamlformat config gates, ruff config/dependency
match, air/uv command probes, pint composer gate),
configured overrides (disabled, extensions, environment
merge, command), editor set/remove with transform reload,
first-match file with log lines and fallthrough on exit/
spawn/signal, extension/replace_first/dirname/find_up,
npm pick/cache key/generation choice and environment
merge. Fs_search is truthy/fff_enabled gates,
directories_of, trim, fff_score optimal-alignment DP with
LCS typo tolerance, and find in both layers (fff empty
root entry and depth/length/alpha sort, score sort, and
the ripgrep layer over the existing Fuzzy go kind 0),
with the 10s index cache and walk fallback. Validation
is native per user order (relay 85384): oracle double-run
+ dump-sa + build-asm (SA_NO_INLINE=1) + as/ld run 0
diff; run-file/JS full compare disabled. The whole-harness
native run exhausts the static 256 MiB heap arena, so the
runner executes base + pxcache + fuzzydbg + evmp + loccmd
+ fmtfs segments (TH_SEGMENT) and concatenates in oracle
order. Pty --script fmtfs preset added. Mini Kit
untouched; AJ2 not executed; nothing added to 25027.

OAuth page + provider packages + pty wire assembly landed
(TUI51): lib/oauth_page.ml, lib/provider_packages.ml,
lib/pty_protocol.ml, lib/pty_info.ml and lib/tool_wire.ml
deterministic semantics. Oauth_page is escape_html, the
light/dark vars, styles, wordmark and icons (mechanically
extracted), render_card (detail whitespace trim, headline/
footnote/detail escaped, message and status raw),
render_document, success/error/cancelled, script_string
(Json string escape plus < to \u003c) and bootstrap/
bootstrap_script. Provider_packages is the 130-row table,
aliases and keyless allowlist (mechanically extracted),
auth_of_string, get (alias first), package_name (old scope
remap), loadable, mem_all, all, uses_api_key_auth (openai/
azure subpaths plus allowlist, api-key/auth-token gate) and
oauth_token_key; load thunks are not modeled, as in the
original. Pty_protocol is meta_frame, 64KiB chunks, strict
valid_utf8 (overlong/surrogate/range rules) and
decode_input. Pty_info decode runs over a spec-encoded Json
value with Json.find first-match and the as_int
float-integer rule; pid 0 accepted. Tool_wire overrides are
mechanically extracted (schema stored as compact JSON wire
text, descriptions verbatim, websearch year injected rather
than read from the wall clock; oracle pins 2026 via a Unix
stub). Validation is native per user order (relay 85384):
oracle double-run + dump-sa + build-asm (SA_NO_INLINE=1) +
as/ld run 0 diff; run-file/JS full compare disabled. The
whole-harness native run exhausts the static 256 MiB heap
arena, so the runner executes base + pxcache + fuzzydbg +
evmp + loccmd + fmtfs + oauthpkg segments (TH_SEGMENT) and
concatenates in oracle order. Pty --script oauthpkg preset
added. Mini Kit untouched; AJ2 not executed; nothing added
to 25027.

Live overlay + config watch + session execution + codemode
fetch + deps assembly landed (TUI52): lib/live_overlay.ml,
lib/config_watch.ml, lib/session_execution.ml,
lib/codemode_fetch.ml and lib/deps.ml deterministic
semantics. Live_overlay is the Live_text set/append/clear/
overlay state table (last text part replaced, user/other-id
unchanged) and Live_tool_metadata set/clear (per-call and
whole-message, last call removal drops the message), merge
(later keys win, first-seen order) and overlay (running
tools only); Message is spec-encoded (assistant parts
text/reasoning/tool with metadata kind-tagged values).
Config_watch is ignored_directories, ignore_globs,
contains, plan (directory targets with ignore globs,
parent-entry targets with sorted names, uncovered-file and
identical-target dedup rules) and inputs (roots plus
opencode.json/.jsonc names, direct/claude/agents/explicit,
references plus real_path, case-insensitive normalized
keys); Config_discovery sources are spec-encoded and
normalize cwd is injected as /cwd. Session_execution is
the drain/interrupted/hooks state machine (begin/finish,
interrupt, claim Owned/Adopted/Reentry/Busy, owner, active,
deleted/settle hooks with per-hook failure isolation);
mutex/condition/thread are injected as lock/unlock/
broadcast/wait counters plus a wait-step queue (finish
actions, empty queue renders blocked instead of hanging),
and active is rendered sorted (Hashtbl order is not
deterministic). Codemode_fetch is the timeout/redirect
constants, is_record, idempotent (GET/HEAD only, non-string
method never a read), display (JS String() shapes),
strip_fragment, scheme_of, has_credentials,
validate_initial/validate_redirect, is_redirect_status,
redirected_method, origin_of, encode_uri_component,
contains_sub and opencode_headers (lowercase, later wins,
directory injection unless present or carried in path);
Json values are spec-encoded. Deps is the required/
optional tables, env_override, find_tool/present/missing
(which injected: PATH plus bin search over an executable
set, ffmpeg override authoritative, rg override fallthrough
plus downloaded-rg entries injected), detect_manager,
package_name, install_hint/install_argv (sudo rules),
check, first_run_message/first_run (marker injected),
missing_all/missing_list_message, yes_answer and gate
(interactive/answer/run-command injected, writes and marker
rendered); run_install spawn is not modeled beyond the
empty-argv case. Validation is native per user order
(relay 85384): oracle double-run + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld run 0 diff; run-file/JS full
compare disabled. The whole-harness native run exhausts
the static 256 MiB heap arena, so the runner executes
base + pxcache + fuzzydbg + evmp + loccmd + fmtfs +
oauthpkg + livecfg segments (TH_SEGMENT) and concatenates
in oracle order. Pty --script livecfg preset added. Mini
Kit untouched; AJ2 not executed; nothing added to 25027.

Provider options + npm config + tool updates + provider env
+ instruction builtins assembly landed (TUI53):
lib/provider_options_v1.ml, lib/npm_config.ml,
lib/tool_updates.ml, lib/provider_env.ml and
lib/instruction_builtins.ml deterministic semantics.
Provider_options_v1 is is_record, provider (settings keep
order without headers/body, header overlay keeps string
values only, body overlay object only, first headers/body
win), model identity, compatible_keys and compatible_model
(known keys stay settings, the rest form the body, absent
when empty); Json values are spec-encoded. Npm_config is
camel (hyphen uppercases next char), parse_value
(true/false/null/string after trim), load over an injected
.npmrc content (comments and blank lines skipped, bare keys
true, key[] lists append, scoped colon keys verbatim, later
set wins and moves to last-set order) and registry (default
npmjs, one trailing slash stripped); the oracle reads a real
/tmp/pc53-npm/.npmrc. Tool_updates is define, namespace,
entry_name, fold_tools (removals first, additions replace
same-named in place or append, later additions win),
flatten_tools (namespace path joined by underscore, later
duplicates win keeping first position), tool_names and
withdrawn_tools; entries are spec-encoded token trees.
Provider_env is the field constants, the known_env_names
table, env_names (configured list replaces built-in),
credential_env_names (known list overrides catalog),
lookup/present_names over injected getenv (empty value is
unset) and configured_model via Model_ref.parse mirrored
(provider/model#variant validation). Instruction_builtins
is box, prefer_temporary, local_box, environment (no cwd
or same directory is local, paired machine leaves out
workspace/platform, other directory keeps platform),
weekdays/months, date_string with Unix localtime injected
as UTC civil time, load entries (core/date and
core/environment with initial/changed forms),
render_initial and render_update (only changed entries).
Validation is native only: oracle double-run + dump-sa +
build-asm (SA_NO_INLINE=1) + as/ld run 0 diff; run-file
disabled. The whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes base + pxcache
+ fuzzydbg + evmp + loccmd + fmtfs + oauthpkg + livecfg +
provcfg segments (TH_SEGMENT) and concatenates in oracle
order. Pty --script provcfg preset added. Mini Kit
untouched; AJ2 not executed; nothing added to 25027.

Config wire + server auth + state group + model preference
+ push crypto assembly landed (TUI54): lib/config_wire.ml,
lib/server_auth.ml, lib/state_group.ml,
lib/model_preference.ml and lib/push_crypto.ml
deterministic semantics. Config_wire is observer_entries
(Document/Integration/Wellknown collapse to Document,
Directory kept) and create/reload wiring over injected
entries with recording domain stubs: shell/websearch/
tool-output/snapshot creation, observer subscribe and
re-read, apply order shell/websearch/tool-output/snapshot/
image/compaction/watcher/worktree, cleanup sweep, reload
reapply plus subscriber refresh; watcher/worktree callback
values are stub-derived. Server_auth is the cookie/ticket
constants and labels, password_of/required, base64url
encode, HMAC-SHA256 sign with label, constant-time
ct_equal, equal_secret, verify_signature shape, issue/
verify session and file ticket with now_ms injected
(ticket expiry strict), and authorized (password or
session token). State_group is the domain/group/batch
state machine over an injected script: transforms replay
in order, grouped failure detaches every member, reports
once with the domain name, optional refresh notifies each
affected domain once, disabled groups ignore later
registrations, notify failure after successful replay
propagates without disabling, dispose/reload/reload_grouped,
and batch coalescing notify_batched until the outermost
exit (pending survives a flush failure already cleared).
Model_preference is key, normalize_variant (default maps
to none), decode (non-empty provider/model and variant
entries only), encode pretty JSON, file_path, load/save
with fs injected in SLA and real /tmp files in the oracle
(mkdir/tmp/rename plan), resolve/save_variant (stored
default, replace moves to front), recent_models (dedup,
cap 10), add_recent, favorite_models, set/toggle_favorite.
Push_crypto is context, p256_spki, HKDF-SHA256, agree
validation (base64 canonicality, 65-byte 0x04 point;
openssl EC not modeled, so a valid point still yields
none), and seal/open_sealed AES-256-GCM with nonce
injected (dash is a deterministic random pattern) and
context:id associated data. Validation is native only:
oracle double-run + dump-sa + build-asm (SA_NO_INLINE=1)
+ as/ld run 0 diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap arena, so the
runner executes base + pxcache + fuzzydbg + evmp + loccmd
+ fmtfs + oauthpkg + livecfg + provcfg + cfgauth segments
(TH_SEGMENT) and concatenates in oracle order. Pty
--script cfgauth preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Config discovery + flag service + drive manifest +
websocket + ai job outcomes assembly landed (TUI55):
lib/config_discovery.ml, lib/flag_service.ml,
lib/drive_manifest.ml, lib/websocket.ml and
lib/ai_job_outcomes.ml deterministic semantics.
Config_discovery is names, join, normalize (cwd injected),
parent, directories_up, dedup, global_files and discover
(system/global/explicit/direct/project/claude/agents with
global/project/claude enable switches and candidate
visibility filtering); exists/is_dir are injected as path
sets in SLA and real over a /tmp tree in the oracle, while
resolve is normalize only (realpath symlink
canonicalization not modeled, the oracle Unix stub raises;
the /etc/opencode system-directory existence is baked from
the generation host). Flag_service is resolve (the
Server_seed resolve_flags mirror: registry/opt-in/
local-only tables mechanically extracted, OPENCODE_FLAGS
getenv injected with trim/last-wins/all handling, entries
experimental JSON with last-experimental and all_flags
folding, local-only channel gate), the make/refresh/
current/all/enabled state machine (changed keys only,
subscriber order, subscribe-then-refresh gap close),
start_session_search (start latch injected),
gated_tools (registered/direct with full Code Mode
hiding), gated_snapshot_changed and the registry rebuild
counter. Drive_manifest is defaults, valid_name,
valid_endpoint (loopback ws with canonical explicit
port), decode (endpoints/viewport PositiveInt/timeline
absolute path, Json parse error messages mirrored) and
resolve (OPENCODE_DRIVE/DRIVE_REGISTRY_DIR/
XDG_STATE_HOME/HOME getenv injected, manifest file
missing/dir/content injected in SLA and real /tmp in the
oracle). Websocket is guid, base64_encode, hex_to_bytes,
accept_key (SHA-1), handshake_response, the opcode codec,
encode_frame with 7/16/64-bit lengths, text/binary/pong/
close frames, close_code and the incremental masked-frame
parser (split header/mask/payload, unmasked and
too-large protocol errors, pending retained). Ai job
outcomes is state_of/failure_of/status (unknown raw
Invalid_output with %S quoting, unknown mapped state),
result_failure, unfinished_message, field/field_string
over real JSON text, and the xAI/MiniMax (tables
mechanically extracted), queued-image and AssemblyAI
status classifiers with error-code extraction. Validation
is native only: oracle double-run + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld run 0 diff; run-file disabled.
The whole-harness native run exhausts the static 256 MiB
heap arena, so the runner executes base + pxcache +
fuzzydbg + evmp + loccmd + fmtfs + oauthpkg + livecfg +
provcfg + cfgauth + discws segments (TH_SEGMENT) and
concatenates in oracle order. Pty --script discws preset
added. Mini Kit untouched; AJ2 not executed; nothing
added to 25027.

Reference + repository cache + session blob + shell result
+ media limit wire assembly landed (TUI56):
lib/reference.ml, lib/repository_cache.ml,
lib/session_blob.ml, lib/shell_result.ml and
lib/media_limit_wire.ml deterministic semantics.
Reference is updated_event, description/hidden, list_of
(Git sources under the repository cache via the Repository
parse/is_remote/validate_branch/cache_path mirror, invalid
or local-file Git sources and invalid branches dropped),
source/infos JSON and the service state machine
(State.changes projection dedup, transform replay with
editor add replace-in-place/remove/probe, ensure with
daily refresh and failure swallowed, publish, hourly
polling schedule/fire/cancel, reload, scoped unregister;
ensure/publish/schedule injected recording). Repository
cache is error_message, day_ms, lock identity,
checkout_origin and ensure (invalid branch, clone on
missing/mismatched checkout with branch argv, daily/
forced/never refresh against the KV attemptedAt record
-- legacy refreshedAt is not honored by the code, only
attemptedAt -- attempt recorded before fetch, fetch/reset
failures; git injected via a PATH stub logging argv with
scripted code/stdout/stderr, fs real /tmp, kv/clock
injected; per-path lock concurrency not modeled; real
Unix/Mutex are shadowed by earlier segment stubs and
unix.cma is not linked, so the oracle uses a Unix56 shim
over Sys.command/channels -- pipes are temp files,
process spawn is a shell command with PATH from the
injected Rc_env, fsync is flush -- and a Mutex56
identity shim; Repository env reads go through Rc_env).
Session blob is kept_inline, is_hash, ref/hash codecs,
hash_of_bytes (SHA-256), stage/stage_all (real /tmp fs,
existing file re-chmodded read-only, .part race not
modeled), split/externalize/refs_of over the message spec
(user file externalization except text/plain and
application/x-directory, tool data: files in completed/
error states, pending dedup first-wins, refs dedup).
Shell result is no_output, missing, unavailable, output,
interrupted (running/stopped, truncated, empty and
full-output notices), the Linux signal table, exit_code,
notice (killed, timeout with %g seconds, exit), metadata,
utf16_length, background metadata/render, notification
and user_notification. Media limit wire is route,
attachment_part/tool_content, of_history conversion for
every message kind, is_removed_note/removed_notes,
append_notes (user files cleared, synthetic/assistant
appended, others untouched), bound/measure history
(default image and audio/video budgets, remote media
kept under byte-only cuts, system messages unreplaced
but counted) and the learned-caps service script
(record_failure media-limit explicit/halved/reuse with
route sharing vs per-turn scoping, payload-too-large
byte tightening, clear_session on compaction; the
Media_limit parse_media_count_limit matcher is mirrored
as a spec-driven backtracking engine). Validation is
native only: oracle double-run + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld run 0 diff; run-file disabled.
The whole-harness native run exhausts the static 256 MiB
heap arena, so the runner executes base + pxcache +
fuzzydbg + evmp + loccmd + fmtfs + oauthpkg + livecfg +
provcfg + cfgauth + discws + refcache segments
(TH_SEGMENT) and concatenates in oracle order. Pty
--script refcache preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

X25519 + usage limits + image resize + snapshot + turn
assembly landed (TUI57): lib/x25519.ml,
lib/usage_limits.ml, lib/image_resize.ml,
lib/snapshot.ml and lib/turn.ml deterministic semantics.
X25519 is the pure RFC 7748 ladder (base-2^16 field
mod 2^255-19, clamp, top-bit mask, length errors).
Usage limits is unavailable, origin_of, budget/meter
JSON decode (finite fields, literal scope/per/coverage,
ISO-8601 resetsAt) and the get service script
(credential/http/refresh/clock injected; budgets and Go
403 mean nothing to show, other failures Unavailable,
announce refresh latch once a minute per workspace;
Connect console_server/headers slice, Identity
parse_iso8601_ms slice, Json real). Image resize is
limits/configure/limits_of_config, error_message,
base64 encode/decode, header dimensions
(PNG/JPEG/GIF/WebP/BMP), transparency sampling, the
0.75 size ladder and normalize/normalize_bytes decision
logic with the ffmpeg engine boundary injected as a
scripted queue recording argv and input (passthrough,
fits-but-big JPEG shrink, transparent keep, encoder
order by transparency/small size, no-dimensions
decodable path; real ffmpeg pixel output not modeled).
Snapshot is create/reload/transform/enabled,
contains/too_broad, git_directory (MD5), setup_store
(config include append, alternates, seeded index),
ignored_paths, capture (tracked/untracked/ignored/
oversized/embedded filtering, update-index, write-tree,
index rename), files, empty_patch/chunks/file_of_chunk,
diff (name-status/numstat/patch budget, ignored
filter) and restore (escape check, tree grouping,
ls-tree/checkout, absent removal) with git injected as
a scripted queue recording argv/stdin/env/cwd, fs real
/tmp in the oracle via Unix57/Sys57 shims (real Unix is
shadowed and unix.cma unlinked; HOME/clock/pid and
virtual mtimes injected), SLA over an fs spec state.
Turn is finish_reason codecs, reported_billing,
raw/with_raw, event decode for every StreamEvent kind,
usage/finish decode, the ResponseFold state machine
(text/reasoning slots, tool streaming/running/completed/
error/progress, invalid tool input, step reset,
tokens_of_usage, complete/partial_text; now_ms scripted
counter) and of_sse over the Stream Json/SSE framing
slices. Validation is native only: oracle double-run +
dump-sa + build-asm (SA_NO_INLINE=1) + as/ld run 0 diff;
run-file disabled. The whole-harness native run
exhausts the static 256 MiB heap arena, so the runner
executes base + pxcache + fuzzydbg + evmp + loccmd +
fmtfs + oauthpkg + livecfg + provcfg + cfgauth +
discws + refcache + ximgturn..ximgturnp
subsegments (TH_SEGMENT, heap arena) and
concatenates in oracle order. Pty --script ximgturn
preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Tool stream + LLM request + runner multistep + media
outcomes + drive ui assembly landed (TUI58):
lib/ai_tool_stream.ml, lib/ai_llm_request.ml,
lib/runner_multistep.ml, lib/ai_media_outcomes.ml and
lib/drive_ui.ml deterministic semantics. Tool stream is
start/append_or_start/append_existing/finish/finish_all
over insertion-ordered state with partial-JSON input
(Ai_core repair + fallback parser mirror) and
event_to_json; a malformed local call becomes
tool-input-error, a provider-executed one fails. LLM
request is tool_entry codecs (recursive namespaces),
generation_option_fields, tool_choice modes,
tool-result value/part typing, text/user/assistant/
system/tool messages and make_request normalization
(prompt after supplied messages, system string to one
text part, model options/compatibility kept separate).
Runner multistep is surface names, permission modes
(noninteractive auto/reject-with-feedback, autoaccept
non-required once, interactive callback), stats
counting, the compaction trigger before a drain
(plan/summarize injected scripted; skipped and
split-none report skipped, summarize failure settles
failed), prompt/drain/run exit-code/TUI steer-queue/ACP
stopReason mapping (Permission auto/noninteractive and
Acp stop_reason slices; Session_runner, Session_store,
Session, Message and Compaction dependency-injected
scripted recording admit/drain/estimate/plan calls).
Media outcomes is google_media_outcome
(Incomplete/ContentFilter/Provider with partial text),
collect media/image/transcription incomplete-stream
failures, compaction checkpoint replay, tool_result
item, chunk_bytes and SSE payload/event collection
(chunk-size invariant, Stream SSE framing mirror).
Drive ui is capabilities, simulation handshake
(role/version/capability checks), handle/dispatch
JSON-RPC (harness capture/state/snapshot/matches/
execute injected scripted), parse_endpoint,
header_value, the serve_client websocket frame loop
(handshake response, ping pong, close, fragmented
messages, unmasked protocol error close 1002; socket
read/write and thread injected scripted, real Unix
shadowed and unix.cma unlinked) and start/url/stop.
Json is the real module in the oracle. Validation is
native only: oracle double-run + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld run 0 diff; run-file disabled.
The whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes base +
pxcache + fuzzydbg + evmp + loccmd + fmtfs + oauthpkg +
livecfg + provcfg + cfgauth + discws + refcache +
ximgturn..ximgturnp + toolreq segments (TH_SEGMENT,
heap arena) and concatenates in oracle order. Pty
--script toolreq preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Drive loop wiring landed (TUI59): segment driveloop,
tui_bin + tui_host orchestration only, no lib module
re-ported (mainline f8d58441 recon: 275 crates, lib 270,
lib-without-crate empty; xiaomao 87022). th_dl_script
composes ThLoop/ThSession/ThResize/ThDecoder over injected
event sequences (face kind/cols/rows, th_loop_wait rc
classes 0 timeout / 1 data / 2 eintr / 3 error / 4 eof /
10-11 resize take / 20+sig, decoder action names, resize
sizes, line text, poll/done, editor suspend/resume,
error; each injection disclosed, oracle mirrors the same
state machines). Coverage: wait loop to exit/eof/signal
(130/143), per-round decoder drain with queue leftovers,
resize coalesce take, session enter/exit mask exactly
once, editor suspend/resume masks, submit poll/drive-done,
line-mode submit/clear/new/empty/EOF loop. tui_bin main
now runs real th_loop_wait rounds until phase 4 instead
of a single wait, draining decoder events through
th_dl_event_action (plain CR/LF submit, ETX interrupt,
EOT exit, other continue; payload dispatch stays with
assigned faces), submit settles synchronously with one
poll until payload wiring lands. argv extern still
missing in sa_std: main injects argc=1/argv0="opencode",
not real argv and not a complete TUI. Validation is
native only: oracle double-run + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld run 0 diff; run-file disabled.
The whole-harness native run exhausts the static 256 MiB
heap arena, so the runner executes base + pxcache +
fuzzydbg + evmp + loccmd + fmtfs + oauthpkg + livecfg +
provcfg + cfgauth + discws + refcache + ximgturn..ximgturnp
+ toolreq + driveloop segments (TH_SEGMENT, heap arena)
and concatenates in oracle order. Pty --script driveloop
preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Keyedit wiring landed (TUI60): segment keyedit, tui_bin +
tui_host orchestration only, no lib module re-ported
(mainline cat-sla-overwrite f8d58441 recon: 275 crates,
lib 270, lib-without-crate empty; xiaomao 87080, proposal
87077). Delta: tui_bin main had no edit buffer and dropped
every decoder event except plain CR/LF/ETX/EOT;
th_edit_step/th_paste_event had zero callers in bin/host
orchestration. th_ke_event routes decoder events into
ThEdit/ThPaste/ThLoop/ThSession: plain per-codepoint
insert (shell ! mode, UTF-8), CR/LF Enter submit with
buffer text+mode (empty continue, exit/quit/:q exit),
ETX Ctrl_c clear/exit-shell (empty buffer loop interrupt),
EOT exit, ESC Escape, DEL/BS Backspace, TAB continue,
ctrl letters a/e/b/f/k/u/w/g/z/l classes; key:kind:code:mods
mapping (ascii/uchar Char with UTF-8 encode, enter/shift
newline, backspace/delete word variants, arrows
select/word, home/end line/buffer select, release drop,
up/down/page/function/tab history-continue); paste:start/
end with pasted plain runs via Paste step (CR/LF fold to
newline inserts, never submits); mouse/hover/caps/dcs
continue with focus-in repaint flag; Editor key and
ctrl-z suspend+resume session masks sequential mask1/mask2
(spawn injected synchronous, resume text injected in
script; bin execs masks via th_fx_exec in order, buffer
unchanged until editor spawn face lands). Submit settles
synchronously poll once + drive done until payload wiring
lands. Oracle mirrors the same edit/paste/loop/session
state machines over injected decoder event sequences,
each injection disclosed. argv extern still missing in
sa_std: main injects argc=1/argv0="opencode", not real
argv and not a complete TUI. Validation is native only:
oracle double-run + dump-sa + build-asm (SA_NO_INLINE=1)
+ as/ld run 0 diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap arena, so the
runner executes base + pxcache + fuzzydbg + evmp + loccmd
+ fmtfs + oauthpkg + livecfg + provcfg + cfgauth + discws
+ refcache + ximgturn..ximgturnp + toolreq + driveloop +
keyedit segments (TH_SEGMENT, heap arena) and concatenates
in oracle order. Pty --script keyedit preset added. Mini
Kit untouched; AJ2 not executed; nothing added to 25027.

Histwire wiring landed (TUI61): segment histwire, tui_bin +
tui_host orchestration only, no lib module re-ported
(mainline cat-sla-overwrite f8d58441 recon: 275 crates,
lib 270, lib-without-crate empty; xiaomao 87158, proposal
87152). Delta: th_hist_append/move and th_ac_refresh/move/
select/complete/hide had zero callers in bin/host
orchestration; TUI60 up/down was history-continue, tab was
tab-continue, submit did not enter history. th_hw_event
wraps th_ke_event holding ThHist/ThAc/ThMentions: submit
appends text+mode to history (cap 50, duplicate-last
refused), up/down recall through th_hist_prev/next_gate
(cursor 0/end recall with buffer+mode+cursor applied,
first/last-row jump0/jump-end, otherwise visual_up/
visual_down continue with cursor unchanged), input and
tab refresh autocomplete, ac visible up/down/tab/enter/
esc route to th_ac_move/complete/select/hide (esc hide
keeps token text, dismissed set; ac run:<id> routes loop
command action, dispatch assigned). Plain payloads step
per codepoint/control unit so tab/CR/ESC intercept at the
unit where ac state applies; pasted payloads delegate
whole and refresh on paste:end; recall hides ac without
refresh; submit hides ac and clears mentions. Injected,
each disclosed: decoder event bytes/classes, option lists
(skills/refs/agents/files/commands fixture stand-in in
th_hw_new until their faces wire real lists), fuzzy ranked
indices (script rank| op; bin default empty, so empty
query lists all and typed-query options stay empty until
the fuzzy face), first/last visual-row facts (script
rows| op; bin default true/true single-row, visual-row
movement assigned), editor spawn/resume text, submit
poll/done settle. Oracle mirrors the same hist/ac/edit/
loop/session state machines. argv extern still missing in
sa_std: main injects argc=1/argv0="opencode", not real
argv and not a complete TUI. Validation is native only:
oracle double-run + dump-sa + build-asm (SA_NO_INLINE=1)
+ as/ld run 0 diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap arena, so the
runner executes base + pxcache + fuzzydbg + evmp + loccmd
+ fmtfs + oauthpkg + livecfg + provcfg + cfgauth + discws
+ refcache + ximgturn..ximgturnp + toolreq + driveloop +
keyedit + histwire segments (TH_SEGMENT, heap arena) and
concatenates in oracle order. Pty --script histwire preset
added. Mini Kit untouched; AJ2 not executed; nothing
added to 25027.

Fuzzywire wiring landed (TUI62): segment fuzzywire,
tui_bin + tui_host orchestration only, no lib module
re-ported (mainline cat-sla-overwrite f8d58441 recon: 275
crates, lib 270, lib-without-crate empty; xiaomao 87315,
proposal 87312). Delta: th_fz_* fuzzy primitives had zero
callers in bin/host orchestration and TUI61 ranked tables
were injected/empty in bin, so typed-query autocomplete
options were always empty and empty-query @ missed files.
th_hw_refresh now computes ranked_nonfile/ranked_files/
ranked_cmds first when h.fuzzy != 0 (bin sets hw.fuzzy=1;
histwire script keeps fuzzy=0 + rank| injection):
filter_options Reference (threshold 0.5, limit 10) and
Command (threshold 0, limit 10, display-sorted indices)
with target display-or-value trimEnd + strip line-range,
search strip line-range(query), prefix "@query" / "/query"
score doubling; rank_files over project files (kind !=
reference), empty mention base first 20, else Fuzzy.go
limit 20 threshold 0 key=value mapped back to full files
indices. Ranking core reuses th_fz prepare/algorithm/
normalize/denormalize/heap assembled with Fuzzy.go heap
semantics (bitflags gate, spaces partial, combined bonus,
denormalize threshold, heap limit/poll tie order); oracle
uses the embedded real Fuzzy module with the same
filter_options/rank_files mirror. Disclosed: option lists
fixture stand-in in th_hw_new; ThAcOpt carries no
description/aliases, so those keys are empty and
matched_alias is always None (not complete
filter_options) until the option-list face carries them;
decoder event bytes/classes, first/last row facts, editor
spawn/resume, submit poll/done settle injected as TUI61.
argv extern still missing in sa_std: main injects
argc=1/argv0="opencode", not real argv and not a complete
TUI. Validation is native only: oracle double-run +
dump-sa + build-asm (SA_NO_INLINE=1) + as/ld run 0 diff;
run-file disabled. The whole-harness native run exhausts
the static 256 MiB heap arena, so the runner executes
base + pxcache + fuzzydbg + evmp + loccmd + fmtfs +
oauthpkg + livecfg + provcfg + cfgauth + discws +
refcache + ximgturn..ximgturnp + toolreq + driveloop +
keyedit + histwire + fuzzywire segments (TH_SEGMENT, heap
arena) and concatenates in oracle order. Pty --script
fuzzywire preset added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Argvwire wiring landed (xiaomao 87354 approving proposal
87351 plan A, bear 87358; no new TUI63 segment): segment
argvwire, tui_bin + tui_host orchestration only, no lib
module re-ported (mainline cat-sla-overwrite f8d58441,
parent 34381d9). Recon: the argv extern was not missing
-- sa_std/env.sai declares sa_env_args_json() -> u64
(buffer handle, JSON array of strings), libsa_std
exports it, and tui_host already imported env.sai via
env_util; only tui_bin main hard-coded argc=1 /
argv0="opencode" / arg1="", leaving the daemon gate,
dispatch classification and empty-argv route dead.
th_argv_parse decodes the JSON array (escapes incl.
\uXXXX surrogate pairs, lone surrogate -> U+FFFD,
malformed input stops with args collected so far);
th_argv_real wraps the extern (sa_fmt_buffer_data/len,
sys_getenv_opt precedent); bin main feeds real
argc/argv0/arg1 to th_entry_plan/th_main_boot and stops
after boot for empty (exit 1) / daemon / dispatch kinds
(guard codes mirror tb_compose), root shape enters the
loop as before. Oracle mirrors parse + entry plan over
injected JSON strings (env_child/face kinds injected).
Disclosed sa_std debt (bear 87358: upstream sci fix
queued, retest empty/middle/empty/end = 5 items incl.
argv0): empty-string args dropped (argc undercounts,
arg1 can shift), non-UTF-8 bytes lossy U+FFFD; not full
Sys.argv fidelity. JS backend args_json unverified,
native only. face128/243: no separate rerun seat,
covered by the TUI50-62 stack check (xiaomao 87354),
superseded-close without retroactive PASS/score (bear
87358). Validation is native only: oracle double-run +
dump-sa + build-asm (SA_NO_INLINE=1) + as/ld run 0 diff;
run-file disabled. The whole-harness native run exhausts
the static 256 MiB heap arena, so the runner executes
base + pxcache + fuzzydbg + evmp + loccmd + fmtfs +
oauthpkg + livecfg + provcfg + cfgauth + discws +
refcache + ximgturn..ximgturnp + toolreq + driveloop +
keyedit + histwire + fuzzywire + argvwire segments
(TH_SEGMENT, heap arena) and concatenates in oracle
order. Pty --script argvwire preset added. Mini Kit
untouched; AJ2 not executed; nothing added to 25027.

Optwire wiring landed (TUI63, xiaomao 87639 candidate A,
parent mainline cat-sla-overwrite b52ac680d649, cumulative
460): segment optwire, tui_bin + tui_host orchestration
only, no lib module re-ported. The th_hw fixture stand-in
is replaced in bin by real option lists: commands mirror
lib/tui_slash.ml completion_options (registry table with
description ?? title, aliases, argument commands,
session/conditional gates; plugin options; server
options with builtin goal/automation/review/init dedup
fold, queueable; display-sorted stable, padded to max+2
including aliases), skills/references/agents/files
builders mirror lib/tui_wiring.ml candidates_of (hidden
references and hidden/primary mention agents dropped,
reference is_directory, real file walk cap 2000 depth 8
plus per-reference walks cap 500 prefix kind reference).
ThAcOpt carries descriptions/has_desc/aliases
(space-joined alias tokens): filter_options keys are
target, description (command mode only) and aliases
joined, matched_alias exact-then-prefix with the
display-prefix None gate, prefix-or-alias score doubling,
alias display rewrite padded to the original display
length; the fuzzy core is Fuzzy.go multi-key (bitflags
OR, per-key results, spaces partial best, combined bonus
fold). Injected per item: skills/refs/agents/server/
plugin inputs (spec in probe/script; empty in bin until
their registry faces wire, plugin description carries
description??title resolved), decoder event bytes/
classes, first/last row facts, editor spawn/resume,
submit poll/done settle, walk elapsed_ms (bin 0, cap and
depth bound the walk, 2s deadline unenforced until clock
wiring). Bin installs registry + builtin server commands
and the real $PWD file walk. Validation is native only:
oracle double-run + dump-sa + build-asm (SA_NO_INLINE=1)
+ as/ld segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static 256 MiB heap
arena, so the runner executes the prior segments plus
optwire (TH_SEGMENT) and concatenates in oracle order.
Pty --script optwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Visualrow wiring landed (TUI64, candidate B, parent
c18ea519 TUI63 optwire, cumulative 460): segment
visualrow, tui_bin + tui_host orchestration only, no lib
module re-ported. ThHw first/last visual-row facts are
computed from the live edit buffer + terminal width via
th_wrap_rows/th_wrap_cursor (lib/tui_util.ml wrap_rows +
wrap_cursor: word wrap at the last space, hard-break
long words, explicit newlines and the trailing empty row
preserved, wide graphemes count 2 cells), replacing the
bin default true/true. The rows|<first>,<last> script
injection is retained as an explicit override (rows|auto
clears it, width|<n> sets the terminal width); legacy
histwire/fuzzywire/optwire scripts keep the override
default so their oracle lines are unchanged, while the
visualrow segment and the bin default to computed facts
(bin width = face.cols, synced from resize.last_cols
each data round). Oracle mirrors wrap_rows/wrap_cursor
over the same grapheme subset. Validation is native
only: oracle double-run + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld segmented run 0 diff; run-file
disabled. The whole-harness native run exhausts the
static 256 MiB heap arena, so the runner executes the
prior segments plus visualrow (TH_SEGMENT) and
concatenates in oracle order. Pty --script visualrow
preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Settlewire wiring landed (TUI65, candidate C, parent
ec18d2e TUI64 visualrow, cumulative 460): segment
settlewire, tui_bin + tui_host orchestration only, no
lib module re-ported, payload body untouched. Submit
no longer settles synchronously in th_ke_route (poll
once + drive done): ThKe.defer_settle=1 in the bin and the
settlewire script (legacy scripts keep defer_settle=0, prior
oracle lines unchanged) leaves the loop in drive
phase, and the new ThSw layer wraps th_drive_event
(lib/tui_live.ml drive) over multiple poll rounds:
transport stream events poll, permission ask brackets
footer put-up/clear (settle-while-asking clears the
footer before on_settle), esc arms poll_interrupt
(abort mask) and the next transport result settles
interrupted, on_settle runs exactly once (late
transport events are no-ops) and only then
th_loop_drive_done returns the loop to raw phase.
Decoder events during drive are poll-stepped and
consumed. Transport events are injected (script
tp|stream/ask/reply/ok/okerr/err/errkeep/intstream/
eof ops disclosed); the bin has no real transport
until the payload face wires, so esc abort settles
via an injected interrupted-stream result and EOF
settles interrupted before the loop finish. Validation
is native only: oracle double-run + dump-sa +
build-asm (SA_NO_INLINE=1) + as/ld segmented run
0 diff; run-file disabled. The whole-harness native
run exhausts the static 256 MiB heap arena, so the
runner executes the prior segments plus settlewire
(TH_SEGMENT) and concatenates in oracle order. Pty
--script settlewire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Paintwire wiring landed (TUI66, parent bb653464 TUI65
settlewire, cumulative 460): segment paintwire,
tui_bin + tui_host orchestration only, no lib module
re-ported, payload/root untouched. The bin main loop
never painted; the new ThPw layer assembles frame rows
from existing state only (header/status/ac/footer/input
from edit buffer+mode+cursor, ac visible/query/selected,
ThSw drive phase/footer, loop phase, history count),
runs th_diff_frame_output, and the bin writes a
non-empty result to stdout via th_write_all
(th_pw_paint_stdout) after enter, per decoder event,
on resize and on timeout ticks; an unchanged frame
diffs to empty and writes nothing (noop). Resize
(SIGWINCH take plus missed-SIGWINCH winsize poll on
timeout) and focus-in invalidate for a full repaint;
line mode never paints (diff state untouched).
Sync/truecolor caps are injected per item: script
caps| op; the bin derives them via th_pw_caps
(th_sync_output/th_truecolor over TERM/COLORTERM/
TERM_PROGRAM/TMUX/STY/SSH_TTY/SSH_CONNECTION and
kitty/wezterm/ghostty/wt/alacritty env presence;
caps-reply reported flags stay false until the caps
face wires). Theme colors are injected: script theme|
op, bin defaults dark, literal-hex tokens primary/
border/warning via th_theme_token+th_style, truecolor
SGR quantized by the diff when truecolor is off. Rows
are ASCII pad/truncate to cols (non-ASCII left
untruncated, diff span falls back to full rows);
cursor on the input row style 5. Validation is native
only: oracle double-run (byte mirror, kind+len+checksum
per paint) + dump-sa + build-asm (SA_NO_INLINE=1) +
as/ld segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static 256 MiB
heap arena, so the runner executes the prior segments
plus paintwire (TH_SEGMENT) and concatenates in oracle
order. Pty --script paintwire preset added. Mini Kit
untouched; AJ2 not executed; nothing added to 25027.

Capswire wiring landed (TUI67, parent 31e5454 TUI66
paintwire, cumulative 480): segment capswire,
tui_bin + tui_host orchestration only, no lib module
re-ported, payload/root untouched. th_caps_query was
never sent and th_pw_caps hard-coded the caps-reply
reported flags false; the new ThCw layer mirrors the
lib/tui_notty.ml capability refs (DECRPM modes
1016/2027/2031/1004/2004, 2026 sync_reported,
caps_answered, truecolor_reported, kitty keyboard
flags/graphics, color scheme, terminal version,
focus). The bin writes th_caps_query once on raw-mode
enter; line mode sends no query. Decoder caps/dcs
events carry a parallel detail queue (ThDecoder.caps_q,
caps:<kind>/dcs:<n> encodings unchanged) and
th_cw_event backfills reported flags per event,
recomputes effective sync/truecolor via
th_sync_output/th_truecolor over the disclosed env
subset (TERM/COLORTERM/TERM_PROGRAM/TMUX/STY/SSH_TTY/
SSH_CONNECTION + kitty/wezterm/ghostty/wt/alacritty
presence), and invalidates the paint frame on any caps
change (identical repeats do not). Timeout/no-reply
keeps the env subset. Unknown DECRPM modes only mark
answered; malformed replies follow the lib note_*
fallbacks. Validation is native only: oracle
double-run (byte mirror) + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld segmented run 0 diff;
run-file disabled. The whole-harness native run
exhausts the static 256 MiB heap arena, so the runner
executes the prior segments plus capswire (TH_SEGMENT)
and concatenates in oracle order. Pty --script
capsreply preset added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Themewire wiring landed (TUI68, parent 24e478f TUI67
capswire, cumulative 480): segment themewire,
tui_bin + tui_host orchestration only, no lib module
re-ported, payload/root untouched. Bin theme was
hard-coded dark and paintwire theme| only
script-injected; the new ThTw layer reads config at
bin startup with lib semantics (settings store =
load_config(config/cli.json)): config dir is
OPENCODE_CONFIG_DIR else XDG_CONFIG_HOME/opencode
else HOME/.config/opencode (passwd-home fallback
unwired, disclosed), tui.json is a read-only migration
fallback read only while cli.json is missing (never
written or migrated), OPENCODE_CLI_CONFIG_CONTENT
record deep-merges over the file. theme.mode is Light
only for "light", else Dark (tui_wiring.ml:781);
theme.name is the non-empty string else "opencode".
Mode/name go into ThPw (theme + theme_name) and a
change invalidates for repaint. Non-opencode/custom
names are recorded (custom=1) but the custom/builtin
registry is not wired: paint tokens stay the built-in
opencode set and the name is not claimed loaded. Caps
color scheme is recorded only and never drives mode;
theme toggle/ac dispatch untouched. Validation is
native only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1) + as/ld segmented
run 0 diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap arena, so
the runner executes the prior segments plus themewire
(TH_SEGMENT) and concatenates in oracle order. Pty
--script themewire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Mousewire wiring landed (TUI69, parent c5714dab TUI68
themewire, cumulative 480): segment mousewire,
tui_bin + tui_host orchestration only, no lib module
re-ported, payload/root untouched. The decoder already
decoded SGR mouse into mouse:/hover: events but
th_ke_event dropped both classes whole, the bin made
zero mouse calls, and th_enter_sequence enabled only
1000+1006, so hover/drag motion never arrived. The
enter sequence now also writes 1003h any-event (lib
tui_notty.ml create/resume); that moves exactly one
prior oracle line, enter_seq, from
`\x1b[?1049h\x1b[?25l\x1b[?1000h\x1b[?1006h\x1b[?2004h\x1b[>3u`
to
`\x1b[?1049h\x1b[?25l\x1b[?1000h\x1b[?1006h\x1b[?1003h\x1b[?2004h\x1b[>3u`;
every other prior oracle line is byte-identical. The
new ThMw layer consumes mouse:/hover: with lib
step_term_event semantics: position recorded, left
press anchor, plain-click tolerance |dx|<=2 |dy|<=1,
release clears the anchor, drag/release with no press
behind it converts to hover, hover clears stale
press/drag state, wheel scroll_step at the default
speed 3 with fractional remainder accumulation (milli
units). Paint status carries mouse/press/scroll facts
once seen; an unchanged frame still diffs to noop.
Drive-phase mouse is poll-consumed (no abort, no
settle); line mode sends no 1003h, never paints and
does not consume mouse facts. Not wired, disclosed
per item: dialog/toast/tab/scrollbar/transcript mouse
targets (clicks counted, not dispatched), selection +
OSC52 copy, multi-click word/line selection, scroll
config (scroll.speed/acceleration not read, default
speed 3 hard-coded; script speed| injection only
exercises the remainder). Script injections disclosed
per item: reply| raw bytes through the real decoder,
ev| decoder-event bypass for malformed/unknown kinds,
speed| milli, cfg| + load theme path. Caps/theme/
paint/settle semantics unchanged: caps scheme recorded
only, theme cli.json semantics, focus-in/resize invalidate,
sync/truecolor caps disclosure kept. Validation is
native only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1) + as/ld segmented
run 0 diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap arena, so
the runner executes the prior segments plus mousewire
(TH_SEGMENT) and concatenates in oracle order. Pty
--script mousewire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Selwire wiring landed (TUI70, parent 9914d032 TUI69
mousewire, cumulative 480): segment selwire, tui_bin +
tui_host orchestration only, no lib module re-ported,
payload/root untouched. th_osc52_sequences had zero bin
callers (harness only) and mousewire drag only recorded
the anchor: nothing selected, nothing copied. The new
ThSel layer sits over ThMw with lib semantics
(tui_app.ml copy_on_select_enabled / selection_bounds /
selection_text / sel_dragging, tui_effects.ml
copy_to_clipboard): a left press clears the selection
(cell behavior), drag beyond the plain-click tolerance
(|dx|>2 or |dy|>1 against the anchor) starts and
extends the selection, paint reverse-videos the
selected cells (7m/27m, lib highlight_selection_line),
and release copies selection_text over the current
th_pw_rows frame (on-screen arm: cell slice + rtrim +
newline join) through th_osc52_sequences +
th_write_all(1), NUL stripped before emit, empty text
copies nothing. terminal.copy is read from cli.json
through the themewire ThTw path (tui.json read-only
fallback only while cli.json is missing, env-content
deep merge per section, last duplicate key wins); only
the exact string "manual" disables copy-on-select
(default "select"; the win32 manual default is not
wired). Hover, including no-press drag/release
conversion, drops a still-selecting selection but keeps
a released one. Drive-phase drag/release stays
poll-consumed (copy still emitted, no abort, no settle);
line mode never selects and never copies. Not wired,
disclosed per item: transcript off-screen stitch and
sidebar/tab clip (the full bin frame is the selection
surface and the endpoint clamps into it), multi-click
word/line spans, edge autoscroll, host clipboard spawn
(no spawn extern; OSC52 only, no tmux load-buffer
route), manual right-click/Ctrl+C copy, Esc/Ctrl+C
selection clear, wide-grapheme cell slice (char cells).
Script injections disclosed per item: reply| raw bytes
through the real decoder, ev| decoder-event bypass,
cfg|/tui|/envc| + load config texts, mux| tmux/sty
flags (the bin reads TMUX/STY via ThCw), speed| milli.
Caps/theme/paint/settle/mouse semantics unchanged: caps
scheme recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor disclosure,
mouse status facts, enter 1003h. Validation is native
only: oracle double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1) + as/ld segmented run 0 diff;
run-file disabled. The whole-harness native run
exhausts the static 256 MiB heap arena, so the runner
executes the prior segments plus selwire (TH_SEGMENT)
and concatenates in oracle order. Pty --script selwire
preset added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Scrollwire wiring landed (TUI71, parent 3ac223f TUI70
selwire, cumulative 480): segment scrollwire, tui_bin +
tui_host orchestration only, no lib module re-ported,
payload/root untouched. Mousewire wheel speed was
hard-coded 3000 milli and scroll config was never read.
ThTwCfg now extracts the scroll section and
th_tw_resolve emits speed_milli + accel with lib
semantics (tui_app.ml scroll_step, tui_dialogs.ml
scroll settings: speed default 3.0 step 0.25, accelera-
tion default false; only an SNumber value > 0 counts
as speed, otherwise 3, with no read-time clamp to the
dialog min/max, and only SBool true enables accelera-
tion), read from cli.json through the themewire path
(tui.json read-only fallback only while cli.json is
missing, env-content deep merge per section, last
duplicate key wins). The bin injects both into ThMw at
startup, replacing the hard-coded 3000 path, and stamps
mw.now_ms from th_now_ns (sa_time_instant_ns, no new
extern) before each decoder event. th_mw_scroll_step
runs both lib arms: acceleration burst (now-last <
120ms grows the burst, step milli = 1000 +
min(burst,12)*750, burst recorded) and the speed arm
(non-acceleration clears the burst), sharing the
remainder per axis with truncation toward zero.
Horizontal wheel keeps its recorded offset and separate
remainder with the same step/burst (lib scroll_step is
vertical only). Milli representation limits disclosed:
sub-milli digits truncate, a positive sub-milli speed
clamps to 1 milli, milli saturates at 1e9. Drive-phase
wheel stays poll-consumed; line mode never scrolls.
Not wired, disclosed per item: dialog/toast/tab/
scrollbar/transcript mouse targets (clicks counted,
not dispatched), multi-click word/line spans, edge
autoscroll, manual right-click/Ctrl+C copy, Esc/Ctrl+C
selection clear, host clipboard spawn (OSC52 only),
custom theme registry, editor real-exec, transcript
off-screen stitch + sidebar/tab clip, save_setting
write-back (scroll settings read-only here), mouse
setting item (no lib consumer found), wide-grapheme
cell slice. Script injections disclosed per item:
reply| raw bytes through the real decoder, ev|
decoder-event bypass, cfg|/tui|/envc| + load config
texts, now|<ms> burst clock (bin uses th_now_ns),
speed|<milli> / accel|<0/1> direct ThMw injection,
mux| tmux/sty flags. Caps/theme/paint/settle/mouse/
selection semantics unchanged: caps scheme recorded
only, theme cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure, mouse status
facts, enter 1003h, selwire OSC52 copy, line mode no
mouse/no selection. Validation is native only: oracle
double-run (byte mirror) + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld segmented run 0 diff;
run-file disabled. The whole-harness native run
exhausts the static 256 MiB heap arena, so the runner
executes the prior segments plus scrollwire
(TH_SEGMENT) and concatenates in oracle order. Pty
--script scrollwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Toastwire wiring landed (TUI72, parent fa897b4d TUI71
scrollwire, cumulative 480): segment toastwire,
tui_bin + tui_host orchestration only, no lib module
re-ported, payload/root untouched. Host/bin had zero
toast primitives, the bin frame had no toast row, and
selwire copy success showed nothing. New ThToast
layer mirrors lib tui_screens.ml toast queue semantics
(show coalesce identical current/queued, queue while
paused or queue formed, replace otherwise; dismiss
advances; activate dismisses first; pause freezes
remaining, resume restarts the clock; expired when
unpaused elapsed >= remaining; default duration
5000ms) and toast_overlay geometry (absolute top=1
right=2, maxWidth min(60, width-6), hidden below 8,
split border both sides in the variant color, padding
2/1, affordance "› label" or "x", title row bold with
affordance, wrapped body, "+N more" pending row),
spliced onto the current th_pw_rows frame like lib
overlay_toast (plain-text splice inside the box span;
the right-margin cells are blanked to keep frame
width). Mouse mirrors tui_app.ml toast_box paths:
hover/press/drag inside the box pause, moving out
resumes, release activates (plain-click activates
without pause, other releases pause first; a
selection-copy release wins over toast activate, as
in lib). Tick expiry runs on every decoder event and
on the bin timeout tick, now injected for oracle
determinism (bin stamps th_now_ns, no new extern).
Selwire copy success shows the info toast "Copied to
clipboard" (lib tui_app.ml copy branch). Line mode
has no toast; drive-phase mouse stays poll-consumed
(copy toast still shown, no abort, no settle).
Not wired, disclosed per item: dialog-open skip of
the overlay (no dialog surface in the bin frame yet),
update-toast and link-click priority over toast
click, variant colors via theme token subset (info
13, success 12, warning 11, error 10; background
token 3 raised-base standing in for
background.raised.high; text base token 0, muted
token 1; custom theme registry not wired),
Toast_action dispatch (action label recorded only),
manual right-click/Ctrl+C copy toast, dialog/tab/
scrollbar/transcript mouse targets, multi-click
word/line spans, edge autoscroll, host clipboard
spawn (OSC52 only), editor real-exec, transcript
off-screen stitch + sidebar/tab clip, save_setting
write-back, wide-grapheme width (char cells here).
Script injections disclosed per item: show| injects
other toasts (variant/duration/title/action/message;
the bin only ever shows the copy info toast),
dismiss/activate/tick drive the queue directly, now|
sets the toast+burst clock (bin uses th_now_ns),
reply|/ev|/cfg|/tui|/envc|/mux|/speed|/accel| as
scrollwire. Caps/theme/paint/settle/mouse/selection/
scroll semantics unchanged: caps scheme recorded
only, theme cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure, mouse status
facts, enter 1003h, selwire OSC52 copy, scrollwire
speed/acceleration, line mode no mouse/no selection/
no scroll/no toast. Validation is native only:
oracle double-run (byte mirror) + dump-sa + build-asm
(SA_NO_INLINE=1) + as/ld segmented run 0 diff;
run-file disabled. The whole-harness native run
exhausts the static 256 MiB heap arena, so the runner
executes the prior segments plus toastwire
(TH_SEGMENT) and concatenates in oracle order. Pty
--script toastwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Manualwire wiring landed (TUI73, parent 4d49b3f4 TUI72
toastwire, cumulative 480): segment manualwire,
tui_bin + tui_host orchestration only, no lib module
re-ported, payload/root untouched. Recon: th_sel_event
had only left press/drag/release branches, right press
(button 2) had no branch, manual release only recorded
manual_skips and never copied, and non-mouse events
routed straight to th_mw_event so Ctrl+C/Esc never
reached selection -- a manual user who selected had no
copy path, and select mode could not Esc/Ctrl+C clear.
New th_manual_event layer wraps th_toast_event (prior
sel/scroll/toast entries stay frozen, so prior oracle
lines are byte-identical) with lib semantics
(tui_app.ml right-press branch and selection-key
branch, util/selection.ts handleSelectionKey): right
press + manual + selection copies selection_text via
selwire th_osc52_sequences + th_write_all(1) and shows
the toastwire info toast "Copied to clipboard" (empty
text: nothing, no toast, selection kept); Ctrl+C/Esc
with a selection: manual Ctrl+C copies (empty text
clears), every other case clears; copy never clears
the selection. Key encodings are the existing decoder
ones (plain ETX/ESC single unit, kitty key:3 escape,
key:1 ascii c/C with ctrl mod; paste state never
intercepts). Drive phase: selection-key and right copy
are consumed first (Esc clears without abort, manual
Ctrl+C copies without abort, right copy poll-consumed
via ThMw, no settle); with no selection the original
drive Esc abort / Ctrl+C consume and idle interrupt /
edit-clear paths are unchanged. Line mode: no
selection, no copy, no toast. Not wired, disclosed
per item: tab right-click menu priority (the bin has
no tabs), dialog/diff sel_ok surface, multi-click
word/line spans, edge autoscroll, host clipboard
spawn (no spawn extern; OSC52 only, no tmux
load-buffer route), custom theme registry, editor
real-exec, transcript off-screen stitch + sidebar/tab
clip, save_setting write-back, wide-grapheme width
(char cells here), dialog/toast/tab/scrollbar/
transcript mouse targets beyond the toast box.
Script injections disclosed per item: reply|/ev|/cfg|/
tui|/envc|/mux|/speed|/accel|/now|/show|/dismiss/
activate/tick as toastwire (ev|key: forms inject
kitty key encodings the oracle feed does not decode).
Caps/theme/paint/settle/mouse/selection/scroll/toast
semantics unchanged: caps scheme recorded only, theme
cli.json semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status facts, enter
1003h, selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay, line
mode no mouse/no selection/no scroll/no toast.
Validation is native only: oracle double-run (byte
mirror) + dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented run 0 diff;
run-file disabled. The whole-harness native run
exhausts the static 256 MiB heap arena, so the runner
executes the prior segments plus manualwire
(TH_SEGMENT) and concatenates in oracle order. Pty
--script manualwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Multiclickwire wiring landed (TUI74, parent 958111ed
TUI73 manualwire, cumulative 480): segment
multiclickwire, tui_bin + tui_host orchestration
only, no lib module re-ported, payload/root
untouched. Recon: host/bin had zero multi-click --
left press cleared the selection every time and
double/triple-click word/line selection did not
exist. New th_multi_event layer wraps
th_manual_event (prior sel/scroll/toast/manual
entries stay frozen, so prior oracle lines are
byte-identical) with lib semantics (tui_app.ml
click_history / sel_behavior / sel_anchor_span,
word_span_at / line_span_at / extend_span,
cell_class Space/Word/Punct): left press within
500ms and |dx|<=2 |dy|<=1 of the last press counts
2 = word span, 3 = trimmed line span, then cycles
back to 1; clicking whitespace or past the text
gives no word span but triple click still selects
the line; the span enters the selection with paint
reverse-video highlight; drag extends the anchor
span by word/line (whitespace target extends to the
cell itself, later end clamped into the frame);
release extends to the release cell and copies in
select mode via selwire th_osc52_sequences +
th_write_all(1) with the toastwire info toast
"Copied to clipboard" (copy wins over toast-box
activate), manual release keeps the selection for
right/Ctrl+C copy (toast-box release still
activates, as manualwire); copy-on-select release
keeps click_history, Esc/Ctrl+C clear resets
history/behavior/anchor, manual copy keeps it.
Frame rows are the current th_pw_rows frame (status
and toast overlay included, highlight stripped),
clip is the full width -- the bin frame is the
selection surface, as the lib diff/dialog arm. now
is mw.now_ms (bin th_now_ns, no new extern). Drive
phase: press/drag/release poll-consumed, copy still
emitted, no abort/settle. Line mode: no
multi-click, no selection, no copy, no toast. Not
wired, disclosed per item: transcript clip column
(bin full frame is the surface, clip = full width),
dialog/diff sel_ok surface, tab/logo/media
selectable=false exclusion (the bin frame has no
such renderables; every frame cell is selectable),
edge autoscroll, host clipboard spawn (no spawn
extern; OSC52 only, no tmux load-buffer route),
custom theme registry, editor real-exec, transcript
off-screen stitch + sidebar/tab clip, save_setting
write-back, wide-grapheme width (char cells here;
non-ASCII class Word, selection_text byte slice as
selwire), dialog/toast/tab/scrollbar/transcript
mouse targets beyond the toast box. Script
injections disclosed per item: reply|/ev|/cfg|/tui|/
envc|/mux|/speed|/accel|/now|/show|/dismiss/
activate/tick as manualwire (now| stamps the click
clock). Caps/theme/paint/settle/mouse/selection/
scroll/toast/manual semantics unchanged: caps
scheme recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter 1003h,
selwire OSC52 copy, scrollwire speed/acceleration,
toastwire queue/overlay, manualwire right/Ctrl+C
copy + selection-key clear, line mode no mouse/no
selection/no scroll/no toast. Validation is native
only: oracle double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1, --fn-size-error 5000) +
as/ld segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes the
prior segments plus multiclickwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
multiclickwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Themediscwire wiring landed (TUI75, parent 7ce14ee7
TUI74 multiclickwire, cumulative 480): segment
themediscwire, tui_bin + tui_host orchestration
only, no lib module re-ported, payload/root
untouched. Themewire only recorded theme.name and
custom=1; paint stayed built-in opencode tokens.
The bin now discovers custom themes at startup
(lib tui_wiring.ml discover_registry over
tui_themes.ml discover_themes/config_directories/
is_theme_source): config directories are the
config dir plus every ancestor .opencode from the
filesystem root down to cwd ($PWD, as optwire; no
getcwd extern), deduplicated with later directories
winning; each directory's themes/*.json files are
sorted by path, directories named *.json are
skipped, same-name files override (registry order
moves the overridden name to the later slot); any
parse failure rejects the whole sync and the active
theme falls back to opencode with no customs (mode
still from cli.json), and non-theme documents (root
not an object carrying theme/base) are filtered.
When theme.name hits a custom v1 document, the
paint token subset is resolved into ThPw overrides
consulted by th_pw_row and the toast rows:
primary (8), border (6), warning (11), toast
variant error (10) / success (12) / info (13),
toast text (0), muted (1) and background (3, from
backgroundPanel). Values follow lib resolve_v1:
literal hex (#rgb/#rgba/#rrggbb/#rrggbbaa),
transparent/none, {dark,light} variants,
defs-then-theme references with cycle detection,
and ansi numbers; identical opaque background in
both modes with the same detected mode collapses
to the detected mode when background+text resolve
in both modes. A changed override, effective mode
or applied name invalidates for repaint and toast
lines are recomputed; an unchanged rediscovery
does not invalidate. Existing
th_readdir/th_stat_kind/th_read_file externs only,
no new extern; read cap 1 MiB per theme file, and
an unreadable .json file counts as a discovery
error (lib read raises). Not wired, disclosed per
item: the 32 builtin v1 themes and the
opencode-classic document (name recorded, paint
stays opencode), system theme generation (a custom
system.json applies, otherwise opencode tokens),
oklch v1-to-v2 migration and the full token set
(the subset is literal v1 values; primary/text/
muted/background are not hue/neutral-scale
migrated, while border/warning/error/success/info
match lib migrate exactly), v2/base documents
(recorded unresolved), partial subset acceptance
(missing/invalid subset keys keep built-in tokens
and extra theme keys are not resolved; lib
resolves every key and errors whole),
dialog-theme-list, theme toggle/ac dispatch, edge
autoscroll, host clipboard spawn (no spawn extern;
OSC52 only), editor real-exec, transcript
off-screen stitch + sidebar/tab clip, save_setting
write-back, wide-grapheme width (char cells),
dialog/tab/scrollbar/transcript mouse targets
beyond the toast box. Script injections disclosed
per item: tdirs|/tfile|/tclear/tdisc plus reply|/
ev|/cfg|/tui|/envc|/mux|/speed|/accel|/now|/show|/
dismiss/activate/tick as multiclickwire (injected
dirs/files; the bin reads the real fs).
Caps/theme/paint/settle/mouse/selection/scroll/
toast/manual/multiclick semantics unchanged: caps
scheme recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter 1003h,
selwire OSC52 copy, scrollwire speed/acceleration,
toastwire queue/overlay, manualwire right/Ctrl+C
copy + selection-key clear, multiclickwire
word/line selection, line mode no mouse/no
selection/no scroll/no toast. Validation is native
only: oracle double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1, --fn-size-error 5000) +
as/ld segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes the
prior segments plus themediscwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
themediscwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Builtinwire wiring landed (TUI76, parent dc495ee
TUI75 themediscwire, cumulative 480): segment
builtinwire, tui_bin + tui_host orchestration
only, no lib module re-ported, payload/root
untouched. Themediscwire discovered custom themes
but the 32 builtin v1 themes stayed unwired (name
recorded, paint opencode). Gen now extracts the
builtin v1 documents verbatim from lib
tui_themes.ml builtin_v1_documents (32 themes in
lib order: aura, ayu, catppuccin,
catppuccin-frappe, catppuccin-macchiato, cobalt2,
cursor, dracula, everforest, flexoki, github,
gruvbox, kanagawa, material, matrix, mercury,
monokai, nightowl, nord, one-dark, osaka-jade,
orng, lucent-orng, palenight, rosepine,
solarized, synthwave84, tokyonight, vesper,
vercel, zenburn, carbonfox) and resolves the
paint token subset for both modes with the
themediscwire resolve_v1 subset rules (literal
hex, {dark,light} variants, defs-then-theme
references with cycle detection,
transparent/none, ansi numbers), emitting a
packed dual-mode table into SLA + oracle;
extraction口径 is gen-time subset resolution only,
disclosed. The subset is primary (8), border
(6), warning (11), toast variant error (10) /
success (12) / info (13), toast text (0), muted
(1) and background (3, from backgroundPanel),
consulted by th_pw_row and the toast rows via
ThPw overrides. th_bw_apply wraps th_td_apply
(prior entries frozen): discovery failure, a
custom same-name hit (v1 or v2/base) and opencode
delegate unchanged, so a custom theme wins over
the builtin of the same name; a builtin name with
no custom hit applies the table row with the lib
single-mode collapse (identical opaque background
in both modes with the same detected mode
collapses to the detected mode); an unknown name
falls back to opencode paint with applied_name
opencode, disclosed. A changed override,
effective mode or applied name invalidates for
repaint and toast lines are recomputed; an
unchanged reload does not invalidate; line mode
never paints the override. Not wired, disclosed
per item: opencode-classic v2 document (falls
back to opencode paint; a custom
opencode-classic.json applies), system theme
generation (falls back to opencode; a custom
system.json applies), oklch v1-to-v2 full
migration and the full token set (subset is
literal v1 values as themediscwire; primary/text/
muted/background are not hue/neutral-scale
migrated, border/warning/error/success/info match
lib migrate exactly), dialog-theme-list, theme
toggle/ac dispatch, edge autoscroll, host
clipboard spawn (no spawn extern; OSC52 only),
editor real-exec, transcript off-screen stitch +
sidebar/tab clip, save_setting write-back,
wide-grapheme width (char cells),
dialog/tab/scrollbar/transcript mouse targets
beyond the toast box. Script injections disclosed
per item: tdirs|/tfile|/tclear/tdisc plus reply|/
ev|/cfg|/tui|/envc|/mux|/speed|/accel|/now|/show|/
dismiss/activate/tick as themediscwire (injected
dirs/files; the bin reads the real fs).
Caps/theme/paint/settle/mouse/selection/scroll/
toast/manual/multiclick/themedisc semantics
unchanged: caps scheme recorded only, theme
cli.json semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status facts,
enter 1003h, selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, line mode no
mouse/no selection/no scroll/no toast. Validation
is native only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented run 0
diff; run-file disabled. The whole-harness native
run exhausts the static 256 MiB heap arena, so
the runner executes the prior segments plus
builtinwire (TH_SEGMENT) and concatenates in
oracle order. Pty --script builtinwire preset
added. Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

V2wire wiring landed (TUI77, parent 97c4e20d
TUI76 builtinwire, cumulative 520): segment
v2wire, tui_bin + tui_host orchestration only,
no lib module re-ported, payload/root
untouched. Builtinwire left opencode-classic
falling back to opencode paint and custom
v2/base documents recorded unresolved. Gen now
extracts the classic document verbatim from lib
tui_themes.ml opencode_classic_json and resolves
the paint token subset for both modes with lib
resolve_v2 semantics (deep_merge of base + mode
document, $hue reference chains with cycle
detection, color_at paths), emitting packed
light/dark tables into SLA + oracle;
extraction口径 is gen-time subset resolution
only, disclosed. Custom v2 documents (base
present, theme absent per lib resolve_source;
discovery keeps theme-or-base documents) are
parsed and subset-resolved at runtime with the
same semantics. The paint subset path mapping
is disclosed: primary (8) =
text.action.primary.$selected, border (6) =
border.base, error (10) / warning (11) /
success (12) / info (13) =
text.feedback.*.base, text (0) = text.base,
textMuted (1) = text.muted, backgroundPanel
(3) = background.raised.base, consulted by
th_pw_row and the toast rows via ThPw
overrides. th_v2_apply wraps th_bw_apply (prior
entries frozen): discovery failure, a custom
v1 hit (theme present, including theme+base),
builtin, unknown, system and opencode delegate
unchanged; a custom same-name v2 hit wins over
classic/builtin; opencode-classic with no
custom hit applies the gen table. text.base
missing or invalid is a whole-document error
(lib color_at text.base): td state 6, fallback
to opencode paint with applied_name opencode,
disclosed (a custom classic/ayu v2 error does
not fall through to the classic/builtin paint).
Other keys use lib color_or fallbacks: muted
falls back to text.base, raised.base to
background.base to transparent, primary
$selected to primary base to transparent,
border/feedback to transparent;
resolved/missing/invalid count direct-path
results for the 9 subset keys while fallback
values still enter the override. v2 none and
numbers are invalid colors (transparent and
literal hex and $refs only). A changed
override, effective mode or applied name
invalidates for repaint and toast lines are
recomputed; an unchanged reload does not
invalidate; line mode never paints the
override. v2_state: 1 classic applied, 2
custom v2 applied, 3 custom v2 whole error
fallback, 4 delegated to th_bw_apply; bw_state
keeps its builtinwire classification.
Reference/lookup depth caps at 128, disclosed
(lib resolve_ref is cycle-checked, intermediate
lookup is not). Not wired, disclosed per item:
system theme generation (falls back to
opencode; a custom system.json v1/v2 applies),
oklch full migration and the full token set
(subset only), dialog-theme-list, theme
toggle/ac dispatch, edge autoscroll, host
clipboard spawn (no spawn extern; OSC52 only),
editor real-exec, transcript off-screen stitch
+ sidebar/tab clip, save_setting write-back,
wide-grapheme width (char cells),
dialog/tab/scrollbar/transcript mouse targets
beyond the toast box. Script injections
disclosed per item: tdirs|/tfile|/tclear/tdisc
plus reply|/ev|/cfg|/tui|/envc|/mux|/speed|/
accel|/now|/show|/dismiss/activate/tick as
builtinwire (injected dirs/files; the bin reads
the real fs). Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/multiclick/
themedisc/builtin semantics unchanged: caps
scheme recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter 1003h,
selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, line mode no mouse/no
selection/no scroll/no toast. Validation is
native only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented run 0
diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap
arena, so the runner executes the prior
segments plus v2wire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
v2wire preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Widewire wiring landed (TUI78, parent 33214637
TUI77 v2wire, cumulative 520): segment
widewire, tui_bin + tui_host orchestration only,
no lib module re-ported, payload/root
untouched. Delta: th_pw_pad left non-ASCII rows
untruncated and unpadded (paint row width
detached from cols), th_sel_text sliced cell
coordinates as byte offsets (wide-character
copy misaligned or cut in half), and multiclick
counted one char cell per codepoint. ThPw gains
a wide switch, default off so every prior entry
stays frozen and prior oracle lines stay
byte-identical; the bin entry and the widewire
script turn it on. Wide on, paint rows pad and
truncate by display width (th_cp_width subset
sum via th_pad/th_truncate; a wide char
straddling the right edge is dropped whole and
the cell space-filled, disclosed), the cursor x
is the display width of the edit prefix,
selection_text and the reverse-video highlight
slice by cells (lib tui_app.ml line_cells /
highlight_selection_line: a wide grapheme
counts 2 cells and a half-selected wide char is
included whole), multiclick cell classes repeat
per occupied cell so word/line spans are cell
spans (lib line_cell_spans / word_span_at /
line_span_at; non-ASCII class stays Word), and
toast wrap/truncate/overlay prefix measure
display width. Line mode never paints, selects,
or copies, as before. Not wired, disclosed per
item: grapheme cluster segmentation in full
(per-codepoint th_cp_width sum approximation:
combining marks count 0 for paint/toast and
max(1,w) cell occupancy for selection/
multiclick; ZWJ, keycap, VS16 and regional
indicator sequences are not collapsed to width
2 as lib grapheme_width does), transcript
off-screen stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse targets
beyond the toast box, edge autoscroll, host
clipboard spawn (no spawn extern; OSC52 only),
editor real-exec, system theme generation,
save_setting write-back, dialog-theme-list,
theme toggle/ac dispatch, oklch full migration
and the full token set (subset only). Script
injections disclosed per item: tdirs|/tfile|/
tclear/tdisc plus reply|/ev|/cfg|/tui|/envc|/
mux|/speed|/accel|/now|/show|/dismiss/
activate/tick as v2wire (injected dirs/files;
the bin reads the real fs). Caps/theme/paint/
settle/mouse/selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2 semantics
unchanged: caps scheme recorded only, theme
cli.json semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status facts,
enter 1003h, selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-classic +
custom v2 paint subset. Validation is native
only: oracle double-run (byte mirror) + dump-sa
+ build-asm (SA_NO_INLINE=1, --fn-size-error
5000) + as/ld segmented run 0 diff; run-file
disabled. The whole-harness native run exhausts
the static 256 MiB heap arena, so the runner
executes the prior segments plus widewire
(TH_SEGMENT) and concatenates in oracle order.
Pty --script widewire preset added. Mini Kit
untouched; AJ2 not executed; nothing added to
25027.

Graphewire wiring landed (TUI79, parent
c27192f4 TUI78 widewire, cumulative 580):
segment graphewire, tui_bin + tui_host
orchestration only, no lib module re-ported,
payload/root untouched. Delta: widewire width
was a per-codepoint th_cp_width sum, so ZWJ,
keycap, VS16, regional-indicator and
skin-tone clusters measured 3-8 cells and
selection/highlight/multiclick could slice
inside a cluster. ThPw gains a graphe switch,
default off so every prior entry stays frozen
and prior oracle lines stay byte-identical;
the bin entry and the graphewire script turn
it on (wide stays 1, th_pw_wmode mode 2).
Graphe on, paint pad/truncate, cursor x,
selection_text, reverse-video highlight,
multiclick cell classes and toast
wrap/truncate/overlay prefix iterate grapheme
clusters reusing the host th_grapheme_next /
th_grapheme_width subset (base + zero-width
extenders + ZWJ chain + regional pairs;
ZWJ/keycap/regional width 2) with a wrapper
for the extenders that subset misses: keycap
U+20E3 and skin-tone modifiers join the
cluster and count 0, VS16 over an
extended-pictographic base counts 2 (lib
tui_util.ml graphemes/grapheme_width, tui_app.ml
line_cells/highlight_selection_line/
line_cell_spans: a cluster occupies
max(1,width) cells, a half-selected cluster
is included whole, cell_class is taken on
the whole cluster so a multi-byte cluster is
Word; a cluster straddling the paint right
edge is dropped whole and the cell
space-filled). Line mode never paints,
selects, or copies, as before. Not wired,
disclosed per item: full UAX #29 segmentation
(host subset has no Hangul-jamo, SpacingMark,
Prepend, Indic-virama conjunct, tag-sequence
or full Extend tables, so those split where
lib joins; ZWJ joins any next codepoint where
lib GB11 joins pictographic only; th_cp_width
subset ranges vs lib wide/extend tables),
edit cursor step/delete by grapheme (host
edit stays codepoint; cursor x measures the
edit prefix as its own grapheme string, so a
mid-cluster cursor measures the partial
cluster), transcript off-screen stitch +
sidebar/tab clip, dialog/tab/scrollbar/
transcript mouse targets beyond the toast
box, edge autoscroll, host clipboard spawn
(no spawn extern; OSC52 only), editor
real-exec, system theme generation,
save_setting write-back, dialog-theme-list,
theme toggle/ac dispatch, oklch full
migration and the full token set (subset
only). Script injections disclosed per item:
tdirs|/tfile|/tclear/tdisc plus reply|/ev|/
cfg|/tui|/envc|/mux|/speed|/accel|/now|/
show|/dismiss/activate/tick as widewire
(injected dirs/files; the bin reads the real
fs). Caps/theme/paint/settle/mouse/selection/
scroll/toast/manual/multiclick/themedisc/
builtin/v2/wide semantics unchanged: caps
scheme recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status
facts, enter 1003h, selwire OSC52 copy,
scrollwire speed/acceleration, toastwire
queue/overlay, manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire word/line
selection, themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint subset,
widewire display-width cells. Validation is
native only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented run
0 diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap
arena, so the runner executes the prior
segments plus graphewire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
graphewire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Editwire wiring landed (TUI80, parent
714559f9 TUI79 graphewire, cumulative 620):
segment editwire, tui_bin + tui_host
orchestration only, no lib module re-ported,
payload/root untouched. Delta: graphewire paint,
selection, multiclick and toast iterate grapheme
clusters, but edit Left/Right/Select_left/
Select_right/Backspace/Delete stepped by
codepoint (th_prev_cp/th_next_cp), so the cursor
landed inside ZWJ, flag, keycap, combining,
skin-tone and VS16 clusters and backspace/delete
removed one codepoint at a time while paint
cursor x measured whole clusters. ThEdit gains a
graphe switch, default off so every prior entry
stays frozen and prior oracle lines stay
byte-identical; the bin entry and the editwire
script turn it on (pw.graphe stays 1). Graphe on,
Left/Select_left/Backspace use the last cluster
of the edit prefix and Right/Select_right/Delete
the first cluster of the suffix (lib
tui_input.ml prev_grapheme/next_grapheme and the
step arms for those keys), reusing the graphewire
th_graphe_next wrapper (keycap U+20E3 and
skin-tone extenders join, VS16 joins). A
mid-cluster cursor snaps by that prefix/suffix
segmentation exactly as lib: prev goes to the
partial prefix cluster start, next crosses the
suffix first cluster (a lone ZWJ or extender at
the suffix head is its own cluster), and
backspace/delete remove that partial range;
selection collapse to the selection edge,
anchor and undo/redo snapshots stay byte
offsets, insert/paste/shell-mode semantics are
unchanged, and word movement/delete plus
line/buffer home/end keep their codepoint-class
semantics (word steps can still land on cluster
boundaries only by class run, not by grapheme).
Line mode never paints, selects, or copies, as
before. Not wired, disclosed per item: full
UAX #29 segmentation (same host subset as
graphewire: no Hangul-jamo, SpacingMark, Prepend,
Indic-virama conjunct, tag-sequence or full
Extend tables, so those split where lib joins;
ZWJ joins any next codepoint where lib GB11
joins pictographic only; th_cp_width subset
ranges), word-step grapheme classes, undo/redo
key dispatch in the bin key path (snapshots are
byte-exact; ctrl+-/ctrl+. reach th_input_key but
th_ke_key has no arm, and ctrl-d has no Delete
arm in th_ke_ctrl, both pre-existing), legacy
CSI arrow/delete/home/end forms (the decoder
extracts kitty CSI 1;mods letter / CSI-u forms
only; legacy ESC[D / ESC[3~ stay in the plain
chunk verbatim for the unwired Unescape filter,
pre-existing), transcript
off-screen stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse targets
beyond the toast box, edge autoscroll, host
clipboard spawn (no spawn extern; OSC52 only),
editor real-exec, system theme generation,
save_setting write-back, dialog-theme-list,
theme toggle/ac dispatch, oklch full migration
and the full token set (subset only). Script
injections disclosed per item: edit|<key>
(th_edit_step direct, for Undo/Redo/Select_all)
and cursor|<n> (clamped mid-cluster cursor set)
plus tdirs|/tfile|/tclear/tdisc and reply|/ev|/
cfg|/tui|/envc|/mux|/speed|/accel|/now|/show|/
dismiss/activate/tick as graphewire (injected
dirs/files; the bin reads the real fs).
Caps/theme/paint/settle/mouse/selection/scroll/
toast/manual/multiclick/themedisc/builtin/v2/
wide/graphe semantics unchanged: caps scheme
recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter 1003h,
selwire OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire display-width
cells, graphewire grapheme paint/selection/
multiclick/toast. Validation is native only:
oracle double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1, --fn-size-error 5000)
+ as/ld segmented run 0 diff; run-file disabled.
The whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes the
prior segments plus editwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
editwire preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Undowire wiring landed (TUI81, parent
653eaa15 TUI80 editwire, cumulative 620):
segment undowire, tui_bin + tui_host
orchestration only, no lib module re-ported,
payload/root untouched. Delta: th_input_key
already mapped ctrl+-/ctrl+. to Undo/Redo and
th_edit_step already restored text+cursor
snapshots, but the bin key path never reached
them: th_ke_key dropped ctrl non-letters as
ctrl-continue, th_ke_ctrl had no letter==4 arm,
and plain EOT exited unconditionally, so
undo/redo and ctrl+d Delete were unreachable.
ThKe gains an undo switch, default off so every
prior entry stays frozen and prior oracle lines
stay byte-identical; the bin entry and the
undowire script turn it on (edit.graphe stays
1). Undo on, kind1 ctrl code 45/46 dispatch
Undo/Redo before the ctrl letters (lib
tui_app.ml input_key_of_event order; shift/meta
alongside ctrl still dispatch, as lib checks
only has-Ctrl), with labels undo/redo on a
successful restore and undo-empty/redo-empty on
an empty stack (lib tui_input.ml: empty stack
leaves state unchanged). A successful undo/redo
hides ac in th_hw_after_label and neither
refreshes ac (lib autocomplete = None on
restore; step_with_candidates refresh list
excludes Undo/Redo), while an empty-stack
undo/redo keeps ac exactly as it was. Ctrl+d,
as a key event or plain EOT byte, is the Delete
arm (grapheme cluster / selection delete as
editwire, ac refresh as Delete) except on an
empty normal-mode prompt, where app.exit claims
it first and exit is kept (lib comment at the
ctrl+d arm); empty shell mode is a Delete
no-op, not exit, and a mid-payload EOT deletes
and continues the payload. Anchor clears on
restore and undo/redo depths move between the
stacks exactly as the snapshot step already
did; redo clears on the next replace. Line mode
never paints, selects, or copies, as before.
Not wired, disclosed per item: super+z /
super+shift+z undo/redo (decoder folds super
into meta, meta+z stays meta-continue),
ctrl+shift+d Delete_line (kept ctrl-continue,
not Delete), legacy 0x1f byte for ctrl+-
(stays ctrl-continue; kitty CSI-u 45;5u /
46;5u / 100;5u are the wired forms), pasted /
mentions / files chip snapshot restore
(snapshot carries text+cursor only, chips are
not restored or adjusted on undo/redo),
drive-phase undo/redo/ctrl+d (poll-consumed
while a submit drive runs, as other edit keys),
full UAX #29 segmentation (same host subset as
graphewire/editwire: no Hangul-jamo,
SpacingMark, Prepend, Indic-virama conjunct,
tag-sequence or full Extend tables; ZWJ joins
any next codepoint where lib GB11 joins
pictographic only; th_cp_width subset ranges),
word-step grapheme classes, legacy CSI
arrow/delete/home/end forms (decoder extracts
kitty CSI 1;mods letter / CSI-u only; legacy
ESC[D / ESC[3~ stay plain verbatim for the
unwired Unescape filter, pre-existing),
transcript off-screen stitch + sidebar/tab
clip, dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge autoscroll,
host clipboard spawn (no spawn extern; OSC52
only), editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: edit|<key> and cursor|<n> as editwire
(edit|Undo bypasses the hw ac-hide, it is a
direct step injection) plus tdirs|/tfile|/
tclear/tdisc and reply|/ev|/cfg|/tui|/envc|/
mux|/speed|/accel|/now|/show|/dismiss/
activate/tick as graphewire. Caps/theme/paint/
settle/mouse/selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/graphe/
edit semantics unchanged: caps scheme recorded
only, theme cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure, mouse
status facts, enter 1003h, selwire OSC52 copy,
scrollwire speed/acceleration, toastwire
queue/overlay, manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire word/line
selection, themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint subset,
widewire display-width cells, graphewire
grapheme paint/selection/multiclick/toast,
editwire grapheme edit step/delete. Validation
is native only: oracle double-run (byte mirror)
+ dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented run 0
diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap
arena, so the runner executes the prior
segments plus undowire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
undowire preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Legacywire wiring landed (TUI82, parent
4f39278a1633 TUI81 undowire, cumulative 620):
segment legacywire, tui_bin + tui_host
orchestration only, no lib module re-ported,
payload/root untouched. Delta: th_decoder_feed
extracted kitty CSI forms only; legacy CSI
(ESC[A/B/C/D/F/H arrows/home/end, ESC[Z
shift-tab, ESC[2~/3~/5~/6~/7~/8~ insert/delete/
page/home/end, ESC[3;5~ tilde-with-modifiers,
F-key tildes 11~..24~) and SS3 (ESC O
A/B/C/D/F/H/P/Q/R/S) fell into the plain chunk
verbatim for the unwired notty Unescape filter,
so on a terminal without kitty progressive
enhancement those keys inserted literal bytes
instead of moving the edit cursor (lib
tui_notty.ml decoder_feed extracts kitty forms
before notty and feeds everything else to
Notty.Unescape, which decodes the legacy forms
to the same Arrow/Home/End/Delete/Insert/Page/
Function/Tab events). ThDecoder gains a legacy
switch, default off so every prior entry stays
frozen and prior oracle lines stay
byte-identical; the bin entry and the
legacywire script turn it on (undo/graphe/wide
stay 1). Legacy on, a CSI the kitty parser
rejects is mapped through the existing
th_letter_key / th_tilde_key tables (plus rxvt
1~/4~ home/end; modifier wire values decode
through th_kitty_mods, so ESC[3;5~ is
ctrl-Delete word-forward, ESC[7;2~ shift-Home
selects) and enqueued as the same
key:<kind>:<code>:<mods> event with the plain
chunk flushed first, so plain and key events
keep arrival order with no reordering; SS3
finals map through th_letter_key, and a split
SS3 tail waits in decoder pending like a split
CSI. The decoder now tracks bracketed paste
(200~/201~) and does not intercept legacy
bytes while pasting: they stay in the plain
chunk and insert literally, including a legacy
sequence split across reads inside paste.
Caps/mouse/paste priority in th_decoder_feed is
unchanged: caps replies first, then SGR
mouse/hover, then paste start/end, then kitty,
then legacy; focus-in/resize invalidate, caps
scheme recorded only, mouse status facts and
enter 1003h are as before. Up/down legacy
arrows reach history recall / ac move, shift-tab
reaches the tab arm, insert/page/function reach
key-continue, exactly as the same kitty key
kinds did. Line mode never paints, selects, or
copies, as before, and the line-mode entry
returns before the decoder is created. Not
wired, disclosed per item: modifyOtherKeys
ESC[27;mods;code~ (three-field tilde stays
plain), linux-console ESC[[A..E F1-F5, X10
mouse ESC[M + three bytes (SGR mouse only;
th_x10_mouse remains uncalled by the decoder),
alt/meta ESC+char legacy forms (ESC b/f/d stay
plain Escape + char insert; meta word ops are
kitty key events only), rxvt SS3 lowercase
ctrl arrows and SS3 keypad finals, CSI letter
forms with a non-1 first field (ESC[5A,
ESC[;5D), F13-F20 tildes 25~..34~, CSI E
(center), private-marker CSI bodies (? < > =
$), kitty CSI-u inside bracketed paste still
extracted before paste handling (pre-existing
decoder priority, as lib decoder_feed), caps/
mouse extraction inside paste (same
pre-existing priority), ev|paste:start script
injection does not set decoder paste state
(real 200~ bytes do), shift-tab routes through
the plain tab arm with no reverse ac move
(existing kind5 handling), super+z /
ctrl+shift+d Delete_line / legacy 0x1f byte
(undowire disclosure), pasted/mentions/files
chip snapshot restore, drive-phase legacy keys
poll-consumed while a submit drive runs, full
UAX #29 segmentation (same host subset as
graphewire/editwire/undowire), word-step
grapheme classes, transcript off-screen stitch
+ sidebar/tab clip, dialog/tab/scrollbar/
transcript mouse targets beyond the toast box,
edge autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec, system
theme generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: reply| raw decoder bytes (the legacy
cases feed real legacy bytes through
th_decoder_feed, not ev| key injection) plus
edit|<key>/cursor|<n>, tdirs|/tfile|/tclear/
tdisc and cfg|/tui|/envc|/mux|/speed|/accel|/
now|/show|/dismiss/activate/tick and tp|
transport settle as undowire. Caps/theme/paint/
settle/mouse/selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/graphe/
edit/undo semantics unchanged: theme cli.json
semantics, sync/truecolor disclosure, selwire
OSC52 copy, scrollwire speed/acceleration,
toastwire queue/overlay, manualwire right/
Ctrl+C copy + selection-key clear,
multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire display-width
cells, graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme edit
step/delete, undowire ctrl+-/ctrl+. undo/redo +
ctrl+d Delete. Validation is native only:
oracle double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1, --fn-size-error
5000) + as/ld segmented run 0 diff; run-file
disabled. The whole-harness native run exhausts
the static 256 MiB heap arena, so the runner
executes the prior segments plus legacywire
(TH_SEGMENT) and concatenates in oracle order.
Pty --script legacywire preset added. Mini Kit
untouched; AJ2 not executed; nothing added to
25027.

Altwire wiring landed (TUI83, parent
fccf7e49c68b TUI82 legacywire, cumulative 620):
segment altwire, tui_bin + tui_host
orchestration only, no lib module re-ported,
payload/root untouched. Delta: legacywire left
alt/meta ESC+char plain verbatim, so ESC b/f/d/
a/e reached the edit buffer as a plain Escape
plus the literal char and meta word/visual-line
ops were kitty CSI-u only (lib tui_notty.ml
decoder_feed extracts kitty forms before notty
and feeds everything else to Notty.Unescape,
which decodes ESC+printable/utf8 as a meta key,
ESC ESC in one read as one meta-escape -- the
double-esc interrupt needs two independent
presses -- and ESC+DEL as meta-backspace; lib
tui_app.ml input_key_of_event maps meta b/f/d/
a/e and meta+shift select variants, other meta
is Other; lib tui_input.ml Visual_line_home/end
and Select_visual_*). ThDecoder gains an alt
switch and ThKe gains an alt switch, both
default off so every prior entry stays frozen
and prior oracle lines stay byte-identical; the
bin entry and the altwire script turn both on
(legacy/undo/graphe/wide stay 1). Alt on,
outside bracketed paste: ESC+printable (32..126)
enqueues key:1 with meta, uppercase carrying
shift as well; ESC+utf8 enqueues key:2 with
meta (a truncated utf8 tail waits in decoder
pending like a split CSI, invalid/overlong/
surrogate sequences stay plain); ESC ESC in the
same read enqueues one key:3 meta-escape, which
ke answers meta-continue with no Escape step
(shell mode and autocomplete stay, as lib
Escape is mods=[] only); ESC+DEL enqueues key:6
meta, reaching Delete_word_backward. The plain
chunk flushes first, so plain and key events
keep arrival order with no reordering.
Bracketed-paste state is tracked in the decoder
(legacywire) and alt bytes inside paste are not
intercepted: they stay in the plain chunk and
insert literally, including an ESC split across
reads inside paste. Caps/mouse/paste priority
in th_decoder_feed is unchanged: caps replies
first, then SGR mouse/hover, then paste
start/end, then kitty, then legacy CSI/SS3,
then alt; focus-in/resize invalidate, caps
scheme recorded only, mouse status facts and
enter 1003h are as before. ke meta handling is
completed under the alt switch: the ascii letter
is lowercased as lib, meta+shift a/e/f/b select
visual-line-home/end and word forward/backward
(uppercase ESC A/E/F/B and kitty lowercase with
shift both reach them), meta a/e are visual-line
home/end, meta b/f/d keep word forward/backward
and delete-word-forward, and every other meta
printable/utf8/escape is meta-continue with no
insert. Visual-line home/end move to the
logical line start/end: ThEdit carries no wrap
width, so the visual row equals the logical line
(exact when the prompt is unwrapped). Line mode
never paints, selects, or copies, as before, and
the line-mode entry returns before the decoder
is created. Not wired, disclosed per item:
visual wrap-row home/end for a wrapped prompt
(no wrap width in ThEdit; logical-line fallback
above), alt split across reads (a lone ESC at
the end of a read is a plain Escape immediately
and the next read's char inserts plain; only a
truncated utf8 tail after ESC is held in
pending), ESC+ctrl-char / ESC+CR / ESC+LF /
ESC+TAB meta-enter/meta-tab forms and ESC+BS
(0x08) meta-backspace (all stay plain Escape +
the control byte; ESC+DEL is wired),
modifyOtherKeys ESC[27;mods;code~, linux-console
ESC[[A..E F1-F5, X10 mouse ESC[M + three bytes
(SGR mouse only), rxvt SS3 lowercase ctrl arrows
and SS3 keypad finals, CSI letter forms with a
non-1 first field (ESC[5A, ESC[;5D), F13-F20
tildes 25~..34~, CSI E (center), private-marker
CSI bodies (? < > = $), kitty CSI-u and caps/
mouse extraction inside bracketed paste
(pre-existing decoder priority, as lib
decoder_feed), ev|paste:start script injection
does not set decoder paste state (real 200~
bytes do), shift-tab routes through the plain
tab arm with no reverse ac move (existing kind5
handling), super+z / ctrl+shift+d Delete_line /
legacy 0x1f byte (undowire disclosure),
pasted/mentions/files chip snapshot restore,
drive-phase alt keys poll-consumed while a
submit drive runs, full UAX #29 segmentation
(same host subset as graphewire/editwire/
undowire), word-step grapheme classes,
transcript off-screen stitch + sidebar/tab
clip, dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge autoscroll,
host clipboard spawn (no spawn extern; OSC52
only), editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: reply| raw decoder bytes (the alt cases
feed real ESC-prefix bytes through
th_decoder_feed, not ev| key injection) plus
edit|<key>/cursor|<n>, tdirs|/tfile|/tclear/
tdisc and cfg|/tui|/envc|/mux|/speed|/accel|/
now|/show|/dismiss/activate/tick and tp|
transport settle as legacywire. Caps/theme/
paint/settle/mouse/selection/scroll/toast/
manual/multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy semantics unchanged:
theme cli.json semantics, sync/truecolor
disclosure, selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire display-width
cells, graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme edit
step/delete, undowire ctrl+-/ctrl+. undo/redo +
ctrl+d Delete, legacywire legacy CSI/SS3 key
decode. Validation is native only: oracle
double-run (byte mirror) + dump-sa + build-asm
(SA_NO_INLINE=1, --fn-size-error 5000) + as/ld
segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes the
prior segments plus altwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
altwire preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Ctrlshiftwire wiring landed (TUI84, parent
c81722679e90 TUI83 altwire, cumulative 620):
segment ctrlshiftwire, tui_bin + tui_host
orchestration only, no lib module re-ported, no
new extern, payload/root untouched. Delta:
th_input_key already mapped ctrl+shift+a/e/d to
Select_line_home/Select_line_end/Delete_line and
th_edit_step already had the semantics, but the
bin ke path could not reach them: kitty CSI-u
produces code 65/69/68 with mods 5 (the decoder
uppercases ctrl letters), th_ke_key kind1 ctrl
only recognised 99/45/46/68-without-shift/
97-122, so 65/69 fell to ctrl-continue, the
68+shift arm explicitly kept Delete_line
unwired, and every other ctrl+shift uppercase
letter also fell to ctrl-continue, against lib
tui_notty.ml is_ctrl lowercasing the ascii
letter and lib tui_app.ml input_key_of_event
checking the ctrl+shift variants before plain
ctrl. ThKe gains a ctrlshift switch, default
off so every prior entry stays frozen and prior
oracle lines stay byte-identical; the bin entry
and the ctrlshiftwire script turn it on
(alt/legacy/undo/graphe/wide stay 1).
Ctrlshift on, kind1 ctrl: the ascii letter is
lowercased (uppercase kitty code and lowercase
code with the shift bit both reach the same
dispatch, as lib), ctrl+shift a/e/d dispatch
Select_line_home/Select_line_end/Delete_line
first, and every other ctrl letter routes
through the existing ctrl letter path exactly
as plain ctrl: c is interrupt on an empty
normal buffer and Ctrl_c otherwise, k/u/w/b/f
kill/word/left/right, g Editor, z suspend, l
repaint, d Delete (grapheme/selection) except
empty normal mode where app.exit keeps the
exit, and p/n/x and the rest stay
ctrl-continue. Plain kitty ctrl letters, which
also arrive as uppercase code with mods 4,
lowercase the same way, so kitty ctrl+a/e/k/w/
b/c/g/z/l now match the plain-byte path.
Ctrl+-/ctrl+. undo/redo keep dispatching,
including with shift alongside (45/46 are not
letters), and ctrl+d Delete / empty-normal exit
are unchanged. Meta alongside ctrl+shift still
dispatches the ctrl variants first, as lib
input_key_of_event. Line mode never paints,
selects, or copies, as before, and the
line-mode entry returns before the decoder is
created. Not wired, disclosed per item:
super+z and super+shift+z undo/redo and super+a
Select_all (the decoder folds super/hyper/meta
into the meta bit, so they are indistinguishable
from alt: super+z is meta-continue, super+a is
meta Visual_line_home, not Select_all), legacy
0x1f ctrl+- byte (ctrl-continue; kitty CSI-u
45;5u/46;5u/100;5u wired), modifyOtherKeys
ESC[27;mods;code~, linux-console ESC[[A..E
F1-F5, X10 mouse ESC[M + three bytes (SGR mouse
only), rxvt SS3 lowercase ctrl arrows and SS3
keypad finals, F13-F20 tildes 25~..34~, CSI E
(center), CSI letter forms with a non-1 first
field (ESC[5A, ESC[;5D), private-marker CSI
bodies (? < > = $), shift-tab agent.cycle /
autocomplete reverse move (existing kind5 tab
arm, no reverse ac move), alt split across
reads (a lone ESC at the end of a read is a
plain Escape immediately and the next read's
char inserts plain; only a truncated utf8 tail
after ESC is held in pending), ESC+ctrl-char /
ESC+CR / ESC+LF / ESC+TAB meta-enter/meta-tab
forms and ESC+BS (0x08) meta-backspace (plain
Escape + the control byte; ESC+DEL is wired),
visual wrap-row home/end for a wrapped prompt
(no wrap width in ThEdit; logical-line
fallback), pasted/mentions/files chip snapshot
restore (text+cursor only), drive-phase
ctrl+shift keys poll-consumed while a submit
drive runs, full UAX #29 segmentation (same
host subset as graphewire/editwire/undowire),
word-step grapheme classes, transcript
off-screen stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse targets
beyond the toast box, edge autoscroll, host
clipboard spawn (no spawn extern; OSC52 only),
editor real-exec, system theme generation,
save_setting write-back, dialog-theme-list,
theme toggle/ac dispatch, oklch full migration
and the full token set (subset only). Script
injections disclosed per item: reply| raw
decoder bytes (the ctrlshift cases feed real
kitty CSI-u bytes through th_decoder_feed, not
ev| key injection, except the named ev|
lowercase/uppercase+shift forms) plus
edit|<key>/cursor|<n>, tdirs|/tfile|/tclear/
tdisc and cfg|/tui|/envc|/mux|/speed|/accel|/
now|/show|/dismiss/activate/tick and tp|
transport settle as altwire. Caps/theme/paint/
settle/mouse/selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/graphe/
edit/undo/legacy/alt semantics unchanged: caps
scheme recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter 1003h,
selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire display-width
cells, graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme edit
step/delete, undowire ctrl+-/ctrl+. undo/redo +
ctrl+d Delete, legacywire legacy CSI/SS3 key
decode, altwire alt/meta ESC-prefix decode.
Validation is native only: oracle double-run
(byte mirror) + dump-sa + build-asm
(SA_NO_INLINE=1, --fn-size-error 5000) + as/ld
segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes the
prior segments plus ctrlshiftwire (TH_SEGMENT)
and concatenates in oracle order. Pty --script
ctrlshiftwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Acmovewire wiring landed (TUI85, parent
8348d576e1e6 TUI84 ctrlshiftwire, cumulative
620): segment acmovewire, tui_bin + tui_host
orchestration only, no lib module re-ported, no
new extern, payload/root untouched. Delta: lib
tui_app.ml maps ctrl+p/n to Ctrl_p/Ctrl_n and
lib tui_input.ml moves the autocomplete
selection with wrap (autocomplete_move -1/+1)
when ac is visible and keeps Continue when
hidden, but the bin hw path never intercepted
them: plain bytes 16/14 fell to ctrl-continue
in the ke plain path and kitty ctrl p/n fell
through th_ke_key to ctrl-continue (ctrlshift
lowercasing routed p/n to the plain ctrl path,
which has no p/n arm), so the ac selection
could only move with the up/down arrows. ThHw
gains an acmove switch, default off so every
prior entry stays frozen and prior oracle lines
stay byte-identical; the bin entry and the
acmovewire script turn it on
(ctrlshift/alt/legacy/undo/graphe/wide stay 1).
Acmove on, the hw layer intercepts plain
ctrl+p/n bytes (16/14, per unit inside a plain
payload so arrival order and the ac state at
that unit apply) and kitty key ctrl p/n
(ctrl+shift uppercase code 80/78 and
lowercase code with the shift bit both reach
the same dispatch, meta alongside ctrl still
dispatches the ctrl route first, as lib
input_key_of_event). Ac visible: th_ac_move
wraps the selection (selected +/- 1 modulo the
option count, single-option and zero-option
lists stay put) reusing the ac-up/ac-down
labels, with no refresh, so the selection
persists across moves and query/options stay
untouched; the next edit unit refreshes and
resets the selection exactly as before. Ac
hidden: the ctrl-continue label and state are
unchanged, no history recall (up/down arrows
keep history), no edit or selection change.
Paste state stays literal: pasted payloads
delegate whole before the plain-unit loop, so
16/14 and kitty p/n bytes inside bracketed
paste insert verbatim. Line mode never paints,
selects, or copies, as before, and the
line-mode entry returns before the decoder is
created. Not wired, disclosed per item:
shift-tab agent.cycle / autocomplete reverse
move (existing kind5 tab arm, no reverse ac
move), super+z and super+shift+z undo/redo and
super+a Select_all (the decoder folds
super/hyper/meta into the meta bit, so they are
indistinguishable from alt: super+p/n are
meta-continue and do not move ac, super+z is
meta-continue, super+a is meta
Visual_line_home, not Select_all), legacy 0x1f
ctrl+- byte (ctrl-continue; kitty CSI-u
45;5u/46;5u/100;5u wired), modifyOtherKeys
ESC[27;mods;code~, linux-console ESC[[A..E
F1-F5, X10 mouse ESC[M + three bytes (SGR mouse
only), rxvt SS3 lowercase ctrl arrows and SS3
keypad finals, F13-F20 tildes 25~..34~, CSI E
(center), CSI letter forms with a non-1 first
field (ESC[5A, ESC[;5D), private-marker CSI
bodies (? < > = $), alt split across reads (a
lone ESC at the end of a read is a plain Escape
immediately and the next read's char inserts
plain; only a truncated utf8 tail after ESC is
held in pending), ESC+ctrl-char / ESC+CR /
ESC+LF / ESC+TAB meta-enter/meta-tab forms and
ESC+BS (0x08) meta-backspace (plain Escape +
the control byte; ESC+DEL is wired), visual
wrap-row home/end for a wrapped prompt (no wrap
width in ThEdit; logical-line fallback),
pasted/mentions/files chip snapshot restore
(text+cursor only), drive-phase ctrl+p/n keys
poll-consumed while a submit drive runs, full
UAX #29 segmentation (same host subset as
graphewire/editwire/undowire), word-step
grapheme classes, transcript off-screen stitch
+ sidebar/tab clip, dialog/tab/scrollbar/
transcript mouse targets beyond the toast box,
edge autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec, system
theme generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: reply| raw decoder bytes (the acmove
cases feed real plain 16/14 bytes and kitty
CSI-u bytes through th_decoder_feed, not ev|
key injection, except the named ev|
lowercase/uppercase+shift forms) plus
edit|<key>/cursor|<n>, tdirs|/tfile|/tclear/
tdisc and cfg|/tui|/envc|/mux|/speed|/accel|/
now|/show|/dismiss/activate/tick and tp|
transport settle as ctrlshiftwire.
Caps/theme/paint/settle/mouse/selection/scroll/
toast/manual/multiclick/themedisc/builtin/v2/
wide/graphe/edit/undo/legacy/alt/ctrlshift
semantics unchanged: caps scheme recorded
only, theme cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure, mouse
status facts, enter 1003h, selwire OSC52 copy,
scrollwire speed/acceleration, toastwire
queue/overlay, manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire word/line
selection, themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint subset,
widewire display-width cells, graphewire
grapheme paint/selection/multiclick/toast,
editwire grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode, ctrlshiftwire
ctrl+shift select/delete-line + ctrl letter
lowercasing. Validation is native only: oracle
double-run (byte mirror) + dump-sa + build-asm
(SA_NO_INLINE=1, --fn-size-error 5000) + as/ld
segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes the
prior segments plus acmovewire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
acmovewire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Visualwire wiring landed (TUI86, parent
ceafcc3bd765 TUI85 acmovewire, cumulative
620): segment visualwire, tui_bin + tui_host
orchestration only, no lib module re-ported, no
new extern, payload/root untouched. Delta: the
pure core th_visual_row / th_visual_move /
th_offset_at_visual_col already existed (lib
tui_input.ml visual_row / Select_up /
Select_down over tui_util wrap_rows) but the
bin hw path never used it: meta a/e and the
meta+shift select variants fell through
th_ke_key to th_edit_step, which degraded
Visual_line_home/end and
Select_visual_line_home/end to the logical
line because ThEdit carries no wrap width, and
shift+up/down (legacy ESC[1;2A/B and kitty
arrow forms) fell into th_hw_up/down ignoring
mods, so they moved the autocomplete selection
or recalled history instead of extending the
selection by visual rows. ThHw gains a visual
switch plus visual_goal, default off/-1 so
every prior entry stays frozen and prior oracle
lines stay byte-identical; the bin entry and
the visualwire script turn it on
(acmove/ctrlshift/alt/legacy/undo/graphe/wide
stay 1). Visual on, the hw layer intercepts
meta a/e (alt ESC form and kitty CSI-u;
the shift select variants reach through
the ESC A/E uppercase form and ev| key
injection, ctrl
alongside meta still dispatches the ctrl route
first: ctrl+meta a/e stay Line_home/Line_end
and ctrl+meta+shift a/e stay
Select_line_home/Select_line_end) moving the
cursor to the visual row start (alt+a) or stop
(alt+e) at h.width via th_visual_row, the
shift variants keeping the selection anchor,
goal cleared and ac refreshed exactly as the
continue label did through th_ke_key. It also
intercepts shift+up/down (shift bit only, ctrl
or meta alongside still Select_up/Select_down
as lib input_key_of_event, legacy and kitty
arrow forms and ev| key injection alike)
extending the selection by th_visual_move with
visual_goal as goal_col: first visual row up
lands at offset 0, last visual row down lands
at end of text, the goal column is remembered
across short rows and cleared at the boundary,
and neither the autocomplete selection nor
history is touched (ac refresh follows the
continue label, so a visible ac re-queries at
the new cursor and resets its selection, as
other cursor moves do). Plain up/down keep ac
move / history, the other alt keys (b/f/d and
the shift word variants) are unchanged, paste
state stays literal (pasted ESC a and
shift-arrow bytes insert verbatim), and line
mode never paints, selects, or copies, as
before. Not wired, disclosed per item:
h.width is the terminal cols (the same basis
th_hw_sync_rows already used for first/last
row facts), not the lib textarea inner width
(state.width set from the textarea layout), so
wrap rows can differ from lib when the prompt
chrome narrows the textarea; kitty meta+shift a/e select variants (the
decoder drops the shift bit for non-ctrl
ascii CSI-u, mods & 6, so 97;4u/65;4u
arrive as meta a/e home/end without
selection, and super+shift+a likewise;
the ESC A/E form carries shift and
selects); goal_col clear
timing is approximated (any other key event
except release, and any plain payload including
paste, clears it in the hw layer, but script
cursor|/edit|/resize| ops and mouse/selection/
drive-consumed paths do not, where lib
move_to/insert/submit clear it); shift-tab
agent.cycle / autocomplete reverse move
(existing kind5 tab arm, no reverse ac move);
super+z and super+shift+z undo/redo and
super+a Select_all (the decoder folds
super/hyper/meta into the meta bit, so super+a
is now meta Visual_line_home and
super+shift+a Select_visual_line_home, not
Select_all, and super+z is meta-continue);
legacy 0x1f ctrl+- byte (ctrl-continue; kitty
CSI-u 45;5u/46;5u/100;5u wired);
modifyOtherKeys ESC[27;mods;code~,
linux-console ESC[[A..E F1-F5, X10 mouse
ESC[M + three bytes (SGR mouse only), rxvt SS3
lowercase ctrl arrows and SS3 keypad finals,
F13-F20 tildes 25~..34~, CSI E (center), CSI
letter forms with a non-1 first field (ESC[5A,
ESC[;5D), private-marker CSI bodies
(? < > = $), alt split across reads (a lone
ESC at the end of a read is a plain Escape
immediately and the next read's char inserts
plain; only a truncated utf8 tail after ESC is
held in pending), ESC+ctrl-char / ESC+CR /
ESC+LF / ESC+TAB meta-enter/meta-tab forms and
ESC+BS (0x08) meta-backspace (plain Escape +
the control byte; ESC+DEL is wired), pasted/
mentions/files chip snapshot restore
(text+cursor only), drive-phase meta a/e and
shift+up/down keys poll-consumed while a
submit drive runs, full UAX #29 segmentation
(same host subset as
graphewire/editwire/undowire), word-step
grapheme classes, transcript off-screen stitch
+ sidebar/tab clip, dialog/tab/scrollbar/
transcript mouse targets beyond the toast box,
edge autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec, system
theme generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: reply| raw decoder bytes (the visualwire
cases feed real ESC a/e/A/E, kitty CSI-u and
legacy/kitty shift-arrow bytes through
th_decoder_feed, not ev| key injection, except
the named ev| forms) plus edit|<key>/cursor|<n>
and resize|<cols>x<rows> (which syncs h.width
to the paint cols) and tdirs|/tfile|/tclear/
tdisc and cfg|/tui|/envc|/mux|/speed|/accel|/
now|/show|/dismiss/activate/tick and tp|
transport settle as acmovewire.
Caps/theme/paint/settle/mouse/selection/scroll/
toast/manual/multiclick/themedisc/builtin/v2/
wide/graphe/edit/undo/legacy/alt/ctrlshift/
acmove semantics unchanged: caps scheme
recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter 1003h,
selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire display-width
cells, graphewire grapheme
paint/selection/multiclick/toast, editwire
grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode, ctrlshiftwire
ctrl+shift select/delete-line + ctrl letter
lowercasing, acmovewire ctrl+p/n autocomplete
move. Validation is native only: oracle
double-run (byte mirror) + dump-sa + build-asm
(SA_NO_INLINE=1, --fn-size-error 5000) + as/ld
segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes the
prior segments plus visualwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
visualwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Fnkeywire wiring landed (TUI87, parent
3796643dc059 TUI86 visualwire, cumulative
620): segment fnkeywire, tui_bin + tui_host
orchestration only, no lib module re-ported, no
new extern, payload/root untouched. Delta: the
legacy decoder th_tilde_key stopped at F12
(24~), so F13-F20 tildes 25/26/28/29/31/32/33/
34~ (including the modifier field) fell into
the plain chunk and the bin inserted the
ESC[25~ bytes as text; linux-console ESC[[A-E
(F1-F5), rxvt SS3 lowercase a-d (ctrl arrows)
and SS3 keypad p-y likewise fell plain and
inserted literally. Lib decoder_feed feeds
non-kitty bytes to Notty.Unescape, which
produces Function/Arrow/ASCII events for these
forms, and the host already had the kind13
F-key, kind9 arrow and kind1 ascii mapping
primitives (th_event_key_string f13..f20,
th_input_key ctrl-arrow word moves). ThDecoder
gains a fnkey switch, default off so every
prior entry stays frozen and prior oracle lines
stay byte-identical; the bin entry and the
fnkeywire script turn it on
(legacy/alt/visual/acmove/ctrlshift/undo/
graphe/wide stay 1). Fnkey on, the decoder
maps F13-F20 tildes with an optional modifier
field through th_kitty_mods into kind13 (the
kitty :event subfield on the modifier field is
accepted for press/repeat; :3 release is
dropped by the existing kitty sentinel before
the fnkey attempt), linux-console ESC[[A-E
into kind13 F1-F5 with no modifiers (a split
ESC[[ tail at the end of a read waits in
pending like a split CSI/SS3, and ESC[[ plus a
non-A-E byte stays plain verbatim), rxvt SS3
a-d into kind9 ctrl arrows (a up, b down,
c right, d left; ctrl+left/right are the
existing word moves, ctrl+up/down keep the
existing Up/Down ac/history route exactly as
kitty ctrl arrows do), and SS3 keypad p-y into
kind1 ascii digits 0-9 inserting as text.
Strict body discipline mirrors the legacy CSI
forms: private markers, empty fields, a colon
in the first field, a second colon, or more
than two fields stay plain verbatim, as do the
tilde gaps 16~/22~/27~/30~/35~. Plain chunks
flush before every extracted event so arrival
order is kept, bracketed-paste state is never
intercepted (pasted F13/linux/SS3 bytes insert
literally), caps/mouse/paste/kitty/legacy/alt
priority is unchanged (the fnkey attempt runs
after caps, SGR mouse, paste markers, the
kitty parser and the legacy CSI mapping), and
line mode never paints, selects, or copies, as
before. Not wired, disclosed per item: CSI E
center (notty has no Center key type, semantics
uncertain), CSI letter forms with a non-1 first
field (ESC[5A, ESC[;5D), modifyOtherKeys
ESC[27;mods;code~, X10 mouse ESC[M + three
bytes (SGR mouse only), private-marker CSI
bodies (? < > = $), SS3 keypad operators
m/l/n/o/j/k and keypad enter M (digits p-y
only), shift-tab agent.cycle / autocomplete
reverse move (existing kind5 tab arm, no
reverse ac move), super+z and super+shift+z
undo/redo and super+a Select_all (the decoder
folds super/hyper/meta into the meta bit, so
super+a is meta Visual_line_home,
super+shift+a Select_visual_line_home, and
super+z meta-continue), legacy 0x1f ctrl+- byte
(ctrl-continue; kitty CSI-u 45;5u/46;5u/100;5u
wired), alt split across reads (a lone ESC at
the end of a read is a plain Escape immediately
and the next read's char inserts plain; only a
truncated utf8 tail after ESC is held in
pending), ESC+ctrl-char / ESC+CR / ESC+LF /
ESC+TAB meta-enter/meta-tab forms and ESC+BS
(0x08) meta-backspace (plain Escape + the
control byte; ESC+DEL is wired), kitty
meta+shift a/e select variants (the decoder
drops the shift bit for non-ctrl ascii CSI-u,
mods & 6, so 97;4u/65;4u arrive as meta a/e
home/end without selection; the ESC A/E form
carries shift and selects), pasted/mentions/
files chip snapshot restore (text+cursor only),
drive-phase fnkey keys poll-consumed while a
submit drive runs, full UAX #29 segmentation
(same host subset as
graphewire/editwire/undowire), word-step
grapheme classes, transcript off-screen stitch
+ sidebar/tab clip, dialog/tab/scrollbar/
transcript mouse targets beyond the toast box,
edge autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec, system
theme generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: reply| raw decoder bytes (the fnkeywire
cases feed real F13-F20 tilde, linux ESC[[A-E
and SS3 bytes through th_decoder_feed, not ev|
key injection, except the named ev| form) plus
edit|<key>/cursor|<n> and resize|<cols>x<rows>
and tdirs|/tfile|/tclear/tdisc and cfg|/tui|/
envc|/mux|/speed|/accel|/now|/show|/dismiss/
activate/tick and tp| transport settle as
visualwire. Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/multiclick/
themedisc/builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/visual semantics
unchanged: caps scheme recorded only, theme
cli.json semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status facts,
enter 1003h, selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire display-width
cells, graphewire grapheme
paint/selection/multiclick/toast, editwire
grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode, ctrlshiftwire
ctrl+shift select/delete-line + ctrl letter
lowercasing, acmovewire ctrl+p/n autocomplete
move, visualwire visual-row home/end +
shift+up/down select. Validation is native
only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented run
0 diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap
arena, so the runner executes the prior
segments plus fnkeywire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
fnkeywire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

X10wire wiring landed (TUI88, parent
186cb1606ab6 TUI87 fnkeywire, cumulative
620): segment x10wire, tui_bin + tui_host
orchestration only, no lib module re-ported, no
new extern, payload/root untouched. Delta: the
pure core th_x10_mouse already existed but the
decoder never called it; th_decoder_feed
extracted only SGR mouse (CSI <button;x;y M/m),
so a legacy X10 report ESC[M + three bytes
(button/x/y each +32) fell into the plain chunk
verbatim and the bin inserted the bytes as text.
Enter already sends 1000+1006+1003, so a
terminal without SGR support falls back to X10
reporting and mouse, wheel and selection all
break (literal ESC[M bytes in the prompt). Lib
decoder_feed feeds non-kitty bytes to
Notty.Unescape, which produces Mouse events for
the X10 form, and the downstream mouse:/hover:
consumers (mousewire status, selwire selection,
scrollwire wheel, toastwire hover, manualwire,
multiclickwire) already exist. ThDecoder gains
an x10 switch, default off so every prior entry
stays frozen and prior oracle lines stay
byte-identical; the bin entry and the x10wire
script turn it on (legacy/alt/fnkey/visual/
acmove/ctrlshift/undo/graphe/wide stay 1). X10
on, ESC[M with an empty CSI body plus the next
three bytes decode through th_x10_mouse (button
bits low2/shift/meta/ctrl/motion/wheel/extra,
release = low2 3 with no motion/wheel, 0-based
coords) into the same mouse:<kind>:<button>:<x>:
<y>:<mods> and hover:<x>,<y> queue as SGR,
including trailing-hover coalescing, so press/
release/drag/hover/wheel+mods all reach the
existing consumers unchanged. Plain chunks flush
before every extracted event so arrival order is
kept; a split ESC[M tail at the end of a read
(0-2 of the three bytes present) waits in
pending like a split CSI/SS3/linux form and
completes on the next read; if any of the three
bytes is < 32 the report is invalid and ESC[M
stays plain verbatim with the following bytes
processed normally (th_x10_mouse kind 0 is the
sole validator, so a coordinate byte of exactly
32 yields x/y -1 downstream, pinned by case);
bracketed-paste state is never intercepted
(pasted X10 bytes insert literally), caps/SGR/
paste/kitty/legacy/fnkey/alt priority is
unchanged (the X10 attempt runs after caps, SGR
mouse, paste markers, the kitty parser, the
legacy CSI mapping and the fnkey attempt), and
line mode never paints, selects, or copies, as
before. Not wired, disclosed per item: X10
coordinate ceiling 223 (protocol itself, one
byte per coordinate; SGR has no such cap), 1015
urxvt mouse (CSI button;x;y M decimal) and 1005
utf8 mouse, modifyOtherKeys ESC[27;mods;code~,
CSI E center (notty has no Center key type,
semantics uncertain), CSI letter forms with a
non-1 first field (ESC[5A, ESC[;5D),
private-marker CSI bodies (? < > = $), SS3
keypad operators m/l/n/o/j/k and keypad enter M
(digits p-y only), shift-tab agent.cycle /
autocomplete reverse move (existing kind5 tab
arm, no reverse ac move), super+z and
super+shift+z undo/redo and super+a Select_all
(the decoder folds super/hyper/meta into the
meta bit, so super+a is meta Visual_line_home,
super+shift+a Select_visual_line_home, and
super+z meta-continue), legacy 0x1f ctrl+- byte
(ctrl-continue; kitty CSI-u 45;5u/46;5u/100;5u
wired), alt split across reads (a lone ESC at
the end of a read is a plain Escape immediately
and the next read's char inserts plain; only a
truncated utf8 tail after ESC is held in
pending), ESC+ctrl-char / ESC+CR / ESC+LF /
ESC+TAB meta-enter/meta-tab forms and ESC+BS
(0x08) meta-backspace (plain Escape + the
control byte; ESC+DEL is wired), kitty
meta+shift a/e select variants (the decoder
drops the shift bit for non-ctrl ascii CSI-u,
mods & 6, so 97;4u/65;4u arrive as meta a/e
home/end without selection; the ESC A/E form
carries shift and selects), pasted/mentions/
files chip snapshot restore (text+cursor only),
drive-phase X10 mouse poll-consumed while a
submit drive runs, full UAX #29 segmentation
(same host subset as
graphewire/editwire/undowire), word-step
grapheme classes, transcript off-screen stitch
+ sidebar/tab clip, dialog/tab/scrollbar/
transcript mouse targets beyond the toast box,
edge autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec, system
theme generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: reply| raw decoder bytes (the x10wire
cases feed real ESC[M three-byte reports
through th_decoder_feed, not ev| mouse
injection, except the named ev| form) plus
edit|<key>/cursor|<n> and resize|<cols>x<rows>
and tdirs|/tfile|/tclear/tdisc and cfg|/tui|/
envc|/mux|/speed|/accel|/now|/show|/dismiss/
activate/tick and tp| transport settle as
fnkeywire. Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/multiclick/
themedisc/builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/visual/fnkey
semantics unchanged: caps scheme recorded only,
theme cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure, mouse
status facts, enter 1003h, selwire OSC52 copy,
scrollwire speed/acceleration, toastwire
queue/overlay, manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire word/line
selection, themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint subset,
widewire display-width cells, graphewire
grapheme paint/selection/multiclick/toast,
editwire grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode, ctrlshiftwire
ctrl+shift select/delete-line + ctrl letter
lowercasing, acmovewire ctrl+p/n autocomplete
move, visualwire visual-row home/end +
shift+up/down select, fnkeywire F13-F20/linux/
SS3 key decode. Validation is native only:
oracle double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1, --fn-size-error
5000) + as/ld segmented run 0 diff; run-file
disabled. The whole-harness native run exhausts
the static 256 MiB heap arena, so the runner
executes the prior segments plus x10wire
(TH_SEGMENT) and concatenates in oracle order.
Pty --script x10wire preset added. Mini Kit
untouched; AJ2 not executed; nothing added to
25027.

Urxvt wiring landed (TUI89, parent
deac12355e79 TUI88 x10wire, cumulative 620):
segment urxvt, tui_bin + tui_host
orchestration only, no lib module re-ported, no
new extern, payload/root untouched. Delta: lib
notty enables 1015 urxvt mouse (the restore
sequence already clears 1005/1015,
tui_notty.ml:1200-1211) and Notty.Unescape
produces Mouse events for the urxvt form, but
host enter sent only 1000/1006/1003 and
th_decoder_feed extracted only SGR mouse (CSI
<button;x;y M/m) and legacy X10 (ESC[M + three
bytes), so an urxvt report ESC[Cb;Cx;CyM
(Cb=button+32 decimal, Cx/Cy 1-based) fell into
the plain chunk verbatim and the bin inserted
the bytes as text; a terminal answering in
urxvt form (1015 negotiated, or rxvt-unicode
defaults) broke mouse, wheel and selection.
The downstream mouse:/hover: consumers
(mousewire status, selwire selection,
scrollwire wheel, toastwire hover, manualwire,
multiclickwire) already exist. ThDecoder gains
an urxvt switch, default off so every prior
entry stays frozen and prior oracle lines stay
byte-identical; the bin entry and the urxvt
script turn it on (legacy/alt/fnkey/x10/visual/
acmove/ctrlshift/undo/graphe/wide stay 1).
Urxvt on, ESC[Cb;Cx;CyM with a strict
three-field decimal body decodes through
th_urxvt_mouse + th_mouse_from_button (button
bits low2/shift/meta/ctrl/motion/wheel/extra,
release = low2 3 with no motion/wheel, 0-based
coords out) into the same mouse:<kind>:
<button>:<x>:<y>:<mods> and hover:<x>,<y> queue
as SGR/X10, including trailing-hover
coalescing, so press/release/drag/hover/
wheel+mods all reach the existing consumers
unchanged. Coordinate basis disclosed: Cx/Cy
are 1-based on the wire (Cx-1/Cy-1 out, the
notty/xterm 1015 basis); strictness disclosed:
exactly three nonempty all-digit fields, each
<= 1000000 (overflow cap, leading zeros
accepted), Cb >= 32 and Cx/Cy >= 1, final M
only (urxvt has no final-m release form);
empty fields, private markers (? > = $ and the
SGR '<' form, which still routes to SGR
first), colon subfields, >3 or <3 fields,
embedded spaces and over-cap fields all stay
plain verbatim. Plain chunks flush before every
extracted event so arrival order is kept; a
split urxvt tail waits in pending like any
split CSI and completes on the next read;
bracketed-paste state is never intercepted
(pasted urxvt bytes insert literally), caps/
SGR/paste/kitty/legacy/fnkey/x10/alt priority
is unchanged (the urxvt attempt runs after
caps, SGR mouse, paste markers, the kitty
parser, the legacy CSI mapping, the fnkey
attempt and the X10 attempt), and line mode
never paints, selects, or copies, as before.
Enter: the new bin entry sets fx.urxvt so enter
appends 1015h after the kitty push
(th_enter_sequence_urxvt; notty parity, order
approximated and disclosed -- notty's own
enable order inside Term.create is not
reproduced byte-for-byte, and 1005 is not
enabled); prior entries keep th_enter_sequence
byte-identical and restore already clears
1015l. Not wired, disclosed per item: 1005
utf8 mouse (coordinate bytes are utf8-encoded
and ambiguous against the X10 three-byte form
once 1015/SGR are negotiated; not enabled on
enter), modifyOtherKeys ESC[27;mods;code~,
CSI E center (notty has no Center key type,
semantics uncertain), CSI letter forms with a
non-1 first field (ESC[5A, ESC[;5D),
private-marker CSI bodies (? < > = $), SS3
keypad operators m/l/n/o/j/k and keypad enter M
(digits p-y only), shift-tab agent.cycle /
autocomplete reverse move (existing kind5 tab
arm, no reverse ac move), super+z and
super+shift+z undo/redo and super+a Select_all
(the decoder folds super/hyper/meta into the
meta bit, so super+a is meta Visual_line_home,
super+shift+a Select_visual_line_home, and
super+z meta-continue), legacy 0x1f ctrl+- byte
(ctrl-continue; kitty CSI-u 45;5u/46;5u/100;5u
wired), alt split across reads (a lone ESC at
the end of a read is a plain Escape immediately
and the next read's char inserts plain; only a
truncated utf8 tail after ESC is held in
pending), ESC+ctrl-char / ESC+CR / ESC+LF /
ESC+TAB meta-enter/meta-tab forms and ESC+BS
(0x08) meta-backspace (plain Escape + the
control byte; ESC+DEL is wired), kitty
meta+shift a/e select variants (the decoder
drops the shift bit for non-ctrl ascii CSI-u,
mods & 6, so 97;4u/65;4u arrive as meta a/e
home/end without selection; the ESC A/E form
carries shift and selects), pasted/mentions/
files chip snapshot restore (text+cursor only),
drive-phase urxvt mouse poll-consumed while a
submit drive runs, full UAX #29 segmentation
(same host subset as
graphewire/editwire/undowire), word-step
grapheme classes, transcript off-screen stitch
+ sidebar/tab clip, dialog/tab/scrollbar/
transcript mouse targets beyond the toast box,
edge autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec, system
theme generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: reply| raw decoder bytes (the urxvt cases
feed real ESC[Cb;Cx;CyM reports through
th_decoder_feed, not ev| mouse injection, except
the named ev| form) plus edit|<key>/cursor|<n>
and resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/speed|/
accel|/now|/show|/dismiss/activate/tick and tp|
transport settle as x10wire. Caps/theme/paint/
settle/mouse/selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/graphe/
edit/undo/legacy/alt/ctrlshift/acmove/visual/
fnkey/x10 semantics unchanged: caps scheme
recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter 1003h,
selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire display-width
cells, graphewire grapheme
paint/selection/multiclick/toast, editwire
grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode, ctrlshiftwire
ctrl+shift select/delete-line + ctrl letter
lowercasing, acmovewire ctrl+p/n autocomplete
move, visualwire visual-row home/end +
shift+up/down select, fnkeywire F13-F20/linux/
SS3 key decode, x10wire legacy X10 mouse
decode. Validation is native only: oracle
double-run (byte mirror) + dump-sa + build-asm
(SA_NO_INLINE=1, --fn-size-error 5000) + as/ld
segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes the
prior segments plus urxvt (TH_SEGMENT) and
concatenates in oracle order. Pty --script
urxvt preset added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Altctrlwire wiring landed (TUI90, parent
0a2b2446f1ff TUI89 urxvt, cumulative 620):
segment altctrlwire, tui_bin + tui_host
orchestration only, no lib module re-ported, no
new extern, payload/root untouched. Delta:
th_alt_scan returns none for ESC+ctrl/CR/LF/
TAB/BS, so the ESC fell into the plain chunk
(an Escape step) and the control byte then
dispatched bare: on a non-kitty terminal
alt+Enter was Escape+submit (lib is_return is
ctrl-M alone and a modified return is
Enter/Newline, tui_notty.ml:1271-75), alt+Tab
was Escape+Tab, alt+BS was Escape+single-char
backspace (lib Backspace+Meta is
Delete_word_backward, tui_app.ml:7104-07), and
ESC+ctrl+c was Escape+interrupt. The
downstream kind4 Newline / kind5 Tab / kind6
meta delete-word and ke ctrl mappings already
exist. ThDecoder gains an altctrl switch and
ThKe an altctrl switch, both default off so
every prior entry stays frozen and prior
oracle lines stay byte-identical; the bin
entry and the altctrlwire script turn both on
(legacy/alt/fnkey/x10/urxvt/visual/acmove/
ctrlshift/undo/graphe/wide stay 1). Altctrl
on, ESC+CR and ESC+LF decode as key:4:0:2
(kind4 meta) and the ke kind4 arm treats a
meta/ctrl-modified return as Newline like
shift+return (never submit, and the hw ac
arm skips ac select for a modified return);
ESC+TAB decodes as key:5:0:2 (kind5 meta, the
existing Tab arm, ac complete included);
ESC+BS decodes as key:6:0:2 (kind6 meta,
Delete_word_backward); ESC+ctrl byte for
bytes 1-26 and 28-31 decodes as kind1 with
code 64+byte (A-Z, then 92-95 for
ctrl-backslash/]/^/_) and mods meta|ctrl (6),
the kitty ctrl-letter convention, routing
through the existing ke ctrl path (lib is_ctrl
lowercases: a/e line home/end, b/f left/right,
k/u/w kills, d Delete or empty-normal exit, c
interrupt/Ctrl_c, g editor, z suspend, l
repaint, p/n ac move via the acmove arm, other
letters ctrl-continue). Byte-shape disclosure:
ESC+ctrl+h/i/j/m arrive as the BS/TAB/LF/CR
bytes and take the kind6/5/4 meta arms, ESC+
ctrl+[ is the existing ESC ESC meta-escape,
ESC+ctrl+? is the existing ESC+DEL
meta-backspace, and ESC+NUL (0) stays plain
verbatim (Escape + NUL plain). Plain chunks
flush before every extracted key so arrival
order is kept; bracketed-paste state is never
intercepted (pasted ESC+control bytes insert
literally, CR/LF folding to newline inserts as
before), caps/SGR/paste/kitty/legacy/fnkey/
x10/urxvt/alt priority is unchanged (the
altctrl scan runs only when the alt scan
leaves the ESC form plain), and line mode
never paints, selects, or copies, as before.
Kitty modified-return forms (ESC[13;3u meta,
ESC[13;5u ctrl) now also reach Newline through
the gated ke arm in the new entry only; prior
entries keep their frozen behavior. Not wired,
disclosed per item: 1005 utf8 mouse (byte
ambiguity with X10, not enabled on enter),
modifyOtherKeys ESC[27;mods;code~, CSI E
center, CSI letter forms with a non-1 first
field, private-marker CSI bodies, SS3 keypad
operators m/l/n/o/j/k and keypad enter M,
shift-tab agent.cycle / autocomplete reverse
move, super+z and super+shift+z undo/redo and
super+a Select_all (the decoder folds super
into meta), legacy 0x1f ctrl+- byte on its own
(ctrl-continue; ESC+0x1f is kind1 code 95
meta|ctrl ctrl-continue, not undo), alt split
across reads (a lone ESC at the end of a read
is a plain Escape immediately and the next
read's control byte dispatches bare; only a
truncated utf8 tail after ESC is held in
pending), kitty meta+shift a/e select variants
(the decoder drops the shift bit for non-ctrl
ascii CSI-u), pasted/mentions/files chip
snapshot restore, drive-phase altctrl
poll-consumed while a submit drive runs, full
UAX #29 segmentation (same host subset as
graphewire/editwire/undowire), word-step
grapheme classes, transcript off-screen stitch
+ sidebar/tab clip, dialog/tab/scrollbar/
transcript mouse targets beyond the toast box,
edge autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec, system
theme generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: reply| raw decoder bytes (the altctrlwire
cases feed real ESC+control bytes through
th_decoder_feed, not ev| key injection, except
the named ev| forms) plus edit|<key>/cursor|<n>
and resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/speed|/
accel|/now|/show|/dismiss/activate/tick and tp|
transport settle as urxvt. Caps/theme/paint/
settle/mouse/selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/graphe/
edit/undo/legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt semantics unchanged: caps
scheme recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter 1003h +
1015h, selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-key
clear, multiclickwire word/line selection,
themediscwire custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire display-width
cells, graphewire grapheme
paint/selection/multiclick/toast, editwire
grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode, ctrlshiftwire
ctrl+shift select/delete-line + ctrl letter
lowercasing, acmovewire ctrl+p/n autocomplete
move, visualwire visual-row home/end +
shift+up/down select, fnkeywire F13-F20/linux/
SS3 key decode, x10wire legacy X10 mouse
decode, urxvt 1015 mouse decode. Validation is
native only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented run 0
diff; run-file disabled. The whole-harness
native run exhausts the static 256 MiB heap
arena, so the runner executes the prior
segments plus altctrlwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
altctrlwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Keypadwire wiring landed (TUI91, parent
27ca4c7aab09 TUI90 altctrlwire, cumulative
620): segment keypadwire, tui_bin + tui_host
orchestration only, no lib module re-ported, no
new extern, payload/root untouched. Delta: the
SS3 branch decoded legacy arrows/home/end/F1-F4
and, since fnkeywire, rxvt SS3 a-d ctrl arrows
and keypad digits p-y, but the application-
keypad (DECKPAM) operator finals m/l/n/o/j/k/X
and keypad enter M fell plain verbatim, so on
an application-keypad terminal the bin inserted
the ESC O bytes as text and keypad Enter never
submitted, while downstream kind1 ascii insert
and kind4 Enter (ac select like plain Enter)
already exist. ThDecoder gains a keypad switch,
default off so every prior entry stays frozen
and prior oracle lines stay byte-identical; the
bin entry and the keypadwire script turn it on
(legacy/alt/fnkey/x10/urxvt/altctrl/visual/
acmove/ctrlshift/undo/graphe/wide stay 1).
Keypad on, ESC O m decodes as key:1:45:0 (-),
l as key:1:44:0 (,), n as key:1:46:0 (.), o as
key:1:47:0 (/), j as key:1:42:0 (*), k as
key:1:43:0 (+), X as key:1:61:0 (=), all kind1
ascii inserts through the existing edit path,
and ESC O M decodes as key:4:0:0 (kind4 Enter,
mods 0: submit, and ac-visible select exactly
like plain Enter; alt/ctrl-modified return
Newline stays with altctrlwire). Keypad digits
p-y stay with fnkeywire (kind1 0-9); kitty
keypad codepoints stay with the kitty decoder.
Plain chunks flush before every extracted key so
arrival order is kept; a split SS3 tail (ESC O
at the end of a read) waits in pending like a
split CSI, while a lone ESC is a plain Escape
immediately and the following O<final> bytes
insert as plain text (alt split disclosed);
bracketed-paste state is never intercepted
(pasted ESC O operator/enter bytes insert
literally), caps/SGR/paste/kitty/legacy/fnkey/
x10/urxvt/alt/altctrl priority is unchanged
(the keypad table runs only when the legacy and
fnkey SS3 tables leave the final unmapped), and
line mode never paints, selects, or copies, as
before. Unmapped SS3 finals (Z, e-i, space,
tilde, and the rest) stay plain verbatim. Not
wired, disclosed per item: 1005 utf8 mouse
(byte ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;code~, CSI
E center, CSI letter forms with a non-1 first
field, private-marker CSI bodies, shift-tab
agent.cycle / autocomplete reverse move,
super+z and super+shift+z undo/redo and super+a
Select_all (the decoder folds super into meta),
legacy 0x1f ctrl+- byte on its own
(ctrl-continue; ESC+0x1f is kind1 code 95
meta|ctrl ctrl-continue, not undo), alt split
across reads (a lone ESC at the end of a read
is a plain Escape immediately and the next
read's bytes dispatch bare; only a truncated
utf8 tail after ESC and a split SS3/CSI tail
are held in pending), ESC+NUL plain verbatim,
kitty meta+shift a/e select variants (the
decoder drops the shift bit for non-ctrl ascii
CSI-u), pasted/mentions/files chip snapshot
restore, drive-phase keypad poll-consumed while
a submit drive runs, full UAX #29 segmentation
(same host subset as graphewire/editwire/
undowire), word-step grapheme classes,
transcript off-screen stitch + sidebar/tab
clip, dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge autoscroll,
host clipboard spawn (no spawn extern; OSC52
only), editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac dispatch,
oklch full migration and the full token set
(subset only). Script injections disclosed per
item: reply| raw decoder bytes (the keypadwire
cases feed real ESC O bytes through
th_decoder_feed, not ev| key injection, except
the named ev| forms) plus edit|<key>/cursor|<n>
and resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/speed|/
accel|/now|/show|/dismiss/activate/tick and tp|
transport settle as altctrlwire. Caps/theme/
paint/settle/mouse/selection/scroll/toast/
manual/multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/acmove/
visual/fnkey/x10/urxvt/altctrl semantics
unchanged: caps scheme recorded only, theme
cli.json semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status facts,
enter 1003h + 1015h, selwire OSC52 copy,
scrollwire speed/acceleration, toastwire
queue/overlay, manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire word/line
selection, themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint subset,
widewire display-width cells, graphewire
grapheme paint/selection/multiclick/toast,
editwire grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode, ctrlshiftwire
ctrl+shift select/delete-line + ctrl letter
lowercasing, acmovewire ctrl+p/n autocomplete
move, visualwire visual-row home/end +
shift+up/down select, fnkeywire F13-F20/linux/
SS3 key decode (keypad digits p-y included),
x10wire legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/CR/LF/TAB/
BS decode. Validation is native only: oracle
double-run (byte mirror) + dump-sa + build-asm
(SA_NO_INLINE=1, --fn-size-error 5000) + as/ld
segmented run 0 diff; run-file disabled. The
whole-harness native run exhausts the static
256 MiB heap arena, so the runner executes the
prior segments plus keypadwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
keypadwire preset added. Mini Kit untouched;
AJ2 not executed; nothing added to 25027.

Shiftabwire wiring landed (TUI92, parent
eb359cdeb562 TUI91 keypadwire, cumulative
620): segment shiftabwire, tui_bin +
tui_host orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: the decoder already
produced kind5+shift for legacy ESC[Z /
ESC[1;2Z and kitty ESC[9;2u, but the hw
layer routed every kind5 through the
mods-blind th_hw_tab, so ac-visible
shift-tab wrongly completed the
autocomplete selection and ac-hidden
shift-tab refreshed it, while lib binds
shift+tab to agent.cycle (tui_keybind.ml
agent.cycle default shift+tab;
cycle_agent_dir direction +1 in
tui_app.ml: next selectable agent in list
order wrapping, a current agent outside
the list lands on the second entry, a
single-entry list lands on its head, an
empty list is a silent no-op) and the bin
agents input is still empty, so the real
bin wrongly completed. ThHw gains a
shiftab switch plus agent_cur, default off
/ empty so every prior entry stays frozen
and prior oracle lines stay byte-identical;
the bin entry and the shiftabwire script
turn it on (legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/ctrlshift/
undo/graphe/wide stay 1). Shiftab on, the
hw layer intercepts kind5 with mods == 1
exactly (shift only) before th_hw_tab and
cycles the agents segment of the option
table: label agent-cycle:<id> with
agent_cur updated, or agent-cycle-empty on
an empty table; either way no ac complete,
no refresh, and ac visible/query/selected
state is untouched. The script table is
the fixture build,plan with current outside
the list (first shift-tab lands plan) and
the agents|<csv> / agent|<id> script
injections replace the table / current id
(empty csv clears the table, the bin
shape); the bin agents input stays empty
until its registry face wires, so bin
shift-tab is the empty-table no-op: no
complete, no refresh, ac unchanged, no
literal insert. Plain Tab (mods 0),
alt+Tab (mods 2, ESC+TAB and kitty
ESC[9;3u) and ctrl+shift+tab (mods 5,
ESC[1;6Z / kitty ESC[9;6u) keep the
existing tab route unchanged;
bracketed-paste state is never intercepted
(pasted ESC[Z bytes insert literally), a
split CSI tail waits in pending while a
lone ESC is a plain Escape immediately
(alt split disclosed), plain chunks flush
before the extracted key so arrival order
is kept, caps/SGR/paste/kitty/legacy/
fnkey/x10/urxvt/alt/altctrl/keypad
priority is unchanged, and line mode
never paints, selects, or copies, as
before. Not wired, disclosed per item:
agent.cycle.reverse (lib default none, no
key bound), ac reverse move on shift-tab
(lib shift+tab is agent.cycle, not an ac
move; ac move stays ctrl+p/n acmovewire),
dialog/modal shift-tab reverse step (no
dialog face in the host loop), agent color
sync and paint agent name (no agents
payload in the bin; agent_cur is host state
only), agents real source/injection in the
bin (table empty until the registry face
wires), ctrl+shift+tab session tab previous
and alt+shift+tab (both keep the tab
route), 1005 utf8 mouse (byte ambiguity
with X10, not enabled on enter),
modifyOtherKeys ESC[27;mods;code~, CSI E
center, CSI letter forms with a non-1
first field, private-marker CSI bodies,
super+z and super+shift+z undo/redo and
super+a Select_all (the decoder folds
super into meta), legacy 0x1f ctrl+- byte
on its own (ctrl-continue; ESC+0x1f is
kind1 code 95 meta|ctrl ctrl-continue, not
undo), alt split across reads (a lone ESC
at the end of a read is a plain Escape
immediately and the next read's bytes
dispatch bare; only a truncated utf8 tail
after ESC and a split SS3/CSI tail are
held in pending), ESC+NUL plain verbatim,
kitty meta+shift a/e select variants (the
decoder drops the shift bit for non-ctrl
ascii CSI-u), pasted/mentions/files chip
snapshot restore, drive-phase shiftab
poll-consumed while a submit drive runs,
full UAX #29 segmentation (same host subset
as graphewire/editwire/undowire), word-step
grapheme classes, transcript off-screen
stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge
autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec,
system theme generation, save_setting
write-back, dialog-theme-list, theme
toggle/ac dispatch, oklch full migration
and the full token set (subset only).
Script injections disclosed per item:
reply| raw decoder bytes (the shiftabwire
cases feed real ESC[Z / kitty bytes through
th_decoder_feed, not ev| key injection,
except the named ev| forms) plus agents|/
agent| table/current injection and
edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/
speed|/accel|/now|/show|/dismiss/activate/
tick and tp| transport settle as
keypadwire. Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/multiclick/
themedisc/builtin/v2/wide/graphe/edit/
undo/legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad semantics
unchanged: caps scheme recorded only,
theme cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure,
mouse status facts, enter 1003h + 1015h,
selwire OSC52 copy, scrollwire
speed/acceleration, toastwire
queue/overlay, manualwire right/Ctrl+C
copy + selection-key clear, multiclickwire
word/line selection, themediscwire custom
discovery, builtinwire 32 builtin v1
themes, v2wire opencode-classic + custom
v2 paint subset, widewire display-width
cells, graphewire grapheme
paint/selection/multiclick/toast, editwire
grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/delete-line
+ ctrl letter lowercasing, acmovewire
ctrl+p/n autocomplete move, visualwire
visual-row home/end + shift+up/down
select, fnkeywire F13-F20/linux/SS3 key
decode (keypad digits p-y included),
x10wire legacy X10 mouse decode, urxvt
1015 mouse decode, altctrlwire
ESC+ctrl/CR/LF/TAB/BS decode, keypadwire
SS3 keypad operator/enter decode.
Validation is native only: oracle
double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1, --fn-size-error
5000) + as/ld segmented run 0 diff;
run-file disabled. The whole-harness native
run exhausts the static 256 MiB heap arena,
so the runner executes the prior segments
plus shiftabwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
shiftabwire preset added. Mini Kit
untouched; AJ2 not executed; nothing added
to 25027.

Ctrltabwire wiring landed (TUI93, parent
097a1e5b373b TUI92 shiftabwire, cumulative
760): segment ctrltabwire, tui_bin +
tui_host orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: the decoder already
produced kind5 mods4/5 for kitty
ESC[9;5u / ESC[9;6u and legacy ESC[1;6Z
(ESC[1;5Z forces the shift bit in
th_letter_key Z, so it decodes mods5
previous), but the hw layer routed every
kind5 except shift-tab through the
mods-blind th_hw_tab, so ac-visible
ctrl+tab / ctrl+shift+tab wrongly
completed the autocomplete selection and
ac-hidden ctrl+tab refreshed it, while lib
binds ctrl+tab to session.tab.next and
ctrl+shift+tab to session.tab.previous
(tui_keybind.ml; cycle_tab in
tui_sidebar.ml: next/previous tab in list
order wrapping, an active tab outside the
list lands on the first entry going next
and the last going previous, an empty list
is a silent no-op) and the bin has no
session tabs input, so the real bin wrongly
completed. ThHw gains a ctrltab switch plus
tabs_csv / tab_cur, default off / empty so
every prior entry stays frozen and prior
oracle lines stay byte-identical; the bin
entry and the ctrltabwire script turn it on
(legacy/alt/fnkey/x10/urxvt/altctrl/keypad/
visual/acmove/ctrlshift/undo/graphe/wide/
shiftab stay 1). Ctrltab on, the hw layer
intercepts kind5 with mods == 4 (next) or
mods == 5 (previous) before shiftab/tab
and cycles the tabs table: label
session-tab:<id> with tab_cur updated, or
session-tab-empty on an empty table; either
way no ac complete, no refresh, and ac
visible/query/selected state is untouched.
The script table is the fixture tab-a,tab-b
with current outside the list (first next
lands tab-a, first previous lands tab-b)
and the tabs|<csv> / tab|<id> script
injections replace the table / current id
(empty csv clears the table, the bin
shape); the bin tabs input stays empty
until its session face wires, so bin
ctrl+tab is the empty-table no-op: no
complete, no refresh, ac unchanged, no
literal insert. Plain Tab (mods 0),
shift-tab (mods 1, agent.cycle shiftabwire)
and alt+Tab (mods 2) keep their existing
routes unchanged; bracketed-paste state is
never intercepted (pasted kitty bytes
insert literally), a split CSI tail waits
in pending while a lone ESC is a plain
Escape immediately (alt split disclosed),
plain chunks flush before the extracted key
so arrival order is kept,
caps/SGR/paste/kitty/legacy/fnkey/x10/
urxvt/alt/altctrl/keypad/shiftab priority
is unchanged, and line mode never paints,
selects, or copies, as before. Not wired,
disclosed per item: alt+down / alt+up
same-binding session tab next/previous
(they keep the history route),
next_unread / previous_unread tab jumps,
tab select/close/reopen/history faces,
tabs real source/persistence in the bin
(table empty until the session face wires),
dialog/modal ctrl+tab, agent.cycle.reverse
(lib default none), ac reverse move,
dialog shift-tab reverse step, agent color
sync and paint agent name, agents real
source in the bin, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on enter),
modifyOtherKeys ESC[27;mods;code~, CSI E
center, CSI letter forms with a non-1
first field, private-marker CSI bodies,
super+z and super+shift+z undo/redo and
super+a Select_all (the decoder folds
super into meta), legacy 0x1f ctrl+- byte
on its own, alt split across reads,
ESC+NUL plain verbatim, kitty meta+shift
a/e select variants, pasted/mentions/files
chip snapshot restore, drive-phase
ctrltab poll-consumed while a submit drive
runs, full UAX #29 segmentation, word-step
grapheme classes, transcript off-screen
stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge
autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec,
system theme generation, save_setting
write-back, dialog-theme-list, theme
toggle/ac dispatch, oklch full migration
and the full token set (subset only).
Script injections disclosed per item:
reply| raw decoder bytes (the ctrltabwire
cases feed real kitty/legacy bytes through
th_decoder_feed, not ev| key injection,
except the named ev| forms) plus tabs|/
tab| table/current injection and agents|/
agent| and edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/
speed|/accel|/now|/show|/dismiss/activate/
tick and tp| transport settle as
shiftabwire. Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/multiclick/
themedisc/builtin/v2/wide/graphe/edit/
undo/legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad/shiftab
semantics unchanged: caps scheme recorded
only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter
1003h + 1015h, selwire OSC52 copy,
scrollwire speed/acceleration, toastwire
queue/overlay, manualwire right/Ctrl+C
copy + selection-key clear, multiclickwire
word/line selection, themediscwire custom
discovery, builtinwire 32 builtin v1
themes, v2wire opencode-classic + custom
v2 paint subset, widewire display-width
cells, graphewire grapheme
paint/selection/multiclick/toast, editwire
grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/delete-line
+ ctrl letter lowercasing, acmovewire
ctrl+p/n autocomplete move, visualwire
visual-row home/end + shift+up/down
select, fnkeywire F13-F20/linux/SS3 key
decode, x10wire legacy X10 mouse decode,
urxvt 1015 mouse decode, altctrlwire
ESC+ctrl/CR/LF/TAB/BS decode, keypadwire
SS3 keypad operator/enter decode,
shiftabwire shift-tab agent.cycle.
Validation is native only: oracle
double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1, --fn-size-error
5000) + as/ld segmented run 0 diff;
run-file disabled. The whole-harness native
run exhausts the static 256 MiB heap arena,
so the runner executes the prior segments
plus ctrltabwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
ctrltabwire preset added. Mini Kit
untouched; AJ2 not executed; nothing added
to 25027.

Alttabwire wiring landed (TUI94, parent
ba2cb097410e TUI93 ctrltabwire, cumulative
770): segment alttabwire, tui_bin +
tui_host orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: lib binds alt+down to
session.tab.next and alt+up to
session.tab.previous, the same binding as
ctrl+tab / ctrl+shift+tab
(tui_keybind.ml:73-74; cycle_tab in
tui_sidebar.ml: next/previous tab in list
order wrapping, an active tab outside the
list lands on the first entry going next
and the last going previous, an empty list
is a silent no-op), and the decoder
already produced kind9 code1/code0 mods2
for ESC[1;3B / ESC[1;3A (kitty letter
form, first field 1, wire mods 3; the
colon event form ESC[1;3:1B / :2 repeat
decodes the same, :3 release drops) and
kitty ESC[57353;3u / ESC[57352;3u, but the
hw layer routed kind9 up/down without
looking at mods (visual shift aside), so
ac-visible alt+down/up wrongly moved the
autocomplete selection and ac-hidden
alt+up/down wrongly recalled history,
while the bin has no session tabs input.
ThHw gains an alttab switch, default off
so every prior entry stays frozen and
prior oracle lines stay byte-identical;
the bin entry and the alttabwire script
turn it on (legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/ctrlshift/
undo/graphe/wide/shiftab/ctrltab stay 1).
Alttab on, the hw layer intercepts kind9
with mods == 2 exactly, code1 (next) or
code0 (previous), before the plain
up/down route and reuses th_hw_ctrltab
over the tabs table: label
session-tab:<id> with tab_cur updated, or
session-tab-empty on an empty table;
either way no ac move, no complete, no
refresh, no history recall, and ac
visible/query/selected state is untouched.
The script table is the fixture tab-a,tab-b
with current outside the list (first next
lands tab-a, first previous lands tab-b)
and the tabs|<csv> / tab|<id> script
injections replace the table / current id
(empty csv clears the table, the bin
shape); the bin tabs input stays empty
until its session face wires, so bin
alt+down/up is the empty-table no-op: no
complete, no refresh, ac unchanged, no
literal insert, no history recall. Plain
arrows (mods 0, ac move / history),
shift+up/down (mods 1, visual-row select),
ctrl+up/down (mods 4, ac move / history),
alt+shift+up/down (mods 3, visual-row
select route kept), alt+ctrl+up/down
(mods 6, ac move / history),
ctrl+shift+up/down (mods 5, visual-row
select) and alt+left/right word movement
keep their existing routes unchanged;
super+up/down folds into meta in the
decoder (wire 9) and therefore takes the
alt route, as disclosed below.
Bracketed-paste state is never intercepted
for alt+down/up (the decoder alttab paste
guard keeps kitty alt-arrow bytes plain
literal inside paste, where the kitty CSI
path previously extracted them; other
kitty forms inside paste keep the prior
extraction, disclosed),
a split CSI tail waits in pending while a
lone ESC is a plain Escape immediately
(alt split disclosed), plain chunks flush
before the extracted key so arrival order
is kept, caps/SGR/paste/kitty/legacy/
fnkey/x10/urxvt/alt/altctrl/keypad/
shiftab/ctrltab priority is unchanged,
and line mode never paints, selects, or
copies, as before. Not wired, disclosed
per item: alt+shift+down / alt+shift+up
next_unread / previous_unread tab jumps
(they keep the visual-row select route),
tab select/close/reopen/history faces,
tabs real source/persistence in the bin
(table empty until the session face
wires), dialog/modal alt arrows and
dialog ctrl+tab, diff-context alt-arrow
navigation, agent.cycle.reverse (lib
default none), ac reverse move, dialog
shift-tab reverse step, agent color sync
and paint agent name, agents real source
in the bin, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on enter),
modifyOtherKeys ESC[27;mods;code~, CSI E
center, CSI letter forms with a non-1
first field, private-marker CSI bodies,
super+z and super+shift+z undo/redo and
super+a Select_all (the decoder folds
super into meta), legacy 0x1f ctrl+- byte
on its own, alt split across reads,
ESC+NUL plain verbatim, kitty meta+shift
a/e select variants, pasted/mentions/files
chip snapshot restore, drive-phase
alttab poll-consumed while a submit drive
runs, full UAX #29 segmentation, word-step
grapheme classes, transcript off-screen
stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge
autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec,
system theme generation, save_setting
write-back, dialog-theme-list, theme
toggle/ac dispatch, oklch full migration
and the full token set (subset only).
Script injections disclosed per item:
reply| raw decoder bytes (the alttabwire
cases feed real kitty/legacy bytes through
th_decoder_feed, not ev| key injection,
except the named ev| forms) plus tabs|/
tab| table/current injection and agents|/
agent| and edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/
speed|/accel|/now|/show|/dismiss/activate/
tick and tp| transport settle as
ctrltabwire. Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/multiclick/
themedisc/builtin/v2/wide/graphe/edit/
undo/legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad/shiftab/
ctrltab semantics unchanged: caps scheme
recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter
1003h + 1015h, selwire OSC52 copy,
scrollwire speed/acceleration, toastwire
queue/overlay, manualwire right/Ctrl+C
copy + selection-key clear, multiclickwire
word/line selection, themediscwire custom
discovery, builtinwire 32 builtin v1
themes, v2wire opencode-classic + custom
v2 paint subset, widewire display-width
cells, graphewire grapheme
paint/selection/multiclick/toast, editwire
grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/delete-line
+ ctrl letter lowercasing, acmovewire
ctrl+p/n autocomplete move, visualwire
visual-row home/end + shift+up/down
select, fnkeywire F13-F20/linux/SS3 key
decode, x10wire legacy X10 mouse decode,
urxvt 1015 mouse decode, altctrlwire
ESC+ctrl/CR/LF/TAB/BS decode, keypadwire
SS3 keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab cycle.
Validation is native only: oracle
double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1, --fn-size-error
5000) + as/ld segmented run 0 diff;
run-file disabled. The whole-harness native
run exhausts the static 256 MiB heap arena,
so the runner executes the prior segments
plus alttabwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
alttabwire preset added. Mini Kit
untouched; AJ2 not executed; nothing added
to 25027.

Unreadwire wiring landed (TUI95, parent
3df8483c24d6 TUI94 alttabwire, cumulative
780): segment unreadwire, tui_bin +
tui_host orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: lib binds alt+shift+down
to session.tab.next_unread and
alt+shift+up to session.tab.previous_unread
(tui_keybind.ml:77-78; cycle_tab with
matches unread <> None in tui_sidebar.ml:
scan offset 1..len in list order wrapping,
an active tab outside the list starts
before the first entry going next and at
the first entry going previous, a sole
unread current tab cycles back onto
itself, no unread match is a silent
no-op), and the decoder already produced
kind9 code1/code0 mods3 for ESC[1;4B /
ESC[1;4A (kitty letter form, first field
1, wire mods 4; the colon event form
ESC[1;4:1B / :2 repeat decodes the same,
:3 release drops) and kitty ESC[57353;4u /
ESC[57352;4u, but the hw visual shift
intercept took mods3 up/down as visual-row
select, while the bin has no session tabs
or unread input. ThHw gains an unread
switch and an unread table, default
off/empty so every prior entry stays
frozen and prior oracle lines stay
byte-identical; the bin entry and the
unreadwire script turn it on (legacy/alt/
fnkey/x10/urxvt/altctrl/keypad/visual/
acmove/ctrlshift/undo/graphe/wide/shiftab/
ctrltab/alttab stay 1). Unread on, the hw
layer intercepts kind9 with mods == 3
exactly, code1 (next_unread) or code0
(previous_unread), before the visual shift
intercept and cycles the tabs table with
the matches-unread rule: label
session-tab-unread:<id> with tab_cur
updated, or session-tab-unread-empty when
the table is empty or no tab is unread;
either way no visual select, no ac move,
no complete, no refresh, no history
recall, and ac visible/query/selected
state is untouched; the visual goal clears
as for any other key. The script tables
are the fixture tabs tab-a,tab-b with
unread tab-b and current outside the list
(first next and first previous both land
tab-b, repeats cycle back onto tab-b) and
the tabs|<csv> / tab|<id> / unread|<csv>
script injections replace the tables /
current id (empty csv clears a table, the
bin shape); the bin tabs and unread inputs
stay empty until their session face wires,
so bin alt+shift+down/up is the
empty-table no-op: no complete, no
refresh, ac unchanged, no literal insert,
no history recall, no visual select.
Plain arrows (mods 0, ac move / history),
shift+up/down (mods 1, visual-row select),
alt+up/down (mods 2, session tab cycle),
ctrl+up/down (mods 4, ac move / history),
ctrl+shift+up/down (mods 5, visual-row
select), alt+ctrl+up/down (mods 6, ac move
/ history) and alt+shift+left/right word
select keep their existing routes
unchanged; super+shift+up/down folds into
meta in the decoder (wire 11) and
therefore takes the unread route, as
disclosed below. Bracketed-paste state is
never intercepted for alt+shift+down/up
(the decoder unread paste guard keeps
kitty alt+shift-arrow bytes plain literal
inside paste, where the kitty CSI path
previously extracted them; other kitty
forms inside paste keep the prior
extraction, disclosed), a split CSI tail
waits in pending while a lone ESC is a
plain Escape immediately (alt split
disclosed), plain chunks flush before the
extracted key so arrival order is kept,
caps/SGR/paste/kitty/legacy/fnkey/x10/
urxvt/alt/altctrl/keypad/shiftab/ctrltab/
alttab priority is unchanged, and line
mode never paints, selects, or copies, as
before. Not wired, disclosed per item:
unread real source/persistence in the bin
(tables empty until the session face
wires), unread activity vs error-unread
distinction and mark-read on activate,
tab select/close/reopen/history faces,
tabs real source/persistence in the bin,
dialog/modal alt+shift arrows and dialog
alt arrows and dialog ctrl+tab,
diff-context alt-arrow navigation,
agent.cycle.reverse (lib default none),
ac reverse move, dialog shift-tab reverse
step, agent color sync and paint agent
name, agents real source in the bin, 1005
utf8 mouse (byte ambiguity with X10, not
enabled on enter), modifyOtherKeys
ESC[27;mods;code~, CSI E center, CSI
letter forms with a non-1 first field,
private-marker CSI bodies, super+z and
super+shift+z undo/redo and super+a
Select_all (the decoder folds super into
meta, so super+shift+up/down takes the
unread route), legacy 0x1f ctrl+- byte on
its own, alt split across reads, ESC+NUL
plain verbatim, kitty meta+shift a/e
select variants, pasted/mentions/files
chip snapshot restore, drive-phase unread
poll-consumed while a submit drive runs,
full UAX #29 segmentation, word-step
grapheme classes, transcript off-screen
stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge
autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec,
system theme generation, save_setting
write-back, dialog-theme-list, theme
toggle/ac dispatch, oklch full migration
and the full token set (subset only).
Script injections disclosed per item:
reply| raw decoder bytes (the unreadwire
cases feed real kitty/legacy bytes through
th_decoder_feed, not ev| key injection,
except the named ev| forms) plus tabs|/
tab|/unread| table/current injection and
agents|/agent| and edit|<key>/cursor|<n>
and resize|<cols>x<rows> and tdirs|/
tfile|/tclear/tdisc and cfg|/tui|/envc|/
mux|/speed|/accel|/now|/show|/dismiss/
activate/tick and tp| transport settle as
alttabwire. Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/multiclick/
themedisc/builtin/v2/wide/graphe/edit/
undo/legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad/shiftab/
ctrltab/alttab semantics unchanged: caps
scheme recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status
facts, enter 1003h + 1015h, selwire OSC52
copy, scrollwire speed/acceleration,
toastwire queue/overlay, manualwire
right/Ctrl+C copy + selection-key clear,
multiclickwire word/line selection,
themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint subset,
widewire display-width cells, graphewire
grapheme paint/selection/multiclick/toast,
editwire grapheme edit step/delete,
undowire ctrl+-/ctrl+. undo/redo + ctrl+d
Delete, legacywire legacy CSI/SS3 key
decode, altwire alt/meta ESC-prefix
decode, ctrlshiftwire ctrl+shift
select/delete-line + ctrl letter
lowercasing, acmovewire ctrl+p/n
autocomplete move, visualwire visual-row
home/end + shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015 mouse
decode, altctrlwire ESC+ctrl/CR/LF/TAB/BS
decode, keypadwire SS3 keypad operator/
enter decode, shiftabwire shift-tab
agent.cycle, ctrltabwire ctrl+tab session
tab cycle, alttabwire alt+down/up session
tab cycle. Validation is native only:
oracle double-run (byte mirror) + dump-sa
+ build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena, so the runner
executes the prior segments plus
unreadwire (TH_SEGMENT) and concatenates
in oracle order. Pty --script unreadwire
preset added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Tabselectwire wiring landed (TUI96, parent
f66e2486b1e0 TUI95 unreadwire, cumulative
790): segment tabselectwire, tui_bin +
tui_host orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: lib binds ctrl+1 ..
ctrl+9 and ctrl+0 to session.tab.select.1
.. select.10 (tui_keybind.ml:113-122;
tab_key_of_event Leader_digit with digit
0 mapped to 10, sidebar nth_opt activate,
an out-of-range index is a silent no-op),
and the decoder already produced kind1
digit mods4 for kitty ESC[49;5u ..
ESC[48;5u (the colon event form
ESC[50;5:1u / :2 repeat decodes the same,
:3 release drops), but the hw layer had
no intercept, so ctrl+digit fell into the
ke ctrl route, while the bin has no
session tabs input. ThHw gains a
tabselect switch, default off so every
prior entry stays frozen and prior oracle
lines stay byte-identical; the bin entry
and the tabselectwire script turn it on
(legacy/alt/fnkey/x10/urxvt/altctrl/
keypad/visual/acmove/ctrlshift/undo/
graphe/wide/shiftab/ctrltab/alttab/unread
stay 1). Tabselect on, the hw layer
intercepts kind1 with mods == 4 exactly
and code 48..57 and activates the nth
entry of the tabs table (n = digit, 0 is
the tenth): label session-tab-select:<id>
with tab_cur updated, or
session-tab-empty when the table is empty
or n is out of range; either way no ke
ctrl route, no ac move, no complete, no
refresh, no history recall, no literal
insert, and ac visible/query/selected
state is untouched; the visual goal
clears as for any other key. The script
table is the fixture tabs tab-a,tab-b
(ctrl+1 / ctrl+2 select, ctrl+3..ctrl+0
are out of range) with unread tab-b, and
the tabs|<csv> / tab|<id> / unread|<csv>
script injections replace the tables /
current id (empty csv clears a table, the
bin shape); the bin tabs input stays
empty until its session face wires, so
bin ctrl+digit is the empty-table no-op:
no complete, no refresh, ac unchanged,
no literal insert. Plain digit (mods 0,
text insert), alt digit (mods 2, meta
route), leader digit (plain digit after
ctrl+x, leader resolution), ctrl+shift
digit (mods 5) and alt+ctrl digit (mods
6, meta+ctrl route) keep their existing
routes unchanged; super+ctrl digit folds
into meta in the decoder (wire 13) and
therefore takes the alt+ctrl route, as
disclosed below. Bracketed-paste state is
never intercepted for ctrl+digit (the
decoder tabselect paste guard keeps kitty
ctrl+digit bytes plain literal inside
paste, where the kitty CSI path
previously extracted them; other kitty
forms inside paste keep the prior
extraction, disclosed), a split CSI tail
waits in pending while a lone ESC is a
plain Escape immediately (alt split
disclosed), plain chunks flush before the
extracted key so arrival order is kept,
caps/SGR/paste/kitty/legacy/fnkey/x10/
urxvt/alt/altctrl/keypad/shiftab/ctrltab/
alttab/unread priority is unchanged, and
line mode never paints, selects, or
copies, as before. Not wired, disclosed
per item: leader digit / quick_switch
face, ctrl+i tab face, ctrl+shift+t tab
face, leader+w tab close, tab close/
reopen/history faces, tabs real source/
persistence in the bin (empty until the
session face wires), unread real source/
persistence and mark-read on activate,
dialog/modal ctrl+digit and dialog alt
arrows and dialog ctrl+tab, diff-context
alt-arrow navigation, agent.cycle.reverse
(lib default none), ac reverse move,
dialog shift-tab reverse step, agent
color sync and paint agent name, agents
real source in the bin, 1005 utf8 mouse
(byte ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;code~,
CSI E center, CSI letter forms with a
non-1 first field, private-marker CSI
bodies, super+z and super+shift+z
undo/redo and super+a Select_all (the
decoder folds super into meta, so
super+ctrl digit takes the alt+ctrl
route), legacy 0x1f ctrl+- byte on its
own, alt split across reads, ESC+NUL
plain verbatim, kitty meta+shift a/e
select variants, pasted/mentions/files
chip snapshot restore, drive-phase
tabselect poll-consumed while a submit
drive runs, full UAX #29 segmentation,
word-step grapheme classes, transcript
off-screen stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge
autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec,
system theme generation, save_setting
write-back, dialog-theme-list, theme
toggle/ac dispatch, oklch full migration
and the full token set (subset only).
Script injections disclosed per item:
reply| raw decoder bytes (the
tabselectwire cases feed real kitty bytes
through th_decoder_feed, not ev| key
injection, except the named ev| forms)
plus tabs|/tab|/unread| table/current
injection and agents|/agent| and
edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/
speed|/accel|/now|/show|/dismiss/
activate/tick and tp| transport settle as
unreadwire. Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/multiclick/
themedisc/builtin/v2/wide/graphe/edit/
undo/legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad/shiftab/
ctrltab/alttab/unread semantics unchanged:
caps scheme recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status
facts, enter 1003h + 1015h, selwire OSC52
copy, scrollwire speed/acceleration,
toastwire queue/overlay, manualwire
right/Ctrl+C copy + selection-key clear,
multiclickwire word/line selection,
themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint subset,
widewire display-width cells, graphewire
grapheme paint/selection/multiclick/toast,
editwire grapheme edit step/delete,
undowire ctrl+-/ctrl+. undo/redo + ctrl+d
Delete, legacywire legacy CSI/SS3 key
decode, altwire alt/meta ESC-prefix
decode, ctrlshiftwire ctrl+shift
select/delete-line + ctrl letter
lowercasing, acmovewire ctrl+p/n
autocomplete move, visualwire visual-row
home/end + shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015 mouse
decode, altctrlwire ESC+ctrl/CR/LF/TAB/BS
decode, keypadwire SS3 keypad operator/
enter decode, shiftabwire shift-tab
agent.cycle, ctrltabwire ctrl+tab session
tab cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/up
unread tab cycle. Validation is native
only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena, so the runner
executes the prior segments plus
tabselectwire (TH_SEGMENT) and
concatenates in oracle order. Pty
--script tabselectwire preset added. Mini
Kit untouched; AJ2 not executed; nothing
added to 25027.

Reopenwire wiring landed (TUI97, parent
e54ba4e7eabd TUI96 tabselectwire,
cumulative 800): segment reopenwire,
tui_bin + tui_host orchestration only, no
lib module re-ported, no new extern,
payload/root untouched. Delta: lib binds
ctrl+shift+t to session.tab.reopen
(tui_keybind.ml:80; tui_sidebar reopen_tab
scans the closed stack in reverse,
skipping entries whose session is already
open, inserts the first reopenable entry
at its old index clamped to the tab count
and activates it; skipped newer entries
are dropped with the consumed entry, older
entries stay on the stack, and an empty
stack or no reopenable entry is a silent
no-op with the stack unchanged), and the
decoder already produced kind1 code 116
('t', or 84 'T' with the shifted codepoint
form) mods5 for kitty ESC[116;6u /
ESC[84;6u (the colon event form
ESC[116;6:1u / :2 repeat decodes the same,
:3 release drops), but the hw layer had
no intercept, so ctrl+shift+t fell into
the ctrlshift lowercase route, while the
bin has no closed-tab or session tabs
input. ThHw gains a reopen switch and a
closed_csv stack, default off/empty so
every prior entry stays frozen and prior
oracle lines stay byte-identical; the bin
entry and the reopenwire script turn it
on (legacy/alt/fnkey/x10/urxvt/altctrl/
keypad/visual/acmove/ctrlshift/undo/
graphe/wide/shiftab/ctrltab/alttab/unread/
tabselect stay 1). Reopen on, the hw
layer intercepts kind1 with mods == 5
exactly and code 84 or 116 and reopens
over the closed stack: label
session-tab-reopen:<id> with the id
inserted into the tabs table at its old
index and tab_cur activated, or
session-tab-reopen-empty when the stack
is empty or every entry is already open;
either way no ctrlshift route, no ac move,
no complete, no refresh, no history
recall, no literal insert, and ac
visible/query/selected state is untouched;
the visual goal clears as for any other
key. The script stack is the fixture
closed tab-c@1 over tabs tab-a,tab-b with
unread tab-b (reopen inserts tab-c
between tab-a and tab-b and activates it,
a second press is the empty no-op), and
the closed|<csv> script injection replaces
the stack (entries id@index in record
order, empty csv clears it, the bin shape;
an entry without @ appends and a negative
index clamps to 0, script-injection
shapes only) alongside the tabs|<csv> /
tab|<id> / unread|<csv> injections; the
bin closed stack and tabs input stay
empty until their session face wires, so
bin ctrl+shift+t is the empty-stack
no-op: no complete, no refresh, ac
unchanged, no literal insert. Plain t
(mods 0, text insert), shift T (mods 1),
alt+t (mods 2, meta route), ctrl+t (mods
4, kitty and legacy 0x14) and alt+ctrl t
(mods 6, meta+ctrl route) keep their
existing routes unchanged; the decoder
folds super into meta, so super+shift+t
(wire 10) takes the meta+shift route and
super+ctrl+shift+t (wire 14) the
alt+ctrl+shift route, neither reopens, as
disclosed below. Bracketed-paste state is
never intercepted for ctrl+shift+t (the
decoder reopen paste guard keeps kitty
ESC[116;6u / ESC[84;6u bytes plain literal
inside paste, where the kitty CSI path
previously extracted them; other kitty
forms inside paste keep the prior
extraction, disclosed), a split CSI tail
waits in pending while a lone ESC is a
plain Escape immediately (alt split
disclosed), plain chunks flush before the
extracted key so arrival order is kept,
caps/SGR/paste/kitty/legacy/fnkey/x10/
urxvt/alt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect priority is
unchanged, and line mode never paints,
selects, or copies, as before. Not wired,
disclosed per item: leader+w tab close
face, ctrl+i history-forward face, leader
digit / quick_switch face, tab close and
tab history real sources, closed stack
and tabs real source/persistence in the
bin (empty until the session face wires),
unread real source/persistence and
mark-read on activate, dialog/modal
ctrl+shift+t and dialog ctrl+digit and
dialog alt arrows and dialog ctrl+tab,
diff-context alt-arrow navigation,
agent.cycle.reverse (lib default none),
ac reverse move, dialog shift-tab reverse
step, agent color sync and paint agent
name, agents real source in the bin, 1005
utf8 mouse (byte ambiguity with X10, not
enabled on enter), modifyOtherKeys
ESC[27;mods;code~, CSI E center, CSI
letter forms with a non-1 first field,
private-marker CSI bodies, super+z and
super+shift+z undo/redo and super+a
Select_all (the decoder folds super into
meta, so super+shift+t takes the
meta+shift route and super+ctrl+shift+t
the alt+ctrl+shift route, neither
reopens), legacy 0x1f ctrl+- byte on its
own, alt split across reads, ESC+NUL
plain verbatim, kitty meta+shift a/e
select variants, pasted/mentions/files
chip snapshot restore, drive-phase reopen
poll-consumed while a submit drive runs,
full UAX #29 segmentation, word-step
grapheme classes, transcript off-screen
stitch + sidebar/tab clip, dialog/tab/
scrollbar/transcript mouse targets beyond
the toast box, edge autoscroll, host
clipboard spawn (no spawn extern; OSC52
only), editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac
dispatch, oklch full migration and the
full token set (subset only). Script
injections disclosed per item: reply| raw
decoder bytes (the reopenwire cases feed
real kitty bytes through th_decoder_feed,
not ev| key injection, except the named
ev| forms) plus closed|/tabs|/tab|/unread|
stack/table/current injection and
agents|/agent| and edit|<key>/cursor|<n>
and resize|<cols>x<rows> and tdirs|/
tfile|/tclear/tdisc and cfg|/tui|/envc|/
mux|/speed|/accel|/now|/show|/dismiss/
activate/tick and tp| transport settle as
tabselectwire. Caps/theme/paint/settle/
mouse/selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect semantics unchanged: caps
scheme recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status
facts, enter 1003h + 1015h, selwire OSC52
copy, scrollwire speed/acceleration,
toastwire queue/overlay, manualwire
right/Ctrl+C copy + selection-key clear,
multiclickwire word/line selection,
themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint subset,
widewire display-width cells, graphewire
grapheme paint/selection/multiclick/toast,
editwire grapheme edit step/delete,
undowire ctrl+-/ctrl+. undo/redo + ctrl+d
Delete, legacywire legacy CSI/SS3 key
decode, altwire alt/meta ESC-prefix
decode, ctrlshiftwire ctrl+shift
select/delete-line + ctrl letter
lowercasing, acmovewire ctrl+p/n
autocomplete move, visualwire visual-row
home/end + shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015 mouse
decode, altctrlwire ESC+ctrl/CR/LF/TAB/BS
decode, keypadwire SS3 keypad operator/
enter decode, shiftabwire shift-tab
agent.cycle, ctrltabwire ctrl+tab session
tab cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/up
unread tab cycle, tabselectwire ctrl+digit
session tab select. Validation is native
only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena, so the runner
executes the prior segments plus
reopenwire (TH_SEGMENT) and concatenates
in oracle order. Pty --script reopenwire
preset added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Tabhistwire wiring landed (TUI98, parent
469d19b31997 TUI97 reopenwire, cumulative
810): segment tabhistwire, tui_bin +
tui_host orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. The segment and fields are
named tabhistwire/tabhist because
histwire and ThHw.hist already name the
prompt-history wire. Delta: lib binds
ctrl+i to session.tab.history.forward
(tui_keybind.ml:76; session.tab.history.
back default is none at :75; tui_sidebar
move_history direction +1 takes the
history entries after tab_history.index
in order, skips ids whose session is no
longer open in the tabs table, advances
the index to the first still-open
candidate and activates it directly
without recording it again, and an empty
history or no open candidate is a silent
no-op with the index unchanged; the
empty history is entries [] index -1),
and the decoder already produced kind1
code 73 mods4 for kitty ESC[105;5u (ctrl
letters uppercase-normalize in the
decoder, as ctrl+shift+t arrives 84; the
colon event form ESC[105;5:1u / :2 repeat
decodes the same, :3 release drops), but
the hw layer had no intercept, so ctrl+i
fell into the ke ctrl route, while the
bin has no history or session tabs input.
ThHw gains a tabhist switch, a tabhist_csv
entries table and a tabhist_idx index,
default off/empty/-1 so every prior entry
stays frozen and prior oracle lines stay
byte-identical; the bin entry and the
tabhistwire script turn it on (legacy/alt/
fnkey/x10/urxvt/altctrl/keypad/visual/
acmove/ctrlshift/undo/graphe/wide/shiftab/
ctrltab/alttab/unread/tabselect/reopen
stay 1). Tabhist on, the hw layer
intercepts kind1 with mods == 4 exactly
and code 73 or 105 and forwards over the
history table: label
session-tab-history:<id> with the index
advanced to that entry and tab_cur
activated, or session-tab-history-empty
when the table is empty, the index is at
or past the last entry, or every later
entry is closed; either way no ke ctrl
route, no ac move, no complete, no
refresh, no prompt-history recall, no
literal insert, and ac visible/query/
selected state is untouched; the visual
goal clears as for any other key. The
script history is the fixture entries
tab-a,tab-c,tab-b at index 0 over tabs
tab-a,tab-b with unread tab-b and closed
tab-c@1 (forward skips the closed tab-c,
lands tab-b at index 2, a second press is
the empty no-op; reopening tab-c first
makes forward land tab-c at index 1), and
the hist|<csv> / histidx|<n> script
injections replace the entries (record
order, empty csv clears it, the bin shape)
and the index alongside the tabs|<csv> /
tab|<id> / unread|<csv> / closed|<csv>
injections; the bin history and tabs
input stay empty until their session face
wires, so bin ctrl+i is the empty-table
no-op: no complete, no refresh, ac
unchanged, no literal insert. The plain
Tab byte 0x09 is the same byte a legacy
terminal sends for ctrl+i, and it keeps
the Tab route unchanged (ac complete
when visible); only the kitty ESC[105;5u
form triggers history-forward. Plain i
(mods 0, text insert), shift I (mods 1),
alt+i (mods 2, meta route), ctrl+shift+i
(mods 5, kitty 105;6u and 73;6u) and
alt+ctrl i (mods 6, meta+ctrl route) keep
their existing routes unchanged; the
decoder folds super into meta, so super+i
(wire 9) takes the meta route and
super+ctrl+i (wire 13) the alt+ctrl
route, neither forwards, as disclosed
below. Bracketed-paste state is never
intercepted for ctrl+i (the decoder
tabhist paste guard keeps kitty
ESC[105;5u bytes plain literal inside
paste, where the kitty CSI path
previously extracted them; other kitty
forms inside paste keep the prior
extraction, disclosed), a split CSI tail
waits in pending while a lone ESC is a
plain Escape immediately (alt split
disclosed), plain chunks flush before the
extracted key so arrival order is kept,
caps/SGR/paste/kitty/legacy/fnkey/x10/
urxvt/alt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen priority
is unchanged, and line mode never paints,
selects, or copies, as before. Not wired,
disclosed per item: session.tab.history.
back (lib default none, no key bound),
leader+w tab close face, leader digit /
quick_switch face, tab close real source,
tab history recording on activate
(record_history truncation/cap and the
activate/activate_cyclic callers) and
history/tabs real source/persistence in
the bin (empty until the session face
wires), unread real source/persistence
and mark-read on activate, dialog/modal
ctrl+i and dialog ctrl+shift+t and dialog
ctrl+digit and dialog alt arrows and
dialog ctrl+tab, diff-context alt-arrow
navigation, agent.cycle.reverse (lib
default none), ac reverse move, dialog
shift-tab reverse step, agent color sync
and paint agent name, agents real source
in the bin, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;
code~, CSI E center, CSI letter forms
with a non-1 first field, private-marker
CSI bodies, super+z and super+shift+z
undo/redo and super+a Select_all (the
decoder folds super into meta, so super+i
takes the meta route and super+ctrl+i the
alt+ctrl route, neither forwards), legacy
0x1f ctrl+- byte on its own, alt split
across reads, ESC+NUL plain verbatim,
kitty meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase tabhist poll-
consumed while a submit drive runs, full
UAX #29 segmentation, word-step grapheme
classes, transcript off-screen stitch +
sidebar/tab clip, dialog/tab/scrollbar/
transcript mouse targets beyond the toast
box, edge autoscroll, host clipboard
spawn (no spawn extern; OSC52 only),
editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac
dispatch, oklch full migration and the
full token set (subset only). Script
injections disclosed per item: reply| raw
decoder bytes (the tabhistwire cases feed
real kitty bytes through th_decoder_feed,
not ev| key injection, except the named
ev| forms) plus hist|/histidx|/closed|/
tabs|/tab|/unread| history/stack/table/
current injection and agents|/agent| and
edit|<key>/cursor|<n> and resize|<cols>x
<rows> and tdirs|/tfile|/tclear/tdisc and
cfg|/tui|/envc|/mux|/speed|/accel|/now|/
show|/dismiss/activate/tick and tp|
transport settle as reopenwire. Caps/
theme/paint/settle/mouse/selection/
scroll/toast/manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/legacy/
alt/ctrlshift/acmove/visual/fnkey/x10/
urxvt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen semantics
unchanged: caps scheme recorded only,
theme cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure,
mouse status facts, enter 1003h + 1015h,
selwire OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-
key clear, multiclickwire word/line
selection, themediscwire custom
discovery, builtinwire 32 builtin v1
themes, v2wire opencode-classic + custom
v2 paint subset, widewire display-width
cells, graphewire grapheme paint/
selection/multiclick/toast, editwire
grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/delete-
line + ctrl letter lowercasing, acmovewire
ctrl+p/n autocomplete move, visualwire
visual-row home/end + shift+up/down
select, fnkeywire F13-F20/linux/SS3 key
decode, x10wire legacy X10 mouse decode,
urxvt 1015 mouse decode, altctrlwire
ESC+ctrl/CR/LF/TAB/BS decode, keypadwire
SS3 keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab cycle,
alttabwire alt+down/up session tab cycle,
unreadwire alt+shift+down/up unread tab
cycle, tabselectwire ctrl+digit session
tab select, reopenwire ctrl+shift+t
session tab reopen. Validation is native
only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena, so the runner
executes the prior segments plus
tabhistwire (TH_SEGMENT) and concatenates
in oracle order. Pty --script tabhistwire
preset added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Leaderwire wiring landed (TUI99, parent
f954eff28802 TUI98 tabhistwire, cumulative
820): segment leaderwire, tui_bin +
tui_host orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: lib leader default is
ctrl+x (tui_keybind.ml leader_default and
the leader definition; config can override
or disable it, unwired below) and arming
it registers a timed pending layer
(tui_app.ml arm_leader / leader_pending /
leader_deadline, deadline = now +
leader_timeout_ms / 1000 with the timeout
default 2000 ms from tui_data.ml
leader_timeout_of_config, invalid config
values fall back to 2000): while pending,
escape and backspace clear the sequence,
a digit goes to the tab layer as
Leader_digit (0 selects tab 10, sidebar
nth_opt activate, out of range silent), w
goes to the tab layer as Leader_w
(session.tab.close: close_tab removes the
active tab, the next active is the
following tab else the previous else none,
and record_closed removes any older entry
for the id, appends id at its old index
and drops the oldest excess over the cap
of 25; active outside the tabs table is a
silent no-op), any other key resolves
through the command shortcut table and
then the leader_commands registry (first
definition order, <leader>q is
session.queued_prompts while prompts are
queued else app.exit only while the prompt
is empty and a non-empty prompt swallows
the key, <leader>i prefers
prompt.images.view when the draft has
attachments over session.media.view), a
miss is consumed with pending cleared, and
an expired pending (now >= deadline) falls
through to normal handling for that key;
but the hw layer had no pending state, so
plain ctrl+x fell into the ctrl-continue
route and the next key routed normally
(leader digit inserted, leader w inserted),
while the bin has no tabs or closed input.
ThHw gains a leader switch, a
leader_pending flag, a leader_deadline and
a leader_now clock, default off/0 so every
prior entry stays frozen and prior oracle
lines stay byte-identical; the bin entry
(now from the existing monotonic extern,
the same clock scrollwire/toastwire use)
and the leaderwire script (now|<ms>
injection sets the leader clock) turn it
on (legacy/alt/fnkey/x10/urxvt/altctrl/
keypad/visual/acmove/ctrlshift/undo/
graphe/wide/shiftab/ctrltab/alttab/
unread/tabselect/reopen/tabhist stay 1).
Leader on, plain byte 0x18 and kitty
ESC[120;5u / ESC[88;5u (kind1 mods == 4
exactly, code 88 or 120) arm pending with
deadline leader_now + 2000, label
leader-pending, never the ke ctrl route,
ac complete or literal; ctrl+shift+x
(mods 5), alt+x (mods 2) and alt+ctrl x
(mods 6) keep their routes, and the
decoder folds super into meta so super+x
(wire 9) takes the meta route and does not
arm, as disclosed below. While pending
and unexpired the next key resolves in
the leader layer and pending clears
either way: escape (plain 0x1b or kind3
mods 0, intercepted before the selection-
key route as lib resolves the leader
layer first) and backspace (plain 0x08 /
0x7f or kind6 mods 0) label leader-clear
with no ac hide, no delete and no
selection clear; a plain digit (byte or
kind1 mods 0) reuses the tabs table nth
select, label session-tab-select:<id> or
session-tab-empty when the table is empty
or the digit is out of range; w closes
the active tab, label
session-tab-close:<id> with tabs_csv
shrunk, tab_cur moved to the following
else previous else empty tab and the
closed stack updated by record_closed
dedupe-append cap 25 (entries id@index,
the same closed_csv reopenwire consumes,
so leader w then ctrl+shift+t reopens at
the old index), or session-tab-close-empty
when the table is empty or the active tab
is not in it, with the closed stack
unchanged; return (plain CR/LF or kind4
mods 0) labels leader-cmd:prompt.queue
with no submit; plain arrows label
leader-cmd:terminal.close (up),
terminal.select (down), pane.focus.left
and pane.focus.right; a known letter
labels leader-cmd:<id> from the default
<leader> table (a agent.list, b
session.sidebar.toggle, c session.compact,
e prompt.editor, f session.find, g
session.timeline, i session.media.view, l
session.list, m model.list, n session.new,
o media.pip.expand, p media.pip.toggle, r
session.redo, s opencode.status, t
terminal.toggle, u session.undo, x
session.export, y messages.copy, q
app.exit only while the prompt text is
empty) with no real dispatch, no dialog,
no editor exec and no exit; every other
key is a consumed miss, label
leader-consume, including uppercase
letters (lib text carries shift and
key_equal normalizes to shift+<letter>,
which no default leader binding matches,
so leader W does not close), space, tab,
ctrl letters (ctrl+x again does not
re-arm, ctrl+p does not move ac, ctrl+c
does not interrupt), alt letters, fnkeys
and a non-ascii text unit consumed whole;
either way no ac move, no complete, no
refresh, no prompt-history recall, no
literal insert, and ac visible/query/
selected state is untouched; the visual
goal clears as for any other key. Release
events (kind14) keep the release-drop
route and do not clear pending. Expiry is
checked on the resolving key: leader_now
>= deadline clears pending and that key
falls through to its normal route (a digit
inserts, w inserts, escape hides ac, ctrl+x
re-arms with a fresh deadline); there is
no timer paint or muted-border rendering
while pending. The script tabs are the
fixture tab-a,tab-b with unread tab-b,
closed tab-c@1 and history
tab-a,tab-c,tab-b idx 0, and the tabs|<csv>
/ tab|<id> / unread|<csv> / closed|<csv> /
hist|<csv> / histidx|<n> injections replace
them alongside now|<ms>; the bin tabs and
closed input stay empty until their
session face wires, so bin leader digit
and leader w are the empty-table no-op
labels: no complete, no refresh, ac
unchanged, no literal insert, and bin
leader commands label only. Bracketed-
paste state is never intercepted (plain
ctrl+x and digit/w bytes inside paste stay
literal, the decoder leader paste guard
keeps kitty ESC[120;5u bytes plain literal
inside paste where the kitty CSI path
previously extracted them, other kitty
forms inside paste keep the prior
extraction, disclosed, and paste start/end
do not clear a pending leader, so the
first key after paste:end still resolves
in the leader layer), a split CSI tail
waits in pending while a lone ESC is a
plain Escape immediately (alt split
disclosed), plain chunks flush before the
extracted key so arrival order is kept (an
arm and its resolving byte in one plain
chunk resolve in order), caps/SGR/paste/
kitty/legacy/fnkey/x10/urxvt/alt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist priority outside
pending is unchanged, and line mode never
paints, selects, or copies, as before. Not
wired, disclosed per item: real dispatch
of leader commands (labels only, no dialog
open, no session switch/create, no editor
exec, no sidebar/terminal/pane action, no
app.exit), config override of the leader
key and leader.timeout (ctrl+x and 2000 ms
are fixed; leader false/none disabling and
a custom leader key do not apply),
leader_commands and command-shortcut real
sources (the default <leader> table is
baked in as labels; plugin/user commands
with <leader> or ctrl+x shortcuts, the
session.queued_prompts queued guard and
the prompt.images.view attachment priority
have no input here, so leader q is
app.exit-or-swallow by prompt emptiness
only and leader i is always
session.media.view), session.quick_switch
slots (leader digit is tab select, as the
lib tab layer takes digits first), tabs/
closed real source/persistence in the bin
(empty until the session face wires) and
tab close side effects beyond the table
(history recording, unread mark-read,
session teardown), dialog/modal leader
(pending inside a dialog, dialog escape/
backspace precedence), terminal-pane
leader (ctrl+x t/up closes the pane, other
keys forward with the ctrl+x prefix),
agent.cycle.reverse (lib default none), ac
reverse move, dialog shift-tab reverse
step, agent color sync and paint agent
name, agents real source in the bin, 1005
utf8 mouse (byte ambiguity with X10, not
enabled on enter), modifyOtherKeys
ESC[27;mods;code~, CSI E center, CSI
letter forms with a non-1 first field,
private-marker CSI bodies, super+z and
super+shift+z undo/redo and super+a
Select_all (the decoder folds super into
meta, so super+x takes the meta route and
does not arm), legacy 0x1f ctrl+- byte on
its own, alt split across reads, ESC+NUL
plain verbatim, kitty meta+shift a/e
select variants, pasted/mentions/files
chip snapshot restore, drive-phase leader
poll-consumed while a submit drive runs
(pending is neither resolved nor cleared
by drive-consumed keys), leader pending
muted paint, full UAX #29 segmentation,
word-step grapheme classes, transcript
off-screen stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge
autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec,
system theme generation, save_setting
write-back, dialog-theme-list, theme
toggle/ac dispatch, oklch full migration
and the full token set (subset only).
Script injections disclosed per item:
reply| raw decoder bytes (the leaderwire
cases feed real plain/kitty bytes through
th_decoder_feed, not ev| key injection,
except the named ev| forms) plus now|<ms>
leader clock and tabs|/tab|/unread|/
closed|/hist|/histidx| table/current/stack/
history injection and agents|/agent| and
edit|<key>/cursor|<n> and resize|<cols>x
<rows> and tdirs|/tfile|/tclear/tdisc and
cfg|/tui|/envc|/mux|/speed|/accel|/show|/
dismiss/activate/tick and tp| transport
settle as tabhistwire. Caps/theme/paint/
settle/mouse/selection/scroll/toast/
manual/multiclick/themedisc/builtin/v2/
wide/graphe/edit/undo/legacy/alt/
ctrlshift/acmove/visual/fnkey/x10/urxvt/
altctrl/keypad/shiftab/ctrltab/alttab/
unread/tabselect/reopen/tabhist semantics
unchanged: caps scheme recorded only,
theme cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure,
mouse status facts, enter 1003h + 1015h,
selwire OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy + selection-
key clear, multiclickwire word/line
selection, themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint subset,
widewire display-width cells, graphewire
grapheme paint/selection/multiclick/toast,
editwire grapheme edit step/delete,
undowire ctrl+-/ctrl+. undo/redo + ctrl+d
Delete, legacywire legacy CSI/SS3 key
decode, altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/delete-line
+ ctrl letter lowercasing, acmovewire
ctrl+p/n autocomplete move, visualwire
visual-row home/end + shift+up/down select,
fnkeywire F13-F20/linux/SS3 key decode,
x10wire legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/CR/LF/
TAB/BS decode, keypadwire SS3 keypad
operator/enter decode, shiftabwire
shift-tab agent.cycle, ctrltabwire ctrl+tab
session tab cycle, alttabwire alt+down/up
session tab cycle, unreadwire
alt+shift+down/up unread tab cycle,
tabselectwire ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab reopen,
tabhistwire ctrl+i session tab history
forward. Validation is native only: oracle
double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1, --fn-size-error
5000) + as/ld segmented run 0 diff;
run-file disabled. The whole-harness native
run exhausts the static 256 MiB heap arena,
so the runner executes the prior segments
plus leaderwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
leaderwire preset added. Mini Kit
untouched; AJ2 not executed; nothing added
to 25027.

Variantwire wiring landed (TUI100, parent
3d68ba3bfe08 TUI99 leaderwire, cumulative
830): segment variantwire, tui_bin +
tui_host orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: lib binds ctrl+t to
variant.cycle (tui_keybind.ml variant.cycle
default ctrl+t; tui_app.ml cycle_variant /
cycle_variant_value, model-preference
cycleModelVariant: the named variants are
the model variants list minus "default"
in order, current None goes to the first
named variant, a named current goes to
the following named variant, the last
named variant or a current outside the
named list wraps back to None/default, a
variants list holding only "default"
cycles to default, and an empty variants
list is Continue with no selection), and
the key dispatch reaches variant.cycle
after agent.cycle / agent.cycle.reverse;
but plain byte 0x14 and kitty ESC[116;5u
(kind1 code 84 mods4, ctrl letters
uppercase-normalize in the decoder; the
colon event form ESC[116;5:1u / :2 repeat
decodes the same, :3 release drops) fell
into the ke ctrl route, while the bin has
no model variants input. ThHw gains a
variant switch, a variant_csv table and a
variant_cur current (empty string is
None/default), default off/empty so every
prior entry stays frozen and prior oracle
lines stay byte-identical; the bin entry
and the variantwire script turn it on
(legacy/alt/fnkey/x10/urxvt/altctrl/
keypad/visual/acmove/ctrlshift/undo/
graphe/wide/shiftab/ctrltab/alttab/
unread/tabselect/reopen/tabhist/leader
stay 1). Variant on, the hw layer
intercepts plain byte 0x14 and kind1 with
mods == 4 exactly and code 84 or 116 and
cycles over the variants table: label
variant-cycle:<id> with variant_cur
advanced to that named variant, or
variant-cycle:default when wrapping from
the last named, from a current outside
the named list (including the literal
current "default", which is not a named
variant), or when the table holds no
named variant; either way no ke ctrl
route, no ac move, no complete, no
refresh, no prompt-history recall, no
literal insert, and ac visible/query/
selected state is untouched; the visual
goal clears as for any other key. The
script variants are the fixture
default,low,high with current empty (the
cycle runs low, high, default, low), and
the variants|<csv> / variant|<id> script
injections replace the table (model
order, empty csv clears it, the bin
shape) and the current (empty is
None/default); the bin variants input
stays empty until its model face wires,
so bin ctrl+t is the empty-table no-op
label variant-cycle-empty: no complete,
no refresh, ac unchanged, no literal
insert. Plain t (mods 0, text insert),
shift T (mods 1), alt+t (mods 2, meta
route), ctrl+shift+t (mods 5, kitty
116;6u and 84;6u, session.tab.reopen)
and alt+ctrl t (mods 6, meta+ctrl route)
keep their existing routes unchanged; the
decoder folds super into meta, so super+t
(wire 9) takes the meta route and
super+ctrl+t (wire 13) the alt+ctrl
route, neither cycles, as disclosed
below. Leader pending resolves first:
plain ctrl+t and kitty ctrl+t while the
leader layer is pending and unexpired are
leader-consume with no cycle, leader t
(plain t after ctrl+x) stays the
terminal.toggle command label, and an
expired leader falls through so ctrl+t
cycles normally. Bracketed-paste state is
never intercepted for ctrl+t (plain 0x14
bytes inside paste stay literal and the
decoder variant paste guard keeps kitty
ESC[116;5u bytes plain literal inside
paste, where the kitty CSI path
previously extracted them; other kitty
forms inside paste keep the prior
extraction, disclosed), a split CSI tail
waits in pending while a lone ESC is a
plain Escape immediately (alt split
disclosed), plain chunks flush before the
extracted key so arrival order is kept,
caps/SGR/paste/kitty/legacy/fnkey/x10/
urxvt/alt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/tabhist/
leader priority outside the ctrl+t
intercept is unchanged, and line mode
never paints, selects, or copies, as
before. Not wired, disclosed per item:
model variants real source in the bin
(empty until the model/provider face
wires the per-model variants list and the
current variant), variant.list dialog
(ctrl+t cycle only; the /variants dialog
open/select sync is a dialog face),
model preference persistence (the cycled
variant is not written to the preference
store, no Variant_selected action leaves
the hw layer, and the request/metadata
variant sync has no input here),
model.cycle_recent / model.cycle_favorite
and their reverse bindings (f2 family,
resolve + preference), agent.cycle.reverse
(lib default none), ac reverse move,
dialog shift-tab reverse step, agent color
sync and paint agent name, agents real
source in the bin, dialog/modal ctrl+t,
1005 utf8 mouse (byte ambiguity with X10,
not enabled on enter), modifyOtherKeys
ESC[27;mods;code~, CSI E center, CSI
letter forms with a non-1 first field,
private-marker CSI bodies, super+z and
super+shift+z undo/redo and super+a
Select_all (the decoder folds super into
meta, so super+t takes the meta route and
super+ctrl+t the alt+ctrl route, neither
cycles), legacy 0x1f ctrl+- byte on its
own, alt split across reads, ESC+NUL
plain verbatim, kitty meta+shift a/e
select variants, pasted/mentions/files
chip snapshot restore, drive-phase
variant poll-consumed while a submit drive
runs, full UAX #29 segmentation, word-step
grapheme classes, transcript off-screen
stitch + sidebar/tab clip, dialog/tab/
scrollbar/transcript mouse targets beyond
the toast box, edge autoscroll, host
clipboard spawn (no spawn extern; OSC52
only), editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac
dispatch, oklch full migration and the
full token set (subset only). Script
injections disclosed per item: reply| raw
decoder bytes (the variantwire cases feed
real plain/kitty bytes through
th_decoder_feed, not ev| key injection,
except the named ev| forms) plus
variants|/variant| table/current injection
and now|<ms> leader clock and tabs|/tab|/
unread|/closed|/hist|/histidx| table/
current/stack/history injection and
agents|/agent| and edit|<key>/cursor|<n>
and resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/activate/tick
and tp| transport settle as leaderwire.
Caps/theme/paint/settle/mouse/selection/
scroll/toast/manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/legacy/
alt/ctrlshift/acmove/visual/fnkey/x10/
urxvt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/tabhist/
leader semantics unchanged: caps scheme
recorded only, theme cli.json semantics,
focus-in/resize invalidate, sync/truecolor
disclosure, mouse status facts, enter
1003h + 1015h, selwire OSC52 copy,
scrollwire speed/acceleration, toastwire
queue/overlay, manualwire right/Ctrl+C
copy + selection-key clear, multiclickwire
word/line selection, themediscwire custom
discovery, builtinwire 32 builtin v1
themes, v2wire opencode-classic + custom
v2 paint subset, widewire display-width
cells, graphewire grapheme paint/
selection/multiclick/toast, editwire
grapheme edit step/delete, undowire
ctrl+-/ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/delete-line
+ ctrl letter lowercasing, acmovewire
ctrl+p/n autocomplete move, visualwire
visual-row home/end + shift+up/down
select, fnkeywire F13-F20/linux/SS3 key
decode, x10wire legacy X10 mouse decode,
urxvt 1015 mouse decode, altctrlwire
ESC+ctrl/CR/LF/TAB/BS decode, keypadwire
SS3 keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab cycle,
alttabwire alt+down/up session tab cycle,
unreadwire alt+shift+down/up unread tab
cycle, tabselectwire ctrl+digit session
tab select, reopenwire ctrl+shift+t
session tab reopen, tabhistwire ctrl+i
session tab history forward, leaderwire
ctrl+x leader pending layer. Validation is
native only: oracle double-run (byte
mirror) + dump-sa + build-asm
(SA_NO_INLINE=1, --fn-size-error 5000) +
as/ld segmented run 0 diff; run-file
disabled. The whole-harness native run
exhausts the static 256 MiB heap arena, so
the runner executes the prior segments
plus variantwire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
variantwire preset added. Mini Kit
untouched; AJ2 not executed; nothing added
to 25027.

Modelcyclewire wiring landed (TUI101,
parent 745a8f0782f0 TUI100 variantwire,
cumulative 840): segment modelcyclewire,
tui_bin + tui_host orchestration only, no
lib module re-ported, no new extern,
payload/root untouched. Delta: lib binds
f2 to model.cycle_recent and shift+f2 to
model.cycle_recent_reverse
(tui_keybind.ml:128-129; tui_app.ml
cycle_model ~favorite:false, local.tsx
model.cycle: the ranked table is the
model entries carrying a recent_rank,
sorted by rank; direction +1 / -1 wraps
around the table, a current provider/
model outside the ranked table starts at
the first entry going forward and at the
last entry going reverse, an empty ranked
table is silent Continue with no toast,
and a successful cycle closes the dialog
and emits Model_selected provider/model
with the per-model variants and the
resolved variant preference), and the key
dispatch reaches model.cycle_recent /
reverse after variant.cycle and before
model.cycle_favorite; but kind13 code2
(f2: SS3 ESC O Q, CSI 1;1Q / 12~ tilde,
kitty ESC[57365u; shift+f2: CSI 1;2Q /
12;2~ tilde, kitty ESC[57365;2u; the
colon event forms ESC[57365;1:1u press /
;2:2 repeat decode the same, ;1:3 release
drops) had no hw intercept and fell into
the key-continue route, while the bin has
no models input. ThHw gains a modelcycle
switch, a models_csv recent table and a
model_cur current (empty string is
outside the table), default off/empty so
every prior entry stays frozen and prior
oracle lines stay byte-identical; the
bin entry and the modelcyclewire script
turn it on (legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/ctrlshift/
undo/graphe/wide/shiftab/ctrltab/alttab/
unread/tabselect/reopen/tabhist/leader/
variant stay 1). Modelcycle on, the hw
layer intercepts kind13 code2 with mods
0 exactly (forward) or mods 1 exactly
(reverse) and cycles over the recent
table: label model-cycle:<id> with
model_cur advanced to that entry (the
last entry wraps forward to the first,
the first wraps reverse to the last, a
current outside the table including the
empty current goes to the first entry
forward / the last entry reverse); either
way no key-continue route, no ac move,
no complete, no refresh, no prompt-
history recall, no literal insert, and ac
visible/query/selected state is
untouched; the visual goal clears as for
any other key. The script models are the
fixture model-a,model-b,model-c in
recent_rank order with current empty (the
forward cycle runs model-a, model-b,
model-c, model-a; reverse from empty
runs model-c, model-b, model-a,
model-c), and the models|<csv> /
model|<id> script injections replace the
table (recent_rank order, empty csv
clears it, the bin shape) and the current
(empty is outside the table); the bin
models input stays empty until its model
face wires, so bin f2/shift+f2 is the
empty-table no-op label model-cycle-
empty: no complete, no refresh, ac
unchanged, no literal insert. Ctrl f2
(mods 4, CSI 1;5Q), alt f2 (mods 2, CSI
1;3Q), ctrl+shift f2 (mods 5), alt+shift
f2 (mods 3) and f1/f3 (kind13 code 1/3,
plain and shift) keep their existing
key-continue routes unchanged; the
decoder folds super into meta, so super+
f2 (wire 9) takes the alt route and does
not cycle, as disclosed below. Leader
pending resolves first: f2, shift+f2 and
kitty f2 while the leader layer is
pending and unexpired are leader-consume
with no cycle, leader m (plain m after
ctrl+x) stays the model.list command
label, and an expired leader falls
through so f2/shift+f2 cycle normally.
Bracketed-paste state is never
intercepted for f2/shift+f2 (SS3 and
legacy CSI bytes inside paste stay
literal and the decoder modelcycle paste
guard keeps kitty ESC[57365u /
ESC[57365;2u and CSI 1;2Q bytes plain
literal inside paste, where the kitty
CSI path previously extracted them; other
kitty forms inside paste keep the prior
extraction, disclosed), a split SS3/CSI
tail waits in pending while a lone ESC is
a plain Escape immediately (alt split
disclosed), plain chunks flush before the
extracted key so arrival order is kept,
caps/SGR/paste/kitty/legacy/fnkey/x10/
urxvt/alt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/tabhist/
leader/variant priority outside the f2
intercept is unchanged, and line mode
never paints, selects, or copies, as
before. Not wired, disclosed per item:
models real source in the bin (empty
until the model/provider face wires the
model entries with their provider/model
ids, names and labels), recent_rank
persistence and ordering (the table order
is taken as injected; no preference store
is read, no recent_rank is written back
on cycle, and the current provider/model
has no input here), model.cycle_favorite
and model.cycle_favorite_reverse (lib
default none; favorite_rank table, the
empty-favorite toast and its preference
sync stay unwired), model.list dialog
(leader m label only; the /models dialog
open/select sync is a dialog face),
provider switching side effects (the
cycled model does not switch provider/
model labels, per-model variants or the
resolved variant preference, no
Model_selected action leaves the hw
layer, and dialog close on cycle has no
dialog here), dialog/modal f2/shift+f2,
model variants real source in the bin
(empty until the model face), variant.list
dialog, variant preference persistence,
agent.cycle.reverse (lib default none),
ac reverse move, dialog shift-tab reverse
step, agent color sync and paint agent
name, agents real source in the bin,
dialog/modal ctrl+t, 1005 utf8 mouse
(byte ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;
code~, CSI E center, CSI letter forms
with a non-1 first field, private-marker
CSI bodies, super+z and super+shift+z
undo/redo and super+a Select_all (the
decoder folds super into meta, so super+
f2 takes the alt route and super+t the
meta route, neither cycles), legacy 0x1f
ctrl+- byte on its own, alt split across
reads, ESC+NUL plain verbatim, kitty
meta+shift a/e select variants, pasted/
mentions/files chip snapshot restore,
drive-phase model cycle poll-consumed
while a submit drive runs, full UAX #29
segmentation, word-step grapheme classes,
transcript off-screen stitch + sidebar/
tab clip, dialog/tab/scrollbar/transcript
mouse targets beyond the toast box, edge
autoscroll, host clipboard spawn (no spawn
extern; OSC52 only), editor real-exec,
system theme generation, save_setting
write-back, dialog-theme-list, theme
toggle/ac dispatch, oklch full migration
and the full token set (subset only).
Script injections disclosed per item:
reply| raw decoder bytes (the
modelcyclewire cases feed real SS3/CSI/
kitty bytes through th_decoder_feed, not
ev| key injection, except the named ev|
forms) plus models|/model| table/current
injection and variants|/variant| and
now|<ms> leader clock and tabs|/tab|/
unread|/closed|/hist|/histidx| table/
current/stack/history injection and
agents|/agent| and edit|<key>/cursor|<n>
and resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/activate/tick
and tp| transport settle as variantwire.
Caps/theme/paint/settle/mouse/selection/
scroll/toast/manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/legacy/
alt/ctrlshift/acmove/visual/fnkey/x10/
urxvt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/tabhist/
leader/variant semantics unchanged: caps
scheme recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status
facts, enter 1003h + 1015h, selwire OSC52
copy, scrollwire speed/acceleration,
toastwire queue/overlay, manualwire
right/Ctrl+C copy + selection-key clear,
multiclickwire word/line selection,
themediscwire custom discovery,
builtinwire 32 builtin v1 themes, v2wire
opencode-classic + custom v2 paint
subset, widewire display-width cells,
graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme edit
step/delete, undowire ctrl+-/ctrl+.
undo/redo + ctrl+d Delete, legacywire
legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode, ctrlshiftwire
ctrl+shift select/delete-line + ctrl
letter lowercasing, acmovewire ctrl+p/n
autocomplete move, visualwire visual-row
home/end + shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015 mouse
decode, altctrlwire ESC+ctrl/CR/LF/TAB/BS
decode, keypadwire SS3 keypad operator/
enter decode, shiftabwire shift-tab
agent.cycle, ctrltabwire ctrl+tab session
tab cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/up
unread tab cycle, tabselectwire ctrl+digit
session tab select, reopenwire ctrl+shift+t
session tab reopen, tabhistwire ctrl+i
session tab history forward, leaderwire
ctrl+x leader pending layer, variantwire
ctrl+t variant.cycle. Validation is native
only: oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena, so the runner
executes the prior segments plus
modelcyclewire (TH_SEGMENT) and
concatenates in oracle order. Pty --script
modelcyclewire preset added. Mini Kit
untouched; AJ2 not executed; nothing added
to 25027.

Scrollkeywire wiring landed (TUI102,
parent 266fc1e680be TUI101
modelcyclewire, cumulative 850): segment
scrollkeywire, tui_bin + tui_host
orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: lib binds
session.page.up to pageup, ctrl+alt+b,
kppageup and session.page.down to
pagedown, ctrl+alt+f, kppagedown,
session.line.up/down to ctrl+alt+y/e,
session.half.page.up/down to
ctrl+alt+u/d, session.first to ctrl+g,
home, alt+home, kphome and session.last
to ctrl+alt+g, end, kpend
(tui_keybind.ml:140-147; tui_app.ml
transcript_metrics: total is the body
window rows including the leading pad,
view is max 1 (height - tab strip -
bottom height), max_offset = max 0
(total - view), the effective offset is
max_offset when sticky (None) and the
stored offset clamped into [0,
max_offset] otherwise;
set_transcript_offset clamps the target
into [0, max_offset] and re-sticks
(None) when the target reaches
max_offset, Some offset below it;
move_transcript adds the delta to the
effective offset, page delta max 1
(view/2), half page max 1 (view/4),
line delta 1; transcript_first sets 0,
which is sticky again when max_offset
is 0; transcript_last sticks), and the
global key layer dispatches the session
scroll commands before palette, leader
and cycle handling in lib; but kind10
page keys (ESC[5~ / ESC[6~, ESC[5;1~ /
ESC[6;1~, kitty ESC[57354u /
ESC[57355u, colon event forms
ESC[5;1:1~ press / repeat decode the
same, ESC[57354;1:3u release drops) had
no hw intercept and fell into the
key-continue route, ctrl+alt letters
(kitty ESC[98;7u family and the
ESC+ctrl byte altctrl form) fell into
the altctrl/meta route, plain ctrl+g
byte 0x07 and kitty ESC[103;5u fell
into the ke ctrl route, and the bin has
no transcript scroll input. ThHw gains
a scrollkey switch plus scroll_total,
scroll_view, scroll_offset and
scroll_sticky, default off/empty/sticky
so every prior entry stays frozen and
prior oracle lines stay byte-identical;
the bin entry and the scrollkeywire
script turn it on (legacy/alt/fnkey/x10/
urxvt/altctrl/keypad/visual/acmove/
ctrlshift/undo/graphe/wide/shiftab/
ctrltab/alttab/unread/tabselect/reopen/
tabhist/leader/variant/modelcycle stay
1). Scrollkey on, the hw layer
intercepts kind10 with mods 0 exactly
(pageup code 0, pagedown code 1),
kind1 with mods 6 exactly and code
b/f/y/e/u/d/g (either case; page up,
page down, line up, line down, half
page up, half page down, last) and
kind1 with mods 4 exactly and code g
(first), plus plain byte 0x07 in the
plain payload path (first), and moves
the transcript exactly as lib: label
session-scroll:<offset> with the new
offset stored unsticky, or
session-scroll-sticky when the clamped
target reaches max_offset; either way
no key-continue route, no ac move, no
complete, no refresh, no prompt-history
recall, no literal insert, and ac
visible/query/selected state is
untouched; the visual goal clears as
for any other key. The script
transcript is the fixture total 100,
view 20, offset 80, sticky (max_offset
80, page delta 10, half delta 5:
pageup from sticky lands 70, pagedown
from sticky stays sticky, first lands
0, last sticks), and the
scroll|<total>,<view>,<offset>,<sticky>
script injection replaces the state
(0,0,0,1 is the bin shape); the bin
transcript input stays empty until its
transcript face wires, so every bin
scroll key is the empty-table sticky
no-op label session-scroll-sticky: no
complete, no refresh, ac unchanged, no
literal insert. Shift page (mods 1),
alt page (mods 2), ctrl page (mods 4)
and ctrl+alt page (mods 6, the
which-key.page binding) keep their
existing key-continue routes unchanged;
home/end (kind11/12, ESC[H / ESC[F,
SS3 ESC O H / ESC O F) and alt+home /
alt+end keep the input home/end routes
and do not scroll, as disclosed below;
plain b/f/y/e/u/d/g letters, alt+b /
alt+g, plain ctrl+b / ctrl+f (Left /
Right), ctrl+y, ctrl+e (Line_end),
ctrl+u (delete to line start), shift+g
and ctrl+shift+g (mods 5) keep their
routes; the decoder folds super into
meta, so super+pageup (wire 9) takes
the alt route and does not scroll,
while super+ctrl+letter is
indistinguishable from ctrl+alt+letter
(mods 6) and scrolls, as disclosed
below. Leader pending resolves first
in this layer: pageup, pagedown,
ctrl+alt+b and plain ctrl+g while the
leader layer is pending and unexpired
are leader-consume with no scroll, and
an expired leader falls through so the
scroll keys move normally (lib
dispatches session scroll before the
leader layer; the hw layer keeps the
leader-consume order of the prior
faces, disclosed). Bracketed-paste
state is never intercepted for the
scroll keys (legacy ESC[5~ / ESC[6~
bytes and the plain ctrl+g byte inside
paste stay literal and the decoder
scrollkey paste guard keeps kitty
ESC[57354u / ESC[57355u, kitty
ctrl+alt scroll letters and kitty
ctrl+g bytes plain literal inside
paste, where the kitty CSI path
previously extracted them; other kitty
forms inside paste keep the prior
extraction, disclosed), a split CSI
tail waits in pending while a lone ESC
is a plain Escape immediately (alt
split disclosed), plain chunks flush
before the extracted key so arrival
order is kept, caps/SGR/paste/kitty/
legacy/fnkey/x10/urxvt/alt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle priority outside
the scroll intercepts is unchanged,
and line mode never paints, selects,
or copies, as before. Not wired,
disclosed per item: transcript real
total/view/offset source in the bin
(empty until the transcript face wires
the body window rows, tab strip and
bottom height; the injected total/view
are taken as given, no paint window
follows the offset, and new messages
do not re-stick or clamp the stored
offset here), home/end and alt+home
session.first forms (they keep the
input home/end routes; alt+end is
session.messages_last_user in lib,
also unwired), kphome/kpend and
kppageup/kppagedown keypad forms (no
keypad page/home/end decode here),
dialog/modal pageup/pagedown
(dialog.select.page_up/down) and diff
viewer page/half/first/last
(diff.page.up/down ctrl+b/ctrl+f,
diff.half_page ctrl+u/ctrl+d, diff
first/last), which-key ctrl+alt+pageup/
pagedown/home/end, mouse wheel scroll
offset sync with the keyboard offset
(scrollwire speed/acceleration state
is separate), scrollbar drag offset
sync, jump-to-message offsets, models
real source in the bin (empty until
the model/provider face), recent_rank
persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real
source in the bin, variant.list
dialog, variant preference
persistence, agent.cycle.reverse (lib
default none), ac reverse move, dialog
shift-tab reverse step, agent color
sync and paint agent name, agents real
source in the bin, dialog/modal
ctrl+t, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;
code~, CSI E center, CSI letter forms
with a non-1 first field, private-
marker CSI bodies, super+z and
super+shift+z undo/redo and super+a
Select_all (the decoder folds super
into meta, so super+pageup takes the
alt route and super+ctrl+scroll-letter
the ctrl+alt scroll route), legacy
0x1f ctrl+- byte on its own, alt split
across reads, ESC+NUL plain verbatim,
kitty meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase scroll key
poll-consumed while a submit drive
runs, full UAX #29 segmentation,
word-step grapheme classes, transcript
off-screen stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge
autoscroll, host clipboard spawn (no
spawn extern; OSC52 only), editor
real-exec, system theme generation,
save_setting write-back, dialog-theme-
list, theme toggle/ac dispatch, oklch
full migration and the full token set
(subset only). Script injections
disclosed per item: reply| raw decoder
bytes (the scrollkeywire cases feed
real legacy/kitty/altctrl bytes
through th_decoder_feed, not ev| key
injection, except the named ev| forms)
plus scroll|<total>,<view>,<offset>,
<sticky> transcript injection and
models|/model| and variants|/variant|
and now|<ms> leader clock and tabs|/
tab|/unread|/closed|/hist|/histidx|
table/current/stack/history injection
and agents|/agent| and edit|<key>/
cursor|<n> and resize|<cols>x<rows>
and tdirs|/tfile|/tclear/tdisc and
cfg|/tui|/envc|/mux|/speed|/accel|/
show|/dismiss/activate/tick and tp|
transport settle as modelcyclewire.
Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle semantics
unchanged: caps scheme recorded only,
theme cli.json semantics, focus-in/
resize invalidate, sync/truecolor
disclosure, mouse status facts, enter
1003h + 1015h, selwire OSC52 copy,
scrollwire speed/acceleration,
toastwire queue/overlay, manualwire
right/Ctrl+C copy + selection-key
clear, multiclickwire word/line
selection, themediscwire custom
discovery, builtinwire 32 builtin v1
themes, v2wire opencode-classic +
custom v2 paint subset, widewire
display-width cells, graphewire
grapheme paint/selection/multiclick/
toast, editwire grapheme edit step/
delete, undowire ctrl+-/ctrl+. undo/
redo + ctrl+d Delete, legacywire
legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete move,
visualwire visual-row home/end +
shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/
CR/LF/TAB/BS decode, keypadwire SS3
keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab
cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/
up unread tab cycle, tabselectwire
ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab
reopen, tabhistwire ctrl+i session tab
history forward, leaderwire ctrl+x
leader pending layer, variantwire
ctrl+t variant.cycle, modelcyclewire
f2/shift+f2 model.cycle_recent/
reverse. Validation is native only:
oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena, so the
runner executes the prior segments
plus scrollkeywire (TH_SEGMENT) and
concatenates in oracle order. Pty
--script scrollkeywire preset added.
Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Homeendwire wiring landed (TUI103,
parent 740a0c5b9ee6 TUI102
scrollkeywire, cumulative 860): segment
homeendwire, tui_bin + tui_host
orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: lib binds
session.first to ctrl+g, home, alt+home
and kphome, session.last to ctrl+alt+g,
end and kpend, and
session.messages_last_user to alt+end
(tui_keybind.ml:146-152), and the
global key layer dispatches
session.first and session.last before
palette, leader and cycle handling and
session.messages_last_user after the
cycle commands but still before the
textarea (tui_app.ml:15191-15251);
dispatch is transcript_first
(set_transcript_offset 0, sticky again
only when max_offset is 0) for
session.first, transcript_last (sticky
None) for session.last, and for
messages_last_user a jump_to_message
to the most recent user message whose
trimmed text is non-empty
(close_dialog first, silent Continue
when there is none; jump sets the
transcript offset to the message first
row clamped into [0, max_offset]);
but SLA kind11/12 fell into the ke
Line_home/Line_end routes for every
mods value (shift select aside), so
home/end moved the input cursor
instead of the transcript, alt+home
and alt+end likewise, and the bin has
no messages input. ThHw gains a
homeend switch plus msgs_csv and
msg_target, default off/empty so every
prior entry stays frozen and prior
oracle lines stay byte-identical; the
bin entry and the homeendwire script
turn it on (legacy/alt/fnkey/x10/
urxvt/altctrl/keypad/visual/acmove/
ctrlshift/undo/graphe/wide/shiftab/
ctrltab/alttab/unread/tabselect/reopen/
tabhist/leader/variant/modelcycle/
scrollkey stay 1). Homeend on, the hw
layer intercepts kind11 code 0 with
mods 0 exactly (home: ESC[H, ESC[7~,
ESC[1~, SS3 ESC O H, ESC[1;1H, kitty
ESC[57356u, colon event forms
ESC[1;1:1H / ESC[57356;1:1u press and
repeat decode the same, ESC[57356;1:3u
release drops) and mods 2 exactly
(alt+home: ESC[1;3H, ESC[7;3~,
ESC[1;3~, kitty ESC[57356;3u) as
session.first, kind12 code 0 mods 0
exactly (end: ESC[F, ESC[8~, ESC[4~,
SS3 ESC O F, ESC[1;1F, kitty
ESC[57357u) as session.last, and
kind12 code 0 mods 2 exactly
(alt+end: ESC[1;3F, ESC[8;3~,
ESC[4;3~, kitty ESC[57357;3u) as
session.messages_last_user; either way
no ke Line_home/Line_end route, no ac
move, no complete, no refresh, no
prompt-history recall, no literal
insert, and ac visible/query/selected
state and the input cursor are
untouched; the visual goal clears as
for any other key. The script messages
table is the fixture
msg-u1:user:hello,msg-a1:assistant:hi,
msg-u2:user:again,msg-a2:assistant:done
(id:role:text rows) over the scrollkey
fixture transcript total 100 view 20
offset 80 sticky, and the
msgs|<id:role:text,...> script
injection replaces the table (empty
clears); session.first labels
session-first:<first row id> and moves
the scroll offset to 0 (unsticky unless
max_offset is 0), session.last labels
session-last:<last row id> and sticks
(offset max_offset), and
messages_last_user labels
messages-last-user:<id> for the most
recent role=user row with a non-space
text field, scanning in reverse and
skipping empty/space-only user rows,
leaving the scroll offset unchanged
(jump offset unwired, disclosed); no
such row labels
messages-last-user-empty. The bin
messages input stays empty until its
session face wires, so every bin
home/alt+home/end/alt+end key is the
empty-table no-op label
session-first-empty /
session-last-empty /
messages-last-user-empty: no complete,
no refresh, ac unchanged, no literal
insert, and the scroll offset does not
move either (the empty table gates
first/last here even though lib
transcript_first/last would move a
non-empty transcript with no messages,
disclosed). Shift home/end (mods 1,
selection), ctrl home/end (mods 4,
buffer home/end), ctrl+shift (mods 5),
alt+shift (mods 3) and ctrl+alt
(mods 6, the which-key home/end
bindings) keep their existing ke
routes unchanged, as do ctrl+a /
ctrl+e (Line_home/Line_end, plain
bytes and kitty forms), alt+a / alt+e
visual row, insert/delete, the
scrollkey page/ctrl+alt/ctrl+g keys
(ctrl+g and ctrl+alt+g keep their
session-scroll first/last labels) and
plain letters; the decoder folds super
into meta, so super+home/end (wire 9)
takes the alt route and dispatches
first/last-user, while super+shift
(wire 10, mods 3) keeps the alt+shift
route, as disclosed below; an
ESC-prefix alt form is not decoded as
alt+home/end here (ESC ESC[H /
ESC ESC[F is one meta-escape key
followed by the plain [H / [F bytes,
which insert literally and do not
dispatch, disclosed).
Leader pending resolves first in this
layer: home, end and alt+end while the
leader layer is pending and unexpired
are leader-consume with no dispatch,
and an expired leader falls through so
the keys dispatch normally (lib
dispatches session.first/last before
the leader layer and
messages_last_user after it; the hw
layer keeps the leader-consume order
of the prior faces, disclosed).
Bracketed-paste state is never
intercepted for the home/end keys
(legacy ESC[H / ESC[F and SS3 bytes
inside paste stay literal and the
decoder homeend paste guard keeps
kitty/CSI home, alt+home, end and
alt+end bytes plain literal inside
paste, where the kitty CSI path
previously extracted them; shift
home/end and other kitty forms inside
paste keep the prior extraction,
disclosed), a split CSI/SS3 tail waits
in pending while a lone ESC is a plain
Escape immediately (alt split
disclosed), plain chunks flush before
the extracted key so arrival order is
kept, caps/SGR/paste/kitty/legacy/
fnkey/x10/urxvt/alt/altctrl/keypad/
shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey priority
outside the home/end intercepts is
unchanged, and line mode never paints,
selects, or copies, as before. Not
wired, disclosed per item: kphome and
kpend keypad forms (no keypad home/end
decode here; kppageup/kppagedown stay
unwired from scrollkeywire), messages
real source in the bin (empty until
the session/transcript face wires
Session.history; the injected rows are
taken as given, id/role/text only, no
message body, grouping, expanded
groups, diff view or frame state),
messages_last_user real positioning
(the jump_to_message transcript offset
from message_line_offset row heights,
close_dialog and paint sync do not
follow the label here; the scroll
offset is left unchanged on alt+end),
jump-to-message offsets generally
(timeline/fork preview, message
actions), transcript real total/view/
offset source and paint sync in the
bin (empty until the transcript face,
as scrollkeywire; first/last move only
the injected scrollkey offset/sticky),
dialog/modal home/end and diff viewer
home/end/first/last, which-key
ctrl+alt+home/end/pageup/pagedown,
session.message.next/previous and
session.message.user.next/previous
(lib default none), mouse wheel/
scrollbar offset sync with the
keyboard offset, models real source
in the bin, recent_rank persistence
and ordering, model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real
source in the bin, variant.list
dialog, variant preference
persistence, agent.cycle.reverse (lib
default none), ac reverse move, dialog
shift-tab reverse step, agent color
sync and paint agent name, agents real
source in the bin, dialog/modal
ctrl+t, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;
code~, CSI E center, CSI letter forms
with a non-1 first field, private-
marker CSI bodies, super+z and
super+shift+z undo/redo and super+a
Select_all (the decoder folds super
into meta, so super+home takes the
alt+home first route and super+end
the alt+end last-user route), legacy
0x1f ctrl+- byte on its own, alt split
across reads (ESC ESC[H is
meta-escape plus literal [H, not
alt+home),
ESC+NUL plain verbatim, kitty
meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase home/end key
poll-consumed while a submit drive
runs, full UAX #29 segmentation,
word-step grapheme classes, transcript
off-screen stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge
autoscroll, host clipboard spawn (no
spawn extern; OSC52 only), editor
real-exec, system theme generation,
save_setting write-back, dialog-theme-
list, theme toggle/ac dispatch, oklch
full migration and the full token set
(subset only). Script injections
disclosed per item: reply| raw decoder
bytes (the homeendwire cases feed real
legacy/SS3/kitty bytes through
th_decoder_feed, not ev| key
injection, except the named ev| forms)
plus msgs|<id:role:text,...> messages
injection and scroll|<total>,<view>,
<offset>,<sticky> transcript injection
and models|/model| and
variants|/variant| and now|<ms> leader
clock and tabs|/tab|/unread|/closed|/
hist|/histidx| table/current/stack/
history injection and agents|/agent|
and edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/activate/
tick and tp| transport settle as
scrollkeywire. Caps/theme/paint/
settle/mouse/selection/scroll/toast/
manual/multiclick/themedisc/builtin/
v2/wide/graphe/edit/undo/legacy/alt/
ctrlshift/acmove/visual/fnkey/x10/
urxvt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/
tabhist/leader/variant/modelcycle/
scrollkey semantics unchanged: caps
scheme recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse
status facts, enter 1003h + 1015h,
selwire OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire
word/line selection, themediscwire
custom discovery, builtinwire 32
builtin v1 themes, v2wire
opencode-classic + custom v2 paint
subset, widewire display-width cells,
graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme
edit step/delete, undowire ctrl+-/
ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete move,
visualwire visual-row home/end +
shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/
CR/LF/TAB/BS decode, keypadwire SS3
keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab
cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/
up unread tab cycle, tabselectwire
ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab
reopen, tabhistwire ctrl+i session tab
history forward, leaderwire ctrl+x
leader pending layer, variantwire
ctrl+t variant.cycle, modelcyclewire
f2/shift+f2 model.cycle_recent/
reverse, scrollkeywire session
transcript scroll keys. Validation is
native only: oracle double-run (byte
mirror) + dump-sa + build-asm
(SA_NO_INLINE=1, --fn-size-error 5000)
+ as/ld segmented run 0 diff; run-file
disabled. The whole-harness native run
exhausts the static 256 MiB heap arena,
so the runner executes the prior
segments plus homeendwire (TH_SEGMENT)
and concatenates in oracle order. Pty
--script homeendwire preset added.
Mini Kit untouched; AJ2 not executed;
nothing added to 25027.

Palettewire wiring landed (TUI104,
parent 392851e52103 TUI103
homeendwire, cumulative 860, WIP not
PASS, native serial rerun after TUI103,
merge review via muse): segment
palettewire, tui_bin + tui_host
orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: lib binds
command.palette.show to ctrl+p
(tui_keybind.ml:20), the global key
chain dispatches it before the leader
arm and only when autocomplete is None
(open_dialog Palette, tui_app.ml:
15199-15202), and dialog.select.prev /
dialog.select.next are up,ctrl+p and
down,ctrl+n (tui_keybind.ml:220-221);
but SLA ac-hidden ctrl+p (plain 0x10
and kitty kind1 mods4 code 112/80)
fell into the th_hw_acmove
ctrl-continue route, ac-visible ctrl+p
was already ac-up as in lib, and the
bin had no palette entry. ThHw gains a
palette switch plus cmds_csv, pal_sel
and pal_open, default off/empty/0/0 so
every prior entry stays frozen and
prior oracle lines stay byte-identical;
the bin entry and the palettewire
script turn it on (legacy/alt/fnkey/
x10/urxvt/altctrl/keypad/visual/
acmove/ctrlshift/undo/graphe/wide/
shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend
stay 1). Palette on, ac-hidden ctrl+p
(plain 0x10, kitty ESC[112;5u /
ESC[80;5u, colon event forms
ESC[112;5:1u press and repeat decode
the same, ESC[112;5:3u release drops)
opens the palette over the script
commands table, the fixture
cmd-new,cmd-open,cmd-quit, labelling
command-palette:<first id> with the
selection reset to the first row; the
cmds|<id,...> script injection
replaces the table (empty clears, empty
entries skipped, an open selection
clamps into the new table and an empty
table closes an open palette, a
script-only state rule disclosed).
While open, dialog.select.prev on
ctrl+p (plain/kitty) and plain up
(ESC[A, SS3 ESC O A, kitty up) and
dialog.select.next on ctrl+n
(plain 0x0e, kitty ESC[110;5u /
ESC[78;5u) and plain down (ESC[B,
SS3 ESC O B, kitty down) move the
selection wrapping both ways and label
command-palette:<id>; esc (plain ESC,
kitty ESC[27u) closes with
command-palette-close keeping the
selection, and return (plain CR/LF,
kitty ESC[13u, kitty ctrl+m
ESC[109;5u) labels
command-palette-run:<selected id> and
closes; reopening resets the selection
to the first row either way. The bin
commands input stays empty until its
commands face wires, so every bin
ac-hidden ctrl+p is the empty-table
no-op label command-palette-empty: no
complete, no refresh, ac unchanged, no
literal insert, and the open state is
unreachable in the bin until then
(select/esc/run are script/oracle/
native covered only, disclosed). No ac
move, no complete, no refresh, no
prompt-history recall and no literal
insert on open/select/close/run, and ac
visible/query/selected state, the input
text/cursor/selection and the scroll
offset are untouched; the visual goal
clears as for any other key.
Ac-visible ctrl+p and ctrl+n keep the
acmove ac-up/ac-down routes exactly
(plain and kitty, query /x with no
matches included), ac-hidden ctrl+n
while closed keeps ctrl-continue, and
plain up/down while closed keep ac
move / history recall; ctrl+shift
ctrl+p/n (mods 5), ctrl+alt ctrl+p/n
(mods 6) and super ctrl+p (the decoder
folds super into meta, wire 9 mods 2)
keep their existing acmove/meta routes
while closed and are swallowed while
open, as disclosed below; ctrl+o, ctrl+b,
ctrl+z and ctrl+v while closed keep
ctrl-continue (open.menu,
session.background, terminal.suspend
and prompt.paste unwired, below).
Open-state other keys are modal in the
hw layer, a chosen simplification
disclosed per item: plain filter
characters, slash, tab, backspace,
delete, alt letters, shift/alt up/down,
shift-tab, ctrl+tab, f2, ctrl+t, home/
end/alt+end, pageup/pagedown, ctrl+alt
scroll letters, plain ctrl+g, ctrl+digit,
ctrl+shift+t, ctrl+i, alt+shift/alt
arrows, keypad, fnkey, shift+return,
meta-esc, undo and the other plain ctrl
letters (ctrl+a/e/o/b/z/v included) are
swallowed with command-palette-continue
and change nothing, because the dialog
filter input, dialog page/home/end and
the global dispatch behind an open
dialog are unwired here; three prior
routes above the hw layer keep their
priority while open, also disclosed:
leader arm/pending resolves first
(ctrl+x arms while open, the next key
is leader-consume/clear/cmd and the
palette stays open; leader pending
ctrl+p while closed is leader-consume
and an expired leader falls through so
ctrl+p opens, matching the lib global
chain order for the show key), ctrl+c
(plain, kitty and in a plain chunk)
keeps the interrupt/clear route and
the palette stays open, and an active
selection's esc/ctrl+c selection-key
route clears/copies the selection first
and the palette stays open; release
events keep release-drop, mouse/caps/
focus/resize/toast routes are unchanged,
and a drive-phase ctrl+p is
drive-consume while a submit drive runs. Bracketed-paste state is
never intercepted for the palette keys
(plain ctrl+p/n bytes inside paste stay
literal and the decoder palette paste
guard keeps kitty ctrl+p/n, plain
up/down and esc/return bytes plain
literal inside paste, where the kitty
CSI path previously extracted them;
shift up/down and other kitty forms
inside paste keep the prior extraction,
disclosed), paste while open inserts
literally and the palette stays open, a
split kitty/CSI tail waits in pending
while a lone ESC is a plain Escape
immediately (closing an open palette,
the following [A bytes then insert
literally; alt split disclosed), plain
chunks flush before the extracted key so
arrival order is kept and a plain chunk
is routed byte by byte against the live
palette state (ab ctrl+p cd inserts ab,
opens, swallows cd; ctrl+p ctrl+n CR X
opens, selects, runs, inserts X), caps/
SGR/paste/kitty/legacy/fnkey/x10/urxvt/
alt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/tabhist/
leader/variant/modelcycle/scrollkey/
homeend priority outside the palette
intercepts is unchanged, and line mode
never paints, selects, or copies, as
before. Not wired, disclosed per item:
commands real source in the bin (empty
until the commands face wires the
command registry; the injected ids are
taken as given, bare ids only, no title,
category, shortcut, enabled/visible
guard, suggested order or recent
ranking), dialog filter input and paint
(typed characters are swallowed, no
query text, fuzzy ranking, highlight,
scroll window or dialog frame follows
the label here), dialog pageup/pagedown
and dialog home/end (swallowed while
open), command real dispatch side
effects (the run label closes the
palette only; no command action, dialog
close side effects beyond the palette
state, toast or session change follows),
open.menu ctrl+o, session.background
ctrl+b, terminal.suspend ctrl+z and
prompt.paste ctrl+v (ctrl-continue while
closed, swallowed while open), kphome
and kpend keypad forms, messages real
source in the bin, messages_last_user
real positioning and jump-to-message
offsets, transcript real total/view/
offset source and paint sync in the bin,
diff viewer home/end/first/last,
which-key ctrl+alt+home/end/pageup/
pagedown, session.message.next/previous
and session.message.user.next/previous
(lib default none), mouse wheel/
scrollbar offset sync with the keyboard
offset, models real source in the bin,
recent_rank persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real source
in the bin, variant.list dialog, variant
preference persistence, agent.cycle.
reverse (lib default none), ac reverse
move, dialog shift-tab reverse step,
agent color sync and paint agent name,
agents real source in the bin, dialog/
modal ctrl+t, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;
code~, CSI E center, CSI letter forms
with a non-1 first field, private-marker
CSI bodies, super+z and super+shift+z
undo/redo and super+a Select_all (the
decoder folds super into meta, so
super+ctrl+p is the meta route while
closed and swallowed while open), legacy
0x1f ctrl+- byte on its own, alt split
across reads, ESC+NUL plain verbatim,
kitty meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase palette key
poll-consumed while a submit drive runs,
full UAX #29 segmentation, word-step
grapheme classes, transcript off-screen
stitch + sidebar/tab clip, dialog/tab/
scrollbar/transcript mouse targets beyond
the toast box, edge autoscroll, host
clipboard spawn (no spawn extern; OSC52
only), editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac
dispatch, oklch full migration and the
full token set (subset only). Script
injections disclosed per item: reply|
raw decoder bytes (the palettewire cases
feed real plain/kitty/legacy/SS3 bytes
through th_decoder_feed, not ev| key
injection, except the named ev| forms)
plus cmds|<id,...> commands injection
and msgs|<id:role:text,...> messages
injection and scroll|<total>,<view>,
<offset>,<sticky> transcript injection
and models|/model| and variants|/
variant| and now|<ms> leader clock and
tabs|/tab|/unread|/closed|/hist|/
histidx| table/current/stack/history
injection and agents|/agent| and
edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/activate/
tick and tp| transport settle as
homeendwire. Caps/theme/paint/settle/
mouse/selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/variant/
modelcycle/scrollkey/homeend semantics
unchanged: caps scheme recorded only,
theme cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure,
mouse status facts, enter 1003h + 1015h,
selwire OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire
word/line selection, themediscwire
custom discovery, builtinwire 32 builtin
v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire
display-width cells, graphewire grapheme
paint/selection/multiclick/toast,
editwire grapheme edit step/delete,
undowire ctrl+-/ctrl+. undo/redo +
ctrl+d Delete, legacywire legacy CSI/SS3
key decode, altwire alt/meta ESC-prefix
decode, ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete move,
visualwire visual-row home/end +
shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015 mouse
decode, altctrlwire ESC+ctrl/CR/LF/TAB/BS
decode, keypadwire SS3 keypad operator/
enter decode, shiftabwire shift-tab
agent.cycle, ctrltabwire ctrl+tab session
tab cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/up
unread tab cycle, tabselectwire
ctrl+digit session tab select, reopenwire
ctrl+shift+t session tab reopen,
tabhistwire ctrl+i session tab history
forward, leaderwire ctrl+x leader pending
layer, variantwire ctrl+t variant.cycle,
modelcyclewire f2/shift+f2
model.cycle_recent/reverse, scrollkeywire
session transcript scroll keys,
homeendwire session first/last/last-user
keys. Validation is native only: oracle
double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena (one 128-case
palettewire segment segfaults at case
127 in the arena), so the runner
executes the prior segments plus
palettewire/palettewire2 (two 64-case
TH_SEGMENT sub-segments) and
concatenates in oracle order. Pty --script palettewire
preset added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Openmenuwire wiring landed (TUI105,
parent b3b7a5cef6ad TUI104
palettewire, cumulative 860, WIP not
PASS, native serial rerun after TUI104,
merge review via muse): segment
openmenuwire, tui_bin + tui_host
orchestration only, no lib module
re-ported, no new extern, payload/root
untouched. Delta: lib binds open.menu
to ctrl+o (tui_keybind.ml:72), the
global key chain dispatches it after
palette/leader/cycle/scroll and before
background/interrupt/exit/paste with
no autocomplete guard (tui_app.ml:
15255), dispatch open_dialog Open
(:4818), Open submit
open_decode_target -> Open_selected
(:5807-5809, session:/project:
targets in tui_screens.ml), and
dialog.select.prev / dialog.select.
next are up,ctrl+p and down,ctrl+n
(tui_keybind.ml:220-221); but SLA
ctrl+o (plain 0x0f and kitty kind1
mods4 code 111/79) fell into the ke
ctrl route and the bin had no open
entry. ThHw gains an openmenu switch
plus recents_csv, om_sel and om_open,
default off/empty/0/0 so every prior
entry stays frozen and prior oracle
lines stay byte-identical; the bin
entry and the openmenuwire script turn
it on (legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift/undo/graphe/wide/shiftab/
ctrltab/alttab/unread/tabselect/
reopen/tabhist/leader/variant/
modelcycle/scrollkey/homeend/palette
stay 1). Openmenu on, ctrl+o (plain
0x0f, kitty ESC[111;5u / ESC[79;5u,
colon event forms ESC[111;5:1u press
and repeat decode the same,
ESC[111;5:3u release drops) opens the
open menu over the script recents
table, the fixture recent-a,recent-b,
recent-c, labelling open-menu:<first
id> with the selection reset to the
first row; unlike palette there is no
autocomplete guard, so ac-visible
ctrl+o opens too and ac visible/query/
selected state is untouched (esc
close then tab still completes the ac
query); the recents|<id,...> script
injection replaces the table (empty
clears, empty entries skipped, an open
selection clamps into the new table
and an empty table closes an open
menu, a script-only state rule
disclosed). While open, dialog.select.
prev on ctrl+p (plain/kitty) and plain
up (ESC[A, SS3 ESC O A, kitty up) and
dialog.select.next on ctrl+n (plain
0x0e, kitty ESC[110;5u / ESC[78;5u)
and plain down (ESC[B, SS3 ESC O B,
kitty down) move the selection
wrapping both ways and label
open-menu:<id>; esc (plain ESC, kitty
ESC[27u) closes with open-menu-close
keeping the selection, and return
(plain CR/LF, kitty ESC[13u, kitty
ctrl+m ESC[109;5u) labels
open-menu-run:<selected id> and
closes; reopening resets the selection
to the first row either way. The bin
recents input stays empty until its
recents face wires, so every bin
ctrl+o is the empty-table no-op label
open-menu-empty: no complete, no
refresh, ac unchanged, no literal
insert, and the open state is
unreachable in the bin until then
(select/esc/run are script/oracle/
native covered only, disclosed). No ac
move, no complete, no refresh, no
prompt-history recall and no literal
insert on open/select/close/run, and
the input text/cursor/selection and
the scroll offset are untouched; the
visual goal clears as for any other
key. Palette interaction: an open
palette modal-swallows ctrl+o
(command-palette-continue) and an open
menu takes ctrl+p/n as select prev/
next, never palette open or ac move;
closed ctrl+p keeps palette open /
ac-up exactly. Ctrl+shift ctrl+o
(mods 5), ctrl+alt ctrl+o (mods 6)
and super ctrl+o (the decoder folds
super into meta, wire 9 mods 2) keep
their existing routes while closed and
are swallowed while open, as disclosed
below; ctrl+b, ctrl+z and ctrl+v while
closed keep ctrl-continue
(session.background, terminal.suspend
and prompt.paste unwired, below).
Open-state other keys are modal in the
hw layer, a chosen simplification
disclosed per item: plain filter
characters, slash, tab, backspace,
delete, alt letters, shift/alt up/down,
shift-tab, ctrl+tab, f2, ctrl+t, home/
end/alt+end, pageup/pagedown, ctrl+alt
scroll letters, plain ctrl+g, ctrl+digit,
ctrl+shift+t, ctrl+i, alt+shift/alt
arrows, keypad, fnkey, shift+return,
meta-esc, undo and the other plain ctrl
letters (ctrl+a/e/o/b/z/v included) are
swallowed with open-menu-continue and
change nothing, because the dialog
filter input, dialog page/home/end and
the global dispatch behind an open
dialog are unwired here; three prior
routes above the hw layer keep their
priority while open, also disclosed:
leader arm/pending resolves first
(ctrl+x arms while open, the next key
is leader-consume/clear/cmd and the
menu stays open; leader pending ctrl+o
while closed is leader-consume and an
expired leader falls through so ctrl+o
opens, matching the lib global chain
order for the show key), ctrl+c
(plain, kitty and in a plain chunk)
keeps the interrupt/clear route and
the menu stays open, and an active
selection's esc/ctrl+c selection-key
route clears/copies the selection first
and the menu stays open; release
events keep release-drop, mouse/caps/
focus/resize/toast routes are unchanged,
and a drive-phase ctrl+o is
drive-consume while a submit drive
runs. Bracketed-paste state is never
intercepted for the open keys (plain
ctrl+o bytes inside paste stay literal
and the decoder openmenu paste guard
keeps kitty ctrl+o plain literal inside
paste, where the kitty CSI path
previously extracted it; the palette
paste guard likewise keeps ctrl+p/n,
plain up/down and esc/return literal;
shift up/down and other kitty forms
inside paste keep the prior extraction,
disclosed), paste while open inserts
literally and the menu stays open, a
split kitty/CSI tail waits in pending
while a lone ESC is a plain Escape
immediately (closing an open menu, the
following [A bytes then insert
literally; alt split disclosed), plain
chunks flush before the extracted key so
arrival order is kept and a plain chunk
is routed byte by byte against the live
menu state (ab ctrl+o cd inserts ab,
opens, swallows cd; ctrl+o ctrl+n CR X
opens, selects, runs, inserts X), caps/
SGR/paste/kitty/legacy/fnkey/x10/urxvt/
alt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/tabhist/
leader/variant/modelcycle/scrollkey/
homeend/palette priority outside the
openmenu intercepts is unchanged, and
line mode never paints, selects, or
copies, as before. Not wired, disclosed
per item: recents real source in the
bin (empty until the recents face wires
session.list/projects/worktrees; the
injected ids are taken as given, bare
ids only, no session/project kind,
title, directory, attention, archived/
child filtering, dedupe, recency order
or recent cap), dialog filter input and
paint (typed characters are swallowed,
no query text, fuzzy ranking, highlight,
scroll window or dialog frame follows
the label here), project -> worktrees
second-level view (open worktrees /
new worktree dialogs unwired), dialog
pageup/pagedown and dialog home/end
(swallowed while open),
Open_selected real switching side
effects (the run label closes the menu
only; no session/project switch, dialog
close side effects beyond the menu
state, toast or session change follows),
session.background ctrl+b,
terminal.suspend ctrl+z and
prompt.paste ctrl+v (ctrl-continue while
closed, swallowed while open), commands
real source in the bin (empty until the
commands face wires), dialog filter
input/paint for palette, command real
dispatch side effects, kphome and kpend
keypad forms, messages real source in
the bin, messages_last_user real
positioning and jump-to-message offsets,
transcript real total/view/offset source
and paint sync in the bin, diff viewer
home/end/first/last, which-key ctrl+alt+
home/end/pageup/pagedown,
session.message.next/previous and
session.message.user.next/previous (lib
default none), mouse wheel/scrollbar
offset sync with the keyboard offset,
models real source in the bin,
recent_rank persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real source
in the bin, variant.list dialog, variant
preference persistence, agent.cycle.
reverse (lib default none), ac reverse
move, dialog shift-tab reverse step,
agent color sync and paint agent name,
agents real source in the bin, dialog/
modal ctrl+t, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;
code~, CSI E center, CSI letter forms
with a non-1 first field, private-marker
CSI bodies, super+z and super+shift+z
undo/redo and super+a Select_all (the
decoder folds super into meta, so
super+ctrl+o is the meta route while
closed and swallowed while open), legacy
0x1f ctrl+- byte on its own, alt split
across reads, ESC+NUL plain verbatim,
kitty meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase open key
poll-consumed while a submit drive runs,
full UAX #29 segmentation, word-step
grapheme classes, transcript off-screen
stitch + sidebar/tab clip, dialog/tab/
scrollbar/transcript mouse targets beyond
the toast box, edge autoscroll, host
clipboard spawn (no spawn extern; OSC52
only), editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac
dispatch, oklch full migration and the
full token set (subset only). Script
injections disclosed per item: reply|
raw decoder bytes (the openmenuwire
cases feed real plain/kitty/legacy/SS3
bytes through th_decoder_feed, not ev|
key injection, except the named ev|
forms) plus recents|<id,...> recents
injection and cmds|<id,...> commands
injection and msgs|<id:role:text,...>
messages injection and scroll|<total>,
<view>,<offset>,<sticky> transcript
injection and models|/model| and
variants|/variant| and now|<ms> leader
clock and tabs|/tab|/unread|/closed|/
hist|/histidx| table/current/stack/
history injection and agents|/agent|
and edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/tfile|/
tclear/tdisc and cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/activate/
tick and tp| transport settle as
palettewire. Caps/theme/paint/settle/
mouse/selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/variant/
modelcycle/scrollkey/homeend/palette
semantics unchanged: caps scheme
recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse status
facts, enter 1003h + 1015h, selwire
OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire
word/line selection, themediscwire
custom discovery, builtinwire 32 builtin
v1 themes, v2wire opencode-classic +
custom v2 paint subset, widewire
display-width cells, graphewire grapheme
paint/selection/multiclick/toast,
editwire grapheme edit step/delete,
undowire ctrl+-/ctrl+. undo/redo +
ctrl+d Delete, legacywire legacy CSI/SS3
key decode, altwire alt/meta ESC-prefix
decode, ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete move,
visualwire visual-row home/end +
shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015 mouse
decode, altctrlwire ESC+ctrl/CR/LF/TAB/BS
decode, keypadwire SS3 keypad operator/
enter decode, shiftabwire shift-tab
agent.cycle, ctrltabwire ctrl+tab session
tab cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/up
unread tab cycle, tabselectwire
ctrl+digit session tab select, reopenwire
ctrl+shift+t session tab reopen,
tabhistwire ctrl+i session tab history
forward, leaderwire ctrl+x leader pending
layer, variantwire ctrl+t variant.cycle,
modelcyclewire f2/shift+f2
model.cycle_recent/reverse, scrollkeywire
session transcript scroll keys,
homeendwire session first/last/last-user
keys, palettewire ctrl+p command palette.
Validation is native only: oracle
double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena, so the runner
executes the prior segments plus
openmenuwire/openmenuwire2 (two 64-case
TH_SEGMENT sub-segments, palettewire
precedent) and concatenates in oracle
order. Pty --script openmenuwire preset
added. Mini Kit untouched; AJ2 not
executed; nothing added to 25027.

Bgwire wiring landed (TUI106, parent
60d6d74699a3 TUI105 openmenuwire,
cumulative 860, WIP not PASS, native
serial rerun after TUI105, merge
review via muse): segment bgwire,
tui_bin + tui_host orchestration only,
no lib module re-ported, no new
extern, payload/root untouched. Delta:
lib binds session.background to ctrl+b
(tui_keybind.ml:90) and
input.move.left to left,ctrl+b (:169);
the global key chain after open.menu
and before interrupt/exit/paste
dispatches Background only when
autocomplete=None and is_running
(tui_app.ml:15257-15262, :684),
otherwise step_input moves the cursor
left, and execution is background_all
plus a synthetic queued message
(:6827-6855); but SLA ctrl+b (plain
0x02 and kitty kind1 mods4 code 98/66)
always fell into the Left route and
the bin had no running/jobs input.
ThHw gains a bg switch plus
bgjobs_csv, bg_running and bg_done,
default off/empty/0/0 so every prior
entry stays frozen and prior oracle
lines stay byte-identical; the bin
entry and the bgwire script turn it
on (legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift/undo/graphe/wide/shiftab/
ctrltab/alttab/unread/tabselect/
reopen/tabhist/leader/variant/
modelcycle/scrollkey/homeend/palette/
openmenu stay 1). Bg on, ctrl+b
(plain 0x02, kitty ESC[98;5u /
ESC[66;5u, colon event forms
ESC[98;5:1u press and ESC[98;5:2u
repeat decode the same, ESC[98;5:3u
release drops) backgrounds only when
ac is hidden and a job is running
over the script bgjobs table, the
fixture job-a,job-b running,
labelling session-background:<ids>
with every job id and turning
backgrounded (bg_running 0, bg_done
1); a second ctrl+b then falls
through to the input.move.left route,
as does ac-visible ctrl+b (ac
visible/query/selected state
untouched by the Left step beyond the
prior route, esc hide then ctrl+b
backgrounds) and not-running ctrl+b.
The bgjobs|<id,...> script injection
replaces the table and its running
state (non-empty is running and not
backgrounded, empty clears and is not
running, empty entries skipped, a
script-only state rule disclosed);
re-injecting after backgrounding arms
ctrl+b again. The bin running/jobs
input stays empty until its jobs face
wires, so every bin ctrl+b is the
Left route: cursor left, no literal
insert, no ac complete, and the
background label is unreachable in
the bin until then (backgrounding is
script/oracle/native covered only,
disclosed). No ac move, no complete,
no refresh and no literal insert on
backgrounding, and the input
text/cursor/selection and the scroll
offset are untouched; the visual goal
clears as for any other key. Palette/
open menu interaction: an open
palette modal-swallows ctrl+b
(command-palette-continue) and an
open menu modal-swallows it
(open-menu-continue), and after either
closes ctrl+b backgrounds as above;
closed ctrl+p/ctrl+o keep palette/
open menu exactly. Ctrl+shift ctrl+b
(mods 5), ctrl+alt ctrl+b (mods 6,
the scrollkey session page-up; the
diff viewer diff.page.up ctrl+b
binding stays unwired, below) and
super ctrl+b (the decoder folds super
into meta, wire 9 mods 2) keep their
existing routes, as do alt+b
word-backward (ESC b and kitty mods
2), plain/shift b, left/right arrows
and ctrl+z/ctrl+v/ctrl+r while closed
(terminal.suspend, prompt.paste and
session.rename unwired, below).
Leader arm/pending resolves first
(ctrl+x arms, leader pending ctrl+b
while closed is leader-consume and an
expired leader falls through so ctrl+b
backgrounds, matching the lib global
chain order), ctrl+c keeps the
interrupt/clear route, release events
keep release-drop, mouse/caps/focus/
resize/toast routes are unchanged,
and a drive-phase ctrl+b is
drive-consume while a submit drive
runs. Bracketed-paste state is never
intercepted for ctrl+b (plain ctrl+b
bytes inside paste stay literal and
the decoder bg paste guard keeps
kitty ctrl+b plain literal inside
paste, where the kitty CSI path
previously extracted it; shift up/down
and other kitty forms inside paste
keep the prior extraction, disclosed),
paste after backgrounding inserts
literally, a split kitty tail waits
in pending while a lone ESC is a
plain Escape immediately (the
following [D bytes then insert
literally; alt split disclosed), plain
chunks flush before the extracted key
so arrival order is kept and a plain
chunk is routed byte by byte against
the live bg state (ab ctrl+b cd
inserts ab, backgrounds, inserts cd;
ctrl+b ctrl+b in one chunk
backgrounds then moves left),
caps/SGR/paste/kitty/legacy/fnkey/
x10/urxvt/alt/altctrl/keypad/shiftab/
ctrltab/alttab/unread/tabselect/
reopen/tabhist/leader/variant/
modelcycle/scrollkey/homeend/palette/
openmenu priority outside the bg
intercept is unchanged, and line mode
never paints, selects, or copies, as
before. Not wired, disclosed per
item: running/bgjobs real source in
the bin (empty/not-running until the
jobs face wires session status and
the background job table; the
injected ids are taken as given, bare
ids only, no job kind/title/status/
session binding, dedupe or cap, and
is_running is the injected flag only,
not derived from a live session),
background_all real side effects (the
label flips bg_running/bg_done only;
no job is detached, no session state
changes beyond the flags),
synthetic queued message (no queued
prompt/message is synthesized or
shown), footer/toast paint for the
backgrounded state (no footer badge,
toast or dialog follows the label
here), diff.page.up ctrl+b in the
diff viewer (ctrl+alt+b keeps the
scrollkey page-up route and plain
ctrl+b has no diff-view route here),
terminal.suspend ctrl+z (suspend
label route only, no SIGTSTP),
prompt.paste ctrl+v (ctrl-continue
while closed, no clipboard read
spawn), session.rename ctrl+r
(ctrl-continue while closed, no
rename panel), recents real source
in the bin (empty until the recents
face wires session.list/projects/
worktrees; bare ids only, no kind/
title/directory/attention/archived/
child/dedupe/recency/cap), dialog
filter input/paint, project ->
worktrees second-level view and
new-worktree dialog, dialog
pageup/pagedown/home/end,
Open_selected real switching side
effects, commands real source in the
bin (empty until the commands face
wires), palette dialog filter input/
paint, command real dispatch side
effects, kphome and kpend keypad
forms, messages real source in the
bin, messages_last_user real
positioning and jump-to-message
offsets, transcript real total/view/
offset source and paint sync in the
bin, diff viewer home/end/first/last,
which-key ctrl+alt+home/end/pageup/
pagedown, session.message.next/
previous and session.message.user.
next/previous (lib default none),
mouse wheel/scrollbar offset sync
with the keyboard offset, models real
source in the bin, recent_rank
persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real
source in the bin, variant.list
dialog, variant preference
persistence, agent.cycle.reverse (lib
default none), ac reverse move,
dialog shift-tab reverse step, agent
color sync and paint agent name,
agents real source in the bin, dialog/
modal ctrl+t, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;
code~, CSI E center, CSI letter forms
with a non-1 first field, private-
marker CSI bodies, super+z and
super+shift+z undo/redo and super+a
Select_all (the decoder folds super
into meta, so super+ctrl+b is the
meta route), legacy 0x1f ctrl+- byte
on its own, alt split across reads,
ESC+NUL plain verbatim, kitty
meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase background key
poll-consumed while a submit drive
runs, full UAX #29 segmentation,
word-step grapheme classes,
transcript off-screen stitch +
sidebar/tab clip, dialog/tab/
scrollbar/transcript mouse targets
beyond the toast box, edge
autoscroll, host clipboard spawn (no
spawn extern; OSC52 only), editor
real-exec, system theme generation,
save_setting write-back, dialog-
theme-list, theme toggle/ac dispatch,
oklch full migration and the full
token set (subset only). Script
injections disclosed per item: reply|
raw decoder bytes (the bgwire cases
feed real plain/kitty/legacy/SS3
bytes through th_decoder_feed, not
ev| key injection, except the named
ev| forms) plus bgjobs|<id,...> jobs
injection and recents|<id,...>
recents injection and cmds|<id,...>
commands injection and
msgs|<id:role:text,...> messages
injection and scroll|<total>,<view>,
<offset>,<sticky> transcript
injection and models|/model| and
variants|/variant| and now|<ms>
leader clock and tabs|/tab|/unread|/
closed|/hist|/histidx| table/current/
stack/history injection and agents|/
agent| and edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/
tfile|/tclear/tdisc and cfg|/tui|/
envc|/mux|/speed|/accel|/show|/
dismiss/activate/tick and tp|
transport settle as openmenuwire.
Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu semantics unchanged:
caps scheme recorded only, theme
cli.json semantics, focus-in/resize
invalidate, sync/truecolor disclosure,
mouse status facts, enter 1003h +
1015h, selwire OSC52 copy, scrollwire
speed/acceleration, toastwire queue/
overlay, manualwire right/Ctrl+C copy
+ selection-key clear, multiclickwire
word/line selection, themediscwire
custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-
classic + custom v2 paint subset,
widewire display-width cells,
graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme
edit step/delete, undowire ctrl+-/
ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete
move, visualwire visual-row home/end
+ shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/
CR/LF/TAB/BS decode, keypadwire SS3
keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab
cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/
up unread tab cycle, tabselectwire
ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab
reopen, tabhistwire ctrl+i session
tab history forward, leaderwire
ctrl+x leader pending layer,
variantwire ctrl+t variant.cycle,
modelcyclewire f2/shift+f2 model.
cycle_recent/reverse, scrollkeywire
session transcript scroll keys,
homeendwire session first/last/last-
user keys, palettewire ctrl+p command
palette, openmenuwire ctrl+o open
menu. Validation is native only:
oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld
segmented run 0 diff; run-file
disabled. The whole-harness native
run exhausts the static 256 MiB heap
arena, so the runner executes the
prior segments plus bgwire/bgwire2
(two 64-case TH_SEGMENT sub-segments,
palettewire precedent) and
concatenates in oracle order. Pty
--script bgwire preset added. Mini
Kit untouched; AJ2 not executed;
nothing added to 25027.

Pastewire wiring landed (TUI107, parent
aa1c530c256a TUI106 bgwire,
cumulative 860, WIP not PASS, native
serial rerun after TUI106, merge
review via muse): segment pastewire,
tui_bin + tui_host orchestration only,
no lib module re-ported, no new
extern, payload/root untouched. Delta:
lib binds prompt.paste to ctrl+v
(tui_keybind.ml:166); the global key
chain after app.exit and before
step_input dispatches Paste_clipboard
with no autocomplete guard
(tui_app.ml:15293-15294); execution is
a bounded clipboard read (2s deadline,
prompt_attach.ml:385) into
apply_clipboard, where an Image
becomes a file chip and Text goes
through apply_paste_text
(resolve_pasted, oversized toast,
attachment chip, plain insert,
tui_app.ml:7425-7479); but SLA ctrl+v
(plain 0x16 and kitty kind1 mods4 code
118/86) fell into the ctrl-continue
route and the bin had no clipboard
source. ThHw gains a pastewire switch
plus clip_text, default off/empty so
every prior entry stays frozen and
prior oracle lines stay byte-identical;
the bin entry and the pastewire script
turn it on (legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift/undo/graphe/wide/shiftab/
ctrltab/alttab/unread/tabselect/
reopen/tabhist/leader/variant/
modelcycle/scrollkey/homeend/palette/
openmenu/bg stay 1). Pastewire on,
ctrl+v (plain 0x16, kitty ESC[118;5u /
ESC[86;5u, colon event forms
ESC[118;5:1u press and ESC[118;5:2u
repeat decode the same, ESC[118;5:3u
release drops) pastes the script clip
table, the fixture clip-text, with no
autocomplete guard (ac-visible ctrl+v
pastes too, ac state untouched by the
insert beyond the prior route, esc hide
then ctrl+v pastes again), labelling
prompt-paste:<byte len> and inserting
through the existing Paste edit step:
selection replaced, cursor after the
insert, shell mode and mid-cursor
inserts keep the edit semantics, a
second ctrl+v inserts again, and no ac
refresh follows (the bracketed-paste
insertion path, disclosed below). The
clip|<text> script injection replaces
the table (empty clears and is the bin
shape; a script-only state rule
disclosed); re-injecting after clearing
arms ctrl+v again. The bin clipboard
input stays empty until its clipboard
face wires, so every bin ctrl+v is the
prompt-paste-empty no-op: no literal
insert, no ac complete, no refresh, ac
state unchanged, and no clipboard read
is spawned (pasting is script/oracle/
native covered only, disclosed). No ac
move, no complete and no refresh on
paste or empty, and the scroll offset
is untouched; the visual goal clears
as for any other key. Palette/open
menu interaction: an open palette
modal-swallows ctrl+v
(command-palette-continue) and an
open menu modal-swallows it
(open-menu-continue), and after either
closes ctrl+v pastes as above; closed
ctrl+p/ctrl+o/ctrl+b keep palette/
open menu/background exactly.
Ctrl+shift ctrl+v (mods 5), ctrl+alt
ctrl+v (mods 6) and super ctrl+v (the
decoder folds super into meta, wire 9
mods 2) keep their existing routes, as
do alt+v (ESC v and kitty mods 2),
plain/shift v, left/right arrows and
ctrl+z/ctrl+r while closed
(terminal.suspend and session.rename
unwired, below). Leader arm/pending
resolves first (ctrl+x arms, leader
pending ctrl+v while closed is
leader-consume and an expired leader
falls through so ctrl+v pastes,
matching the lib global chain order),
ctrl+c keeps the interrupt/clear
route, release events keep
release-drop, mouse/caps/focus/resize/
toast routes are unchanged, and a
drive-phase ctrl+v is drive-consume
while a submit drive runs.
Bracketed-paste state is never
intercepted for ctrl+v (plain ctrl+v
bytes inside paste stay literal and
the decoder pastewire paste guard
keeps kitty ctrl+v plain literal
inside paste, where the kitty CSI path
previously extracted it; shift up/down
and other kitty forms inside paste
keep the prior extraction, disclosed),
bracketed paste after ctrl+v inserts
literally, a split kitty tail waits
in pending while a lone ESC is a
plain Escape immediately (the
following [D bytes then insert
literally; alt split disclosed), plain
chunks flush before the extracted key
so arrival order is kept and a plain
chunk is routed byte by byte against
the live pastewire state (ab ctrl+v cd
inserts ab, pastes, inserts cd;
ctrl+v ctrl+v in one chunk pastes
twice), caps/SGR/paste/kitty/legacy/
fnkey/x10/urxvt/alt/altctrl/keypad/
shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg priority outside
the paste intercept is unchanged, and
line mode never paints, selects, or
copies, as before. Not wired,
disclosed per item: clipboard real
read spawn in the bin (empty until the
clipboard face wires wl-paste/xclip/
xsel/pbpaste and friends with the 2s
deadline; the injected text is taken
as given, plain text only, no mime
negotiation), image clipboard (no
image mime/base64 file chip),
resolve_pasted attachment handling
(no pasted-file/attachment chip, no
SVG/video detection), oversized paste
toast (no size toast), paste folding
thresholds in full (the Paste edit
step inserts plain; the >=3 lines /
>150 utf16 fold, adjacent-chip expand
and [Pasted ~N lines] chip of
th_paste_apply are not triggered by
ctrl+v here), ac refresh after paste
(the bracketed-paste path does not
refresh; a pasted /query does not open
autocomplete here), terminal.suspend
ctrl+z (suspend label route only, no
SIGTSTP), session.rename ctrl+r
(ctrl-continue while closed, no
rename panel), running/bgjobs real
source in the bin (empty/not-running
until the jobs face wires session
status and the background job table;
bare ids only, no kind/title/status/
session binding, dedupe or cap, and
is_running is the injected flag only),
background_all real side effects,
synthetic queued message, footer/
toast paint for the backgrounded
state, diff.page.up ctrl+b in the
diff viewer (ctrl+alt+b keeps the
scrollkey page-up route), recents
real source in the bin (empty until
the recents face wires session.list/
projects/worktrees; bare ids only, no
kind/title/directory/attention/
archived/child/dedupe/recency/cap),
dialog filter input/paint, project ->
worktrees second-level view and
new-worktree dialog, dialog
pageup/pagedown/home/end,
Open_selected real switching side
effects, commands real source in the
bin (empty until the commands face
wires), palette dialog filter input/
paint, command real dispatch side
effects, kphome and kpend keypad
forms, messages real source in the
bin, messages_last_user real
positioning and jump-to-message
offsets, transcript real total/view/
offset source and paint sync in the
bin, diff viewer home/end/first/last,
which-key ctrl+alt+home/end/pageup/
pagedown, session.message.next/
previous and session.message.user.
next/previous (lib default none),
mouse wheel/scrollbar offset sync
with the keyboard offset, models real
source in the bin, recent_rank
persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real
source in the bin, variant.list
dialog, variant preference
persistence, agent.cycle.reverse (lib
default none), ac reverse move,
dialog shift-tab reverse step, agent
color sync and paint agent name,
agents real source in the bin, dialog/
modal ctrl+t, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;
code~, CSI E center, CSI letter forms
with a non-1 first field, private-
marker CSI bodies, super+z and
super+shift+z undo/redo and super+a
Select_all (the decoder folds super
into meta, so super+ctrl+v is the
meta route), legacy 0x1f ctrl+- byte
on its own, alt split across reads,
ESC+NUL plain verbatim, kitty
meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase paste key
poll-consumed while a submit drive
runs, full UAX #29 segmentation,
word-step grapheme classes,
transcript off-screen stitch +
sidebar/tab clip, dialog/tab/
scrollbar/transcript mouse targets
beyond the toast box, edge
autoscroll, host clipboard spawn (no
spawn extern; OSC52 only), editor
real-exec, system theme generation,
save_setting write-back, dialog-
theme-list, theme toggle/ac dispatch,
oklch full migration and the full
token set (subset only). Script
injections disclosed per item: reply|
raw decoder bytes (the pastewire cases
feed real plain/kitty/legacy/SS3
bytes through th_decoder_feed, not
ev| key injection, except the named
ev| forms) plus clip|<text> clipboard
injection and bgjobs|<id,...> jobs
injection and recents|<id,...>
recents injection and cmds|<id,...>
commands injection and
msgs|<id:role:text,...> messages
injection and scroll|<total>,<view>,
<offset>,<sticky> transcript
injection and models|/model| and
variants|/variant| and now|<ms>
leader clock and tabs|/tab|/unread|/
closed|/hist|/histidx| table/current/
stack/history injection and agents|/
agent| and edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/
tfile|/tclear/tdisc and cfg|/tui|/
envc|/mux|/speed|/accel|/show|/
dismiss/activate/tick and tp|
transport settle as bgwire.
Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg semantics
unchanged: caps scheme recorded only,
theme cli.json semantics, focus-in/
resize invalidate, sync/truecolor
disclosure, mouse status facts, enter
1003h + 1015h, selwire OSC52 copy,
scrollwire speed/acceleration,
toastwire queue/overlay, manualwire
right/Ctrl+C copy + selection-key
clear, multiclickwire word/line
selection, themediscwire custom
discovery, builtinwire 32 builtin v1
themes, v2wire opencode-classic +
custom v2 paint subset, widewire
display-width cells, graphewire
grapheme paint/selection/multiclick/
toast, editwire grapheme edit step/
delete, undowire ctrl+-/ctrl+. undo/
redo + ctrl+d Delete, legacywire
legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete
move, visualwire visual-row home/end
+ shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/
CR/LF/TAB/BS decode, keypadwire SS3
keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab
cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/
up unread tab cycle, tabselectwire
ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab
reopen, tabhistwire ctrl+i session
tab history forward, leaderwire
ctrl+x leader pending layer,
variantwire ctrl+t variant.cycle,
modelcyclewire f2/shift+f2 model.
cycle_recent/reverse, scrollkeywire
session transcript scroll keys,
homeendwire session first/last/last-
user keys, palettewire ctrl+p command
palette, openmenuwire ctrl+o open
menu, bgwire ctrl+b session.
background. Validation is native
only: oracle double-run (byte mirror)
+ dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld
segmented run 0 diff; run-file
disabled. The whole-harness native
run exhausts the static 256 MiB heap
arena, so the runner executes the
prior segments plus pastewire/
pastewire2 (two 64-case TH_SEGMENT
sub-segments, palettewire precedent)
and concatenates in oracle order. Pty
--script pastewire preset added. Mini
Kit untouched; AJ2 not executed;
nothing added to 25027.

Dialognavwire wiring landed (TUI108,
parent a8080a389888 TUI107 pastewire,
cumulative 860, WIP not PASS, native
serial rerun after TUI107, merge
review via muse): segment
dialognavwire, tui_bin + tui_host
orchestration only, no lib module
re-ported, no new extern, payload/
root untouched. Delta: lib binds
dialog.select.page_up/page_down/
home/end to pageup/pagedown/home/end
(tui_keybind.ml:221-224) and
tui_dialog step moves the selection
+-10 with out-of-range wrapping to
the opposite end (move: raw < 0 lands
count-1, raw >= count lands 0, not
clamp and not modulo), home sel 0,
end sel count-1; but SLA palette/
open menu open state swallowed
pageup/pagedown/home/end as
command-palette-continue /
open-menu-continue with the selection
unchanged. ThHw gains a dialognav
switch, default off so every prior
entry stays frozen and prior oracle
lines stay byte-identical; the bin
entry and the dialognav script turn
it on (legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift/undo/graphe/wide/shiftab/
ctrltab/alttab/unread/tabselect/
reopen/tabhist/leader/variant/
modelcycle/scrollkey/homeend/palette/
openmenu/bg/pastewire stay 1).
Dialognav on, an open palette or open
menu moves on pageup/pagedown (legacy
ESC[5~/ESC[6~, kitty ESC[57354u /
ESC[57355u, mods1 and colon press/
repeat forms; release drops) by
-/+10 wrapping to the opposite end
over the injected cmds/recents table
(the 3-row fixtures cmd-new/cmd-open/
cmd-quit and recent-a/recent-b/
recent-c, with cmds|/recents|
script-injected long tables, 25 rows
in the page cases, since +-10 wrap
needs a long table to prove; 1/2/10/
11/20/21-row edges, empty entries
skipped, duplicate ids, table replace
while open clamping the selection and
closing on empty as the prior script
rule), home (ESC[H, ESC[7~, ESC[1~,
ESC OH, kitty ESC[57356u) selects the
first row and end (ESC[F, ESC[8~,
ESC[4~, ESC OF, kitty ESC[57357u) the
last, labelling command-palette:<id>
/ open-menu:<id>; esc close keeps the
selection, reopen resets to the first
row, return runs the navigated row,
ctrl+p/n and up/down keep
dialog.select.prev/next interleaved
with page/home/end, and the scroll
offset, ac state, cursor and edit text
are untouched (no ac move, complete
or refresh). The bin cmds/recents
inputs stay empty until their faces
wire, so neither dialog opens in the
bin and dialog nav is unreachable
there: ctrl+p/ctrl+o stay the
command-palette-empty / open-menu-
empty no-ops and closed pageup/
pagedown/home/end keep the scrollkey/
homeend session routes exactly (dialog
nav is script/oracle/native covered
only, disclosed). Shift/ctrl/alt/
ctrl+alt/super pageup/pagedown/home/
end keep their existing routes: open
they stay the modal
command-palette-continue /
open-menu-continue with the selection
unchanged (alt+home/alt+end included,
so no session.first/last-user while a
dialog is open), closed shift/ctrl/
alt page and shift/ctrl home/end are
unchanged and alt+home/alt+end keep
session.first/messages_last_user.
Palette/open menu interaction: the
open dialog modal-swallows ctrl+o/
ctrl+v/ctrl+b/ctrl+t/f2, typing and
backspace (filter input unwired,
below), tab and shift-tab/ctrl+tab,
while ctrl+c keeps the prior
interrupt/clear route and the dialog
stays open; after either closes the
other opens and navigates as above.
Leader arm/pending resolves first
(ctrl+x arms even with a dialog open,
leader pending page/home/end is
leader-consume and an expired leader
falls through so the dialog navigates,
matching the lib chain order), mouse/
caps/focus/resize/toast routes are
unchanged, and a drive-phase page/home
is drive-consume while a submit drive
runs. Bracketed-paste state is never
intercepted for page/home/end (the
existing scrollkey/homeend decoder
paste guards keep legacy/kitty page/
home/end plain literal inside paste,
closed or with a dialog open; other
kitty forms inside paste keep the
prior extraction, disclosed), a split
CSI/kitty tail waits in pending, plain
chunks flush before the extracted key
so arrival order is kept (two pages in
one reply move twice), caps/SGR/paste/
kitty/legacy/fnkey/x10/urxvt/alt/
altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/
tabhist/leader/variant/modelcycle/
scrollkey/homeend/palette/openmenu/
bg/pastewire priority outside the
dialognav intercept is unchanged, and
line mode never paints, selects, or
copies, as before. Not wired,
disclosed per item: cmds real source
in the bin (empty until the commands
face wires; bare ids only, no title/
category/keybind/dedupe/cap), recents
real source in the bin (empty until
the recents face wires session.list/
projects/worktrees; bare ids only, no
kind/title/directory/attention/
archived/child/dedupe/recency/cap),
palette/open menu dialog filter input
and paint (typing/backspace swallowed
as continue, no filter text, no
filtered paint), dialog page/home/end
over the filter-visible subset (page
moves over the whole injected table
here; lib move counts
visible_options), scroll_reveal and
scroll_offset paint sync for the
navigated selection (no reveal/offset
state here), the plugins dialog page
口径 (lib plugins page +-10 clamps
with min/max, unlike the DialogSelect
wrap wired here; plugins dialog
itself unwired), the other dialogs'
page/home/end (models/agents/theme/
sessions/worktrees and every other
dialog.select consumer beyond palette/
open menu), dialog ctrl+c clearing a
non-empty filter before close (ctrl+c
keeps the prior interrupt/clear route
and the dialog stays open here),
dialog backspace/typing filter editing
(swallowed continue), project ->
worktrees second-level view and
new-worktree dialog, Open_selected
real switching side effects, command
real dispatch side effects, clipboard
real read spawn in the bin (empty
until the clipboard face wires
wl-paste/xclip/xsel/pbpaste and
friends with the 2s deadline; plain
text only, no mime negotiation), image
clipboard file chip, resolve_pasted
attachment/SVG/video handling,
oversized paste toast, paste folding
thresholds in full (fold/expand/
[Pasted ~N lines] chip not triggered
by ctrl+v), ac refresh after paste,
terminal.suspend ctrl+z (suspend label
route only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), running/bgjobs real source in
the bin (empty/not-running until the
jobs face; bare ids only, is_running
injected flag only), background_all
real side effects, synthetic queued
message, footer/toast paint,
diff.page.up ctrl+b in the diff
viewer, kphome and kpend keypad
forms, messages real source in the
bin, messages_last_user real
positioning and jump-to-message
offsets, transcript real total/view/
offset source and paint sync in the
bin, diff viewer home/end/first/last,
which-key ctrl+alt+home/end/pageup/
pagedown, session.message.next/
previous and session.message.user.
next/previous (lib default none),
mouse wheel/scrollbar offset sync,
models real source in the bin,
recent_rank persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real
source in the bin, variant.list
dialog, variant preference
persistence, agent.cycle.reverse (lib
default none), ac reverse move,
dialog shift-tab reverse step, agent
color sync and paint agent name,
agents real source in the bin, dialog/
modal ctrl+t, 1005 utf8 mouse (byte
ambiguity with X10, not enabled on
enter), modifyOtherKeys ESC[27;mods;
code~, CSI E center, CSI letter forms
with a non-1 first field, private-
marker CSI bodies, super+z and
super+shift+z undo/redo and super+a
Select_all (the decoder folds super
into meta), legacy 0x1f ctrl+- byte
on its own, alt split across reads,
ESC+NUL plain verbatim, kitty
meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase dialognav key
poll-consumed while a submit drive
runs, full UAX #29 segmentation,
word-step grapheme classes,
transcript off-screen stitch +
sidebar/tab clip, dialog/tab/
scrollbar/transcript mouse targets
beyond the toast box, edge
autoscroll, host clipboard spawn (no
spawn extern; OSC52 only), editor
real-exec, system theme generation,
save_setting write-back, dialog-
theme-list, theme toggle/ac dispatch,
oklch full migration and the full
token set (subset only). Script
injections disclosed per item: reply|
raw decoder bytes (the dialognav
cases feed real legacy/kitty/SS3
bytes through th_decoder_feed, not
ev| key injection, except the named
ev| forms) plus cmds|<id,...>
commands injection and
recents|<id,...> recents injection
(long 25-row tables for page wrap)
and clip|<text> clipboard injection
and bgjobs|<id,...> jobs injection
and msgs|<id:role:text,...> messages
injection and scroll|<total>,<view>,
<offset>,<sticky> transcript
injection and models|/model| and
variants|/variant| and now|<ms>
leader clock and tabs|/tab|/unread|/
closed|/hist|/histidx| table/current/
stack/history injection and agents|/
agent| and edit|<key>/cursor|<n> and
resize|<cols>x<rows> and tdirs|/
tfile|/tclear/tdisc and cfg|/tui|/
envc|/mux|/speed|/accel|/show|/
dismiss/activate/tick and tp|
transport settle as pastewire.
Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire
semantics unchanged: caps scheme
recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse
status facts, enter 1003h + 1015h,
selwire OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire
word/line selection, themediscwire
custom discovery, builtinwire 32
builtin v1 themes, v2wire
opencode-classic + custom v2 paint
subset, widewire display-width cells,
graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme
edit step/delete, undowire ctrl+-/
ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete
move, visualwire visual-row home/end
+ shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/
CR/LF/TAB/BS decode, keypadwire SS3
keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab
cycle, alttabwire alt+down/up session
tab cycle, unreadwire alt+shift+down/
up unread tab cycle, tabselectwire
ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab
reopen, tabhistwire ctrl+i session
tab history forward, leaderwire
ctrl+x leader pending layer,
variantwire ctrl+t variant.cycle,
modelcyclewire f2/shift+f2 model.
cycle_recent/reverse, scrollkeywire
session transcript scroll keys,
homeendwire session first/last/last-
user keys, palettewire ctrl+p command
palette, openmenuwire ctrl+o open
menu, bgwire ctrl+b session.
background, pastewire ctrl+v prompt.
paste. Validation is native only:
oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld
segmented run 0 diff; run-file
disabled. The whole-harness native
run exhausts the static 256 MiB heap
arena, so the runner executes the
prior segments plus dialognavwire/
dialognavwire2 (two 64-case
TH_SEGMENT sub-segments, palettewire
precedent) and concatenates in oracle
order. Pty --script dialognavwire
preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Dialogfilterwire wiring landed (TUI109,
parent c92587f7be41 TUI108 dialognavwire,
cumulative 860, WIP not PASS, native
serial rerun after TUI108, merge
review via muse): segment
dialogfilterwire, tui_bin + tui_host
orchestration only, no lib module
re-ported, no new extern, payload/
root untouched. Delta: lib tui_dialog
step_bound/step (tui_dialog.ml:
1115-1180) edits an open dialog
filter -- plain Char appends,
Backspace drops the last grapheme,
both reset selected 0; ctrl+c with a
non-empty filter clears it and stays
open, with an empty filter it closes
-- and navigation/submit resolve
over visible_options (tui_dialog.ml:
204-262), the filter-visible subset;
but SLA palette/open menu open state
swallowed typing/backspace as
command-palette-continue /
open-menu-continue and ctrl+c kept
the prior interrupt/clear route with
the dialog staying open. ThHw gains
a dialogfilter switch plus pal_filter
/ om_filter state, default off/empty
so every prior entry stays frozen and
prior oracle lines stay byte-identical;
the bin entry and the dialogfilter
script turn it on (legacy/alt/fnkey/
x10/urxvt/altctrl/keypad/visual/
acmove/ctrlshift/undo/graphe/wide/
shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognav stay 1). Dialogfilter on,
an open palette or open menu appends
plain Char text to its filter (plain
bytes 32-126 and whole non-ASCII
codepoints, kitty kind1/kind2 mods 0,
colon press/repeat forms; release
drops), backspace (plain 127 and 8,
kitty ESC[57347u / ESC[127u, kind6
mods 0) drops the last codepoint,
and both reset the selection to 0
over the visible subset, labelling
command-palette-filter:<filter>:<id>
/ open-menu-filter:<filter>:<id>, or
command-palette-nomatch:<filter> /
open-menu-nomatch:<filter> when no
row matches (the dialog stays open;
lib move/submit over zero visible
options is Continue, so nav/page/
home/end/return on a nomatch filter
keep the nomatch label and never
close or run). The visible subset is
fuzzy-lite: case-insensitive
subsequence over the bare id only, in
table order (the injected alpha..nu /
red..cyan tables and cmds|/recents|
long 25-row tables; empty entries
skipped, duplicate ids kept, table
replace while open clamping the
selection into the visible subset,
closing on an emptied table as the
prior script rule, visible-empty
replace staying open nomatch). Ctrl+c
(plain 0x03, kitty mods4 c/C) with a
non-empty filter clears it, resets
the selection and stays open with the
plain command-palette:<id> /
open-menu:<id> label; with an empty
filter it closes (command-palette-
close / open-menu-close). Open resets
filter and selection, esc close and
return run keep the filter in state
until the next open resets it, return
runs the visible-subset selection
(command-palette-run:<id> /
open-menu-run:<id>), and ctrl+p/n,
up/down, pageup/pagedown (+-10 wrap
to the opposite end) and home/end
all act on the visible subset only,
with the scroll offset, ac state,
cursor and edit text untouched (no ac
move, complete or refresh). The bin
cmds/recents inputs stay empty until
their faces wire, so neither dialog
opens in the bin and dialog filter is
unreachable there: ctrl+p/ctrl+o stay
the command-palette-empty / open-menu-
empty no-ops and closed typing,
backspace and ctrl+c keep their prior
routes exactly (dialog filter is
script/oracle/native covered only,
disclosed). Shift/ctrl/alt/ctrl+shift/
ctrl+alt/super Char and modified
backspace keep their existing routes:
open they stay the modal
command-palette-continue /
open-menu-continue with filter and
selection unchanged (ctrl+shift+c and
ctrl+alt+c included, so only plain
ctrl+c clears/closes), closed they are
unchanged. Palette/open menu
interaction: the open dialog still
modal-swallows ctrl+o/ctrl+v/ctrl+b/
ctrl+t/f2, tab and shift-tab/ctrl+tab;
after either closes the other opens
with its own independent filter.
Leader arm/pending resolves first
(ctrl+x arms even with a dialog open,
leader pending typing/backspace/ctrl+c
is leader-consume and an expired
leader falls through so the dialog
edits, matching the lib chain order),
mouse/caps/focus/resize/toast routes
are unchanged, and a drive-phase key
is drive-consume while a submit drive
runs. Bracketed-paste state is never
intercepted for typing/backspace/
ctrl+c (paste text stays plain literal
and never enters the filter, closed
or with a dialog open; other kitty
forms inside paste keep the prior
extraction, disclosed), plain chunks
flush in arrival order (two chars in
one reply append twice), caps/SGR/
paste/kitty/legacy/fnkey/x10/urxvt/
alt/altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/
tabhist/leader/variant/modelcycle/
scrollkey/homeend/palette/openmenu/
bg/pastewire/dialognav priority
outside the dialogfilter intercept is
unchanged, and line mode never paints,
selects, or copies, as before. Not
wired, disclosed per item: cmds real
source in the bin (empty until the
commands face wires; bare ids only, no
title/category/keybind/dedupe/cap) and
cmds paint, recents real source in the
bin (empty until the recents face wires
session.list/projects/worktrees; bare
ids only, no kind/title/directory/
attention/archived/child/dedupe/
recency/cap) and recents paint,
fuzzysort full scoring (lib
visible_options scores title*2 +
category + searchText with a filter
threshold and score ordering; here
only the bare-id case-insensitive
subsequence subset in table order, no
threshold, no score sort, no title/
category/searchText fields),
suggested-duplication (lib Commands
no-filter view duplicates suggested
rows first) and group_order (lib
grouped/flatten category order),
grapheme-cluster deletion in full
(lib drop_last_char deletes one
grapheme cluster; here backspace drops
one codepoint, so combining marks/ZWJ
emoji/flags can split), filter editor
cursor movement and ctrl+w/u/k (and
every other editor key inside the
filter input), filter input paint,
scroll_reveal and scroll_offset paint
sync for the filtered selection (no
reveal/offset state here), the plugins
dialog clamp口径 (lib plugins page
+-10 clamps with min/max, unlike the
DialogSelect wrap; plugins dialog
itself unwired), the other dialogs'
filter (models/agents/theme/sessions/
worktrees and every other
dialog.select consumer beyond palette/
open menu), project -> worktrees
second-level view and new-worktree
dialog, Open_selected real switching
side effects, command real dispatch
side effects, clipboard real read spawn
in the bin (empty until the clipboard
face wires wl-paste/xclip/xsel/pbpaste
and friends with the 2s deadline;
plain text only, no mime negotiation),
image clipboard file chip,
resolve_pasted attachment/SVG/video
handling, oversized paste toast, paste
folding thresholds in full (fold/
expand/[Pasted ~N lines] chip not
triggered by ctrl+v), ac refresh after
paste, terminal.suspend ctrl+z
(suspend label route only, no
SIGTSTP), session.rename ctrl+r (no
rename panel), running/bgjobs real
source in the bin (empty/not-running
until the jobs face; bare ids only,
is_running injected flag only),
background_all real side effects,
synthetic queued message, footer/toast
paint, diff.page.up ctrl+b in the diff
viewer, kphome and kpend keypad forms,
messages real source in the bin,
messages_last_user real positioning and
jump-to-message offsets, transcript
real total/view/offset source and
paint sync in the bin, diff viewer
home/end/first/last, which-key
ctrl+alt+home/end/pageup/pagedown,
session.message.next/previous and
session.message.user.next/previous
(lib default none), mouse wheel/
scrollbar offset sync, models real
source in the bin, recent_rank
persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real
source in the bin, variant.list
dialog, variant preference
persistence, agent.cycle.reverse (lib
default none), ac reverse move, dialog
shift-tab reverse step, agent color
sync and paint agent name, agents real
source in the bin, dialog/modal ctrl+t,
1005 utf8 mouse (byte ambiguity with
X10, not enabled on enter),
modifyOtherKeys ESC[27;mods;code~, CSI
E center, CSI letter forms with a
non-1 first field, private-marker CSI
bodies, super+z and super+shift+z
undo/redo and super+a Select_all (the
decoder folds super into meta), legacy
0x1f ctrl+- byte on its own, alt split
across reads, ESC+NUL plain verbatim,
kitty meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase dialogfilter key
poll-consumed while a submit drive
runs, full UAX #29 segmentation,
word-step grapheme classes, transcript
off-screen stitch + sidebar/tab clip,
dialog/tab/scrollbar/transcript mouse
targets beyond the toast box, edge
autoscroll, host clipboard spawn (no
spawn extern; OSC52 only), editor
real-exec, system theme generation,
save_setting write-back, dialog-theme-
list, theme toggle/ac dispatch, oklch
full migration and the full token set
(subset only). Script injections
disclosed per item: reply| raw decoder
bytes (the dialogfilter cases feed real
plain/legacy/kitty bytes through
th_decoder_feed, not ev| key
injection, except the named ev| forms)
plus cmds|<id,...> commands injection
and recents|<id,...> recents injection
(long 25-row tables for page over the
visible subset) and clip|<text>
clipboard injection and bgjobs|<id,...>
jobs injection and msgs|<id:role:text,
...> messages injection and scroll|
<total>,<view>,<offset>,<sticky>
transcript injection and models|/
model| and variants|/variant| and
now|<ms> leader clock and tabs|/tab|/
unread|/closed|/hist|/histidx| table/
current/stack/history injection and
agents|/agent| and edit|<key>/cursor|
<n> and resize|<cols>x<rows> and
tdirs|/tfile|/tclear/tdisc and cfg|/
tui|/envc|/mux|/speed|/accel|/show|/
dismiss/activate/tick and tp|
transport settle as dialognav.
Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognav semantics unchanged: caps
scheme recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse
status facts, enter 1003h + 1015h,
selwire OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire
word/line selection, themediscwire
custom discovery, builtinwire 32
builtin v1 themes, v2wire
opencode-classic + custom v2 paint
subset, widewire display-width cells,
graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme
edit step/delete, undowire ctrl+-/
ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete move,
visualwire visual-row home/end +
shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/
CR/LF/TAB/BS decode, keypadwire SS3
keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab cycle,
alttabwire alt+down/up session tab
cycle, unreadwire alt+shift+down/up
unread tab cycle, tabselectwire
ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab
reopen, tabhistwire ctrl+i session tab
history forward, leaderwire ctrl+x
leader pending layer, variantwire
ctrl+t variant.cycle, modelcyclewire
f2/shift+f2 model.cycle_recent/reverse,
scrollkeywire session transcript scroll
keys, homeendwire session first/last/
last-user keys, palettewire ctrl+p
command palette, openmenuwire ctrl+o
open menu, bgwire ctrl+b session.
background, pastewire ctrl+v prompt.
paste, dialognavwire dialog page/home/
end. Validation is native only: oracle
double-run (byte mirror) + dump-sa +
build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena, so the
runner executes the prior segments plus
dialogfilterwire/dialogfilterwire2 (two
64-case TH_SEGMENT sub-segments,
palettewire precedent) and concatenates
in oracle order. Pty --script
dialogfilterwire preset added. Mini Kit
untouched; AJ2 not executed; nothing
added to 25027.

Dialoggrapheme wiring landed (TUI110,
parent 135825fc5299 TUI109
dialogfilterwire, cumulative 860, WIP
not PASS, native serial rerun after
TUI109, merge review via muse):
segment dialoggrapheme, tui_bin +
tui_host orchestration only, no lib
module re-ported, no new extern,
payload/root untouched. Delta: lib
tui_dialog drop_last_char
(tui_dialog.ml:1108-1111), called
from the step_bound/step Backspace
branches, deletes one grapheme
cluster from the dialog filter, so
combining marks, ZWJ emoji and
regional-indicator flags do not
split; SLA th_df_drop_last (TUI109)
dropped only the last codepoint.
ThHw gains a dialoggrapheme switch,
default off so every prior entry
stays frozen and prior oracle lines
stay byte-identical; the bin entry
and the dialoggrapheme script turn
it on (dialogfilter/dialognav/
pastewire/bg/openmenu/palette/
homeend/scrollkey/modelcycle/
variant/leader/tabhist/reopen/
tabselect/unread/alttab/ctrltab/
shiftab/wide/graphe/undo/edit/
legacy/alt/fnkey/x10/urxvt/altctrl/
keypad/visual/acmove/ctrlshift stay
1). Dialoggrapheme on, an open
palette or open menu backspace
(plain 127 and 8, kitty ESC[57347u /
ESC[127u, kind6 mods 0) drops the
last grapheme cluster of its filter
by the existing graphewire wrapper
th_graphe_next over th_grapheme_next
(base plus combining/variation-
selector extenders, ZWJ chain
joining the next codepoint,
regional-indicator pairs, and
keycap U+20E3 / skin-tone extenders
joining the cluster), resets the
selection to 0, and labels along
the filter/nomatch state
(command-palette-filter:<filter>:<id>
/ command-palette-nomatch:<filter>
and open-menu likewise; an empty
filter keeps the plain
command-palette:<id> label, nomatch
nav/page/home/end/return stays open
and never closes or runs). Typing,
ctrl+c clear/close, nav/page/home/
end/return over the fuzzy-lite
visible subset, open reset and
esc/run filter retention are exactly
as dialogfilterwire. ASCII and
single-codepoint backspace are
unchanged, closed-state backspace
keeps its prior route, shift/ctrl/
alt+backspace and shift/ctrl/alt
Char keep the modal continue with
filter and selection unchanged,
leader pending is leader-consume and
an expired leader falls through so
the cluster drop edits, bracketed-
paste text stays plain literal and
never enters the filter, and line
mode never paints. The bin cmds/
recents inputs stay empty until
their faces wire, so neither dialog
opens in the bin and the open-state
cluster drop is unreachable there:
ctrl+p/ctrl+o stay the
command-palette-empty / open-menu-
empty no-ops and closed typing,
backspace and ctrl+c keep their
prior routes exactly (dialog
grapheme is script/oracle/native
covered only, disclosed). Not wired,
disclosed per item: cmds real source
in the bin (empty until the commands
face wires; bare ids only, no title/
category/keybind/dedupe/cap) and
cmds paint, recents real source in
the bin (empty until the recents
face wires session.list/projects/
worktrees; bare ids only, no kind/
title/directory/attention/archived/
child/dedupe/recency/cap) and
recents paint, fuzzysort full
scoring (lib visible_options scores
title*2 + category + searchText with
a filter threshold and score
ordering; here only the bare-id
case-insensitive subsequence subset
in table order, no threshold, no
score sort, no title/category/
searchText fields), suggested-
duplication and group_order, full
UAX #29 segmentation beyond the
existing th_graphe_next subset (no
Hangul-jamo / SpacingMark / Prepend /
Indic-virama / tag / full Extend
tables, ZWJ joins any next codepoint
vs lib GB11 pictographic only, so
those clusters can still split),
filter editor cursor movement and
ctrl+w/u/k (lib dialog step has no
such bound; not wired), filter input
paint, scroll_reveal and
scroll_offset paint sync for the
filtered selection, the plugins
dialog clamp (lib plugins page +-10
clamps with min/max, unlike the
DialogSelect wrap; plugins dialog
itself unwired), the other dialogs'
filter/backspace (models/agents/
theme/sessions/worktrees and every
other dialog.select consumer beyond
palette/open menu), project ->
worktrees second-level view and
new-worktree dialog, Open_selected
real switching side effects, command
real dispatch side effects, clipboard
real read spawn in the bin (empty
until the clipboard face wires
wl-paste/xclip/xsel/pbpaste and
friends with the 2s deadline; plain
text only, no mime negotiation),
image clipboard file chip,
resolve_pasted attachment/SVG/video
handling, oversized paste toast,
paste folding thresholds in full
(fold/expand/[Pasted ~N lines] chip
not triggered by ctrl+v), ac refresh
after paste, terminal.suspend ctrl+z
(suspend label route only, no
SIGTSTP), session.rename ctrl+r (no
rename panel), running/bgjobs real
source in the bin (empty/not-running
until the jobs face; bare ids only,
is_running injected flag only),
background_all real side effects,
synthetic queued message, footer/
toast paint, diff.page.up ctrl+b in
the diff viewer, kphome and kpend
keypad forms, messages real source
in the bin, messages_last_user real
positioning and jump-to-message
offsets, transcript real total/view/
offset source and paint sync in the
bin, diff viewer home/end/first/
last, which-key ctrl+alt+home/end/
pageup/pagedown, session.message.
next/previous and session.message.
user.next/previous (lib default
none), mouse wheel/scrollbar offset
sync, models real source in the bin,
recent_rank persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real
source in the bin, variant.list
dialog, variant preference
persistence, agent.cycle.reverse (lib
default none), ac reverse move,
dialog shift-tab reverse step, agent
color sync and paint agent name,
agents real source in the bin,
dialog/modal ctrl+t, 1005 utf8 mouse
(byte ambiguity with X10, not
enabled on enter), modifyOtherKeys
ESC[27;mods;code~, CSI E center, CSI
letter forms with a non-1 first
field, private-marker CSI bodies,
super+z and super+shift+z undo/redo
and super+a Select_all (the decoder
folds super into meta), legacy 0x1f
ctrl+- byte on its own, alt split
across reads, ESC+NUL plain verbatim,
kitty meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase dialoggrapheme
key poll-consumed while a submit
drive runs, word-step grapheme
classes, transcript off-screen stitch
+ sidebar/tab clip, dialog/tab/
scrollbar/transcript mouse targets
beyond the toast box, edge
autoscroll, host clipboard spawn (no
spawn extern; OSC52 only), editor
real-exec, system theme generation,
save_setting write-back, dialog-theme-
list, theme toggle/ac dispatch, oklch
full migration and the full token set
(subset only), session.child composer,
app.clear. Script injections
disclosed per item: reply| raw
decoder bytes (the dialoggrapheme
cases feed real plain/legacy/kitty
bytes through th_decoder_feed, not
ev| key injection, except the named
ev| forms) plus cmds|<id,...>
commands injection and recents|
<id,...> recents injection (long
25-row tables) and clip|<text>
clipboard injection and bgjobs|
<id,...> jobs injection and msgs|
<id:role:text,...> messages
injection and scroll|<total>,<view>,
<offset>,<sticky> transcript
injection and models|/model| and
variants|/variant| and now|<ms>
leader clock and tabs|/tab|/unread|/
closed|/hist|/histidx| table/
current/stack/history injection and
agents|/agent| and edit|<key>/
cursor|<n> and resize|<cols>x<rows>
and tdirs|/tfile|/tclear/tdisc and
cfg|/tui|/envc|/mux|/speed|/accel|/
show|/dismiss/activate/tick and tp|
transport settle as dialogfilterwire.
Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognav/dialogfilter semantics
unchanged: caps scheme recorded only,
theme cli.json semantics, focus-in/
resize invalidate, sync/truecolor
disclosure, mouse status facts, enter
1003h + 1015h, selwire OSC52 copy,
scrollwire speed/acceleration,
toastwire queue/overlay, manualwire
right/Ctrl+C copy + selection-key
clear, multiclickwire word/line
selection, themediscwire custom
discovery, builtinwire 32 builtin v1
themes, v2wire opencode-classic +
custom v2 paint subset, widewire
display-width cells, graphewire
grapheme paint/selection/multiclick/
toast, editwire grapheme edit step/
delete, undowire ctrl+-/ctrl+. undo/
redo + ctrl+d Delete, legacywire
legacy CSI/SS3 key decode, altwire
alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete move,
visualwire visual-row home/end +
shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/
CR/LF/TAB/BS decode, keypadwire SS3
keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab cycle,
alttabwire alt+down/up session tab
cycle, unreadwire alt+shift+down/up
unread tab cycle, tabselectwire
ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab
reopen, tabhistwire ctrl+i session tab
history forward, leaderwire ctrl+x
leader pending layer, variantwire
ctrl+t variant.cycle, modelcyclewire
f2/shift+f2 model.cycle_recent/reverse,
scrollkeywire session transcript scroll
keys, homeendwire session first/last/
last-user keys, palettewire ctrl+p
command palette, openmenuwire ctrl+o
open menu, bgwire ctrl+b session.
background, pastewire ctrl+v prompt.
paste, dialognavwire dialog page/home/
end, dialogfilterwire dialog filter
editing. Validation is native only:
oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld segmented
run 0 diff; run-file disabled. The
whole-harness native run exhausts the
static 256 MiB heap arena, so the
runner executes the prior segments plus
dialoggrapheme/dialoggrapheme2 (two
64-case TH_SEGMENT sub-segments,
palettewire precedent) and concatenates
in oracle order. Pty --script
dialoggrapheme preset added. Mini Kit
untouched; AJ2 not executed; nothing
added to 25027.

Dialogfuzzywire wiring landed (TUI111,
parent d70ac45637e2 TUI110
dialoggrapheme, cumulative 860, WIP
not PASS, native serial rerun after
TUI110, merge review via muse):
segment dialogfuzzywire, tui_bin +
tui_host orchestration only, no lib
module re-ported, no new extern,
payload/root untouched. Delta: lib
tui_dialog visible_options
(tui_dialog.ml:203-262) with a
non-empty filter goes through
visible_scored (:186-196):
fuzzysort.go over title/category/
searchText, scoreFn title*2+category
+searchText, a threshold filter and
best-first ordering, so the first
visible row and nav/page/home/end/
return order follow the score; SLA
th_df_visible kept only the
case-insensitive subsequence subset
over the bare id in table order.
ThHw gains a dialogfuzzy switch,
default off so every prior entry
stays frozen and prior oracle lines
stay byte-identical; the bin entry
and the dialogfuzzywire script turn
it on (dialoggrapheme/dialogfilter/
dialognav/pastewire/bg/openmenu/
palette/homeend/scrollkey/modelcycle/
variant/leader/tabhist/reopen/
tabselect/unread/alttab/ctrltab/
shiftab/wide/graphe/undo/edit/
legacy/alt/fnkey/x10/urxvt/altctrl/
keypad/visual/acmove/ctrlshift stay
1). Dialogfuzzy on, an open palette
or open menu with a non-empty filter
orders its visible subset by an
integer score over the bare id:
subsequence (case-insensitive) stays
the match gate (nomatch unchanged,
the dialog stays open and nav/page/
home/end/return never closes or
runs), then exact +1000, prefix
+500, per matched byte +10,
exact-case byte +1, consecutive-run
+15, word-boundary (start or after
- _ . / space) +20, camel
(lower->upper) +20, internal gap
-2 per byte, first-match offset -1
per byte, extra length -1 per byte;
ties keep stable table order.
Selection resets to 0 on every
filter edit (typing, grapheme-cluster
backspace as dialoggrapheme, ctrl+c
clear), nav/page/home/end/return act
on the scored order only, and labels
follow the filter/nomatch state
(command-palette-filter:<filter>:<id>
/ command-palette-nomatch:<filter>
and open-menu likewise; an empty
filter keeps the plain
command-palette:<id> label and table
order). Open reset and esc/run filter
retention are exactly as
dialogfilterwire. Closed-state
typing, backspace and ctrl+c keep
their prior routes, shift/ctrl/alt
Char and modified backspace keep the
modal continue with filter and
selection unchanged, leader pending
is leader-consume and an expired
leader falls through so the edit and
scored order apply, bracketed-paste
text stays plain literal and never
enters the filter, and line mode
never paints. The bin cmds/recents
inputs stay empty until their faces
wire, so neither dialog opens in the
bin and scored order is unreachable
there: ctrl+p/ctrl+o stay the
command-palette-empty / open-menu-
empty no-ops and closed typing,
backspace and ctrl+c keep their
prior routes exactly (dialog fuzzy
is script/oracle/native covered only,
disclosed). Not wired, disclosed per
item: fuzzysort float full scoring
(lib scores title*2 + category +
searchText as floats with a filter
threshold; here only the bare-id
integer-score subset above, no
threshold, no title/category/
searchText fields or weights, no
accent/diacritic fold, no space-
separated segment scoring, no
fuzzysort heap tie order -- ties are
stable table order), suggested-
duplication and group_order, cmds
real source in the bin (empty until
the commands face wires; bare ids
only, no title/category/keybind/
dedupe/cap) and cmds paint, recents
real source in the bin (empty until
the recents face wires session.list/
projects/worktrees; bare ids only,
no kind/title/directory/attention/
archived/child/dedupe/recency/cap)
and recents paint, scroll_reveal and
scroll_offset paint sync for the
scored selection, the plugins dialog
clamp (lib plugins page +-10 clamps
with min/max, unlike the
DialogSelect wrap; plugins dialog
itself unwired), the other dialogs'
fuzzy/filter (models/agents/theme/
sessions/worktrees and every other
dialog.select consumer beyond
palette/open menu), project ->
worktrees second-level view and
new-worktree dialog, Open_selected
real switching side effects, command
real dispatch side effects, clipboard
real read spawn in the bin (empty
until the clipboard face wires
wl-paste/xclip/xsel/pbpaste and
friends with the 2s deadline; plain
text only, no mime negotiation),
image clipboard file chip,
resolve_pasted attachment/SVG/video
handling, oversized paste toast,
paste folding thresholds in full
(fold/expand/[Pasted ~N lines] chip
not triggered by ctrl+v), ac refresh
after paste, terminal.suspend ctrl+z
(suspend label route only, no
SIGTSTP), session.rename ctrl+r (no
rename panel), session.child
composer, app.clear, running/bgjobs
real source in the bin (empty/not-
running until the jobs face; bare
ids only, is_running injected flag
only), background_all real side
effects, synthetic queued message,
footer/toast paint, diff.page.up
ctrl+b in the diff viewer, kphome and
kpend keypad forms, messages real
source in the bin, messages_last_user
real positioning and jump-to-message
offsets, transcript real total/view/
offset source and paint sync in the
bin, diff viewer home/end/first/
last, which-key ctrl+alt+home/end/
pageup/pagedown, session.message.
next/previous and session.message.
user.next/previous (lib default
none), mouse wheel/scrollbar offset
sync, models real source in the bin,
recent_rank persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real
source in the bin, variant.list
dialog, variant preference
persistence, agent.cycle.reverse (lib
default none), ac reverse move,
dialog shift-tab reverse step, agent
color sync and paint agent name,
agents real source in the bin,
dialog/modal ctrl+t, 1005 utf8 mouse
(byte ambiguity with X10, not
enabled on enter), modifyOtherKeys
ESC[27;mods;code~, CSI E center, CSI
letter forms with a non-1 first
field, private-marker CSI bodies,
super+z and super+shift+z undo/redo
and super+a Select_all (the decoder
folds super into meta), legacy 0x1f
ctrl+- byte on its own, alt split
across reads, ESC+NUL plain verbatim,
kitty meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase dialogfuzzywire
key poll-consumed while a submit
drive runs, full UAX #29 beyond the
th_graphe_next subset, word-step
grapheme classes, transcript
off-screen stitch + sidebar/tab
clip, dialog/tab/scrollbar/transcript
mouse targets beyond the toast box,
edge autoscroll, host clipboard spawn
(no spawn extern; OSC52 only),
editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac
dispatch, oklch full migration and
the full token set (subset only).
Script injections disclosed per item:
reply| raw decoder bytes (the
dialogfuzzywire cases feed real
plain/legacy/kitty bytes through
th_decoder_feed, not ev| key
injection, except the named ev|
forms) plus cmds|<id,...> commands
injection and recents|<id,...>
recents injection (long 25-row
tables) and clip|<text> clipboard
injection and bgjobs|<id,...> jobs
injection and msgs|<id:role:text,...>
messages injection and scroll|
<total>,<view>,<offset>,<sticky>
transcript injection and models|/
model| and variants|/variant| and
now|<ms> leader clock and tabs|/tab|/
unread|/closed|/hist|/histidx| table/
current/stack/history injection and
agents|/agent| and edit|<key>/
cursor|<n> and resize|<cols>x<rows>
and tdirs|/tfile|/tclear/tdisc and
cfg|/tui|/envc|/mux|/speed|/accel|/
show|/dismiss/activate/tick and tp|
transport settle as dialoggrapheme.
Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognav/dialogfilter/dialoggrapheme
semantics unchanged: caps scheme
recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse
status facts, enter 1003h + 1015h,
selwire OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire
word/line selection, themediscwire
custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-
classic + custom v2 paint subset,
widewire display-width cells,
graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme
edit step/delete, undowire ctrl+-/
ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete move,
visualwire visual-row home/end +
shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/
CR/LF/TAB/BS decode, keypadwire SS3
keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab cycle,
alttabwire alt+down/up session tab
cycle, unreadwire alt+shift+down/up
unread tab cycle, tabselectwire
ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab
reopen, tabhistwire ctrl+i session tab
history forward, leaderwire ctrl+x
leader pending layer, variantwire
ctrl+t variant.cycle, modelcyclewire
f2/shift+f2 model.cycle_recent/reverse,
scrollkeywire session transcript scroll
keys, homeendwire session first/last/
last-user keys, palettewire ctrl+p
command palette, openmenuwire ctrl+o
open menu, bgwire ctrl+b session.
background, pastewire ctrl+v prompt.
paste, dialognavwire dialog page/home/
end, dialogfilterwire dialog filter
editing, dialoggrapheme dialog filter
grapheme-cluster backspace. Validation
is native only: oracle double-run (byte
mirror) + dump-sa + build-asm
(SA_NO_INLINE=1, --fn-size-error 5000)
+ as/ld segmented run 0 diff; run-file
disabled. The whole-harness native run
exhausts the static 256 MiB heap arena,
so the runner executes the prior
segments plus dialogfuzzywire/
dialogfuzzywire2 (two 64-case
TH_SEGMENT sub-segments, palettewire
precedent) and concatenates in oracle
order. Pty --script dialogfuzzywire
preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Dialogaccentwire wiring landed
(TUI112, parent 38b07542b618 TUI111
dialogfuzzywire, cumulative 860, WIP
not PASS, native serial rerun after
TUI111, merge review via muse):
segment dialogaccentwire, tui_bin +
tui_host orchestration only, no lib
module re-ported, no new extern,
payload/root untouched. Delta: lib
fuzzy.ml lower_units/prepare_search
(:98-190) remove_accents both the
needle and the target (fuzzy_accents
.ml fold table, combining marks
U+0300..036F dropped) and then
lowercases, so cafe matches an
e-acute id; a needle containing
spaces is trimmed, split on JS
whitespace and deduped, and spaces()
(:375-436) matches each segment
independently -- any segment failing
fails the whole match, out-of-order
segments only cost score, and the
whole string wins when it scores
better. SLA th_df_subseq/th_df_score
were ASCII byte subsequence only:
cafe never matched an accented id
and a space filter needed a literal
space in the id. ThHw gains a
dialogaccent switch, default off so
every prior entry stays frozen and
prior oracle lines stay
byte-identical; the bin entry and
the dialogaccentwire script turn it
on (dialogfuzzy/dialoggrapheme/
dialogfilter/dialognav/pastewire/bg/
openmenu/palette/homeend/scrollkey/
modelcycle/variant/leader/tabhist/
reopen/tabselect/unread/alttab/
ctrltab/shiftab/wide/graphe/undo/
edit/legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift stay 1). Dialogaccent on,
an open palette or open menu first
accent-folds filter and id -- the
fold subset is Latin-1 plus Latin
Extended-A common decompositions,
combining marks U+0300..036F
dropped, sharp-s/ae/oe/o-slash/
d-stroke/l-stroke/eth/thorn/ij/
long-s and friends as single-char
maps, ASCII case preserved because
matching and scoring already
lowercase per byte, so a filter/id
with no accent and no space scores
exactly as dialogfuzzywire -- then
the TUI111 case-insensitive
subsequence gate and integer score
(exact/prefix/consecutive-run/word-
boundary/camel bonuses, gap/length
penalties, stable table order on
ties) run on the folded strings. A
filter containing spaces (space or
tab here) is trimmed, split and
deduped case-insensitively; every
segment must subsequence-hit the
folded id or the row is out (nomatch
unchanged, the dialog stays open and
nav/page/home/end/return never
closes or runs), segment scores sum,
and the whole trimmed filter score
wins when it also hits and scores
higher; an all-space filter has no
segments and keeps table order like
an empty filter. Selection resets
to 0 on every filter edit (typing,
grapheme-cluster backspace as
dialoggrapheme, ctrl+c clear),
nav/page/home/end/return act on the
visible subset only, and labels
follow the filter/nomatch state
(command-palette-filter:<filter>:<id>
/ command-palette-nomatch:<filter>
and open-menu likewise; an empty
filter keeps the plain
command-palette:<id> label and table
order). Open reset and esc/run
filter retention are exactly as
dialogfilterwire. Closed-state
typing, backspace and ctrl+c keep
their prior routes, shift/ctrl/alt
Char and modified backspace keep the
modal continue with filter and
selection unchanged, leader pending
is leader-consume and an expired
leader falls through so the edit and
accent order apply, bracketed-paste
text stays plain literal and never
enters the filter, and line mode
never paints. The bin cmds/recents
inputs stay empty until their faces
wire, so neither dialog opens in the
bin and accent order is unreachable
there: ctrl+p/ctrl+o stay the
command-palette-empty / open-menu-
empty no-ops and closed typing,
backspace and ctrl+c keep their
prior routes exactly (dialog accent
is script/oracle/native covered
only, disclosed). Not wired,
disclosed per item: fuzzysort float
full scoring (lib scores title*2 +
category + searchText as floats with
a filter threshold; here only the
bare-id integer-score subset, no
threshold, no title/category/
searchText fields or weights, no
fuzzysort heap tie order -- ties are
stable table order), the fold table
in full (only the Latin-1 + Latin
Extended-A subset above; Greek,
Cyrillic, CJK, fullwidth and every
other script pass through unfolded,
no compatibility decomposition
beyond the named single-char maps),
JS whitespace in full (only space
and tab split/trim here, no NBSP or
Unicode space separators),
suggested-duplication and
group_order, cmds real source in the
bin (empty until the commands face
wires; bare ids only, no title/
category/keybind/dedupe/cap) and
cmds paint, recents real source in
the bin (empty until the recents
face wires session.list/projects/
worktrees; bare ids only, no kind/
title/directory/attention/archived/
child/dedupe/recency/cap) and
recents paint, scroll_reveal and
scroll_offset paint sync for the
accent selection, the plugins dialog
clamp (lib plugins page +-10 clamps
with min/max, unlike the
DialogSelect wrap; plugins dialog
itself unwired), the other dialogs'
fuzzy/filter/accent (models/agents/
theme/sessions/worktrees and every
other dialog.select consumer beyond
palette/open menu), project ->
worktrees second-level view and
new-worktree dialog, Open_selected
real switching side effects, command
real dispatch side effects, clipboard
real read spawn in the bin (empty
until the clipboard face wires
wl-paste/xclip/xsel/pbpaste and
friends with the 2s deadline; plain
text only, no mime negotiation),
image clipboard file chip,
resolve_pasted attachment/SVG/video
handling, oversized paste toast,
paste folding thresholds in full
(fold/expand/[Pasted ~N lines] chip
not triggered by ctrl+v), ac refresh
after paste, terminal.suspend ctrl+z
(suspend label route only, no
SIGTSTP), session.rename ctrl+r (no
rename panel), session.child
composer, app.clear, running/bgjobs
real source in the bin (empty/not-
running until the jobs face; bare
ids only, is_running injected flag
only), background_all real side
effects, synthetic queued message,
footer/toast paint, diff.page.up
ctrl+b in the diff viewer, kphome
and kpend keypad forms, messages
real source in the bin,
messages_last_user real positioning
and jump-to-message offsets,
transcript real total/view/offset
source and paint sync in the bin,
diff viewer home/end/first/last,
which-key ctrl+alt+home/end/pageup/
pagedown, session.message.next/
previous and session.message.user.
next/previous (lib default none),
mouse wheel/scrollbar offset sync,
models real source in the bin,
recent_rank persistence and ordering,
model.cycle_favorite and
model.cycle_favorite_reverse (lib
default none), model.list dialog,
provider switching side effects and
Model_selected sync, dialog/modal
f2/shift+f2, model variants real
source in the bin, variant.list
dialog, variant preference
persistence, agent.cycle.reverse (lib
default none), ac reverse move,
dialog shift-tab reverse step, agent
color sync and paint agent name,
agents real source in the bin,
dialog/modal ctrl+t, 1005 utf8 mouse
(byte ambiguity with X10, not
enabled on enter), modifyOtherKeys
ESC[27;mods;code~, CSI E center, CSI
letter forms with a non-1 first
field, private-marker CSI bodies,
super+z and super+shift+z undo/redo
and super+a Select_all (the decoder
folds super into meta), legacy 0x1f
ctrl+- byte on its own, alt split
across reads, ESC+NUL plain verbatim,
kitty meta+shift a/e select variants,
pasted/mentions/files chip snapshot
restore, drive-phase dialogaccentwire
key poll-consumed while a submit
drive runs, full UAX #29 beyond the
th_graphe_next subset, word-step
grapheme classes, transcript
off-screen stitch + sidebar/tab
clip, dialog/tab/scrollbar/transcript
mouse targets beyond the toast box,
edge autoscroll, host clipboard spawn
(no spawn extern; OSC52 only),
editor real-exec, system theme
generation, save_setting write-back,
dialog-theme-list, theme toggle/ac
dispatch, oklch full migration and
the full token set (subset only).
Script injections disclosed per item:
reply| raw decoder bytes (the
dialogaccentwire cases feed real
plain/legacy/kitty bytes through
th_decoder_feed, not ev| key
injection, except the named ev|
forms) plus cmds|<id,...> commands
injection and recents|<id,...>
recents injection (long 25-row
accented tables) and clip|<text>
clipboard injection and bgjobs|
<id,...> jobs injection and msgs|
<id:role:text,...> messages
injection and scroll|<total>,<view>,
<offset>,<sticky> transcript
injection and models|/model| and
variants|/variant| and now|<ms>
leader clock and tabs|/tab|/unread|/
closed|/hist|/histidx| table/
current/stack/history injection and
agents|/agent| and edit|<key>/
cursor|<n> and resize|<cols>x<rows>
and tdirs|/tfile|/tclear/tdisc and
cfg|/tui|/envc|/mux|/speed|/accel|/
show|/dismiss/activate/tick and tp|
transport settle as dialogfuzzywire.
Caps/theme/paint/settle/mouse/
selection/scroll/toast/manual/
multiclick/themedisc/builtin/v2/wide/
graphe/edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognav/dialogfilter/dialoggrapheme/
dialogfuzzy semantics unchanged: caps
scheme recorded only, theme cli.json
semantics, focus-in/resize invalidate,
sync/truecolor disclosure, mouse
status facts, enter 1003h + 1015h,
selwire OSC52 copy, scrollwire speed/
acceleration, toastwire queue/overlay,
manualwire right/Ctrl+C copy +
selection-key clear, multiclickwire
word/line selection, themediscwire
custom discovery, builtinwire 32
builtin v1 themes, v2wire opencode-
classic + custom v2 paint subset,
widewire display-width cells,
graphewire grapheme paint/selection/
multiclick/toast, editwire grapheme
edit step/delete, undowire ctrl+-/
ctrl+. undo/redo + ctrl+d Delete,
legacywire legacy CSI/SS3 key decode,
altwire alt/meta ESC-prefix decode,
ctrlshiftwire ctrl+shift select/
delete-line + ctrl letter lowercasing,
acmovewire ctrl+p/n autocomplete move,
visualwire visual-row home/end +
shift+up/down select, fnkeywire
F13-F20/linux/SS3 key decode, x10wire
legacy X10 mouse decode, urxvt 1015
mouse decode, altctrlwire ESC+ctrl/
CR/LF/TAB/BS decode, keypadwire SS3
keypad operator/enter decode,
shiftabwire shift-tab agent.cycle,
ctrltabwire ctrl+tab session tab cycle,
alttabwire alt+down/up session tab
cycle, unreadwire alt+shift+down/up
unread tab cycle, tabselectwire
ctrl+digit session tab select,
reopenwire ctrl+shift+t session tab
reopen, tabhistwire ctrl+i session tab
history forward, leaderwire ctrl+x
leader pending layer, variantwire
ctrl+t variant.cycle, modelcyclewire
f2/shift+f2 model.cycle_recent/reverse,
scrollkeywire session transcript scroll
keys, homeendwire session first/last/
last-user keys, palettewire ctrl+p
command palette, openmenuwire ctrl+o
open menu, bgwire ctrl+b session.
background, pastewire ctrl+v prompt.
paste, dialognavwire dialog page/home/
end, dialogfilterwire dialog filter
editing, dialoggrapheme dialog filter
grapheme-cluster backspace,
dialogfuzzywire dialog filter scored
order. Validation is native only:
oracle double-run (byte mirror) +
dump-sa + build-asm (SA_NO_INLINE=1,
--fn-size-error 5000) + as/ld
segmented run 0 diff; run-file
disabled. The whole-harness native
run exhausts the static 256 MiB heap
arena, so the runner executes the
prior segments plus dialogaccentwire/
dialogaccentwire2 (two 64-case
TH_SEGMENT sub-segments, palettewire
precedent) and concatenates in oracle
order. Pty --script dialogaccentwire
preset added. Mini Kit untouched; AJ2
not executed; nothing added to 25027.

Dialoggroupwire wiring landed
(TUI113, parent 1234f3c0ce03 TUI112
dialogaccentwire, cumulative 860, WIP
not PASS, native serial rerun after
TUI112, merge review via muse):
segment dialoggroupwire, tui_bin +
tui_host orchestration only, no lib
module re-ported, no new extern,
payload/root untouched. Delta: lib
tui_dialog.ml group_order (:111-125)
orders categories first-seen with
items keeping order within a
category, and visible_options
(:203-262) with an empty filter
shows, for Commands, Suggested
duplicated rows first in stable rank
order (session.list 0, session.new 1,
model.list 2, provider.connect 3,
opencode.settings 4, other 5; value
prefixed suggested:, category
Suggested), then the grouped full
table with setting: rows and Session
session: rows removed; a non-empty
filter flattens to the scored order.
SLA cmds/recents were bare id csv
only, empty filter table order
straight out, no category/suggested
fields. ThHw gains a dialoggroup
switch, default off so every prior
entry stays frozen and prior oracle
lines stay byte-identical; the bin
entry and the dialoggroupwire script
turn it on (dialogaccent/dialogfuzzy/
dialoggrapheme/dialogfilter/dialognav/
pastewire/bg/openmenu/palette/homeend/
scrollkey/modelcycle/variant/leader/
tabhist/reopen/tabselect/unread/
alttab/ctrltab/shiftab/wide/graphe/
undo/edit/legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/ctrlshift
stay 1). Script cmds|/recents|
entries encode id@Category with a
trailing !suggested marker; bare ids
stay compatible (empty category, not
suggested, last @ splits so an id may
contain @). Dialoggroup on, palette
empty filter visible is the Suggested
rows in rank order followed by
group_order of the table minus
setting: rows and Session session:
rows (a suggested setting:/session:
row still duplicates into Suggested;
a table whose rows are all removed
opens with zero visible, label
command-palette-empty, nav/run stay
open on the empty label, esc closes),
sel 0 on open, nav/page/home/end act
on that order, return labels
command-palette-run:<id> with the
suggested: prefix stripped. A
non-empty filter (including the
all-space and space-segment forms)
keeps the TUI111/112 scored order
over the bare ids, no Suggested
duplication, setting:/session: rows
reachable again; clearing the filter
(ctrl+c or backspace to empty)
restores the Suggested/grouped order
at sel 0. Open menu empty filter is
group_order only (lib Sessions kind:
no duplication, no setting:/session:
removal, a !suggested marker only
strips), non-empty filter likewise
scored over bare ids. Labels keep
command-palette:<id> /
command-palette-filter:<f>:<id> /
command-palette-nomatch:<f> and
open-menu likewise, suggested rows
labelled suggested:<id> in the
empty-filter state. Closed typing/
backspace/ctrl+c, shift/ctrl/alt Char
and modified backspace (modal
continue), leader pending
leader-consume, leader expiry
fallthrough, paste literal never
entering the filter and line mode
never painting keep prior routes.
The bin cmds/recents tables stay
empty, so neither dialog opens there
and grouped order is unreachable in
the bin: ctrl+p/ctrl+o stay the empty
no-ops (no complete, no refresh, ac
unchanged, no literal), closed
typing/backspace/ctrl+c unchanged;
grouped order is script/oracle/native
only. Not wired, disclosed per item:
cmds real source in bin (empty until
commands face; script id@Category/
!suggested encoding only, no real
title/category/keybind/suggested
fields, dedupe or cap) and cmds
paint (category headers, Suggested
section, scroll_reveal/scroll_offset
sync), recents real source in bin
(empty until recents face; encoding
only, no kind/title/directory/
attention/archived/child/dedupe/
recency/cap) and recents paint,
suggested real command set (rank ids
only, suggested flag injected),
fuzzysort float full scoring/
threshold/title/category/searchText
weights (bare-id integer-score subset
only), fold table in full (Latin-1 +
Latin Extended-A subset only), JS
whitespace in full (space/tab only),
fuzzysort heap tie order (stable
table order), plugins dialog clamp
(lib plugins +-10 clamp vs
DialogSelect wrap; plugins dialog
unwired), other dialogs group/filter
(models/agents/theme/sessions/
worktrees etc), project->worktrees
second-level view and new-worktree
dialog, Open_selected real switching
side effects, command real dispatch
side effects, clipboard real read
spawn in bin (empty until clipboard
face, 2s deadline, mime negotiation),
image clipboard file chip,
resolve_pasted attachment/SVG/video,
oversized paste toast, paste folding
thresholds full, ac refresh after
paste, terminal.suspend ctrl+z
(suspend label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real source
in bin (empty/not-running until jobs
face), background_all real side
effects, synthetic queued message,
footer/toast paint, diff.page.up
ctrl+b, kphome/kpend, msgs real
source in bin, messages_last_user
real positioning, jump-to-message
offsets, transcript real total/view/
offset and paint sync in bin, diff
home/end/first/last, which-key
ctrl+alt+home/end/page,
session.message.next/previous and
user.next/previous (lib none), mouse
wheel/scrollbar offset sync, models
real source in bin, recent_rank
persistence, model.favorite,
model.list dialog, provider switching
side effects/Model_selected, dialog
f2, model variants real source in
bin, variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse move,
dialog shift-tab reverse step, agent
color sync/paint agent name, agents
real source in bin, dialog ctrl+t,
1005 utf8 mouse, modifyOtherKeys, CSI
E/non-1 first field, private-marker
bodies, super+z/super+shift+z undo/
redo and super+a Select_all (decoder
folds super into meta), legacy 0x1f
alone, alt split across reads,
ESC+NUL plain, kitty meta+shift
select, chip snapshot, drive-phase
dialoggroupwire poll-consumed, full
UAX29 beyond th_graphe_next subset,
word grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript mouse
targets, edge autoscroll, clipboard
spawn OSC52 only, editor real-exec,
system theme, save_setting,
dialog-theme-list, theme toggle/ac,
oklch full, script injections reply|
raw decoder bytes + cmds|/recents|
long grouped tables + clip| + bgjobs|
+ msgs| + scroll| + models|/model| +
variants|/variant| + now| + tabs|/
tab|/unread|/closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/tdisc
+ cfg|/tui|/envc|/mux|/speed|/accel|/
show|/dismiss/activate/tick + tp|;
caps scheme recorded only, theme
cli.json semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52, scroll/
toast/manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad/
shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire kept; validation
native only run-file disabled, oracle
prior byte-identical cmp prefix,
double-run identical, dump-sa fn peak
<=5000 over5000 0, build-asm
SA_NO_INLINE=1 as/ld segmented prior+
dialoggroupwire/dialoggroupwire2 (two
64-case sub-segments, palettewire
heap-arena precedent) concatenated
0diff rc0, whole-harness heap arena
256MiB exhausts disclosed, local VM
build-asm exceeds runner 600s timeout
so native leg rerun manually same
params longer timeout disclosed, pty
--script dialoggroupwire self-test
rc0, real-bin pty closed routes
unchanged (grouped order script/
oracle/native only, bin empty
disclosed), gen.py idempotent
double-run no extra diff; toolchain
ocaml-sci-merge c2ad753 test_sla/main
build-asm SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched, not
added to 25027; WIP not PASS
cumulative 860 native pending bear
serial rerun after TUI112, merge
review via muse.

Dialogfieldwire wiring landed
(TUI114, parent e7afc1aee88b TUI113
dialoggroupwire, cumulative 860, WIP
not PASS, native serial rerun after
TUI113, merge review via muse):
segment dialogfieldwire, tui_bin +
tui_host orchestration only, no lib
module re-ported, no new extern,
payload/root untouched. Delta: lib
tui_dialog.ml visible_scored
(:186-196) fuzzysort.go keys [title;
category; search_text], scoreFn
title*2+category+searchText,
threshold filter_threshold, item
fields (:17-38); SLA th_df_score/
th_df_visible scored only the bare
id, category only grouped and title/
searchText did not exist, so a filter
hitting a field but not the id was
visible in lib and nomatch in SLA.
ThHw gains a dialogfield switch,
default off so every prior entry
stays frozen and prior oracle lines
stay byte-identical; the bin entry
and the dialogfieldwire script turn
it on (dialoggroup/dialogaccent/
dialogfuzzy/dialoggrapheme/
dialogfilter/dialognav/pastewire/bg/
openmenu/palette/homeend/scrollkey/
modelcycle/variant/leader/tabhist/
reopen/tabselect/unread/alttab/
ctrltab/shiftab/wide/graphe/undo/
edit/legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift stay 1). Script cmds|/
recents| entries extend to
id@Category^Title^SearchText with a
trailing !suggested marker stripped
first; the last @ in the head splits
id/category (an id may contain @), ^
absent means title=id and empty
search, an empty title segment also
means title=id, the search segment
is everything after the second ^ and
may contain ^, and bare / id@Category
entries stay compatible. Dialogfield
on, a non-empty filter scores every
row 2*score(title)+score(category)+
score(search) with the TUI112 accent
fold + space segments per field
(each segment must hit that field,
segment scores sum, the whole
trimmed string wins when better; a
field the segment set does not hit
contributes 0, any one field hitting
admits the row, the id itself is not
a field unless the title defaults to
it, and an all-space filter returns
bare ids in table order), ties keep
stable table order, sel resets 0 on
edit, nav/page/home/end/return act
on the visible subset, labels keep
command-palette-filter:<f>:<id> /
command-palette-nomatch:<f> and
open-menu likewise, and return stays
the bare id with the suggested:
prefix stripped as TUI113. An empty
filter strips the ^ field segments
(the !suggested marker is kept) and
keeps the TUI113 Suggested/
group_order unchanged, so category
never contains ^Title; clearing the
filter restores that order at sel 0.
Closed typing/backspace/ctrl+c,
shift/ctrl/alt Char and modified
backspace (modal continue), leader
pending leader-consume, leader
expiry fallthrough, paste literal
never entering the filter and line
mode never painting keep prior
routes. The bin cmds/recents tables
stay empty, so neither dialog opens
there and field scoring is
unreachable in the bin: ctrl+p/
ctrl+o stay the empty no-ops (no
complete, no refresh, ac unchanged,
no literal), closed typing/backspace/
ctrl+c unchanged; field scoring is
script/oracle/native only. Not
wired, disclosed per item: cmds real
source in bin (empty until commands
face; script id@Category^Title^
SearchText/!suggested encoding only,
no real title/category/searchText/
keybind/suggested fields, dedupe or
cap) and cmds paint (title/category
headers, Suggested section,
scroll_reveal/scroll_offset sync),
recents real source in bin (empty
until recents face; encoding only,
no kind/title/directory/attention/
archived/child/dedupe/recency/cap)
and recents paint, suggested real
command set (rank ids only,
suggested flag injected), fuzzysort
float full scoring/threshold/heap
tie order (integer title*2+category+
search subset only, no threshold,
stable table order), fold table in
full (Latin-1 + Latin Extended-A
subset only), JS whitespace in full
(space/tab only), disabled rows,
current initial sel, scroll_reveal/
offset paint, plugins dialog clamp
(lib plugins +-10 clamp vs
DialogSelect wrap; plugins dialog
unwired), other dialogs field/filter
(models/agents/theme/sessions/
worktrees etc), project->worktrees
second-level view and new-worktree
dialog, Open_selected real switching
side effects, command real dispatch
side effects, clipboard real read
spawn in bin (empty until clipboard
face, 2s deadline, mime
negotiation), image clipboard file
chip, resolve_pasted attachment/SVG/
video, oversized paste toast, paste
folding thresholds full, ac refresh
after paste, terminal.suspend ctrl+z
(suspend label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin (empty/not-running
until jobs face), background_all
real side effects, synthetic queued
message, footer/toast paint,
diff.page.up ctrl+b, kphome/kpend,
msgs real source in bin,
messages_last_user real positioning,
jump-to-message offsets, transcript
real total/view/offset and paint
sync in bin, diff home/end/first/
last, which-key ctrl+alt+home/end/
page, session.message.next/previous
and user.next/previous (lib none),
mouse wheel/scrollbar offset sync,
models real source in bin,
recent_rank persistence,
model.favorite, model.list dialog,
provider switching side effects/
Model_selected, dialog f2, model
variants real source in bin,
variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse move,
dialog shift-tab reverse step, agent
color sync/paint agent name, agents
real source in bin, dialog ctrl+t,
1005 utf8 mouse, modifyOtherKeys,
CSI E/non-1 first field, private-
marker bodies, super+z/super+shift+z
undo/redo and super+a Select_all
(decoder folds super into meta),
legacy 0x1f alone, alt split across
reads, ESC+NUL plain, kitty
meta+shift select, chip snapshot,
drive-phase dialogfieldwire poll-
consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only, editor
real-exec, system theme, save_setting,
dialog-theme-list, theme toggle/ac,
oklch full, script injections reply|
raw decoder bytes + cmds|/recents|
long field tables + clip| + bgjobs|
+ msgs| + scroll| + models|/model| +
variants|/variant| + now| + tabs|/
tab|/unread|/closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/tdisc
+ cfg|/tui|/envc|/mux|/speed|/accel|/
show|/dismiss/activate/tick + tp|;
caps scheme recorded only, theme
cli.json semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52, scroll/
toast/manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad/
shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire
kept; validation native only
run-file disabled, oracle prior
byte-identical cmp prefix, double-
run identical, dump-sa fn peak
<=5000 over5000 0, build-asm
SA_NO_INLINE=1 as/ld segmented prior+
dialogfieldwire/dialogfieldwire2
(two 64-case sub-segments,
palettewire heap-arena precedent)
concatenated 0diff rc0, whole-harness
heap arena 256MiB exhausts disclosed,
local VM build-asm exceeds runner
600s timeout so native leg rerun
manually same params longer timeout
disclosed, pty --script
dialogfieldwire self-test rc0, real-
bin pty closed routes unchanged
(field scoring script/oracle/native
only, bin empty disclosed), gen.py
idempotent double-run no extra diff;
toolchain ocaml-sci-merge c2ad753
test_sla/main build-asm SA_STD_PATH
sci_local; video_generation dirty
kept out, oracle .cmo churn excluded,
AJ2 untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending bear
serial rerun after TUI113, merge
review via muse.

Dialogstatewire wiring landed
(TUI115, parent c10e55d24641 TUI114
dialogfieldwire, cumulative 860, WIP
not PASS, native serial rerun after
TUI114, merge review via muse):
segment dialogstatewire, tui_bin +
tui_host orchestration only, no lib
module re-ported, no new extern,
payload/root untouched. Delta: lib
tui_dialog.ml create (:127-146)
removes disabled rows first and the
initial selected is the index of
current in group_order(enabled)
(no current / no hit = 0);
visible_options (:203-204) runs over
enabled only for both the empty
filter (Suggested duplicates too)
and the scored filter; step /
step_bound (:1139-1148, :1154-1172)
reset selected = 0 on typing,
backspace and ctrl+c filter clear.
SLA pal_sel/om_sel were always 0 on
open and the script encoding had no
disabled/current fields. ThHw gains
a dialogstate switch, default off
so every prior entry stays frozen
and prior oracle lines stay
byte-identical; the bin entry and
the dialogstatewire script turn it
on (dialogfield/dialoggroup/
dialogaccent/dialogfuzzy/
dialoggrapheme/dialogfilter/
dialognav/pastewire/bg/openmenu/
palette/homeend/scrollkey/
modelcycle/variant/leader/tabhist/
reopen/tabselect/unread/alttab/
ctrltab/shiftab/wide/graphe/undo/
edit/legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift stay 1). Script cmds|/
recents| entries gain trailing
!disabled / !current markers,
combinable with !suggested in any
order (repeated trailing markers
strip, a marker not at the tail
stays field text); bare,
id@Category and id@Category^Title^
SearchText stay compatible.
Dialogstate on, disabled rows are
removed before every visible
computation: empty-filter Suggested/
group_order, non-empty field-scored
order (2*title+category+search,
TUI112 accent fold + space segments
per field) and the all-space table
order only ever see enabled rows,
so nav/page/home/end/return act on
the enabled subset and labels keep
command-palette-filter:<f>:<id> /
command-palette-nomatch:<f> and
open-menu likewise, return stays the
bare id with the suggested: prefix
stripped as TUI113; an all-disabled
table opens with the empty label,
stays open, typing is nomatch,
ctrl+c clear returns to the empty
label and esc closes. Open sets sel
to the group_order(enabled) index
of the first current row in table
order (Suggested duplicates and
setting:/Session session: removal
not counted, exactly the lib create
index; the open label clamps into
the visible list as lib
selected_option does, move wraps,
run clamps, duplicate ids keep row
identity); no current, or the first
current row disabled, means sel 0,
and later current rows are ignored.
Filter typing/backspace and ctrl+c
clear reset sel 0 and clearing the
filter restores the empty-filter
order at sel 0 (lib step口径,
current not restored). Closed
typing/backspace/ctrl+c, shift/ctrl/
alt Char and modified backspace
(modal continue), leader pending
leader-consume, leader expiry
fallthrough, paste literal never
entering the filter and line mode
never painting keep prior routes.
The bin cmds/recents tables stay
empty, so neither dialog opens
there and disabled/current are
unreachable in the bin: ctrl+p/
ctrl+o stay the empty no-ops (no
complete, no refresh, ac unchanged,
no literal), closed typing/backspace/
ctrl+c unchanged; disabled/current
are script/oracle/native only. Not
wired, disclosed per item: cmds real
source in bin (empty until commands
face; script id@Category^Title^
SearchText plus !suggested/
!disabled/!current encoding only,
no real title/category/searchText/
keybind/suggested/disabled/current
fields, dedupe or cap) and cmds
paint (title/category headers,
Suggested section, current marker,
scroll_reveal/scroll_offset sync),
recents real source in bin (empty
until recents face; encoding only,
no kind/title/directory/attention/
archived/child/disabled/current/
dedupe/recency/cap) and recents
paint (current marker included),
suggested real command set (rank ids
only, suggested flag injected),
disabled/current real fields and
sources (flags injected only),
current marker paint, fuzzysort
float full scoring/threshold/heap
tie order (integer title*2+category+
search subset only, no threshold,
stable table order), fold table in
full (Latin-1 + Latin Extended-A
subset only), JS whitespace in full
(space/tab only), scroll_reveal/
offset paint (navigated/centered
initial current included), plugins
dialog clamp (lib plugins +-10 clamp
vs DialogSelect wrap; plugins dialog
unwired), other dialogs state/field/
filter (models/agents/theme/
sessions/worktrees etc),
project->worktrees second-level view
and new-worktree dialog,
Open_selected real switching side
effects, command real dispatch side
effects, clipboard real read spawn
in bin (empty until clipboard face,
2s deadline, mime negotiation),
image clipboard file chip,
resolve_pasted attachment/SVG/video,
oversized paste toast, paste folding
thresholds full, ac refresh after
paste, terminal.suspend ctrl+z
(suspend label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin (empty/not-running
until jobs face), background_all
real side effects, synthetic queued
message, footer/toast paint,
diff.page.up ctrl+b, kphome/kpend,
msgs real source in bin,
messages_last_user real positioning,
jump-to-message offsets, transcript
real total/view/offset and paint
sync in bin, diff home/end/first/
last, which-key ctrl+alt+home/end/
page, session.message.next/previous
and user.next/previous (lib none),
mouse wheel/scrollbar offset sync,
models real source in bin,
recent_rank persistence,
model.favorite, model.list dialog,
provider switching side effects/
Model_selected, dialog f2, model
variants real source in bin,
variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse move,
dialog shift-tab reverse step, agent
color sync/paint agent name, agents
real source in bin, dialog ctrl+t,
1005 utf8 mouse, modifyOtherKeys,
CSI E/non-1 first field, private-
marker bodies, super+z/super+shift+z
undo/redo and super+a Select_all
(decoder folds super into meta),
legacy 0x1f alone, alt split across
reads, ESC+NUL plain, kitty
meta+shift select, chip snapshot,
drive-phase dialogstatewire poll-
consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only, editor
real-exec, system theme, save_setting,
dialog-theme-list, theme toggle/ac,
oklch full, script injections reply|
raw decoder bytes + cmds|/recents|
long state tables + clip| + bgjobs|
+ msgs| + scroll| + models|/model| +
variants|/variant| + now| + tabs|/
tab|/unread|/closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/tdisc
+ cfg|/tui|/envc|/mux|/speed|/accel|/
show|/dismiss/activate/tick + tp|;
caps scheme recorded only, theme
cli.json semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52, scroll/
toast/manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad/
shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire kept; validation
native only run-file disabled,
oracle prior byte-identical cmp
prefix, double-run identical,
dump-sa fn peak <=5000 over5000 0,
build-asm SA_NO_INLINE=1 as/ld
segmented prior+dialogstatewire/
dialogstatewire2 (two 64-case
sub-segments, palettewire heap-arena
precedent) concatenated 0diff rc0,
whole-harness heap arena 256MiB
exhausts disclosed, local VM
build-asm exceeds runner 600s
timeout so native leg rerun manually
same params longer timeout
disclosed, pty --script
dialogstatewire self-test rc0, real-
bin pty closed routes unchanged
(disabled/current script/oracle/
native only, bin empty disclosed),
gen.py idempotent double-run no
extra diff; toolchain ocaml-sci-merge
c2ad753 test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched, not
added to 25027; WIP not PASS
cumulative 860 native pending bear
serial rerun after TUI114, merge
review via muse.

Dialogskipwire wiring landed
(TUI116, parent 9307caed703b TUI115
dialogstatewire, cumulative 860, WIP
not PASS, native serial rerun after
TUI115, merge review via muse):
segment dialogskipwire, tui_bin +
tui_host orchestration only, no lib
module re-ported, no new extern,
payload/root untouched. Delta: lib
tui_dialog.ml create (:127-133) takes
skip_filter / render_filter;
visible_options (:208) with
skip_filter or not render_filter is
always ordered(enabled), ignoring the
filter; step/step_bound typing/
backspace only edit the filter when
render_filter, ctrl+c clears a
non-empty filter first. Real
consumers tui_app.ml:2156 (flat +
skip_filter), tui_dialogs.ml:117/183
(render_filter false), tui_wiring.ml:
2547/2594/2604, connect.ml:458. SLA
palette/openmenu were always
filterable, no skip/nofilter mode.
ThHw gains a dialogskip switch,
default off so every prior entry
stays frozen and prior oracle lines
stay byte-identical; the bin entry
and the dialogskipwire script turn it
on (dialogstate/dialogfield/
dialoggroup/dialogaccent/dialogfuzzy/
dialoggrapheme/dialogfilter/
dialognav/pastewire/bg/openmenu/
palette/homeend/scrollkey/
modelcycle/variant/leader/tabhist/
reopen/tabselect/unread/alttab/
ctrltab/shiftab/wide/graphe/undo/
edit/legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift stay 1). Script gains
cmdmode|/recmode| mode lines
skip|nofilter|filter (absent or any
other value = filter, old scripts
compatible), acting on palette/
openmenu independently and
persisting across open/close within a
script. Skip: typing/backspace edit
the filter (sel reset 0, grapheme
drop kept) but visible stays the
empty-filter order (Suggested/
group_order, disabled/current along
TUI113-115), ctrl+c clears a
non-empty filter and stays open,
closes on empty; labels keep the
filter text with the full-order row.
Nofilter: typing/backspace are full
no-ops (filter and sel unchanged,
current initial sel preserved),
ctrl+c closes directly even with a
filter carried over from a mode
switch. Both modes nav/page/home/
end/return/esc act on the full
table, nomatch unreachable
(all-disabled still opens empty,
stays open, esc closes). Filter mode
is prior. Closed typing/backspace/
ctrl+c, shift/ctrl/alt Char and
modified backspace (modal continue),
leader pending leader-consume, leader
expiry fallthrough, paste literal
never entering the filter and line
mode never painting keep prior
routes. The bin cmds/recents tables
stay empty and modes stay filter
there, so neither dialog opens and
skip/nofilter are unreachable in the
bin: ctrl+p/ctrl+o stay the empty
no-ops (no complete, no refresh, ac
unchanged, no literal), closed
typing/backspace/ctrl+c unchanged;
modes are script/oracle/native only.
Not wired, disclosed per item: cmds
real source in bin (empty until
commands face; script encoding only,
no real title/category/searchText/
keybind/suggested/disabled/current/
mode fields, dedupe or cap) and cmds
paint (title/category headers,
Suggested section, current marker,
filter input box show/hide,
search_in_title, scroll_reveal/
scroll_offset sync), recents real
source in bin (empty until recents
face; encoding only, no kind/title/
directory/attention/archived/child/
disabled/current/mode/dedupe/
recency/cap) and recents paint,
mode real fields and sources (flags
injected only), flat:true order,
hide_list/buttons/footer, suggested
real command set, disabled/current
real fields, current marker paint,
fuzzysort float full scoring/
threshold/heap tie order (integer
subset only), fold table in full,
JS whitespace in full, scroll_reveal/
offset paint, plugins dialog clamp,
other dialogs mode/state/field/filter
(models/agents/theme/sessions/
worktrees etc), project->worktrees
second-level view and new-worktree
dialog, Open_selected real switching
side effects, command real dispatch
side effects, clipboard real read
spawn in bin, image clipboard file
chip, resolve_pasted attachment/SVG/
video, oversized paste toast, paste
folding thresholds full, ac refresh
after paste, terminal.suspend ctrl+z
(suspend label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all real
side effects, synthetic queued
message, footer/toast paint,
diff.page.up ctrl+b, kphome/kpend,
msgs real source in bin,
messages_last_user real positioning,
jump-to-message offsets, transcript
real total/view/offset and paint
sync in bin, diff home/end/first/
last, which-key ctrl+alt+home/end/
page, session.message.next/previous
and user.next/previous (lib none),
mouse wheel/scrollbar offset sync,
models real source in bin,
recent_rank persistence,
model.favorite, model.list dialog,
provider switching side effects/
Model_selected, dialog f2, model
variants real source in bin,
variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse move,
dialog shift-tab reverse step, agent
color sync/paint agent name, agents
real source in bin, dialog ctrl+t,
1005 utf8 mouse, modifyOtherKeys,
CSI E/non-1 first field, private-
marker bodies, super+z/super+shift+z
undo/redo and super+a Select_all
(decoder folds super into meta),
legacy 0x1f alone, alt split across
reads, ESC+NUL plain, kitty
meta+shift select, chip snapshot,
drive-phase dialogskipwire poll-
consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only, editor
real-exec, system theme, save_setting,
dialog-theme-list, theme toggle/ac,
oklch full, script injections reply|
raw decoder bytes + cmds|/recents|
long state tables + cmdmode|/
recmode| mode lines + clip| +
bgjobs| + msgs| + scroll| + models|/
model| + variants|/variant| + now| +
tabs|/tab|/unread|/closed|/hist|/
histidx| + agents|/agent| + edit|/
cursor|/resize| + tdirs|/tfile|/
tclear/tdisc + cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/
activate/tick + tp|; caps scheme
recorded only, theme cli.json
semantics, focus/resize invalidate,
sync/truecolor disclosure, mouse
status, enter 1003h+1015h, selwire
OSC52, scroll/toast/manual/
multiclick/themedisc/builtin/v2/
wide/graphe/edit/undo/legacy/alt/
ctrlshift/acmove/visual/fnkey/x10/
urxvt/altctrl/keypad/shiftab/
ctrltab/alttab/unread/tabselect/
reopen/tabhist/leader/variant/
modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire/dialogstatewire kept;
validation native only run-file
disabled, oracle prior byte-identical
cmp prefix, double-run identical,
dump-sa fn peak <=5000 over5000 0,
build-asm SA_NO_INLINE=1 as/ld
segmented prior+dialogskipwire/
dialogskipwire2/dialogskipwire3/
dialogskipwire4 (four 32-case
sub-segments; the 64-case segment
heap-segfaulted at case 40 locally,
palettewire heap-arena precedent)
concatenated 0diff rc0,
whole-harness heap arena 256MiB
exhausts disclosed, local VM
build-asm exceeds runner 600s
timeout so native leg rerun manually
same params longer timeout
disclosed, pty --script
dialogskipwire self-test rc0, real-
bin pty closed routes unchanged
(modes script/oracle/native only, bin
empty disclosed), gen.py idempotent
double-run no extra diff; toolchain
ocaml-sci-merge c2ad753 test_sla/main
build-asm SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched, not
added to 25027; WIP not PASS
cumulative 860 native pending bear
serial rerun after TUI115, merge
review via muse.

Dialogorderwire wiring landed
(TUI117, parent 958fe0e968a2 TUI116
dialogskipwire, cumulative 860, WIP
not PASS, native serial rerun after
TUI116, merge review via muse):
segment dialogorderwire, tui_bin +
tui_host orchestration only, no lib
module re-ported, no new extern,
payload/root untouched. Delta: lib
tui_dialog.ml visible_options
(:203-208): skip_filter or not
render_filter is ordered(enabled) --
group_order(enabled) over the full
table, no Suggested duplicates, no
setting:/Session session: removal;
ordered is the table order when flat
and the filter is non-empty, else
group_order. Real consumers
tui_app.ml:2156 diff_base (flat +
skip_filter), palette create flat:true
and filter_threshold 0.7. SLA TUI116
skip/nofilter visible was the
empty-filter order (Suggested
duplicates plus setting/session
removal) and hw had no flat field.
ThHw gains a dialogorder switch,
default off so every prior entry
stays frozen and prior oracle lines
stay byte-identical; the bin entry
and the dialogorderwire script turn
it on (dialogskip/dialogstate/
dialogfield/dialoggroup/dialogaccent/
dialogfuzzy/dialoggrapheme/
dialogfilter/dialognav/pastewire/bg/
openmenu/palette/homeend/scrollkey/
modelcycle/variant/leader/tabhist/
reopen/tabselect/unread/alttab/
ctrltab/shiftab/wide/graphe/undo/
edit/legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift stay 1). Script gains
cmdflat|/recflat| lines on|off
(absent or any other value = off, old
scripts compatible), acting on
palette/openmenu independently and
persisting across open/close within a
script. Dialogorder on, skip/nofilter
visible is ordered(enabled): flat off
or filter empty is group_order over
the enabled rows (disabled removed
and current initial sel along TUI115,
return stays the bare id, no
suggested: rows, setting: and
Session session: rows reachable),
flat on with a non-empty filter (skip
typing, or a filter carried into
nofilter by a mode switch) is the
enabled table order; clearing the
filter returns to group_order. Filter
mode is prior (scored order, empty
filter Suggested/group_order), flat
ignored there. Closed typing/
backspace/ctrl+c, shift/ctrl/alt Char
and modified backspace (modal
continue), leader pending
leader-consume, leader expiry
fallthrough, paste literal never
entering the filter and line mode
never painting keep prior routes. The
bin cmds/recents tables stay empty,
modes stay filter and flat stays off
there, so neither dialog opens and
order/flat are unreachable in the
bin: ctrl+p/ctrl+o stay the empty
no-ops (no complete, no refresh, ac
unchanged, no literal), closed
typing/backspace/ctrl+c unchanged;
order/flat are script/oracle/native
only. Not wired, disclosed per item:
cmds real source in bin (empty until
commands face; script encoding only,
no real title/category/searchText/
keybind/suggested/disabled/current/
mode/flat fields, dedupe or cap) and
cmds paint (title/category headers,
Suggested section, current marker,
filter input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/scroll_offset
sync), recents real source in bin
(empty until recents face; encoding
only, no kind/title/directory/
attention/archived/child/disabled/
current/mode/flat/dedupe/recency/
cap) and recents paint, flat/mode
real fields and sources (flags
injected only), filter_threshold 0.7
float full scoring, hide_list/
buttons/footer, suggested real
command set, disabled/current real
fields, current marker paint,
fuzzysort float full scoring/
threshold/heap tie order (integer
subset only), fold table in full, JS
whitespace in full, scroll_reveal/
offset paint, plugins dialog clamp,
other dialogs order/mode/state/field/
filter (models/agents/theme/sessions/
worktrees etc), project->worktrees
second-level view and new-worktree
dialog, Open_selected real switching
side effects, command real dispatch
side effects, clipboard real read
spawn in bin, image clipboard file
chip, resolve_pasted attachment/SVG/
video, oversized paste toast, paste
folding thresholds full, ac refresh
after paste, terminal.suspend ctrl+z
(suspend label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all real
side effects, synthetic queued
message, footer/toast paint,
diff.page.up ctrl+b, kphome/kpend,
msgs real source in bin,
messages_last_user real positioning,
jump-to-message offsets, transcript
real total/view/offset and paint
sync in bin, diff home/end/first/
last, which-key ctrl+alt+home/end/
page, session.message.next/previous
and user.next/previous (lib none),
mouse wheel/scrollbar offset sync,
models real source in bin,
recent_rank persistence,
model.favorite, model.list dialog,
provider switching side effects/
Model_selected, dialog f2, model
variants real source in bin,
variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse move,
dialog shift-tab reverse step, agent
color sync/paint agent name, agents
real source in bin, dialog ctrl+t,
1005 utf8 mouse, modifyOtherKeys,
CSI E/non-1 first field, private-
marker bodies, super+z/super+shift+z
undo/redo and super+a Select_all
(decoder folds super into meta),
legacy 0x1f alone, alt split across
reads, ESC+NUL plain, kitty
meta+shift select, chip snapshot,
drive-phase dialogorderwire poll-
consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only, editor
real-exec, system theme, save_setting,
dialog-theme-list, theme toggle/ac,
oklch full, script injections reply|
raw decoder bytes + cmds|/recents|
long state tables + cmdmode|/
recmode| mode lines + cmdflat|/
recflat| flat lines + clip| + bgjobs|
+ msgs| + scroll| + models|/model| +
variants|/variant| + now| + tabs|/
tab|/unread|/closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/tdisc
+ cfg|/tui|/envc|/mux|/speed|/accel|/
show|/dismiss/activate/tick + tp|;
caps scheme recorded only, theme
cli.json semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52, scroll/
toast/manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad/
shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire/dialogstatewire/
dialogskipwire kept; validation
native only run-file disabled, oracle
prior byte-identical cmp prefix,
double-run identical, dump-sa fn peak
<=5000 over5000 0, build-asm
SA_NO_INLINE=1 as/ld segmented prior+
dialogorderwire/dialogorderwire2/
dialogorderwire3/dialogorderwire4
(four 32-case sub-segments, TUI116
heap-segfault precedent) concatenated
0diff rc0, whole-harness heap arena
256MiB exhausts disclosed, local VM
build-asm exceeds runner 600s timeout
so native leg rerun manually same
params longer timeout disclosed, pty
--script dialogorderwire self-test
rc0, real-bin pty closed routes
unchanged (order/flat script/oracle/
native only, bin empty disclosed),
gen.py idempotent double-run no extra
diff; toolchain ocaml-sci-merge
c2ad753 test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched, not
added to 25027; WIP not PASS
cumulative 860 native pending bear
serial rerun after TUI116, merge
review via muse.

Dialogthresholdwire wiring landed
(TUI118, parent f0d178b9b33b TUI117
dialogorderwire, cumulative 860, WIP
not PASS, native serial rerun after
TUI117, merge review via muse):
segment dialogthresholdwire, tui_bin +
tui_host orchestration only, no lib
module re-ported, no new extern,
payload/root untouched. Delta: lib
tui_dialog.ml visible_scored
(:186-196) is Fuzzy.go with
threshold=filter_threshold, keys
[title; category; search_text],
scoreFn title*2+category+searchText,
needle lowercase_ascii; palette
create (:619-620) flat:true +
filter_threshold 0.7 +
search_in_title:true, other dialogs
default 0.0; fuzzy.ml go (:522-594)
denormalizes the threshold and only
totals >= threshold enter the heap,
heap order out. SLA dialog filter was
the TUI111-114 integer subset (no
threshold, no float full, stable
table-order ties), so weak hits the
lib drops at 0.7 stayed visible.
tui_host already carries the full
fuzzysort port th_fz_go (ac uses
threshold 0, score_fn kind dispatch)
and the oracle carries Fuzzy, both
reused; kind 8 is the dialog scoreFn.
ThHw gains a dialogthreshold switch,
default off so every prior entry
stays frozen and prior oracle lines
stay byte-identical; the bin entry
and the dialogthresholdwire script
turn it on (dialogorder/dialogskip/
dialogstate/dialogfield/dialoggroup/
dialogaccent/dialogfuzzy/
dialoggrapheme/dialogfilter/
dialognav/pastewire/bg/openmenu/
palette/homeend/scrollkey/
modelcycle/variant/leader/tabhist/
reopen/tabselect/unread/alttab/
ctrltab/shiftab/wide/graphe/undo/
edit/legacy/alt/fnkey/x10/urxvt/
altctrl/keypad/visual/acmove/
ctrlshift stay 1). Script gains
cmdthr|/recthr| threshold lines
(absent = palette 0.7 / openmenu 0
along lib, old scripts compatible,
acting on palette/openmenu
independently and persisting across
open/close within a script; a value
that is not a plain decimal keeps the
previous threshold). Dialogthreshold
on, a non-empty filter in filter mode
is th_fz_go(lowercase_ascii filter,
enabled rows' title/category/
searchText keys, threshold, kind 8 =
2*k0+k1+k2) heap order, disabled
removed first along TUI115, sel reset
0 on filter edits, nav/page/home/end/
return act on the visible subset,
nomatch/empty labels prior, return
stays the bare id. Empty filter
Suggested/group_order and skip/
nofilter ordered(enabled) are prior,
flat ignored in filter mode. Closed
typing/backspace/ctrl+c, shift/ctrl/
alt Char and modified backspace
(modal continue), leader pending
leader-consume, leader expiry
fallthrough, paste literal never
entering the filter and line mode
never painting keep prior routes. The
bin cmds/recents tables stay empty,
thresholds stay palette 0.7 /
openmenu 0 there, so neither dialog
opens and threshold is unreachable in
the bin: ctrl+p/ctrl+o stay the empty
no-ops (no complete, no refresh, ac
unchanged, no literal), closed
typing/backspace/ctrl+c unchanged;
threshold is script/oracle/native
only. Not wired, disclosed per item:
cmds real source in bin (empty until
commands face; script encoding only,
no real title/category/searchText/
keybind/suggested/disabled/current/
mode/flat/threshold fields, dedupe
or cap) and
cmds paint (title/category headers,
Suggested section, current marker,
filter input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/scroll_offset
sync), recents real source in bin
(empty until recents face; encoding
only, no kind/title/directory/
attention/archived/child/disabled/
current/mode/flat/threshold/dedupe/
recency/
cap) and recents paint, flat/mode/threshold
real fields and sources (flags
injected only), search_in_title
paint, hide_list/
buttons/footer, suggested real
command set, disabled/current real
fields, current marker paint,
fuzzysort accents table vs the
TUI112 fold subset caliber in the
integer path, fold table in full, JS
whitespace in full, scroll_reveal/
offset paint, plugins dialog clamp,
other dialogs order/mode/state/field/
filter/threshold (models kind
title/search_description + favorite
priority order, agents/theme/
sessions/
worktrees etc), project->worktrees
second-level view and new-worktree
dialog, Open_selected real switching
side effects, command real dispatch
side effects, clipboard real read
spawn in bin, image clipboard file
chip, resolve_pasted attachment/SVG/
video, oversized paste toast, paste
folding thresholds full, ac refresh
after paste, terminal.suspend ctrl+z
(suspend label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all real
side effects, synthetic queued
message, footer/toast paint,
diff.page.up ctrl+b, kphome/kpend,
msgs real source in bin,
messages_last_user real positioning,
jump-to-message offsets, transcript
real total/view/offset and paint
sync in bin, diff home/end/first/
last, which-key ctrl+alt+home/end/
page, session.message.next/previous
and user.next/previous (lib none),
mouse wheel/scrollbar offset sync,
models real source in bin,
recent_rank persistence,
model.favorite, model.list dialog,
provider switching side effects/
Model_selected, dialog f2, model
variants real source in bin,
variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse move,
dialog shift-tab reverse step, agent
color sync/paint agent name, agents
real source in bin, dialog ctrl+t,
1005 utf8 mouse, modifyOtherKeys,
CSI E/non-1 first field, private-
marker bodies, super+z/super+shift+z
undo/redo and super+a Select_all
(decoder folds super into meta),
legacy 0x1f alone, alt split across
reads, ESC+NUL plain, kitty
meta+shift select, chip snapshot,
drive-phase dialogthresholdwire
poll-
consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only, editor
real-exec, system theme, save_setting,
dialog-theme-list, theme toggle/ac,
oklch full, script injections reply|
raw decoder bytes + cmds|/recents|
long state tables + cmdmode|/
recmode| mode lines + cmdflat|/
recflat| flat lines + cmdthr|/
recthr| threshold lines + clip| +
bgjobs|
+ msgs| + scroll| + models|/model| +
variants|/variant| + now| + tabs|/
tab|/unread|/closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/tdisc
+ cfg|/tui|/envc|/mux|/speed|/accel|/
show|/dismiss/activate/tick + tp|;
caps scheme recorded only, theme
cli.json semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52, scroll/
toast/manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/visual/
fnkey/x10/urxvt/altctrl/keypad/
shiftab/ctrltab/alttab/unread/
tabselect/reopen/tabhist/leader/
variant/modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire/dialogstatewire/
dialogskipwire/dialogorderwire
kept; validation
native only run-file disabled, oracle
prior byte-identical cmp prefix,
double-run identical, dump-sa fn peak
<=5000 over5000 0, build-asm
SA_NO_INLINE=1 as/ld segmented prior+
dialogthresholdwire..8 (eight
16-case sub-segments; the 32-case
segment heap-segfaulted at its
case 26 locally, TUI116
heap-segfault precedent) concatenated
0diff rc0, whole-harness heap arena
256MiB exhausts disclosed, local VM
build-asm exceeds runner 600s timeout
so native leg rerun manually same
params longer timeout disclosed, pty
--script dialogthresholdwire
self-test
rc0, real-bin pty closed routes
unchanged (threshold script/oracle/native
only, bin empty disclosed),
gen.py idempotent double-run no extra
diff; toolchain ocaml-sci-merge
c2ad753 test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched, not
added to 25027; WIP not PASS
cumulative 860 native pending bear
serial rerun after TUI117, merge
review via muse.

Dialogmodelwire wiring landed
(TUI119, parent 38bb0dac04b0 TUI118
dialogthresholdwire, cumulative
860, WIP not PASS, native serial
rerun after TUI118, merge review
via muse): segment
dialogmodelwire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib tui_dialog.ml
visible_options (:244-262):
kind=Model with a non-empty
filter is Fuzzy.go over keys
[title; search_description]
(title only when the dialog title
is "Free models"), scoreFn = sum
of the normalized key scores,
threshold=filter_threshold, heap
order then a stable sort putting
favorites (footer="*") first; an
empty filter for Model/Agent/
Sessions is ordered(enabled) over
the full table (no Suggested
duplicates, no setting:/Session
session: removal). SLA palette/
openmenu were always the Commands
caliber (TUI113-118) with no
kind/favorite fields. ThHw gains
a dialogmodel switch, default off
so every prior entry stays frozen
and prior oracle lines stay
byte-identical; the bin entry and
the dialogmodelwire script turn it
on (dialogthreshold/dialogorder/
dialogskip/dialogstate/
dialogfield/dialoggroup/
dialogaccent/dialogfuzzy/
dialoggrapheme/dialogfilter/
dialognav/pastewire/bg/openmenu/
palette/homeend/scrollkey/
modelcycle/variant/leader/
tabhist/reopen/tabselect/unread/
alttab/ctrltab/shiftab/wide/
graphe/undo/edit/legacy/alt/
fnkey/x10/urxvt/altctrl/keypad/
visual/acmove/ctrlshift stay 1).
Script gains cmdkind|/reckind|
lines commands|model|modelfree
(absent or any other value =
commands, old scripts compatible,
acting on palette/openmenu
independently and persisting
across open/close within a
script) and entries gain a
trailing !favorite marker
(combinable with !suggested/
!disabled/!current in any order,
stripped with the other markers;
the ^SearchText segment reads as
search_description for model
kinds). Dialogmodel on, a model
kind with an empty filter is
ordered(enabled) via TUI117
(group_order, flat along TUI117,
disabled/current along TUI115,
setting:/session: rows reachable,
no suggested: rows); a non-empty
filter is th_fz_go(lowercase_ascii
filter, title/search_description
keys (title only modelfree),
threshold along cmdthr/recthr,
kind 9 = sum) heap order with
favorites stable-first, disabled
removed first, sel reset 0 on
filter edits, nav/page/home/end/
return act on the visible subset,
nomatch/empty labels prior,
return stays the bare id.
Commands kind, skip/nofilter
ordered(enabled), closed typing/
backspace/ctrl+c, shift/ctrl/alt
Char and modified backspace
(modal continue), leader pending
leader-consume, leader expiry
fallthrough, paste literal never
entering the filter and line mode
never painting keep prior routes.
The bin cmds/recents tables stay
empty and kinds stay commands
there, so neither dialog opens
and kind/favorite are unreachable
in the bin: ctrl+p/ctrl+o stay
the empty no-ops (no complete, no
refresh, ac unchanged, no
literal), closed typing/
backspace/ctrl+c unchanged; kind
is script/oracle/native only. Not
wired, disclosed per item: cmds
real source in bin (empty until
commands face; script encoding
only, no real title/category/
searchText/search_description/
keybind/suggested/disabled/
current/favorite/kind/mode/flat/
threshold fields, dedupe or cap)
and cmds paint (title/category
headers, Suggested section,
current/favorite markers, filter
input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/
scroll_offset sync), recents real
source in bin (empty until
recents face; encoding only, no
kind/title/directory/attention/
archived/child/disabled/current/
favorite/mode/flat/threshold/
dedupe/recency/cap) and recents
paint, models real source in bin,
kind/favorite/search_description
real fields and sources (flags
injected only), model.list real
opening key and Model_selected
side effects, ctrl+f favorite
toggle / ctrl+a connect footer
actions, Favorites/Recent
grouping construction order
(favorite_rank/recent_rank/
preferred free), Agent/Sessions
kinds, flat/mode/threshold real
fields and sources, search_in_
title paint, hide_list/buttons/
footer, suggested real command
set, disabled/current real
fields, current marker paint,
fuzzysort accents table vs the
TUI112 fold subset caliber in
the integer path, fold table in
full, JS whitespace in full,
scroll_reveal/offset paint,
plugins dialog clamp, other
dialogs kind/order/mode/state/
field/filter/threshold (agents/
theme/sessions/worktrees etc),
project->worktrees second-level
view and new-worktree dialog,
Open_selected real switching
side effects, command real
dispatch side effects, clipboard
real read spawn in bin, image
clipboard file chip,
resolve_pasted attachment/SVG/
video, oversized paste toast,
paste folding thresholds full,
ac refresh after paste,
terminal.suspend ctrl+z (suspend
label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, diff.page.up ctrl+b,
kphome/kpend, msgs real source
in bin, messages_last_user real
positioning, jump-to-message
offsets, transcript real total/
view/offset and paint sync in
bin, diff home/end/first/last,
which-key ctrl+alt+home/end/
page, session.message.next/
previous and user.next/previous
(lib none), mouse wheel/
scrollbar offset sync,
recent_rank persistence,
model.favorite, model.list
dialog, provider switching side
effects/Model_selected, dialog
f2, model variants real source
in bin, variant.list dialog,
variant preference persistence,
agent.cycle.reverse, ac reverse
move, dialog shift-tab reverse
step, agent color sync/paint
agent name, agents real source
in bin, dialog ctrl+t, 1005
utf8 mouse, modifyOtherKeys, CSI
E/non-1 first field, private-
marker bodies, super+z/super+
shift+z undo/redo and super+a
Select_all (decoder folds super
into meta), legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
dialogmodelwire poll-consumed,
full UAX29 beyond th_graphe_next
subset, word grapheme,
transcript stitch/clip, dialog/
tab/scrollbar/transcript mouse
targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, system theme,
save_setting, dialog-theme-list,
theme toggle/ac, oklch full,
script injections reply| raw
decoder bytes + cmds|/recents|
long state tables + cmdmode|/
recmode| mode lines + cmdflat|/
recflat| flat lines + cmdthr|/
recthr| threshold lines +
cmdkind|/reckind| kind lines +
clip| + bgjobs| + msgs| +
scroll| + models|/model| +
variants|/variant| + now| +
tabs|/tab|/unread|/closed|/
hist|/histidx| + agents|/agent|
+ edit|/cursor|/resize| +
tdirs|/tfile|/tclear/tdisc +
cfg|/tui|/envc|/mux|/speed|/
accel|/show|/dismiss/activate/
tick + tp|; caps scheme recorded
only, theme cli.json semantics,
focus/resize invalidate, sync/
truecolor disclosure, mouse
status, enter 1003h+1015h,
selwire OSC52, scroll/toast/
manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/
undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/
altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/
tabhist/leader/variant/
modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire/dialogstatewire/
dialogskipwire/dialogorderwire/
dialogthresholdwire kept;
validation native only run-file
disabled, oracle prior
byte-identical cmp prefix,
double-run identical, dump-sa fn
peak <=5000 over5000 0,
build-asm SA_NO_INLINE=1 as/ld
segmented prior+dialogmodelwire
..8 (eight 16-case sub-segments,
TUI118 heap-segfault precedent)
concatenated 0diff rc0, whole-
harness heap arena 256MiB
exhausts disclosed, local VM
build-asm exceeds runner 600s
timeout so native leg rerun
manually same params longer
timeout disclosed, pty --script
dialogmodelwire self-test rc0,
real-bin pty closed routes
unchanged (kind script/oracle/
native only, bin empty
disclosed), gen.py idempotent
double-run no extra diff;
toolchain ocaml-sci-merge
c2ad753 test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending
bear serial rerun after TUI118,
merge review via muse.

Dialogkindwire wiring landed
(TUI120, parent da1df15eb7f3
TUI119 dialogmodelwire, cumulative
860, WIP not PASS, native serial
rerun after TUI119, merge review
via muse): segment dialogkindwire,
tui_bin + tui_host orchestration
only, no lib module re-ported, no
new extern, payload/root
untouched. Delta: lib
tui_dialog.ml kind Commands|Model|
Agent|Sessions (:14),
visible_options (:212-262): an
empty filter for Model|Agent|
Sessions is ordered(enabled) over
the full table (no Suggested
duplicates, no setting:/Session
session: removal); a non-empty
filter is Model-only special
(title/search_description sum,
favorites first, TUI119) while
Agent/Sessions fall to
visible_scored (:186-196):
Fuzzy.go keys [title; category;
search_text], scoreFn
title*2+category+searchText,
threshold=filter_threshold, heap
order, no favorite priority. SLA
palette/openmenu kinds were
commands|model|modelfree only
(TUI119). ThHw gains a dialogkind
switch, default off so every prior
entry stays frozen and prior
oracle lines stay byte-identical;
the bin entry and the
dialogkindwire script turn it on
(dialogmodel/dialogthreshold/
dialogorder/dialogskip/dialogstate/
dialogfield/dialoggroup/
dialogaccent/dialogfuzzy/
dialoggrapheme/dialogfilter/
dialognav/pastewire/bg/openmenu/
palette/homeend/scrollkey/
modelcycle/variant/leader/
tabhist/reopen/tabselect/unread/
alttab/ctrltab/shiftab/wide/
graphe/undo/edit/legacy/alt/
fnkey/x10/urxvt/altctrl/keypad/
visual/acmove/ctrlshift stay 1,
trace appends dialogkind one
digit). Script cmdkind|/reckind|
lines extend to agent|sessions
(absent or any other value =
commands, old scripts compatible,
acting on palette/openmenu
independently and persisting
across open/close within a
script). Dialogkind on, an
agent/sessions kind with an empty
filter is ordered(enabled) via
TUI117 (group_order, flat along
TUI117, disabled/current along
TUI115, setting:/session: rows
reachable, no suggested: rows); a
non-empty filter is
th_fz_go(lowercase_ascii filter,
title/category/searchText keys,
threshold along cmdthr/recthr,
kind 8 = 2*k0+k1+k2) heap order,
disabled removed first, sel reset
0 on filter edits, nav/page/home/
end/return act on the visible
subset, nomatch/empty labels
prior, return stays the bare id.
Commands/model/modelfree kinds,
skip/nofilter ordered(enabled),
closed typing/backspace/ctrl+c,
shift/ctrl/alt Char and modified
backspace (modal continue), leader
pending leader-consume, leader
expiry fallthrough, paste literal
never entering the filter and line
mode never painting keep prior
routes. The bin cmds/recents
tables stay empty and kinds stay
commands there, so neither dialog
opens and kind is unreachable in
the bin: ctrl+p/ctrl+o stay the
empty no-ops (no complete, no
refresh, ac unchanged, no
literal), closed typing/
backspace/ctrl+c unchanged; kind
is script/oracle/native only. Not
wired, disclosed per item: agents
real source in bin and sessions
real source in bin (empty until
their faces; script encoding only,
no real title/category/searchText/
kind fields, dedupe or cap) and
agents/sessions paint (title/
category headers, current marker,
filter input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/scroll_offset
sync), kind real fields and
sources (flags injected only),
agent.list real opening key and
Agent_selected side effects,
session.list real opening key and
Session_selected side effects,
sessions footer scope and
pin/unpin ctrl+f footer action,
model ctrl+f favorite toggle /
ctrl+a connect footer actions,
Favorites/Recent grouping
construction order (favorite_rank/
recent_rank/preferred free), fold
table in full, fuzzysort accents
table vs the TUI112 fold subset
caliber in the integer path, JS
whitespace in full, scroll_reveal/
offset paint, plugins dialog
clamp, other dialogs kind/order/
mode/state/field/filter/threshold
(theme/worktrees etc), project->
worktrees second-level view and
new-worktree dialog, cmds real
source in bin (empty until
commands face; script encoding
only, no real title/category/
searchText/search_description/
keybind/suggested/disabled/
current/favorite/kind/mode/flat/
threshold fields, dedupe or cap)
and cmds paint (title/category
headers, Suggested section,
current/favorite markers, filter
input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/
scroll_offset sync), recents real
source in bin (empty until
recents face; encoding only, no
kind/title/directory/attention/
archived/child/disabled/current/
favorite/mode/flat/threshold/
dedupe/recency/cap) and recents
paint, models real source in bin,
kind/favorite/search_description
real fields and sources (flags
injected only), model.list real
opening key and Model_selected
side effects, flat/mode/threshold
real fields and sources, hide_list/
buttons/footer, suggested real
command set, disabled/current real
fields, current marker paint,
Open_selected real switching side
effects, command real dispatch
side effects, clipboard real read
spawn in bin, image clipboard file
chip, resolve_pasted attachment/
SVG/video, oversized paste toast,
paste folding thresholds full, ac
refresh after paste,
terminal.suspend ctrl+z (suspend
label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all real
side effects, synthetic queued
message, footer/toast paint,
diff.page.up ctrl+b, kphome/
kpend, msgs real source in bin,
messages_last_user real
positioning, jump-to-message
offsets, transcript real total/
view/offset and paint sync in bin,
diff home/end/first/last,
which-key ctrl+alt+home/end/page,
session.message.next/previous and
user.next/previous (lib none),
mouse wheel/scrollbar offset sync,
recent_rank persistence,
model.favorite, model.list dialog,
provider switching side effects/
Model_selected, dialog f2, model
variants real source in bin,
variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse
move, dialog shift-tab reverse
step, agent color sync/paint agent
name, agents real source in bin,
dialog ctrl+t, 1005 utf8 mouse,
modifyOtherKeys, CSI E/non-1 first
field, private-marker bodies,
super+z/super+shift+z undo/redo
and super+a Select_all (decoder
folds super into meta), legacy
0x1f alone, alt split across
reads, ESC+NUL plain, kitty
meta+shift select, chip snapshot,
drive-phase dialogkindwire
poll-consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only, editor
real-exec, system theme,
save_setting, dialog-theme-list,
theme toggle/ac, oklch full,
script injections reply| raw
decoder bytes + cmds|/recents| long
state tables + cmdmode|/recmode|
mode lines + cmdflat|/recflat|
flat lines + cmdthr|/recthr|
threshold lines + cmdkind|/
reckind| kind lines + clip| +
bgjobs| + msgs| + scroll| +
models|/model| + variants|/
variant| + now| + tabs|/tab|/
unread|/closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/
tdisc + cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/
activate/tick + tp|; caps scheme
recorded only, theme cli.json
semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52,
scroll/toast/manual/multiclick/
themedisc/builtin/v2/wide/graphe/
edit/undo/legacy/alt/ctrlshift/
acmove/visual/fnkey/x10/urxvt/
altctrl/keypad/shiftab/ctrltab/
alttab/unread/tabselect/reopen/
tabhist/leader/variant/
modelcycle/scrollkey/homeend/
palette/openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire/dialogstatewire/
dialogskipwire/dialogorderwire/
dialogthresholdwire/dialogmodelwire
kept; validation native only
run-file disabled, oracle
18638->18766 (128 cases, prior
18638 byte-identical cmp prefix,
18766 lines) double-run identical
sha 6ca854a5, dump-sa 786581 fn
peak 4742 over5000 0 (first
attempt h_visual_screens peak 5003
stopped per muse 93987, then muse
94033 option 1 mechanical harness
split h_visual_screens_1 vis/scr/fx
head, output unchanged), build-asm
SA_NO_INLINE=1 as/ld segmented
prior+dialogkindwire..8 (eight
16-case sub-segments, TUI118
heap-segfault precedent)
concatenated 0diff rc0, whole-
harness heap arena 256MiB exhausts
disclosed, local VM build-asm
exceeds runner 600s timeout so
native/bin legs reran manually same
params timeout 3600 in parallel
(first parallel legs killed by a
service restart at about 18m, rerun
native about 37m, bin about 36m
wall), disclosed, pty --script
dialogkindwire self-test rc0, bin
main dump-sa 636196 peak 3880
smoke serve/daemon/root EOF/
submit-EOF rc0, real-bin pty
dialogkindwire 57/57 (enter
1003h+1015h, ac typing/backspace
no submit then he + plain Tab,
closed typing/backspace/ctrl+c
unchanged insert proof, ctrl+p/
ctrl+o empty no complete/no submit
then typing inserts/backspace/
ctrl+c unchanged, kitty typing/
backspace/ctrl+c unchanged, shift/
ctrl/alt char and ctrl+shift+c
unchanged, paste literal, closed
combining/emoji-skin typing+
backspace no submit then insert
proof, line mode no OSC52/no
toast/no 1003h/no 1015h, SIGTERM
restore; kind script/oracle/native
only, bin empty disclosed), gen.py
idempotent double-run no extra
diff; toolchain
ocaml-sci-merge c2ad753 test_sla/
main build-asm SA_STD_PATH
sci_local; video_generation dirty
kept out, oracle .cmo churn
excluded, AJ2 untouched, mini Kit
untouched, not added to 25027; WIP
not PASS cumulative 860 native
pending bear serial rerun after
TUI119, merge review via muse.

Dialogfooterwire wiring landed
(TUI121, parent 403cb8581f07
TUI120 dialogkindwire, cumulative
860, WIP not PASS, native serial
rerun after TUI120, merge review
via muse): segment
dialogfooterwire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib tui_app.ml open-dialog
footer dispatch -- Models kind
ctrl+f (model.dialog.favorite,
tui_keybind.ml:125) dispatches
Command ("model.favorite:" ^ value)
for the selected row, ctrl+a
(model.dialog.provider :124)
dispatches provider.connect
(:14869-14877); Sessions kind
ctrl+a toggles
session_all_projects and rebuilds
+ Session_all_projects effect,
ctrl+f (session.pin.toggle :103,
disabled when tabs_enabled)
toggles pinned and rebuilds +
Session_pin_toggle
(:14787-14842). SLA palette/
openmenu open-state ctrl+f/ctrl+a
were modal continue. ThHw gains a
dialogfooter switch, default off
so every prior entry stays frozen
and prior oracle lines stay
byte-identical; the bin entry and
the dialogfooterwire script turn
it on (dialogkind/dialogmodel/
dialogthreshold/dialogorder/
dialogskip/dialogstate/
dialogfield/dialoggroup/
dialogaccent/dialogfuzzy/
dialoggrapheme/dialogfilter/
dialognav/pastewire/bg/openmenu/
palette/homeend/scrollkey/
modelcycle/variant/leader/
tabhist/reopen/tabselect/unread/
alttab/ctrltab/shiftab/wide/
graphe/undo/edit/legacy/alt/
fnkey/x10/urxvt/altctrl/keypad/
visual/acmove/ctrlshift stay 1,
trace appends dialogfooter one
digit). Dialogfooter on, a model/
modelfree kind open: ctrl+f labels
model-favorite:<selected id>
(nomatch/empty stays open, no
action), ctrl+a labels
provider-connect; a sessions kind
open: ctrl+a toggles the scope
marker, label
session-scope:all|project, stays
open, ctrl+f toggles the entry
!pinned marker (combinable with
!favorite/!suggested/!disabled/
!current, stripped with the other
markers), label
session-pin:<id>:on|off, stays
open; sel/filter unchanged.
Commands/agent kinds, skip/
nofilter ordered(enabled), closed
typing/backspace/ctrl+c, shift/
ctrl/alt Char and modified
backspace (modal continue),
leader pending leader-consume,
leader expiry fallthrough, paste
literal never entering the filter
and line mode never painting keep
prior routes. The bin cmds/
recents tables stay empty and
kinds stay commands there, so
neither dialog opens and footer
is unreachable in the bin:
ctrl+p/ctrl+o stay the empty
no-ops (no complete, no refresh,
ac unchanged, no literal), closed
typing/backspace/ctrl+c
unchanged; footer is script/
oracle/native only. Not wired,
disclosed per item: models real
source in bin and sessions real
source in bin (empty until their
faces; script encoding only, no
real title/category/searchText/
search_description/kind/favorite/
pinned/scope fields, dedupe or
cap) and models/sessions paint
(title/category headers, current/
favorite/pinned markers, filter
input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/scroll_offset
sync), favorite/pinned/scope real
fields, persistence and sources
(flags injected only),
provider.connect real opening and
Model_selected side effects,
session_all_projects real rebuild
table source, tabs_enabled real
field, model ctrl+f favorite
toggle persistence, Favorites/
Recent grouping construction
order (favorite_rank/recent_rank/
preferred free), fold table in
full, fuzzysort accents table vs
the TUI112 fold subset caliber in
the integer path, JS whitespace
in full, scroll_reveal/offset
paint, plugins dialog clamp,
other dialogs footer/kind/order/
mode/state/field/filter/threshold
(theme/worktrees etc), project->
worktrees second-level view and
new-worktree dialog, cmds real
source in bin (empty until
commands face; script encoding
only, no real title/category/
searchText/search_description/
keybind/suggested/disabled/
current/favorite/kind/mode/flat/
threshold fields, dedupe or cap)
and cmds paint (title/category
headers, Suggested section,
current/favorite markers, filter
input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/
scroll_offset sync), recents real
source in bin (empty until
recents face; encoding only, no
kind/title/directory/attention/
archived/child/disabled/current/
favorite/mode/flat/threshold/
dedupe/recency/cap) and recents
paint, agents real source in bin
and agent.list real opening key
and Agent_selected side effects,
session.list real opening key and
Session_selected side effects,
flat/mode/threshold real fields
and sources, hide_list/buttons/
footer paint, suggested real
command set, disabled/current
real fields, current marker
paint, Open_selected real
switching side effects, command
real dispatch side effects,
clipboard real read spawn in bin,
image clipboard file chip,
resolve_pasted attachment/SVG/
video, oversized paste toast,
paste folding thresholds full, ac
refresh after paste,
terminal.suspend ctrl+z (suspend
label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, diff.page.up ctrl+b,
kphome/kpend, msgs real source
in bin, messages_last_user real
positioning, jump-to-message
offsets, transcript real total/
view/offset and paint sync in
bin, diff home/end/first/last,
which-key ctrl+alt+home/end/page,
session.message.next/previous and
user.next/previous (lib none),
mouse wheel/scrollbar offset
sync, recent_rank persistence,
model.favorite, model.list
dialog, provider switching side
effects/Model_selected, dialog
f2, model variants real source in
bin, variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse
move, dialog shift-tab reverse
step, agent color sync/paint
agent name, dialog ctrl+t, 1005
utf8 mouse, modifyOtherKeys, CSI
E/non-1 first field, private-
marker bodies, super+z/super+
shift+z undo/redo and super+a
Select_all (decoder folds super
into meta), legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
dialogfooterwire poll-consumed,
full UAX29 beyond th_graphe_next
subset, word grapheme, transcript
stitch/clip, dialog/tab/
scrollbar/transcript mouse
targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, system theme,
save_setting, dialog-theme-list,
theme toggle/ac, oklch full,
script injections reply| raw
decoder bytes + cmds|/recents|
long state tables + cmdmode|/
recmode| mode lines + cmdflat|/
recflat| flat lines + cmdthr|/
recthr| threshold lines +
cmdkind|/reckind| kind lines +
clip| + bgjobs| + msgs| +
scroll| + models|/model| +
variants|/variant| + now| +
tabs|/tab|/unread|/closed|/
hist|/histidx| + agents|/agent|
+ edit|/cursor|/resize| +
tdirs|/tfile|/tclear/tdisc +
cfg|/tui|/envc|/mux|/speed|/
accel|/show|/dismiss/activate/
tick + tp|; caps scheme recorded
only, theme cli.json semantics,
focus/resize invalidate, sync/
truecolor disclosure, mouse
status, enter 1003h+1015h,
selwire OSC52, scroll/toast/
manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/
visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/
unread/tabselect/reopen/tabhist/
leader/variant/modelcycle/
scrollkey/homeend/palette/
openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire/dialogstatewire/
dialogskipwire/dialogorderwire/
dialogthresholdwire/
dialogmodelwire/dialogkindwire
kept; validation native only
run-file disabled, oracle
18766->18894 (128 cases,
prior 18766 byte-identical cmp
prefix, 18894 lines)
double-run identical sha a4246f6c,
dump-sa 792721 fn peak 4740
over5000 0, build-asm
SA_NO_INLINE=1 as/ld segmented
prior+dialogfooterwire..8 (eight
16-case sub-segments, TUI118
heap-segfault precedent)
concatenated 0diff rc0, whole-
harness heap arena 256MiB
exhausts disclosed, local VM
build-asm exceeds runner 600s
timeout so native/bin legs reran
manually same params timeout 3600
in parallel (native about 40m, bin about 38m wall), disclosed,
pty --script dialogfooterwire
self-test rc0, bin main dump-sa
641296 peak 3887
smoke serve/daemon/root EOF/
submit-EOF rc0, real-bin pty
dialogfooterwire 57/57 (enter
1003h+1015h, ac typing/backspace
no submit then he + plain Tab,
closed typing/backspace/ctrl+c
unchanged insert proof, ctrl+p/
ctrl+o empty no complete/no
submit then typing inserts/
backspace/ctrl+c unchanged, kitty
typing/backspace/ctrl+c
unchanged, shift/ctrl/alt char
and ctrl+shift+c unchanged, paste
literal, closed combining/emoji-
skin typing+backspace no submit
then insert proof, line mode no
OSC52/no toast/no 1003h/no
1015h, SIGTERM restore; footer
script/oracle/native only, bin
empty disclosed), gen.py
idempotent double-run no extra
diff; toolchain
ocaml-sci-merge c2ad753 test_sla/
main build-asm SA_STD_PATH
sci_local; video_generation dirty
kept out, oracle .cmo churn
excluded, AJ2 untouched, mini Kit
untouched, not added to 25027;
WIP not PASS cumulative 860 native
pending bear serial rerun after
TUI120, merge review via muse.

Dialogmodelorderwire wiring landed
(TUI122, parent 2cadcf73caf4
TUI121 dialogfooterwire, cumulative
860, WIP not PASS, native serial
rerun after TUI121, merge review
via muse): segment
dialogmodelorderwire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib tui_dialog.ml
model_dialog (:645-807)
construction order -- connected:
Favorites section (favorite,
favorite_rank asc) and Recent
section (non-favorite with
recent_rank, rank asc) first and
excluded from the main list; main
provider_rank (opencode-go <
opencode < other) ->
provider_name -> free first ->
server order, the opencode free
group moved last with category
Free; Free models (modelfree):
favorite first -> recent_rank ->
preferred free id (big-pickle /
deepseek-v4.1-flash-free /
muse-spark-1.3-contributor-free)
-> server order. SLA table order
was used as-is with no rank/free
fields. ThHw gains a
dialogmodelorder switch, default
off so every prior entry stays
frozen and prior oracle lines stay
byte-identical; the bin entry and
the dialogmodelorderwire script
turn it on (dialogfooter/
dialogkind/dialogmodel/
dialogthreshold/dialogorder/
dialogskip/dialogstate/
dialogfield/dialoggroup/
dialogaccent/dialogfuzzy/
dialoggrapheme/dialogfilter/
dialognav/pastewire/bg/openmenu/
palette/homeend/scrollkey/
modelcycle/variant/leader/
tabhist/reopen/tabselect/unread/
alttab/ctrltab/shiftab/wide/
graphe/undo/edit/legacy/alt/
fnkey/x10/urxvt/altctrl/keypad/
visual/acmove/ctrlshift stay 1,
trace appends dialogmodelorder
one digit). Script entries gain
trailing !frank<n> / !rrank<n> /
!free markers combinable with
!favorite/!pinned/!suggested/
!disabled/!current in any order
(stripped with the other markers);
provider_id is the id segment
before the first slash,
provider_name is @Category.
Dialogmodelorder on, a model/
modelfree kind in filter mode
orders the rows by construction
(Favorites/Recent category
rewrite, opencode free group last
category Free) before the
TUI119-121 empty-filter ordered /
non-empty scoring with favorites
stable-first / footer routes, and
the current initial sel follows
the constructed table.
Commands/agent/sessions kinds,
skip/nofilter ordered(enabled),
closed typing/backspace/ctrl+c,
shift/ctrl/alt Char and modified
backspace (modal continue),
leader pending leader-consume,
leader expiry fallthrough, paste
literal never entering the filter
and line mode never painting keep
prior routes. The bin cmds/
recents tables stay empty and
kinds stay commands there, so
neither dialog opens and order is
unreachable in the bin:
ctrl+p/ctrl+o stay the empty
no-ops (no complete, no refresh,
ac unchanged, no literal), closed
typing/backspace/ctrl+c
unchanged; order is script/
oracle/native only. Not wired,
disclosed per item: models real
source in bin (empty until models
face; script encoding only, no
real title/category/searchText/
search_description/kind/favorite/
pinned/frank/rrank/free/provider
fields, dedupe or cap) and models
paint (title/category headers
incl. Favorites/Recent/Free,
current/favorite/pinned markers,
filter input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/scroll_offset
sync), favorite/recent rank,
free and provider real fields,
persistence and sources (flags
injected only), connected/
integration/discovering real
fields, detail_text/empty_view,
provider.connect real opening and
Model_selected side effects,
sessions real source in bin and
session.list real opening key and
Session_selected side effects,
agents real source in bin and
agent.list real opening key and
Agent_selected side effects,
favorite/pinned/scope persistence,
session_all_projects real rebuild
table source, tabs_enabled real
field, fold table in full,
fuzzysort accents table vs the
TUI112 fold subset caliber in the
integer path, JS whitespace in
full, scroll_reveal/offset paint,
plugins dialog clamp, other
dialogs order/footer/kind/mode/
state/field/filter/threshold
(theme/worktrees etc), project->
worktrees second-level view and
new-worktree dialog, cmds real
source in bin (empty until
commands face; script encoding
only, no real title/category/
searchText/search_description/
keybind/suggested/disabled/
current/favorite/kind/mode/flat/
threshold fields, dedupe or cap)
and cmds paint (title/category
headers, Suggested section,
current/favorite markers, filter
input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/
scroll_offset sync), recents real
source in bin (empty until
recents face; encoding only, no
kind/title/directory/attention/
archived/child/disabled/current/
favorite/mode/flat/threshold/
dedupe/recency/cap) and recents
paint, flat/mode/threshold real
fields and sources, hide_list/
buttons/footer paint, suggested
real command set, disabled/current
real fields, current marker
paint, Open_selected real
switching side effects, command
real dispatch side effects,
clipboard real read spawn in bin,
image clipboard file chip,
resolve_pasted attachment/SVG/
video, oversized paste toast,
paste folding thresholds full, ac
refresh after paste,
terminal.suspend ctrl+z (suspend
label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, diff.page.up ctrl+b,
kphome/kpend, msgs real source
in bin, messages_last_user real
positioning, jump-to-message
offsets, transcript real total/
view/offset and paint sync in
bin, diff home/end/first/last,
which-key ctrl+alt+home/end/page,
session.message.next/previous and
user.next/previous (lib none),
mouse wheel/scrollbar offset
sync, recent_rank persistence,
model.favorite, model.list
dialog, provider switching side
effects/Model_selected, dialog
f2, model variants real source in
bin, variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse
move, dialog shift-tab reverse
step, agent color sync/paint
agent name, dialog ctrl+t, 1005
utf8 mouse, modifyOtherKeys, CSI
E/non-1 first field, private-
marker bodies, super+z/super+
shift+z undo/redo and super+a
Select_all (decoder folds super
into meta), legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
dialogmodelorderwire
poll-consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, system theme,
save_setting, dialog-theme-list,
theme toggle/ac, oklch full,
script injections reply| raw
decoder bytes + cmds|/recents|
long state tables + cmdmode|/
recmode| mode lines + cmdflat|/
recflat| flat lines + cmdthr|/
recthr| threshold lines +
cmdkind|/reckind| kind lines +
clip| + bgjobs| + msgs| +
scroll| + models|/model| +
variants|/variant| + now| +
tabs|/tab|/unread|/closed|/
hist|/histidx| + agents|/agent|
+ edit|/cursor|/resize| +
tdirs|/tfile|/tclear/tdisc +
cfg|/tui|/envc|/mux|/speed|/
accel|/show|/dismiss/activate/
tick + tp|; caps scheme recorded
only, theme cli.json semantics,
focus/resize invalidate, sync/
truecolor disclosure, mouse
status, enter 1003h+1015h,
selwire OSC52, scroll/toast/
manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/
visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/
unread/tabselect/reopen/tabhist/
leader/variant/modelcycle/
scrollkey/homeend/palette/
openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire/dialogstatewire/
dialogskipwire/dialogorderwire/
dialogthresholdwire/
dialogmodelwire/dialogkindwire/
dialogfooterwire kept; validation
native only run-file disabled,
oracle 18894->19022 (128 cases,
prior 18894 byte-identical cmp
prefix, 19022 lines) double-run
identical sha 5dbc3bea, dump-sa
800236 fn peak 4742 over5000 0,
build-asm SA_NO_INLINE=1 as/ld
segmented prior+dialogmodelorderwire..8
(eight 16-case sub-segments)
concatenated 0diff rc0 (the prior
dialogstatewire
64-case segment heap-segfaulted
at case 64 with the grown
harness, split into its eight
existing 16-case sub-segments,
output unchanged), whole-harness heap arena
256MiB exhausts disclosed, pty
--script dialogmodelorderwire
self-test and real-bin pty
closed-state unchanged, gen.py
idempotent double-run no extra
diff; toolchain ocaml-sci-merge
c2ad753 test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending
bear serial rerun after TUI121,
merge review via muse.

Dialogpalettewire wiring landed
(TUI123, parent 9b26c6493d1f
TUI122 dialogmodelorderwire,
cumulative 860, WIP not PASS,
native serial rerun after TUI122,
merge review via muse): segment
dialogpalettewire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib tui_dialog.ml
command_palette (:505-628)
construction = session_options @
command_options @ setting_options;
command_options drop
palette=false rows,
command.palette.show always,
variant.list unless has_variants,
and session_only_commands
(:406-419) at home; suggested is
overridden for session.list
(has_sessions), session.new (not
home) and provider.connect (not
connected). An exact session id
filter (parse_session_id
:463-487 @session:ses_<26 alnum>
or raw ses_ longer than 20
without whitespace, or a local
exact id) prepends that session
row with search_text = trimmed
filter; other session: rows are
not command options and leave the
constructed table, settings
follow commands and are never
suggested. SLA used the palette
table as-is with no palette/home/
connected/variants fields or
session prepend. ThHw gains a
dialogpalette switch, default off
so every prior entry stays frozen
and prior oracle lines stay
byte-identical; the bin entry and
the dialogpalettewire script turn
it on (dialogmodelorder/
dialogfooter/dialogkind/
dialogmodel/dialogthreshold/
dialogorder/dialogskip/
dialogstate/dialogfield/
dialoggroup/dialogaccent/
dialogfuzzy/dialoggrapheme/
dialogfilter/dialognav/pastewire/
bg/openmenu/palette/homeend/
scrollkey/modelcycle/variant/
leader/tabhist/reopen/tabselect/
unread/alttab/ctrltab/shiftab/
wide/graphe/undo/edit/legacy/alt/
fnkey/x10/urxvt/altctrl/keypad/
visual/acmove/ctrlshift stay 1,
trace appends dialogpalette one
digit). Script entries gain a
trailing !nopalette marker
combinable with !favorite/
!pinned/!suggested/!disabled/
!current/!free/!frank/!rrank in
any order (stripped with the
other markers); cmdhome|/
cmdsess|/cmdconn|/cmdvar| on|off
lines (absent or any other value
= off, palette only, persisting
across open/close within a
script). Dialogpalette on, the
commands kind in filter mode
constructs the rows (exact
session first with search_text =
trimmed filter, filtered commands
with suggested overrides, then
settings) before the TUI113-122
empty-filter Suggested/group_order
and non-empty scoring/footer
routes, and the current initial
sel follows the constructed
table. Model/agent/sessions
kinds, skip/nofilter
ordered(enabled), the open menu,
closed typing/backspace/ctrl+c,
shift/ctrl/alt Char and modified
backspace (modal continue),
leader pending leader-consume,
leader expiry fallthrough, paste
literal never entering the filter
and line mode never painting keep
prior routes. The bin cmds/
recents tables stay empty and
kinds stay commands there, so
neither dialog opens and
construction is unreachable in
the bin: ctrl+p/ctrl+o stay the
empty no-ops (no complete, no
refresh, ac unchanged, no
literal), closed typing/
backspace/ctrl+c unchanged;
construction is script/oracle/
native only. Not wired, disclosed
per item: cmds real source in bin
(empty until commands face;
script encoding only, no real
title/category/searchText/
search_description/keybind/
palette/suggested/disabled/
current/favorite/kind/mode/flat/
threshold fields, dedupe or cap)
and cmds paint (title/category
headers, Suggested section,
current/favorite markers, filter
input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/scroll_offset
sync), settings real source and
setting_id/title/category/
keywords fields and paint,
sessions real source in bin and
session entry id/title/directory/
project/archived/footer fields
and paint, palette/home/
connected/variants real fields
and sources (flags injected
only), remote session lookup and
searching no_match_view, setting
selection side effects,
shortcut/search_footer paint,
models real source in bin,
favorite/recent rank, free and
provider real fields, persistence
and sources, connected/
integration/discovering real
fields, detail_text/empty_view,
provider.connect real opening and
Model_selected side effects,
session.list real opening key and
Session_selected side effects,
agents real source in bin and
agent.list real opening key and
Agent_selected side effects,
favorite/pinned/scope persistence,
session_all_projects real rebuild
table source, tabs_enabled real
field, fold table in full,
fuzzysort accents table vs the
TUI112 fold subset caliber in the
integer path, JS whitespace in
full, scroll_reveal/offset paint,
plugins dialog clamp, other
dialogs palette/order/footer/
kind/mode/state/field/filter/
threshold (theme/worktrees etc),
project->worktrees second-level
view and new-worktree dialog,
recents real source in bin (empty
until recents face; encoding
only, no kind/title/directory/
attention/archived/child/
disabled/current/favorite/mode/
flat/threshold/dedupe/recency/
cap) and recents paint, flat/
mode/threshold real fields and
sources, hide_list/buttons/footer
paint, suggested real command
set, disabled/current real
fields, current marker paint,
Open_selected real switching side
effects, command real dispatch
side effects, clipboard real read
spawn in bin, image clipboard
file chip, resolve_pasted
attachment/SVG/video, oversized
paste toast, paste folding
thresholds full, ac refresh after
paste, terminal.suspend ctrl+z
(suspend label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, diff.page.up ctrl+b,
kphome/kpend, msgs real source
in bin, messages_last_user real
positioning, jump-to-message
offsets, transcript real total/
view/offset and paint sync in
bin, diff home/end/first/last,
which-key ctrl+alt+home/end/page,
session.message.next/previous and
user.next/previous (lib none),
mouse wheel/scrollbar offset
sync, recent_rank persistence,
model.favorite, model.list
dialog, provider switching side
effects/Model_selected, dialog
f2, model variants real source in
bin, variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse
move, dialog shift-tab reverse
step, agent color sync/paint
agent name, dialog ctrl+t, 1005
utf8 mouse, modifyOtherKeys, CSI
E/non-1 first field, private-
marker bodies, super+z/super+
shift+z undo/redo and super+a
Select_all (decoder folds super
into meta), legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
dialogpalettewire poll-consumed,
full UAX29 beyond th_graphe_next
subset, word grapheme,
transcript stitch/clip, dialog/
tab/scrollbar/transcript mouse
targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, system theme,
save_setting, dialog-theme-list,
theme toggle/ac, oklch full,
script injections reply| raw
decoder bytes + cmds|/recents|
long state tables + cmdmode|/
recmode| mode lines + cmdflat|/
recflat| flat lines + cmdthr|/
recthr| threshold lines +
cmdkind|/reckind| kind lines +
cmdhome|/cmdsess|/cmdconn|/
cmdvar| palette construction
flag lines + clip| + bgjobs| +
msgs| + scroll| + models|/model|
+ variants|/variant| + now| +
tabs|/tab|/unread|/closed|/
hist|/histidx| + agents|/agent|
+ edit|/cursor|/resize| +
tdirs|/tfile|/tclear/tdisc +
cfg|/tui|/envc|/mux|/speed|/
accel|/show|/dismiss/activate/
tick + tp|; caps scheme recorded
only, theme cli.json semantics,
focus/resize invalidate, sync/
truecolor disclosure, mouse
status, enter 1003h+1015h,
selwire OSC52, scroll/toast/
manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/
visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/
unread/tabselect/reopen/tabhist/
leader/variant/modelcycle/
scrollkey/homeend/palette/
openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire/dialogstatewire/
dialogskipwire/dialogorderwire/
dialogthresholdwire/
dialogmodelwire/dialogkindwire/
dialogfooterwire/
dialogmodelorderwire kept;
validation native only run-file
disabled, oracle 19022->19150
(128 cases, prior 19022
byte-identical cmp prefix, 19150
lines) double-run identical sha
f4a70ed1, dump-sa
807050 fn peak 4742
over5000 0, build-asm
SA_NO_INLINE=1 as/ld segmented
prior+dialogpalettewire..8
(seven 16-case sub-segments +
seg4 exact-session split 8+8
after 256MiB heap exhaust at
case 13/16, output unchanged)
concatenated 0diff rc0,
whole-harness heap arena 256MiB
exhausts disclosed, build-asm parallel legs twice
killed by runtime restart
(~43m/~29m, no .s landed),
detached solo rerun native
0diff; first segmented run
13-line diff (cmdvar 7-char
prefix, open clear-filter
order) fixed SLA+oracle+gen,
pty --script dialogpalettewire
self-test and real-bin pty
closed-state unchanged, gen.py
idempotent double-run no extra
diff; toolchain ocaml-sci-merge
c2ad753 test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending
bear serial rerun after TUI122,
merge review via muse.

Dialogpluginwire wiring landed
(TUI124, parent 7c2f0c53facd
TUI123 dialogpalettewire,
cumulative 860, WIP not PASS,
native serial rerun after TUI123,
merge review via muse): segment
dialogpluginwire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib plugins_dialog
(tui_app.ml:3572) kind=Commands,
category TUI/Server, search_text=
target; construction
sort_plugin_entries (TUI by label
asc @ Server by label asc,
tui_feature.ml:679), internal
rows hidden unless show_internal
or status=failed (:685); return
select_dialog Plugins_list
(:5539): TUI+id row toggles
disabled staying open, error row
opens detail, other stays open;
ctrl+a toggles show_internal,
ctrl+r check, ctrl+u update
(updatable only), space TUI error
view. SLA palette/openmenu had no
plugins kind/construction order/
internal hiding/toggle semantics.
ThHw gains a dialogplugin switch,
default off so every prior entry
stays frozen and prior oracle
lines stay byte-identical; the
bin entry and the
dialogpluginwire script turn it
on (dialogpalette/dialogmodelorder/
dialogfooter/dialogkind/
dialogmodel/dialogthreshold/
dialogorder/dialogskip/
dialogstate/dialogfield/
dialoggroup/dialogaccent/
dialogfuzzy/dialoggrapheme/
dialogfilter/dialognav/pastewire/
bg/openmenu/palette/homeend/
scrollkey/modelcycle/variant/
leader/tabhist/reopen/tabselect/
unread/alttab/ctrltab/shiftab/
wide/graphe/undo/edit/legacy/alt/
fnkey/x10/urxvt/altctrl/keypad/
visual/acmove/ctrlshift stay 1,
trace appends dialogplugin one
digit). cmdkind|/reckind| gain
plugins (absent or any other
value keeps prior kinds, palette/
openmenu independently, persisting
across open/close within a
script); entries gain trailing
!internal/!failed/!error/
!updatable/!updating/!off markers
combinable with the prior markers
in any order (stripped with the
other markers, old formats
compatible; category @TUI/@Server,
^SearchText reads as target).
Dialogplugin on, the plugins kind
in filter mode constructs the rows
(TUI label asc @ Server label asc,
stable ties, non-TUI category in
the Server bucket, label = title
else id; internal hidden unless
show_internal or !failed) before
the empty-filter ordered route
(no Suggested duplicates, no
setting:/session: removal,
!suggested ignored as lib never
sets it, !disabled keeps the
TUI115 removal caliber) and the
non-empty three-key scoring route
(title/category/target, threshold
along cmdthr/recthr). Return:
TUI+id row flips !off (the toggle
registry state, row stays; not
!disabled, which would remove the
row) staying open, label
plugins-toggle:<id>:on|off (state
after the flip); error row label
plugin-detail:<id> staying open
(TUI+id toggle takes precedence,
as lib); other rows modal
continue staying open; nomatch/
empty labels prior. ctrl+a flips
show_internal per dialog, label
plugins-internal:show|hide;
ctrl+r label plugins-check;
ctrl+u only on an !updatable row
without !updating, label
plugins-update:<id>, else modal
continue; space only on a TUI
!error row, label
plugin-detail:<id>, else space
types into the filter; sel/filter
kept, sel clamped to the visible
length. Duplicate ids resolve to
the first constructed row (lib
keys tui:/server: not encoded).
Commands/model/agent/sessions
kinds, skip/nofilter
ordered(enabled) and prior return,
closed typing/backspace/ctrl+c,
shift/ctrl/alt Char and modified
backspace (modal continue),
leader pending leader-consume,
leader expiry fallthrough, paste
literal never entering the filter
and line mode never painting keep
prior routes. The bin cmds/
recents tables stay empty and
kinds stay commands there, so
neither dialog opens and plugins
is unreachable in the bin:
ctrl+p/ctrl+o stay the empty
no-ops (no complete, no refresh,
ac unchanged, no literal), closed
typing/backspace/ctrl+c
unchanged; plugins is script/
oracle/native only. Deviations
from lib, disclosed: lib kind is
Commands (empty-filter Suggested/
group_order caliber collapses to
ordered here as no suggested rows
are constructed); lib toggle
dispatches Command
plugins.toggle:<id> and update
dialog.plugins.update:<package_
target>, check is gated on a
Server package row and not
already checking, one key path
resets sel on ctrl+a and lets
space view any-runtime errors,
current initial sel follows the
TUI115 caliber; script labels and
the proposal caliber above are
used instead. Not wired,
disclosed per item: plugins real
source in bin (empty until
plugins face; script encoding
only, no real runtime/id/target/
status/internal/version/outdated/
updating/package/local fields,
dedupe or cap) and plugins paint
(title/category headers, footer
status/version/update-available/
updating, failed danger/gutter,
filter input box, scroll_reveal/
scroll_offset sync), detail
dialog body and esc back to list,
check/update real side effects
and checking/updating state,
toggle registry side effects and
persistence, show_internal
persistence, cmds real source in bin
(empty until commands face;
script encoding only, no real
title/category/searchText/
search_description/keybind/
palette/suggested/disabled/
current/favorite/kind/mode/flat/
threshold fields, dedupe or cap)
and cmds paint (title/category
headers, Suggested section,
current/favorite markers, filter
input box show/hide,
search_in_title, grouped flatten
paint, scroll_reveal/scroll_offset
sync), settings real source and
setting_id/title/category/
keywords fields and paint,
sessions real source in bin and
session entry id/title/directory/
project/archived/footer fields
and paint, palette/home/
connected/variants real fields
and sources (flags injected
only), remote session lookup and
searching no_match_view, setting
selection side effects,
shortcut/search_footer paint,
models real source in bin,
favorite/recent rank, free and
provider real fields, persistence
and sources, connected/
integration/discovering real
fields, detail_text/empty_view,
provider.connect real opening and
Model_selected side effects,
session.list real opening key and
Session_selected side effects,
agents real source in bin and
agent.list real opening key and
Agent_selected side effects,
favorite/pinned/scope persistence,
session_all_projects real rebuild
table source, tabs_enabled real
field, fold table in full,
fuzzysort accents table vs the
TUI112 fold subset caliber in the
integer path, JS whitespace in
full, scroll_reveal/offset paint,
other dialogs palette/order/
footer/kind/mode/state/field/
filter/threshold (theme/
worktrees etc),
project->worktrees second-level
view and new-worktree dialog,
recents real source in bin (empty
until recents face; encoding
only, no kind/title/directory/
attention/archived/child/
disabled/current/favorite/mode/
flat/threshold/dedupe/recency/
cap) and recents paint, flat/
mode/threshold real fields and
sources, hide_list/buttons/footer
paint, suggested real command
set, disabled/current real
fields, current marker paint,
Open_selected real switching side
effects, command real dispatch
side effects, clipboard real read
spawn in bin, image clipboard
file chip, resolve_pasted
attachment/SVG/video, oversized
paste toast, paste folding
thresholds full, ac refresh after
paste, terminal.suspend ctrl+z
(suspend label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, diff.page.up ctrl+b,
kphome/kpend, msgs real source
in bin, messages_last_user real
positioning, jump-to-message
offsets, transcript real total/
view/offset and paint sync in
bin, diff home/end/first/last,
which-key ctrl+alt+home/end/page,
session.message.next/previous and
user.next/previous (lib none),
mouse wheel/scrollbar offset
sync, recent_rank persistence,
model.favorite, model.list
dialog, provider switching side
effects/Model_selected, dialog
f2, model variants real source in
bin, variant.list dialog, variant
preference persistence,
agent.cycle.reverse, ac reverse
move, dialog shift-tab reverse
step, agent color sync/paint
agent name, dialog ctrl+t, 1005
utf8 mouse, modifyOtherKeys, CSI
E/non-1 first field, private-
marker bodies, super+z/super+
shift+z undo/redo and super+a
Select_all (decoder folds super
into meta), legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
dialogpluginwire poll-consumed,
full UAX29 beyond th_graphe_next
subset, word grapheme,
transcript stitch/clip, dialog/
tab/scrollbar/transcript mouse
targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, system theme,
save_setting, dialog-theme-list,
theme toggle/ac, oklch full,
script injections reply| raw
decoder bytes + cmds|/recents|
long state tables + cmdmode|/
recmode| mode lines + cmdflat|/
recflat| flat lines + cmdthr|/
recthr| threshold lines +
cmdkind|/reckind| kind lines +
cmdhome|/cmdsess|/cmdconn|/
cmdvar| palette construction
flag lines + clip| + bgjobs| +
msgs| + scroll| + models|/model|
+ variants|/variant| + now| +
tabs|/tab|/unread|/closed|/
hist|/histidx| + agents|/agent|
+ edit|/cursor|/resize| +
tdirs|/tfile|/tclear/tdisc +
cfg|/tui|/envc|/mux|/speed|/
accel|/show|/dismiss/activate/
tick + tp|; caps scheme recorded
only, theme cli.json semantics,
focus/resize invalidate, sync/
truecolor disclosure, mouse
status, enter 1003h+1015h,
selwire OSC52, scroll/toast/
manual/multiclick/themedisc/
builtin/v2/wide/graphe/edit/undo/
legacy/alt/ctrlshift/acmove/
visual/fnkey/x10/urxvt/altctrl/
keypad/shiftab/ctrltab/alttab/
unread/tabselect/reopen/tabhist/
leader/variant/modelcycle/
scrollkey/homeend/palette/
openmenu/bg/pastewire/
dialognavwire/dialogfilterwire/
dialoggrapheme/dialogfuzzywire/
dialogaccentwire/dialoggroupwire/
dialogfieldwire/dialogstatewire/
dialogskipwire/dialogorderwire/
dialogthresholdwire/
dialogmodelwire/dialogkindwire/
dialogfooterwire/
dialogmodelorderwire/
dialogpalettewire kept;
validation native only run-file
disabled, oracle 19150->19278
(128 cases, prior 19150
byte-identical cmp prefix, 19278
lines) double-run identical sha
a5fd96e6, dump-sa
816091 fn peak 4742
over5000 0, build-asm
SA_NO_INLINE=1 as/ld segmented
prior+dialogpluginwire..8
(two 16-case + six a/b 8-case
sub-segments)
concatenated 0diff rc0,
whole-harness heap arena 256MiB
exhausts disclosed, build-asm legs
parallel native/bin, seg3/seg4
heap-exhaust split a/b 8+8
(segs3-8 split, output
unchanged), one native leg
killed by runtime restart and
rerun same params, bin main
dump-sa 661313 peak 3976 smoke
serve/daemon/root EOF/
submit-EOF rc0,
pty --script dialogpluginwire
self-test and real-bin pty
closed-state unchanged, gen.py
idempotent double-run no extra
diff; toolchain ocaml-sci-merge
c2ad753 test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending
bear serial rerun after TUI123,
merge review via muse.

Dialogthemewire wiring landed
(TUI125, parent f53a89721ca5
TUI124 dialogpluginwire,
cumulative 860, WIP not PASS,
native serial rerun after TUI124,
merge review via muse): segment
dialogthemewire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib Themes dialog
(tui_app.ml:2382) theme_list
locale-base sorted
(tui_themes.ml:914), current=
theme_name, kind=Commands,
search_in_title; move/filter
live preview set_theme, esc
restores initial, clearing
filter restores initial+
selection, enter confirms
(tui_app.ml:3390/15014/5777).
SLA palette/openmenu had no
themes kind/locale order/
preview-restore semantics.
ThHw gains a dialogtheme switch,
default off so every prior entry
stays frozen and prior oracle
lines stay byte-identical; the
bin entry and the
dialogthemewire script turn it
on (trace appends dialogtheme
one digit). cmdkind|/reckind|
gain themes (absent or any other
value keeps prior kinds, palette/
openmenu independently,
persisting across open/close
within a script); the entry name
is the theme name, !current marks
the initial theme (absent: first
constructed enabled row; a
disabled !current falls back the
same way), old entry formats
compatible. Dialogtheme on, the
themes kind in filter mode
constructs locale-base order
(accent/case folded key, stable
ties) before the empty-filter
ordered route (no Suggested
duplicates, no setting:/session:
removal, !disabled keeps the
TUI115 removal caliber) and the
non-empty three-key scoring
route (threshold along
cmdthr/recthr); open captures
the initial theme and selects
its row. Nav/page/home/end and
filter edits preview the
selected row, label
theme-preview:<name>; nomatch
and clearing the filter restore
the initial theme, label
theme-restore:<initial>, sel
back to the initial row; esc
and ctrl+c on an empty filter
restore closing with the same
label; return confirms, label
theme-selected:<name>, closing,
and the confirmed name becomes
the initial for reopen (script
caliber; lib persists
theme_name). Return on nomatch
restores staying open; empty/
all-disabled labels prior.
Footer ctrl+f/ctrl+a/ctrl+r/
ctrl+u keep the modal continue;
space types into the filter.
Commands/model/agent/sessions/
plugins kinds, skip/nofilter
ordered(enabled) and prior
return/close, closed typing/
backspace/ctrl+c, shift/ctrl/alt
Char and modified backspace
(modal continue), leader pending
leader-consume, leader expiry
fallthrough, paste literal never
entering the filter and line mode
never painting keep prior routes.
The bin cmds/recents tables stay
empty and kinds stay commands
there, so neither dialog opens
and themes is unreachable in the
bin: ctrl+p/ctrl+o stay the empty
no-ops, closed typing/backspace/
ctrl+c unchanged; themes is
script/oracle/native only.
Deviations from lib, disclosed:
locale-base key is the TUI112
accent fold subset plus ASCII
lowercase, not full ICU locale
compare; lib preview applies
set_theme paint on every move/
filter step including open,
here open keeps the prior
command-palette:/open-menu:
label and preview labels start
at the first nav/filter step;
nomatch sel is set to the
initial row index (lib keeps
selected when initial is not
visible); settings-picker return
is not modeled. Not wired,
disclosed per item: themes real
source in bin (builtin/custom/
system registry, discovery,
dedupe, system fallback) and
theme resolve/apply paint
(dark/light variants, oklch,
system theme), Theme_selected
persistence and save_setting
write-back, settings picker
return, theme mode toggle and
theme toggle/ac, themes paint
(title/current marker/filter
input box/search_in_title/
scroll_reveal/scroll_offset
sync), fold table in full,
scroll paint, other dialogs
palette/order/footer/kind/mode/
state/field/filter/threshold
(worktrees etc), plugins real
source/fields/persistence/paint,
detail dialog body and esc back
to list, check/update/toggle
real side effects, cmds/settings/
sessions/models/agents/recents
real sources and fields and
paint, palette/home/connected/
variants real fields, remote
session lookup and searching
no_match_view, setting selection
side effects, shortcut/
search_footer paint, favorite/
recent rank, free and provider
real fields, connected/
integration/discovering real
fields, detail_text/empty_view,
provider.connect and model.list
real opening, Model_selected/
Session_selected/Agent_selected
side effects, favorite/pinned/
scope persistence,
session_all_projects real
rebuild table source,
tabs_enabled real field,
fuzzysort accents table vs the
TUI112 fold subset caliber, JS
whitespace in full, hide_list/
buttons/footer paint, suggested
real command set, disabled/
current real fields, current
marker paint, Open_selected real
switching side effects, command
real dispatch side effects,
clipboard real read spawn in
bin, image clipboard file chip,
resolve_pasted attachment/SVG/
video, oversized paste toast,
paste folding thresholds full,
ac refresh after paste,
terminal.suspend ctrl+z (suspend
label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, msgs real source in bin,
transcript real total/view/
offset and paint sync in bin,
mouse wheel/scrollbar offset
sync, model variants real source
in bin, variant.list dialog,
variant preference persistence,
agent.cycle.reverse, ac reverse
move, dialog shift-tab reverse
step, 1005 utf8 mouse,
modifyOtherKeys, CSI E/non-1
first field, private-marker
bodies, super+z/super+shift+z
undo/redo and super+a
Select_all, legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
poll-consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, script
injections reply| raw decoder
bytes + cmds|/recents| long
state tables + cmdmode|/
recmode| + cmdflat|/recflat| +
cmdthr|/recthr| + cmdkind|/
reckind| + cmdhome|/cmdsess|/
cmdconn|/cmdvar| + clip| +
bgjobs| + msgs| + scroll| +
models|/model| + variants|/
variant| + now| + tabs|/tab|/
unread|/closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/
tdisc + cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/
activate/tick + tp|; caps scheme
recorded only, theme cli.json
semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52 and
all prior wires kept; validation
native only run-file disabled,
oracle 19278->19406 (128 cases,
prior 19278 byte-identical cmp
prefix) double-run identical sha
158b79a6, dump-sa 823558 fn
peak 4740 over5000 0,
segmented native concatenated
0diff rc0 (prior dialogskipwire
32-case and remaining 16-case
dialog segments split a/b in
this round after heap exhaust,
output unchanged), whole-harness heap
arena 256MiB exhausts disclosed,
bin main dump-sa 667608 peak
3999 smoke serve/daemon/root
EOF/submit-EOF rc0,
pty --script dialogthemewire
self-test and real-bin pty
57/57 closed-state unchanged,
gen.py
idempotent double-run no extra
diff; toolchain ocaml-sci-merge
c2ad753 test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending
bear serial rerun after TUI124,
merge review via muse.

Dialogvariantwire wiring landed
(TUI126, parent e230607d1f6a
TUI125 dialogthemewire,
cumulative 860, WIP not PASS,
native serial rerun after TUI125,
merge review via muse): segment
dialogvariantwire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib variant_dialog
(tui_dialogs.ml:105) Default
(value=default) prepended,
variant rows named default
filtered out, current defaults
to default, kind=Commands,
flat=true, render_filter=false
(typing/backspace gated,
tui_dialog.ml:1144/1169); select
Variants (tui_app.ml:5784)
default -> None, other -> Some.
SLA palette/openmenu had no
variants kind/Default
construction/render_filter
gating. ThHw gains a
dialogvariant switch, default
off so every prior entry stays
frozen and prior oracle lines
stay byte-identical; the bin
entry and the dialogvariantwire
script turn it on (trace appends
dialogvariant one digit).
cmdkind|/reckind| gain variants
(absent or any other value keeps
prior kinds, palette/openmenu
independently, persisting across
open/close within a script); the
entry name is the variant name,
!current marks current (absent:
Default row; a disabled
!current falls back the same
way), old entry formats
compatible. Dialogvariant on,
the variants kind in filter mode
constructs Default prepend +
default-row filter before the
flat ordered(enabled) full-table
route (filter ignored, no
Suggested duplicates, no
setting:/session: removal,
!disabled keeps the TUI115
removal caliber); open captures
current and selects its row.
Typing/backspace/space are
no-ops (filter and sel
unchanged, render_filter=false);
ctrl+c closes direct (carried
filter included); esc closes
without restore; return label
variant-selected:none|<name>
closing, and the selected name
becomes current for reopen
(script caliber; lib persists
the variant preference). Footer
ctrl+f/ctrl+a/ctrl+r/ctrl+u keep
the modal continue. Commands/
model/agent/sessions/plugins/
themes kinds, skip/nofilter
ordered(enabled) and prior
return/close, closed typing/
backspace/ctrl+c, shift/ctrl/alt
Char and modified backspace
(modal continue), leader pending
leader-consume, leader expiry
fallthrough, paste literal never
entering the filter and line mode
never painting keep prior routes.
The bin cmds/recents tables stay
empty and kinds stay commands
there, so neither dialog opens
and variants is unreachable in
the bin: ctrl+p/ctrl+o stay the
empty no-ops, closed typing/
backspace/ctrl+c unchanged;
variants is script/oracle/native
only. Deviations from lib,
disclosed: a filter carried in
by a script kind switch stays
visible in labels and ctrl+c
closes direct instead of
clearing it first (lib filter is
always empty here); category/
field entry encodings keep the
script group_order caliber on an
empty filter. Not wired,
disclosed per item: variants real
source in bin (model variants,
variant.list real opening key,
model selection auto-open),
Variant_selected persistence and
side effects, variant preference
persistence, variants paint
(title/current marker/scroll_
reveal/scroll_offset sync), fold
table in full, scroll paint,
other dialogs palette/order/
footer/kind/mode/state/field/
filter/threshold (worktrees
etc), themes real source/
resolve/apply paint,
Theme_selected persistence,
settings return, mode toggle,
plugins real source/fields/
persistence/paint, detail dialog
body and esc back to list,
check/update/toggle real side
effects, cmds/settings/sessions/
models/agents/recents real
sources and fields and paint,
palette/home/connected/variants
real fields, remote session
lookup and searching
no_match_view, setting selection
side effects, shortcut/
search_footer paint, favorite/
recent rank, free and provider
real fields, connected/
integration/discovering real
fields, detail_text/empty_view,
provider.connect and model.list
real opening, Model_selected/
Session_selected/Agent_selected
side effects, favorite/pinned/
scope persistence,
session_all_projects real
rebuild table source,
tabs_enabled real field,
fuzzysort accents table vs the
TUI112 fold subset caliber, JS
whitespace in full, hide_list/
buttons/footer paint, suggested
real command set, disabled/
current real fields, current
marker paint, Open_selected real
switching side effects, command
real dispatch side effects,
clipboard real read spawn in
bin, image clipboard file chip,
resolve_pasted attachment/SVG/
video, oversized paste toast,
paste folding thresholds full,
ac refresh after paste,
terminal.suspend ctrl+z (suspend
label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, msgs real source in bin,
transcript real total/view/
offset and paint sync in bin,
mouse wheel/scrollbar offset
sync, model variants real source
in bin, agent.cycle.reverse, ac
reverse move, dialog shift-tab
reverse step, 1005 utf8 mouse,
modifyOtherKeys, CSI E/non-1
first field, private-marker
bodies, super+z/super+shift+z
undo/redo and super+a
Select_all, legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
poll-consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, script
injections reply| raw decoder
bytes + cmds|/recents| long
state tables + cmdmode|/
recmode| + cmdflat|/recflat| +
cmdthr|/recthr| + cmdkind|/
reckind| + cmdhome|/cmdsess|/
cmdconn|/cmdvar| + clip| +
bgjobs| + msgs| + scroll| +
models|/model| + variants|/
variant| + now| + tabs|/tab|/
unread|/closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/
tdisc + cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/
activate/tick + tp|; caps scheme
recorded only, theme cli.json
semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52 and
all prior wires kept; validation
native only run-file disabled,
oracle 19406->19534 (128 cases,
prior 19406 byte-identical cmp
prefix) double-run identical sha
351162e5, dump-sa 830495 fn
peak 4741 over5000 0,
segmented native concatenated
0diff rc0 (prior dialogskipwire
32-case and remaining 16-case
dialog segments split a/b in
this round after heap exhaust,
output unchanged), whole-harness heap
arena 256MiB exhausts disclosed,
bin main dump-sa 673371 peak
4025 smoke serve/daemon/root
EOF/submit-EOF rc0,
pty --script dialogvariantwire
self-test and real-bin pty
57/57 closed-state unchanged,
gen.py idempotent double-run no
extra diff; toolchain
ocaml-sci-merge c2ad753
test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending
bear serial rerun after TUI125,
merge review via muse.

Dialogmcpwire wiring landed
(TUI127, parent f15463813365
TUI126 dialogvariantwire,
cumulative 860, WIP not PASS,
native serial rerun after TUI126,
merge review via muse): segment
dialogmcpwire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib mcp_dialog
(tui_dialogs.ml:230) name stable
asc construction, status footer,
search_in_title, current=
initial; space toggle
(tui_app.ml:14620) loading/
pending busy, needs_auth+
integration sign-in, connected
disconnect, other connect, then
loading; enter select (:5787)
needs_auth+integration sign-in
close, failed/needs_auth+error
detail, other nothing stay open.
SLA palette/openmenu had no mcps
kind/name-asc construction/
status toggle semantics. ThHw
gains a dialogmcp switch,
default off so every prior entry
stays frozen and prior oracle
lines stay byte-identical; the
bin entry and the dialogmcpwire
script turn it on (trace appends
dialogmcp one digit).
cmdkind|/reckind| gain mcps
(absent or any other value keeps
prior kinds, palette/openmenu
independently, persisting across
open/close within a script); the
entry name is the server name,
markers !connected/!failed/
!needsauth/!pending/!loading/
!error combinable in any order,
^SearchText is the integration
id, !current marks initial
(absent: first enabled row in
construction order; a disabled
!current falls back the same
way), old entry formats
compatible. Dialogmcp on, the
mcps kind in filter mode
constructs name-asc stable
before the empty-filter ordered
(no Suggested duplicates, no
setting:/session: removal,
!disabled keeps the TUI115
removal caliber) and non-empty
three-key scoring routes; open
captures initial and selects its
row. Space toggles the selected
row and never types into the
filter for this kind: loading/
pending label mcp-busy:<name>
no-op staying open, needsauth+
integration label
mcp-signin:<integration>
closing, connected label
mcp-toggle:<name>:disconnect and
every other status
mcp-toggle:<name>:connect,
both staying open and marking
the row !loading (status markers
replaced, other markers kept;
script caliber). Return:
needsauth+integration signin
closing, failed/needsauth+error
label mcp-detail:<name> staying
open, other rows the modal
continue staying open; nomatch
space/return keeps the nomatch
label staying open. Footer
ctrl+f/ctrl+a/ctrl+r/ctrl+u keep
the modal continue. Commands/
model/agent/sessions/plugins/
themes/variants kinds, skip/
nofilter ordered(enabled) and
prior return/close, closed
typing/backspace/ctrl+c, shift/
ctrl/alt Char and modified
backspace (modal continue),
leader pending leader-consume,
leader expiry fallthrough, paste
literal never entering the
filter and line mode never
painting keep prior routes. The
bin cmds/recents tables stay
empty and kinds stay commands
there, so neither dialog opens
and mcps is unreachable in the
bin: ctrl+p/ctrl+o stay the
empty no-ops, closed typing/
backspace/ctrl+c unchanged; mcps
is script/oracle/native only.
Deviations from lib, disclosed:
busy/continue/detail are labels
only (no settle, no detail panel
body, esc does not return to a
list); category/field entry
encodings keep the script
group_order caliber on an empty
filter; duplicate names toggle
the first enabled matching row.
Not wired, disclosed per item:
mcp real source in bin, status/
integration/error/loading real
fields persistence and paint
(footer status/footer actions/
current marker/scroll_reveal/
scroll_offset sync), detail
panel body and esc back to list,
toggle/signin real side effects
and settle, variants real
source, Variant_selected
persistence, variant.list
opening key, themes real
source/resolve/apply paint,
Theme_selected persistence,
settings return, mode toggle,
plugins real source/fields/
persistence/paint, check/update
real side effects, fold table
in full, scroll paint, other
dialogs palette/order/footer/
kind/mode/state/field/filter/
threshold (worktrees etc),
cmds/settings/sessions/models/
agents/recents real sources and
fields and paint, palette/home/
connected/variants real fields,
remote session lookup and
searching no_match_view, setting
selection side effects,
shortcut/search_footer paint,
favorite/recent rank, free and
provider real fields, connected/
integration/discovering real
fields, detail_text/empty_view,
provider.connect and model.list
real opening, Model_selected/
Session_selected/Agent_selected
side effects, favorite/pinned/
scope persistence,
session_all_projects real
rebuild table source,
tabs_enabled real field,
fuzzysort accents table vs the
TUI112 fold subset caliber, JS
whitespace in full, hide_list/
buttons/footer paint, suggested
real command set, disabled/
current real fields, current
marker paint, Open_selected real
switching side effects, command
real dispatch side effects,
clipboard real read spawn in
bin, image clipboard file chip,
resolve_pasted attachment/SVG/
video, oversized paste toast,
paste folding thresholds full,
ac refresh after paste,
terminal.suspend ctrl+z (suspend
label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, msgs real source in bin,
transcript real total/view/
offset and paint sync in bin,
mouse wheel/scrollbar offset
sync, model variants real source
in bin, agent.cycle.reverse, ac
reverse move, dialog shift-tab
reverse step, 1005 utf8 mouse,
modifyOtherKeys, CSI E/non-1
first field, private-marker
bodies, super+z/super+shift+z
undo/redo and super+a
Select_all, legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
poll-consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, script
injections reply| raw decoder
bytes + cmds|/recents| long
state tables + cmdmode|/
recmode| + cmdflat|/recflat| +
cmdthr|/recthr| + cmdkind|/
reckind| + cmdhome|/cmdsess|/
cmdconn|/cmdvar| + clip| +
bgjobs| + msgs| + scroll| +
models|/model| + variants|/
variant| + now| + tabs|/tab|/
unread|/closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/
tdisc + cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/
activate/tick + tp|; caps scheme
recorded only, theme cli.json
semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52 and
all prior wires kept; validation
native only run-file disabled,
oracle 19534->19662 (128 cases,
prior 19534 byte-identical cmp
prefix) double-run identical sha
3759f63b, dump-sa 840704 fn
peak 4741 over5000 0,
segmented native concatenated
0diff rc0 (prior dialogskipwire
32-case and remaining 16-case
dialog segments split a/b in
this round after heap exhaust,
output unchanged), whole-harness heap
arena 256MiB exhausts disclosed,
bin main dump-sa 681000 peak
4050 smoke serve/daemon/root
EOF/submit-EOF rc0,
pty --script dialogmcpwire
self-test and real-bin pty
57/57 closed-state unchanged,
gen.py idempotent double-run no
extra diff; toolchain
ocaml-sci-merge c2ad753
test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending
bear serial rerun after TUI126,
merge review via muse.

Dialogskillwire wiring landed
(TUI128, parent dcaac8e7077b
TUI127 dialogmcpwire,
cumulative 860, WIP not PASS,
native serial rerun after TUI127,
merge review via muse): segment
dialogskillwire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib skill_dialog
(tui_dialogs.ml:143) Loaded
title name right-padded to
max_width, description
collapse_ws (empty = none),
value id, detail = description;
Loading/Failed options=[] and
render_filter=false, empty_view
Loading skills / Could not load
skills + message; Loaded empty
No skills available, nomatch No
skills found, kind Commands,
size Large, placeholder Search.
Select Skills (tui_app.ml:5806)
Skill_selected value closes;
prompt.skills opens (:4816).
SLA palette/openmenu had no
skills kind/load three states/
render_filter gating/empty view
semantics. ThHw gains a
dialogskill switch, default off
so every prior entry stays
frozen and prior oracle lines
stay byte-identical; the bin
entry and the dialogskillwire
script turn it on (trace appends
dialogskill one digit).
cmdkind|/reckind| gain skills
(absent or any other value keeps
prior kinds, palette/openmenu
independently, persisting across
open/close within a script);
entry id^Name^Description (name
absent = id, old entry formats
compatible); new cmdload|/
recload| loaded|loading|
failed:<msg> (absent or other =
loaded, independent, persisting
across open/close). Dialogskill
on, the skills kind in filter
mode constructs padded title/
collapsed description before
the empty-filter ordered (no
Suggested duplicates, no
setting:/session: removal,
!disabled keeps the TUI115
removal caliber) and non-empty
three-key scoring routes (padded
title participates); space
types into the filter Loaded;
return label skill-selected:<id>
closing. Loading/Failed: empty
table, render_filter off --
typing/backspace/space no-op
label skill-loading /
skill-failed:<msg> staying open,
ctrl+c closes direct, nav/page/
home/end/return modal continue
(return label command-palette-
continue / open-menu-continue),
esc closes, open label skill-
loading / skill-failed:<msg>.
Loaded empty table label skill-
empty staying open, nomatch
label skill-nomatch:<filter>
staying open. Footer ctrl+f/
ctrl+a/ctrl+r/ctrl+u keep the
modal continue. Commands/model/
agent/sessions/plugins/themes/
variants/mcps kinds, skip/
nofilter ordered(enabled) and
prior return/close, closed
typing/backspace/ctrl+c, shift/
ctrl/alt Char and modified
backspace (modal continue),
leader pending leader-consume,
leader expiry fallthrough, paste
literal never entering the
filter and line mode never
painting keep prior routes. The
bin cmds/recents tables stay
empty and kinds stay commands
there, so neither dialog opens
and skills is unreachable in the
bin: ctrl+p/ctrl+o stay the
empty no-ops, closed typing/
backspace/ctrl+c unchanged;
skills is script/oracle/native
only. Deviations from lib,
disclosed: load states and
empty/nomatch views are labels
only (no Large size/placeholder/
detail/empty-view paint);
category/field entry encodings
keep the script group_order
caliber on an empty filter;
name padding counts bytes.
Not wired, disclosed per item:
skills real source in bin, id/
name/description/load real
fields persistence and paint
(Large size/placeholder/detail/
empty-noMatch view paint/current
marker/scroll_reveal/scroll_
offset sync), Skill_selected
side effects, prompt.skills real
opening key, mcp real source/
fields persistence/paint, detail
panel body and esc back to list,
toggle/signin real side effects
and settle, variants real
source, Variant_selected
persistence, variant.list
opening key, themes real
source/resolve/apply paint,
Theme_selected persistence,
settings return, mode toggle,
plugins real source/fields/
persistence/paint, check/update
real side effects, fold table
in full, scroll paint, other
dialogs palette/order/footer/
kind/mode/state/field/filter/
threshold (worktrees etc),
cmds/settings/sessions/models/
agents/recents real sources and
fields and paint, palette/home/
connected/variants real fields,
remote session lookup and
searching no_match_view, setting
selection side effects,
shortcut/search_footer paint,
favorite/recent rank, free and
provider real fields, connected/
integration/discovering real
fields, detail_text/empty_view,
provider.connect and model.list
real opening, Model_selected/
Session_selected/Agent_selected
side effects, favorite/pinned/
scope persistence,
session_all_projects real
rebuild table source,
tabs_enabled real field,
fuzzysort accents table vs the
TUI112 fold subset caliber, JS
whitespace in full, hide_list/
buttons/footer paint, suggested
real command set, disabled/
current real fields, current
marker paint, Open_selected real
switching side effects, command
real dispatch side effects,
clipboard real read spawn in
bin, image clipboard file chip,
resolve_pasted attachment/SVG/
video, oversized paste toast,
paste folding thresholds full,
ac refresh after paste,
terminal.suspend ctrl+z (suspend
label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, msgs real source in bin,
transcript real total/view/
offset and paint sync in bin,
mouse wheel/scrollbar offset
sync, model variants real source
in bin, agent.cycle.reverse, ac
reverse move, dialog shift-tab
reverse step, 1005 utf8 mouse,
modifyOtherKeys, CSI E/non-1
first field, private-marker
bodies, super+z/super+shift+z
undo/redo and super+a
Select_all, legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
poll-consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, script
injections reply| raw decoder
bytes + cmds|/recents| long
state tables + cmdmode|/
recmode| + cmdflat|/recflat| +
cmdthr|/recthr| + cmdkind|/
reckind| + cmdload|/recload| +
cmdhome|/cmdsess|/cmdconn|/
cmdvar| + clip| + bgjobs| +
msgs| + scroll| + models|/
model| + variants|/variant| +
now| + tabs|/tab|/unread|/
closed|/hist|/histidx| +
agents|/agent| + edit|/cursor|/
resize| + tdirs|/tfile|/tclear/
tdisc + cfg|/tui|/envc|/mux|/
speed|/accel|/show|/dismiss/
activate/tick + tp|; caps scheme
recorded only, theme cli.json
semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52 and
all prior wires kept; validation
native only run-file disabled,
oracle 19662->19790 (128 cases,
prior 19662 byte-identical cmp
prefix) double-run identical sha
9db7c8cc, dump-sa 849567 fn
peak 4742 over5000 0,
segmented native concatenated
0diff rc0, whole-harness heap
arena 256MiB exhausts disclosed,
bin main dump-sa 688646 peak
4148 smoke serve/daemon/root
EOF/submit-EOF rc0,
pty --script dialogskillwire
self-test and real-bin pty
57/57 closed-state unchanged,
gen.py idempotent double-run no
extra diff; toolchain
ocaml-sci-merge c2ad753
test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending
bear serial rerun after TUI127,
merge review via muse.

Dialogusagewire wiring landed
(TUI129, parent ebd974765d63
TUI128 dialogskillwire,
cumulative 860, WIP not PASS,
native serial rerun after TUI128,
merge review via muse): segment
dialogusagewire, tui_bin +
tui_host orchestration only, no
lib module re-ported, no new
extern, payload/root untouched.
Delta: lib usage_dialog
(tui_dialogs.ml:704) kind Commands,
empty_view, description;
usage_view_of_json (tui_data.ml:591)
Go windows fiveHour/weekly/monthly
category OpenCode Go footer % used
danger limited first, model rows
name asc footer $ left
selected-only danger out/reached,
category Console limits when Go
present. open_usage
(tui_app.ml:3123) limits opens
select, other views panel; select
Usage_select (:5855) go: row stays
open reopen, model row opens
Usage_model detail. SLA palette/
openmenu had no usage kind/
construction order/footer/view
semantics. ThHw gains a
dialogusage switch, default off
so every prior entry stays
frozen and prior oracle lines
stay byte-identical; the bin
entry and the dialogusagewire
script turn it on (trace appends
dialogusage one digit).
cmdkind|/reckind| gain usage
(absent or any other value keeps
prior kinds, palette/openmenu
independently, persisting across
open/close within a script);
entry value^Title^Description
markers !go/!danger/!left
combinable in any order (old
entry formats compatible); new
cmdview|/recview| limits|loading|
signedout|lines (absent or other
= limits, independent, persisting
across open/close). Dialogusage
on, the usage kind in filter
mode constructs go rows first in
table (window) order with
category OpenCode Go, then model
rows title asc stable with
category Console limits when any
go row is present (original
category kept otherwise), before
the empty-filter ordered (no
Suggested duplicates, no
setting:/session: removal,
!disabled keeps the TUI115
removal caliber) and non-empty
three-key scoring routes; space
types into the filter in limits;
return go: label usage-go:<value>
staying open, model label
usage-model:<value> closing and
becoming reopen current (stored
per dialog, open sel follows).
Loading/signedout/lines: empty
table, render_filter off --
typing/backspace/space no-op
label usage-loading /
usage-signedout / usage-lines
staying open, ctrl+c closes
direct, nav/page/home/end/return
modal continue (return label
command-palette-continue /
open-menu-continue), esc closes,
open label usage-loading /
usage-signedout / usage-lines.
Limits empty table label
usage-empty staying open, nomatch
label usage-nomatch:<filter>
staying open. Footer ctrl+f/
ctrl+a/ctrl+r/ctrl+u keep the
modal continue. Commands/model/
agent/sessions/plugins/themes/
variants/mcps/skills kinds, skip/
nofilter ordered(enabled) and
prior return/close, closed
typing/backspace/ctrl+c, shift/
ctrl/alt Char and modified
backspace (modal continue),
leader pending leader-consume,
leader expiry fallthrough, paste
literal never entering the
filter and line mode never
painting keep prior routes. The
bin cmds/recents tables stay
empty and kinds stay commands
there, so neither dialog opens
and usage is unreachable in the
bin: ctrl+p/ctrl+o stay the
empty no-ops, closed typing/
backspace/ctrl+c unchanged;
usage is script/oracle/native
only. Deviations from lib,
disclosed: view states and
empty/nomatch views are labels
only (no description/empty-view/
footer paint); go window order is
table order (script injection, no
fiveHour/weekly/monthly fixed
order enforced); category/field
entry encodings keep the script
group_order caliber on an empty
filter; model detail is a label
plus reopen-current storage, no
panel. Not wired, disclosed per
item: usage real source JSON/
fetch in bin, value/title/
description/category/footer/
danger/left/view real fields
persistence and paint (footer %
used/$ left selected-only/danger
paint/current marker/scroll_
reveal/scroll_offset sync),
Usage_model detail panel body and
esc back to list, open_usage and
usage.show real opening key,
skills real source/fields
persistence/paint, Skill_selected
side effects, prompt.skills
opening key, mcp real source/
fields persistence/paint, detail
panel body, toggle/signin real
side effects and settle, variants
real source, Variant_selected
persistence, variant.list
opening key, themes real
source/resolve/apply paint,
Theme_selected persistence,
settings return, mode toggle,
plugins real source/fields/
persistence/paint, check/update
real side effects, fold table
in full, scroll paint, other
dialogs palette/order/footer/
kind/mode/state/field/filter/
threshold (worktrees etc),
cmds/settings/sessions/models/
agents/recents real sources and
fields and paint, palette/home/
connected/variants real fields,
remote session lookup and
searching no_match_view, setting
selection side effects,
shortcut/search_footer paint,
favorite/recent rank, free and
provider real fields, connected/
integration/discovering real
fields, detail_text/empty_view,
provider.connect and model.list
real opening, Model_selected/
Session_selected/Agent_selected
side effects, favorite/pinned/
scope persistence,
session_all_projects real
rebuild table source,
tabs_enabled real field,
fuzzysort accents table vs the
TUI112 fold subset caliber, JS
whitespace in full, hide_list/
buttons/footer paint, suggested
real command set, disabled/
current real fields, current
marker paint, Open_selected real
switching side effects, command
real dispatch side effects,
clipboard real read spawn in
bin, image clipboard file chip,
resolve_pasted attachment/SVG/
video, oversized paste toast,
paste folding thresholds full,
ac refresh after paste,
terminal.suspend ctrl+z (suspend
label only, no SIGTSTP),
session.rename ctrl+r (no rename
panel), session.child composer,
app.clear, running/bgjobs real
source in bin, background_all
real side effects, synthetic
queued message, footer/toast
paint, msgs real source in bin,
transcript real total/view/
offset and paint sync in bin,
mouse wheel/scrollbar offset
sync, model variants real source
in bin, agent.cycle.reverse, ac
reverse move, dialog shift-tab
reverse step, 1005 utf8 mouse,
modifyOtherKeys, CSI E/non-1
first field, private-marker
bodies, super+z/super+shift+z
undo/redo and super+a
Select_all, legacy 0x1f alone,
alt split across reads, ESC+NUL
plain, kitty meta+shift select,
chip snapshot, drive-phase
poll-consumed, full UAX29 beyond
th_graphe_next subset, word
grapheme, transcript stitch/clip,
dialog/tab/scrollbar/transcript
mouse targets, edge autoscroll,
clipboard spawn OSC52 only,
editor real-exec, script
injections reply| raw decoder
bytes + cmds|/recents| long
state tables + cmdmode|/
recmode| + cmdflat|/recflat| +
cmdthr|/recthr| + cmdkind|/
reckind| + cmdload|/recload| +
cmdview|/recview| + cmdhome|/
cmdsess|/cmdconn|/cmdvar| +
clip| + bgjobs| + msgs| +
scroll| + models|/model| +
variants|/variant| + now| +
tabs|/tab|/unread|/closed|/
hist|/histidx| + agents|/
agent| + edit|/cursor|/resize| +
tdirs|/tfile|/tclear/tdisc +
cfg|/tui|/envc|/mux|/speed|/
accel|/show|/dismiss/activate/
tick + tp|; caps scheme
recorded only, theme cli.json
semantics, focus/resize
invalidate, sync/truecolor
disclosure, mouse status, enter
1003h+1015h, selwire OSC52 and
all prior wires kept; validation
native only run-file disabled,
oracle 19790->19918 (128 cases,
prior 19790 byte-identical cmp
prefix) double-run identical sha
f38ea429, dump-sa DUMPSA fn
peak FNPEAK over5000 0,
segmented native concatenated
0diff rc0, whole-harness heap
arena 256MiB exhausts disclosed,
bin main dump-sa BINDUMP peak
BINPEAK smoke serve/daemon/root
EOF/submit-EOF rc0,
pty --script dialogusagewire
self-test and real-bin pty
57/57 closed-state unchanged,
gen.py idempotent double-run no
extra diff; toolchain
ocaml-sci-merge c2ad753
test_sla/main build-asm
SA_STD_PATH sci_local;
video_generation dirty kept out,
oracle .cmo churn excluded, AJ2
untouched, mini Kit untouched,
not added to 25027; WIP not PASS
cumulative 860 native pending
bear serial rerun after TUI128,
merge review via muse.

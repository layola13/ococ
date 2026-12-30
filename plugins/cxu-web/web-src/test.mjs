// Pure-logic tests migrated from the previous front-end:
// markdown, diff coloring, shape normalization, SSE classify.
import assert from "node:assert";
import { readFileSync } from "node:fs";
import { markdown, diffLines, esc } from "./src/lib/markdown.js";
import { classifyEvent, normModels, normRelay, normSession, msgParts, toolSummary } from "./src/lib/normalize.js";
import { asArray, unwrap } from "./src/lib/api.js";
import { formatBytes, formatPercent, formatUptime, progressColor, fpsColor } from "./src/lib/hostmetrics.js";
import { joinServerPath, serverFileURL, mentionFile, mentionFiles, mergeMentioned } from "./src/lib/mention.js";
import { createPendingTracker, normPendingForms, normPendingPerms } from "./src/lib/pending.js";
import { applyLiveEvent } from "./src/lib/live.js";
import { HISTORY_PAGE_SIZE, historyPath, parseHistoryPage } from "./src/lib/history.js";
import { themeById, THEMES, alpha } from "./src/lib/theme.js";
import { createTerm, feedTerm, termText, termLines, keyToPty, keyReleaseToPty, kittyFlags, KITTY_MAX_STACK, KITTY_SERIAL_MAX, parsePtyFrame, createPtyDecoder, tabPtyFrame, ptyConnectUrl, clampSize, estimateSize, color256, charWidth, resizeTerm, createTermTabs, addTermTab, setTabSession, setTabStatus, feedTab, tabFrame, selectTermTab, closeTermTab, activeTermTab, termTabTitle, failTermTab, restartTermTab, isTabLive, planTermReconnect, planTermRetry, markTabConnected, reconnectDelay, TERM_RECONNECT_MAX, takeTermReplies, takeTermClipboard, writeClipboardTexts, OSC52_MAX_B64, pasteText, focusEvent, mouseTracking, encodeMouse, createMouseGate, alternateScrollActive, createAlternateScrollGate, setTermCellSize, setTermWindowGeometry, expireSyncOutput, syncOutputActive, syncDeadline, termPresentation, presentedScrollTop, setPresentedScrollTop, SYNC_TIMEOUT_MS, SYNC_MAX_CHARS, styleCss, TERM_FG, TERM_BG, TERM_UPLOAD_MAX, shellQuotePath, termUploadInsert, termPasteFiles, termDropFiles, uploadTermFiles } from "./src/lib/terminal.js";

let n = 0;
const ok = (cond, name) => { assert(cond, name); n++; };

ok(esc('<a>&"') === "&lt;a&gt;&amp;&quot;", "esc");
ok(markdown("# Hi\n\n**bold** and `code`").includes("<h1>Hi</h1>"), "md heading");
ok(markdown("**bold**").includes("<strong>bold</strong>"), "md bold");
ok(markdown("```js\nlet x=1<2;\n```").includes("let x=1&lt;2;"), "md code escaped");
ok(markdown("- a\n- b").includes("<li>a</li>") && markdown("- a\n- b").includes("<li>b</li>"), "md list");
ok(markdown("|a|b|\n|-|-|\n|1|2|").includes("<th>a</th>"), "md table");
ok(!markdown("<script>alert(1)</script>").includes("<script>"), "md xss escaped");
ok(diffLines("+a\n-b\n@@ x\n ctx")[0].cls === "d-add", "diff add");
ok(diffLines("+a\n-b")[1].cls === "d-del", "diff del");
ok(unwrap({ data: [1] })[0] === 1, "unwrap");
ok(asArray({ items: [1, 2] }).length === 2, "asArray items");
ok(normSession({ id: "s1", title: "T", time: { updated: 5 } }).updated === 5, "normSession");
ok(normModels([{ id: "p", models: { m1: { name: "M1" } } }])[0].id === "m1", "normModels nested");
ok(normModels([{ providerID: "p", id: "m" }, { providerID: "p", id: "m" }]).length === 1, "normModels dedupe");
const relay = normRelay({ providers: [{ name: "r", groups: [{ name: "g", models: ["a"], hasKey: true }] }] });
ok(relay[0].groups[0].hasKey && relay[0].groups[0].models[0] === "a", "normRelay");
ok(msgParts({ parts: "hi" })[0].text === "hi", "msgParts string");
ok(normRelay({ providers: [{ name: "r", groups: [{ name: "g", responseProtocol: "anthropic", hasKey: true, models: [] }] }] })[0].groups[0].protocol === "anthropic", "normRelay responseProtocol");
ok(toolSummary({ name: "bash", state: { status: "completed", content: [{ type: "text", text: "out42" }] } }, "tool").detail.includes("out42"), "toolSummary state.content");
ok(msgParts({ type: "user", text: "hi", files: [{ uri: "data:image/png;base64,x", name: "a.png", mime: "image/png" }] }).length === 2, "msgParts user files");

ok(toolSummary({ tool: "bash", state: { status: "completed", output: "ok" } }, "tool").cls === "ok", "toolSummary");
ok(classifyEvent(JSON.stringify({ type: "session.text.delta", properties: { sessionID: "s", delta: "x" } })).kind === "text", "sse text");
ok(classifyEvent(JSON.stringify({ type: "session.reasoning.delta", properties: { delta: "y" } })).kind === "reasoning", "sse reasoning");
ok(classifyEvent(JSON.stringify({ type: "session.execution.succeeded", properties: {} })).kind === "done", "sse done");
ok(classifyEvent(JSON.stringify({ type: "permission.asked", properties: { id: "1" } })).kind === "permission", "sse permission");
ok(classifyEvent("not json") === null, "sse bad json");
ok(classifyEvent(JSON.stringify({ type: "permission.replied", data: { sessionID: "s", requestID: "1" } })).kind === "permission-done", "sse permission replied");
ok(classifyEvent(JSON.stringify({ type: "form.created", data: { form: { id: "f", sessionID: "s", fields: [] } } })).kind === "form", "sse form created");
ok(classifyEvent(JSON.stringify({ type: "form.created", data: { form: { id: "f", sessionID: "s" } } })).sid === "s", "sse form sid");
ok(classifyEvent(JSON.stringify({ type: "form.cancelled", data: { id: "f", sessionID: "s" } })).kind === "form-done", "sse form cancelled");
ok(classifyEvent(JSON.stringify({ type: "session.renamed", data: { sessionID: "s" } })).kind === "sessions", "sse renamed refresh");
ok(classifyEvent(JSON.stringify({ type: "session.archived", data: {} })).kind === "sessions", "sse archived refresh");
ok(classifyEvent(JSON.stringify({ type: "session.execution.started", data: { sessionID: "s" } })).kind === "started", "sse started");

ok(themeById("dark").id === "codex-dark", "theme migrate dark");
ok(themeById("nope").id === "codex-dark", "theme fallback");
ok(THEMES.length === 19, "theme list matches cxu theme-config");
ok(alpha("#3A3A3A", 0.14) === "rgba(58,58,58,0.14)", "divider alpha dark");
ok(themeById("official-black").divider === "#FFFFFF", "official-black dividerBase");
ok(themeById("sakura-pink").muted === "#414942", "sakura textSecondary");
const term = createTerm();
feedTerm(term, "hello\r\nworld");
ok(termText(term) === "hello\nworld", "term plain lines");
feedTerm(term, "\rHELLO");
ok(termText(term).startsWith("hello\nHELLO"), "term CR overwrite");
const t2 = createTerm();
feedTerm(t2, "\x1b[31mred\x1b[0m plain");
ok(termLines(t2)[0][0].text === "red" && termLines(t2)[0][0].style.fg, "term SGR color span");
ok(termLines(t2)[0][1].text === " plain" && !termLines(t2)[0][1].style.fg, "term SGR reset");
const t3 = createTerm();
feedTerm(t3, "abc\x1b[2J\x1b[Hx");
ok(termText(t3) === "x", "term clear screen");
const t4 = createTerm();
feedTerm(t4, "abcdef\r\x1b[Kxy");
ok(termText(t4) === "xy", "term erase line");
const t5 = createTerm();
feedTerm(t5, "ab\b\bc");
ok(termText(t5) === "cb", "term backspace overwrite");
const t6 = createTerm();
feedTerm(t6, "\x1b[38;5;196mX\x1b[48;2;1;2;3mY");
ok(termLines(t6)[0][0].style.fg === color256(196), "term 256 color");
ok(termLines(t6)[0][1].style.bg === "rgb(1,2,3)", "term truecolor bg");
const t7 = createTerm();
feedTerm(t7, "\x1b]0;title\x07hi\x1b[1mB");
ok(termText(t7) === "hiB" && termLines(t7)[0][1].style.bold, "term OSC stripped + bold");
const t8 = createTerm();
feedTerm(t8, "a\x1b[3");
feedTerm(t8, "2mg");
ok(termText(t8) === "ag" && termLines(t8)[0][1].style.fg, "term split escape across chunks");
ok(keyToPty({ key: "Enter" }) === "\r", "key Enter");
ok(keyToPty({ key: "c", ctrlKey: true }) === "\x03", "key ctrl-c");
ok(keyToPty({ key: "ArrowUp" }) === "\x1b[A", "key arrow");
ok(keyToPty({ key: "Tab", shiftKey: true }) === "\x1b[Z", "key shift-tab");
ok(keyToPty({ key: "x", altKey: true }) === "\x1bx", "key alt-x");
ok(keyToPty({ key: "v", metaKey: true }) === null, "key meta passthrough");
ok(keyToPty({ key: "F5" }) === "\x1b[15~", "key F5");
ok(parsePtyFrame("out").text === "out", "frame text");
const meta = parsePtyFrame(new Uint8Array([0, ...new TextEncoder().encode('{"cursor":42}')]));
ok(meta.kind === "meta" && meta.cursor === 42, "frame meta cursor");
ok(parsePtyFrame(new TextEncoder().encode("hi")).text === "hi", "frame binary output");
ok(ptyConnectUrl({ protocol: "https:", host: "h:1" }, "a/b", "t k", 7) === "wss://h:1/api/pty/a%2Fb/connect?ticket=t%20k&cursor=7", "pty url");
ok(clampSize(1, 9999).cols === 20 && clampSize(1, 9999).rows === 200, "clamp size");
ok(estimateSize(720, 340, 7.2, 17).cols === 100, "estimate size");
// --- terminal multi-tab state machine ---
const tabs = createTermTabs();
ok(tabs.tabs.length === 0 && activeTermTab(tabs) === null, "tabs empty state");
const ta = addTermTab(tabs);
const tb = addTermTab(tabs);
ok(ta.key !== tb.key && ta.seq === 1 && tb.seq === 2, "tabs distinct key/seq");
ok(activeTermTab(tabs).key === tb.key, "tabs new tab becomes active");
ok(ta.status === "starting" && isTabLive(ta), "tab starts in starting");
setTabSession(tabs, ta.key, { id: "pty-a", cwd: "/home/u/proj-a", command: "/bin/bash", size: { cols: 80, rows: 24 } });
setTabSession(tabs, tb.key, { id: "pty-b", cwd: "/home/u/proj-b", command: "/bin/zsh", size: { cols: 100, rows: 30 } });
setTabStatus(tabs, ta.key, "connected"); setTabStatus(tabs, tb.key, "connected");
feedTab(tabs, ta.key, "AAA-ONLY\r\n");
feedTab(tabs, tb.key, "BBB-ONLY\r\n");
ok(termText(ta.term).includes("AAA-ONLY") && !termText(ta.term).includes("BBB"), "tab A buffer isolated");
ok(termText(tb.term).includes("BBB-ONLY") && !termText(tb.term).includes("AAA"), "tab B buffer isolated");
selectTermTab(tabs, ta.key);
feedTab(tabs, tb.key, "BBB-MORE\r\n"); // background tab keeps buffering
ok(activeTermTab(tabs).key === ta.key && termText(tb.term).includes("BBB-MORE"), "switch keeps bg buffering, no crosstalk");
selectTermTab(tabs, "nope");
ok(activeTermTab(tabs).key === ta.key, "select unknown tab is no-op");
tabFrame(tabs, ta.key, { kind: "meta", cursor: 11 });
tabFrame(tabs, tb.key, { kind: "meta", cursor: 22 });
ok(ta.cursor === 11 && tb.cursor === 22, "tab cursors independent");
ok(termTabTitle(ta, "终端") === "终端 1 · proj-a", "tab title seq + cwd basename");
ok(termTabTitle({ seq: 3, cwd: "", command: "/bin/bash" }, "Terminal") === "Terminal 3 · bash", "tab title falls back to command basename");
ok(termTabTitle({ seq: 4, cwd: "/", command: "" }, "Terminal") === "Terminal 4", "tab title seq only, nothing invented");
// new-tab failure does not disturb existing tabs
const tc = addTermTab(tabs);
failTermTab(tabs, tc.key, "boom");
ok(tc.status === "error" && tc.error === "boom" && !isTabLive(tc), "failed new tab has error state");
ok(ta.status === "connected" && tb.status === "connected" && termText(ta.term).includes("AAA-ONLY"), "failure leaves existing tabs untouched");
restartTermTab(tabs, tc.key);
ok(tc.status === "starting" && tc.error === null && tc.id === null && termText(tc.term).trim() === "", "retry resets same tab");
// closing non-active keeps active; late frames for closed tab dropped
const removedB = closeTermTab(tabs, tb.key);
ok(removedB.id === "pty-b" && activeTermTab(tabs).key === tc.key, "close non-active keeps active, returns own session");
feedTab(tabs, tb.key, "GHOST");
ok(!tabs.tabs.some((x) => x.key === tb.key), "closed tab not resurrected by late frame");
// closing active falls to right neighbor, then left, then empty
const td = addTermTab(tabs); // tabs: a, c, d ; active d
selectTermTab(tabs, tc.key);
closeTermTab(tabs, tc.key);
ok(activeTermTab(tabs).key === td.key, "close active selects right neighbor");
closeTermTab(tabs, td.key);
ok(activeTermTab(tabs).key === ta.key, "close active at end selects left neighbor");
closeTermTab(tabs, ta.key);
ok(tabs.tabs.length === 0 && activeTermTab(tabs) === null, "closing last tab returns to empty state");
const te = addTermTab(tabs);
ok(te.seq === 5, "seq never reused after closes");
ok(closeTermTab(tabs, "nope") === null && tabs.tabs.length === 1, "close unknown tab is no-op");

// --- alt-screen + wide chars (red probe first) ---
const at = createTerm(10, 4);
feedTerm(at, "main-one\r\nmain-two");
at.scrollTop = 123;
feedTerm(at, "\x1b[?1049h");
ok(at.alt === true && termText(at).trim() === "", "1049 enter alt cleared");
feedTerm(at, "\x1b[HALT-TEXT\x1b[31mR\x1b[0m");
ok(termText(at).startsWith("ALT-TEXT"), "alt content written");
feedTerm(at, "\r\x1b[Kxy");
ok(termText(at).startsWith("xy"), "alt CR + erase line");
feedTerm(at, "\x1b[2J\x1b[Hzz");
ok(termText(at).startsWith("zz") && !termText(at).includes("ALT"), "alt clear screen only alt");
at.scrollTop = 7;
feedTerm(at, "\x1b[?1049l");
ok(at.alt === false && termText(at) === "main-one\nmain-two", "1049 exit restores main buffer");
ok(at.row === 1 && at.col === 8, "1049 exit restores saved cursor");
ok(at.scrollTop === 123, "1049 exit restores main scroll position");
// 47: no cursor save, alt content preserved across switches
const a47 = createTerm(10, 4);
feedTerm(a47, "ab\r\ncd");
feedTerm(a47, "\x1b[?47h");
ok(a47.alt && a47.row === 1 && a47.col === 2, "47 enter keeps cursor, no save");
feedTerm(a47, "\x1b[HX");
feedTerm(a47, "\x1b[?47l");
ok(!a47.alt && termText(a47) === "ab\ncd" && a47.row === 0 && a47.col === 1, "47 exit cursor carries, main intact");
feedTerm(a47, "\x1b[?47h");
ok(termText(a47).startsWith("X"), "47 re-enter preserves alt content");
feedTerm(a47, "\x1b[?1047l");
ok(!a47.alt, "1047 exit to main");
feedTerm(a47, "\x1b[?47h");
ok(termText(a47).trim() === "", "1047 exit cleared alt before normal");
feedTerm(a47, "Q\x1b[?1047l\x1b[?1047h");
ok(a47.alt && termText(a47).trim() === "", "1047 enter clears alt");
// 1048 save/restore cursor (+style), independent of alt
const a48 = createTerm(10, 4);
feedTerm(a48, "\x1b[31mab\x1b[?1048h\x1b[0m\r\nxyz\x1b[?1048lZ");
ok(a48.row === 0 && a48.col === 3 && termLines(a48)[0][0].style.fg, "1048 save/restore cursor+style");
// malformed: repeat enter / exit without enter keep main
const am = createTerm(10, 4);
feedTerm(am, "keep\x1b[?1049l");
ok(!am.alt && termText(am) === "keep" && am.col === 4, "exit without enter is no-op");
feedTerm(am, "\x1b[?1049hALT1\x1b[?1049hALT2\x1b[?1049l");
ok(!am.alt && termText(am) === "keep" && am.col === 4, "repeat 1049 enter keeps original main+cursor");
feedTerm(am, "\x1b[?47h\x1b[?1049h\x1b[?47l");
ok(!am.alt && termText(am) === "keep", "mixed enter/exit modes do not lose main");
// per-tab alt isolation
const atabs = createTermTabs();
const tA = addTermTab(atabs, { cols: 10, rows: 4 });
const tB = addTermTab(atabs, { cols: 10, rows: 4 });
feedTab(atabs, tA.key, "A-main\x1b[?1049hA-alt");
feedTab(atabs, tB.key, "B-main");
ok(tA.term.alt && !tB.term.alt && termText(tB.term) === "B-main", "alt state per tab isolated");
feedTab(atabs, tA.key, "\x1b[?1049l");
ok(termText(tA.term) === "A-main" && termText(tB.term) === "B-main", "tab alt exit restores only own main");
// alt LF scrolls within screen height, main scrollback untouched
const asc = createTerm(10, 3);
feedTerm(asc, "m1\r\nm2\x1b[?1049h\x1b[Ha\r\nb\r\nc\r\nd");
ok(termText(asc) === "b\nc\nd", "alt LF scrolls alt screen");
feedTerm(asc, "\x1b[?1049l");
ok(termText(asc) === "m1\nm2", "alt scroll does not touch main");
// resize syncs alt + main, no crash, wide split at boundary blanked
const arz = createTerm(6, 3);
feedTerm(arz, "main\x1b[?1049h\x1b[Habc\xe4\xb8\xad");
resizeTerm(arz, 4, 2);
ok(arz.cols === 4 && arz.screenRows === 2 && arz.rows.length === 2, "resize alt dims");
ok(!termText(arz).includes("\u4e2d"), "resize truncating wide char blanks it, no half");
resizeTerm(arz, 10, 5);
feedTerm(arz, "\x1b[5;10H!");
ok(termText(arz).split("\n")[4].endsWith("!"), "resize grow alt addressable");
feedTerm(arz, "\x1b[?1049l");
ok(termText(arz) === "main" && arz.cols === 10, "resize keeps main, exit after resize ok");
// wide / zero width table
ok(charWidth("\u4e2d") === 2 && charWidth("\u30a2") === 2 && charWidth("\ud55c") === 2, "CJK wide = 2");
ok(charWidth("\uff21") === 2 && charWidth("\uffe5") === 2, "fullwidth = 2");
ok(charWidth("\u{1f600}") === 2 && charWidth("\u{1f525}") === 2 && charWidth("\u2b50") === 2, "common emoji = 2");
ok(charWidth("a") === 1 && charWidth("\u00e9") === 1 && charWidth("\u2500") === 1, "narrow = 1");
ok(charWidth("\u0301") === 0 && charWidth("\ufe0f") === 0 && charWidth("\u200d") === 0, "combining/VS/ZWJ = 0");
const wt = createTerm(10, 4);
feedTerm(wt, "a\u4e2db");
ok(wt.col === 4 && termText(wt) === "a\u4e2db", "wide advances cursor 2");
feedTerm(wt, "\re\u0301x");
ok(wt.col === 2 && termText(wt).startsWith("e\u0301x"), "combining attaches, no advance");
const wz = createTerm(10, 4);
feedTerm(wz, "\u{1f468}\u200d\u{1f469}\u200d\u{1f467}!");
ok(wz.col === 3, "ZWJ emoji sequence is one 2-col cell");
const wsk = createTerm(10, 4);
feedTerm(wsk, "\u{1f44d}\u{1f3fd}!");
ok(wsk.col === 3, "skin tone modifier zero width");
const wv = createTerm(10, 4);
feedTerm(wv, "\u2764\ufe0f!");
ok(wv.col === 3, "heart+VS16 two cols");
// wrap: wide char never split at line end
const ww = createTerm(5, 4);
feedTerm(ww, "abcd\u4e2dx");
ok(termText(ww) === "abcd\n\u4e2dx" && ww.row === 1 && ww.col === 3, "wide at last col wraps whole, blank left");
const ww2 = createTerm(5, 4);
feedTerm(ww2, "abc\u4e2dy");
ok(termText(ww2) === "abc\u4e2d\ny", "wide exact fit then wrap on next char");
const ww3 = createTerm(5, 4);
feedTerm(ww3, "abcdeZ");
ok(termText(ww3) === "abcde\nZ", "narrow autowrap deferred");
// overwrite / erase wide halves
const wo = createTerm(10, 4);
feedTerm(wo, "\u4e2d\u6587\rx");
ok(termText(wo) === "x \u6587", "overwrite wide head clears continuation");
const wo2 = createTerm(10, 4);
feedTerm(wo2, "\u4e2d\u6587\r\x1b[Cx");
ok(termText(wo2) === " x\u6587", "overwrite wide continuation blanks head");
const we = createTerm(10, 4);
feedTerm(we, "a\u4e2db\r\x1b[C\x1b[K");
ok(termText(we) === "a", "erase line from wide head removes both halves");
const we2 = createTerm(10, 4);
feedTerm(we2, "\u4e2d\u6587\r\x1b[2X");
ok(termText(we2) === "  \u6587", "erase chars over wide pair blanks both halves");
// scroll region inside alt (vim-style)
const sr = createTerm(10, 4);
feedTerm(sr, "\x1b[?1049h\x1b[Ha\r\nb\r\nc\r\nd\x1b[2;3r\x1b[3;1H\r\n");
ok(termText(sr) === "a\nc\n\nd", "DECSTBM region LF scrolls region only");
feedTerm(sr, "\x1b[r\x1b[?1049l");
ok(!sr.alt, "region reset + alt exit");

// --- DSR/DA/DECRQM query replies (red probe first: CSI 6n
// produced no reply at all before this section) ---
const ask = (t, s) => { feedTerm(t, s); return takeTermReplies(t); };
const q1 = createTerm(80, 24);
ok(ask(q1, "ab\r\ncd\x1b[6n") === "\x1b[2;3R", "DSR 6n CPR 1-based");
ok(ask(q1, "\x1b[5n") === "\x1b[0n", "DSR 5n ready");
ok(termText(q1) === "ab\ncd" && q1.row === 1 && q1.col === 2, "queries do not pollute screen/cursor");
ok(takeTermReplies(q1) === "", "drain clears reply queue");
const qsplit = createTerm(80, 24);
feedTerm(qsplit, "x\x1b[");
ok(takeTermReplies(qsplit) === "", "split query: no reply before complete");
ok(ask(qsplit, "6") === "" && ask(qsplit, "n") === "\x1b[1;2R", "split query across chunks answered once complete");
const qalt = createTerm(10, 4);
feedTerm(qalt, "main\x1b[?1049h\x1b[3;5H");
ok(ask(qalt, "\x1b[6n") === "\x1b[3;5R", "CPR in alt uses alt cursor");
feedTerm(qalt, "\x1b[?1049l");
ok(ask(qalt, "\x1b[6n") === "\x1b[1;5R" && termText(qalt) === "main", "CPR after alt exit uses restored main cursor");
const qscroll = createTerm(10, 3);
feedTerm(qscroll, "1\r\n2\r\n3\r\n4\r\n5");
ok(ask(qscroll, "\x1b[6n") === "\x1b[3;2R", "CPR main scrollback is screen-relative");
const qwrap = createTerm(5, 4);
feedTerm(qwrap, "abcde");
ok(ask(qwrap, "\x1b[6n") === "\x1b[1;5R", "CPR wrap-pending reports last column");
feedTerm(qwrap, "Z");
ok(termText(qwrap) === "abcde\nZ", "query does not clear wrap-pending");
const qtab = createTermTabs();
const qtA = addTermTab(qtab, { cols: 10, rows: 4 });
const qtB = addTermTab(qtab, { cols: 10, rows: 4 });
feedTab(qtab, qtA.key, "aaa\x1b[6n");
feedTab(qtab, qtB.key, "b\x1b[6n");
ok(takeTermReplies(qtA.term) === "\x1b[1;4R" && takeTermReplies(qtB.term) === "\x1b[1;2R", "replies per tab independent");
// DA1/DA2/DA3 + DECID; only implemented capability claimed
const qda = createTerm(80, 24);
ok(ask(qda, "\x1b[c") === "\x1b[?62;22c", "DA1 VT220 + ANSI color only");
ok(ask(qda, "\x1b[0c") === "\x1b[?62;22c", "DA1 explicit 0");
ok(ask(qda, "\x1b[>c") === "\x1b[>1;0;0c" && ask(qda, "\x1b[>0c") === "\x1b[>1;0;0c", "DA2");
ok(ask(qda, "\x1b[=c") === "\x1bP!|00000000\x1b\\", "DA3 unit id DCS form");
ok(ask(qda, "\x1bZ") === "\x1b[?62;22c", "DECID equals DA1");
ok(ask(qda, "\x1b[1c\x1b[>1c\x1b[?c") === "", "DA nonzero/private forms not answered");
// DEC private DSR
const qd = createTerm(80, 24);
feedTerm(qd, "\x1b[2;3H");
ok(ask(qd, "\x1b[?6n") === "\x1b[?2;3R", "DECXCPR");
ok(ask(qd, "\x1b[?15n") === "\x1b[?11n", "printer status not ready");
ok(ask(qd, "\x1b[?25n") === "\x1b[?20n", "UDK unlocked");
ok(ask(qd, "\x1b[?26n") === "\x1b[?27;1;0;0n", "keyboard status");
ok(ask(qd, "\x1b[?53n") === "\x1b[?50n" && ask(qd, "\x1b[?55n") === "\x1b[?50n", "no locator");
ok(ask(qd, "\x1b[?56n") === "\x1b[?57;0n", "locator type unidentifiable");
ok(ask(qd, "\x1b[?62n") === "\x1b[0*{", "macro space none");
ok(ask(qd, "\x1b[?63;7n") === "\x1bP7!~0000\x1b\\", "macro checksum with request id");
ok(ask(qd, "\x1b[?75n") === "\x1b[?70n", "data integrity no errors");
ok(ask(qd, "\x1b[?85n") === "\x1b[?83n", "not multi-session");
ok(ask(qd, "\x1b[?999n\x1b[??6n\x1b[?6;1n\x1b[9n") === "", "unknown/malformed DSR not answered");
// DECRQM state matches real modes
const qm = createTerm(80, 24);
ok(ask(qm, "\x1b[?1049$p") === "\x1b[?1049;2$y", "DECRQM 1049 reset in main");
feedTerm(qm, "\x1b[?1049h");
ok(ask(qm, "\x1b[?1049$p\x1b[?47$p\x1b[?1047$p") === "\x1b[?1049;1$y\x1b[?47;1$y\x1b[?1047;1$y", "DECRQM alt modes set in alt");
feedTerm(qm, "\x1b[?1049l\x1b[?25l");
ok(ask(qm, "\x1b[?25$p") === "\x1b[?25;2$y" && !termLines(qm).flat().some((x) => x.cursor), "DECRQM 25 hidden + no cursor span");
feedTerm(qm, "\x1b[?25h");
ok(ask(qm, "\x1b[?25$p") === "\x1b[?25;1$y" && termLines(qm).flat().some((x) => x.cursor), "DECRQM 25 shown + cursor span");
ok(ask(qm, "\x1b[?2004$p\x1b[?1$p\x1b[?1004$p\x1b[?7$p") === "\x1b[?2004;2$y\x1b[?1;2$y\x1b[?1004;2$y\x1b[?7;1$y", "DECRQM defaults 2004/1/1004/7");
feedTerm(qm, "\x1b[?2004h\x1b[?1h\x1b[?1004h\x1b[?7l");
ok(ask(qm, "\x1b[?2004$p\x1b[?1$p\x1b[?1004$p\x1b[?7$p") === "\x1b[?2004;1$y\x1b[?1;1$y\x1b[?1004;1$y\x1b[?7;2$y", "DECRQM after DECSET");
ok(ask(qm, "\x1b[?9999$p") === "\x1b[?9999;0$y", "DECRQM unknown mode not recognized");
ok(ask(qm, "\x1b[?1005$p\x1b[?2026$p") === "\x1b[?1005;2$y\x1b[?2026;2$y", "DECRQM 1005/2026 tracked reset");
ok(ask(qm, "\x1b[?2$p\x1b[?8$p") === "\x1b[?2;3$y\x1b[?8;3$y", "DECRQM permanently set modes");
ok(ask(qm, "\x1b[4$p\x1b[20$p\x1b[2$p\x1b[12$p\x1b[999$p") === "\x1b[4;2$y\x1b[20;2$y\x1b[2;4$y\x1b[12;3$y\x1b[999;0$y", "DECRQM ANSI modes");
ok(ask(qm, "\x1b[$p\x1b[>25$p") === "", "DECRQM malformed not answered");
// mode behaviors behind the DECRQM answers
ok(keyToPty({ key: "ArrowUp" }, qm) === "\x1bOA" && keyToPty({ key: "Home" }, qm) === "\x1bOH", "app cursor keys SS3");
ok(pasteText(qm, "a\x1b[201~b") === "\x1b[200~ab\x1b[201~", "bracketed paste wraps + strips marker");
ok(focusEvent(qm, true) === "\x1b[I" && focusEvent(qm, false) === "\x1b[O", "focus events when 1004 set");
const qins = createTerm(10, 4);
feedTerm(qins, "abcd\r\x1b[4hX");
ok(termText(qins) === "Xabcd" && ask(qins, "\x1b[4$p") === "\x1b[4;1$y", "insert mode shifts + DECRQM set");
feedTerm(qins, "\x1b[4l\rY");
ok(termText(qins) === "Yabcd", "replace mode overwrites again");
const qlnm = createTerm(10, 4);
feedTerm(qlnm, "ab\x1b[20h\ncd");
ok(termText(qlnm) === "ab\ncd" && ask(qlnm, "\x1b[20$p") === "\x1b[20;1$y", "LNM LF implies CR");
const qkey = createTerm(10, 4);
feedTerm(qkey, "\x1b[?66h\x1b[?67h");
ok(keyToPty({ key: "5", code: "Numpad5" }, qkey) === "\x1bOu", "app keypad SS3");
ok(keyToPty({ key: "Backspace" }, qkey) === "\b", "backarrow sends BS when 67 set");
ok(ask(qkey, "\x1b[?66$p\x1b[?67$p") === "\x1b[?66;1$y\x1b[?67;1$y", "DECRQM 66/67");
// XTSAVE/XTRESTORE, and prefix forms must not fall through
const qsave = createTerm(10, 4);
feedTerm(qsave, "\x1b[?25l\x1b[?25s\x1b[?25h\x1b[2;3r\x1b[?25r");
ok(qsave.modes.cursorVisible === false && qsave.region && qsave.region.top === 1, "XTRESTORE restores mode, not DECSTBM");
const qkitty = createTerm(10, 4);
feedTerm(qkitty, "ab\x1b[s\r\nxy\x1b[?u\x1b[>1u\x1b[1u");
ok(qkitty.row === 1 && qkitty.col === 2 && takeTermReplies(qkitty) === "\x1b[?0u"
  && kittyFlags(qkitty) === 1,
  "kitty query replies, push applies, Ps u does not restore cursor");
feedTerm(qkitty, "\x1b[>4;2mZ");
ok(termText(qkitty) === "ab\nxyZ" && !termLines(qkitty).flat().some((x) => x.style && x.style.bold), "modifyOtherKeys does not apply SGR");
// XTWINOPS / XTVERSION / DECREQTPARM
const qw = createTerm(80, 24);
ok(ask(qw, "\x1b[11t") === "\x1b[1t", "XTWINOPS 11t not iconified");
ok(ask(qw, "\x1b[18t") === "\x1b[8;24;80t", "XTWINOPS 18t text area chars");
ok(ask(qw, "\x1b[19t") === "\x1b[9;24;80t", "XTWINOPS 19t screen chars");
ok(ask(qw, "\x1b[14t\x1b[16t\x1b[13t\x1b[15t") === "", "pixel/position reports unknown: not answered, not invented");
setTermCellSize(qw, 8, 16);
ok(ask(qw, "\x1b[14t") === "\x1b[4;384;640t" && ask(qw, "\x1b[16t") === "\x1b[6;16;8t", "XTWINOPS pixel size from measured cell");
feedTerm(qw, "\x1b]2;my title\x07\x1b]1;icon\x07");
ok(ask(qw, "\x1b[21t") === "\x1b]lmy title\x1b\\" && ask(qw, "\x1b[20t") === "\x1b]Licon\x1b\\", "XTWINOPS title/icon label");
ok(ask(qw, "\x1b[>0q") === "\x1bP>|cxu-web-terminal\x1b\\", "XTVERSION");
ok(ask(qw, "\x1b[x") === "\x1b[2;1;1;1;1;1;0x" && ask(qw, "\x1b[1x") === "\x1b[3;1;1;1;1;1;0x", "DECREQTPARM");
ok(ask(qw, "\x1b[2x\x05") === "", "DECREQTPARM 2 + ENQ not answered");
// OSC color queries
const qo = createTerm(80, 24);
ok(TERM_FG === "#e6e6e6" && TERM_BG === "#0b0e14", "terminal default colors match CSS");
ok(ask(qo, "\x1b]10;?\x07") === "\x1b]10;rgb:e6e6/e6e6/e6e6\x07", "OSC10 fg query BEL mirror");
ok(ask(qo, "\x1b]11;?\x1b\\") === "\x1b]11;rgb:0b0b/0e0e/1414\x1b\\", "OSC11 bg query ST mirror");
feedTerm(qo, "\x1b]11;rgb:ff/00/80\x07");
ok(ask(qo, "\x1b]11;?\x07") === "\x1b]11;rgb:ffff/0000/8080\x07" && qo.bg === "#ff0080", "OSC11 set then query");
ok(ask(qo, "\x1b]4;1;?\x07") === "\x1b]4;1;rgb:efef/4444/4444\x07", "OSC4 palette query");
feedTerm(qo, "\x1b]4;1;#00ff00\x07\x1b[31mR");
ok(termLines(qo)[0][0].style.fg === "#00ff00", "OSC4 palette set applies to SGR");
ok(ask(qo, "\x1b]52;c;?\x07") === "", "OSC52 clipboard query not answered");
const qosc = createTerm(80, 24);
feedTerm(qosc, "\x1b]11;?");
ok(ask(qosc, "\x07") === "\x1b]11;rgb:0b0b/0e0e/1414\x07", "split OSC query across chunks");
// order + queue cap
const qord = createTerm(80, 24);
ok(ask(qord, "\x1b[5n\x1b[6n\x1b[c") === "\x1b[0n\x1b[1;1R\x1b[?62;22c", "multiple queries answered in order");
const qcap = createTerm(80, 24);
feedTerm(qcap, "\x1b[6n".repeat(20000));
ok(takeTermReplies(qcap).length <= 65536 + 8, "reply queue capped");
// --- main-buffer resize reflow (red probe first: 80->40 left
// an 80-char row overflowing 40 cols, 40->120 never rejoined
// wrapped rows [40,40,20,4] instead of [100,4]) ---
const rf1 = createTerm(80, 24);
feedTerm(rf1, "A".repeat(70) + "B".repeat(30) + "\r\nnext");
resizeTerm(rf1, 40, 24);
ok(termText(rf1) === "A".repeat(40) + "\n" + "A".repeat(30) + "B".repeat(10)
  + "\n" + "B".repeat(20) + "\nnext", "reflow narrow splits wrapped line, content intact");
resizeTerm(rf1, 120, 24);
ok(termText(rf1) === "A".repeat(70) + "B".repeat(30) + "\nnext",
  "reflow widen rejoins wrapped rows");
resizeTerm(rf1, 80, 24);
ok(termText(rf1).split("\n").map((x) => x.length).join() === "80,20,4",
  "reflow round-trip back to original width");
const rf2 = createTerm(10, 6);
feedTerm(rf2, "0123456789\r\nabc\r\n0123456789ABCDE");
resizeTerm(rf2, 40, 6);
ok(termText(rf2) === "0123456789\nabc\n0123456789ABCDE",
  "explicit LF lines never merge on widen");
const rf3 = createTerm(5, 6);
feedTerm(rf3, "abcd\u4e2dx");
ok(termText(rf3) === "abcd\n\u4e2dx", "wide wrap pad blank before reflow");
resizeTerm(rf3, 10, 6);
ok(termText(rf3) === "abcd\u4e2dx", "reflow widen drops pad, no spurious space");
resizeTerm(rf3, 3, 6);
ok(termText(rf3) === "abc\nd\u4e2d\nx", "reflow narrow wide char exact fit not split");
resizeTerm(rf3, 4, 6);
ok(termText(rf3) === "abcd\n\u4e2dx", "reflow narrow pad blank at 1-col remainder");
resizeTerm(rf3, 10, 6);
ok(termText(rf3) === "abcd\u4e2dx", "reflow wide round-trip intact");
const rf4 = createTerm(10, 6);
feedTerm(rf4, "\x1b[31m" + "R".repeat(15) + "\x1b[32m" + "G".repeat(15) + "\x1b[0m");
resizeTerm(rf4, 20, 6);
const rf4spans = termLines(rf4).flat().filter((x) => x.text.trim());
ok(rf4spans.filter((x) => x.text.includes("R"))
    .map((x) => x.text).join("") === "R".repeat(15)
  && rf4spans.filter((x) => x.text.includes("G"))
    .map((x) => x.text).join("") === "G".repeat(15)
  && rf4spans[0].style.fg !== rf4spans[rf4spans.length - 1].style.fg
  && rf4spans.every((x) => !x.text.includes("R") || !x.text.includes("G")),
  "reflow styles travel with cells, no bleed");
resizeTerm(rf4, 7, 6);
ok(termText(rf4).replace(/\n/g, "") === "R".repeat(15) + "G".repeat(15)
  && termLines(rf4).flat().filter((x) => x.text.includes("G"))
    .every((x) => x.style.fg === rf4spans[rf4spans.length - 1].style.fg),
  "reflow narrow keeps style boundary");
const rf5 = createTerm(10, 6);
feedTerm(rf5, "0123456789ABCDE\r\ntail\x1b[1;8H"); // cursor row0 col7
resizeTerm(rf5, 5, 6);
ok(rf5.row === 1 && rf5.col === 2, "reflow cursor maps by logical offset");
resizeTerm(rf5, 20, 6);
ok(rf5.row === 0 && rf5.col === 7 && termText(rf5).startsWith("0123456789ABCDE"),
  "reflow cursor maps back on widen");
const rf6 = createTerm(5, 6);
feedTerm(rf6, "abcde"); // wrap-pending at right edge
ok(rf6.wrapPending && rf6.col === 5, "wrap-pending before resize");
resizeTerm(rf6, 10, 6);
ok(!rf6.wrapPending && rf6.col === 5 && rf6.row === 0,
  "reflow widen clears pending, cursor after text");
feedTerm(rf6, "Z");
ok(termText(rf6) === "abcdeZ", "print after widened pending stays on line");
const rf7 = createTerm(10, 6);
feedTerm(rf7, "0123456789"); // pending, exactly fills
resizeTerm(rf7, 5, 6);
ok(rf7.wrapPending && rf7.col === 5 && rf7.row === 1,
  "reflow narrow pending lands on new right edge");
feedTerm(rf7, "Z");
ok(termText(rf7) === "01234\n56789\nZ", "print after narrow pending wraps");
const rf8 = createTerm(10, 3); // small screen: wrapped line in scrollback
feedTerm(rf8, "S".repeat(25) + "\r\nl2\r\nl3\r\nl4\r\nl5");
resizeTerm(rf8, 30, 3);
ok(termText(rf8) === "S".repeat(25) + "\nl2\nl3\nl4\nl5",
  "reflow rejoins wrapped line inside scrollback");
resizeTerm(rf8, 10, 3);
ok(termText(rf8).split("\n").length === 7
  && termText(rf8).replace(/\n/g, "").startsWith("S".repeat(25)),
  "reflow re-splits scrollback line");
const rf9 = createTerm(10, 6);
feedTerm(rf9, "0123456789ABCDE\x1b[?1049h\x1b[HALT-CONTENT-HERE");
resizeTerm(rf9, 5, 6);
ok(rf9.alt && rf9.rows.length === 6
  && termText(rf9).split("\n")[0] === "ALT-C", "alt resize truncates, no reflow");
feedTerm(rf9, "\x1b[?1049l");
ok(termText(rf9) === "01234\n56789\nABCDE",
  "main stashed under alt reflowed during alt resize");
const rft = createTermTabs();
const rfA = addTermTab(rft, { cols: 10, rows: 6 });
const rfB = addTermTab(rft, { cols: 10, rows: 6 });
feedTab(rft, rfA.key, "A".repeat(25));
feedTab(rft, rfB.key, "B".repeat(25));
resizeTerm(rfA.term, 30, 6);
ok(termText(rfA.term) === "A".repeat(25)
  && termText(rfB.term).split("\n").length === 3,
  "reflow per tab isolated");
const rf10 = createTerm(10, 6);
feedTerm(rf10, "0123456789ABCDE\x1b[2;1H\x1b[2K"); // erase continuation row
resizeTerm(rf10, 30, 6);
ok(termText(rf10) === "0123456789\n", "erased continuation detaches, no merge");
const rf11 = createTerm(10, 6);
feedTerm(rf11, "0123456789ABCDE\x1b[2;1H\rXYZ"); // overwrite continuation col0
resizeTerm(rf11, 30, 6);
ok(termText(rf11) === "0123456789\nXYZDE", "overwrite continuation from col0 detaches");
const rf12 = createTerm(10, 6);
feedTerm(rf12, "0123456789ABCDE\x1b[1;1H\x1b[K"); // erase head line whole
resizeTerm(rf12, 30, 6);
ok(termText(rf12) === "\nABCDE", "erasing head detaches continuation below");
const rf13 = createTerm(10, 6);
feedTerm(rf13, "0123456789ABCDE\x1b[2;1H\x1b[M"); // delete continuation row
resizeTerm(rf13, 30, 6);
ok(termText(rf13) === "0123456789\n" && rf13.row === 1,
  "DL removes continuation, head + cursor row intact");
const rf14 = createTerm(10, 6);
feedTerm(rf14, "one\r\n" + "T".repeat(25) + "\r\nend");
rf14.scrollTop = 300;
resizeTerm(rf14, 30, 6); // 5 rows -> 3 rows
ok(rf14.scrollTop === 180, "reflow scrollTop scales with row count");
const rf15 = createTerm(10, 6);
feedTerm(rf15, "0123456789ABCDE\x1b[s\r\ntail"); // saved row1 col5, offset 15
resizeTerm(rf15, 5, 6);
ok(rf15.saved.row === 2 && rf15.saved.col === 4,
  "reflow saved cursor maps by logical offset");
const rf16 = createTerm(10, 6);
feedTerm(rf16, "ab\x1b[41m   \x1b[0m\r\ncd"); // bg blanks are content
resizeTerm(rf16, 4, 6);
ok(termLines(rf16)[0].some((x) => x.style && x.style.bg),
  "reflow keeps background-styled trailing blanks");
const rf17 = createTerm(10, 6);
feedTerm(rf17, "hello     \r\nx"); // plain trailing spaces trimmed
resizeTerm(rf17, 20, 6);
ok(termText(rf17) === "hello\nx", "reflow trims plain trailing blanks");
const rf18 = createTerm(10, 6);
feedTerm(rf18, "0123456789ABCDE");
resizeTerm(rf18, 1, 6);
ok(termText(rf18).split("\n").length === 15
  && termText(rf18).replace(/\n/g, "") === "0123456789ABCDE",
  "reflow to 1 column does not crash or lose content");
resizeTerm(rf18, 100000, 6);
ok(rf18.cols === 1000 && termText(rf18) === "0123456789ABCDE",
  "reflow huge width clamped, content rejoined");
resizeTerm(rf18, 0, 0);
ok(rf18.cols === 1000 && rf18.screenRows === 6,
  "resize zero dims keep current geometry");
const rf19 = createTerm(10, 6);
feedTerm(rf19, "\u4e2d\u6587\u5b57"); // wide only, 6 cols
resizeTerm(rf19, 4, 6);
ok(termText(rf19) === "\u4e2d\u6587\n\u5b57", "reflow wide-only line splits on char boundary");
resizeTerm(rf19, 1, 6);
ok(termText(rf19).replace(/\n/g, "") === "\u4e2d\u6587\u5b57",
  "reflow wide chars at 1 column survive");
const rf20 = createTerm(10, 24);
feedTerm(rf20, ("W".repeat(20) + "\r\n").repeat(900)); // 1800 rows
resizeTerm(rf20, 5, 24); // would be 3600 rows
ok(rf20.rows.length <= 2000 && rf20.row < rf20.rows.length,
  "reflow respects scrollback cap, cursor in range");
const rf21 = createTerm(10, 6);
feedTerm(rf21, "0123456789ABCDE\x1b[?7l"); // autowrap off after wrap
resizeTerm(rf21, 30, 6);
ok(termText(rf21) === "0123456789ABCDE", "reflow independent of autowrap mode");
const rf22 = createTerm(10, 6);
feedTerm(rf22, "a\r\nb\x1b[1;1H\x1b[L"); // IL at top
resizeTerm(rf22, 30, 6);
ok(termText(rf22) === "\na\nb", "IL blank row survives reflow unmerged");
const rf23 = createTerm(10, 6);
feedTerm(rf23, "hi   \r\nx");
resizeTerm(rf23, 10, 12); // rows only
ok(rf23.rows[0].length === 5 && termText(rf23) === "hi\nx",
  "rows-only resize does not reflow or trim main");
const rf24 = createTerm(10, 6);
feedTerm(rf24, "0123456789ABCDE");
resizeTerm(rf24, 20, 6);
feedTerm(rf24, "FGHIJK");
ok(termText(rf24) === "0123456789ABCDEFGHIJ\nK",
  "printing continues and wraps at new width after reflow");
const rf25 = createTerm(10, 6);
feedTerm(rf25, "0123456789");
resizeTerm(rf25, 5, 6);
ok(ask(rf25, "\x1b[6n") === "\x1b[2;5R",
  "CPR after reflow reports pending at new last column");

// --- terminal same-session reconnect ---
const metaFrame = (cursor) => parsePtyFrame(new Uint8Array([0, ...new TextEncoder().encode(JSON.stringify({ cursor }))]));
const rs = createTermTabs();
const ra = addTermTab(rs); const rb = addTermTab(rs);
setTabSession(rs, ra.key, { id: "pty-ra", cwd: "/w/a", command: "/bin/sh" });
setTabSession(rs, rb.key, { id: "pty-rb", cwd: "/w/b", command: "/bin/sh" });
markTabConnected(rs, ra.key); markTabConnected(rs, rb.key);
tabFrame(rs, ra.key, metaFrame(10)); // replay end
tabFrame(rs, ra.key, parsePtyFrame("LIVE\r\n")); // 6 live bytes
ok(ra.cursor === 16, "reconnect: live frame advances cursor by bytes");
tabFrame(rs, ra.key, parsePtyFrame("\u4e2d\u6587")); // 6 UTF-8 bytes, 2 chars
ok(ra.cursor === 22, "reconnect: cursor counts UTF-8 bytes not chars");
ok(parsePtyFrame("ab").bytes === 2 && parsePtyFrame(new TextEncoder().encode("xy")).bytes === 2,
  "reconnect: parsePtyFrame reports byte length");
tabFrame(rs, ra.key, metaFrame(22)); // trailing meta confirms
ok(ra.cursor === 22, "reconnect: meta frame confirms cursor");
tabFrame(rs, ra.key, parsePtyFrame("zz"));
tabFrame(rs, ra.key, metaFrame(24));
ok(ra.cursor === 24, "reconnect: meta is authoritative over estimate");
// truncated replay: meta(replay_start) re-baselines before chunks
const rt = addTermTab(rs);
setTabSession(rs, rt.key, { id: "pty-rt", cwd: "/w", command: "/bin/sh" });
rt.cursor = 5;
tabFrame(rs, rt.key, metaFrame(100));
tabFrame(rs, rt.key, parsePtyFrame("ab"));
ok(rt.cursor === 102, "reconnect: replay_start meta re-baselines truncated replay");
// transient drop: same id/cursor/buffer, backoff, still live
const plan1 = planTermReconnect(rs, ra.key, 1006);
ok(plan1.action === "reconnect" && plan1.id === "pty-ra" && plan1.cursor === 24 && plan1.delay === 250,
  "reconnect: transient close plans same-session reconnect");
ok(ra.status === "reconnecting" && isTabLive(ra) && ra.id === "pty-ra"
  && termText(ra.term).includes("LIVE"), "reconnect: id/buffer kept while reconnecting");
ok(rb.status === "connected" && rb.cursor === 0 && !termText(rb.term).includes("LIVE"),
  "reconnect: other tab untouched");
ok(reconnectDelay(0) === 250 && reconnectDelay(1) === 500 && reconnectDelay(2) === 1000
  && reconnectDelay(9) === 5000 && reconnectDelay(99) === 5000, "reconnect: backoff doubles and caps");
const plan2 = planTermReconnect(rs, ra.key, 1006);
ok(plan2.action === "reconnect" && plan2.delay === 500 && plan2.attempt === 2,
  "reconnect: failed cycle backs off further");
markTabConnected(rs, ra.key);
ok(ra.status === "connected" && ra.attempts === 0 && ra.error === null,
  "reconnect: successful reconnect resets attempts");
// give up after bound: parked closed, id kept, manual retry reattaches
let giveup = null;
for (let i = 0; i <= TERM_RECONNECT_MAX; i++) giveup = planTermReconnect(rs, ra.key, 1006);
ok(giveup.action === "giveup" && ra.status === "closed" && ra.id === "pty-ra" && !ra.dead,
  "reconnect: bounded attempts park closed without losing session");
const retry1 = planTermRetry(rs, ra.key);
ok(retry1.action === "reattach" && retry1.id === "pty-ra" && retry1.cursor === 24
  && ra.attempts === 0 && termText(ra.term).includes("LIVE"),
  "retry: manual retry reattaches same session first, buffer kept");
ok(planTermRetry(rs, ra.key).action === "live", "retry: live tab retry is no-op");
markTabConnected(rs, ra.key);
// dead session: 4404/1000 -> recreate with deleteId, never reattach
const deadPlan = planTermReconnect(rs, ra.key, 4404);
ok(deadPlan.action === "dead" && ra.dead && ra.status === "closed" && ra.id === "pty-ra",
  "reconnect: 4404 marks session dead, id kept for DELETE");
const retry2 = planTermRetry(rs, ra.key);
ok(retry2.action === "recreate" && retry2.deleteId === "pty-ra",
  "retry: dead session recreates and DELETEs old (no leak)");
ok(rb.status === "connected" && rb.id === "pty-rb", "reconnect: dead tab does not affect other tab");
restartTermTab(rs, ra.key);
ok(ra.id === null && ra.cursor === 0 && ra.attempts === 0 && !ra.dead && ra.status === "starting",
  "retry: restart resets cursor/attempts/dead");
ok(planTermRetry(rs, "nope").action === "gone" && planTermReconnect(rs, "nope", 1006).action === "gone",
  "reconnect: unknown tab plans gone");
const rc = addTermTab(rs);
ok(planTermRetry(rs, rc.key).action === "live", "retry: starting tab is live");
failTermTab(rs, rc.key, "boom");
ok(planTermRetry(rs, rc.key).action === "create", "retry: no session creates fresh");
// 1000 (session ended) is dead too; close during reconnecting returns id
markTabConnected(rs, rb.key);
ok(planTermReconnect(rs, rb.key, 1000).action === "dead" && rb.dead,
  "reconnect: 1000 session-ended is dead");
const rd = addTermTab(rs);
setTabSession(rs, rd.key, { id: "pty-rd", cwd: "/w", command: "/bin/sh" });
markTabConnected(rs, rd.key);
planTermReconnect(rs, rd.key, 1006);
const removedRd = closeTermTab(rs, rd.key);
ok(removedRd.id === "pty-rd" && planTermReconnect(rs, rd.key, 1006).action === "gone",
  "reconnect: close during reconnecting returns id for DELETE, late plan gone");
ok(planTermReconnect(rs, rt.key, undefined).action === "reconnect",
  "reconnect: missing close code treated transient");

// --- terminal image paste / file drop upload ---
ok(TERM_UPLOAD_MAX === 12 * 1024 * 1024, "upload: cap 12MiB stated");
ok(shellQuotePath("/tmp/a b.png") === "'/tmp/a b.png'", "upload: quote spaces");
ok(shellQuotePath("/tmp/it's $(x)`y`.png") === "'/tmp/it'\\''s $(x)`y`.png'", "upload: quote single-quote/dollar/backtick");
ok(termUploadInsert(["/tmp/a.png", "/tmp/b c.txt"]) === "'/tmp/a.png' '/tmp/b c.txt' ", "upload: multi paths space-separated, trailing space");
ok(!termUploadInsert(["/tmp/a.png"]).includes("\n"), "upload: insert has no newline (no auto-enter)");
ok(termUploadInsert([]) === "", "upload: empty insert empty");
const fakeFile = (name, size) => ({ name, size });
ok(termPasteFiles({ files: [fakeFile("a.png", 3)] }).length === 1, "upload: paste files from clipboardData.files");
ok(termPasteFiles({ files: [], items: [{ kind: "file", getAsFile: () => fakeFile("b.png", 3) }, { kind: "string", getAsFile: () => null }] }).length === 1,
  "upload: paste files from clipboard items fallback");
ok(termPasteFiles({ files: [], getData: () => "hello" }).length === 0, "upload: text-only paste yields no files");
ok(termPasteFiles(null).length === 0 && termDropFiles(null).length === 0, "upload: null paste/drop safe");
ok(termDropFiles({ files: [fakeFile("a", 1), fakeFile("b", 2)] }).length === 2, "upload: drop files");
{
  const sent = [];
  const up = async (f) => { sent.push(f.name); return "/up/" + f.name; };
  const r = await uploadTermFiles([fakeFile("a.png", 1), fakeFile("b c.txt", 2)], up);
  ok(r.error === null && r.insert === "'/up/a.png' '/up/b c.txt' " && sent.join() === "a.png,b c.txt",
    "upload: sequential upload then quoted insert");
  const r2 = await uploadTermFiles([fakeFile("a.png", TERM_UPLOAD_MAX)], up);
  ok(r2.error === null, "upload: exactly-at-cap accepted");
  sent.length = 0;
  const r3 = await uploadTermFiles([fakeFile("ok.png", 1), fakeFile("big.bin", TERM_UPLOAD_MAX + 1)], up);
  ok(r3.error && r3.insert === "" && sent.length === 0, "upload: oversize rejected before any upload, nothing inserted");
  let calls = 0;
  const flaky = async (f) => { calls++; if (calls === 2) throw new Error("HTTP 413 too large"); return "/up/" + f.name; };
  const r4 = await uploadTermFiles([fakeFile("a.png", 1), fakeFile("b.png", 1)], flaky);
  ok(r4.error && r4.error.includes("413") && r4.insert === "", "upload: mid-batch failure inserts no partial paths");
  const r5 = await uploadTermFiles([], up);
  ok(r5.error === null && r5.insert === "", "upload: no files no-op");
  const r6 = await uploadTermFiles([fakeFile("a.png", 1)], async () => "");
  ok(r6.error && r6.insert === "", "upload: missing server path is an error, not inserted");
}

// --- origin mode DECOM ?6 (red probe first: DECRQM ?6
// answered 4, CUP ignored the scroll-region origin) ---
const om = createTerm(10, 6);
ok(ask(om, "\x1b[?6$p") === "\x1b[?6;2$y", "DECOM: DECRQM ?6 reset by default");
feedTerm(om, "\x1b[?1049h\x1b[Ha\r\nb\r\nc\r\nd\r\ne\r\nf\x1b[2;4r\x1b[?6h");
ok(om.row === 1 && om.col === 0, "DECOM: set homes to region top-left");
ok(ask(om, "\x1b[?6$p") === "\x1b[?6;1$y", "DECOM: DECRQM ?6 set after ?6h");
feedTerm(om, "\x1b[2;3HX");
ok(om.row === 2 && om.col === 3 && termText(om).split("\n")[2] === "c X",
  "DECOM: CUP is region-relative");
feedTerm(om, "\x1b[99;99H");
ok(om.row === 3 && om.col === 9, "DECOM: CUP clamped inside region");
feedTerm(om, "\x1b[1;1f");
ok(om.row === 1 && om.col === 0, "DECOM: HVP is region-relative");
feedTerm(om, "\x1b[3d");
ok(om.row === 3, "DECOM: VPA is region-relative");
feedTerm(om, "\x1b[99d\x1b[4G");
ok(om.row === 3 && om.col === 3, "DECOM: VPA clamped to region bottom, CHA column");
feedTerm(om, "\x1b[99A");
ok(om.row === 1, "DECOM: CUU clamped at region top");
feedTerm(om, "\x1b[99B");
ok(om.row === 3, "DECOM: CUD clamped at region bottom");
feedTerm(om, "\x1b[99F");
ok(om.row === 1 && om.col === 0, "DECOM: CPL clamped at region top, col home");
feedTerm(om, "\x1b[99E");
ok(om.row === 3 && om.col === 0, "DECOM: CNL clamped at region bottom, col home");
feedTerm(om, "\x1b[2;3H");
ok(ask(om, "\x1b[6n") === "\x1b[2;3R", "DECOM: CPR reports region-relative position");
ok(ask(om, "\x1b[?6n") === "\x1b[?2;3R", "DECOM: DECXCPR reports region-relative position");
feedTerm(om, "\x1b[3;5r");
ok(om.row === 2 && om.col === 0, "DECOM: DECSTBM homes to new region top");
feedTerm(om, "\x1b[1;1H");
ok(om.row === 2, "DECOM: origin follows scroll-region change");
feedTerm(om, "\x1b[?6l");
ok(om.row === 0 && om.col === 0, "DECOM: reset homes to screen top-left");
ok(ask(om, "\x1b[?6$p") === "\x1b[?6;2$y", "DECOM: DECRQM ?6 reset after ?6l");
feedTerm(om, "\x1b[6;1H");
ok(om.row === 5, "DECOM: reset restores absolute addressing outside region");
// LF / RI at region margins scroll the region only (alt)
const osc = createTerm(10, 6);
feedTerm(osc, "\x1b[?1049h\x1b[Ha\r\nb\r\nc\r\nd\r\ne\r\nf\x1b[2;4r\x1b[?6h\x1b[3;1H\n");
ok(termText(osc) === "a\nc\nd\n\ne\nf" && osc.row === 3,
  "DECOM: LF at region bottom scrolls region, cursor stays");
feedTerm(osc, "\x1b[1;1H\x1bM");
ok(termText(osc) === "a\n\nc\nd\ne\nf" && osc.row === 1,
  "DECOM: RI at region top scrolls region down, cursor stays");
// main buffer: origin addressing + content intact
const omain = createTerm(10, 4);
feedTerm(omain, "m1\r\nm2\r\nm3\r\nm4\x1b[2;3r\x1b[?6h");
ok(omain.row === 1 && omain.col === 0, "DECOM main: set homes to region top");
feedTerm(omain, "\x1b[2;2HX\x1b[99;1H");
ok(omain.row === 2 && termText(omain).split("\n")[2] === "mX",
  "DECOM main: CUP region-relative and clamped");
feedTerm(omain, "\x1b[?6l\x1b[4;1H");
ok(omain.row === 3 && termText(omain).startsWith("m1\nm2"),
  "DECOM main: reset absolute, main content intact");
// main scrollback: origin is the visible screen's region
const osb = createTerm(10, 4);
feedTerm(osb, "l1\r\nl2\r\nl3\r\nl4\r\nl5\r\nl6\x1b[2;3r\x1b[?6h");
ok(osb.row === 3 && osb.col === 0, "DECOM scrollback: home is visible region top");
feedTerm(osb, "\x1b[99;1H");
ok(osb.row === 4, "DECOM scrollback: CUP clamped to visible region bottom");
ok(ask(osb, "\x1b[6n") === "\x1b[2;1R", "DECOM scrollback: CPR region-relative");
// alt isolation: main origin survives alt, alt origin does not leak
const oalt = createTerm(10, 6);
feedTerm(oalt, "main\x1b[2;3r\x1b[?6h\x1b[?1049h");
ok(ask(oalt, "\x1b[?6$p") === "\x1b[?6;2$y", "DECOM alt: fresh alt origin reset");
feedTerm(oalt, "\x1b[3;5r\x1b[?6h\x1b[1;1H");
ok(oalt.row === 2, "DECOM alt: alt region origin applies in alt");
feedTerm(oalt, "\x1b[?1049l");
ok(ask(oalt, "\x1b[?6$p") === "\x1b[?6;1$y" && oalt.region.top === 1 && oalt.row === 1,
  "DECOM alt: exit restores main origin+region+cursor, alt origin not leaked");
// 47: alt origin preserved with alt contents/region
const o47 = createTerm(10, 6);
feedTerm(o47, "\x1b[?47h\x1b[2;4r\x1b[?6h\x1b[?47l");
ok(ask(o47, "\x1b[?6$p") === "\x1b[?6;2$y", "DECOM 47: main origin untouched by alt");
feedTerm(o47, "\x1b[?47h");
ok(ask(o47, "\x1b[?6$p") === "\x1b[?6;1$y" && o47.region.top === 1,
  "DECOM 47: re-enter restores alt origin+region");
// DECSC/DECRC save and restore origin mode with the cursor
const osc2 = createTerm(10, 6);
feedTerm(osc2, "\x1b[2;4r\x1b[?6h\x1b[2;3H\x1b7\x1b[?6l\x1b8");
ok(ask(osc2, "\x1b[?6$p") === "\x1b[?6;1$y" && osc2.row === 2 && osc2.col === 2,
  "DECOM: DECRC restores origin mode and cursor");
// XTSAVE/XTRESTORE ?6 and DECSTR soft reset
const oxs = createTerm(10, 6);
feedTerm(oxs, "\x1b[?6h\x1b[?6s\x1b[?6l\x1b[?6r");
ok(ask(oxs, "\x1b[?6$p") === "\x1b[?6;1$y", "DECOM: XTRESTORE ?6 restores set origin");
feedTerm(oxs, "\x1b[!p");
ok(ask(oxs, "\x1b[?6$p") === "\x1b[?6;2$y" && oxs.region === null,
  "DECOM: DECSTR soft reset clears origin and region");
// resize: region clamped, origin kept, cursor inside region
const orz = createTerm(10, 6);
feedTerm(orz, "\x1b[?1049h\x1b[2;5r\x1b[?6h\x1b[4;1H");
resizeTerm(orz, 8, 3);
ok(ask(orz, "\x1b[?6$p") === "\x1b[?6;1$y" && orz.row <= 2 && orz.region.bottom <= 2,
  "DECOM resize alt: origin kept, region+cursor clamped");
const orf = createTerm(10, 4);
feedTerm(orf, "0123456789ABCDE\r\ntail\x1b[2;3r\x1b[?6h");
resizeTerm(orf, 5, 4);
ok(ask(orf, "\x1b[?6$p") === "\x1b[?6;1$y" && termText(orf).includes("ABCDE"),
  "DECOM resize main: origin kept across reflow, content intact");
// malformed sequences: no crash, main buffer kept
const omal = createTerm(10, 4);
feedTerm(omal, "keep\x1b[?6;999h\x1b[999;999H\x1b[?6h\x1b[?0h\x1b[?6l");
ok(termText(omal).startsWith("keep") && omal.row === 0,
  "DECOM malformed: mixed/unknown/huge params safe, main kept");
// per-tab isolation
const otabs = createTermTabs();
const otA = addTermTab(otabs, { cols: 10, rows: 4 });
const otB = addTermTab(otabs, { cols: 10, rows: 4 });
feedTab(otabs, otA.key, "\x1b[2;3r\x1b[?6h\x1b[?6$p");
feedTab(otabs, otB.key, "\x1b[?6$p");
ok(takeTermReplies(otA.term) === "\x1b[?6;1$y" && takeTermReplies(otB.term) === "\x1b[?6;2$y",
  "DECOM: origin state per tab isolated");

// main sub-region scroll under origin; wrap at region bottom (alt)
const oms = createTerm(10, 6);
feedTerm(oms, "a\r\nb\r\nc\r\nd\r\ne\r\nf\x1b[2;4r\x1b[?6h\x1b[3;1H\n");
ok(termText(oms) === "a\nc\nd\n\ne\nf" && oms.row === 3,
  "DECOM main: LF at region bottom scrolls region only");
feedTerm(oms, "\x1b[1;1H\x1b[S");
ok(termText(oms) === "a\nd\n\n\ne\nf", "DECOM main: SU scrolls region only");
const owr = createTerm(5, 4);
feedTerm(owr, "\x1b[?1049h\x1b[Ha\r\nb\r\nc\r\nd\x1b[2;3r\x1b[?6h\x1b[2;5Hxy");
ok(termText(owr) === "a\nc   x\ny\nd" && owr.row === 2,
  "DECOM alt: autowrap at region bottom scrolls region");

// --- left/right margins DECLRMM ?69 / DECSLRM (red probe
// first: DECRQM ?69 answered 4, DECSLRM did not wrap,
// CSI Pl;Pr s without ?69 did not save the cursor, and
// region scrolling moved margin-external columns) ---
const lmTerm = (cols = 10, rows = 6) => {
  const t = createTerm(cols, rows);
  feedTerm(t, "\x1b[?69h\x1b[3;6s"); // margins cols 3..6 (0-based 2..5)
  return t;
};
const lm = createTerm(10, 6);
ok(ask(lm, "\x1b[?69$p") === "\x1b[?69;2$y", "DECLRMM: DECRQM ?69 reset by default");
feedTerm(lm, "\x1b[3;4H\x1b[?69h");
ok(lm.row === 0 && lm.col === 0, "DECLRMM: set homes to screen top-left (no origin)");
ok(ask(lm, "\x1b[?69$p") === "\x1b[?69;1$y", "DECLRMM: DECRQM ?69 set after ?69h");
feedTerm(lm, "\x1b[2;2H\x1b[3;6s");
ok(lm.row === 0 && lm.col === 0 && lm.margins.left === 2 && lm.margins.right === 5,
  "DECSLRM: sets margins and homes");
feedTerm(lm, "\x1b[1;3Habcdefgh");
ok(termText(lm).startsWith("  abcd\n  efgh") && lm.rows[1].wrapped === true,
  "DECSLRM: autowrap at right margin back to left margin, wrapped flag set");
ok(ask(lm, "\x1b[6n") === "\x1b[2;6R" && ask(lm, "\x1b[?6n") === "\x1b[?2;6R",
  "DECSLRM: CPR/DECXCPR wrap-pending reports right margin");
feedTerm(lm, "i");
ok(termText(lm).startsWith("  abcd\n  efgh\n  i") && lm.col === 3,
  "DECSLRM: next char after pending wraps to left margin");
// SCOSC distinction: without ?69, CSI Pl;Pr s saves cursor
const lsc = createTerm(10, 6);
feedTerm(lsc, "\x1b[2;4H\x1b[3;6s\x1b[5;5H\x1b8");
ok(lsc.row === 1 && lsc.col === 3 && !lsc.marginMode,
  "SCOSC: CSI Pl;Pr s without ?69 saves cursor, not margins");
feedTerm(lsc, "\x1b[2;4H\x1b[s\x1b[5;5H\x1b[u");
ok(lsc.row === 1 && lsc.col === 3, "SCOSC: CSI s / CSI u save+restore without ?69");
// with ?69, bare CSI s is DECSLRM defaults (full width), not save
const ldef = lmTerm();
feedTerm(ldef, "\x1b[2;4H\x1b[s");
ok(ldef.margins.left === 0 && ldef.margins.right === 9 && ldef.row === 0 && ldef.col === 0,
  "DECSLRM: bare CSI s with ?69 resets margins to full width and homes");
feedTerm(ldef, "\x1b[;6s");
ok(ldef.margins.left === 0 && ldef.margins.right === 5,
  "DECSLRM: missing Pl defaults to 1");
feedTerm(ldef, "\x1b[3s");
ok(ldef.margins.left === 2 && ldef.margins.right === 9,
  "DECSLRM: missing Pr defaults to screen width");
feedTerm(ldef, "\x1b[3;999s");
ok(ldef.margins.left === 2 && ldef.margins.right === 9,
  "DECSLRM: Pr clamps to screen width");
feedTerm(ldef, "\x1b[2;2H\x1b[6;3s");
ok(ldef.margins.left === 2 && ldef.margins.right === 9 && ldef.row === 1 && ldef.col === 1,
  "DECSLRM: invalid Pl>=Pr ignored, margins+cursor unchanged");
feedTerm(ldef, "\x1b[999;1000s");
ok(ldef.margins.left === 2 && ldef.margins.right === 9,
  "DECSLRM: both beyond screen ignored after clamping");
// reset ?69: full width, home, real DECRQM
const lrst = lmTerm();
feedTerm(lrst, "\x1b[1;3Habcd\x1b[?69l");
ok(!lrst.marginMode && lrst.margins.left === 0 && lrst.margins.right === 9
  && lrst.row === 0 && lrst.col === 0, "DECLRMM: reset restores full width and homes");
ok(ask(lrst, "\x1b[?69$p") === "\x1b[?69;2$y", "DECLRMM: DECRQM ?69 reset after ?69l");
feedTerm(lrst, "\x1b[2;1H0123456789A");
ok(termText(lrst).split("\n")[1] === "0123456789"
  && termText(lrst).split("\n")[2] === "A",
  "DECLRMM: after reset wrap is at screen edge again");
// origin + margins: addressing/home/CPR relative to left margin
const lom = createTerm(10, 6);
feedTerm(lom, "\x1b[2;4r\x1b[?69h\x1b[3;6s\x1b[?6h");
ok(lom.row === 1 && lom.col === 2, "DECOM+DECLRMM: origin set homes to region top + left margin");
feedTerm(lom, "\x1b[2;3HX");
ok(lom.row === 2 && lom.col === 5 && termText(lom).split("\n")[2] === "    X",
  "DECOM+DECLRMM: CUP column relative to left margin");
ok(ask(lom, "\x1b[6n") === "\x1b[2;4R" && ask(lom, "\x1b[?6n") === "\x1b[?2;4R",
  "DECOM+DECLRMM: CPR/DECXCPR column relative to left margin");
feedTerm(lom, "\x1b[99;99H");
ok(lom.row === 3 && lom.col === 5, "DECOM+DECLRMM: CUP clamped inside region+margins");
feedTerm(lom, "\x1b[99G");
ok(lom.col === 5, "DECOM+DECLRMM: CHA clamped to right margin");
feedTerm(lom, "\x1b[1G");
ok(lom.col === 2, "DECOM+DECLRMM: CHA 1 is left margin");
feedTerm(lom, "\x1b[3;5r");
ok(lom.row === 2 && lom.col === 2, "DECOM+DECLRMM: DECSTBM homes to region top + left margin");
feedTerm(lom, "\x1b[?6l");
ok(lom.row === 0 && lom.col === 0, "DECOM+DECLRMM: origin reset homes to screen top-left");
feedTerm(lom, "\x1b[1;9H");
ok(lom.col === 8, "DECLRMM: non-origin CUP can position outside margins");
feedTerm(lom, "\x1b[10G");
ok(lom.col === 9, "DECLRMM: non-origin CHA absolute outside margins");
// origin pending CPR is margin-relative width
const lop = createTerm(10, 6);
feedTerm(lop, "\x1b[?69h\x1b[3;6s\x1b[?6h\x1b[1;1Habcd");
ok(ask(lop, "\x1b[6n") === "\x1b[1;4R",
  "DECOM+DECLRMM: pending CPR reports margin-relative right margin");
// relative cursor motion rules inside/outside margins
const lmv = lmTerm();
feedTerm(lmv, "\x1b[1;4H\x1b[99C");
ok(lmv.col === 5, "DECLRMM: CUF inside stops at right margin");
feedTerm(lmv, "\x1b[1;9H\x1b[99C");
ok(lmv.col === 9, "DECLRMM: CUF outside right moves to screen edge");
feedTerm(lmv, "\x1b[1;1H\x1b[99C");
ok(lmv.col === 5, "DECLRMM: CUF from left outside enters but stops at right margin");
feedTerm(lmv, "\x1b[1;5H\x1b[99D");
ok(lmv.col === 2, "DECLRMM: CUB inside stops at left margin");
feedTerm(lmv, "\x1b[1;2H\x1b[99D");
ok(lmv.col === 0, "DECLRMM: CUB outside left moves to column 1");
feedTerm(lmv, "\x1b[1;9H\x1b[1D");
ok(lmv.col === 7, "DECLRMM: CUB outside right small move stays outside");
feedTerm(lmv, "\x1b[99D");
ok(lmv.col === 2, "DECLRMM: CUB from outside right stops at left margin");
feedTerm(lmv, "\x1b[1;3H\t");
ok(lmv.col === 5, "DECLRMM: HT inside stops at right margin");
feedTerm(lmv, "\x1b[1;9H\t");
ok(lmv.col === 9, "DECLRMM: HT outside right goes to screen edge");
feedTerm(lmv, "\x1b[1;3H\b");
ok(lmv.col === 2, "DECLRMM: BS at left margin stays");
feedTerm(lmv, "\x1b[1;2H\b");
ok(lmv.col === 0, "DECLRMM: BS outside left moves left");
feedTerm(lmv, "\x1b[1;3Habcd\b");
ok(lmv.col === 5 && !lmv.wrapPending, "DECLRMM: BS from wrap-pending lands on right margin");
feedTerm(lmv, "\x1b[1;3Habcd\x1b[C");
ok(lmv.col === 5, "DECLRMM: CUF from wrap-pending stays on right margin");
// CR / NEL / CNL / CPL carriage column
const lcr = lmTerm();
feedTerm(lcr, "\x1b[1;5H\r");
ok(lcr.col === 2, "DECLRMM: CR inside returns to left margin");
feedTerm(lcr, "\x1b[1;9H\r");
ok(lcr.col === 0, "DECLRMM: CR outside returns to column 1");
feedTerm(lcr, "\x1b[1;5H\x1bE");
ok(lcr.row === 1 && lcr.col === 2, "DECLRMM: NEL inside goes to left margin next line");
feedTerm(lcr, "\x1b[2E");
ok(lcr.row === 3 && lcr.col === 2, "DECLRMM: CNL inside goes to left margin");
feedTerm(lcr, "\x1b[2F");
ok(lcr.row === 1 && lcr.col === 2, "DECLRMM: CPL inside goes to left margin");
// printing outside margins
const lout = lmTerm();
feedTerm(lout, "\x1b[1;8Hxyzab");
ok(termText(lout) === "       xyz\nab",
  "DECLRMM: print outside right wraps at screen edge to column 1");
const lout2 = lmTerm();
feedTerm(lout2, "\x1b[1;1Habcdefg");
ok(termText(lout2) === "abcdef\n  g",
  "DECLRMM: print from left outside crosses in and wraps at right margin");
// autowrap off + wide char at right margin
const lnw = lmTerm();
feedTerm(lnw, "\x1b[?7l\x1b[1;3HabcdZ");
ok(termText(lnw) === "  abcZ" && lnw.col === 5,
  "DECLRMM: autowrap off overwrites at right margin, no wrap");
const lwide = lmTerm();
feedTerm(lwide, "\x1b[1;3Habc\u4e2d");
ok(termText(lwide) === "  abc\n  \u4e2d" && lwide.rows[1].wrapped === true,
  "DECLRMM: wide char at right margin wraps whole to left margin");
// alt region scrolling: only margin columns move
const lalt = createTerm(10, 4);
feedTerm(lalt, "\x1b[?1049h\x1b[HAabcdWXYZ\r\nBefghWXYZ\r\nCijklWXYZ\r\nDmnopWXYZ"
  + "\x1b[?69h\x1b[2;5s\x1b[2;4r\x1b[4;2H\n");
ok(termText(lalt) === "AabcdWXYZ\nBijklWXYZ\nCmnopWXYZ\nD    WXYZ" && lalt.row === 3,
  "DECLRMM alt: LF at region bottom scrolls margin columns only");
feedTerm(lalt, "\x1b[2;2H\x1bM");
ok(termText(lalt) === "AabcdWXYZ\nB    WXYZ\nCijklWXYZ\nDmnopWXYZ" && lalt.row === 1,
  "DECLRMM alt: RI at region top scrolls margin columns down only");
feedTerm(lalt, "\x1b[S");
ok(termText(lalt) === "AabcdWXYZ\nBijklWXYZ\nCmnopWXYZ\nD    WXYZ",
  "DECLRMM alt: SU scrolls margin columns only");
feedTerm(lalt, "\x1b[T");
ok(termText(lalt) === "AabcdWXYZ\nB    WXYZ\nCijklWXYZ\nDmnopWXYZ",
  "DECLRMM alt: SD scrolls margin columns only");
// LF/RI outside margins do not scroll the region
const lout3 = createTerm(10, 4);
feedTerm(lout3, "\x1b[?1049h\x1b[HAabcdWXYZ\r\nBefghWXYZ\r\nCijklWXYZ\r\nDmnopWXYZ"
  + "\x1b[?69h\x1b[2;5s\x1b[2;3r\x1b[3;9H\n");
ok(lout3.row === 3 && termText(lout3).startsWith("AabcdWXYZ\nBefghWXYZ"),
  "DECLRMM alt: LF outside margins at region bottom moves down, no scroll");
feedTerm(lout3, "\x1b[2;9H\x1bM");
ok(lout3.row === 0 && termText(lout3).startsWith("AabcdWXYZ\nBefghWXYZ"),
  "DECLRMM alt: RI outside margins at region top moves up, no scroll");
// IL/DL margin columns only; outside cursor is a no-op
const lil = createTerm(10, 4);
feedTerm(lil, "\x1b[?1049h\x1b[HAabcdWXYZ\r\nBefghWXYZ\r\nCijklWXYZ\r\nDmnopWXYZ"
  + "\x1b[?69h\x1b[2;5s\x1b[2;3H\x1b[L");
ok(termText(lil) === "AabcdWXYZ\nB    WXYZ\nCefghWXYZ\nDijklWXYZ",
  "DECLRMM alt: IL inserts blank margin segment, outside preserved");
feedTerm(lil, "\x1b[M");
ok(termText(lil) === "AabcdWXYZ\nBefghWXYZ\nCijklWXYZ\nD    WXYZ",
  "DECLRMM alt: DL deletes margin segment, outside preserved");
const lil2 = createTerm(10, 4);
feedTerm(lil2, "\x1b[?1049h\x1b[HAabcdWXYZ\r\nBefghWXYZ\x1b[?69h\x1b[2;5s\x1b[2;9H\x1b[L");
ok(termText(lil2).startsWith("AabcdWXYZ\nBefghWXYZ"),
  "DECLRMM alt: IL with cursor outside margins is a no-op");
// ICH/DCH/ECH segment-bound
const led = createTerm(10, 6);
feedTerm(led, "abcdefghij\x1b[?69h\x1b[3;6s\x1b[1;4H\x1b[2@");
ok(termText(led) === "abc  dghij",
  "DECLRMM: ICH shifts inside margins, right outside preserved");
const led2 = createTerm(10, 6);
feedTerm(led2, "abcdefghij\x1b[?69h\x1b[3;6s\x1b[1;4H\x1b[2P");
ok(termText(led2) === "abcf  ghij",
  "DECLRMM: DCH blanks at right margin, right outside not pulled in");
const led3 = createTerm(10, 6);
feedTerm(led3, "abcdefghij\x1b[?69h\x1b[3;6s\x1b[1;4H\x1b[99X");
ok(termText(led3) === "abc",
  "DECLRMM: ECH ignores right margin, erases to screen edge (xterm)");
const led4 = createTerm(10, 6);
feedTerm(led4, "abcdefghij\x1b[?69h\x1b[3;6s\x1b[4h\x1b[1;4HZ");
ok(termText(led4) === "abcZdeghij",
  "DECLRMM: insert-mode print shifts inside margins only");
// main buffer: origin scroll + non-origin visible-bottom scroll + IL
const lmain = createTerm(10, 4);
feedTerm(lmain, "AabcdWXYZ\r\nBefghWXYZ\r\nCijklWXYZ\r\nDmnopWXYZ"
  + "\x1b[2;4r\x1b[?69h\x1b[2;5s\x1b[?6h\x1b[3;1H\n");
ok(termText(lmain) === "AabcdWXYZ\nBijklWXYZ\nCmnopWXYZ\nD    WXYZ",
  "DECLRMM main origin: LF scrolls margin columns, outside+above preserved");
const lmain2 = createTerm(10, 4);
feedTerm(lmain2, "AabcdWXYZ\r\nBefghWXYZ\r\nCijklWXYZ\r\nDmnopWXYZ"
  + "\x1b[?69h\x1b[2;5s\x1b[4;2H\n");
ok(termText(lmain2) === "AefghWXYZ\nBijklWXYZ\nCmnopWXYZ\nD    WXYZ",
  "DECLRMM main: LF at visible bottom scrolls margin columns, outside preserved");
const lmain3 = createTerm(10, 4);
feedTerm(lmain3, "AabcdWXYZ\r\nBefghWXYZ\r\nCijklWXYZ\r\nDmnopWXYZ"
  + "\x1b[?69h\x1b[2;5s\x1b[2;3H\x1b[L");
ok(termText(lmain3) === "AabcdWXYZ\nB    WXYZ\nCefghWXYZ\nDijklWXYZ",
  "DECLRMM main: IL shifts margin columns only");
// DECSC/DECRC + XTSAVE/XTRESTORE save margins and ?69
const lsave = lmTerm();
feedTerm(lsave, "\x1b[2;4H\x1b7\x1b[?69l\x1b8");
ok(ask(lsave, "\x1b[?69$p") === "\x1b[?69;1$y"
  && lsave.margins.left === 2 && lsave.margins.right === 5
  && lsave.row === 1 && lsave.col === 3,
  "DECLRMM: DECRC restores margins, ?69 and cursor");
const lxs = lmTerm();
feedTerm(lxs, "\x1b[?69s\x1b[?69l\x1b[?69r");
ok(ask(lxs, "\x1b[?69$p") === "\x1b[?69;1$y",
  "DECLRMM: XTRESTORE ?69 restores set margin mode");
// main/alt isolation, 47 preservation
const liso = lmTerm();
feedTerm(liso, "\x1b[?1049h");
ok(ask(liso, "\x1b[?69$p") === "\x1b[?69;2$y",
  "DECLRMM alt: fresh alt margin mode reset");
feedTerm(liso, "\x1b[?69h\x1b[4;8s\x1b[?1049l");
ok(ask(liso, "\x1b[?69$p") === "\x1b[?69;1$y"
  && liso.margins.left === 2 && liso.margins.right === 5,
  "DECLRMM alt: exit restores main margins, alt margins not leaked");
const l47 = createTerm(10, 6);
feedTerm(l47, "\x1b[?47h\x1b[?69h\x1b[4;8s\x1b[?47l");
ok(ask(l47, "\x1b[?69$p") === "\x1b[?69;2$y",
  "DECLRMM 47: main margin mode untouched by alt");
feedTerm(l47, "\x1b[?47h");
ok(ask(l47, "\x1b[?69$p") === "\x1b[?69;1$y"
  && l47.margins.left === 3 && l47.margins.right === 7,
  "DECLRMM 47: re-enter restores alt margins");
// DECSTR / RIS clear
const lstr = lmTerm();
feedTerm(lstr, "\x1b[!p");
ok(ask(lstr, "\x1b[?69$p") === "\x1b[?69;2$y" && lstr.margins.right === 9,
  "DECLRMM: DECSTR soft reset clears margin mode and margins");
const lris = lmTerm();
feedTerm(lris, "\x1bc");
ok(ask(lris, "\x1b[?69$p") === "\x1b[?69;2$y" && lris.margins.right === 9,
  "DECLRMM: RIS clears margin mode and margins");
// resize clamps margins+cursor; pending margin survives widen
const lrz = createTerm(10, 6);
feedTerm(lrz, "\x1b[?1049h\x1b[?69h\x1b[8;10s\x1b[?6h\x1b[1;3H");
resizeTerm(lrz, 6, 4);
ok(lrz.margins.left === 4 && lrz.margins.right === 5 && lrz.col <= 5,
  "DECLRMM resize alt: margins and origin cursor clamped");
const lrz2 = lmTerm();
feedTerm(lrz2, "\x1b[1;3Habcd");
resizeTerm(lrz2, 20, 6);
ok(lrz2.wrapPending && lrz2.col === 6 && lrz2.margins.right === 5,
  "DECLRMM resize main: wrap-pending on right margin survives widen");
feedTerm(lrz2, "Z");
ok(termText(lrz2) === "  abcd\n  Z",
  "DECLRMM resize main: print after widen still wraps to left margin");
const lrz3 = lmTerm();
feedTerm(lrz3, "\x1b[1;3Habcd");
resizeTerm(lrz3, 4, 6);
ok(lrz3.margins.left === 2 && lrz3.margins.right === 3,
  "DECLRMM resize main: margins clamp into narrower width");
// reflow interaction: wrapped margin line rejoins without
// margin spaces; narrowing keeps content
const lrf = lmTerm();
feedTerm(lrf, "\x1b[1;3Habcdefgh");
resizeTerm(lrf, 20, 6);
ok(termText(lrf).includes("abcdefgh") && !termText(lrf).includes("abcd  efgh"),
  "DECLRMM reflow: widen rejoins margin-wrapped line, no margin spaces injected");
const lrf2 = lmTerm();
feedTerm(lrf2, "\x1b[1;3Habcdefgh");
resizeTerm(lrf2, 5, 6);
ok(termText(lrf2).replace(/[ \n]/g, "") === "abcdefgh",
  "DECLRMM reflow: narrow keeps margin-wrapped content");
// malformed + per-tab isolation
const lmal = createTerm(10, 4);
feedTerm(lmal, "keep\x1b[?69;999h\x1b[999;999s\x1b[?69l\x1b[?0h");
ok(termText(lmal).startsWith("keep") && !lmal.marginMode,
  "DECLRMM malformed: mixed/unknown/huge params safe, main kept");
const ltabs = createTermTabs();
const ltA = addTermTab(ltabs, { cols: 10, rows: 4 });
const ltB = addTermTab(ltabs, { cols: 10, rows: 4 });
feedTab(ltabs, ltA.key, "\x1b[?69h\x1b[?69$p");
feedTab(ltabs, ltB.key, "\x1b[?69$p");
ok(takeTermReplies(ltA.term) === "\x1b[?69;1$y"
  && takeTermReplies(ltB.term) === "\x1b[?69;2$y",
  "DECLRMM: margin state per tab isolated");
// combinations: NEL/IND scroll, sub-region main LF/RI,
// DECSLRM does not save cursor, repeated ?69h keeps margins
const lnel = createTerm(10, 4);
feedTerm(lnel, "\x1b[?1049h\x1b[HAabcdWXYZ\r\nBefghWXYZ\r\nCijklWXYZ\r\nDmnopWXYZ"
  + "\x1b[?69h\x1b[2;5s\x1b[2;4r\x1b[4;3H\x1bE");
ok(termText(lnel) === "AabcdWXYZ\nBijklWXYZ\nCmnopWXYZ\nD    WXYZ"
  && lnel.row === 3 && lnel.col === 1,
  "DECLRMM alt: NEL at region bottom scrolls margin columns, lands left margin");
feedTerm(lnel, "\x1b[2;3H\x1bD\x1bD\x1bD");
ok(lnel.row === 3 && termText(lnel).startsWith("AabcdWXYZ\nBmnopWXYZ"),
  "DECLRMM alt: IND at region bottom scrolls margin columns");
const lsub = createTerm(10, 6);
feedTerm(lsub, "AabcdWXYZ\r\nBefghWXYZ\r\nCijklWXYZ\r\nDmnopWXYZ\r\nEqrstWXYZ"
  + "\x1b[2;3r\x1b[?69h\x1b[2;5s\x1b[3;2H\n");
ok(termText(lsub).startsWith("AabcdWXYZ\nBijklWXYZ\nC    WXYZ\nDmnopWXYZ")
  && lsub.row === 2,
  "DECLRMM main: LF at sub-region bottom scrolls margin columns, below preserved");
feedTerm(lsub, "\x1b[2;2H\x1bM");
ok(termText(lsub).startsWith("AabcdWXYZ\nB    WXYZ\nCijklWXYZ\nDmnopWXYZ"),
  "DECLRMM main: RI at sub-region top scrolls margin columns down");
const lnosave = createTerm(10, 6);
feedTerm(lnosave, "\x1b[2;4H\x1b7\x1b[?69h\x1b[3;6s\x1b[5;5H\x1b8");
ok(lnosave.row === 1 && lnosave.col === 3 && !lnosave.marginMode,
  "DECSLRM: does not overwrite DECSC saved cursor/margin state");
const lrep = lmTerm();
feedTerm(lrep, "\x1b[?69h");
ok(lrep.margins.left === 2 && lrep.margins.right === 5 && lrep.row === 0,
  "DECLRMM: repeated ?69h keeps margins and homes");
const lhuge = lmTerm();
feedTerm(lhuge, "\x1b[1;3Habcdefghij\x1b[1;4H\x1b[999999@\x1b[999999P\x1b[999999L\x1b[999999S");
ok(lhuge.marginMode && lhuge.col === 2,
  "DECLRMM malformed: huge ICH/DCH/IL/SU counts capped, no hang");
// audit fixes (red probe first): ICH/DCH/insert-mode with
// the cursor outside the margins are no-ops (xterm
// InsertChar/DeleteChar return early), ECH/EL/ED ignore
// the margins, IL/DL move the cursor to the left margin
const loutEd = () => { const t = createTerm(10, 6);
  feedTerm(t, "abcdefghij\x1b[?69h\x1b[3;6s"); return t; };
for (const [seq, name] of [
  ["\x1b[1;8H\x1b[2@", "ICH outside right margin is a no-op"],
  ["\x1b[1;1H\x1b[2@", "ICH outside left margin is a no-op"],
  ["\x1b[1;8H\x1b[2P", "DCH outside right margin is a no-op"],
  ["\x1b[1;1H\x1b[2P", "DCH outside left margin is a no-op"],
]) { const t = loutEd(); feedTerm(t, seq);
  ok(termText(t) === "abcdefghij", "DECLRMM audit: " + name); }
const linsOut = loutEd();
feedTerm(linsOut, "\x1b[4h\x1b[1;8HZ");
ok(termText(linsOut) === "abcdefgZij",
  "DECLRMM audit: insert-mode print outside margins overwrites, no shift");
const lel0 = loutEd(); feedTerm(lel0, "\x1b[1;4H\x1b[K");
ok(termText(lel0) === "abc",
  "DECLRMM audit: EL0 inside margins erases to screen edge (xterm)");
const lel1 = loutEd(); feedTerm(lel1, "\x1b[1;4H\x1b[1K");
ok(termText(lel1) === "    efghij",
  "DECLRMM audit: EL1 inside margins erases from column 1 (xterm)");
const led0 = loutEd(); feedTerm(led0, "\x1b[1;4H\x1b[J");
ok(termText(led0) === "abc",
  "DECLRMM audit: ED0 inside margins erases to screen edge (xterm)");
const lilCol = createTerm(10, 4);
feedTerm(lilCol, "\x1b[?1049h\x1b[HAabcdWXYZ\r\nBefghWXYZ\r\nCijklWXYZ\r\nDmnopWXYZ"
  + "\x1b[?69h\x1b[2;5s\x1b[2;4H\x1b[L");
ok(lilCol.col === 1, "DECLRMM audit: IL moves cursor to left margin");
feedTerm(lilCol, "\x1b[2;4H\x1b[M");
ok(lilCol.col === 1, "DECLRMM audit: DL moves cursor to left margin");
const lilNoop = createTerm(10, 4);
feedTerm(lilNoop, "\x1b[?1049h\x1b[HAabcdWXYZ\r\nBefghWXYZ"
  + "\x1b[?69h\x1b[2;5s\x1b[2;9H\x1b[L");
ok(lilNoop.col === 8,
  "DECLRMM audit: no-op IL outside margins leaves cursor put");
// --- tab stops HT/HTS/TBC/CHT/CBT (red probe first: HT was
// fixed 8-column, ESC H / CSI g / CSI I / CSI Z unimplemented).
// xterm.js caliber: tab stops are per-buffer (Buffer.tabs),
// resize runs setupTabStops(newCols) on both buffers: fill
// every 8 from the last stop before newCols (anchor), stops
// beyond the new width are kept. Defaults are columns
// 9,17,... (0-based 8,16,...). ---
const tsTerm = (cols = 40) => createTerm(cols, 6);
const ts = tsTerm();
feedTerm(ts, "\t");
ok(ts.col === 8, "tab: HT default to column 9 (0-based 8)");
feedTerm(ts, "\t");
ok(ts.col === 16, "tab: HT default next stop 16");
feedTerm(ts, "\r\x1b[8G\t");
ok(ts.col === 8, "tab: HT from just before a stop lands on it");
feedTerm(ts, "\t");
ok(ts.col === 16, "tab: HT from a stop jumps to the next");
feedTerm(ts, "\x1b[36G\t");
ok(ts.col === 39, "tab: HT with no further stop goes to right edge");
feedTerm(ts, "\t");
ok(ts.col === 39, "tab: HT at right edge stays");
// HTS sets a custom stop, cursor does not move
const thts = tsTerm();
feedTerm(thts, "\x1b[4G\x1bH");
ok(thts.col === 3, "HTS: cursor does not move");
feedTerm(thts, "\r\t");
ok(thts.col === 3, "HTS: HT lands on custom stop");
feedTerm(thts, "\t");
ok(thts.col === 8, "HTS: HT then continues to default stop");
feedTerm(thts, "\x1b[1G\x1bH\r\x1b[Z");
ok(thts.col === 0, "HTS: stop at column 1 settable, CBT lands there");
// TBC clear current / all / other params ignored
const ttbc = tsTerm();
feedTerm(ttbc, "\x1b[9G\x1b[g\r\t");
ok(ttbc.col === 16, "TBC: CSI g clears stop under cursor");
feedTerm(ttbc, "\x1b[17G\x1b[0g\r\t");
ok(ttbc.col === 24, "TBC: CSI 0g clears stop under cursor");
for (const p of [1, 2, 4, 999]) {
  const t = tsTerm();
  feedTerm(t, `\x1b[9G\x1b[${p}g\r\t`);
  ok(t.col === 8, `TBC: CSI ${p}g ignored, stop kept`);
}
const ttbc2 = tsTerm();
feedTerm(ttbc2, "\x1b[9G\x1b[0;3g\r\t");
ok(ttbc2.col === 8, "TBC: multi-param CSI 0;3g ignored, no clear");
feedTerm(ttbc2, "\x1b[3g\r\t");
ok(ttbc2.col === 39, "TBC: CSI 3g clears all stops, HT to right edge");
feedTerm(ttbc2, "\x1b[I");
ok(ttbc2.col === 39, "TBC all: CHT stays at right edge");
feedTerm(ttbc2, "\x1b[Z");
ok(ttbc2.col === 0, "TBC all: CBT with no stop goes to column 1");
// malformed/private forms never clear
for (const seq of ["\x1b[?3g", "\x1b[>3g", "\x1b[3 g"]) {
  const t = tsTerm();
  feedTerm(t, seq + "\r\t");
  ok(t.col === 8, `TBC malformed ${JSON.stringify(seq)} ignored`);
}
// CHT / CBT counts, defaults, 0 as 1, huge capped
const tcht = tsTerm();
feedTerm(tcht, "\x1b[2I");
ok(tcht.col === 16, "CHT: CSI 2I jumps two stops");
feedTerm(tcht, "\x1b[I");
ok(tcht.col === 24, "CHT: CSI I defaults to one stop");
feedTerm(tcht, "\x1b[0I");
ok(tcht.col === 32, "CHT: CSI 0I counts as one");
feedTerm(tcht, "\x1b[999999I");
ok(tcht.col === 39, "CHT: huge count clamps at right edge, no hang");
feedTerm(tcht, "\x1b[Z");
ok(tcht.col === 32, "CBT: CSI Z back one stop");
feedTerm(tcht, "\x1b[2Z");
ok(tcht.col === 16, "CBT: CSI 2Z back two stops");
feedTerm(tcht, "\x1b[0Z");
ok(tcht.col === 8, "CBT: CSI 0Z counts as one");
feedTerm(tcht, "\x1b[999999Z");
ok(tcht.col === 0, "CBT: huge count clamps at column 1, no hang");
feedTerm(tcht, "\x1b[11G\x1b[Z");
ok(tcht.col === 8, "CBT: from between stops goes to previous stop");
feedTerm(tcht, "\x1b[9G\x1b[Z");
ok(tcht.col === 0, "CBT: from a stop goes to previous (column 1 floor)");
// margins: forward bound right margin from inside/left-outside,
// screen edge from right-outside; backward floor left margin
// from inside/right-outside, column 1 from left-outside
const tlm = () => { const t = createTerm(20, 6);
  feedTerm(t, "\x1b[?69h\x1b[4;13s"); return t; }; // margins 3..12
const tm1 = tlm(); feedTerm(tm1, "\x1b[11G\t");
ok(tm1.col === 12, "tab margins: HT inside stops at right margin");
const tm2 = tlm(); feedTerm(tm2, "\x1b[5G\x1b[2I");
ok(tm2.col === 12, "tab margins: CHT inside clamps at right margin");
const tm3 = tlm(); feedTerm(tm3, "\x1b[2G\x1b[9G\x1b[g\x1b[2G\t");
ok(tm3.col === 12, "tab margins: HT left-outside enters, stops at right margin");
const tm4 = tlm(); feedTerm(tm4, "\x1b[15G\t");
ok(tm4.col === 16, "tab margins: HT right-outside uses stops beyond margin");
feedTerm(tm4, "\t");
ok(tm4.col === 19, "tab margins: HT right-outside ends at screen edge");
const tm5 = tlm(); feedTerm(tm5, "\x1b[11G\x1b[Z");
ok(tm5.col === 8, "tab margins: CBT inside to previous stop");
feedTerm(tm5, "\x1b[11G\x1b[2Z");
ok(tm5.col === 3, "tab margins: CBT inside floors at left margin");
const tm6 = tlm(); feedTerm(tm6, "\x1b[19G\x1b[Z");
ok(tm6.col === 16, "tab margins: CBT right-outside to previous stop");
feedTerm(tm6, "\x1b[99Z");
ok(tm6.col === 3, "tab margins: CBT right-outside floors at left margin");
const tm7 = tlm(); feedTerm(tm7, "\x1b[3G\x1b[Z");
ok(tm7.col === 0, "tab margins: CBT left-outside floors at column 1");
const tm8 = tlm(); feedTerm(tm8, "\x1b[3g\x1b[5G\t");
ok(tm8.col === 12, "tab margins: HT no stops inside goes to right margin");
feedTerm(tm8, "\x1b[5G\x1b[Z");
ok(tm8.col === 3, "tab margins: CBT no stops inside goes to left margin");
// origin mode keeps cursor in margins, same bounds
const tom = tlm(); feedTerm(tom, "\x1b[?6h\x1b[1;8H\x1b[I");
ok(tom.col === 12, "tab origin: CHT clamps at right margin");
feedTerm(tom, "\x1b[99Z");
ok(tom.col === 3, "tab origin: CBT floors at left margin");
// wrap-pending: movement acts from the displayed edge column
// and clears pending (BS/CUB caliber); HTS/TBC act on it too
const tp1 = tsTerm(20); feedTerm(tp1, "0123456789abcdefghij\t");
ok(tp1.col === 19 && !tp1.wrapPending, "tab pending: HT stays on edge, clears pending");
const tp2 = tsTerm(20); feedTerm(tp2, "0123456789abcdefghij\x1b[I");
ok(tp2.col === 19 && !tp2.wrapPending, "tab pending: CHT stays on edge, clears pending");
const tp3 = tsTerm(20); feedTerm(tp3, "0123456789abcdefghij\x1b[Z");
ok(tp3.col === 16 && !tp3.wrapPending, "tab pending: CBT to previous stop from edge");
const tp4 = tsTerm(20); feedTerm(tp4, "0123456789abcdefghij\x1bH");
ok(tp4.col === 19 && !tp4.wrapPending && tp4.tabStops.has(19),
  "tab pending: HTS sets stop on displayed edge column, clears pending");
feedTerm(tp4, "\r\x1b[2I\x1b[I");
ok(tp4.col === 19, "tab pending: HTS edge stop reachable by CHT");
const tp5 = tsTerm(20);
feedTerm(tp5, "\x1b[20G\x1bH\r0123456789abcdefghij\x1b[g");
ok(tp5.col === 19 && !tp5.wrapPending && !tp5.tabStops.has(19),
  "tab pending: TBC clears displayed edge column, clears pending");
const tp6 = createTerm(10, 6);
feedTerm(tp6, "\x1b[?69h\x1b[3;6s\x1b[1;3Habcd\t");
ok(tp6.col === 5 && !tp6.wrapPending,
  "tab pending margins: HT stays on right margin, clears pending");
feedTerm(tp6, "\x1b[1;3Habcd\x1b[Z");
ok(tp6.col === 2, "tab pending margins: CBT floors at left margin");
// RIS / DECSTR reset stops to default; DECSC does not save them
const tris = tsTerm();
feedTerm(tris, "\x1b[4G\x1bH\x1b[9G\x1b[g\x1bc\t");
ok(tris.col === 8, "tab RIS: custom cleared, defaults restored");
const tstr = tsTerm();
feedTerm(tstr, "\x1b[4G\x1bH\x1b[9G\x1b[g\x1b[5G\x1b[!p");
ok(tstr.col === 4, "tab DECSTR: cursor unchanged");
feedTerm(tstr, "\r\t");
ok(tstr.col === 8, "tab DECSTR: custom cleared, defaults restored");
const tdecsc = tsTerm();
feedTerm(tdecsc, "\x1b[4G\x1bH\x1b7\x1b[3g\x1b8\r\t");
ok(tdecsc.col === 39, "tab DECSC/DECRC: tab stops not saved/restored");
// resize: widen fills defaults from anchor (xterm.js
// setupTabStops(newCols)), beyond-width stops kept
const trz1 = tsTerm(10); resizeTerm(trz1, 30, 6); feedTerm(trz1, "\r\t\t\t");
ok(trz1.col === 24, "tab resize: widen fills default stops 16/24");
const trz2 = tsTerm(10);
feedTerm(trz2, "\x1b[9G\x1b[g"); resizeTerm(trz2, 30, 6);
feedTerm(trz2, "\r\t\t\t");
ok(trz2.col === 24,
  "tab resize: widen resurrects cleared stop (xterm.js anchor fill)");
const trz3 = tsTerm(10);
feedTerm(trz3, "\x1b[9G\x1b[g\x1b[4G\x1bH"); resizeTerm(trz3, 30, 6);
feedTerm(trz3, "\r\t\t\t\t");
ok(trz3.col === 27,
  "tab resize: widen fills every 8 from last stop anchor (3,11,19,27)");
const trz4 = tsTerm(30);
feedTerm(trz4, "\x1b[30G\x1bH"); resizeTerm(trz4, 20, 6);
feedTerm(trz4, "\x1b[17G\t");
ok(trz4.col === 19, "tab resize: narrow, beyond-width stop not landed on");
resizeTerm(trz4, 30, 6); feedTerm(trz4, "\x1b[25G\t");
ok(trz4.col === 29, "tab resize: beyond-width stop kept, usable after widen back");
const trz5 = tsTerm(30);
feedTerm(trz5, "\x1b[17G\x1b[g"); resizeTerm(trz5, 20, 6);
feedTerm(trz5, "\x1b[9G\t");
ok(trz5.col === 16,
  "tab resize: narrow also anchor-fills (xterm.js setupTabStops(newCols))");
const trz6 = tsTerm(30);
feedTerm(trz6, "\x1b[17G\x1b[g"); resizeTerm(trz6, 30, 12);
feedTerm(trz6, "\x1b[9G\t");
ok(trz6.col === 24,
  "tab resize rows-only: anchor 24 fill does not resurrect cleared 16");
// rows-only resize refills like a cols change (xterm.js
// BufferSet.resize runs setupTabStops(newCols) whenever the
// geometry actually changes): clear-all refills defaults,
// a cleared last default is refilled from its anchor, a
// custom anchor's spacing continues; both buffers fill,
// a same-size resize stays a no-op (Terminal.resize)
const trz7 = tsTerm(30);
feedTerm(trz7, "\x1b[3g"); resizeTerm(trz7, 30, 12);
feedTerm(trz7, "\r\t");
ok(trz7.col === 8, "tab resize rows-only grow: clear-all refills defaults");
feedTerm(trz7, "\x1b[2I");
ok(trz7.col === 24, "tab resize rows-only: CHT uses refilled stops");
feedTerm(trz7, "\x1b[Z");
ok(trz7.col === 16, "tab resize rows-only: CBT uses refilled stops");
const trz8 = tsTerm(30);
feedTerm(trz8, "\x1b[25G\x1b[g"); resizeTerm(trz8, 30, 3);
feedTerm(trz8, "\x1b[17G\t");
ok(trz8.col === 24,
  "tab resize rows-only shrink: cleared last stop refilled from anchor 16");
const trz9 = tsTerm(30);
feedTerm(trz9, "\x1b[3g\x1b[4G\x1bH"); resizeTerm(trz9, 30, 10);
feedTerm(trz9, "\r\t");
ok(trz9.col === 3, "tab resize rows-only: custom stop kept");
feedTerm(trz9, "\t");
ok(trz9.col === 11, "tab resize rows-only: fill continues custom anchor spacing");
feedTerm(trz9, "\x1b[2I");
ok(trz9.col === 27, "tab resize rows-only: CHT over anchor-filled stops");
feedTerm(trz9, "\x1b[Z");
ok(trz9.col === 19, "tab resize rows-only: CBT over anchor-filled stops");
const trz10 = tsTerm(30);
feedTerm(trz10, "\x1b[3g\x1b[4G\x1bH\x1b[?1049h\x1b[25G\x1b[g");
resizeTerm(trz10, 30, 12);
feedTerm(trz10, "\x1b[17G\t");
ok(trz10.col === 24, "tab resize rows-only alt: active alt stops refilled");
feedTerm(trz10, "\x1b[?1049l\r\t\t");
ok(trz10.col === 11, "tab resize rows-only alt: stashed main stops refilled too");
feedTerm(trz10, "\x1b[20G\t");
ok(trz10.col === 27, "tab resize rows-only alt: no stop crosstalk between buffers");
const trz11 = tsTerm(30);
feedTerm(trz11, "\x1b[3g\x1b[4G\x1bH\x1b[?47h\x1b[25G\x1b[g\x1b[?47l");
resizeTerm(trz11, 30, 12);
feedTerm(trz11, "\x1b[?47h\x1b[17G\t");
ok(trz11.col === 24, "tab resize rows-only 47: saved alt stops refilled inactive");
feedTerm(trz11, "\x1b[?47l\r\t\t");
ok(trz11.col === 11, "tab resize rows-only 47: main anchor fill independent");
const trz12 = tsTerm(30);
feedTerm(trz12, "\x1b[3g"); resizeTerm(trz12, 30, 6);
feedTerm(trz12, "\r\t");
ok(trz12.col === 29, "tab resize same-size: no refill, cleared stops stay cleared");
const trz13 = tsTerm(40);
feedTerm(trz13, "\x1b[25G\x1b[g\x1b[31G\x1bH");
resizeTerm(trz13, 30, 6); resizeTerm(trz13, 30, 12);
feedTerm(trz13, "\x1b[17G\t");
ok(trz13.col === 29,
  "tab resize rows-only: stop at exactly cols keeps setupTabStops guard");
const trz14 = tsTerm(30);
feedTerm(trz14, "\x1b[3g"); resizeTerm(trz14, 30, NaN);
feedTerm(trz14, "\r\t");
ok(trz14.col === 29, "tab resize rows-only: invalid rows falls back, no refill");
const trz15 = tsTerm(30);
feedTerm(trz15, "\x1b[3g"); resizeTerm(trz15, 30, 9999);
feedTerm(trz15, "\r\t");
ok(trz15.col === 8, "tab resize rows-only: clamped row growth still refills");
feedTerm(trz15, "\x1b[3g"); resizeTerm(trz15, 30, 9999);
feedTerm(trz15, "\r\t");
ok(trz15.col === 29,
  "tab resize rows-only: repeat past clamp is same-size, no refill");
const trz16 = tsTerm(30);
feedTerm(trz16, "\x1b[3g\x1b[6G"); resizeTerm(trz16, 30, 12);
ok(trz16.col === 5, "tab resize rows-only: refill leaves cursor put");
feedTerm(trz16, "\t");
ok(trz16.col === 8, "tab resize rows-only: HT from kept cursor to refilled stop");
// main/alt per-buffer stops (xterm.js Buffer.tabs): fresh alt
// defaults like margins/region, 47 keeps alt stops
const talt = tsTerm();
feedTerm(talt, "\x1b[4G\x1bH\x1b[9G\x1b[g\x1b[?1049h\r\t");
ok(talt.col === 8, "tab alt: fresh alt has default stops, main custom not leaked");
feedTerm(talt, "\x1b[6G\x1bH\x1b[?1049l\r\t");
ok(talt.col === 3, "tab alt: exit restores main stops");
feedTerm(talt, "\x1b[?1049h\r\t");
ok(talt.col === 8, "tab alt: re-enter 1049 fresh defaults, alt custom discarded");
feedTerm(talt, "\x1b[?1049l");
const t47 = tsTerm();
feedTerm(t47, "\x1b[?47h\x1b[6G\x1bH\x1b[9G\x1b[g\x1b[?47l\r\t");
ok(t47.col === 8, "tab 47: main stops untouched by alt");
feedTerm(t47, "\x1b[?47h\r\t");
ok(t47.col === 5, "tab 47: re-enter restores alt stops");
feedTerm(t47, "\x1b[?47l");
// resize fills both buffers (active alt + stashed main)
const trzalt = tsTerm(10);
feedTerm(trzalt, "\x1b[?1049h"); resizeTerm(trzalt, 30, 6);
feedTerm(trzalt, "\r\t\t\t");
ok(trzalt.col === 24, "tab resize alt: active alt stops filled");
feedTerm(trzalt, "\x1b[?1049l\r\t\t\t");
ok(trzalt.col === 24, "tab resize alt: stashed main stops filled too");
// DECSTR in alt does not touch stashed main stops
const tstralt = tsTerm();
feedTerm(tstralt, "\x1b[4G\x1bH\x1b[?1049h\x1b[!p\x1b[?1049l\r\t");
ok(tstralt.col === 3, "tab DECSTR alt: main stops preserved");
// per-tab isolation + split ESC H across chunks
const ttabs = createTermTabs();
const ttA = addTermTab(ttabs, { cols: 40, rows: 6 });
const ttB = addTermTab(ttabs, { cols: 40, rows: 6 });
feedTab(ttabs, ttA.key, "\x1b[4G\x1bH\r\t");
feedTab(ttabs, ttB.key, "\r\t");
ok(ttA.term.col === 3 && ttB.term.col === 8, "tab: stops per terminal tab isolated");
// audit edges: stop exactly on a margin bound, private
// prefixes ignored, 47-saved set filled on resize, 1 column
const tbound = tlm();
feedTerm(tbound, "\x1b[13G\x1bH\x1b[9G\x1b[I");
ok(tbound.col === 12, "tab margins: CHT lands on right-margin stop");
feedTerm(tbound, "\x1b[I");
ok(tbound.col === 12, "tab margins: CHT from right-margin stop stays bound");
feedTerm(tbound, "\x1b[4G\x1bH\x1b[9G\x1b[Z");
ok(tbound.col === 3, "tab margins: CBT lands on left-margin stop");
feedTerm(tbound, "\x1b[Z");
ok(tbound.col === 3, "tab margins: CBT from left-margin stop stays bound");
const tpriv = tsTerm();
feedTerm(tpriv, "\x1b[?2I\x1b[17G\x1b[?Z");
ok(tpriv.col === 16, "tab malformed: CSI ?I / ?Z private forms ignored");
const t47rz = tsTerm(10);
feedTerm(t47rz, "\x1b[?47h\x1b[?47l"); resizeTerm(t47rz, 30, 6);
feedTerm(t47rz, "\x1b[?47h\r\t\t\t");
ok(t47rz.col === 24, "tab resize 47: saved alt stops filled while inactive");
feedTerm(t47rz, "\x1b[?47l");
const t1col = createTerm(1, 3);
feedTerm(t1col, "a\t\x1b[I\x1b[Z\x1bH\x1b[g\x1b[3g\t");
ok(t1col.col === 0, "tab 1-column: HT/CHT/CBT/HTS/TBC safe, stays column 1");
resizeTerm(t1col, 20, 3); feedTerm(t1col, "\r\t\t");
ok(t1col.col === 16, "tab 1-column: widen from 1 fills defaults");
const tsplit = tsTerm();
feedTerm(tsplit, "\x1b[4G\x1b"); feedTerm(tsplit, "H\r\t");
ok(tsplit.col === 3, "HTS: ESC H split across chunks still sets stop");

// --- DECRQSS / XTGETTCAP DCS queries (red probe first:
// every DCS was swallowed, all 9 probe queries got "") ---
const dq = (t, pt) => ask(t, `\x1bP$q${pt}\x1b\\`);
const hx = (s) => [...s].map((c) => c.charCodeAt(0).toString(16).padStart(2, "0")).join("");
const xq = (t, names) => ask(t, `\x1bP+q${names.map(hx).join(";")}\x1b\\`);
const dcsTerm = () => createTerm(80, 24);
// DECRQSS m: default, attributes, basic/bright colors
const dm = dcsTerm();
ok(dq(dm, "m") === "\x1bP1$r0m\x1b\\", "DECRQSS m: default 0m");
feedTerm(dm, "\x1b[1;3;4;31;42m");
ok(dq(dm, "m") === "\x1bP1$r0;1;3;4;31;42m\x1b\\", "DECRQSS m: bold italic underline fg bg");
feedTerm(dm, "\x1b[2m");
ok(dq(dm, "m") === "\x1bP1$r0;1;2;3;4;31;42m\x1b\\", "DECRQSS m: dim joins");
feedTerm(dm, "\x1b[22;23;24m");
ok(dq(dm, "m") === "\x1bP1$r0;31;42m\x1b\\", "DECRQSS m: 22/23/24 clear attributes");
feedTerm(dm, "\x1b[91;103m");
ok(dq(dm, "m") === "\x1bP1$r0;91;103m\x1b\\", "DECRQSS m: bright fg/bg replace");
feedTerm(dm, "\x1b[39m");
ok(dq(dm, "m") === "\x1bP1$r0;103m\x1b\\", "DECRQSS m: 39 drops fg only");
feedTerm(dm, "\x1b[0m");
ok(dq(dm, "m") === "\x1bP1$r0m\x1b\\", "DECRQSS m: SGR 0 resets report");
// 256-color and truecolor keep their set form, even when
// the value equals a palette entry (truecolor probe)
feedTerm(dm, "\x1b[38;5;196;48;5;240m");
ok(dq(dm, "m") === "\x1bP1$r0;38;5;196;48;5;240m\x1b\\", "DECRQSS m: 256-color fg/bg");
feedTerm(dm, "\x1b[38;2;255;0;0m");
ok(dq(dm, "m") === "\x1bP1$r0;38;2;255;0;0;48;5;240m\x1b\\",
  "DECRQSS m: truecolor equal to palette 196 stays 38;2");
feedTerm(dm, "\x1b[48;2;1;2;3m");
ok(dq(dm, "m") === "\x1bP1$r0;38;2;255;0;0;48;2;1;2;3m\x1b\\", "DECRQSS m: truecolor bg");
feedTerm(dm, "\x1b[38;5;300;48;2;999;0;0m");
ok(dq(dm, "m") === "\x1bP1$r0;38;5;255;48;2;255;0;0m\x1b\\",
  "DECRQSS m: out-of-range color params clamped as rendered");
// rendition attributes report truthfully now that they
// render (full matrix in the SGR attributes section below)
feedTerm(dm, "\x1b[0;5;7;8;9;53m");
ok(dq(dm, "m") === "\x1bP1$r0;5;7;8;9;53m\x1b\\",
  "DECRQSS m: blink/inverse/invisible/strike/overline claimed");
// DECSC/DECRC and DECSTR/RIS move the reported SGR too
feedTerm(dm, "\x1b[1;31m\x1b7\x1b[0;32m");
ok(dq(dm, "m") === "\x1bP1$r0;32m\x1b\\", "DECRQSS m: after change");
feedTerm(dm, "\x1b8");
ok(dq(dm, "m") === "\x1bP1$r0;1;5;7;8;9;53;31m\x1b\\",
  "DECRQSS m: DECRC restores spec incl. rendition attributes");
feedTerm(dm, "\x1b[!p");
ok(dq(dm, "m") === "\x1bP1$r0m\x1b\\", "DECRQSS m: DECSTR resets");
feedTerm(dm, "\x1b[31m\x1bc");
ok(dq(dm, "m") === "\x1bP1$r0m\x1b\\", "DECRQSS m: RIS resets");
// DECRQSS r: DECSTBM, per buffer
const dr = dcsTerm();
ok(dq(dr, "r") === "\x1bP1$r1;24r\x1b\\", "DECRQSS r: full screen default");
feedTerm(dr, "\x1b[3;10r");
ok(dq(dr, "r") === "\x1bP1$r3;10r\x1b\\", "DECRQSS r: set region");
feedTerm(dr, "\x1b[?1049h");
ok(dq(dr, "r") === "\x1bP1$r1;24r\x1b\\", "DECRQSS r: fresh alt default region");
feedTerm(dr, "\x1b[2;5r\x1b[?1049l");
ok(dq(dr, "r") === "\x1bP1$r3;10r\x1b\\", "DECRQSS r: main region restored");
feedTerm(dr, "\x1b[r");
ok(dq(dr, "r") === "\x1bP1$r1;24r\x1b\\", "DECRQSS r: DECSTBM reset");
// DECRQSS s: DECSLRM margins, per buffer, ?69 on or off
const ds = dcsTerm();
ok(dq(ds, "s") === "\x1bP1$r1;80s\x1b\\", "DECRQSS s: full width default");
feedTerm(ds, "\x1b[?69h\x1b[5;40s");
ok(dq(ds, "s") === "\x1bP1$r5;40s\x1b\\", "DECRQSS s: set margins");
feedTerm(ds, "\x1b[?1049h");
ok(dq(ds, "s") === "\x1bP1$r1;80s\x1b\\", "DECRQSS s: fresh alt full width");
feedTerm(ds, "\x1b[?1049l");
ok(dq(ds, "s") === "\x1bP1$r5;40s\x1b\\", "DECRQSS s: main margins restored");
feedTerm(ds, "\x1b[?69l");
ok(dq(ds, "s") === "\x1bP1$r1;80s\x1b\\", "DECRQSS s: ?69 reset restores full width");
// DECRQSS SP q: DECSCUSR cursor style
const dc = dcsTerm();
ok(dq(dc, " q") === "\x1bP1$r0 q\x1b\\", "DECRQSS SP q: default 0");
feedTerm(dc, "\x1b[5 q");
ok(dq(dc, " q") === "\x1bP1$r5 q\x1b\\", "DECRQSS SP q: set style");
feedTerm(dc, "\x1b[9 q");
ok(dq(dc, " q") === "\x1bP1$r5 q\x1b\\", "DECRQSS SP q: out-of-range set ignored");
feedTerm(dc, "\x1bc");
ok(dq(dc, " q") === "\x1bP1$r0 q\x1b\\", "DECRQSS SP q: RIS resets");
// untracked / unknown Pt: invalid reply, no Pt echoed
for (const pt of ['"p', "t", "$|", "$}", "$~", "){", "*|",
    "x", "", "mm", " m", "M", "1m", "q"]) {
  ok(dq(dc, pt) === "\x1bP0$r\x1b\\", `DECRQSS ${JSON.stringify(pt)}: invalid`);
}
// XTGETTCAP: the whole claimed table, exact values
const dx = dcsTerm();
ok(xq(dx, ["TN"]) === `\x1bP1+r${hx("TN")}=${hx("xterm-256color")}\x1b\\`, "XTGETTCAP TN");
ok(xq(dx, ["name"]) === `\x1bP1+r${hx("name")}=${hx("xterm-256color")}\x1b\\`, "XTGETTCAP name");
ok(xq(dx, ["Co"]) === `\x1bP1+r${hx("Co")}=${hx("256")}\x1b\\`, "XTGETTCAP Co");
ok(xq(dx, ["colors"]) === `\x1bP1+r${hx("colors")}=${hx("256")}\x1b\\`, "XTGETTCAP colors");
ok(xq(dx, ["RGB"]) === `\x1bP1+r${hx("RGB")}=${hx("8/8/8")}\x1b\\`, "XTGETTCAP RGB");
ok(xq(dx, ["Tc"]) === `\x1bP1+r${hx("Tc")}=\x1b\\`, "XTGETTCAP Tc boolean empty value");
ok(xq(dx, ["TN", "Co", "RGB"])
  === `\x1bP1+r${hx("TN")}=${hx("xterm-256color")};${hx("Co")}=${hx("256")};${hx("RGB")}=${hx("8/8/8")}\x1b\\`,
  "XTGETTCAP multi: one reply, request order");
// unclaimed capabilities: invalid, never invented
for (const cap of ["Ms", "pairs", "cols",
    "lines", "co", "li", "tn", "rgb", "tc", "kcuu1", "ku", "Ss",
    "Se", "bce", "xenl", "setrgbf", "constructor", "__proto__"]) {
  ok(xq(dx, [cap]) === "\x1bP0+r\x1b\\", `XTGETTCAP ${cap}: not claimed`);
}
// mixed valid + invalid: only the valid pairs come back
ok(xq(dx, ["Ms", "Co", "pairs"])
  === `\x1bP1+r${hx("Co")}=${hx("256")}\x1b\\`, "XTGETTCAP mixed: invalid omitted");
// uppercase hex accepted, reply name canonical lowercase hex
ok(ask(dx, `\x1bP+q${hx("TN").toUpperCase()}\x1b\\`)
  === `\x1bP1+r${hx("TN")}=${hx("xterm-256color")}\x1b\\`, "XTGETTCAP uppercase hex");
// malformed Pt: empty, empty entries, odd/non-hex, overlong
ok(ask(dx, "\x1bP+q\x1b\\") === "\x1bP0+r\x1b\\", "XTGETTCAP empty Pt invalid");
ok(ask(dx, `\x1bP+q;${hx("Co")};;\x1b\\`)
  === `\x1bP1+r${hx("Co")}=${hx("256")}\x1b\\`, "XTGETTCAP empty entries skipped");
ok(ask(dx, "\x1bP+q436\x1b\\") === "\x1bP0+r\x1b\\", "XTGETTCAP odd-length hex invalid");
ok(ask(dx, "\x1bP+qzzzz\x1b\\") === "\x1bP0+r\x1b\\", "XTGETTCAP non-hex invalid");
ok(ask(dx, `\x1bP+q${"41".repeat(100)}\x1b\\`) === "\x1bP0+r\x1b\\",
  "XTGETTCAP overlong name invalid");
ok(ask(dx, `\x1bP+q${Array(100).fill(hx("Co")).join(";")}\x1b\\`)
  .split(";").length === 64, "XTGETTCAP name count bounded at 64");
// other DCS strings stay swallowed, no reply, no screen text
const dother = dcsTerm();
ok(ask(dother, "\x1bP1;1|17/1b\x1b\\") === "", "DCS UDK swallowed");
ok(ask(dother, `\x1bP+p${hx("Co")}=${hx("8")}\x1b\\`) === "", "DCS XTSETTCAP swallowed");
ok(ask(dother, "\x1bP$q") === "" && ask(dother, "m\x1b\\") === "\x1bP1$r0m\x1b\\",
  "DECRQSS split across chunks");
ok(termText(dother) === "", "DCS queries print nothing");
// split at every boundary, incl. inside ST
const dsplitSrc = `\x1bP+q${hx("Co")}\x1b\\`;
let dsplitOk = true;
for (let cut = 1; cut < dsplitSrc.length; cut++) {
  const t = dcsTerm();
  feedTerm(t, dsplitSrc.slice(0, cut));
  if (takeTermReplies(t) !== "") dsplitOk = false;
  feedTerm(t, dsplitSrc.slice(cut));
  if (takeTermReplies(t) !== `\x1bP1+r${hx("Co")}=${hx("256")}\x1b\\`) dsplitOk = false;
}
ok(dsplitOk, "XTGETTCAP split at every chunk boundary");
// queries disturb nothing: screen, cursor, wrap-pending, style
const dkeep = createTerm(10, 4);
feedTerm(dkeep, "\x1b[31m0123456789"); // fills row, wrap pending
const dkeepBefore = termText(dkeep);
ok(dq(dkeep, "m") === "\x1bP1$r0;31m\x1b\\" && termText(dkeep) === dkeepBefore
  && dkeep.wrapPending, "DECRQSS keeps screen + wrap-pending");
feedTerm(dkeep, "X");
ok(termText(dkeep) === "0123456789\nX", "wrap still happens after DECRQSS");
ok(xq(dkeep, ["TN"]) !== "" && dkeep.row === 1 && dkeep.col === 1,
  "XTGETTCAP keeps cursor");
// reply queue stays bounded under query spam
const dspam = dcsTerm();
feedTerm(dspam, `\x1bP+q${hx("TN")}\x1b\\`.repeat(5000));
ok(takeTermReplies(dspam).length <= 65536 + 64, "DCS reply queue capped");
// overlong complete DCS: bounded invalid reply, no hang;
// unterminated overlong DCS: dropped, next query fine
const dbig = dcsTerm();
ok(ask(dbig, `\x1bP+q${"41".repeat(40000)}\x1b\\`) === "\x1bP0+r\x1b\\",
  "overlong DCS entry skipped, invalid reply");
ok(ask(dbig, `\x1bP+q${"41".repeat(40000)}`) === "", "unterminated overlong DCS dropped");
ok(ask(dbig, "\x1b\\") === "" && dq(dbig, "m") === "\x1bP1$r0m\x1b\\"
  && termText(dbig) === "", "terminal clean after overlong DCS");
// per-tab isolation: SGR/region answers follow each tab
const dtabs = createTermTabs();
const dtA = addTermTab(dtabs, { cols: 40, rows: 6 });
const dtB = addTermTab(dtabs, { cols: 40, rows: 6 });
feedTab(dtabs, dtA.key, "\x1b[31m\x1b[2;4r");
feedTab(dtabs, dtB.key, "\x1b[32m");
ok(dq(dtA.term, "m") === "\x1bP1$r0;31m\x1b\\"
  && dq(dtB.term, "m") === "\x1bP1$r0;32m\x1b\\"
  && dq(dtA.term, "r") === "\x1bP1$r2;4r\x1b\\"
  && dq(dtB.term, "r") === "\x1bP1$r1;6r\x1b\\",
  "DECRQSS per-tab SGR/region isolated");
// --- DECSCA protection + DECSED/DECSEL selective erase
// (red probe first: CSI Ps " q was swallowed, DECRQSS "q
// answered invalid, and ?J/?K erased protected text too;
// the old invalid-Pt list above no longer pins "q) ---
const sca = () => createTerm(20, 4);
const scaQ = (t) => dq(t, '"q');
const scaT = sca();
ok(scaQ(scaT) === '\x1bP1$r0"q\x1b\\', "DECSCA: DECRQSS default 0");
feedTerm(scaT, '\x1b[1"q');
ok(scaQ(scaT) === '\x1bP1$r1"q\x1b\\', "DECSCA: DECRQSS reports 1");
feedTerm(scaT, '\x1b[2"q');
ok(scaQ(scaT) === '\x1bP1$r2"q\x1b\\', "DECSCA: DECRQSS reports 2 verbatim");
feedTerm(scaT, '\x1b[0"q');
ok(scaQ(scaT) === '\x1bP1$r0"q\x1b\\', "DECSCA: DECRQSS back to 0");
// malformed Ps ignored whole, setting untouched
feedTerm(scaT, '\x1b[1"q\x1b[3"q\x1b[9"q\x1b["q\x1b[1;2"q\x1b[?0"q');
ok(scaQ(scaT) === '\x1bP1$r1"q\x1b\\',
  "DECSCA: >2 / omitted / multi-param / private ignored");
ok(dq(scaT, '" q') === "\x1bP0$r\x1b\\",
  "DECSCA: DECRQSS Pt with space is not the byte form");
// DECSEL ?2: only protected cells survive, in place
const sel = sca();
feedTerm(sel, 'ab\x1b[1"qPROT\x1b[2"qcd\r\x1b[?2K');
ok(termText(sel) === "  PROT", "DECSEL ?2 keeps protected, erases rest");
// DECSEL ?0 / ?1 from/to cursor inclusive
const sel0 = sca();
feedTerm(sel0, 'ab\x1b[1"qP\x1b[0"qcd\x1b[3G\x1b[?0K');
ok(termText(sel0) === "abP", "DECSEL ?0 erases right of cursor only");
const sel1 = sca();
feedTerm(sel1, 'ab\x1b[1"qP\x1b[0"qcd\x1b[4G\x1b[?1K');
ok(termText(sel1) === "  P d", "DECSEL ?1 erases left incl. cursor, keeps protected");
// DECSED ?0 below / ?1 above / ?2 all, cursor unmoved
const sed = sca();
feedTerm(sed, 'aa\r\n\x1b[1"qPP\x1b[0"qbb\r\ncc\x1b[2;1H\x1b[?0J');
ok(termText(sed) === "aa\nPP\n" && sed.row === 1 && sed.col === 0,
  "DECSED ?0 erases below, keeps protected, cursor stays");
const sed1 = sca();
feedTerm(sed1, 'aa\r\n\x1b[1"qPP\x1b[0"qbb\r\ncc\x1b[2;4H\x1b[?1J');
ok(termText(sed1) === "\nPP\ncc", "DECSED ?1 erases above incl. cursor row left");
const sed2 = sca();
feedTerm(sed2, 'aa\r\n\x1b[1"qPP\x1b[0"qbb\x1b[?2J');
ok(termText(sed2) === "\nPP", "DECSED ?2 erases all but protected");
// ?3 is not a selective form: ignored, never ED saved-lines
const sed3 = sca();
feedTerm(sed3, 'ab\x1b[?3J\x1b[?3K');
ok(termText(sed3) === "ab", "DECSED/DECSEL ?3 ignored whole");
// plain EL/ED erase protected cells too
const plain = sca();
feedTerm(plain, 'ab\x1b[1"qPROT\x1b[0"q\r\x1b[K');
ok(termText(plain) === "", "EL erases protected cells");
const plainJ = sca();
feedTerm(plainJ, '\x1b[1"qPROT\x1b[2J');
ok(termText(plainJ) === "", "ED erases protected cells");
// wide chars: protected pair kept whole, unprotected erased whole
const wide = sca();
feedTerm(wide, 'a\x1b[1"q中\x1b[0"qb\r\x1b[?2K');
ok(termText(wide) === " 中", "DECSEL keeps protected wide char whole");
const wide2 = sca();
feedTerm(wide2, 'a中b\x1b[1"qP\r\x1b[?2K');
ok(termText(wide2) === "    P", "DECSEL erases unprotected wide char whole");
// rendition: erased cell keeps its SGR, protected cell
// renders exactly like unprotected (no visual marking)
const rend = sca();
feedTerm(rend, '\x1b[41ma\x1b[1"qb\x1b[0"q\r\x1b[?2K');
ok(termLines(rend)[0].some((sp) => sp.text.includes("b") && sp.style?.bg)
  && termLines(rend)[0][0].style?.bg,
  "DECSEL: erased cell keeps rendition, protected keeps style");
const rend2 = sca();
feedTerm(rend2, '\x1b[?25l\x1b[31ma\x1b[1"qb');
ok(termLines(rend2)[0].length === 1 && termLines(rend2)[0][0].text === "ab",
  "DECSCA: protected cell has no visual marking");
// overwriting a protected cell replaces its protection
const over = sca();
feedTerm(over, '\x1b[1"qP\x1b[0"q\rX\r\x1b[?2K');
ok(termText(over) === "", "DECSCA: overwrite drops protection");
// DECSC/DECRC save and restore the setting; SGR 0 does not
const sav = sca();
feedTerm(sav, '\x1b[1"q\x1b7\x1b[0"q\x1b8');
ok(scaQ(sav) === '\x1bP1$r1"q\x1b\\', "DECSCA: DECRC restores saved setting");
feedTerm(sav, '\x1b[0m');
ok(scaQ(sav) === '\x1bP1$r1"q\x1b\\', "DECSCA: SGR 0 leaves protection alone");
// DECSTR / RIS reset to 0
feedTerm(sav, '\x1b[!p');
ok(scaQ(sav) === '\x1bP1$r0"q\x1b\\', "DECSCA: DECSTR resets");
feedTerm(sav, '\x1b[1"q\x1bc');
ok(scaQ(sav) === '\x1bP1$r0"q\x1b\\', "DECSCA: RIS resets");
// setting is terminal-global across alt/main like SGR;
// protected cells stay in their own buffer
const altT = sca();
feedTerm(altT, '\x1b[1"qMAIN\x1b[?1049h');
ok(scaQ(altT) === '\x1bP1$r1"q\x1b\\', "DECSCA: setting carries into alt");
feedTerm(altT, 'ALT\x1b[0"q\x1b[?2J\x1b[?1049l');
ok(termText(altT).includes("MAIN"), "DECSCA: alt selective erase leaves main cells");
feedTerm(altT, '\r\x1b[?2K');
ok(termText(altT).includes("MAIN"), "DECSCA: main protected cells survive DECSEL");
// wrap-pending undisturbed, like SGR
const pend = createTerm(10, 4);
feedTerm(pend, '0123456789\x1b[1"qX');
ok(termText(pend) === "0123456789\nX", "DECSCA: wrap still happens after set");
// split across chunks, set and query alike
const split = sca();
feedTerm(split, '\x1b[1"');
feedTerm(split, 'qP\x1b[0"q\r\x1b[?2K');
ok(termText(split) === "P", "DECSCA: set split across chunks");
ok(ask(split, '\x1bP$q"') === "" && ask(split, 'q\x1b\\') === '\x1bP1$r0"q\x1b\\',
  "DECSCA: DECRQSS split across chunks");
// protection travels with cells through insert shift + reflow
const shift = sca();
feedTerm(shift, 'ab\x1b[1"qP\x1b[0"q\x1b[1G\x1b[@\r\x1b[?2K');
ok(termText(shift) === "   P", "DECSCA: ICH-shifted protected cell stays protected");
const reflow = createTerm(10, 4);
feedTerm(reflow, 'abcdefgh\x1b[1"qP\x1b[0"q');
resizeTerm(reflow, 5, 4);
feedTerm(reflow, '\x1b[?2J');
ok(termText(reflow).includes("P") && !termText(reflow).includes("a"),
  "DECSCA: protection survives resize reflow");
// per-tab isolation
const scaTabs = createTermTabs();
const scaA = addTermTab(scaTabs, { cols: 40, rows: 6 });
const scaB = addTermTab(scaTabs, { cols: 40, rows: 6 });
feedTab(scaTabs, scaA.key, '\x1b[1"qP');
feedTab(scaTabs, scaB.key, 'Q\r\x1b[?2K');
ok(scaQ(scaA.term) === '\x1bP1$r1"q\x1b\\'
  && scaQ(scaB.term) === '\x1bP1$r0"q\x1b\\'
  && termText(scaA.term) === "P" && termText(scaB.term) === "",
  "DECSCA: per-tab setting and cells isolated");

// --- DECERA / DECSERA / DECFRA rectangular area ops
// (red probe first: all three $ intermediates were
// swallowed whole, so no rectangle ever changed) ---
const rect = () => createTerm(20, 4);
// DECERA erases exactly the rectangle, cursor unmoved
const era = rect();
feedTerm(era, 'abcd\r\nefgh\r\nijkl\x1b[1;2;2;3$z');
ok(termText(era) === "a  d\ne  h\nijkl" && era.row === 2 && era.col === 4,
  "DECERA: rectangle erased, cursor stays");
// DECERA ignores protection and leaves plain blanks
// (the ED/EL caliber), even under a coloured pen
const eraP = rect();
feedTerm(eraP, '\x1b[41mab\x1b[1"qP\x1b[0"q\x1b[42m\x1b[1;1;1;3$z');
ok(termText(eraP) === ""
  && termLines(eraP)[0].every((sp) => !sp.style?.bg),
  "DECERA: protected erased, plain blank, no pen bg");
// DECSERA keeps protected cells; erased cells keep
// their rendition (DECSED/DECSEL caliber)
const sera = rect();
feedTerm(sera, '\x1b[41ma\x1b[1"qP\x1b[0"qb\x1b[1;1;1;3${');
ok(termText(sera) === " P" && termLines(sera)[0][0].style?.bg,
  "DECSERA: protected kept, erased keeps rendition");
// DECFRA fills with Pc in the current SGR pen, cursor
// unmoved, materialising rows below the written text
const fra = rect();
feedTerm(fra, '\x1b[31m\x1b[88;2;3;3;5$x');
ok(termText(fra) === "\n  XXX\n  XXX" && fra.row === 0 && fra.col === 0
  && termLines(fra)[1].some((sp) => sp.text === "XXX" && sp.style?.fg),
  "DECFRA: fill in current pen, rows materialised");
// defaults: omitted Pt/Pl = 1, Pb/Pr = screen bottom/right
const eraD = rect();
feedTerm(eraD, 'ab\r\ncd\x1b[$z');
ok(termText(eraD) === "\n", "DECERA: omitted params erase whole screen");
const fraD = createTerm(5, 2);
feedTerm(fraD, '\x1b[35$x');
ok(termText(fraD) === "#####\n#####", "DECFRA: omitted rect fills whole screen");
const seraD = rect();
feedTerm(seraD, 'a\x1b[1"qP\x1b[0"qb\x1b[${');
ok(termText(seraD) === " P", "DECSERA: omitted params, whole screen selective");
// 0 means the default too, per parameter
const era0 = rect();
feedTerm(era0, 'ab\r\ncd\x1b[0;0;0;0$z');
ok(termText(era0) === "\n", "DECERA: zero params are defaults");
const fra0 = createTerm(5, 2);
feedTerm(fra0, '\x1b[35;0;0;0;0$x');
ok(termText(fra0) === "#####\n#####", "DECFRA: zero rect params are defaults");
// partial params: the rest default
const eraPart = rect();
feedTerm(eraPart, 'ab\r\ncd\r\nef\x1b[2$z');
ok(termText(eraPart) === "ab\n\n", "DECERA: Pt only, rest default");
const eraPart2 = rect();
feedTerm(eraPart2, 'abcd\x1b[;3$z');
ok(termText(eraPart2) === "ab", "DECERA: Pl only, rest default");
// out-of-range coordinates clamp to the screen
const eraC = createTerm(5, 2);
feedTerm(eraC, 'abcde\r\nfghij\x1b[99;99;99;99$z');
ok(termText(eraC) === "abcde\nfghi",
  "DECERA: huge Pt/Pl clamp to last cell");
const fraC = createTerm(5, 2);
feedTerm(fraC, '\x1b[88;1;4;1;99$x');
ok(termText(fraC) === "   XX", "DECFRA: Pr clamps to right edge");
// inverted rectangle (after defaults/clamping) is a no-op
const eraInv = rect();
feedTerm(eraInv, 'abcd\r\nefgh\x1b[2;1;1;3$z\x1b[1;4;2;2$z\x1b[88;2;1;1;3$x\x1b[2;1;1;3${');
ok(termText(eraInv) === "abcd\nefgh",
  "rect ops: Pt>Pb / Pl>Pr ignored whole");
// Pc range: 32..126 and 160..255 fill, anything else
// (incl. omitted Pc) ignores the whole sequence
const fraPc = createTerm(5, 1);
feedTerm(fraPc, '\x1b[126;1;1;1;1$x\x1b[160;1;2;1;2$x\x1b[255;1;3;1;3$x\x1b[32;1;4;1;5$x');
ok(termText(fraPc) === "~\u00a0\u00ff",
  "DECFRA: Pc 126/160/255/32 fill");
const fraBad = rect();
feedTerm(fraBad, 'abcd\x1b[0;1;1;1;4$x\x1b[31;1;1;1;4$x\x1b[127;1;1;1;4$x'
  + '\x1b[159;1;1;1;4$x\x1b[256;1;1;1;4$x\x1b[9999;1;1;1;4$x'
  + '\x1b[$x\x1b[;1;1;1;4$x');
ok(termText(fraBad) === "abcd",
  "DECFRA: Pc outside 32..126/160..255 ignored whole");
// DECFRA overwrites protected cells; the fill takes the
// current DECSCA setting like printing does
const fraProt = rect();
feedTerm(fraProt, '\x1b[1"qP\x1b[0"q\x1b[88;1;1;1;1$x\x1b[1;1;1;1${');
ok(termText(fraProt) === "", "DECFRA: fill under DECSCA 0 is erasable");
const fraProt2 = rect();
feedTerm(fraProt2, 'a\x1b[1"q\x1b[88;1;1;1;1$x\x1b[0"q\x1b[1;1;1;1${');
ok(termText(fraProt2) === "X", "DECFRA: fill under DECSCA 1 is protected");
// wide chars at the rectangle edge are never split:
// erasing/filling one half takes the whole char, and a
// protected wide char survives DECSERA whole
const eraW = rect();
feedTerm(eraW, 'a\u4e2db\x1b[1;3;1;3$z');
ok(termText(eraW) === "a  b", "DECERA: cont half in rect erases whole wide");
const eraW2 = rect();
feedTerm(eraW2, 'a\u4e2db\x1b[1;2;1;2$z');
ok(termText(eraW2) === "a  b", "DECERA: head half in rect erases whole wide");
const seraW = rect();
feedTerm(seraW, 'a\x1b[1"q\u4e2d\x1b[0"qb\x1b[1;3;1;3${');
ok(termText(seraW) === "a\u4e2db", "DECSERA: protected wide kept whole at edge");
const seraW2 = rect();
feedTerm(seraW2, '\u4e2d\x1b[1"qP\x1b[0"q\x1b[1;1;1;1${');
ok(termText(seraW2) === "  P", "DECSERA: unprotected wide erased whole at edge");
const fraW = rect();
feedTerm(fraW, 'a\u4e2db\x1b[88;1;3;1;3$x');
ok(termText(fraW) === "a Xb", "DECFRA: fill over cont half blanks head");
const fraW2 = rect();
feedTerm(fraW2, 'a\u4e2db\x1b[88;1;2;1;2$x');
ok(termText(fraW2) === "aX b", "DECFRA: fill over head half blanks cont");
// alt buffer: the rectangle acts on the active buffer only
const eraAlt = rect();
feedTerm(eraAlt, 'MAIN\x1b[?1049h\ralt!\x1b[1;1;1;4$z\x1b[88;2;1;2;2$x');
ok(termText(eraAlt) === "\nXX\n\n", "rect ops: act in alt buffer");
feedTerm(eraAlt, '\x1b[?1049l');
ok(termText(eraAlt).includes("MAIN"), "rect ops: main buffer untouched");
// main buffer: coordinates are the visible screen (the
// last screenRows rows), scrollback above is untouched
const eraSb = createTerm(10, 3);
feedTerm(eraSb, 'l1\r\nl2\r\nl3\r\nl4\x1b[1;1;1;2$z');
ok(termText(eraSb) === "l1\n\nl3\nl4",
  "DECERA: main rect is visible-screen relative");
// origin mode: coordinates count from the scroll-region
// top (+ left margin) and clamp inside the region
const eraOrg = createTerm(10, 4);
feedTerm(eraOrg, 'r1\r\nr2\r\nr3\r\nr4\x1b[2;3r\x1b[?6h\x1b[1;1;1;2$z');
ok(termText(eraOrg) === "r1\n\nr3\nr4",
  "DECERA: origin mode counts from region top");
const eraOrg2 = createTerm(10, 4);
feedTerm(eraOrg2, 'r1\r\nr2\r\nr3\r\nr4\x1b[2;3r\x1b[?6h\x1b[1;1;99;99$z');
ok(termText(eraOrg2) === "r1\n\n\nr4",
  "DECERA: origin mode clamps inside region");
// margins alone (no origin) do not limit the rectangle;
// origin + margins counts columns from the left margin
const eraMar = createTerm(10, 4);
feedTerm(eraMar, 'abcdefgh\x1b[?69h\x1b[3;6s\x1b[1;1;1;2$z');
ok(termText(eraMar) === "  cdefgh",
  "DECERA: margins without origin do not limit");
const eraMar2 = createTerm(10, 4);
feedTerm(eraMar2, 'abcdefgh\x1b[?69h\x1b[3;6s\x1b[?6h\x1b[1;1;1;1$z');
ok(termText(eraMar2) === "ab defgh",
  "DECERA: origin counts columns from left margin");
// wrap-pending survives a rectangle op (xterm), cursor
// position too: the next print still wraps
const eraPend = createTerm(10, 4);
feedTerm(eraPend, '0123456789\x1b[1;1;1;1$zX');
ok(termText(eraPend) === " 123456789\nX",
  "DECERA: wrap-pending kept");
// malformed forms are other controls, ignored whole:
// private prefix, doubled intermediate, colon sub-params
const eraBad = rect();
feedTerm(eraBad, 'abcd\x1b[?1;1;1;2$z\x1b[1;1;1;2$$z\x1b[1:2;1;1;2$z'
  + '\x1b[?88;1;1;1;2$x\x1b[?1;1;1;2${');
ok(termText(eraBad) === "abcd",
  "rect ops: private / $$ / colon forms ignored");
// extra parameters beyond the rectangle are ignored
// (xterm Param() caliber), the rectangle still applies
const eraExtra = rect();
feedTerm(eraExtra, 'abcd\x1b[1;1;1;2;99$z');
ok(termText(eraExtra) === "  cd", "DECERA: fifth parameter ignored");
const fraExtra = rect();
feedTerm(fraExtra, 'abcd\x1b[88;1;2;1;3;99$x');
ok(termText(fraExtra) === "aXXd", "DECFRA: sixth parameter ignored");
// erase ops never materialise rows; split chunks parse
const eraRows = rect();
feedTerm(eraRows, 'ab\x1b[3;1;4;20$z\x1b[3;1;4;20${');
ok(eraRows.rows.length === 1 && termText(eraRows) === "ab",
  "DECERA/DECSERA: empty area stays empty, no rows made");
const eraSplit = rect();
feedTerm(eraSplit, 'abcd\x1b[1;2;1;');
feedTerm(eraSplit, '3$z');
ok(termText(eraSplit) === "a  d", "DECERA: split across chunks");
// wrapped continuation: fully erasing the row detaches
// it, a partial rectangle keeps the logical line joined
const eraWrap = createTerm(5, 4);
feedTerm(eraWrap, 'abcdefgh\x1b[2;1;2;5$z');
ok(termText(eraWrap) === "abcde\n" && !eraWrap.rows[1].wrapped,
  "DECERA: whole continuation row erased detaches wrapped");
const eraWrap2 = createTerm(5, 4);
feedTerm(eraWrap2, 'abcdefgh\x1b[2;1;2;1$z');
ok(termText(eraWrap2) === "abcde\n gh" && eraWrap2.rows[1].wrapped,
  "DECERA: partial erase keeps wrapped");
// per-tab isolation
const eraTabs = createTermTabs();
const eraA = addTermTab(eraTabs, { cols: 20, rows: 4 });
const eraB = addTermTab(eraTabs, { cols: 20, rows: 4 });
feedTab(eraTabs, eraA.key, 'abcd\x1b[1;1;1;2$z');
feedTab(eraTabs, eraB.key, 'wxyz');
ok(termText(eraA.term) === "  cd" && termText(eraB.term) === "wxyz",
  "rect ops: per-tab isolated");

// --- DECCARA / DECRARA rectangular attribute ops
// (red probe first 4/4 red: both $ r / $ t were swallowed
// whole, attributes never changed; xterm ctlseqs / VT510
// caliber, see terminal.js) ---
const spanOf = (t, txt) => termLines(t).flat().find((sp) => sp.text === txt);
// DECCARA sets exactly the rectangle, rendered via styleCss,
// text and cursor untouched
const cara = rect();
feedTerm(cara, 'abcd\r\nefgh\x1b[2*x\x1b[1;2;2;3;1;4$r');
ok(spanOf(cara, "bc")?.style?.bold && spanOf(cara, "bc")?.style?.underline === 1
  && styleCss(spanOf(cara, "bc").style).fontWeight === 700
  && styleCss(spanOf(cara, "bc").style).textDecoration === "underline"
  && spanOf(cara, "fg")?.style?.bold
  && !spanOf(cara, "a")?.style?.bold && !spanOf(cara, "d")?.style?.bold
  && !spanOf(cara, "e")?.style?.bold && !spanOf(cara, "h")?.style?.bold
  && termText(cara) === "abcd\nefgh" && cara.row === 1 && cara.col === 4,
  "DECCARA: 1;4 bold+underline in rect only, cursor stays");
// DECCARA 5;7;8: slow blink, inverse, conceal all render
const cara2 = rect();
feedTerm(cara2, 'ab\x1b[1;1;1;2;5;7;8$r');
ok(spanOf(cara2, "ab")?.style?.blink === 5 && spanOf(cara2, "ab")?.style?.inverse
  && spanOf(cara2, "ab")?.style?.conceal
  && styleCss(spanOf(cara2, "ab").style).animationName === "cxu-term-blink"
  && styleCss(spanOf(cara2, "ab").style).color === "transparent"
  && styleCss(spanOf(cara2, "ab").style).backgroundColor === TERM_FG,
  "DECCARA: 5;7;8 blink+inverse+conceal render");
// DECCARA 0 clears bold/underline/blink/inverse only:
// conceal (xterm ext, needs 28), dim/italic/strike/
// overline and colors survive (ctlseqs caliber)
const cara0 = rect();
feedTerm(cara0, '\x1b[1;2;3;4;5;7;8;9;53;31;42;58;5;196mab\x1b[0m\x1b[1;1;1;2;0$r');
const cara0st = spanOf(cara0, "ab")?.style;
ok(cara0st && !cara0st.bold && cara0st.underline === 0 && cara0st.blink === 0
  && !cara0st.inverse && cara0st.conceal && cara0st.dim && cara0st.italic
  && cara0st.strike && cara0st.overline && cara0st.fg && cara0st.bg
  && cara0st.underlineColor,
  "DECCARA: 0 clears four, conceal/dim/colors survive");
// the Ps list is cumulative in order
const caraOrd = rect();
feedTerm(caraOrd, '\x1b[4;7mab\x1b[0mcd\x1b[1;1;1;2;0;1$r\x1b[1;3;1;4;1;0$r');
ok(spanOf(caraOrd, "ab")?.style?.bold && !spanOf(caraOrd, "ab")?.style?.underline
  && !spanOf(caraOrd, "ab")?.style?.inverse
  && !spanOf(caraOrd, "cd")?.style?.bold,
  "DECCARA: Ps cumulative, 0;1 vs 1;0");
// individual clears 22/24/25/27/28; 22 keeps dim,
// 24 keeps the SGR 58 underline color
const caraClr = rect();
feedTerm(caraClr, '\x1b[1;2;4;5;7;8;58;5;196mab\x1b[0m\x1b[1;1;1;2;22;24;25;27;28$r');
const caraClrst = spanOf(caraClr, "ab")?.style;
ok(caraClrst && !caraClrst.bold && caraClrst.dim && caraClrst.underline === 0
  && caraClrst.underlineColor && caraClrst.blink === 0
  && !caraClrst.inverse && !caraClrst.conceal,
  "DECCARA: 22/24/25/27/28 clear, dim+ul color kept");
// values outside the VT/xterm set are ignored, not full SGR
const caraIgn = rect();
feedTerm(caraIgn, 'ab\x1b[1;1;1;2;2;3;6;9;31;41;53;99$r');
ok(spanOf(caraIgn, "ab") && styleCss(spanOf(caraIgn, "ab").style) === undefined,
  "DECCARA: 2/3/6/9/colors/53 ignored");
// omitted/empty Ps defaults to 0; omitted rectangle is
// the whole screen
const caraDef = rect();
feedTerm(caraDef, '\x1b[1mab\x1b[0m\x1b[1;1;1;2$r');
ok(!spanOf(caraDef, "ab")?.style?.bold, "DECCARA: omitted Ps = 0");
const caraDef2 = rect();
feedTerm(caraDef2, '\x1b[1;4mab\r\ncd\x1b[0m\x1b[$r');
ok(!spanOf(caraDef2, "ab")?.style?.bold && !spanOf(caraDef2, "cd")?.style?.underline,
  "DECCARA: omitted params, whole screen Ps 0");
const caraDef3 = rect();
feedTerm(caraDef3, '\x1b[1mab\x1b[0m\x1b[;;;;$r');
ok(!spanOf(caraDef3, "ab")?.style?.bold, "DECCARA: empty params default");
const caraDef4 = rect();
feedTerm(caraDef4, '\x1b[1mab\x1b[0m\x1b[1;1;1;2;$r');
ok(!spanOf(caraDef4, "ab")?.style?.bold, "DECCARA: empty Ps slot = 0");
// DECRARA toggles per cell; toggling twice restores
const rara = rect();
feedTerm(rara, '\x1b[1ma\x1b[0mb\x1b[1;1;1;2;1$t');
ok(!spanOf(rara, "a")?.style?.bold && spanOf(rara, "b")?.style?.bold
  && styleCss(spanOf(rara, "b").style).fontWeight === 700,
  "DECRARA: 1 reverses bold per cell");
feedTerm(rara, '\x1b[1;1;1;2;1$t');
ok(spanOf(rara, "a")?.style?.bold && !spanOf(rara, "b")?.style?.bold,
  "DECRARA: second reversal restores");
// DECRARA 4/5/7/8 each toggle; styled underline and fast
// blink reverse off, then back to single/slow
const rara2 = rect();
feedTerm(rara2, '\x1b[4:3ma\x1b[6mb\x1b[7mc\x1b[8md\x1b[0m\x1b[1;1;1;4;4;5;7;8$t');
ok(spanOf(rara2, "a")?.style?.underline === 0
  && spanOf(rara2, "b")?.style?.blink === 0
  && !spanOf(rara2, "c")?.style?.inverse
  && !spanOf(rara2, "d")?.style?.conceal,
  "DECRARA: 4/5/7/8 reverse off (styled/fast too)");
feedTerm(rara2, '\x1b[1;1;1;4;4;5;7;8$t');
ok(spanOf(rara2, "a")?.style?.underline === 1
  && spanOf(rara2, "b")?.style?.blink === 5
  && spanOf(rara2, "c")?.style?.inverse
  && spanOf(rara2, "d")?.style?.conceal,
  "DECRARA: reverse back on as single/slow");
// DECRARA 0 reverses the four, not conceal; cumulative
// 0;4 toggles underline twice (net unchanged)
const rara0 = rect();
feedTerm(rara0, '\x1b[8mab\x1b[0m\x1b[1;1;1;2;0$t');
const rara0st = spanOf(rara0, "ab")?.style;
ok(rara0st?.bold && rara0st.underline === 1 && rara0st.blink === 5
  && rara0st.inverse && rara0st.conceal,
  "DECRARA: 0 reverses four, conceal untouched");
const raraOrd = rect();
feedTerm(raraOrd, 'ab\x1b[1;1;1;2;0;4$t');
ok(spanOf(raraOrd, "ab")?.style?.bold
  && spanOf(raraOrd, "ab")?.style?.underline === 0
  && spanOf(raraOrd, "ab")?.style?.inverse,
  "DECRARA: Ps cumulative, 0;4 underline net unchanged");
// DECRARA does not reverse on 22/24/25/27/28 or others
const raraIgn = rect();
feedTerm(raraIgn, '\x1b[1;4mab\x1b[0mcd\x1b[1;1;1;4;22;24;25;27;28;2;3;31$t');
ok(spanOf(raraIgn, "ab")?.style?.bold && spanOf(raraIgn, "ab")?.style?.underline === 1
  && styleCss(spanOf(raraIgn, "cd").style) === undefined,
  "DECRARA: 22/24/25/27/28 and others ignored");
// omitted Ps defaults to 0 (reverse all four)
const raraDef = rect();
feedTerm(raraDef, 'ab\x1b[1;1;1;2$t');
ok(spanOf(raraDef, "ab")?.style?.bold && spanOf(raraDef, "ab")?.style?.inverse,
  "DECRARA: omitted Ps = 0 reverses four");
// rectangle defaults, clamping and inversion, DECERA caliber
const caraPart = rect();
feedTerm(caraPart, 'ab\r\ncd\r\nef\x1b[2;;2;;1$r');
ok(!spanOf(caraPart, "ab")?.style?.bold && spanOf(caraPart, "cd")?.style?.bold
  && !spanOf(caraPart, "ef")?.style?.bold,
  "DECCARA: Pt/Pb given, Pl/Pr default");
const caraClamp = createTerm(5, 2);
feedTerm(caraClamp, 'abcde\r\nfghij\x1b[99;99;99;99;1$r');
ok(spanOf(caraClamp, "j")?.style?.bold && !spanOf(caraClamp, "fghi")?.style?.bold,
  "DECCARA: huge coords clamp to last cell");
const caraInv = rect();
feedTerm(caraInv, 'abcd\r\nefgh\x1b[2*x\x1b[2;1;1;3;1$r\x1b[1;4;2;2;1$t');
ok(styleCss(spanOf(caraInv, "abcd").style) === undefined
  && styleCss(spanOf(caraInv, "efgh").style) === undefined,
  "DECCARA/DECRARA: inverted rectangle ignored whole");
const caraZero = rect();
feedTerm(caraZero, 'ab\x1b[0;0;0;0;1$r');
ok(spanOf(caraZero, "ab")?.style?.bold,
  "DECCARA: zero rect params are defaults");
// origin mode counts from region top + left margin and
// clamps inside; margins alone do not limit
const caraOrg = createTerm(10, 4);
feedTerm(caraOrg, 'r1\r\nr2\r\nr3\r\nr4\x1b[2;3r\x1b[?6h\x1b[?25l\x1b[1;1;99;99;1$r');
ok(!spanOf(caraOrg, "r1")?.style?.bold && spanOf(caraOrg, "r2")?.style?.bold
  && spanOf(caraOrg, "r3")?.style?.bold && !spanOf(caraOrg, "r4")?.style?.bold,
  "DECCARA: origin mode counts/clamps inside region");
const caraMar = createTerm(10, 4);
feedTerm(caraMar, 'abcdefgh\x1b[?69h\x1b[3;6s\x1b[?25l\x1b[1;1;1;2;1$r');
ok(spanOf(caraMar, "ab")?.style?.bold && !spanOf(caraMar, "cdefgh")?.style?.bold,
  "DECCARA: margins without origin do not limit");
const caraMar2 = createTerm(10, 4);
feedTerm(caraMar2, 'abcdefgh\x1b[?69h\x1b[3;6s\x1b[?6h\x1b[?25l\x1b[1;1;1;1;1$r');
ok(spanOf(caraMar2, "c")?.style?.bold && !spanOf(caraMar2, "ab")?.style?.bold,
  "DECCARA: origin counts columns from left margin");
// alt buffer acts on alt only; main coordinates are the
// visible screen, scrollback untouched
const caraAlt = rect();
feedTerm(caraAlt, 'MAIN\x1b[?1049h\ralt!\x1b[1;1;1;4;1$r');
ok(spanOf(caraAlt, "alt!")?.style?.bold, "DECCARA: acts in alt buffer");
feedTerm(caraAlt, '\x1b[?1049l');
ok(spanOf(caraAlt, "MAIN") && !spanOf(caraAlt, "MAIN").style?.bold,
  "DECCARA: main buffer untouched by alt rect");
const caraSb = createTerm(10, 3);
feedTerm(caraSb, 'l1\r\nl2\r\nl3\r\nl4\x1b[1;1;1;2;1$r');
ok(!spanOf(caraSb, "l1")?.style?.bold && spanOf(caraSb, "l2")?.style?.bold
  && !spanOf(caraSb, "l3")?.style?.bold,
  "DECCARA: main rect is visible-screen relative");
// wide chars are never split: either half in the rect
// changes both halves, exactly once (no double reversal)
const caraW = rect();
feedTerm(caraW, 'a\u4e2db\x1b[1;2;1;2;1$r');
ok(spanOf(caraW, "\u4e2d")?.style?.bold && caraW.rows[0][2].st?.bold
  && !spanOf(caraW, "a")?.style?.bold && termText(caraW) === "a\u4e2db",
  "DECCARA: head half in rect changes whole wide");
const caraW2 = rect();
feedTerm(caraW2, 'a\u4e2db\x1b[1;3;1;3;1$r');
ok(spanOf(caraW2, "\u4e2d")?.style?.bold && caraW2.rows[0][2].st?.bold,
  "DECCARA: cont half in rect changes whole wide");
const raraW = rect();
feedTerm(raraW, 'a\u4e2db\x1b[1;2;1;3;1$t');
ok(spanOf(raraW, "\u4e2d")?.style?.bold && raraW.rows[0][2].st?.bold,
  "DECRARA: both halves in rect reverse once only");
// empty area materialises (dense-grid caliber): inverse
// blanks paint, and a second reversal sees the state
const caraEmpty = rect();
feedTerm(caraEmpty, 'ab\x1b[2*x\x1b[2;3;2;5;7$r');
ok(termLines(caraEmpty)[1].some((sp) => sp.text === "   " && sp.style?.inverse
  && styleCss(sp.style).backgroundColor === TERM_FG),
  "DECCARA: inverse blanks materialise and paint");
feedTerm(caraEmpty, '\x1b[2;3;2;5;7$t');
ok(!termLines(caraEmpty)[1].some((sp) => sp.style?.inverse),
  "DECRARA: reversal on materialised blanks toggles off");
// protected cells are not exempt; protection itself and
// the current pen survive, wrap-pending too
const caraProt = rect();
feedTerm(caraProt, '\x1b[1"qP\x1b[0"q\x1b[1;1;1;1;1$r\x1b[1;1;1;1${');
ok(termText(caraProt) === "P" && spanOf(caraProt, "P")?.style?.bold,
  "DECCARA: protected cell changes, stays protected");
const caraPen = rect();
feedTerm(caraPen, '\x1b[1;31mab\x1b[1;1;1;2;0$rX');
ok(spanOf(caraPen, "X")?.style?.bold && spanOf(caraPen, "X")?.style?.fg,
  "DECCARA: current pen untouched");
const caraPend = createTerm(10, 4);
feedTerm(caraPend, '0123456789\x1b[1;1;1;1;1$rX');
ok(termText(caraPend) === "0123456789\nX" && spanOf(caraPend, "0")?.style?.bold,
  "DECCARA: wrap-pending kept");
// malformed forms are other controls, ignored whole;
// split chunks parse; wrapped rows stay joined
const caraBad = rect();
feedTerm(caraBad, 'abcd\x1b[?1;1;1;2;1$r\x1b[1;1;1;2;1$$r'
  + '\x1b[1:2;1;1;2;1$r\x1b[?1;1;1;2;1$t');
ok(styleCss(spanOf(caraBad, "abcd").style) === undefined,
  "DECCARA/DECRARA: private / $$ / colon forms ignored");
const caraSplit = rect();
feedTerm(caraSplit, 'abcd\x1b[1;2;1;3;');
feedTerm(caraSplit, '1$r');
ok(spanOf(caraSplit, "bc")?.style?.bold, "DECCARA: split across chunks");
const caraWrap = createTerm(5, 4);
feedTerm(caraWrap, 'abcdefgh\x1b[2;1;2;5;1$r');
ok(caraWrap.rows[1].wrapped && spanOf(caraWrap, "fgh")?.style?.bold,
  "DECCARA: attribute change keeps wrapped");
// per-tab isolation
const caraTabs = createTermTabs();
const caraA = addTermTab(caraTabs, { cols: 20, rows: 4 });
const caraB = addTermTab(caraTabs, { cols: 20, rows: 4 });
feedTab(caraTabs, caraA.key, 'abcd\x1b[1;1;1;2;1$r');
feedTab(caraTabs, caraB.key, 'wxyz');
ok(spanOf(caraA.term, "ab")?.style?.bold
  && styleCss(spanOf(caraB.term, "wxyz").style) === undefined,
  "DECCARA: per-tab isolated");

// --- DECSACE attribute change extent (red probe first
// 3/3 red: default/explicit stream still acted as the
// exact rectangle and DECRQSS *x answered invalid, then
// green; CSI Ps * x -- $ x is DECFRA -- VT510/xterm
// ctlseqs caliber, see terminal.js). Ps 0 is the VT510
// default, so a fresh terminal is in stream extent and
// the rectangle cases above select 2 explicitly. ---
const cellBold = (t, r, c) => !!t.rows[r]?.[c]?.st?.bold;
// default stream: start..end wrapping, flanks included
const saceDef = rect();
feedTerm(saceDef, 'abcd\r\nefgh\x1b[1;2;2;3;1$r');
ok(!cellBold(saceDef, 0, 0) && cellBold(saceDef, 0, 1)
  && cellBold(saceDef, 0, 3) && cellBold(saceDef, 1, 0)
  && cellBold(saceDef, 1, 2) && !cellBold(saceDef, 1, 3)
  && termText(saceDef) === "abcd\nefgh",
  "DECSACE: default extent is stream (VT510 Ps 0)");
// explicit 0 and 1 are the same stream; 2 confines to
// the exact rectangle; switching back reopens the stream
for (const ps of [0, 1]) {
  const t = rect();
  feedTerm(t, `abcd\r\nefgh\x1b[2*x\x1b[${ps}*x\x1b[1;2;2;3;1$r`);
  ok(cellBold(t, 0, 3) && cellBold(t, 1, 0),
    `DECSACE: Ps ${ps} stream extent`);
}
const saceRect = rect();
feedTerm(saceRect, 'abcd\r\nefgh\x1b[1*x\x1b[2*x\x1b[1;2;2;3;1$r');
ok(cellBold(saceRect, 0, 1) && !cellBold(saceRect, 0, 3)
  && !cellBold(saceRect, 1, 0) && cellBold(saceRect, 1, 2),
  "DECSACE: Ps 2 exact rectangle");
// omitted Ps selects the default 0 (stream)
const saceOmit = rect();
feedTerm(saceOmit, 'abcd\r\nefgh\x1b[2*x\x1b[*x\x1b[1;2;2;3;1$r');
ok(cellBold(saceOmit, 0, 3) && cellBold(saceOmit, 1, 0),
  "DECSACE: omitted Ps = 0 stream");
// three rows: the middle row is whole
const saceMid = rect();
feedTerm(saceMid, 'abcd\r\nefgh\r\nijkl\x1b[1;3;3;2;1$r');
ok(!cellBold(saceMid, 0, 1) && cellBold(saceMid, 0, 2)
  && cellBold(saceMid, 1, 0) && cellBold(saceMid, 1, 3)
  && cellBold(saceMid, 2, 1) && !cellBold(saceMid, 2, 2),
  "DECSACE: stream middle row whole");
// Pl > Pr across rows is a valid stream, not inverted
const saceCross = rect();
feedTerm(saceCross, 'abcd\r\nefgh\x1b[1;4;2;2;1$r');
ok(cellBold(saceCross, 0, 3) && cellBold(saceCross, 1, 1)
  && !cellBold(saceCross, 0, 2) && !cellBold(saceCross, 1, 2),
  "DECSACE: stream left>right across rows valid");
// end before start (same row, or bottom above top) is
// ignored whole
const saceInv = rect();
feedTerm(saceInv, 'abcd\r\nefgh\x1b[1;3;1;2;1$r\x1b[2;1;1;3;1$t');
ok(!cellBold(saceInv, 0, 1) && !cellBold(saceInv, 1, 0),
  "DECSACE: stream end before start ignored");
// single-row stream is just start..end
const saceRow = rect();
feedTerm(saceRow, 'abcd\x1b[1;2;1;3;1$r');
ok(!cellBold(saceRow, 0, 0) && cellBold(saceRow, 0, 1)
  && cellBold(saceRow, 0, 2) && !cellBold(saceRow, 0, 3),
  "DECSACE: single-row stream start..end");
// stream affects drawn cells only: undrawn positions
// are not materialised (no new rows, no filled cells),
// a drawn styled space does change
const saceDrawn = rect();
feedTerm(saceDrawn, 'ab\x1b[1;1;3;5;7$r');
ok(saceDrawn.rows.length === 1 && saceDrawn.rows[0].length === 2
  && saceDrawn.rows[0][0].st?.inverse,
  "DECSACE: stream drawn cells only, nothing made");
const saceSpace = rect();
feedTerm(saceSpace, '\x1b[41m \x1b[0ma\x1b[1;1;1;2;1$r');
ok(cellBold(saceSpace, 0, 0) && saceSpace.rows[0][0].st?.bg,
  "DECSACE: drawn styled space changes in stream");
// DECRARA stream reverses once per cell; twice restores
const saceRara = rect();
feedTerm(saceRara, 'abcd\r\nefgh\x1b[1;2;2;3;1$t');
ok(cellBold(saceRara, 0, 3) && cellBold(saceRara, 1, 0)
  && !cellBold(saceRara, 0, 0) && !cellBold(saceRara, 1, 3),
  "DECRARA: stream extent reverses flanks");
feedTerm(saceRara, '\x1b[1;2;2;3;1$t');
ok(!cellBold(saceRara, 0, 3) && !cellBold(saceRara, 1, 0),
  "DECRARA: stream second reversal restores");
// invalid Ps / extra params / colon / private / doubled
// intermediate leave the setting untouched
const saceBad = rect();
feedTerm(saceBad, 'abcd\r\nefgh\x1b[2*x\x1b[3*x\x1b[99*x'
  + '\x1b[1;2*x\x1b[1:2*x\x1b[?1*x\x1b[1**x\x1b[1;2;2;3;1$r');
ok(!cellBold(saceBad, 0, 3) && !cellBold(saceBad, 1, 0)
  && cellBold(saceBad, 0, 1),
  "DECSACE: invalid forms leave extent untouched");
// origin mode: start/end count from region top + left
// margin, but wrapping ignores origin (segments run to
// the screen edges, outside the margins)
const saceOrg = createTerm(10, 4);
feedTerm(saceOrg, 'abcdefgh\r\nijklmnop\r\nqrstuvwx'
  + '\x1b[2;3r\x1b[?69h\x1b[3;6s\x1b[?6h\x1b[?25l\x1b[1;2;2;2;1$r');
ok(cellBold(saceOrg, 1, 3) && cellBold(saceOrg, 2, 0)
  && cellBold(saceOrg, 2, 3) && !cellBold(saceOrg, 1, 2)
  && !cellBold(saceOrg, 2, 4) && !cellBold(saceOrg, 0, 0),
  "DECSACE: origin start/end, wrapping ignores origin");
// extent is terminal-global across main/alt
const saceAlt = rect();
feedTerm(saceAlt, 'MAIN\x1b[2*x\x1b[?1049h\rabcd\r\nefgh'
  + '\x1b[1;2;2;3;1$r');
ok(!cellBold(saceAlt, 0, 3) && cellBold(saceAlt, 0, 1),
  "DECSACE: rectangle extent shared into alt");
feedTerm(saceAlt, '\x1b[0*x\x1b[?1049l\x1b[1;2;1;3;1$r');
ok(cellBold(saceAlt, 0, 1) && cellBold(saceAlt, 0, 2),
  "DECSACE: stream set in alt applies in main");
// DECSTR preserves the extent (not in the VT510 DECSTR
// table); RIS resets to the default stream
const saceStr = rect();
feedTerm(saceStr, 'abcd\r\nefgh\x1b[2*x\x1b[!p\x1b[1;2;2;3;1$r');
ok(!cellBold(saceStr, 0, 3) && cellBold(saceStr, 0, 1),
  "DECSACE: DECSTR preserves extent");
const saceRis = rect();
feedTerm(saceRis, '\x1b[2*x\x1bcabcd\r\nefgh\x1b[1;2;2;3;1$r');
ok(cellBold(saceRis, 0, 3) && cellBold(saceRis, 1, 0),
  "DECSACE: RIS resets to default stream");
// DECSC/DECRC do not save/restore the extent
const saceSave = rect();
feedTerm(saceSave, 'abcd\r\nefgh\x1b[2*x\x1b7\x1b[0*x\x1b8'
  + '\x1b[1;2;2;3;1$r');
ok(cellBold(saceSave, 0, 3) && cellBold(saceSave, 1, 0),
  "DECSACE: DECSC/DECRC do not save extent");
// wide char at the stream edge: both halves, once only
const saceWide = rect();
feedTerm(saceWide, 'a\u4e2db\r\ncd\x1b[1;3;2;1;1$t');
ok(cellBold(saceWide, 0, 1) && cellBold(saceWide, 0, 2)
  && cellBold(saceWide, 1, 0) && !cellBold(saceWide, 0, 0),
  "DECSACE: wide pair at stream start reverses once");
// protected cells are not exempt in stream; pen, cursor
// and wrap-pending survive DECSACE + stream DECCARA
const saceProt = rect();
feedTerm(saceProt, '\x1b[1"qP\x1b[0"qQ\x1b[1;1;1;2;1$r'
  + '\x1b[1;1;1;1${');
ok(termText(saceProt) === "PQ" && cellBold(saceProt, 0, 0),
  "DECSACE: protected cell changes in stream");
const sacePen = createTerm(10, 4);
feedTerm(sacePen, '\x1b[1;31m0123456789\x1b[2*x\x1b[0*x'
  + '\x1b[1;1;1;1;0$rX');
ok(termText(sacePen) === "0123456789\nX"
  && spanOf(sacePen, "X")?.style?.bold
  && spanOf(sacePen, "X")?.style?.fg,
  "DECSACE: pen and wrap-pending untouched");
// wrapped rows stay joined under a stream change
const saceWrap = createTerm(5, 4);
feedTerm(saceWrap, 'abcdefgh\x1b[1;3;2;2;1$r');
ok(saceWrap.rows[1].wrapped && cellBold(saceWrap, 0, 4)
  && cellBold(saceWrap, 1, 0),
  "DECSACE: stream change keeps wrapped");
// main-buffer stream is visible-screen relative
const saceSb = createTerm(10, 3);
feedTerm(saceSb, 'l1\r\nl2\r\nl3\r\nl4\x1b[1;2;2;1;1$r');
ok(!spanOf(saceSb, "l1")?.style?.bold
  && cellBold(saceSb, 1, 1) && cellBold(saceSb, 2, 0)
  && !cellBold(saceSb, 3, 0),
  "DECSACE: stream visible-screen relative");
// clamping and omitted coordinates, stream caliber
const saceClamp = createTerm(5, 2);
feedTerm(saceClamp, 'abcde\r\nfghij\x1b[99;99;99;99;1$r');
ok(cellBold(saceClamp, 1, 4) && !cellBold(saceClamp, 1, 3),
  "DECSACE: huge stream coords clamp to last cell");
const saceAll = rect();
feedTerm(saceAll, 'ab\r\ncd\x1b[$r');
ok(!cellBold(saceAll, 0, 0),
  "DECSACE: omitted stream coords, Ps 0 clears");
// DECFRA ($ x) and DECERA stay exact rectangles even
// in stream extent: extent governs DECCARA/DECRARA only
const saceFra = rect();
feedTerm(saceFra, 'abcd\r\nefgh\x1b[0*x\x1b[88;1;2;2;3$x');
ok(termText(saceFra) === "aXXd\neXXh",
  "DECSACE: DECFRA unaffected by stream extent");
// DECRQSS *x reports the current extent verbatim
const saceQ = rect();
feedTerm(saceQ, '\x1bP$q*x\x1b\\');
ok(takeTermReplies(saceQ) === "\x1bP1$r0*x\x1b\\",
  "DECRQSS *x: default 0 stream");
feedTerm(saceQ, '\x1b[2*x\x1bP$q*x\x1b\\\x1b[1*x\x1bP$q*x\x1b\\');
ok(takeTermReplies(saceQ) === "\x1bP1$r2*x\x1b\\\x1bP1$r1*x\x1b\\",
  "DECRQSS *x: reports 2 then 1 verbatim");
// split across chunks; per-tab isolation
const saceSplit = rect();
feedTerm(saceSplit, 'abcd\r\nefgh\x1b[2*');
feedTerm(saceSplit, 'x\x1b[1;2;2;3;1$r');
ok(!cellBold(saceSplit, 0, 3) && cellBold(saceSplit, 0, 1),
  "DECSACE: split across chunks");
const saceTabs = createTermTabs();
const saceA = addTermTab(saceTabs, { cols: 20, rows: 4 });
const saceB = addTermTab(saceTabs, { cols: 20, rows: 4 });
feedTab(saceTabs, saceA.key, 'abcd\r\nefgh\x1b[2*x\x1b[1;2;2;3;1$r');
feedTab(saceTabs, saceB.key, 'abcd\r\nefgh\x1b[1;2;2;3;1$r');
ok(!cellBold(saceA.term, 0, 3) && cellBold(saceB.term, 0, 3),
  "DECSACE: per-tab isolated extent");

// --- DECCRA copy rectangular area (red probe first 3/3
// red: $ v was swallowed whole, nothing ever copied;
// xterm ctlseqs / VT510 caliber, see terminal.js) ---
// basic multi-row copy, source intact, cursor unmoved
const cra = rect();
feedTerm(cra, 'abcd\r\nefgh\r\nijkl\x1b[1;2;2;3;1;3;5;1$v');
ok(termText(cra) === "abcd\nefgh\nijklbc\n    fg"
  && cra.row === 2 && cra.col === 4,
  "DECCRA: rectangle copied to target, cursor stays");
// rendition + DECSCA protection copy with the cell, and
// the copy is deep: later source edits never alias it
const craAttr = rect();
feedTerm(craAttr, '\x1b[41m\x1b[1"qP\x1b[0"q\x1b[1;1;1;1;1;2;1;1$v'
  + '\x1b[1;1;1;1;1$r');
ok(termLines(craAttr)[1][0].text === "P"
  && termLines(craAttr)[1][0].style?.bg
  && !termLines(craAttr)[1][0].style?.bold
  && termLines(craAttr)[0][0].style?.bold,
  "DECCRA: rendition copied deep, no aliasing");
feedTerm(craAttr, '\x1b[2;1;2;1${');
ok(termText(craAttr) === "P\nP",
  "DECCRA: DECSCA protection copied with cell");
// a protected destination is overwritten (copy is not
// selective erase) and copied protection is the source
// cell's, never the current DECSCA setting
const craProt = rect();
feedTerm(craProt, 'a\r\n\x1b[1"qQ\x1b[1;1;1;1;1;2;1;1$v\x1b[0"q');
ok(termText(craProt) === "a\na",
  "DECCRA: protected destination overwritten");
feedTerm(craProt, '\x1b[2;1;2;1${');
ok(termText(craProt) === "a\n",
  "DECCRA: copied protection is source cell's");
// defaults: omitted target/page = 1;1 page 1, omitted
// source rectangle = whole screen, 0 = default too
const craDef = rect();
feedTerm(craDef, 'ab\r\ncd\x1b[2;1;2;2$v');
ok(termText(craDef) === "cd\ncd", "DECCRA: omitted page/target default 1");
const craDef2 = rect();
feedTerm(craDef2, 'ab\r\ncd\x1b[$v');
ok(termText(craDef2) === "ab\ncd\n\n",
  "DECCRA: omitted params whole screen to 1;1, rows made");
const craZero = createTerm(5, 2);
feedTerm(craZero, 'ab\x1b[0;0;0;0;0;0;0;0$v');
ok(termText(craZero) === "ab\n", "DECCRA: zero params are defaults");
// single page: a source or target page other than 1
// does not exist, the whole sequence is ignored
const craPage = rect();
feedTerm(craPage, 'ab\x1b[1;1;1;2;2;2;1;1$v\x1b[1;1;1;2;1;2;1;2$v'
  + '\x1b[1;1;1;2;99;2;1;99$v');
ok(termText(craPage) === "ab" && craPage.rows.length === 1,
  "DECCRA: page other than 1 ignored whole");
// target coordinates clamp into the bounds like every
// rectangle coordinate; the extent then clips
const craClamp = createTerm(5, 2);
feedTerm(craClamp, 'abcde\r\nfghij\x1b[1;1;1;2;1;99;99;1$v');
ok(termText(craClamp) === "abcde\nfghia",
  "DECCRA: huge target clamps to last cell, extent clips");
const craClip = createTerm(5, 3);
feedTerm(craClip, 'abc\r\ndef\r\nghi\x1b[1;1;3;3;1;3;4;1$v');
ok(termText(craClip) === "abc\ndef\nghiab",
  "DECCRA: extent clips at bottom/right, no wrap");
// source rectangle clamping / inversion, DECERA caliber
const craSrc = createTerm(5, 2);
feedTerm(craSrc, 'abcde\r\nfghij\x1b[99;99;99;99;1;1;1;1$v');
ok(termText(craSrc) === "jbcde\nfghij",
  "DECCRA: huge source clamps to last cell");
const craInv = rect();
feedTerm(craInv, 'abcd\r\nefgh\x1b[2;1;1;3;1;3;1;1$v\x1b[1;4;2;2;1;3;1;1$v');
ok(termText(craInv) === "abcd\nefgh" && craInv.rows.length === 2,
  "DECCRA: inverted source ignored whole");
// overlapping copies snapshot first (memmove semantics)
const craOv = rect();
feedTerm(craOv, 'a\r\nb\r\nc\x1b[1;1;2;1;1;2;1;1$v');
ok(termText(craOv) === "a\na\nb", "DECCRA: overlap down is memmove");
const craOv2 = rect();
feedTerm(craOv2, 'abcd\x1b[1;1;1;3;1;1;2;1$v');
ok(termText(craOv2) === "aabc", "DECCRA: overlap right is memmove");
const craOv3 = rect();
feedTerm(craOv3, 'abcd\x1b[1;2;1;4;1;1;1;1$v');
ok(termText(craOv3) === "bcdd", "DECCRA: overlap left is memmove");
// empty source cells copy as plain blanks and overwrite;
// the source area itself is not materialised
const craEmpty = rect();
feedTerm(craEmpty, 'ab\r\ncd\x1b[4;1;4;2;1;1;1;1$v');
ok(termText(craEmpty) === "\ncd" && craEmpty.rows.length === 2,
  "DECCRA: empty source blanks destination, no source rows");
// a styled space copies its rendition; destination rows
// materialise down to the target
const craSpace = rect();
feedTerm(craSpace, '\x1b[41m \x1b[0ma\x1b[1;1;1;1;1;2;1;1$v');
ok(termLines(craSpace)[1][0].style?.bg,
  "DECCRA: styled space copies rendition");
const craRows = rect();
feedTerm(craRows, 'ab\x1b[1;1;1;2;1;4;1;1$v');
ok(termText(craRows) === "ab\n\n\nab" && craRows.rows.length === 4,
  "DECCRA: destination rows materialise");
// wide chars copy whole and are never split at either
// edge: source edge cuts copy as a plain blank with the
// source far half untouched
const craW = rect();
feedTerm(craW, 'a\u4e2db\x1b[1;2;1;3;1;2;2;1$v');
ok(termText(craW) === "a\u4e2db\n \u4e2d"
  && craW.rows[1][2].ch === "",
  "DECCRA: wide char copied whole");
const craW2 = rect();
feedTerm(craW2, 'a\u4e2db\x1b[1;3;1;4;1;2;1;1$v');
ok(termText(craW2) === "a\u4e2db\n b",
  "DECCRA: cont half at source edge copies blank");
const craW3 = rect();
feedTerm(craW3, 'a\u4e2db\x1b[1;1;1;2;1;2;1;1$v');
ok(termText(craW3) === "a\u4e2db\na" && craW3.rows[1][1].ch === " ",
  "DECCRA: head half at source edge copies blank");
// overwriting one half at the destination blanks the
// far half outside the destination rectangle
const craW4 = rect();
feedTerm(craW4, 'ab\r\nx\u4e2dy\x1b[1;1;1;2;1;2;3;1$v');
ok(termText(craW4) === "ab\nx ab",
  "DECCRA: copy over cont half blanks head");
const craW5 = rect();
feedTerm(craW5, 'a\r\n\u4e2dy\x1b[1;1;1;1;1;2;1;1$v');
ok(termText(craW5) === "a\na y",
  "DECCRA: copy over head half blanks cont");
// a copied wide head clipped at the right bound becomes
// a plain blank, never an orphan head
const craW6 = createTerm(5, 2);
feedTerm(craW6, '\u4e2d\x1b[1;1;1;2;1;1;5;1$v');
ok(termText(craW6) === "\u4e2d" && craW6.rows[0][4].ch === " ",
  "DECCRA: wide head at clipped edge blanks");
// origin mode: source and target both count from the
// scroll-region top (+ left margin) and clamp inside;
// margins alone do not limit either end
const craOrg = createTerm(10, 4);
feedTerm(craOrg, 'r1\r\nr2\r\nr3\r\nr4\x1b[2;3r\x1b[?6h'
  + '\x1b[1;1;1;2;1;2;3;1$v');
ok(termText(craOrg) === "r1\nr2\nr3r2\nr4",
  "DECCRA: origin counts source and target from region");
const craOrg2 = createTerm(10, 4);
feedTerm(craOrg2, 'r1\r\nr2\r\nr3\r\nr4\x1b[2;3r\x1b[?6h'
  + '\x1b[1;1;1;2;1;99;99;1$v');
ok(termText(craOrg2) === "r1\nr2\nr3       r\nr4",
  "DECCRA: origin target clamps inside region");
const craMar = createTerm(10, 4);
feedTerm(craMar, 'abcdefgh\x1b[?69h\x1b[3;6s\x1b[1;1;1;2;1;2;1;1$v');
ok(termText(craMar) === "abcdefgh\nab",
  "DECCRA: margins without origin do not limit");
const craMar2 = createTerm(10, 4);
feedTerm(craMar2, 'abcdefgh\x1b[?69h\x1b[3;6s\x1b[?6h'
  + '\x1b[1;1;1;1;1;2;1;1$v');
ok(termText(craMar2) === "abcdefgh\n  c",
  "DECCRA: origin counts columns from left margin");
// alt buffer acts on alt only; main coordinates are the
// visible screen, scrollback untouched at both ends
const craAlt = rect();
feedTerm(craAlt, 'MAIN\x1b[?1049h\ralt!\x1b[1;1;1;4;1;2;1;1$v');
ok(termText(craAlt) === "alt!\nalt!\n\n",
  "DECCRA: acts in alt buffer");
feedTerm(craAlt, '\x1b[?1049l');
ok(termText(craAlt).includes("MAIN"),
  "DECCRA: main buffer untouched by alt copy");
const craSb = createTerm(10, 3);
feedTerm(craSb, 'l1\r\nl2\r\nl3\r\nl4\x1b[1;1;1;2;1;3;1;1$v');
ok(termText(craSb) === "l1\nl2\nl3\nl2",
  "DECCRA: main copy is visible-screen relative");
// cursor, wrap-pending and current pen survive the copy
const craPend = createTerm(10, 4);
feedTerm(craPend, '\x1b[1;31m0123456789\x1b[1;1;1;2;1;3;1;1$vX');
ok(termText(craPend) === "0123456789\nX\n01"
  && spanOf(craPend, "X")?.style?.bold
  && spanOf(craPend, "X")?.style?.fg,
  "DECCRA: wrap-pending and pen kept");
// the DECSCA setting itself is untouched by a copy
const craSet = rect();
feedTerm(craSet, 'a\x1b[1"q\x1b[1;1;1;1;1;2;1;1$vP\x1b[0"q'
  + '\x1b[1;1;1;2${');
ok(termText(craSet) === " P\na",
  "DECCRA: DECSCA setting untouched");
// malformed forms are other controls, ignored whole;
// extra parameters past the target page are ignored
const craBad = rect();
feedTerm(craBad, 'abcd\x1b[?1;1;1;2;1;2;1;1$v\x1b[1;1;1;2;1;2;1;1$$v'
  + '\x1b[1:2;1;1;2;1;2;1;1$v');
ok(termText(craBad) === "abcd" && craBad.rows.length === 1,
  "DECCRA: private / $$ / colon forms ignored");
const craExtra = rect();
feedTerm(craExtra, 'abcd\x1b[1;1;1;2;1;2;1;1;99$v');
ok(termText(craExtra) === "abcd\nab",
  "DECCRA: ninth parameter ignored");
// split chunks parse; wrapped destination rows detach
// only when the copy leaves them all blank
const craSplit = rect();
feedTerm(craSplit, 'abcd\x1b[1;1;1;2;1;2;');
feedTerm(craSplit, '1;1$v');
ok(termText(craSplit) === "abcd\nab", "DECCRA: split across chunks");
const craWrap = createTerm(5, 4);
feedTerm(craWrap, 'abcdefgh\x1b[4;1;4;5;1;2;1;1$v');
ok(termText(craWrap) === "abcde\n" && !craWrap.rows[1].wrapped,
  "DECCRA: all-blank copy detaches wrapped");
const craWrap2 = createTerm(5, 4);
feedTerm(craWrap2, 'abcdefgh\x1b[1;1;1;1;1;2;1;1$v');
ok(termText(craWrap2) === "abcde\nagh" && craWrap2.rows[1].wrapped,
  "DECCRA: partial copy keeps wrapped");
// per-tab isolation
const craTabs = createTermTabs();
const craA = addTermTab(craTabs, { cols: 20, rows: 4 });
const craB = addTermTab(craTabs, { cols: 20, rows: 4 });
feedTab(craTabs, craA.key, 'abcd\x1b[1;1;1;2;1;2;1;1$v');
feedTab(craTabs, craB.key, 'wxyz');
ok(termText(craA.term) === "abcd\nab" && termText(craB.term) === "wxyz",
  "DECCRA: per-tab isolated");

// --- SPA/EPA guarded area (ESC V / ESC W, ECMA-48;
// red probe first: both were swallowed whole, so guarded
// text was erased like any other). Guarded cells carry
// their own bit, distinct from DECSCA: ordinary ED/EL/ECH
// spare them (ERM reset default) and DECSED/DECSEL spare
// both kinds, while DECSERA/DECERA (DEC rectangle ops)
// honour only / not even the DECSCA bit. ---
const spa = () => createTerm(20, 4);
// basic: only the SPA..EPA span is guarded; EL spares it
const spaEl = spa();
feedTerm(spaEl, 'ab\x1bVGD\x1bWcd\r\x1b[2K');
ok(termText(spaEl) === "  GD", "SPA/EPA: EL spares guarded, erases rest");
// EL 0 / EL 1 from/to cursor inclusive
const spaEl0 = spa();
feedTerm(spaEl0, 'a\x1bVG\x1bWb\x1b[1G\x1b[0K');
ok(termText(spaEl0) === " G", "SPA/EPA: EL 0 spares guarded right of cursor");
const spaEl1 = spa();
feedTerm(spaEl1, 'a\x1bVG\x1bWb\x1b[3G\x1b[1K');
ok(termText(spaEl1) === " G", "SPA/EPA: EL 1 spares guarded left of cursor");
// ED 0 / ED 1 / ED 2 spare guarded cells in place
const spaEd0 = spa();
feedTerm(spaEd0, 'aa\r\n\x1bVGG\x1bWbb\r\ncc\x1b[2;1H\x1b[0J');
ok(termText(spaEd0) === "aa\nGG" && spaEd0.row === 1 && spaEd0.col === 0,
  "SPA/EPA: ED 0 spares guarded below, cursor stays");
const spaEd1 = spa();
feedTerm(spaEd1, 'aa\r\n\x1bVGG\x1bWbb\r\ncc\x1b[2;4H\x1b[1J');
ok(termText(spaEd1) === "\nGG\ncc", "SPA/EPA: ED 1 spares guarded above");
const spaEd2 = spa();
feedTerm(spaEd2, 'aa\r\n\x1bVGG\x1bWbb\x1b[2J');
ok(termText(spaEd2) === "\nGG", "SPA/EPA: ED 2 spares guarded");
// ECH spares guarded, erases unguarded neighbours
const spaEch = spa();
feedTerm(spaEch, 'a\x1bVG\x1bWb\r\x1b[3X');
ok(termText(spaEch) === " G", "SPA/EPA: ECH spares guarded");
// DECSED/DECSEL spare guarded too (both kinds)
const spaSel = spa();
feedTerm(spaSel, 'ab\x1bVGD\x1bWcd\r\x1b[?2K');
ok(termText(spaSel) === "  GD", "SPA/EPA: DECSEL spares guarded");
const spaSed = spa();
feedTerm(spaSed, 'aa\r\n\x1bVGG\x1bWbb\x1b[?2J');
ok(termText(spaSed) === "\nGG", "SPA/EPA: DECSED spares guarded");
// DECSERA honours only the DECSCA bit: guarded-only cells
// erase, DECSCA cells in the same rectangle stay
const spaSera = spa();
feedTerm(spaSera, '\x1bVG\x1bW\x1b[1"qP\x1b[0"q\x1b[1;1;1;2${');
ok(termText(spaSera) === " P", "SPA/EPA: DECSERA erases guarded-only");
// DECERA erases guarded and protected alike
const spaEra = spa();
feedTerm(spaEra, '\x1bVG\x1bW\x1b[1"qP\x1b[0"q\x1b[1;1;1;2$z');
ok(termText(spaEra) === "", "SPA/EPA: DECERA erases guarded");
// the two bits are independent: DECSCA text still falls
// to ordinary EL, guarded text to DECSERA (above), and a
// cell with both survives EL and DECSERA
const spaBoth = spa();
feedTerm(spaBoth, '\x1b[1"qP\x1b[0"q\r\x1b[2K');
ok(termText(spaBoth) === "", "SPA/EPA: DECSCA-only still falls to EL");
const spaBoth2 = spa();
feedTerm(spaBoth2, '\x1bV\x1b[1"qB\x1b[0"q\x1bW\r\x1b[2K\x1b[1;1;1;1${');
ok(termText(spaBoth2) === "B", "SPA/EPA: both bits survive EL + DECSERA");
// DECSCA setting and guarded state do not disturb each
// other: SPA does not change DECRQSS "q, DECSCA 0 does
// not end the guarded area, EPA does not clear DECSCA
const spaMix = spa();
feedTerm(spaMix, '\x1bV');
ok(scaQ(spaMix) === '\x1bP1$r0"q\x1b\\', "SPA/EPA: SPA leaves DECSCA setting");
feedTerm(spaMix, 'G\x1b[0"qH\x1bW\r\x1b[2K');
ok(termText(spaMix) === "GH", "SPA/EPA: DECSCA 0 does not end guarded area");
const spaMix2 = spa();
feedTerm(spaMix2, '\x1b[1"q\x1bVG\x1bWP\x1b[0"q\r\x1b[?2K');
ok(termText(spaMix2) === "GP", "SPA/EPA: EPA does not clear DECSCA");
// repeated SPA is one boolean area (no nesting count):
// one EPA ends it; unmatched EPA is a no-op
const spaNest = spa();
feedTerm(spaNest, '\x1bV\x1bVG\x1bWH\r\x1b[2K');
ok(termText(spaNest) === "G", "SPA/EPA: repeated SPA, one EPA ends area");
const spaUn = spa();
feedTerm(spaUn, '\x1bWab\r\x1b[2K');
ok(termText(spaUn) === "", "SPA/EPA: unmatched EPA is a no-op");
// overwriting a guarded cell drops the guard
const spaOver = spa();
feedTerm(spaOver, '\x1bVG\x1bW\rX\r\x1b[2K');
ok(termText(spaOver) === "", "SPA/EPA: overwrite drops guard");
// wide char guarded whole; unguarded wide erased whole
// next to a guarded cell; rendition kept, no visual mark
const spaWide = spa();
feedTerm(spaWide, 'a\x1bV\u4e2d\x1bWb\r\x1b[2K');
ok(termText(spaWide) === " \u4e2d", "SPA/EPA: EL keeps guarded wide whole");
const spaWide2 = spa();
feedTerm(spaWide2, 'a\u4e2db\x1bVG\x1bW\r\x1b[2K');
ok(termText(spaWide2) === "    G", "SPA/EPA: EL erases unguarded wide whole");
const spaRend = spa();
feedTerm(spaRend, '\x1b[?25l\x1b[41ma\x1bVb\x1bW');
ok(termLines(spaRend)[0].length === 1
  && termLines(spaRend)[0][0].text === "ab"
  && termLines(spaRend)[0][0].style?.bg,
  "SPA/EPA: guarded cell keeps rendition, no visual marking");
// cursor and wrap-pending untouched, like DECSCA
const spaPend = createTerm(10, 4);
feedTerm(spaPend, '0123456789\x1bVX\x1bW');
ok(termText(spaPend) === "0123456789\nX",
  "SPA/EPA: wrap still happens after SPA");
const spaCur = spa();
feedTerm(spaCur, 'ab\x1bV\x1bW');
ok(spaCur.row === 0 && spaCur.col === 2, "SPA/EPA: cursor unmoved");
// DECSC/DECRC save DECSCA only, never the guarded state
const spaSav = spa();
feedTerm(spaSav, '\x1bV\x1b7\x1bW\x1b8G\r\x1b[2K');
ok(termText(spaSav) === "", "SPA/EPA: DECRC does not restore guarded state");
const spaSav2 = spa();
feedTerm(spaSav2, '\x1b7\x1bVG\x1b8\x1b[2GH\x1bW\r\x1b[2K');
ok(termText(spaSav2) === "GH", "SPA/EPA: DECRC does not end guarded area");
// DECSTR ends the guarded state for new text but cells
// already guarded stay guarded; RIS likewise (fresh term)
const spaStr = spa();
feedTerm(spaStr, '\x1bVG\x1b[!pH\r\x1b[2K');
ok(termText(spaStr) === "G", "SPA/EPA: DECSTR ends state, cell stays guarded");
const spaRis = spa();
feedTerm(spaRis, '\x1bV\x1bcG\r\x1b[2K');
ok(termText(spaRis) === "", "SPA/EPA: RIS ends guarded state");
// state is terminal-global across alt/main like DECSCA;
// guarded cells stay in their own buffer
const spaAlt = spa();
feedTerm(spaAlt, '\x1bVMAIN\x1b[?1049h\rALT\x1bW\r\x1b[2K');
ok(termText(spaAlt).startsWith("ALT"), "SPA/EPA: guarded state carries into alt");
feedTerm(spaAlt, '\x1b[?1049l\r\x1b[2K');
ok(termText(spaAlt).includes("MAIN"), "SPA/EPA: main guarded cells survive EL");
// DECFRA fill carries the current guarded state like
// printing; DECCRA copies the guard with the cell
const spaFra = spa();
feedTerm(spaFra, '\x1bV\x1b[65;1;1;1;2$x\x1bW\r\x1b[2K');
ok(termText(spaFra) === "AA", "SPA/EPA: DECFRA fill is guarded while SPA");
const spaCra = spa();
feedTerm(spaCra, '\x1bVG\x1bW\x1b[1;1;1;1;1;2;1;1$v\r\x1b[2K');
ok(termText(spaCra) === "G\nG", "SPA/EPA: DECCRA copies guard with cell");
// guard travels through ICH shift and resize reflow
const spaShift = spa();
feedTerm(spaShift, 'ab\x1bVG\x1bW\x1b[1G\x1b[@\r\x1b[2K');
ok(termText(spaShift) === "   G", "SPA/EPA: ICH-shifted guarded cell stays");
const spaReflow = createTerm(10, 4);
feedTerm(spaReflow, 'abcdefgh\x1bVG\x1bW');
resizeTerm(spaReflow, 5, 4);
feedTerm(spaReflow, '\x1b[2J');
ok(termText(spaReflow).includes("G") && !termText(spaReflow).includes("a"),
  "SPA/EPA: guard survives resize reflow");
// 8-bit C1 forms are the same controls (ctlseqs: SPA is
// 0x96, EPA 0x97); split ESC across chunks parses
const spaC1 = spa();
feedTerm(spaC1, 'a\x96G\x97b\r\x1b[2K');
ok(termText(spaC1) === " G", "SPA/EPA: C1 0x96/0x97 forms guard");
const spaSplit = spa();
feedTerm(spaSplit, 'a\x1b');
feedTerm(spaSplit, 'VG\x1bW\r\x1b[2K');
ok(termText(spaSplit) === " G", "SPA/EPA: ESC split across chunks");
// malformed forms are other controls, never SPA/EPA:
// charset designate ESC ( V, CSI ... V, OSC payload
const spaBad = spa();
feedTerm(spaBad, '\x1b(Vab\r\x1b[2K');
ok(termText(spaBad) === "", "SPA/EPA: ESC ( V is charset, not SPA");
const spaBad2 = spa();
feedTerm(spaBad2, '\x1b[1Vab\r\x1b[2K');
ok(termText(spaBad2) === "", "SPA/EPA: CSI V is not SPA");
const spaBad3 = spa();
feedTerm(spaBad3, '\x1b]0;\x1bVtitle\x07ab\r\x1b[2K');
ok(termText(spaBad3) === "", "SPA/EPA: SPA inside OSC payload ignored");
// per-tab isolation
const spaTabs = createTermTabs();
const spaA = addTermTab(spaTabs, { cols: 20, rows: 4 });
const spaB = addTermTab(spaTabs, { cols: 20, rows: 4 });
feedTab(spaTabs, spaA.key, '\x1bVG');
feedTab(spaTabs, spaB.key, 'Q\r\x1b[2K');
ok(termText(spaA.term) === "G" && termText(spaB.term) === "",
  "SPA/EPA: per-tab state and cells isolated");

// --- ERM erasure mode (ANSI mode 6, CSI 6h / CSI 6l,
// ECMA-48; red probe first: 6h was swallowed, EL/ED/ECH
// still spared guarded cells and DECRQM 6 answered 4).
// Reset (PROTECT, default) ordinary erase spares guarded
// cells; set (ALL) it erases them too. DEC selective and
// rectangle erasures never consult ERM. ---
// DECRQM reports the real state, not permanently reset
const ermQ = spa();
ok(ask(ermQ, "\x1b[6$p") === "\x1b[6;2$y", "ERM: DECRQM 6 reset by default");
feedTerm(ermQ, "\x1b[6h");
ok(ask(ermQ, "\x1b[6$p") === "\x1b[6;1$y", "ERM: DECRQM 6 set after 6h");
feedTerm(ermQ, "\x1b[6l");
ok(ask(ermQ, "\x1b[6$p") === "\x1b[6;2$y", "ERM: DECRQM 6 reset after 6l");
// set: EL/ED/ECH erase guarded cells like any other
const ermEl = spa();
feedTerm(ermEl, 'ab\x1bVGD\x1bWcd\x1b[6h\r\x1b[2K');
ok(termText(ermEl) === "", "ERM set: EL erases guarded");
const ermEl0 = spa();
feedTerm(ermEl0, 'a\x1bVG\x1bWb\x1b[6h\x1b[1G\x1b[0K');
ok(termText(ermEl0) === "", "ERM set: EL 0 erases guarded");
const ermEl1 = spa();
feedTerm(ermEl1, 'a\x1bVG\x1bWb\x1b[6h\x1b[3G\x1b[1K');
ok(termText(ermEl1) === "", "ERM set: EL 1 erases guarded");
const ermEd = spa();
feedTerm(ermEd, 'aa\r\n\x1bVGG\x1bWbb\x1b[6h\x1b[2J');
ok(termText(ermEd) === "", "ERM set: ED 2 erases guarded");
const ermEd0 = spa();
feedTerm(ermEd0, 'aa\r\n\x1bVGG\x1bWbb\r\ncc\x1b[6h\x1b[2;1H\x1b[0J');
ok(termText(ermEd0) === "aa\n", "ERM set: ED 0 erases guarded below");
const ermEch = spa();
feedTerm(ermEch, 'a\x1bVG\x1bWb\x1b[6h\r\x1b[3X');
ok(termText(ermEch) === "", "ERM set: ECH erases guarded");
const ermWide = spa();
feedTerm(ermWide, 'a\x1bV\u4e2d\x1bWb\x1b[6h\r\x1b[2K');
ok(termText(ermWide) === "", "ERM set: EL erases guarded wide whole");
// reset again: protection returns for cells still guarded
const ermBack = spa();
feedTerm(ermBack, 'ab\x1bVGD\x1bWcd\x1b[6h\x1b[6l\r\x1b[2K');
ok(termText(ermBack) === "  GD", "ERM reset again: EL spares guarded");
// DEC selective/rectangle erasures ignore ERM entirely
const ermSel = spa();
feedTerm(ermSel, 'ab\x1bVGD\x1bWcd\x1b[6h\r\x1b[?2K');
ok(termText(ermSel) === "  GD", "ERM set: DECSEL still spares guarded");
const ermSed = spa();
feedTerm(ermSed, 'aa\r\n\x1bVGG\x1bWbb\x1b[6h\x1b[?2J');
ok(termText(ermSed) === "\nGG", "ERM set: DECSED still spares guarded");
const ermSera = spa();
feedTerm(ermSera, '\x1bVG\x1bW\x1b[1"qP\x1b[0"q\x1b[6h\x1b[1;1;1;2${');
ok(termText(ermSera) === " P", "ERM set: DECSERA caliber unchanged");
const ermEra = spa();
feedTerm(ermEra, '\x1bVG\x1bW\x1b[6h\x1b[1;1;1;1$z');
ok(termText(ermEra) === "", "ERM set: DECERA caliber unchanged");
// DECSTR and RIS reset ERM to the PROTECT default
const ermStr = spa();
feedTerm(ermStr, '\x1bVG\x1bW\x1b[6h\x1b[!p\r\x1b[2K');
ok(termText(ermStr) === "G" && ask(ermStr, "\x1b[6$p") === "\x1b[6;2$y",
  "ERM: DECSTR resets to PROTECT, guarded cell survives EL");
const ermRis = spa();
feedTerm(ermRis, '\x1b[6h\x1bc\x1bVG\x1bW\r\x1b[2K');
ok(termText(ermRis) === "G" && ask(ermRis, "\x1b[6$p") === "\x1b[6;2$y",
  "ERM: RIS resets to PROTECT");
// CSI ?6h/l is DECOM, never ERM; CSI 6h is never DECOM
const ermPriv = spa();
feedTerm(ermPriv, 'ab\x1bVGD\x1bWcd\x1b[?6h\r\x1b[2K');
ok(termText(ermPriv) === "  GD"
  && ask(ermPriv, "\x1b[6$p\x1b[?6$p") === "\x1b[6;2$y\x1b[?6;1$y",
  "ERM: ?6h sets DECOM only, guarded still spared");
const ermNoOrigin = spa();
feedTerm(ermNoOrigin, "\x1b[6h");
ok(ask(ermNoOrigin, "\x1b[?6$p\x1b[6$p") === "\x1b[?6;2$y\x1b[6;1$y",
  "ERM: 6h sets ERM only, DECOM stays reset");
// combined ANSI params still apply each mode (IRM + ERM)
const ermCombo = spa();
feedTerm(ermCombo, "\x1b[4;6h");
ok(ask(ermCombo, "\x1b[4$p\x1b[6$p") === "\x1b[4;1$y\x1b[6;1$y",
  "ERM: CSI 4;6h sets IRM and ERM");
// terminal-global across main/alt like the guarded state
const ermAlt = spa();
feedTerm(ermAlt, '\x1b[6h\x1b[?1049h\x1bVG\x1bW\r\x1b[2K');
ok(!termText(ermAlt).includes("G"), "ERM: set in main still erases guarded in alt");
feedTerm(ermAlt, '\x1b[6l\x1b[?1049l\x1bVG\x1bW\r\x1b[2K');
ok(termText(ermAlt) === "G", "ERM: reset in alt carries back to main");
// per-tab isolation
const ermTabs = createTermTabs();
const ermA = addTermTab(ermTabs, { cols: 20, rows: 4 });
const ermB = addTermTab(ermTabs, { cols: 20, rows: 4 });
feedTab(ermTabs, ermA.key, '\x1bVG\x1bW\x1b[6h\r\x1b[2K');
feedTab(ermTabs, ermB.key, '\x1bVG\x1bW\r\x1b[2K');
ok(termText(ermA.term) === "" && termText(ermB.term) === "G",
  "ERM: per-tab state isolated");

// --- OSC 52 clipboard write (red probe first: the write
// was swallowed, no queue/callback existed; the query
// form stays unanswered by design) ---
const clipTerm = () => createTerm(80, 24);
const clip = (t, seq) => { feedTerm(t, seq); return takeTermClipboard(t); };
const b64 = (s) => Buffer.from(s, "utf8").toString("base64");
ok(clip(clipTerm(), `\x1b]52;c;${b64("hello")}\x07`)[0] === "hello",
  "OSC52: basic write, BEL terminator");
ok(clip(clipTerm(), `\x1b]52;c;${b64("hello")}\x1b\\`)[0] === "hello",
  "OSC52: basic write, ST terminator");
ok(clip(clipTerm(), `\x1b]52;c;${b64("你好🙂\nline2")}\x07`)[0] === "你好🙂\nline2",
  "OSC52: UTF-8 multibyte + newline decoded");
ok(clip(clipTerm(), "\x1b]52;c;YQ==\x07")[0] === "a"
  && clip(clipTerm(), "\x1b]52;c;YWI=\x07")[0] === "ab"
  && clip(clipTerm(), "\x1b]52;c;YWI\x07")[0] === "ab",
  "OSC52: padded and unpadded base64");
ok(clip(clipTerm(), "\x1b]52;c;/w==\x07")[0] === "�",
  "OSC52: invalid UTF-8 byte becomes U+FFFD");
// Pc selection mapping: browser has one clipboard
for (const pc of ["", "c", "p", "q", "s", "cp", "c0", "0c", "cx", "spq"])
  ok(clip(clipTerm(), `\x1b]52;${pc};${b64("x")}\x07`)[0] === "x",
    `OSC52: Pc ${JSON.stringify(pc)} writes clipboard`);
for (const pc of ["0", "07", "7", "x", "8"])
  ok(clip(clipTerm(), `\x1b]52;${pc};${b64("x")}\x07`).length === 0,
    `OSC52: Pc ${JSON.stringify(pc)} (cut-buffer/unknown only) writes nothing`);
// query: never answered, never writes, clipboard never read
const cq = clipTerm();
ok(clip(cq, "\x1b]52;c;?\x07").length === 0 && takeTermReplies(cq) === "",
  "OSC52: ? query unanswered (BEL)");
ok(clip(cq, "\x1b]52;p;?\x1b\\").length === 0 && takeTermReplies(cq) === "",
  "OSC52: ? query unanswered (ST, primary)");
// ctlseqs: Pd neither base64 nor ? clears; empty Pd clears
for (const pd of ["", "!!!", "aGk*", "aGk-", "YQ=", "Y===", "Y", "aGk=;x", "a Gk="])
  ok(JSON.stringify(clip(clipTerm(), `\x1b]52;c;${pd}\x07`)) === '[""]',
    `OSC52: Pd ${JSON.stringify(pd)} clears selection`);
ok(clip(clipTerm(), "\x1b]52;c\x07").length === 0
  && clip(clipTerm(), "\x1b]52\x07").length === 0,
  "OSC52: missing Pc;Pd form ignored, no clear");
// order + drain
const co = clipTerm();
feedTerm(co, `\x1b]52;c;${b64("one")}\x07\x1b]52;c;\x07\x1b]52;c;${b64("two")}\x07`);
ok(JSON.stringify(takeTermClipboard(co)) === '["one","","two"]'
  && takeTermClipboard(co).length === 0,
  "OSC52: writes queue in order, take drains");
// split at every chunk boundary (incl. inside ST)
const csplitSrc = `\x1b]52;c;${b64("hello")}\x1b\\`;
let csplitOk = true;
for (let cut = 1; cut < csplitSrc.length; cut++) {
  const t = clipTerm();
  feedTerm(t, csplitSrc.slice(0, cut));
  if (takeTermClipboard(t).length) csplitOk = false;
  feedTerm(t, csplitSrc.slice(cut));
  if (JSON.stringify(takeTermClipboard(t)) !== '["hello"]') csplitOk = false;
}
ok(csplitOk, "OSC52: split at every chunk boundary");
// screen / cursor / wrap-pending / style untouched
const ckeep = createTerm(10, 4);
feedTerm(ckeep, "\x1b[31m0123456789");
ok(clip(ckeep, `\x1b]52;c;${b64("copy")}\x07`)[0] === "copy"
  && termText(ckeep) === "0123456789" && ckeep.wrapPending
  && ckeep.row === 0 && ckeep.col === 10,
  "OSC52: screen/cursor/wrap-pending unchanged");
feedTerm(ckeep, "X");
ok(termText(ckeep) === "0123456789\nX" && termLines(ckeep)[1][0].style.fg,
  "OSC52: wrap + SGR style still apply after");
// payload cap: at cap writes, over cap dropped whole
// (not partially written, not a clear)
const ccap = clipTerm();
const atCap = clip(ccap, `\x1b]52;c;${"QUJD".repeat(OSC52_MAX_B64 / 4)}\x07`);
ok(atCap.length === 1 && atCap[0].length === OSC52_MAX_B64 / 4 * 3,
  "OSC52: Pd exactly at cap writes");
ok(clip(ccap, `\x1b]52;c;${"A".repeat(OSC52_MAX_B64 + 4)}\x07`).length === 0,
  "OSC52: Pd over cap dropped whole, no clear");
// over-cap split across chunks: discarded through the
// terminator, payload never prints, following text clean
const cover = clipTerm();
feedTerm(cover, `\x1b]52;c;${"A".repeat(600000)}`);
feedTerm(cover, "A".repeat(600000));
feedTerm(cover, "still payload\x07after");
ok(takeTermClipboard(cover).length === 0 && termText(cover) === "after",
  "OSC52: over-cap split payload discarded, not printed");
const coverSt = clipTerm();
feedTerm(coverSt, `\x1b]52;c;${"A".repeat(OSC52_MAX_B64 + 100)}\x1b`);
feedTerm(coverSt, "\\done");
ok(takeTermClipboard(coverSt).length === 0 && termText(coverSt) === "done",
  "OSC52: over-cap discard ends on split ST");
// queue cap under spam; clear still queues
const cspam = clipTerm();
feedTerm(cspam, `\x1b]52;c;${"QUJD".repeat(OSC52_MAX_B64 / 4)}\x07`.repeat(6)
  + "\x1b]52;c;\x07");
const cspamQ = takeTermClipboard(cspam);
ok(cspamQ.length === 6 && cspamQ[5] === ""
  && cspamQ.reduce((a, s) => a + s.length, 0) <= 4194304,
  "OSC52: queue capped under spam, clear still queues");
// other OSC unaffected; OSC52 sets no title
const cother = clipTerm();
feedTerm(cother, `\x1b]0;My Title\x07\x1b]52;c;${b64("x")}\x07\x1b]10;?\x07`);
ok(cother.title === "My Title" && takeTermClipboard(cother)[0] === "x"
  && takeTermReplies(cother) === `\x1b]10;rgb:e6e6/e6e6/e6e6\x07`,
  "OSC52: title set + OSC10 query still work around it");
// RIS keeps the queued write (component drains after frame)
const cris = clipTerm();
feedTerm(cris, `junk\x1b]52;c;${b64("keep")}\x07\x1bc`);
ok(JSON.stringify(takeTermClipboard(cris)) === '["keep"]'
  && termText(cris) === "", "OSC52: RIS keeps queued clipboard write");
// overlong non-52 string split: payload discarded too
const cbig = clipTerm();
feedTerm(cbig, `\x1b]0;${"A".repeat(70000)}`);
feedTerm(cbig, "TITLE\x07hi");
ok(termText(cbig) === "hi" && cbig.title === "",
  "OSC: overlong split string discarded, payload not printed");
// writeClipboardTexts drain helper
const cwrote = [];
await writeClipboardTexts(["a", "", "b"], {
  writeText: async (s) => { await new Promise((r) => setTimeout(r, s === "a" ? 5 : 0)); cwrote.push(s); },
});
ok(JSON.stringify(cwrote) === '["a","","b"]',
  "clipboard drain: sequential order despite async latency");
const cwrote2 = [];
await writeClipboardTexts(["a", "b", "c"], {
  writeText: (s) => { if (s === "b") return Promise.reject(new Error("denied")); cwrote2.push(s); },
});
ok(JSON.stringify(cwrote2) === '["a","c"]',
  "clipboard drain: rejection swallowed, later writes continue");
const cwrote3 = [];
await writeClipboardTexts(["a", "b"], {
  writeText: (s) => { if (s === "a") throw new Error("sync"); cwrote3.push(s); },
});
ok(JSON.stringify(cwrote3) === '["b"]',
  "clipboard drain: sync throw swallowed");
await writeClipboardTexts(["a"], null);
await writeClipboardTexts(["a"], {});
await writeClipboardTexts([], { writeText: () => { throw new Error("unused"); } });
ok(true, "clipboard drain: missing API / empty queue is a no-op");
// --- Mouse tracking 1000/1002/1003 + SGR 1006 ---
const mouseTerm = (seq) => { const t = createTerm(80, 24); if (seq) feedTerm(t, seq); return t; };
const decrqm = (t, mode) => { feedTerm(t, `\x1b[?${mode}$p`); return takeTermReplies(t); };
const press = (button, x = 5, y = 3, extra = {}) => ({ type: "press", button, x, y, ...extra });
const release = (button, x = 5, y = 3, extra = {}) => ({ type: "release", button, x, y, ...extra });
const motion = (button, x = 6, y = 3, extra = {}) => ({ type: "motion", button, x, y, ...extra });
const wheel = (deltaY, deltaX = 0, extra = {}) => ({ type: "wheel", button: null, x: 5, y: 3, deltaY, deltaX, ...extra });

// defaults: nothing tracked, DECRQM reset (2) not perm-reset (4)
const m0 = mouseTerm();
ok(!mouseTracking(m0) && encodeMouse(m0, press(0)) === null, "mouse: off by default, no report");
for (const mode of [1000, 1002, 1003, 1006])
  ok(decrqm(m0, mode) === `\x1b[?${mode};2$y`, `mouse: DECRQM ?${mode} reset by default`);
// encoding modes 1005/1015/1016: tracked like 1006,
// DECRQM reset (2) by default, set (1) once enabled
for (const mode of [1005, 1015, 1016])
  ok(decrqm(m0, mode) === `\x1b[?${mode};2$y`, `mouse: DECRQM ?${mode} reset by default`);
feedTerm(m0, "\x1b[?1005;1015;1016h");
// encodings are mutually exclusive: in one combined
// DECSET the last parameter (1016) wins, earlier ones
// answer reset
ok(decrqm(m0, 1016) === "\x1b[?1016;1$y"
  && decrqm(m0, 1005) === "\x1b[?1005;2$y"
  && decrqm(m0, 1015) === "\x1b[?1015;2$y",
  "mouse: combined DECSET encodings, last wins DECRQM");

// set/reset single + combined, DECRQM truthful per mode
const m1 = mouseTerm("\x1b[?1000h");
ok(m1.modes.mouse1000 && !m1.modes.mouse1002 && mouseTracking(m1), "mouse: ?1000 set alone");
ok(decrqm(m1, 1000) === "\x1b[?1000;1$y" && decrqm(m1, 1006) === "\x1b[?1006;2$y",
  "mouse: DECRQM set/reset truthful");
feedTerm(m1, "\x1b[?1002;1006h");
ok(m1.modes.mouse1000 && m1.modes.mouse1002 && m1.modes.mouseSgr, "mouse: combined DECSET 1002;1006");
feedTerm(m1, "\x1b[?1000l");
ok(!m1.modes.mouse1000 && m1.modes.mouse1002 && m1.modes.mouseSgr,
  "mouse: resetting one mode leaves the others");
ok(decrqm(m1, 1002) === "\x1b[?1002;1$y", "mouse: DECRQM 1002 still set after 1000 reset");
feedTerm(m1, "\x1b[?1002;1006l");
ok(!mouseTracking(m1) && !m1.modes.mouseSgr, "mouse: combined DECRST clears all listed");
// cross-chunk split at every boundary of the sequence
for (const cut of [1, 3, 5, 8, 11]) {
  const mc = mouseTerm();
  const seq = "\x1b[?1003;1006h";
  feedTerm(mc, seq.slice(0, cut)); feedTerm(mc, seq.slice(cut));
  ok(mc.modes.mouse1003 && mc.modes.mouseSgr, `mouse: DECSET split across chunks at ${cut}`);
}
// 1006 alone: encoding flag set, but no tracking -> no reports
const mSgrOnly = mouseTerm("\x1b[?1006h");
ok(mSgrOnly.modes.mouseSgr && !mouseTracking(mSgrOnly)
  && encodeMouse(mSgrOnly, press(0)) === null
  && encodeMouse(mSgrOnly, wheel(100)) === null,
  "mouse: 1006 alone reports nothing");
// terminal-global: alt enter/exit keeps modes; DECSC does not save
const mAlt = mouseTerm("\x1b[?1002;1006h\x1b[?1049h");
ok(mAlt.alt && mAlt.modes.mouse1002 && mAlt.modes.mouseSgr, "mouse: modes survive alt enter");
feedTerm(mAlt, "\x1b[?1049l");
ok(!mAlt.alt && mAlt.modes.mouse1002, "mouse: modes survive alt exit (global, not per-buffer)");
const mSave = mouseTerm("\x1b[?1003h\x1b7\x1b[?1003l\x1b8");
ok(!mSave.modes.mouse1003, "mouse: DECSC/DECRC does not save/restore mouse modes");
// DECSTR and RIS reset all four
const mSoft = mouseTerm("\x1b[?1000;1002;1003;1006h\x1b[!p");
ok(!mouseTracking(mSoft) && !mSoft.modes.mouseSgr
  && decrqm(mSoft, 1003) === "\x1b[?1003;2$y", "mouse: DECSTR resets tracking + 1006");
const mRis = mouseTerm("\x1b[?1003;1006h\x1bc");
ok(!mouseTracking(mRis) && !mRis.modes.mouseSgr, "mouse: RIS resets tracking + 1006");
// XTSAVE/XTRESTORE round-trip through the same mode path
const mXt = mouseTerm("\x1b[?1002;1006h\x1b[?1002;1006s\x1b[?1002;1006l");
ok(!mXt.modes.mouse1002 && !mXt.modes.mouseSgr, "mouse: cleared after XTSAVE");
feedTerm(mXt, "\x1b[?1002;1006r");
ok(mXt.modes.mouse1002 && mXt.modes.mouseSgr, "mouse: XTRESTORE restores saved modes");

// gating matrix
const g1000 = mouseTerm("\x1b[?1000;1006h");
ok(encodeMouse(g1000, press(0)) !== null && encodeMouse(g1000, release(0)) !== null,
  "mouse gate: 1000 press/release report");
ok(encodeMouse(g1000, motion(0)) === null && encodeMouse(g1000, motion(null)) === null,
  "mouse gate: 1000 motion (drag or free) never reports");
ok(encodeMouse(g1000, wheel(100)) !== null, "mouse gate: 1000 wheel reports");
const g1002 = mouseTerm("\x1b[?1002;1006h");
ok(encodeMouse(g1002, motion(0)) !== null, "mouse gate: 1002 drag motion reports");
ok(encodeMouse(g1002, motion(null)) === null, "mouse gate: 1002 free motion does not report");
const g1003 = mouseTerm("\x1b[?1003;1006h");
ok(encodeMouse(g1003, motion(null)) !== null && encodeMouse(g1003, motion(2)) !== null,
  "mouse gate: 1003 all motion reports");
ok(encodeMouse(g1003, press(3)) === null && encodeMouse(g1003, press(null)) === null
  && encodeMouse(g1003, { type: "bogus", button: 0, x: 1, y: 1 }) === null
  && encodeMouse(g1003, null) === null && encodeMouse(null, press(0)) === null,
  "mouse gate: unknown button/type/event never reports");

// SGR encoding bytes
ok(encodeMouse(g1003, press(0)) === "\x1b[<0;5;3M", "mouse SGR: left press");
ok(encodeMouse(g1003, press(1)) === "\x1b[<1;5;3M"
  && encodeMouse(g1003, press(2)) === "\x1b[<2;5;3M", "mouse SGR: middle/right press codes");
ok(encodeMouse(g1003, release(0)) === "\x1b[<0;5;3m"
  && encodeMouse(g1003, release(2)) === "\x1b[<2;5;3m",
  "mouse SGR: release final m, button code retained");
ok(encodeMouse(g1003, motion(0)) === "\x1b[<32;6;3M"
  && encodeMouse(g1003, motion(2)) === "\x1b[<34;6;3M",
  "mouse SGR: drag motion +32, button retained");
ok(encodeMouse(g1003, motion(null)) === "\x1b[<35;6;3M",
  "mouse SGR: free motion button code 3+32");
ok(encodeMouse(g1003, wheel(-100)) === "\x1b[<64;5;3M"
  && encodeMouse(g1003, wheel(100)) === "\x1b[<65;5;3M",
  "mouse SGR: wheel up 64 / down 65");
ok(encodeMouse(g1003, wheel(0, -100)) === "\x1b[<66;5;3M"
  && encodeMouse(g1003, wheel(0, 100)) === "\x1b[<67;5;3M",
  "mouse SGR: wheel left 66 / right 67");
ok(encodeMouse(g1003, wheel(0, 0)) === null, "mouse: zero wheel delta does not report");
ok(encodeMouse(g1003, press(0, 5, 3, { shift: true })) === "\x1b[<4;5;3M"
  && encodeMouse(g1003, press(0, 5, 3, { meta: true })) === "\x1b[<8;5;3M"
  && encodeMouse(g1003, press(0, 5, 3, { ctrl: true })) === "\x1b[<16;5;3M"
  && encodeMouse(g1003, press(2, 5, 3, { shift: true, meta: true, ctrl: true })) === "\x1b[<30;5;3M",
  "mouse SGR: modifiers shift+4 meta+8 ctrl+16");
ok(encodeMouse(g1003, motion(0, 6, 3, { ctrl: true })) === "\x1b[<48;6;3M"
  && encodeMouse(g1003, wheel(100, 0, { meta: true })) === "\x1b[<73;5;3M",
  "mouse SGR: modifiers add to motion/wheel codes");
ok(encodeMouse(g1003, press(0, 1, 1)) === "\x1b[<0;1;1M"
  && encodeMouse(g1003, press(0, 0, -4)) === "\x1b[<0;1;1M"
  && encodeMouse(g1003, press(0, 500, 300)) === "\x1b[<0;500;300M",
  "mouse SGR: 1-based coords, clamped >=1, no byte cap");

// X10/normal encoding bytes (no 1006): CSI M + 3 bytes, each +32
const x10 = mouseTerm("\x1b[?1003h");
ok(encodeMouse(x10, press(0)) === "\x1b[M\x20\x25\x23", "mouse X10: left press bytes +32");
ok(encodeMouse(x10, press(2)) === "\x1b[M\x22\x25\x23", "mouse X10: right press code 2");
ok(encodeMouse(x10, release(0)) === "\x1b[M\x23\x25\x23"
  && encodeMouse(x10, release(2)) === "\x1b[M\x23\x25\x23",
  "mouse X10: release button code 3 for any button");
ok(encodeMouse(x10, motion(0)) === "\x1b[M\x40\x26\x23"
  && encodeMouse(x10, motion(null)) === "\x1b[M\x43\x26\x23",
  "mouse X10: drag 32 / free 35 motion codes");
ok(encodeMouse(x10, wheel(-1)) === "\x1b[M\x60\x25\x23"
  && encodeMouse(x10, wheel(1)) === "\x1b[M\x61\x25\x23"
  && encodeMouse(x10, wheel(0, -1)) === "\x1b[M\x62\x25\x23"
  && encodeMouse(x10, wheel(0, 1)) === "\x1b[M\x63\x25\x23",
  "mouse X10: wheel 64/65/66/67");
ok(encodeMouse(x10, press(0, 5, 3, { shift: true, ctrl: true })) === "\x1b[M\x34\x25\x23"
  && encodeMouse(x10, release(0, 5, 3, { meta: true })) === "\x1b[M\x2b\x25\x23",
  "mouse X10: modifiers add, incl. on release code 3");
ok(encodeMouse(x10, press(0, 223, 223)) === "\x1b[M\x20\xff\xff"
  && encodeMouse(x10, press(0, 224, 999)) === "\x1b[M\x20\xff\xff"
  && encodeMouse(x10, press(0, 0, 0)) === "\x1b[M\x20\x21\x21",
  "mouse X10: coords clamped 1..223 (byte <=255)");
// switching encoding mid-stream: 1006 off falls back to X10
feedTerm(g1003, "\x1b[?1006l");
ok(encodeMouse(g1003, press(0)) === "\x1b[M\x20\x25\x23",
  "mouse: 1006 reset falls back to X10 encoding");

// motion gate: same cell/button/modifiers deduped, bounded
const gate = createMouseGate();
const gt = mouseTerm("\x1b[?1003;1006h");
ok(gate.report(gt, press(0)) === "\x1b[<0;5;3M", "mouse gate: press reports");
ok(gate.report(gt, motion(0, 5, 3)) === "\x1b[<32;5;3M",
  "mouse gate: first drag motion in press cell reports");
ok(gate.report(gt, motion(0, 5, 3)) === null
  && gate.report(gt, motion(0, 5, 3)) === null,
  "mouse gate: repeat motion same cell/button dropped");
ok(gate.report(gt, motion(0, 6, 3)) === "\x1b[<32;6;3M"
  && gate.report(gt, motion(0, 5, 3)) === "\x1b[<32;5;3M",
  "mouse gate: motion to a new cell reports, back reports again");
ok(gate.report(gt, motion(0, 5, 3, { ctrl: true })) === "\x1b[<48;5;3M",
  "mouse gate: modifier change re-reports same cell");
ok(gate.report(gt, release(0, 5, 3)) === "\x1b[<0;5;3m"
  && gate.report(gt, wheel(100)) === "\x1b[<65;5;3M"
  && gate.report(gt, wheel(100)) === "\x1b[<65;5;3M",
  "mouse gate: release/wheel never deduped");
gate.reset();
ok(gate.report(gt, motion(null, 5, 3)) === "\x1b[<35;5;3M",
  "mouse gate: reset re-arms motion");
const gateOff = createMouseGate();
ok(gateOff.report(mouseTerm(), motion(null)) === null,
  "mouse gate: tracking off reports nothing");


// --- Mouse encodings 1005 UTF-8 / 1015 urxvt / 1016 SGR-pixel ---
// Mode flags: one mutually exclusive slot with 1006
// (last DECSET wins), terminal-global,
// DECSC does not save, DECSTR/RIS reset, XTSAVE/XTRESTORE
// round-trip; an encoding alone (no tracking) reports
// nothing, exactly like 1006 alone.
const e1005 = mouseTerm("\x1b[?1005h");
ok(e1005.modes.mouseUtf8 && !e1005.modes.mouseUrxvt && !e1005.modes.mouseSgrPixel
  && decrqm(e1005, 1005) === "\x1b[?1005;1$y", "mouse enc: ?1005 set alone");
const eComb = mouseTerm("\x1b[?1015;1016h");
ok(!eComb.modes.mouseUrxvt && eComb.modes.mouseSgrPixel && !eComb.modes.mouseUtf8,
  "mouse enc: combined DECSET 1015;1016 last wins");
feedTerm(eComb, "\x1b[?1005h\x1b[?1015l");
ok(eComb.modes.mouseUtf8 && !eComb.modes.mouseUrxvt && !eComb.modes.mouseSgrPixel,
  "mouse enc: setting 1005 supersedes 1016, resetting non-current 1015 no-op");
for (const cut of [1, 3, 5, 8, 11]) {
  const ec = mouseTerm();
  const seq = "\x1b[?1003;1016h";
  feedTerm(ec, seq.slice(0, cut)); feedTerm(ec, seq.slice(cut));
  ok(ec.modes.mouse1003 && ec.modes.mouseSgrPixel,
    `mouse enc: DECSET split across chunks at ${cut}`);
}
for (const mode of [1005, 1015, 1016]) {
  const only = mouseTerm(`\x1b[?${mode}h`);
  ok(!mouseTracking(only) && encodeMouse(only, press(0, 5, 3, { px: 37, py: 41 })) === null
    && encodeMouse(only, wheel(100, 0, { px: 37, py: 41 })) === null,
    `mouse enc: ?${mode} alone reports nothing`);
}
const eAlt = mouseTerm("\x1b[?1005;1015;1016;1049h");
ok(eAlt.alt && !eAlt.modes.mouseUtf8 && !eAlt.modes.mouseUrxvt && eAlt.modes.mouseSgrPixel,
  "mouse enc: encoding survives alt enter");
feedTerm(eAlt, "\x1b[?1049l");
ok(!eAlt.alt && eAlt.modes.mouseSgrPixel,
  "mouse enc: encoding survives alt exit (global, not per-buffer)");
const eSave = mouseTerm("\x1b[?1005;1016h\x1b7\x1b[?1005;1016l\x1b8");
ok(!eSave.modes.mouseUtf8 && !eSave.modes.mouseSgrPixel,
  "mouse enc: DECSC/DECRC does not save/restore encodings");
const eSoft = mouseTerm("\x1b[?1003;1005;1015;1016h\x1b[!p");
ok(!eSoft.modes.mouseUtf8 && !eSoft.modes.mouseUrxvt && !eSoft.modes.mouseSgrPixel
  && decrqm(eSoft, 1016) === "\x1b[?1016;2$y", "mouse enc: DECSTR resets all encodings");
const eRis = mouseTerm("\x1b[?1003;1005;1015;1016h\x1bc");
ok(!eRis.modes.mouseUtf8 && !eRis.modes.mouseUrxvt && !eRis.modes.mouseSgrPixel,
  "mouse enc: RIS resets all encodings");
const eXt = mouseTerm("\x1b[?1005;1016h\x1b[?1005;1016s\x1b[?1005;1016l");
ok(!eXt.modes.mouseUtf8 && !eXt.modes.mouseSgrPixel, "mouse enc: cleared after XTSAVE");
feedTerm(eXt, "\x1b[?1005;1016r");
// saved state was 1016 current (1005 superseded before
// the save); restore replays in parameter order, so
// 1016 ends current again
ok(!eXt.modes.mouseUtf8 && eXt.modes.mouseSgrPixel,
  "mouse enc: XTRESTORE restores saved encoding");
const eXtOff = mouseTerm("\x1b[?1015s\x1b[?1015h\x1b[?1015r");
ok(!eXtOff.modes.mouseUrxvt, "mouse enc: XTRESTORE of saved reset clears encoding");

// 1005 UTF-8: CSI M + Cb/Cx/Cy each +32 as a UTF-8
// codepoint (ctlseqs: max position 2015, below 95 the
// bytes are identical to X10, Cb UTF-8 encoded too);
// release button code 3 like X10.
const u8 = mouseTerm("\x1b[?1003;1005h");
ok(encodeMouse(u8, press(0)) === "\x1b[M\x20\x25\x23",
  "mouse 1005: small coords identical to X10 bytes");
ok(encodeMouse(u8, press(2)) === "\x1b[M\x22\x25\x23"
  && encodeMouse(u8, release(0)) === "\x1b[M\x23\x25\x23"
  && encodeMouse(u8, release(2)) === "\x1b[M\x23\x25\x23",
  "mouse 1005: right press code 2, release code 3 for any button");
ok(encodeMouse(u8, motion(0)) === "\x1b[M\x40\x26\x23"
  && encodeMouse(u8, motion(null)) === "\x1b[M\x43\x26\x23",
  "mouse 1005: drag 32 / free 35 motion codes");
ok(encodeMouse(u8, wheel(-1)) === "\x1b[M\x60\x25\x23"
  && encodeMouse(u8, wheel(1)) === "\x1b[M\x61\x25\x23"
  && encodeMouse(u8, wheel(0, -1)) === "\x1b[M\x62\x25\x23"
  && encodeMouse(u8, wheel(0, 1)) === "\x1b[M\x63\x25\x23",
  "mouse 1005: wheel 64/65/66/67");
ok(encodeMouse(u8, press(0, 5, 3, { shift: true, ctrl: true })) === "\x1b[M\x34\x25\x23"
  && encodeMouse(u8, release(0, 5, 3, { meta: true })) === "\x1b[M\x2b\x25\x23",
  "mouse 1005: modifiers add, incl. on release code 3");
ok(encodeMouse(u8, press(0, 94, 94)) === "\x1b[M\x20\x7e\x7e"
  && encodeMouse(u8, press(0, 95, 95)) === "\x1b[M\x20\x7f\x7f"
  && encodeMouse(u8, press(0, 96, 96)) === "\x1b[M\x20\u0080\u0080",
  "mouse 1005: 94/95 single byte, 96 crosses to two-byte UTF-8");
ok(encodeMouse(u8, press(0, 200, 3)) === "\x1b[M\x20\u00e8\x23"
  && encodeMouse(u8, press(0, 2015, 2015)) === "\x1b[M\x20\u07ff\u07ff",
  "mouse 1005: coords past 223 encode, 2015 is the max (2047)");
ok(encodeMouse(u8, press(0, 2016, 99999)) === "\x1b[M\x20\u07ff\u07ff"
  && encodeMouse(u8, press(0, 0, 0)) === "\x1b[M\x20\x21\x21",
  "mouse 1005: coords clamped 1..2015");
ok(new TextEncoder().encode(encodeMouse(u8, press(0, 200, 3))).length === 7
  && new TextEncoder().encode(encodeMouse(u8, press(0, 2015, 2015))).length === 8,
  "mouse 1005: wire bytes are UTF-8 (2-byte coords)");
const u8g = mouseTerm("\x1b[?1000;1005h");
ok(encodeMouse(u8g, press(0)) !== null && encodeMouse(u8g, motion(0)) === null,
  "mouse 1005: tracking gate still applies (1000 no motion)");

// 1015 urxvt: CSI Cb;Cx;Cy M decimal, Cb keeps the X10
// +32 (release code 3+32=35), final always M, decimal
// coords uncapped.
const urx = mouseTerm("\x1b[?1003;1015h");
ok(encodeMouse(urx, press(0)) === "\x1b[32;5;3M"
  && encodeMouse(urx, press(1)) === "\x1b[33;5;3M"
  && encodeMouse(urx, press(2)) === "\x1b[34;5;3M",
  "mouse 1015: press Cb = button+32 decimal");
ok(encodeMouse(urx, release(0)) === "\x1b[35;5;3M"
  && encodeMouse(urx, release(2)) === "\x1b[35;5;3M",
  "mouse 1015: release Cb 35, final M (no m form)");
ok(encodeMouse(urx, motion(0)) === "\x1b[64;6;3M"
  && encodeMouse(urx, motion(null)) === "\x1b[67;6;3M",
  "mouse 1015: drag 32+32 / free 35+32 motion codes");
ok(encodeMouse(urx, wheel(-1)) === "\x1b[96;5;3M"
  && encodeMouse(urx, wheel(1)) === "\x1b[97;5;3M"
  && encodeMouse(urx, wheel(0, -1)) === "\x1b[98;5;3M"
  && encodeMouse(urx, wheel(0, 1)) === "\x1b[99;5;3M",
  "mouse 1015: wheel 64..67 +32");
ok(encodeMouse(urx, press(0, 5, 3, { shift: true, ctrl: true })) === "\x1b[52;5;3M"
  && encodeMouse(urx, release(0, 5, 3, { meta: true })) === "\x1b[43;5;3M",
  "mouse 1015: modifiers add to Cb+32, incl. release");
ok(encodeMouse(urx, press(0, 500, 300)) === "\x1b[32;500;300M"
  && encodeMouse(urx, press(0, 0, -4)) === "\x1b[32;1;1M",
  "mouse 1015: decimal coords uncapped, clamped >=1");
const urxg = mouseTerm("\x1b[?1002;1015h");
ok(encodeMouse(urxg, motion(0)) !== null && encodeMouse(urxg, motion(null)) === null,
  "mouse 1015: tracking gate still applies (1002 no free motion)");

// 1016 SGR-pixel: same shape as 1006 (CSI < Cb;Px;Py
// M/m, Cb without +32, release m retains the button)
// but Px/Py are 1-based pixels from the grid origin.
const pix = mouseTerm("\x1b[?1003;1016h");
const ppress = (b, px = 37, py = 41, extra = {}) => press(b, 5, 3, { px, py, ...extra });
ok(encodeMouse(pix, ppress(0)) === "\x1b[<0;37;41M"
  && encodeMouse(pix, ppress(2)) === "\x1b[<2;37;41M",
  "mouse 1016: press reports pixel coords, not cells");
ok(encodeMouse(pix, release(0, 5, 3, { px: 37, py: 41 })) === "\x1b[<0;37;41m"
  && encodeMouse(pix, release(2, 5, 3, { px: 37, py: 41 })) === "\x1b[<2;37;41m",
  "mouse 1016: release final m, button code retained");
ok(encodeMouse(pix, motion(0, 6, 3, { px: 44, py: 41 })) === "\x1b[<32;44;41M"
  && encodeMouse(pix, motion(null, 6, 3, { px: 44, py: 41 })) === "\x1b[<35;44;41M",
  "mouse 1016: drag/free motion codes with pixels");
ok(encodeMouse(pix, wheel(-1, 0, { px: 37, py: 41 })) === "\x1b[<64;37;41M"
  && encodeMouse(pix, wheel(1, 0, { px: 37, py: 41 })) === "\x1b[<65;37;41M"
  && encodeMouse(pix, wheel(0, -1, { px: 37, py: 41 })) === "\x1b[<66;37;41M"
  && encodeMouse(pix, wheel(0, 1, { px: 37, py: 41 })) === "\x1b[<67;37;41M",
  "mouse 1016: wheel 64/65/66/67 with pixels");
ok(encodeMouse(pix, ppress(0, 37, 41, { shift: true })) === "\x1b[<4;37;41M"
  && encodeMouse(pix, ppress(2, 37, 41, { shift: true, meta: true, ctrl: true }))
    === "\x1b[<30;37;41M",
  "mouse 1016: modifiers shift+4 meta+8 ctrl+16");
ok(encodeMouse(pix, ppress(0, 1, 1)) === "\x1b[<0;1;1M"
  && encodeMouse(pix, ppress(0, 0, -5)) === "\x1b[<0;1;1M"
  && encodeMouse(pix, ppress(0, 10000, 8000)) === "\x1b[<0;10000;8000M",
  "mouse 1016: 1-based pixel origin, clamped >=1, no cap");
const pixCell = mouseTerm("\x1b[?1003;1016h");
setTermCellSize(pixCell, 8, 20);
ok(encodeMouse(pixCell, press(0)) === "\x1b[<0;33;41M",
  "mouse 1016: missing px falls back to cell origin pixel");
ok(encodeMouse(pix, press(0)) === "\x1b[<0;5;3M",
  "mouse 1016: no px and no cell size falls back to cell coords");
const pixg = mouseTerm("\x1b[?1000;1016h");
ok(encodeMouse(pixg, ppress(0)) !== null
  && encodeMouse(pixg, motion(0, 6, 3, { px: 44, py: 41 })) === null,
  "mouse 1016: tracking gate still applies (1000 no motion)");

// Mutual exclusion (ctlseqs: the protocol encodings
// are mutually exclusive; xterm keeps one encoding
// slot): the last DECSET wins in either order, DECRQM
// answers only the current encoding set, resetting the
// current encoding falls back to X10/normal with no
// revival of an earlier encoding, and resetting a
// non-current encoding changes nothing.
const pri = mouseTerm("\x1b[?1003;1005;1006;1015;1016h");
ok(encodeMouse(pri, ppress(0)) === "\x1b[<0;37;41M",
  "mouse enc excl: combined set, last (1016) wins pixels");
feedTerm(pri, "\x1b[?1016l");
ok(encodeMouse(pri, press(0)) === "\x1b[M\x20\x25\x23",
  "mouse enc excl: resetting current -> X10, no revival");
const priRev = mouseTerm("\x1b[?1003;1016h\x1b[?1006h\x1b[?1015h\x1b[?1005h");
ok(encodeMouse(priRev, press(0, 200, 3)) === "\x1b[M\x20\u00e8\x23"
  && decrqm(priRev, 1005) === "\x1b[?1005;1$y"
  && decrqm(priRev, 1016) === "\x1b[?1016;2$y"
  && decrqm(priRev, 1006) === "\x1b[?1006;2$y"
  && decrqm(priRev, 1015) === "\x1b[?1015;2$y",
  "mouse enc excl: reverse set order, 1005 wins, DECRQM truthful");
feedTerm(priRev, "\x1b[?1016l\x1b[?1006l");
ok(encodeMouse(priRev, press(0, 200, 3)) === "\x1b[M\x20\u00e8\x23",
  "mouse enc excl: resetting non-current encodings is a no-op");
const priMid = mouseTerm("\x1b[?1003;1005;1015h");
ok(encodeMouse(priMid, press(0)) === "\x1b[32;5;3M",
  "mouse enc excl: 1015 set after 1005 wins");
feedTerm(priMid, "\x1b[?1006h");
ok(encodeMouse(priMid, press(0)) === "\x1b[<0;5;3M",
  "mouse enc excl: 1006 set after 1015 wins (SGR unchanged)");
feedTerm(priMid, "\x1b[?1016h\x1b[?1006h");
ok(encodeMouse(priMid, ppress(0)) === "\x1b[<0;5;3M",
  "mouse enc excl: 1006 set after 1016 wins cells, not pixels");
feedTerm(priMid, "\x1b[?1006l");
ok(encodeMouse(priMid, press(0)) === "\x1b[M\x20\x25\x23",
  "mouse enc excl: close current after supersede -> X10");
// wheel/release follow the current encoding after a
// switch, incl. release code differences (1015 final M
// code 35 vs 1006 final m retaining the button)
const exclEv = mouseTerm("\x1b[?1003;1006h\x1b[?1015h");
ok(encodeMouse(exclEv, release(2)) === "\x1b[35;5;3M"
  && encodeMouse(exclEv, wheel(-1)) === "\x1b[96;5;3M",
  "mouse enc excl: release/wheel in superseding 1015 form");
feedTerm(exclEv, "\x1b[?1006h");
ok(encodeMouse(exclEv, release(2)) === "\x1b[<2;5;3m"
  && encodeMouse(exclEv, wheel(-1)) === "\x1b[<64;5;3M",
  "mouse enc excl: release/wheel back in 1006 form after re-set");
// XTSAVE taken while 1015 current, then 1006 set;
// XTRESTORE of 1015 alone brings 1015 back and clears
// 1006 (restore goes through the same exclusive path)
const exclXt = mouseTerm("\x1b[?1003;1015h\x1b[?1015s\x1b[?1006h");
ok(encodeMouse(exclXt, press(0)) === "\x1b[<0;5;3M",
  "mouse enc excl: 1006 current before XTRESTORE");
feedTerm(exclXt, "\x1b[?1015r");
ok(encodeMouse(exclXt, press(0)) === "\x1b[32;5;3M"
  && decrqm(exclXt, 1006) === "\x1b[?1006;2$y",
  "mouse enc excl: XTRESTORE 1015 clears 1006");
// combined DECRST naming current + non-current, and a
// combined set-then-reset in one sequence each way
const exclComb = mouseTerm("\x1b[?1003;1016h\x1b[?1005;1016l");
ok(encodeMouse(exclComb, press(0)) === "\x1b[M\x20\x25\x23",
  "mouse enc excl: combined reset incl. current -> X10");
feedTerm(exclComb, "\x1b[?1015;1005h\x1b[?1005;1015l");
ok(encodeMouse(exclComb, press(0)) === "\x1b[M\x20\x25\x23"
  && decrqm(exclComb, 1015) === "\x1b[?1015;2$y",
  "mouse enc excl: set pair then reset pair -> X10");

// Motion gate dedup follows the encoding: cell encodings
// dedupe per cell, 1016 dedupes per pixel (same cell,
// new pixel still reports; identical pixel dropped), so
// pointermove cannot flood the PTY in any encoding.
const gatePix = createMouseGate();
const gp = mouseTerm("\x1b[?1003;1016h");
ok(gatePix.report(gp, motion(0, 5, 3, { px: 37, py: 41 })) === "\x1b[<32;37;41M",
  "mouse gate 1016: first motion reports");
ok(gatePix.report(gp, motion(0, 5, 3, { px: 37, py: 41 })) === null,
  "mouse gate 1016: repeat motion same pixel dropped");
ok(gatePix.report(gp, motion(0, 5, 3, { px: 38, py: 41 })) === "\x1b[<32;38;41M"
  && gatePix.report(gp, motion(0, 5, 3, { px: 37, py: 41 })) === "\x1b[<32;37;41M",
  "mouse gate 1016: new pixel in same cell reports, back reports");
ok(gatePix.report(gp, release(0, 5, 3, { px: 37, py: 41 })) === "\x1b[<0;37;41m"
  && gatePix.report(gp, wheel(100, 0, { px: 37, py: 41 })) === "\x1b[<65;37;41M"
  && gatePix.report(gp, wheel(100, 0, { px: 37, py: 41 })) === "\x1b[<65;37;41M",
  "mouse gate 1016: release/wheel never deduped");
const gateCell = createMouseGate();
ok(gateCell.report(urx, motion(0, 6, 3)) === "\x1b[64;6;3M"
  && gateCell.report(urx, motion(0, 6, 3)) === null
  && gateCell.report(u8, motion(0, 6, 3)) === "\x1b[M\x40\x26\x23"
  && gateCell.report(u8, motion(0, 6, 3)) === null,
  "mouse gate 1015/1005: repeat motion same cell dropped");

// --- Alternate scroll 1007 ---
const altTerm = (seq) => mouseTerm(seq);
const aWheel = (deltaY, extra = {}) => ({ deltaY, deltaMode: 0, linePx: 20, ...extra });

// defaults: off (xterm alternateScroll resource default),
// DECRQM reset (2), no longer permanently reset (4)
const a0 = altTerm();
ok(!a0.modes.alternateScroll && !alternateScrollActive(a0),
  "altscroll: off by default, inactive on main buffer");
ok(decrqm(a0, 1007) === "\x1b[?1007;2$y",
  "altscroll: DECRQM ?1007 reset by default (not 4)");
// set/reset single + combined, DECRQM truthful; the
// encoding modes beside it answer 1/2 as well
const a1 = altTerm("\x1b[?1007h");
ok(a1.modes.alternateScroll && decrqm(a1, 1007) === "\x1b[?1007;1$y",
  "altscroll: ?1007 set alone, DECRQM 1");
feedTerm(a1, "\x1b[?1005;1015;1016h");
ok(decrqm(a1, 1016) === "\x1b[?1016;1$y"
  && decrqm(a1, 1005) === "\x1b[?1005;2$y"
  && decrqm(a1, 1015) === "\x1b[?1015;2$y"
  && a1.modes.alternateScroll,
  "altscroll: encodings beside ?1007, last wins DECRQM");
feedTerm(a1, "\x1b[?1006h\x1b[?1007l");
ok(!a1.modes.alternateScroll && a1.modes.mouseSgr
  && decrqm(a1, 1007) === "\x1b[?1007;2$y",
  "altscroll: resetting ?1007 leaves ?1006, DECRQM 2");
feedTerm(a1, "\x1b[?1007;1006h\x1b[?1007;1006l");
ok(!a1.modes.alternateScroll && !a1.modes.mouseSgr,
  "altscroll: combined DECSET/DECRST with ?1006");
// cross-chunk split at every boundary of the sequence
for (const cut of [1, 3, 5, 8, 11]) {
  const ac = altTerm();
  const seq = "\x1b[?1007;1049h";
  feedTerm(ac, seq.slice(0, cut)); feedTerm(ac, seq.slice(cut));
  ok(ac.modes.alternateScroll && ac.alt,
    `altscroll: DECSET split across chunks at ${cut}`);
}
// terminal-global like the mouse modes: alt enter/exit
// keeps it (only its effect is alt-only), DECSC does
// not save it, DECSTR/RIS reset it, XTSAVE/XTRESTORE
// round-trips through the same mode path
const aAlt = altTerm("\x1b[?1007h\x1b[?1049h");
ok(aAlt.alt && aAlt.modes.alternateScroll && alternateScrollActive(aAlt),
  "altscroll: survives alt enter and is active there");
feedTerm(aAlt, "\x1b[?1049l");
ok(!aAlt.alt && aAlt.modes.alternateScroll && !alternateScrollActive(aAlt),
  "altscroll: survives alt exit, inactive on main buffer");
feedTerm(aAlt, "\x1b[?47h");
ok(aAlt.alt && alternateScrollActive(aAlt),
  "altscroll: active again on alt re-enter (47)");
const aSave = altTerm("\x1b[?1007h\x1b7\x1b[?1007l\x1b8");
ok(!aSave.modes.alternateScroll,
  "altscroll: DECSC/DECRC does not save/restore ?1007");
const aSoft = altTerm("\x1b[?1007;1049h\x1b[!p");
ok(!aSoft.modes.alternateScroll && decrqm(aSoft, 1007) === "\x1b[?1007;2$y",
  "altscroll: DECSTR resets ?1007");
const aRis = altTerm("\x1b[?1007;1049h\x1bc");
ok(!aRis.modes.alternateScroll && !aRis.alt,
  "altscroll: RIS resets ?1007");
const aXt = altTerm("\x1b[?1007h\x1b[?1007s\x1b[?1007l");
ok(!aXt.modes.alternateScroll, "altscroll: cleared after XTSAVE");
feedTerm(aXt, "\x1b[?1007r");
ok(aXt.modes.alternateScroll, "altscroll: XTRESTORE restores ?1007");
// setting ?1007 touches neither screen nor cursor
const aScr = altTerm("hi\x1b[?1007h");
ok(termText(aScr) === "hi" && aScr.row === 0 && aScr.col === 2,
  "altscroll: DECSET ?1007 leaves screen/cursor untouched");
// per-term isolation
const aIso = altTerm("\x1b[?1007;1049h");
ok(alternateScrollActive(aIso) && !alternateScrollActive(altTerm("\x1b[?1049h")),
  "altscroll: per-term isolation, alt without ?1007 inactive");

// priority: any mouse tracking mode owns the wheel;
// ?1006 encoding alone does not take it
for (const mode of [1000, 1002, 1003]) {
  const ap = altTerm(`\x1b[?1007;${mode};1006;1049h`);
  ok(!alternateScrollActive(ap)
    && createAlternateScrollGate().report(ap, aWheel(100)) === null
    && encodeMouse(ap, wheel(100)) === "\x1b[<65;5;3M",
    `altscroll: tracking ?${mode} takes precedence over ?1007`);
}
const aSgr = altTerm("\x1b[?1007;1006;1049h");
ok(alternateScrollActive(aSgr),
  "altscroll: ?1006 alone does not block alternate scroll");
feedTerm(aSgr, "\x1b[?1000h");
ok(!alternateScrollActive(aSgr), "altscroll: tracking on blocks it");
feedTerm(aSgr, "\x1b[?1000l");
ok(alternateScrollActive(aSgr), "altscroll: tracking off restores it");
// encoding modes alone (1005/1015/1016, like 1006) never
// take the wheel from alternate scroll; with tracking on,
// the wheel is a mouse report in the active encoding
for (const mode of [1005, 1015, 1016]) {
  const ae = altTerm(`\x1b[?1007;${mode};1049h`);
  ok(alternateScrollActive(ae),
    `altscroll: ?${mode} encoding alone does not block alternate scroll`);
}
const aPix = altTerm("\x1b[?1007;1000;1016;1049h");
ok(!alternateScrollActive(aPix)
  && createAlternateScrollGate().report(aPix, aWheel(100)) === null
  && encodeMouse(aPix, wheel(100, 0, { px: 37, py: 41 })) === "\x1b[<65;37;41M",
  "altscroll: tracking + 1016 wheel is a pixel mouse report, not cursor keys");

// wheel -> cursor keys: pixel delta / linePx whole lines,
// up is cursor-up, down is cursor-down, DECCKM picks
// SS3 exactly like a real arrow key (keyToPty)
const aGate = createAlternateScrollGate();
const aConv = altTerm("\x1b[?1007;1049h");
ok(aGate.report(aConv, aWheel(-100)) === "\x1b[A".repeat(5),
  "altscroll: wheel up 100px/20px = 5x cursor-up CSI A");
ok(aGate.report(aConv, aWheel(60)) === "\x1b[B".repeat(3),
  "altscroll: wheel down 60px/20px = 3x cursor-down CSI B");
feedTerm(aConv, "\x1b[?1h"); // DECCKM application cursor keys
ok(aGate.report(aConv, aWheel(-20)) === "\x1bOA"
  && aGate.report(aConv, aWheel(40)) === "\x1bOB".repeat(2),
  "altscroll: DECCKM on sends SS3 A/B");
ok(aGate.report(aConv, aWheel(-20))
  === keyToPty({ key: "ArrowUp" }, aConv),
  "altscroll: synthesized key matches real ArrowUp under DECCKM");
feedTerm(aConv, "\x1b[?1l");
ok(aGate.report(aConv, aWheel(-20)) === "\x1b[A",
  "altscroll: DECCKM off returns to CSI A");
// sub-line accumulation: fractions carry, never round away
const aAcc = createAlternateScrollGate();
ok(aAcc.report(aConv, aWheel(10)) === null
  && aAcc.report(aConv, aWheel(10)) === "\x1b[B",
  "altscroll: two half-line deltas accumulate to one key");
ok(aAcc.report(aConv, aWheel(30)) === "\x1b[B"
  && aAcc.report(aConv, aWheel(10)) === "\x1b[B",
  "altscroll: remainder after whole lines carries forward");
ok(aAcc.report(aConv, aWheel(15)) === null
  && aAcc.report(aConv, aWheel(-20)) === null
  && aAcc.report(aConv, aWheel(-20)) === "\x1b[A",
  "altscroll: direction reversal cancels remainder first");
// deltaMode: 1 = lines (fractions accumulate), 2 = pages
// of screenRows lines; unusable linePx falls back to 16
const aMode = createAlternateScrollGate();
ok(aMode.report(aConv, { deltaY: 3, deltaMode: 1, linePx: 20 })
  === "\x1b[B".repeat(3), "altscroll: deltaMode 1 is lines");
ok(aMode.report(aConv, { deltaY: 0.5, deltaMode: 1, linePx: 20 }) === null
  && aMode.report(aConv, { deltaY: 0.5, deltaMode: 1, linePx: 20 }) === "\x1b[B",
  "altscroll: fractional line deltas accumulate");
ok(aMode.report(aConv, { deltaY: -1, deltaMode: 2, linePx: 20 })
  === "\x1b[A".repeat(24),
  "altscroll: deltaMode 2 is a page of screenRows lines");
ok(createAlternateScrollGate().report(aConv, { deltaY: -32 })
  === "\x1b[A".repeat(2),
  "altscroll: missing linePx falls back to 16px lines");
// bounded: one event emits at most 100 keys, excess dropped
const aCap = createAlternateScrollGate();
ok(aCap.report(aConv, aWheel(100000)) === "\x1b[B".repeat(100)
  && aCap.report(aConv, aWheel(10)) === null,
  "altscroll: huge delta capped at 100 keys, no backlog");
// no conversion: horizontal/zero/invalid deltas, no term
ok(aGate.report(aConv, aWheel(0)) === null
  && aGate.report(aConv, { deltaY: NaN, linePx: 20 }) === null
  && aGate.report(aConv, null) === null
  && aGate.report(null, aWheel(100)) === null
  && !alternateScrollActive(null),
  "altscroll: zero/invalid delta and no term never convert");
// inactive arrival clears the remainder: alt exit,
// tracking takeover, term switch and reset() alike
const aClr = createAlternateScrollGate();
ok(aClr.report(aConv, aWheel(10)) === null, "altscroll: half line held");
feedTerm(aConv, "\x1b[?1049l");
ok(aClr.report(aConv, aWheel(100)) === null,
  "altscroll: main buffer wheel never converts");
feedTerm(aConv, "\x1b[?1049h");
ok(aClr.report(aConv, aWheel(10)) === null
  && aClr.report(aConv, aWheel(10)) === "\x1b[B",
  "altscroll: stale remainder cleared by inactive wheel");
feedTerm(aConv, "\x1b[?1000h");
ok(aClr.report(aConv, aWheel(10)) === null, "altscroll: tracking wheel held off");
feedTerm(aConv, "\x1b[?1000l");
ok(aClr.report(aConv, aWheel(10)) === null,
  "altscroll: remainder cleared while tracking owned the wheel");
const aOther = altTerm("\x1b[?1007;1049h");
ok(aClr.report(aOther, aWheel(10)) === null
  && aClr.report(aOther, aWheel(10)) === "\x1b[B",
  "altscroll: term switch clears remainder");
aClr.reset();
ok(aClr.report(aOther, aWheel(10)) === null,
  "altscroll: reset() clears remainder");


// --- Kitty keyboard protocol ---
// State: push/pop/set/query, per-screen stacks, bounds.
const kq = (t) => ask(t, "\x1b[?u");
const kt = createTerm(20, 5);
ok(kq(kt) === "\x1b[?0u" && kittyFlags(kt) === 0, "kitty: query on empty stack replies 0");
feedTerm(kt, "\x1b[>1u");
ok(kq(kt) === "\x1b[?1u", "kitty: push 1 then query");
feedTerm(kt, "\x1b[>3u\x1b[<u");
ok(kq(kt) === "\x1b[?1u", "kitty: pop defaults to 1, restores previous");
feedTerm(kt, "\x1b[>5u\x1b[>9u\x1b[<2u");
ok(kq(kt) === "\x1b[?1u", "kitty: pop 2");
feedTerm(kt, "\x1b[<99u");
ok(kq(kt) === "\x1b[?0u", "kitty: pop past empty leaves flags 0");
feedTerm(kt, "\x1b[>u");
ok(kq(kt) === "\x1b[?0u" && kt.kitty.main.length === 1, "kitty: push with omitted flags pushes 0");
feedTerm(kt, "\x1b[<0u");
ok(kt.kitty.main.length === 1, "kitty: explicit pop 0 pops none");
feedTerm(kt, "\x1b[=31u");
ok(kq(kt) === "\x1b[?31u", "kitty: set mode 1 (default) replaces top");
feedTerm(kt, "\x1b[=0;1u\x1b[=5;2u");
ok(kq(kt) === "\x1b[?5u", "kitty: set mode 2 sets bits");
feedTerm(kt, "\x1b[=1;3u");
ok(kq(kt) === "\x1b[?4u", "kitty: set mode 3 clears bits");
feedTerm(kt, "\x1b[=127u");
ok(kq(kt) === "\x1b[?63u", "kitty: unknown bits masked on set (64+ not claimed, 32 serials claimed)");
feedTerm(kt, "\x1b[<u\x1b[>127u");
ok(kq(kt) === "\x1b[?63u", "kitty: unknown bits masked on push");
const kEmpty = createTerm(20, 5);
feedTerm(kEmpty, "\x1b[=1;3u");
ok(kEmpty.kitty.main.length === 0 && kq(kEmpty) === "\x1b[?0u", "kitty: set mode 3 on empty stack is a no-op");
feedTerm(kEmpty, "\x1b[=2;2u");
ok(kq(kEmpty) === "\x1b[?2u" && kEmpty.kitty.main.length === 1, "kitty: set mode 2 on empty stack creates entry");
const kBound = createTerm(20, 5);
for (let i = 1; i <= KITTY_MAX_STACK + 4; i++) feedTerm(kBound, `\x1b[>${i & 31}u`);
ok(kBound.kitty.main.length === KITTY_MAX_STACK && kittyFlags(kBound) === ((KITTY_MAX_STACK + 4) & 31)
  && kBound.kitty.main[0] === 5,
  "kitty: stack capped at 16, push onto full evicts oldest");
feedTerm(kBound, "\x1b[<16u");
ok(kq(kBound) === "\x1b[?0u", "kitty: evicted entries are gone");
// main/alt independent stacks
const kAlt = createTerm(20, 5);
feedTerm(kAlt, "\x1b[>1u\x1b[?1049h");
ok(kq(kAlt) === "\x1b[?0u", "kitty: alt screen starts with its own empty stack");
feedTerm(kAlt, "\x1b[>3u\x1b[?1049l");
ok(kq(kAlt) === "\x1b[?1u", "kitty: leaving alt restores main flags");
feedTerm(kAlt, "\x1b[?1049h");
ok(kq(kAlt) === "\x1b[?3u", "kitty: alt stack survives leave/re-enter (program must pop)");
feedTerm(kAlt, "\x1b[?1047l\x1b[?47h");
ok(kq(kAlt) === "\x1b[?3u", "kitty: 47/1047 switches share the alt stack");
feedTerm(kAlt, "\x1bc");
ok(kq(kAlt) === "\x1b[?0u" && kAlt.kitty.main.length === 0 && kAlt.kitty.alt.length === 0,
  "kitty: RIS clears both stacks");
const kDecstr = createTerm(20, 5);
feedTerm(kDecstr, "\x1b[>1u\x1b[?1049h\x1b[>3u\x1b[!p");
ok(kq(kDecstr) === "\x1b[?3u", "kitty: DECSTR preserves flags (ghostty semantics)");
feedTerm(kDecstr, "\x1b[?1049l");
ok(kq(kDecstr) === "\x1b[?1u", "kitty: DECSTR preserves main stack too");
// per-tab isolation through the tabs state machine
const kTabs = createTermTabs();
const kTabA = addTermTab(kTabs, { cols: 20, rows: 5 });
const kTabB = addTermTab(kTabs, { cols: 20, rows: 5 });
feedTab(kTabs, kTabA.key, "\x1b[>1u");
ok(kittyFlags(kTabA.term) === 1 && kittyFlags(kTabB.term) === 0, "kitty: flag stacks isolated per tab");
// chunk splits at every byte boundary
const kSplitSeq = "\x1b[>5u\x1b[?u\x1b[=3;2u\x1b[?u\x1b[<u\x1b[?u";
let kSplitOk = true;
for (let i = 0; i <= kSplitSeq.length; i++) {
  const t = createTerm(20, 5);
  feedTerm(t, kSplitSeq.slice(0, i));
  feedTerm(t, kSplitSeq.slice(i));
  if (takeTermReplies(t) !== "\x1b[?5u\x1b[?7u\x1b[?0u") kSplitOk = false;
}
ok(kSplitOk, "kitty: sequences split at any chunk boundary apply whole");
// malformed forms: no crash, no apply, no reply
const kBad = createTerm(20, 5);
feedTerm(kBad, "\x1b[>1u");
ok(ask(kBad, "\x1b[?1u") === "" && kittyFlags(kBad) === 1, "kitty: CSI ?1u response form never answered");
feedTerm(kBad, "\x1b[>1:2u\x1b[<1;2u\x1b[=2;9u\x1b[=2;0u\x1b[>1;2u\x1b[>>1u\x1b[?u");
ok(takeTermReplies(kBad) === "\x1b[?1u" && kBad.kitty.main.length === 1,
  "kitty: malformed push/pop/set ignored whole");
feedTerm(kBad, "\x1b[>999999999999u");
ok(kittyFlags(kBad) === (999999999999 & 63), "kitty: huge flags value masked, no crash");
ok(termText(kBad) === "", "kitty: flag sequences never print");
// flag 0 legacy regression matrix (byte-for-byte old behavior)
const k0 = createTerm(20, 5);
ok(keyToPty({ key: "Escape" }, k0) === "\x1b"
  && keyToPty({ key: "c", ctrlKey: true }, k0) === "\x03"
  && keyToPty({ key: "i", ctrlKey: true }, k0) === "\t"
  && keyToPty({ key: "a", altKey: true }, k0) === "\x1ba"
  && keyToPty({ key: "A", shiftKey: true }, k0) === "A"
  && keyToPty({ key: "Enter", ctrlKey: true }, k0) === "\r"
  && keyToPty({ key: "Enter", altKey: true }, k0) === "\r"
  && keyToPty({ key: "Tab", ctrlKey: true, shiftKey: true }, k0) === "\x1b[Z"
  && keyToPty({ key: "Backspace", ctrlKey: true }, k0) === "\x7f"
  && keyToPty({ key: "ArrowUp", shiftKey: true }, k0) === "\x1b[A"
  && keyToPty({ key: "F1" }, k0) === "\x1bOP" && keyToPty({ key: "F3" }, k0) === "\x1bOR"
  && keyToPty({ key: "F13" }, k0) === null && keyToPty({ key: "CapsLock" }, k0) === null
  && keyToPty({ key: "Shift", code: "ShiftLeft", shiftKey: true }, k0) === null
  && keyToPty({ key: "1", ctrlKey: true }, k0) === null
  && keyToPty({ key: " ", ctrlKey: true }, k0) === "\0"
  && keyToPty({ key: "v", metaKey: true }, k0) === null
  && keyReleaseToPty({ key: "a" }, k0) === null
  && keyReleaseToPty({ key: "ArrowUp" }, k0) === null,
  "kitty flag0: legacy encoding byte-for-byte, keyup silent");
// flag 1 disambiguate
const k1 = createTerm(20, 5); feedTerm(k1, "\x1b[>1u");
ok(keyToPty({ key: "Escape" }, k1) === "\x1b[27u"
  && keyToPty({ key: "Escape", altKey: true }, k1) === "\x1b[27;3u"
  && keyToPty({ key: "c", ctrlKey: true }, k1) === "\x1b[99;5u"
  && keyToPty({ key: "C", ctrlKey: true, shiftKey: true }, k1) === "\x1b[99;6u"
  && keyToPty({ key: "i", ctrlKey: true }, k1) === "\x1b[105;5u"
  && keyToPty({ key: "[", ctrlKey: true }, k1) === "\x1b[91;5u"
  && keyToPty({ key: " ", ctrlKey: true }, k1) === "\x1b[32;5u"
  && keyToPty({ key: "1", ctrlKey: true }, k1) === "\x1b[49;5u"
  && keyToPty({ key: "a", altKey: true }, k1) === "\x1b[97;3u"
  && keyToPty({ key: "A", altKey: true, shiftKey: true }, k1) === "\x1b[97;4u"
  && keyToPty({ key: "a", ctrlKey: true, altKey: true }, k1) === "\x1b[97;7u"
  && keyToPty({ key: "a", metaKey: true }, k1) === "\x1b[97;9u",
  "kitty flag1: Esc/ctrl/alt/super keys CSI u with 1+bitmask modifiers");
ok(keyToPty({ key: "a" }, k1) === "a" && keyToPty({ key: "A", shiftKey: true }, k1) === "A"
  && keyToPty({ key: "!" , shiftKey: true, code: "Digit1" }, k1) === "!"
  && keyToPty({ key: "Enter" }, k1) === "\r" && keyToPty({ key: "Tab" }, k1) === "\t"
  && keyToPty({ key: "Tab", shiftKey: true }, k1) === "\x1b[Z"
  && keyToPty({ key: "Backspace" }, k1) === "\x7f",
  "kitty flag1: text and Enter/Tab/Backspace stay legacy unmodified");
ok(keyToPty({ key: "Enter", shiftKey: true }, k1) === "\x1b[13;2u"
  && keyToPty({ key: "Enter", ctrlKey: true }, k1) === "\x1b[13;5u"
  && keyToPty({ key: "Tab", ctrlKey: true }, k1) === "\x1b[9;5u"
  && keyToPty({ key: "Tab", ctrlKey: true, shiftKey: true }, k1) === "\x1b[9;6u"
  && keyToPty({ key: "Backspace", altKey: true }, k1) === "\x1b[127;3u",
  "kitty flag1: modified Enter/Tab/Backspace CSI 13/9/127;mod u");
ok(keyToPty({ key: "ArrowUp" }, k1) === "\x1b[A"
  && keyToPty({ key: "ArrowUp", shiftKey: true }, k1) === "\x1b[1;2A"
  && keyToPty({ key: "ArrowLeft", ctrlKey: true }, k1) === "\x1b[1;5D"
  && keyToPty({ key: "Home", altKey: true }, k1) === "\x1b[1;3H"
  && keyToPty({ key: "End" }, k1) === "\x1b[F"
  && keyToPty({ key: "F1" }, k1) === "\x1b[P" && keyToPty({ key: "F2", ctrlKey: true }, k1) === "\x1b[1;5Q"
  && keyToPty({ key: "F4" }, k1) === "\x1b[S" && keyToPty({ key: "F3" }, k1) === "\x1b[13~"
  && keyToPty({ key: "F3", shiftKey: true }, k1) === "\x1b[13;2~"
  && keyToPty({ key: "F5" }, k1) === "\x1b[15~" && keyToPty({ key: "F12", altKey: true }, k1) === "\x1b[24;3~"
  && keyToPty({ key: "Insert" }, k1) === "\x1b[2~" && keyToPty({ key: "Delete", ctrlKey: true }, k1) === "\x1b[3;5~"
  && keyToPty({ key: "PageUp" }, k1) === "\x1b[5~" && keyToPty({ key: "PageDown", shiftKey: true }, k1) === "\x1b[6;2~",
  "kitty flag1: functional keys protocol CSI letter/tilde forms with modifiers");
const k1App = createTerm(20, 5); feedTerm(k1App, "\x1b[?1h\x1b[?66h\x1b[>1u");
ok(keyToPty({ key: "ArrowUp" }, k1App) === "\x1b[A"
  && keyToPty({ key: "5", code: "Numpad5" }, k1App) === "\x1b[57404u",
  "kitty flag1: supersedes DECCKM/DECNKM SS3 forms");
ok(keyToPty({ key: "0", code: "Numpad0" }, k1) === "\x1b[57399u"
  && keyToPty({ key: "Enter", code: "NumpadEnter" }, k1) === "\x1b[57414u"
  && keyToPty({ key: ".", code: "NumpadDecimal" }, k1) === "\x1b[57409u"
  && keyToPty({ key: "ArrowUp", code: "Numpad8" }, k1) === "\x1b[57419u"
  && keyToPty({ key: "Delete", code: "NumpadDecimal" }, k1) === "\x1b[57426u"
  && keyToPty({ key: "5", code: "Numpad5", ctrlKey: true }, k1) === "\x1b[57404;5u",
  "kitty flag1: keypad keys dedicated CSI u codes incl NumLock-off navigation");
ok(keyToPty({ key: "F13" }, k1) === "\x1b[57376u"
  && keyToPty({ key: "CapsLock" }, k1) === "\x1b[57358u"
  && keyToPty({ key: "Pause", ctrlKey: true }, k1) === "\x1b[57362;5u"
  && keyToPty({ key: "ContextMenu" }, k1) === "\x1b[57363u",
  "kitty flag1: PUA functional keys CSI u");
ok(keyToPty({ key: "å", code: "KeyA", altKey: true }, k1) === "\x1b[97;3u",
  "kitty flag1: alt-composed character recovers unshifted key from e.code");
ok(keyReleaseToPty({ key: "c", ctrlKey: true }, k1) === null
  && keyToPty({ key: "c", ctrlKey: true, repeat: true }, k1) === "\x1b[99;5u",
  "kitty flag1 without flag2: no release, repeat is press");
// flag 2 event types
const k12 = createTerm(20, 5); feedTerm(k12, "\x1b[>3u");
ok(keyToPty({ key: "c", ctrlKey: true }, k12) === "\x1b[99;5u"
  && keyToPty({ key: "c", ctrlKey: true, repeat: true }, k12) === "\x1b[99;5:2u"
  && keyReleaseToPty({ key: "c", ctrlKey: true }, k12) === "\x1b[99;5:3u"
  && keyReleaseToPty({ key: "Escape" }, k12) === "\x1b[27;1:3u"
  && keyReleaseToPty({ key: "ArrowUp" }, k12) === "\x1b[1;1:3A"
  && keyToPty({ key: "ArrowUp", shiftKey: true, repeat: true }, k12) === "\x1b[1;2:2A"
  && keyReleaseToPty({ key: "F5" }, k12) === "\x1b[15;1:3~"
  && keyReleaseToPty({ key: "Delete", ctrlKey: true }, k12) === "\x1b[3;5:3~",
  "kitty flag1+2: press omitted, repeat :2, release :3 on CSI forms");
ok(keyReleaseToPty({ key: "a" }, k12) === null
  && keyReleaseToPty({ key: "A", shiftKey: true }, k12) === null
  && keyReleaseToPty({ key: "Enter" }, k12) === null
  && keyReleaseToPty({ key: "Tab" }, k12) === null
  && keyReleaseToPty({ key: "Backspace" }, k12) === null
  && keyReleaseToPty({ key: "Tab", shiftKey: true }, k12) === "\x1b[1;2:3Z"
  && keyReleaseToPty({ key: "Enter", shiftKey: true }, k12) === "\x1b[13;2:3u",
  "kitty flag2: legacy text/Enter/Tab/Backspace report no release");
const k2 = createTerm(20, 5); feedTerm(k2, "\x1b[>2u");
ok(keyToPty({ key: "ArrowUp", shiftKey: true }, k2) === "\x1b[1;2A"
  && keyReleaseToPty({ key: "ArrowUp" }, k2) === "\x1b[1;1:3A"
  && keyReleaseToPty({ key: "F5" }, k2) === "\x1b[15;1:3~"
  && keyToPty({ key: "Escape" }, k2) === "\x1b"
  && keyReleaseToPty({ key: "Escape" }, k2) === null
  && keyToPty({ key: "c", ctrlKey: true }, k2) === "\x03"
  && keyReleaseToPty({ key: "c", ctrlKey: true }, k2) === null
  && keyReleaseToPty({ key: "a" }, k2) === null,
  "kitty flag2 alone: CSI-form keys report events, legacy bytes do not");
// flag 4 alternate keys
const k14 = createTerm(20, 5); feedTerm(k14, "\x1b[>5u");
ok(keyToPty({ key: "A", code: "KeyA", ctrlKey: true, shiftKey: true }, k14) === "\x1b[97:65;6u"
  && keyToPty({ key: "!", code: "Digit1", ctrlKey: true, shiftKey: true }, k14) === "\x1b[49:33;6u"
  && keyToPty({ key: "c", code: "KeyC", ctrlKey: true }, k14) === "\x1b[99;5u",
  "kitty flag4: shifted alternate key reported only with shift");
ok(keyToPty({ key: "с", code: "KeyC", ctrlKey: true }, k14) === "\x1b[1089::99;5u",
  "kitty flag4: base layout key from physical position, empty shifted field");
const k4 = createTerm(20, 5); feedTerm(k4, "\x1b[>4u");
ok(keyToPty({ key: "C", code: "KeyC", ctrlKey: true, shiftKey: true }, k4) === "\x03"
  && keyToPty({ key: "a" }, k4) === "a",
  "kitty flag4 alone: pure enhancement, legacy unchanged");
// flag 8 all keys + flag 16 associated text
const k8 = createTerm(20, 5); feedTerm(k8, "\x1b[>8u");
ok(keyToPty({ key: "a" }, k8) === "\x1b[97u"
  && keyToPty({ key: "A", shiftKey: true }, k8) === "\x1b[97;2u"
  && keyToPty({ key: "!", code: "Digit1", shiftKey: true }, k8) === "\x1b[49;2u"
  && keyToPty({ key: " " }, k8) === "\x1b[32u"
  && keyToPty({ key: "Enter" }, k8) === "\x1b[13u"
  && keyToPty({ key: "Tab" }, k8) === "\x1b[9u"
  && keyToPty({ key: "Backspace" }, k8) === "\x1b[127u"
  && keyToPty({ key: "Escape" }, k8) === "\x1b[27u"
  && keyToPty({ key: "ArrowUp" }, k8) === "\x1b[A",
  "kitty flag8: all keys CSI u, functional keep letter/tilde forms");
ok(keyToPty({ key: "Shift", code: "ShiftLeft", shiftKey: true }, k8) === "\x1b[57441;2u"
  && keyToPty({ key: "Control", code: "ControlRight", ctrlKey: true }, k8) === "\x1b[57448;5u"
  && keyToPty({ key: "Alt", code: "AltLeft", altKey: true }, k8) === "\x1b[57443;3u"
  && keyToPty({ key: "Meta", code: "MetaLeft", metaKey: true }, k8) === "\x1b[57444;9u",
  "kitty flag8: modifier keys reported with their own bit set");
const k810 = createTerm(20, 5); feedTerm(k810, "\x1b[>10u");
ok(keyReleaseToPty({ key: "a" }, k810) === "\x1b[97;1:3u"
  && keyReleaseToPty({ key: "Enter" }, k810) === "\x1b[13;1:3u"
  && keyReleaseToPty({ key: "Shift", code: "ShiftLeft" }, k810) === "\x1b[57441;1:3u"
  && keyToPty({ key: "a", repeat: true }, k810) === "\x1b[97;1:2u",
  "kitty flag8+2: text/Enter/modifier releases and repeats reported");
const kLock = { key: "A", getModifierState: (m) => m === "CapsLock" };
ok(keyToPty(kLock, k8) === "\x1b[97;65u"
  && keyToPty({ key: "a", getModifierState: (m) => m === "NumLock" }, k8) === "\x1b[97;129u"
  && keyToPty(kLock, k1) === "A",
  "kitty: lock modifier bits only under flag8 via getModifierState");
const k24 = createTerm(20, 5); feedTerm(k24, "\x1b[>24u");
ok(keyToPty({ key: "a" }, k24) === "\x1b[97;;97u"
  && keyToPty({ key: "A", shiftKey: true }, k24) === "\x1b[97;2;65u"
  && keyToPty({ key: "!", code: "Digit1", shiftKey: true }, k24) === "\x1b[49;2;33u"
  && keyToPty({ key: "c", ctrlKey: true }, k24) === "\x1b[99;5u"
  && keyToPty({ key: "a", altKey: true }, k24) === "\x1b[97;3u"
  && keyToPty({ key: "å", code: "KeyA", altKey: true }, k24) === "\x1b[97;3;229u",
  "kitty flag16 with flag8: associated text codepoint appended");
const k16 = createTerm(20, 5); feedTerm(k16, "\x1b[>16u");
ok(keyToPty({ key: "a" }, k16) === "a" && keyToPty({ key: "c", ctrlKey: true }, k16) === "\x03",
  "kitty flag16 alone: undefined in protocol, legacy unchanged");
const k31 = createTerm(20, 5); feedTerm(k31, "\x1b[>31u");
ok(keyToPty({ key: "A", code: "KeyA", shiftKey: true }, k31) === "\x1b[97:65;2;65u"
  && keyReleaseToPty({ key: "A", code: "KeyA", shiftKey: true }, k31) === "\x1b[97:65;2:3u",
  "kitty all flags: alternate + text on press, no text on release");
// IME / dead keys / paste / focus / mouse unaffected
ok(keyToPty({ key: "a", isComposing: true }, k31) === null
  && keyToPty({ key: "Process", keyCode: 229 }, k31) === null
  && keyToPty({ key: "Dead", code: "Quote" }, k31) === null
  && keyReleaseToPty({ key: "a", isComposing: true }, k31) === null,
  "kitty: IME composition and dead keys never encoded");
const kPaste = createTerm(20, 5); feedTerm(kPaste, "\x1b[?2004h\x1b[>31u\x1b[?1004h\x1b[?1000;1006h");
ok(pasteText(kPaste, "hi") === "\x1b[200~hi\x1b[201~"
  && focusEvent(kPaste, true) === "\x1b[I"
  && encodeMouse(kPaste, { type: "press", button: 0, x: 1, y: 1 }) === "\x1b[<0;1;1M",
  "kitty: bracketed paste, focus and mouse reporting unaffected");
// alternate scroll synthesized arrows follow kitty form
const kScroll = createTerm(20, 5);
feedTerm(kScroll, "\x1b[?1007h\x1b[?1049h\x1b[?1h\x1b[>1u");
const kGate = createAlternateScrollGate();
ok(kGate.report(kScroll, { deltaY: 20, linePx: 20 }) === "\x1b[B",
  "kitty: alternate-scroll wheel key uses CSI form under flag1 + DECCKM");
feedTerm(kScroll, "\x1b[<u");
ok(kGate.report(kScroll, { deltaY: -20, linePx: 20 }) === "\x1bOA",
  "kitty: popping flags restores DECCKM SS3 wheel key");
// flag 32 report serials (red probe first: push 32 masked
// to 0, query never reported 32, no report carried a
// serial field; 19 of 26 probe checks failed)
// push/pop/set/query carry bit 32 like every other flag
const k32q = createTerm(20, 5);
feedTerm(k32q, "\x1b[>32u");
ok(kq(k32q) === "\x1b[?32u" && kittyFlags(k32q) === 32,
  "kitty flag32: push then query reports 32");
feedTerm(k32q, "\x1b[>33u\x1b[<u");
ok(kq(k32q) === "\x1b[?32u", "kitty flag32: pop restores previous 32 entry");
feedTerm(k32q, "\x1b[=0;1u\x1b[=32;2u");
ok(kq(k32q) === "\x1b[?32u", "kitty flag32: set mode 2 sets bit 32");
feedTerm(k32q, "\x1b[=32;3u");
ok(kq(k32q) === "\x1b[?0u", "kitty flag32: set mode 3 clears bit 32");
feedTerm(k32q, "\x1b[=63u");
ok(kq(k32q) === "\x1b[?63u", "kitty flag32: set mode 1 replaces with all six flags");
// flag 32 alone: legacy CSI forms gain a serial (fourth
// field, modifiers always present, text field empty),
// serials increase per reported event from 1
const k32 = createTerm(20, 5); feedTerm(k32, "\x1b[>32u");
ok(keyToPty({ key: "ArrowUp" }, k32) === "\x1b[1;1;;1A"
  && keyToPty({ key: "PageUp", shiftKey: true }, k32) === "\x1b[5;2;;2~"
  && keyToPty({ key: "F5" }, k32) === "\x1b[15;1;;3~"
  && keyToPty({ key: "Home" }, k32) === "\x1b[1;1;;4H"
  && keyToPty({ key: "Delete", ctrlKey: true }, k32) === "\x1b[3;5;;5~"
  && keyToPty({ key: "Tab", shiftKey: true }, k32) === "\x1b[1;2;;6Z",
  "kitty flag32 alone: legacy CSI letter/tilde/Z forms carry serial, real modifiers, empty text");
// flag 32 alone changes no key selection: text, legacy
// bytes and SS3 forms have no serial and consume none;
// no release is caused, repeat is a press-form report
ok(keyToPty({ key: "a" }, k32) === "a"
  && keyToPty({ key: "Enter" }, k32) === "\r"
  && keyToPty({ key: "Tab" }, k32) === "\t"
  && keyToPty({ key: "Backspace" }, k32) === "\x7f"
  && keyToPty({ key: "Escape" }, k32) === "\x1b"
  && keyToPty({ key: "c", ctrlKey: true }, k32) === "\x03"
  && keyToPty({ key: "a", altKey: true }, k32) === "\x1ba"
  && keyToPty({ key: "F1" }, k32) === "\x1bOP"
  && keyToPty({ key: "F3" }, k32) === "\x1bOR"
  && keyToPty({ key: "F13" }, k32) === null
  && keyToPty({ key: "Shift", code: "ShiftLeft", shiftKey: true }, k32) === null
  && keyToPty({ key: "a", metaKey: true }, k32) === null
  && keyReleaseToPty({ key: "ArrowUp" }, k32) === null
  && keyToPty({ key: "ArrowUp", repeat: true }, k32) === "\x1b[1;1;;7A",
  "kitty flag32 alone: text/legacy/SS3 no serial no consume, no release, repeat fresh serial");
// DECCKM SS3 arrows have no serial under flag 32 alone;
// flag 1 makes them CSI form and then they do
const k32App = createTerm(20, 5); feedTerm(k32App, "\x1b[?1h\x1b[>32u");
ok(keyToPty({ key: "ArrowUp" }, k32App) === "\x1bOA"
  && keyToPty({ key: "Home" }, k32App) === "\x1bOH"
  && keyToPty({ key: "PageUp" }, k32App) === "\x1b[5;1;;1~",
  "kitty flag32 alone + DECCKM: SS3 arrows no serial, tilde form serial");
feedTerm(k32App, "\x1b[=33u");
ok(keyToPty({ key: "ArrowUp" }, k32App) === "\x1b[1;1;;2A",
  "kitty flag32+1 + DECCKM: CSI arrow form carries serial");
// flag 32+1: CSI u serial with empty text field,
// modifiers field always present; text reports between
// consume no serial
const k33 = createTerm(20, 5); feedTerm(k33, "\x1b[>33u");
ok(keyToPty({ key: "c", ctrlKey: true }, k33) === "\x1b[99;5;;1u"
  && keyToPty({ key: "Escape" }, k33) === "\x1b[27;1;;2u"
  && keyToPty({ key: "a" }, k33) === "a"
  && keyToPty({ key: "Enter" }, k33) === "\r"
  && keyToPty({ key: "c", ctrlKey: true }, k33) === "\x1b[99;5;;3u"
  && keyToPty({ key: "F13" }, k33) === "\x1b[57376;1;;4u"
  && keyToPty({ key: "5", code: "Numpad5" }, k33) === "\x1b[57404;1;;5u",
  "kitty flag32+1: CSI u serial, empty text, modifiers present, text consumes none");
// flag 32+8 without 16: empty text field; with 16 the
// text codepoint sits in field three, serial fourth
const k40 = createTerm(20, 5); feedTerm(k40, "\x1b[>40u");
ok(keyToPty({ key: "a" }, k40) === "\x1b[97;1;;1u"
  && keyToPty({ key: "Enter" }, k40) === "\x1b[13;1;;2u"
  && keyToPty({ key: "Shift", code: "ShiftLeft", shiftKey: true }, k40) === "\x1b[57441;2;;3u",
  "kitty flag32+8: all-keys CSI u serial with empty text field");
const k56 = createTerm(20, 5); feedTerm(k56, "\x1b[>56u");
ok(keyToPty({ key: "a" }, k56) === "\x1b[97;1;97;1u"
  && keyToPty({ key: "A", shiftKey: true }, k56) === "\x1b[97;2;65;2u"
  && keyToPty({ key: "Enter" }, k56) === "\x1b[13;1;;3u"
  && keyToPty({ key: "c", ctrlKey: true }, k56) === "\x1b[99;5;;4u",
  "kitty flag32+16+8: associated text field then serial, empty when no text");
// all six flags: alternate keys, text, serial together;
// release drops text but keeps its own fresh serial
const k63 = createTerm(20, 5); feedTerm(k63, "\x1b[>63u");
ok(keyToPty({ key: "A", code: "KeyA", shiftKey: true }, k63) === "\x1b[97:65;2;65;1u"
  && keyReleaseToPty({ key: "A", code: "KeyA", shiftKey: true }, k63) === "\x1b[97:65;2:3;;2u",
  "kitty all flags: alternate + text + serial on press, no text on release");
// press/repeat/release each get a fresh serial
const k35 = createTerm(20, 5); feedTerm(k35, "\x1b[>35u");
ok(keyToPty({ key: "c", ctrlKey: true }, k35) === "\x1b[99;5;;1u"
  && keyToPty({ key: "c", ctrlKey: true, repeat: true }, k35) === "\x1b[99;5:2;;2u"
  && keyReleaseToPty({ key: "c", ctrlKey: true }, k35) === "\x1b[99;5:3;;3u"
  && keyReleaseToPty({ key: "ArrowUp" }, k35) === "\x1b[1;1:3;;4A"
  && keyReleaseToPty({ key: "F5" }, k35) === "\x1b[15;1:3;;5~"
  && keyReleaseToPty({ key: "Tab", shiftKey: true }, k35) === "\x1b[1;2:3;;6Z"
  && keyReleaseToPty({ key: "a" }, k35) === null,
  "kitty flag32+2+1: press/repeat/release fresh serials on u/letter/tilde/Z forms");
// flag 32 adds no lock modifiers; flag 8 still does
const k32Lock = createTerm(20, 5); feedTerm(k32Lock, "\x1b[>33u");
ok(keyToPty({ key: "c", ctrlKey: true, getModifierState: () => true }, k32Lock) === "\x1b[99;5;;1u",
  "kitty flag32: no lock modifier bits added without flag8");
feedTerm(k32Lock, "\x1b[=40u");
ok(keyToPty({ key: "a", getModifierState: (m) => m === "CapsLock" }, k32Lock) === "\x1b[97;65;;2u",
  "kitty flag32+8: lock bits still reported with serial");
// flag 32+4 / 32+16 alone stay pure enhancements
const k36 = createTerm(20, 5); feedTerm(k36, "\x1b[>36u");
ok(keyToPty({ key: "c", ctrlKey: true }, k36) === "\x03"
  && keyToPty({ key: "ArrowUp" }, k36) === "\x1b[1;1;;1A",
  "kitty flag32+4: alternate alone changes no key selection, serial on CSI form");
const k48 = createTerm(20, 5); feedTerm(k48, "\x1b[>48u");
ok(keyToPty({ key: "a" }, k48) === "a"
  && keyToPty({ key: "ArrowUp" }, k48) === "\x1b[1;1;;1A",
  "kitty flag32+16 without flag8: text undefined, legacy text, serial on CSI form");
// main/alt stacks independent, serial counter shared
const k32Alt = createTerm(20, 5); feedTerm(k32Alt, "\x1b[>33u");
ok(keyToPty({ key: "c", ctrlKey: true }, k32Alt) === "\x1b[99;5;;1u", "kitty flag32: main serial 1");
feedTerm(k32Alt, "\x1b[?1049h");
ok(kq(k32Alt) === "\x1b[?0u", "kitty flag32: alt stack independent of main 33");
feedTerm(k32Alt, "\x1b[>32u");
ok(keyToPty({ key: "ArrowUp" }, k32Alt) === "\x1b[1;1;;2A",
  "kitty flag32: counter shared across main/alt screens");
feedTerm(k32Alt, "\x1b[?1049l");
ok(kq(k32Alt) === "\x1b[?33u"
  && keyToPty({ key: "c", ctrlKey: true }, k32Alt) === "\x1b[99;5;;3u",
  "kitty flag32: leaving alt restores main flags, counter continues");
// DECSTR preserves flags and counter; RIS clears flags
// but preserves the counter (no serial aliasing)
const k32Reset = createTerm(20, 5); feedTerm(k32Reset, "\x1b[>33u");
keyToPty({ key: "c", ctrlKey: true }, k32Reset);
feedTerm(k32Reset, "\x1b[!p");
ok(kq(k32Reset) === "\x1b[?33u"
  && keyToPty({ key: "c", ctrlKey: true }, k32Reset) === "\x1b[99;5;;2u",
  "kitty flag32: DECSTR preserves flags and serial counter");
feedTerm(k32Reset, "\x1bc");
ok(kq(k32Reset) === "\x1b[?0u", "kitty flag32: RIS clears flag stacks");
feedTerm(k32Reset, "\x1b[>33u");
ok(keyToPty({ key: "c", ctrlKey: true }, k32Reset) === "\x1b[99;5;;3u",
  "kitty flag32: RIS preserves serial counter, next serial does not alias");
// popping flag 32 off and back on does not restart it
const k32Pop = createTerm(20, 5); feedTerm(k32Pop, "\x1b[>33u");
keyToPty({ key: "c", ctrlKey: true }, k32Pop);
feedTerm(k32Pop, "\x1b[<u\x1b[>1u");
ok(keyToPty({ key: "c", ctrlKey: true }, k32Pop) === "\x1b[99;5u",
  "kitty flag32: popped off, CSI u has no serial field");
feedTerm(k32Pop, "\x1b[=33u");
ok(keyToPty({ key: "c", ctrlKey: true }, k32Pop) === "\x1b[99;5;;2u",
  "kitty flag32: re-enabled, counter continues not restarts");
// per-tab isolation of flags and counter
const k32Tabs = createTermTabs();
const k32TabA = addTermTab(k32Tabs, { cols: 20, rows: 5 });
const k32TabB = addTermTab(k32Tabs, { cols: 20, rows: 5 });
feedTab(k32Tabs, k32TabA.key, "\x1b[>33u");
feedTab(k32Tabs, k32TabB.key, "\x1b[>33u");
ok(keyToPty({ key: "c", ctrlKey: true }, k32TabA.term) === "\x1b[99;5;;1u"
  && keyToPty({ key: "c", ctrlKey: true }, k32TabA.term) === "\x1b[99;5;;2u"
  && keyToPty({ key: "c", ctrlKey: true }, k32TabB.term) === "\x1b[99;5;;1u",
  "kitty flag32: serial counter isolated per tab");
// chunk splits of push/query with bit 32
const k32SplitSeq = "\x1b[>32u\x1b[?u\x1b[=1;2u\x1b[?u";
let k32SplitOk = true;
for (let i = 0; i <= k32SplitSeq.length; i++) {
  const t = createTerm(20, 5);
  feedTerm(t, k32SplitSeq.slice(0, i));
  feedTerm(t, k32SplitSeq.slice(i));
  if (takeTermReplies(t) !== "\x1b[?32u\x1b[?33u") k32SplitOk = false;
}
ok(k32SplitOk, "kitty flag32: sequences split at any chunk boundary apply whole");
// reported mouse events share the serial space (consume
// one, xterm mouse form carries no field); unreported
// mouse events consume none
const k32Mouse = createTerm(20, 5);
feedTerm(k32Mouse, "\x1b[>33u\x1b[?1000;1006h");
ok(keyToPty({ key: "c", ctrlKey: true }, k32Mouse) === "\x1b[99;5;;1u"
  && encodeMouse(k32Mouse, { type: "press", button: 0, x: 1, y: 1 }) === "\x1b[<0;1;1M"
  && keyToPty({ key: "c", ctrlKey: true }, k32Mouse) === "\x1b[99;5;;3u",
  "kitty flag32: reported mouse event consumes a shared serial");
ok(encodeMouse(k32Mouse, { type: "motion", button: 0, x: 2, y: 1 }) === null
  && keyToPty({ key: "c", ctrlKey: true }, k32Mouse) === "\x1b[99;5;;4u",
  "kitty flag32: unreported mouse event consumes no serial");
feedTerm(k32Mouse, "\x1b[?1003h");
const k32MouseGate = createMouseGate();
ok(k32MouseGate.report(k32Mouse, { type: "motion", button: 0, x: 2, y: 1 }) === "\x1b[<32;2;1M"
  && k32MouseGate.report(k32Mouse, { type: "motion", button: 0, x: 2, y: 1 }) === null
  && keyToPty({ key: "c", ctrlKey: true }, k32Mouse) === "\x1b[99;5;;6u",
  "kitty flag32: gate-deduped mouse motion consumes no serial");
// alternate-scroll synthesized arrows carry serials in
// CSI form, none in SS3 form
const k32Scroll = createTerm(20, 5);
feedTerm(k32Scroll, "\x1b[?1007h\x1b[?1049h\x1b[>32u");
const k32Gate = createAlternateScrollGate();
ok(k32Gate.report(k32Scroll, { deltaY: 40, linePx: 20 }) === "\x1b[1;1;;1B\x1b[1;1;;2B",
  "kitty flag32: alternate-scroll keys each carry a fresh serial");
feedTerm(k32Scroll, "\x1b[?1h");
ok(k32Gate.report(k32Scroll, { deltaY: 20, linePx: 20 }) === "\x1bOB",
  "kitty flag32 alone + DECCKM: alternate-scroll SS3 key has no serial");
feedTerm(k32Scroll, "\x1b[=33u");
ok(k32Gate.report(k32Scroll, { deltaY: -20, linePx: 20 }) === "\x1b[1;1;;3A",
  "kitty flag32+1 + DECCKM: alternate-scroll CSI key carries serial");
// serial range: 1..2147483647, wraps to 1, never 0
const k32Wrap = createTerm(20, 5); feedTerm(k32Wrap, "\x1b[>33u");
k32Wrap.kittySerial = KITTY_SERIAL_MAX - 1;
ok(keyToPty({ key: "c", ctrlKey: true }, k32Wrap) === `\x1b[99;5;;${KITTY_SERIAL_MAX}u`
  && keyToPty({ key: "c", ctrlKey: true }, k32Wrap) === "\x1b[99;5;;1u"
  && keyToPty({ key: "c", ctrlKey: true }, k32Wrap) === "\x1b[99;5;;2u",
  "kitty flag32: serial wraps 2147483647 to 1, never 0");

// --- XTWINOPS 13t/13;2t/15t/14;2t window/screen geometry
// (red probe first: no setter, all four forms unanswered
// even with a measured cell size) ---
const xg0 = createTerm(80, 24);
setTermCellSize(xg0, 8, 16);
ok(ask(xg0, "\x1b[13t\x1b[13;2t\x1b[15t\x1b[14;2t") === ""
  && ask(xg0, "\x1b[14t") === "\x1b[4;384;640t",
  "xtwinops geometry: unmeasured reports unanswered, 14t unaffected");
const xg = createTerm(80, 24);
setTermCellSize(xg, 8, 16);
setTermWindowGeometry(xg, { windowX: 100, windowY: 50,
  textX: 340, textY: 210, windowWidth: 1600, windowHeight: 900,
  screenWidth: 1920, screenHeight: 1080 });
ok(ask(xg, "\x1b[13t") === "\x1b[3;100;50t",
  "xtwinops 13t: window position x;y");
ok(ask(xg, "\x1b[13;2t") === "\x1b[3;340;210t",
  "xtwinops 13;2t: text-area position x;y");
ok(ask(xg, "\x1b[15t") === "\x1b[5;1080;1920t",
  "xtwinops 15t: screen pixels height;width");
ok(ask(xg, "\x1b[14;2t") === "\x1b[4;900;1600t",
  "xtwinops 14;2t: window pixels height;width");
ok(ask(xg, "\x1b[11t\x1b[14t\x1b[16t\x1b[18t\x1b[13t\x1b[15t")
  === "\x1b[1t\x1b[4;384;640t\x1b[6;16;8t\x1b[8;24;80t"
    + "\x1b[3;100;50t\x1b[5;1080;1920t",
  "xtwinops geometry: coexists with 11/14/16/18t in order");
setTermWindowGeometry(xg, { windowX: -1920, windowY: 0,
  textX: -1680.4, textY: 160.6, windowWidth: 1280,
  windowHeight: 720, screenWidth: 2560, screenHeight: 1440 });
ok(ask(xg, "\x1b[13t\x1b[13;2t\x1b[14;2t\x1b[15t")
  === "\x1b[3;-1920;0t\x1b[3;-1680;161t"
    + "\x1b[4;720;1280t\x1b[5;1440;2560t",
  "xtwinops geometry: re-measure updates, 0/negative positions valid, rounded");
// Invalid fields keep the previous measured value (the
// documented choice); a valid field in the same feed
// still updates.
setTermWindowGeometry(xg, { windowX: NaN, windowY: "0",
  textX: Infinity, windowWidth: 0, windowHeight: -720,
  screenWidth: "2560", screenHeight: null, textY: 200 });
ok(ask(xg, "\x1b[13t\x1b[13;2t\x1b[14;2t\x1b[15t")
  === "\x1b[3;-1920;0t\x1b[3;-1680;200t"
    + "\x1b[4;720;1280t\x1b[5;1440;2560t",
  "xtwinops geometry: invalid feed keeps old value per field");
const xgBad = createTerm(80, 24);
setTermWindowGeometry(xgBad, { windowX: NaN, textX: "x",
  windowWidth: 0, windowHeight: -1, screenWidth: 0.4,
  screenHeight: Infinity });
ok(ask(xgBad, "\x1b[13t\x1b[13;2t\x1b[15t\x1b[14;2t") === "",
  "xtwinops geometry: invalid first feed stays unmeasured, unanswered");
ok(setTermWindowGeometry(xgBad, null) === xgBad
  && setTermWindowGeometry(xgBad, 42) === xgBad
  && ask(xgBad, "\x1b[13t\x1b[15t") === "",
  "xtwinops geometry: garbage feed ignored without crash");
const xgPart = createTerm(80, 24);
setTermWindowGeometry(xgPart, { screenWidth: 800, screenHeight: 600 });
ok(ask(xgPart, "\x1b[15t") === "\x1b[5;600;800t"
  && ask(xgPart, "\x1b[13t\x1b[13;2t\x1b[14;2t") === "",
  "xtwinops geometry: partial measurement answers only what was measured");
ok(ask(xg, "\x1b[13;3t\x1b[14;3t\x1b[15;2t\x1b[13;0t\x1b[14;0t") === "",
  "xtwinops geometry: undefined second parameters unanswered");
ok(ask(xg, "\x1b[13;2;1t\x1b[14;2;1t\x1b[15;2;3t") === "",
  "xtwinops geometry: extra fields unanswered");
ok(ask(xg, "\x1b[13:2t\x1b[14:2t\x1b[13;t\x1b[;2t\x1b[11;2t\x1b[18;2t") === "",
  "xtwinops geometry: colon/empty/other second params unanswered");
const xgSplit = createTerm(80, 24);
setTermWindowGeometry(xgSplit, { textX: 7, textY: 9,
  windowWidth: 640, windowHeight: 480 });
feedTerm(xgSplit, "\x1b[13;");
ok(takeTermReplies(xgSplit) === ""
  && ask(xgSplit, "2t") === "\x1b[3;7;9t",
  "xtwinops 13;2t: split across chunks answers whole");
feedTerm(xgSplit, "\x1b[14");
ok(ask(xgSplit, ";2t") === "\x1b[4;480;640t",
  "xtwinops 14;2t: split across chunks answers whole");
const xgWrap = createTerm(5, 4);
setTermWindowGeometry(xgWrap, { windowX: 1, windowY: 2,
  screenWidth: 100, screenHeight: 50 });
feedTerm(xgWrap, "abcde");
ok(ask(xgWrap, "\x1b[13t\x1b[15t") === "\x1b[3;1;2t\x1b[5;50;100t"
  && xgWrap.wrapPending === true,
  "xtwinops geometry: query keeps wrap-pending");
feedTerm(xgWrap, "f");
ok(termText(xgWrap) === "abcde\nf",
  "xtwinops geometry: screen undisturbed, wrap still happens");
feedTerm(xg, "\x1bc");
ok(ask(xg, "\x1b[13t\x1b[15t\x1b[14;2t")
  === "\x1b[3;-1920;0t\x1b[5;1440;2560t\x1b[4;720;1280t",
  "xtwinops geometry: RIS keeps measured geometry like cellPx");
const xgA = createTerm(80, 24), xgB = createTerm(80, 24);
setTermWindowGeometry(xgA, { windowX: 10, windowY: 20 });
ok(ask(xgA, "\x1b[13t") === "\x1b[3;10;20t"
  && ask(xgB, "\x1b[13t") === "",
  "xtwinops geometry: per-term (per-tab) isolation");

// --- styled / colored underlines (red probe first: 4:3
// read as plain 4, 4:0 did not clear, 58;2 operands were
// reinterpreted as dim/bold, XTGETTCAP Smulx/Setulc
// unclaimed -- 5 failures, then green) ---
const ulCss = (seq) => {
  const t = createTerm(80, 24); feedTerm(t, seq + "X");
  return styleCss(termLines(t)[0][0].style);
};
ok(ulCss("\x1b[4m")?.textDecorationStyle === "solid"
  && ulCss("\x1b[4m")?.textDecoration === "underline",
  "underline: SGR 4 single solid");
for (const [v, css] of [[1, "solid"], [2, "double"], [3, "wavy"],
    [4, "dotted"], [5, "dashed"]]) {
  ok(ulCss(`\x1b[4:${v}m`)?.textDecorationStyle === css,
    `underline: 4:${v} -> ${css}`);
}
ok(ulCss("\x1b[4:3m")?.textDecorationColor === undefined,
  "underline: style without 58 has no decoration color");
const ulOff = createTerm(80, 24);
feedTerm(ulOff, "\x1b[4:3;58;2;255;10;20mA\x1b[31;4:0mB\x1b[32;4mC");
ok(termLines(ulOff)[0][1].text === "B"
  && !styleCss(termLines(ulOff)[0][1].style)?.textDecoration
  && !styleCss(termLines(ulOff)[0][1].style)?.textDecorationColor,
  "underline: 4:0 clears style, no residual CSS");
ok(styleCss(termLines(ulOff)[0][2].style)?.textDecorationColor
    === "rgb(255,10,20)",
  "underline: 4:0 keeps 58 color, re-enable revives it");
feedTerm(ulOff, "\x1b[24mD\x1b[4:5mE");
ok(!styleCss(termLines(ulOff)[0].find((s) => s.text === "D").style)
    ?.textDecoration
  && styleCss(termLines(ulOff)[0].find((s) => s.text === "E").style)
    ?.textDecorationColor === "rgb(255,10,20)",
  "underline: 24 clears style only, color kept");
feedTerm(ulOff, "\x1b[0mF\x1b[4mG");
ok(!styleCss(termLines(ulOff)[0].find((s) => s.text === "G").style)
    ?.textDecorationColor,
  "underline: SGR 0 clears style and color");
ok(ulCss("\x1b[4:3m\x1b[m") === undefined,
  "underline: bare CSI m resets like SGR 0");
// malformed sub-parameters: ignored whole, previous kept
const ulBad = createTerm(80, 24);
feedTerm(ulBad, "\x1b[4:3mA\x1b[4:6mB\x1b[4:9mC\x1b[4:mD"
  + "\x1b[4:3:5mE\x1b[4:0003mF\x1b[1:2mG");
ok(termLines(ulBad)[0].length >= 1
  && termLines(ulBad)[0][0].text === "ABCDEFG"
  && styleCss(termLines(ulBad)[0][0].style)?.textDecorationStyle === "wavy"
  && !termLines(ulBad)[0][0].style.bold,
  "underline: 4:6/4:9/4:/4:3:5/overlong/1:2 ignored, curly kept");
// SGR 58 color: every通行 spelling, 59, clamping
ok(ulCss("\x1b[4;58;5;196m")?.textDecorationColor === color256(196),
  "underline color: 58;5;n indexed");
ok(ulCss("\x1b[4;58;2;1;2;3m")?.textDecorationColor === "rgb(1,2,3)",
  "underline color: 58;2;r;g;b truecolor");
ok(ulCss("\x1b[4;58:5:196m")?.textDecorationColor === color256(196),
  "underline color: 58:5:n colon indexed");
ok(ulCss("\x1b[4;58:2::1:2:3m")?.textDecorationColor === "rgb(1,2,3)",
  "underline color: 58:2::r:g:b empty color-space slot");
ok(ulCss("\x1b[4;58:2:1:2:3m")?.textDecorationColor === "rgb(1,2,3)",
  "underline color: 58:2:r:g:b no color-space slot");
ok(ulCss("\x1b[4;58:2:0:1:2:3m")?.textDecorationColor === "rgb(1,2,3)",
  "underline color: 58:2:cs:r:g:b color space ignored");
ok(ulCss("\x1b[4;58::2::1::2::3m")?.textDecorationColor === "rgb(1,2,3)",
  "underline color: double-colon terminfo spelling accepted");
ok(ulCss("\x1b[4;58;5;300m")?.textDecorationColor === color256(255)
  && ulCss("\x1b[4;58;2;999;0;0m")?.textDecorationColor === "rgb(255,0,0)",
  "underline color: out-of-range clamped like 38/48");
const ul59 = createTerm(80, 24);
feedTerm(ul59, "\x1b[4:3;58;5;196mA\x1b[59mB");
ok(styleCss(termLines(ul59)[0][1].style)?.textDecorationStyle === "wavy"
  && styleCss(termLines(ul59)[0][1].style)?.textDecorationColor === undefined,
  "underline color: 59 resets color, style kept");
// truncated / malformed 58: nothing set, operands consumed
const ulTrunc = createTerm(80, 24);
feedTerm(ulTrunc, "\x1b[4;58;2;10;20mA");
ok(styleCss(termLines(ulTrunc)[0][0].style)?.textDecorationColor === undefined
  && !termLines(ulTrunc)[0][0].style.dim
  && !termLines(ulTrunc)[0][0].style.bold,
  "underline color: truncated 58;2 sets nothing, no dim/bold leak");
feedTerm(ulTrunc, "\x1b[32m\x1b[58;2;10;31mB\x1b[33m\x1b[58;5mC");
ok(termLines(ulTrunc)[0].find((s) => s.text === "B").style.fg
    === color256(2)
  && styleCss(termLines(ulTrunc)[0].find((s) => s.text === "C").style)
    ?.textDecorationColor === undefined,
  "underline color: truncated operands consumed, 31 not fg, 58;5 bare ignored");
ok(ulCss("\x1b[58;1m")?.fontWeight === 700,
  "underline color: unknown mode 58;1 not an introducer, bold applies");
ok(ulCss("\x1b[58;2;1;2;3m") === undefined,
  "underline color: 58 without underline leaves no CSS");
// 38/48 colon forms ride the same parser (consistency)
ok(ulCss("\x1b[38:5:196m")?.color === color256(196)
  && ulCss("\x1b[48:2::1:2:3m")?.backgroundColor === "rgb(1,2,3)",
  "SGR color: 38:5:n / 48:2::r:g:b colon forms");
// DECSC/DECRC, alt screen, erase
const ulSave = createTerm(80, 24);
feedTerm(ulSave, "\x1b[4:4;58;5;42m\x1b7\x1b[0mA\x1b8B");
ok(termLines(ulSave)[0][0].text === "B"
  && styleCss(termLines(ulSave)[0][0].style)?.textDecorationStyle === "dotted"
  && styleCss(termLines(ulSave)[0][0].style)?.textDecorationColor
    === color256(42),
  "underline: DECSC/DECRC saves and restores style+color");
const ulAlt = createTerm(80, 24);
feedTerm(ulAlt, "\x1b[4:2m\x1b[?1049hA\x1b[?1049lB");
ok(styleCss(termLines(ulAlt)[0][0].style)?.textDecorationStyle === "double",
  "underline: style is terminal-global across alt screen like fg");
const ulErase = createTerm(80, 24);
feedTerm(ulErase, "\x1b[4:3;58;5;196mAB\r\x1b[2K\x1b[0mC");
ok(termText(ulErase) === "C"
  && !styleCss(termLines(ulErase)[0][0].style)?.textDecoration,
  "underline: erased cells carry no decoration (no BCE)");
// DECRQSS m reports style + color truthfully, replayable
const ulDq = createTerm(80, 24);
feedTerm(ulDq, "\x1b[4:3;58;5;196m");
ok(dq(ulDq, "m") === "\x1bP1$r0;4:3;58;5;196m\x1b\\",
  "DECRQSS m: curly + indexed underline color");
feedTerm(ulDq, "\x1b[4m");
ok(dq(ulDq, "m") === "\x1bP1$r0;4;58;5;196m\x1b\\",
  "DECRQSS m: single reported as plain 4");
feedTerm(ulDq, "\x1b[24m");
ok(dq(ulDq, "m") === "\x1bP1$r0;58;5;196m\x1b\\",
  "DECRQSS m: 24 keeps color in report");
feedTerm(ulDq, "\x1b[59m");
ok(dq(ulDq, "m") === "\x1bP1$r0m\x1b\\",
  "DECRQSS m: 59 drops underline color");
feedTerm(ulDq, "\x1b[4:5;58:2::1:2:3m\x1b7\x1b[0m\x1b8");
ok(dq(ulDq, "m") === "\x1bP1$r0;4:5;58;2;1;2;3m\x1b\\",
  "DECRQSS m: dashed + truecolor, DECRC restores spec");
feedTerm(ulDq, "\x1b[!p");
ok(dq(ulDq, "m") === "\x1bP1$r0m\x1b\\", "DECRQSS m: DECSTR clears underline");
// XTGETTCAP now claims Smulx/Setulc with terminfo values;
// Ms/pairs still unclaimed (list above), Sync claimed below
ok(xq(dx, ["Smulx"])
    === `\x1bP1+r${hx("Smulx")}=${hx("\x1b[4:%p1%dm")}\x1b\\`,
  "XTGETTCAP Smulx terminfo value");
ok(xq(dx, ["Setulc"]) === `\x1bP1+r${hx("Setulc")}=${hx(
    "\x1b[58:2::%p1%{65536}%/%d:%p1%{256}%/%{255}%&%d:%p1%{255}%&%d%;m")}\x1b\\`,
  "XTGETTCAP Setulc packed-RGB terminfo value");
ok(xq(dx, ["Ms", "Smulx", "Sync"])
    === `\x1bP1+r${hx("Smulx")}=${hx("\x1b[4:%p1%dm")};${hx("Sync")}=${hx("\x1b[?2026%?%p1%{1}%-%tl%eh%;")}\x1b\\`,
  "XTGETTCAP mixed: Smulx+Sync claimed in order, Ms omitted");
// split across chunks, incl. inside the colon form
const ulSplit = createTerm(80, 24);
feedTerm(ulSplit, "\x1b[4:");
feedTerm(ulSplit, "3;58:2:");
feedTerm(ulSplit, ":255:0:0mX");
ok(styleCss(termLines(ulSplit)[0][0].style)?.textDecorationStyle === "wavy"
  && styleCss(termLines(ulSplit)[0][0].style)?.textDecorationColor
    === "rgb(255,0,0)",
  "underline: CSI 4:3 / 58:2:: split across chunks applies whole");
// styleCss unit edges: retained color alone renders nothing
ok(styleCss({ underline: 0, underlineColor: "rgb(1,2,3)" }) === undefined
  && styleCss({ underline: 3 }).textDecorationColor === undefined
  && styleCss(null) === undefined,
  "styleCss: no residual decoration without a style");

// --- XTRESTORE ?69 restores DECSLRM margin values (red
// probe first: save narrow margins, change them or reset
// ?69, XTRESTORE brought back only the enable flag with
// full-width or changed margins, 12 failures; save
// disabled, unsaved restore no-op and RIS clearing the
// slot already green and pinned below) ---
const xm = (t) => [t.marginMode, t.margins.left, t.margins.right];
const xmEq = (t, want) => JSON.stringify(xm(t)) === JSON.stringify(want);
// save narrow, DECSLRM elsewhere, restore: values + home
const xm1 = createTerm(10, 6);
feedTerm(xm1, "\x1b[?69h\x1b[3;6s\x1b[?69s\x1b[2;9s\x1b[2;4H\x1b[?69r");
ok(xmEq(xm1, [true, 2, 5]) && xm1.row === 0 && xm1.col === 0,
  "XTRESTORE ?69: margins restored after DECSLRM change, homes");
// save narrow, reset ?69, restore: enable + values
const xm2 = createTerm(10, 6);
feedTerm(xm2, "\x1b[?69h\x1b[3;6s\x1b[?69s\x1b[?69l\x1b[?69r");
ok(xmEq(xm2, [true, 2, 5]) && ask(xm2, "\x1b[?69$p") === "\x1b[?69;1$y",
  "XTRESTORE ?69: enable+margins restored after ?69l");
// save enabled full-width, narrow, restore: full-width enabled
const xm3 = createTerm(10, 6);
feedTerm(xm3, "\x1b[?69h\x1b[?69s\x1b[3;6s\x1b[?69r");
ok(xmEq(xm3, [true, 0, 9]),
  "XTRESTORE ?69: saved full-width enabled restored over narrow");
// save disabled, narrow, restore: disabled + full width
const xm4 = createTerm(10, 6);
feedTerm(xm4, "\x1b[?69s\x1b[?69h\x1b[3;6s\x1b[?69r");
ok(xmEq(xm4, [false, 0, 9]) && ask(xm4, "\x1b[?69$p") === "\x1b[?69;2$y",
  "XTRESTORE ?69: saved disabled restored, full width");
// unsaved restore is a no-op: margins and cursor untouched
const xm5 = createTerm(10, 6);
feedTerm(xm5, "\x1b[?69h\x1b[3;6s\x1b[2;4H\x1b[?69r");
ok(xmEq(xm5, [true, 2, 5]) && xm5.row === 1 && xm5.col === 3,
  "XTRESTORE ?69: never saved, no-op incl cursor");
// batch save/restore with another mode, no crosstalk either way
const xm6 = createTerm(10, 6);
feedTerm(xm6, "\x1b[?69h\x1b[3;6s\x1b[?25l\x1b[?69;25s\x1b[2;9s\x1b[?25h\x1b[?69;25r");
ok(xmEq(xm6, [true, 2, 5]) && xm6.modes.cursorVisible === false,
  "XTRESTORE ?69;25: batch restores margins and cursor visibility");
feedTerm(xm6, "\x1b[2;9s\x1b[?25h\x1b[?69r");
ok(xmEq(xm6, [true, 2, 5]) && xm6.modes.cursorVisible === true,
  "XTRESTORE ?69 alone: ?25 slot not applied");
feedTerm(xm6, "\x1b[2;9s\x1b[?25r");
ok(xmEq(xm6, [true, 1, 8]) && xm6.modes.cursorVisible === false,
  "XTRESTORE ?25 alone: margins not touched");
// batch with origin ?6, both parameter orders converge:
// origin on, margins back, home region top + restored left
for (const order of ["6;69", "69;6"]) {
  const xmO = createTerm(10, 6);
  feedTerm(xmO, "\x1b[2;4r\x1b[?69h\x1b[3;6s\x1b[?6h\x1b[?6;69s"
    + `\x1b[?6l\x1b[2;9s\x1b[?${order}r`);
  ok(xmEq(xmO, [true, 2, 5]) && xmO.originMode
    && xmO.row === 1 && xmO.col === 2,
    `XTRESTORE ?${order}: origin+margins restored, home to left margin`);
}
// writing and motion follow the restored margins
const xm7 = createTerm(10, 6);
feedTerm(xm7, "\x1b[?69h\x1b[3;6s\x1b[?69s\x1b[?69l\x1b[?69r\x1b[1;3HabcdZ");
ok(termText(xm7) === "  abcd\n  Z",
  "XTRESTORE ?69: autowrap at restored right margin to left margin");
feedTerm(xm7, "\x1b[1;3H\x1b[99C");
ok(xm7.col === 5, "XTRESTORE ?69: CUF stops at restored right margin");
feedTerm(xm7, "\r");
ok(xm7.col === 2, "XTRESTORE ?69: CR returns to restored left margin");
ok(dq(xm7, "s") === "\x1bP1$r3;6s\x1b\\",
  "XTRESTORE ?69: DECRQSS s reports restored margins");
// restore homes and clears wrap-pending like ?69/DECSLRM,
// even when the restored state equals the current one
const xm8 = createTerm(10, 6);
feedTerm(xm8, "\x1b[?69h\x1b[3;6s\x1b[?69s\x1b[1;3Habcd\x1b[?69r");
ok(xmEq(xm8, [true, 2, 5]) && !xm8.wrapPending
  && xm8.row === 0 && xm8.col === 0,
  "XTRESTORE ?69: unchanged state still homes, pending cleared");
// slot not consumed; re-save overwrites
const xm9 = createTerm(10, 6);
feedTerm(xm9, "\x1b[?69h\x1b[3;6s\x1b[?69s\x1b[2;9s\x1b[?69r\x1b[2;9s\x1b[?69r");
ok(xmEq(xm9, [true, 2, 5]), "XTRESTORE ?69: slot kept, restore twice");
feedTerm(xm9, "\x1b[4;8s\x1b[?69s\x1b[2;9s\x1b[?69r");
ok(xmEq(xm9, [true, 3, 7]), "XTSAVE ?69: re-save overwrites saved margins");
// resize: saved pair clamps in the DECSC caliber
const xmR = createTerm(10, 6);
feedTerm(xmR, "\x1b[?69h\x1b[3;9s\x1b[?69s");
resizeTerm(xmR, 6, 6);
feedTerm(xmR, "\x1b[?69l\x1b[?69r");
ok(xmEq(xmR, [true, 2, 5]),
  "XTRESTORE ?69: resize narrower clamps saved margins");
resizeTerm(xmR, 10, 6);
feedTerm(xmR, "\x1b[?69l\x1b[?69r");
ok(xmEq(xmR, [true, 2, 5]),
  "XTRESTORE ?69: widening back does not un-clamp saved margins");
const xmR2 = createTerm(10, 6);
feedTerm(xmR2, "\x1b[?69h\x1b[?69s");
resizeTerm(xmR2, 20, 6);
feedTerm(xmR2, "\x1b[3;6s\x1b[?69r");
ok(xmEq(xmR2, [true, 0, 9]),
  "XTRESTORE ?69: saved full-width right not stretched by widen");
const xmR3 = createTerm(10, 6);
feedTerm(xmR3, "\x1b[?69s");
resizeTerm(xmR3, 20, 6);
feedTerm(xmR3, "\x1b[?69h\x1b[3;6s\x1b[?69r");
ok(xmEq(xmR3, [false, 0, 19]),
  "XTRESTORE ?69: saved disabled restores current full width");
// DECSTR keeps the slot (saved modes survive it), RIS clears
const xmS = createTerm(10, 6);
feedTerm(xmS, "\x1b[?69h\x1b[3;6s\x1b[?69s\x1b[!p\x1b[?69r");
ok(xmEq(xmS, [true, 2, 5]),
  "XTRESTORE ?69: DECSTR keeps saved margins slot");
const xmS2 = createTerm(10, 6);
feedTerm(xmS2, "\x1b[?69h\x1b[3;6s\x1b[?69s\x1bc\x1b[?69r");
ok(xmEq(xmS2, [false, 0, 9]),
  "XTRESTORE ?69: RIS clears saved margins slot, restore no-op");
// slot is terminal-global: restore applies to active buffer,
// stashed buffer margins untouched (both directions)
const xmA = createTerm(10, 6);
feedTerm(xmA, "\x1b[?69h\x1b[3;6s\x1b[?69s\x1b[2;9s\x1b[?1049h\x1b[?69r");
ok(xmEq(xmA, [true, 2, 5]),
  "XTRESTORE ?69: saved in main, restored into fresh alt");
feedTerm(xmA, "\x1b[?1049l");
ok(xmEq(xmA, [true, 1, 8]),
  "XTRESTORE ?69: alt restore leaves stashed main margins untouched");
const xmA2 = createTerm(10, 6);
feedTerm(xmA2, "\x1b[?47h\x1b[?69h\x1b[4;8s\x1b[?69s\x1b[2;5s\x1b[?47l\x1b[?69r");
ok(xmEq(xmA2, [true, 3, 7]),
  "XTRESTORE ?69: saved in alt, restored into main");
feedTerm(xmA2, "\x1b[?47h");
ok(xmEq(xmA2, [true, 1, 4]),
  "XTRESTORE ?69: main restore leaves 47-saved alt margins untouched");
// split across chunks, duplicate and empty parameters
const xmC = createTerm(10, 6);
feedTerm(xmC, "\x1b[?69h\x1b[3;6s\x1b[?6");
feedTerm(xmC, "9s\x1b[?69l\x1b[?6");
feedTerm(xmC, "9r");
ok(xmEq(xmC, [true, 2, 5]),
  "XTRESTORE ?69: save/restore split across chunks applies whole");
feedTerm(xmC, "\x1b[2;9s\x1b[?69;69r");
ok(xmEq(xmC, [true, 2, 5]), "XTRESTORE ?69;69: duplicate parameter idempotent");
const xmC2 = createTerm(10, 6);
feedTerm(xmC2, "\x1b[?69h\x1b[3;6s\x1b[?;69s\x1b[?69l\x1b[?;69r");
ok(xmEq(xmC2, [true, 2, 5]),
  "XTSAVE/XTRESTORE ?;69: empty parameter skipped, ?69 applies");
feedTerm(xmC2, "\x1b[2;4H\x1b[?s\x1b[?r");
ok(xmEq(xmC2, [true, 2, 5]) && xmC2.row === 1 && xmC2.col === 3,
  "XTSAVE/XTRESTORE bare CSI ?s / ?r: no-op, cursor untouched");
// per-tab isolation of the saved slot
const xmTabs = createTermTabs();
const xmTA = addTermTab(xmTabs, { cols: 10, rows: 6 });
const xmTB = addTermTab(xmTabs, { cols: 10, rows: 6 });
feedTab(xmTabs, xmTA.key, "\x1b[?69h\x1b[3;6s\x1b[?69s\x1b[?69l");
feedTab(xmTabs, xmTB.key, "\x1b[?69r");
feedTab(xmTabs, xmTA.key, "\x1b[?69r");
ok(xmEq(xmTA.term, [true, 2, 5]) && xmEq(xmTB.term, [false, 0, 9]),
  "XTRESTORE ?69: saved margins per tab isolated");

// --- synchronized output ?2026 BSU/ESU (red probe first:
// BSU held nothing, DECRQM ?2026 answered 4, XTGETTCAP
// Sync unclaimed, no timeout API, DECSTR/RIS/XTSAVE did
// not interact -- 11 red; DSR-immediate and nested-BSU
// single-ESU already green and pinned below). Contour
// vt-extensions semantics: presentation freezes at the
// BSU snapshot, the live grid keeps parsing (queries,
// OSC 52, input modes immediate), ESU presents one frame.
// Timeout 1000 ms (ghostty common limit; contour spec has
// no consensus, contour itself resumes at 150 ms -- this
// web terminal picks 1 s for websocket-split frames) and
// a 2 Mi-char volume cap both force-end + reset the mode.
// [now] is injected everywhere below: no real waiting.
const askAt = (t, s, now) => { feedTerm(t, s, now); return takeTermReplies(t); };
ok(SYNC_TIMEOUT_MS === 1000 && SYNC_MAX_CHARS === 2 * 1024 * 1024,
  "sync: timeout 1000ms + volume cap 2Mi chars exported");
// basic hold/present: text, SGR, cursor move + hide held
const sy1 = createTerm(20, 6);
feedTerm(sy1, "old", 1000);
feedTerm(sy1, "\x1b[?2026h\x1b[H\x1b[31mNEW\x1b[3;5H\x1b[?25l", 1000);
ok(termText(sy1).startsWith("old")
  && !termLines(sy1).flat().some((x) => x.style && x.style.fg)
  && termLines(sy1).flat().some((x) => x.cursor),
  "sync: BSU holds text/SGR/cursor-move/cursor-hide");
ok(syncOutputActive(sy1) && syncDeadline(sy1) === 2000,
  "sync: active, deadline = BSU + 1000ms");
feedTerm(sy1, "\x1b[?2026l", 1100);
ok(termText(sy1).startsWith("NEW")
  && termLines(sy1).flat().some((x) => x.style && x.style.fg)
  && !termLines(sy1).flat().some((x) => x.cursor)
  && !syncOutputActive(sy1) && syncDeadline(sy1) === null,
  "sync: ESU presents text/SGR/hidden cursor at once");
// DECRQM truthful in all three states
const syQ = createTerm(20, 6);
ok(askAt(syQ, "\x1b[?2026$p", 1000) === "\x1b[?2026;2$y",
  "sync: DECRQM ?2026 reset=2 by default (not 4)");
feedTerm(syQ, "\x1b[?2026h", 1000);
ok(askAt(syQ, "\x1b[?2026$p", 1000) === "\x1b[?2026;1$y",
  "sync: DECRQM ?2026 set=1 during hold");
feedTerm(syQ, "\x1b[?2026l", 1000);
ok(askAt(syQ, "\x1b[?2026$p", 1000) === "\x1b[?2026;2$y",
  "sync: DECRQM ?2026 reset=2 after ESU");
// text before BSU in the same chunk is in the snapshot,
// text after ESU in the same chunk is live; second frame
const sy2 = createTerm(20, 6);
feedTerm(sy2, "pre\x1b[?2026hHELD\x1b[?2026lpost", 1000);
ok(termText(sy2) === "preHELDpost", "sync: same-chunk pre/held/post order");
feedTerm(sy2, "\r\x1b[?2026hSECOND", 1000);
ok(termText(sy2) === "preHELDpost", "sync: second frame held");
feedTerm(sy2, "\x1b[?2026l", 1000);
ok(termText(sy2).startsWith("SECOND"), "sync: second frame presents");
// alt-screen switch inside the hold is itself held
const syA = createTerm(20, 6);
feedTerm(syA, "main", 1000);
feedTerm(syA, "\x1b[?2026;1049hALT", 1000);
ok(syA.alt && !termPresentation(syA).alt
  && termText(syA).includes("main") && !termText(syA).includes("ALT"),
  "sync: batch ?2026;1049 alt enter held, presented main");
feedTerm(syA, "\x1b[?2026l", 1000);
ok(termPresentation(syA).alt && termText(syA).includes("ALT"),
  "sync: ESU presents alt");
feedTerm(syA, "\x1b[?2026h\x1b[?1049lBACK", 1000);
ok(!syA.alt && termPresentation(syA).alt
  && termText(syA).includes("ALT"),
  "sync: alt exit inside hold held, presented alt");
feedTerm(syA, "\x1b[?2026l", 1000);
ok(termText(syA).includes("BACK") || termText(syA).includes("main"),
  "sync: ESU presents main after alt exit");
// batch order: ?1049;2026 snapshots the alt just entered
const syB = createTerm(20, 6);
feedTerm(syB, "main\x1b[?1049;2026hALT", 1000);
ok(termPresentation(syB).alt && !termText(syB).includes("main")
  && !termText(syB).includes("ALT"),
  "sync: batch ?1049;2026 snapshot is entered alt, ALT held");
feedTerm(syB, "\x1b[?2026l", 1000);
ok(termText(syB).includes("ALT"), "sync: batch-order ESU presents ALT");
// presented colors/cursor style/title frozen, live moves on
const syC = createTerm(20, 6);
feedTerm(syC, "\x1b]0;old-title\x07x", 1000);
feedTerm(syC, "\x1b[?2026h\x1b[?5h\x1b]11;#112233\x07\x1b[5 q\x1b]0;new-title\x07", 1000);
ok(termPresentation(syC).reverseVideo === false
  && termPresentation(syC).bg === TERM_BG
  && termPresentation(syC).cursorStyle === 0
  && termPresentation(syC).title === "old-title"
  && syC.reverseVideo && syC.bg === "#112233" && syC.title === "new-title",
  "sync: reverse/bg/cursor-style/title presented frozen, live updated");
feedTerm(syC, "\x1b[?2026l", 1000);
ok(termPresentation(syC).reverseVideo && termPresentation(syC).bg === "#112233"
  && termPresentation(syC).cursorStyle === 5
  && termPresentation(syC).title === "new-title",
  "sync: ESU presents colors/cursor-style/title");
// queries answer immediately during the hold, from live state
const syD = createTerm(20, 6);
feedTerm(syD, "old\x1b[?2026h\x1b[2;3H\x1b[31m\x1b[?25l", 1000);
ok(askAt(syD, "\x1b[6n", 1000) === "\x1b[2;3R",
  "sync: DSR immediate during hold, live cursor");
ok(askAt(syD, "\x1b[c\x1b[?2026$p\x1b[?25$p", 1000)
  === "\x1b[?62;22c\x1b[?2026;1$y\x1b[?25;2$y",
  "sync: DA + DECRQM immediate during hold, live modes");
ok(askAt(syD, "\x1bP$qm\x1b\\", 1000) === "\x1bP1$r0;31m\x1b\\",
  "sync: DECRQSS immediate during hold, live SGR");
ok(askAt(syD, `\x1bP+q${hx("Sync")}\x1b\\`, 1000)
  === `\x1bP1+r${hx("Sync")}=${hx("\x1b[?2026%?%p1%{1}%-%tl%eh%;")}\x1b\\`,
  "sync: XTGETTCAP Sync tmux terminfo value during hold");
feedTerm(syD, "\x1b[?2026l", 1000);
ok(termText(syD).startsWith("old"), "sync: queries during hold print nothing");
// OSC 52 side effect immediate; snapshot text is a copy
// (combining char mutating the live cell cannot leak in)
const syE = createTerm(20, 6);
feedTerm(syE, "e", 1000);
feedTerm(syE, "\x1b[?2026h\u0301\x1b]52;c;aGk=\x07", 1000);
ok(termText(syE) === "e" && takeTermClipboard(syE).join() === "hi",
  "sync: OSC52 queued immediately, combining char held");
feedTerm(syE, "\x1b[?2026l", 1000);
ok(termText(syE) === "e\u0301", "sync: ESU presents combined char");
// input modes live during hold
const syF = createTerm(20, 6);
feedTerm(syF, "old\x1b[?2026h\x1b[?1000;1006;1004;2004h", 1000);
ok(mouseTracking(syF) && focusEvent(syF, true) === "\x1b[I"
  && pasteText(syF, "x") === "\x1b[200~x\x1b[201~"
  && termText(syF) === "old",
  "sync: mouse/focus/bracketed-paste live during hold");
feedTerm(syF, "\x1b[?2026l", 1000);
// nested BSU: no count, deadline not extended, one ESU ends
const syG = createTerm(20, 6);
feedTerm(syG, "a\x1b[?2026h", 1000);
feedTerm(syG, "\x1b[?2026hB", 1500);
ok(syncDeadline(syG) === 2000, "sync: nested BSU does not extend deadline");
feedTerm(syG, "\x1b[?2026lC", 1600);
ok(!syncOutputActive(syG) && termText(syG) === "aBC",
  "sync: nested BSU, single ESU ends (boolean mode)");
// ESU without BSU / duplicate ESU: no-op
const syH = createTerm(20, 6);
feedTerm(syH, "\x1b[?2026l\x1b[?2026lx", 1000);
ok(termText(syH) === "x" && !syncOutputActive(syH),
  "sync: ESU without BSU no-op");
// split at every chunk boundary: held until ESU completes
const sySrc = "\x1b[?2026h\rNEW\x1b[?2026l";
let sySplitOk = true;
for (let cut = 1; cut < sySrc.length; cut++) {
  const t = createTerm(20, 6);
  feedTerm(t, "old", 1000);
  feedTerm(t, sySrc.slice(0, cut), 1000);
  if (!termText(t).startsWith("old")) sySplitOk = false;
  feedTerm(t, sySrc.slice(cut), 1000);
  if (!termText(t).startsWith("NEW")) sySplitOk = false;
}
ok(sySplitOk, "sync: BSU/ESU split at every chunk boundary");
// timeout: expire before/at deadline, mode reset, late ESU no-op
const syT = createTerm(20, 6);
feedTerm(syT, "old\x1b[?2026h\x1b[Hnew", 1000);
ok(expireSyncOutput(syT, 1999) === false && termText(syT).startsWith("old"),
  "sync: expire before deadline keeps hold");
ok(expireSyncOutput(syT, 2000) === true && termText(syT).startsWith("new"),
  "sync: expire at deadline flushes frame");
ok(expireSyncOutput(syT, 3000) === false
  && askAt(syT, "\x1b[?2026$p", 3000) === "\x1b[?2026;2$y",
  "sync: after timeout mode reset, DECRQM consistent");
feedTerm(syT, "\x1b[?2026lmore", 3000);
ok(termText(syT).includes("more"), "sync: late ESU after timeout no-op, live");
// feed past deadline auto-expires even without the timer
const syT2 = createTerm(20, 6);
feedTerm(syT2, "old\x1b[?2026h\x1b[Hnew", 1000);
feedTerm(syT2, "!", 2500);
ok(!syncOutputActive(syT2) && termText(syT2).startsWith("new!"),
  "sync: feed past deadline auto-flushes, chunk live");
// stale expire never ends a later frame early
const syT3 = createTerm(20, 6);
feedTerm(syT3, "a\x1b[?2026hB", 1000);
expireSyncOutput(syT3, 2000);
feedTerm(syT3, "\x1b[?2026hC", 5000);
ok(expireSyncOutput(syT3, 2000) === false && syncOutputActive(syT3)
  && termText(syT3) === "aB",
  "sync: stale expire does not end later hold");
// volume cap: at cap held, past cap force-end + present
const syV = createTerm(20, 6);
feedTerm(syV, "old\x1b[?2026h\x1b[Hnew", 1000);
const syHead = "old\x1b[?2026h\x1b[Hnew".length;
feedTerm(syV, "\x07".repeat(SYNC_MAX_CHARS - syHead), 1000);
ok(syncOutputActive(syV) && termText(syV).startsWith("old"),
  "sync: at volume cap still held");
feedTerm(syV, "\x07", 1000);
ok(!syncOutputActive(syV) && termText(syV).startsWith("new")
  && askAt(syV, "\x1b[?2026$p", 1000) === "\x1b[?2026;2$y",
  "sync: past volume cap force-ends, presents, mode reset");
// resize: same-size keeps, geometry change breaks + presents
const syR = createTerm(20, 6);
feedTerm(syR, "old\x1b[?2026h\x1b[Hnew", 1000);
resizeTerm(syR, 20, 6);
ok(syncOutputActive(syR) && termText(syR).startsWith("old"),
  "sync: same-size resize keeps hold");
resizeTerm(syR, 30, 6);
ok(!syncOutputActive(syR) && termText(syR).startsWith("new")
  && askAt(syR, "\x1b[?2026$p", 1000) === "\x1b[?2026;2$y",
  "sync: cols resize breaks hold, presents, mode reset");
const syR2 = createTerm(20, 6);
feedTerm(syR2, "old\x1b[?2026h\x1b[Hnew", 1000);
resizeTerm(syR2, 20, 10);
ok(!syncOutputActive(syR2) && termText(syR2).startsWith("new"),
  "sync: rows-only resize breaks hold");
// DECSTR ends hold; saved ?2026 slot survives it
const syS = createTerm(20, 6);
feedTerm(syS, "old\x1b[?2026h\x1b[?2026s\x1b[Hnew\x1b[!p", 1000);
ok(!syncOutputActive(syS) && termText(syS).startsWith("new")
  && askAt(syS, "\x1b[?2026$p", 1000) === "\x1b[?2026;2$y",
  "sync: DECSTR ends hold, presents, mode reset");
feedTerm(syS, "\x1b[?2026r\x1b[Hheld", 1000);
ok(syncOutputActive(syS) && termText(syS).startsWith("new"),
  "sync: DECSTR kept saved slot, XTRESTORE re-enters hold");
feedTerm(syS, "\x1b[?2026l", 1000);
ok(termText(syS).startsWith("held"), "sync: ESU after DECSTR-restore presents");
// RIS ends hold, reset screen presents, saved slot cleared
const syS2 = createTerm(20, 6);
feedTerm(syS2, "old\x1b[?2026h\x1b[?2026s\x1b[Hnew\x1bc", 1000);
ok(!syncOutputActive(syS2) && !termText(syS2).includes("old")
  && askAt(syS2, "\x1b[?2026$p", 1000) === "\x1b[?2026;2$y",
  "sync: RIS ends hold, reset screen shown, mode reset");
feedTerm(syS2, "\x1b[?2026rX", 1000);
ok(!syncOutputActive(syS2) && termText(syS2).includes("X"),
  "sync: RIS cleared saved slot, restore no-op");
// XTSAVE/XTRESTORE ?2026 both directions
const syX = createTerm(20, 6);
feedTerm(syX, "old\x1b[?2026s\x1b[?2026h\x1b[Hnew", 1000);
feedTerm(syX, "\x1b[?2026r", 1000);
ok(!syncOutputActive(syX) && termText(syX).startsWith("new"),
  "sync: XTRESTORE saved-reset ends hold like ESU");
feedTerm(syX, "\x1b[?2026h\x1b[?2026s\x1b[?2026l\x1b[Hnext", 1000);
feedTerm(syX, "\x1b[?2026r\x1b[Hheld2", 1000);
ok(syncOutputActive(syX) && termText(syX).startsWith("next"),
  "sync: XTRESTORE saved-set begins fresh hold");
feedTerm(syX, "\x1b[?2026l", 1000);
ok(termText(syX).startsWith("held2"), "sync: ESU after XTRESTORE presents");
// presented scroll: user scrolls snapshot, adopted on ESU
// when the buffer never switched; discarded when it did
const syP = createTerm(20, 6);
syP.scrollTop = 123;
feedTerm(syP, "old\x1b[?2026hnew", 1000);
setPresentedScrollTop(syP, 456);
ok(presentedScrollTop(syP) === 456 && syP.scrollTop === 123,
  "sync: presented scroll kept on snapshot, live untouched");
feedTerm(syP, "\x1b[?2026l", 1000);
ok(presentedScrollTop(syP) === 456 && syP.scrollTop === 456,
  "sync: ESU adopts presented scroll, same buffer");
const syP2 = createTerm(20, 6);
syP2.scrollTop = 123;
feedTerm(syP2, "old\x1b[?2026h\x1b[?1049hALT", 1000);
setPresentedScrollTop(syP2, 456);
feedTerm(syP2, "\x1b[?2026l", 1000);
ok(syP2.alt && syP2.scrollTop !== 456,
  "sync: ESU after alt switch discards snapshot scroll");
// per-tab isolation: one tab held, the other live; expire own only
const syTabs = createTermTabs();
const syTA = addTermTab(syTabs, { cols: 20, rows: 6 });
const syTB = addTermTab(syTabs, { cols: 20, rows: 6 });
feedTab(syTabs, syTA.key, "A-old\x1b[?2026h\x1b[H A-new", 1000);
feedTab(syTabs, syTB.key, "B-live", 1000);
ok(termText(syTA.term).startsWith("A-old")
  && termText(syTB.term).includes("B-live")
  && syncOutputActive(syTA.term) && !syncOutputActive(syTB.term),
  "sync: per-tab isolation, other tab live");
ok(expireSyncOutput(syTA.term, 2000) && termText(syTA.term).includes("A-new")
  && termText(syTB.term).includes("B-live"),
  "sync: per-tab expire flushes own tab only");
// XTGETTCAP Sync claimed outside a hold too, exact value
ok(xq(dx, ["Sync"])
  === `\x1bP1+r${hx("Sync")}=${hx("\x1b[?2026%?%p1%{1}%-%tl%eh%;")}\x1b\\`,
  "XTGETTCAP Sync terminfo value (tmux form)");

// @mention uri construction (P0 2026-12-29): fs/find relative
// path + location.directory -> absolute file:// URI, original
// serverFileURL caliber; bare file:relative resolved at "/".
const mf = (path, directory = "/tmp/ws") =>
  mentionFile({ path, directory }, "look @" + path + " please");
ok(mf("hello.txt").uri === "file:///tmp/ws/hello.txt", "mention root uri");
ok(mf("sub/nested.txt").uri === "file:///tmp/ws/sub/nested.txt", "mention subdir uri");
ok(mf("sp ace.txt").uri === "file:///tmp/ws/sp%20ace.txt", "mention space encoded");
ok(mf("中文.txt").uri === "file:///tmp/ws/%E4%B8%AD%E6%96%87.txt", "mention chinese encoded");
ok(mf("a#b?c%d.txt").uri === "file:///tmp/ws/a%23b%3Fc%25d.txt", "mention #?% encoded not truncated");
ok(mf("%41.txt").uri === "file:///tmp/ws/%2541.txt", "mention literal %41 stays literal");
ok(mf("hello.txt", "/tmp/ws/").uri === "file:///tmp/ws/hello.txt", "mention trailing slash root");
ok(mf("hello.txt", "/").uri === "file:///hello.txt", "mention fs root workspace");
ok(mf("hello.txt").name === "hello.txt"
  && mf("hello.txt").mention.start === 5 && mf("hello.txt").mention.end === 15
  && mf("hello.txt").mention.text === "@hello.txt", "mention name+range");
ok(mentionFile({ path: "hello.txt", directory: "" }, "@hello.txt") === null,
  "mention relative without root unresolvable");
ok(mentionFile("hello.txt", "@hello.txt") === null, "mention legacy string unresolvable");
ok(mentionFiles([{ path: "a.txt", directory: "/w" }, { path: "b.txt", directory: "" }], "@a.txt @b.txt").error === "b.txt",
  "mentionFiles surfaces first unresolvable");
ok(mentionFiles([], "hi").files.length === 0, "mentionFiles empty");
ok(mf("/elsewhere/x.txt", "").uri === "file:///elsewhere/x.txt", "mention absolute path passthrough");
ok(joinServerPath("/tmp/ws", "./sub/../hello.txt") === "/tmp/ws/hello.txt", "joinServerPath dot segments");
ok(serverFileURL("C:\\ws\\a b.txt").href === "file:///C:/ws/a%20b.txt", "serverFileURL windows drive");
ok(serverFileURL("\\\\host\\share\\a.txt").href === "file://host/share/a.txt", "serverFileURL UNC");
ok(mergeMentioned([{ path: "a.txt", directory: "/w" }],
    [{ path: "a.txt", directory: "/w" }, { path: "b.txt", directory: "/w" }]).length === 2,
  "mergeMentioned restore dedupes, keeps in-flight picks");
ok(mergeMentioned([{ path: "a.txt", directory: "/w" }], [])[0].path === "a.txt",
  "mergeMentioned restores sent chips");

// --- SGR rendition attributes: inverse / strikethrough /
// overline / blink / conceal (red probe first: all five
// swallowed by the parser, styleCss emitted nothing for
// them, DECRQSS m reported plain 0m -- 8 failures; the
// old "not claimed" DECRQSS assertion above is repinned
// to the new truth) ---
const atCss = (seq, opts) => {
  const t = createTerm(80, 24); feedTerm(t, seq + "X");
  return styleCss(termLines(t)[0][0].style, opts);
};
// inverse: default/explicit/one-sided swaps
ok(atCss("\x1b[7m")?.color === TERM_BG
  && atCss("\x1b[7m")?.backgroundColor === TERM_FG,
  "inverse: default fg/bg swap");
ok(atCss("\x1b[31;42;7m")?.color === color256(2)
  && atCss("\x1b[31;42;7m")?.backgroundColor === color256(1),
  "inverse: explicit fg/bg swap");
ok(atCss("\x1b[31;7m")?.color === TERM_BG
  && atCss("\x1b[31;7m")?.backgroundColor === color256(1)
  && atCss("\x1b[42;7m")?.color === color256(2)
  && atCss("\x1b[42;7m")?.backgroundColor === TERM_FG,
  "inverse: one-sided color swaps against opposite default");
ok(atCss("\x1b[7m", { fg: "#112233", bg: "#445566" })?.color === "#445566"
  && atCss("\x1b[7m", { fg: "#112233", bg: "#445566" })?.backgroundColor === "#112233",
  "inverse: resolves against presented OSC defaults, not constants");
// inverse x DECSCNM ?5: XOR composition
ok(atCss("\x1b[7m", { reverseVideo: true })?.color === undefined
  && atCss("\x1b[7m", { reverseVideo: true })?.backgroundColor === undefined,
  "inverse+?5: cancel, cell paints as normal default");
ok(atCss("\x1b[31;42m", { reverseVideo: true })?.color === color256(2)
  && atCss("\x1b[31;42;7m", { reverseVideo: true })?.color === color256(1)
  && atCss("\x1b[31;42;7m", { reverseVideo: true })?.backgroundColor === color256(2),
  "inverse+?5: explicit colors XOR (plain swaps, inverse un-swaps)");
// underline color is not swapped by inverse
ok(atCss("\x1b[4;58;5;196;7m")?.textDecorationColor === color256(196)
  && atCss("\x1b[4;58;5;196;7m")?.color === TERM_BG,
  "inverse: SGR 58 underline color unswapped");
// off codes and batch order
const atOff = createTerm(80, 24);
feedTerm(atOff, "\x1b[7mA\x1b[27mB\x1b[9mC\x1b[29mD\x1b[53mE\x1b[55mF");
ok(termLines(atOff)[0].slice(0, 6).map((s) => s.text).join("|") === "A|B|C|D|E|F"
  && styleCss(termLines(atOff)[0][0].style)?.backgroundColor === TERM_FG
  && styleCss(termLines(atOff)[0][1].style) === undefined
  && styleCss(termLines(atOff)[0][3].style) === undefined
  && styleCss(termLines(atOff)[0][5].style) === undefined,
  "27/29/55: each off code clears only its attribute");
ok(atCss("\x1b[7;27m") === undefined && atCss("\x1b[27;7m")?.color === TERM_BG
  && atCss("\x1b[0;7m")?.color === TERM_BG && atCss("\x1b[7;0m") === undefined,
  "inverse: batch order honored, SGR 0 in batch clears");
// strike / overline compose with underline style+color
ok(atCss("\x1b[9m")?.textDecoration === "line-through"
  && atCss("\x1b[53m")?.textDecoration === "overline",
  "strike/overline: render alone");
const atCombo = atCss("\x1b[4:3;58;5;196;9;53m");
ok(atCombo?.textDecoration === "underline line-through overline"
  && atCombo?.textDecorationStyle === "wavy"
  && atCombo?.textDecorationColor === color256(196),
  "decorations stack: underline style/color not displaced");
ok(atCss("\x1b[4;9;53;24m")?.textDecoration === "line-through overline"
  && atCss("\x1b[4;9;53;29m")?.textDecoration === "underline overline"
  && atCss("\x1b[4;9;53;55m")?.textDecoration === "underline line-through",
  "24/29/55: clear own line, siblings stay");
ok(atCss("\x1b[9;58;5;196m")?.textDecorationColor === undefined,
  "strike alone: retained 58 color does not leak onto it");
// blink slow/fast/off, replace semantics
ok(atCss("\x1b[5m")?.animationName === "cxu-term-blink"
  && atCss("\x1b[5m")?.animationDuration === "0.5s"
  && atCss("\x1b[5m")?.animationDirection === "alternate"
  && atCss("\x1b[5m")?.animationIterationCount === "infinite",
  "blink slow: 1s period stepped animation");
ok(atCss("\x1b[6m")?.animationDuration === "0.17s"
  && atCss("\x1b[5;6m")?.animationDuration === "0.17s"
  && atCss("\x1b[6;5m")?.animationDuration === "0.5s",
  "blink fast: 0.34s period, 5/6 replace each other");
ok(atCss("\x1b[5;25m") === undefined && atCss("\x1b[6;25m") === undefined,
  "blink: 25 clears slow and fast");
const termCss = readFileSync(new URL("./src/styles.css", import.meta.url), "utf8");
ok(termCss.includes("@keyframes cxu-term-blink{to{color:transparent}}")
  && /prefers-reduced-motion: reduce\)\{pre\.term span\{animation:none!important\}\}/
    .test(termCss),
  "blink: keyframes hide fg only, reduced-motion disables");
// conceal: transparent glyphs, text and bg retained
const atHide = createTerm(80, 24);
feedTerm(atHide, "\x1b[8msecret\x1b[28m shown");
ok(termText(atHide) === "secret shown"
  && styleCss(termLines(atHide)[0][0].style)?.color === "transparent"
  && styleCss(termLines(atHide)[0][1].style) === undefined,
  "conceal: text retained in spans, 28 reveals");
ok(atCss("\x1b[42;8m")?.backgroundColor === color256(2)
  && atCss("\x1b[42;8m")?.color === "transparent"
  && atCss("\x1b[4;58;5;196;8m")?.textDecorationColor === "transparent",
  "conceal: bg paints, decoration transparent too");
ok(atCss("\x1b[7;8m")?.backgroundColor === TERM_FG
  && atCss("\x1b[7;8m")?.color === "transparent",
  "conceal+inverse: swapped bg shows, glyph hidden");
// SGR 0 / 22 / 24 scope
ok(atCss("\x1b[5;7;8;9;53;0m") === undefined
  && atCss("\x1b[1;2;5;7;8;9;53;22m")?.fontWeight === undefined
  && atCss("\x1b[1;2;5;7;8;9;53;22m")?.backgroundColor === TERM_FG
  && atCss("\x1b[1;2;5;7;8;9;53;22m")?.animationName === "cxu-term-blink",
  "SGR 0 clears all five; 22 clears bold/dim only");
// DECSC/DECRC, DECSTR, RIS
const atSave = createTerm(80, 24);
feedTerm(atSave, "\x1b[6;7;9;53m\x1b7\x1b[0mA\x1b8B");
ok(dq(atSave, "m") === "\x1bP1$r0;6;7;9;53m\x1b\\"
  && styleCss(termLines(atSave)[0].find((s) => s.text === "B").style)
    ?.textDecoration === "line-through overline",
  "attributes: DECSC/DECRC saves and restores");
feedTerm(atSave, "\x1b[!p");
ok(dq(atSave, "m") === "\x1bP1$r0m\x1b\\", "attributes: DECSTR resets");
feedTerm(atSave, "\x1b[5;7;8;9;53m\x1bc");
ok(dq(atSave, "m") === "\x1bP1$r0m\x1b\\", "attributes: RIS resets");
// alt/main: cells never mix, rendition is terminal-global
const atAlt = createTerm(80, 24);
feedTerm(atAlt, "main\x1b[?47h\x1b[7;9mALT\x1b[?47l");
ok(termText(atAlt) === "main"
  && dq(atAlt, "m") === "\x1bP1$r0;7;9m\x1b\\",
  "attributes: alt cells gone on exit, rendition global like fg");
feedTerm(atAlt, "\x1b[0m\x1b[?1049h\x1b[7;9mALT\x1b[?1049l");
ok(termText(atAlt) === "main" && dq(atAlt, "m") === "\x1bP1$r0m\x1b\\",
  "attributes: 1049 exit restores pre-alt rendition (DECSC slot)");
feedTerm(atAlt, "\r\x1b[0mback");
ok(styleCss(termLines(atAlt)[0][0].style) === undefined,
  "attributes: main cells unstyled after reset");
// DECRQSS m: full matrix, replayable order
const atDq = createTerm(80, 24);
feedTerm(atDq, "\x1b[1;4:3;6;7;8;9;53;58;5;196;31;42m");
ok(dq(atDq, "m") === "\x1bP1$r0;1;4:3;6;7;8;9;53;58;5;196;31;42m\x1b\\",
  "DECRQSS m: all attributes numeric order with colors");
feedTerm(atDq, "\x1b[25;27;28;29;55m");
ok(dq(atDq, "m") === "\x1bP1$r0;1;4:3;58;5;196;31;42m\x1b\\",
  "DECRQSS m: off codes drop their attributes");
feedTerm(atDq, "\x1b[0;10;11;20;26;50;51;52;54m");
ok(dq(atDq, "m") === "\x1bP1$r0;11;20m\x1b\\",
  "DECRQSS m: font/fraktur reported, 50/54 cleared theirs");
// XTGETTCAP: terminfo names claimed, overline none exists
for (const [cap, val] of [["rev", "\x1b[7m"], ["blink", "\x1b[5m"],
    ["invis", "\x1b[8m"], ["smxx", "\x1b[9m"], ["rmxx", "\x1b[29m"]]) {
  ok(xq(dx, [cap]) === `\x1bP1+r${hx(cap)}=${hx(val)}\x1b\\`,
    `XTGETTCAP ${cap} terminfo value`);
}
for (const cap of ["Smol", "Rmol", "Smxx", "Rmxx"]) {
  ok(xq(dx, [cap]) === "\x1bP0+r\x1b\\", `XTGETTCAP ${cap}: not claimed`);
}
// trailing decorated/inverse blanks paint, plain trim
const atTrail = createTerm(20, 4);
feedTerm(atTrail, "\x1b[7mAB   \x1b[0m\r\n\x1b[9mCD   \x1b[0m\r\nplain   \r\nx");
ok(termLines(atTrail)[0][0].text === "AB   "
  && termLines(atTrail)[1][0].text === "CD   "
  && termLines(atTrail)[2][0].text === "plain",
  "trailing inverse/strike blanks kept, plain trimmed");
// ?2026 snapshot carries the new attributes; queries live
const atSync = createTerm(20, 4);
feedTerm(atSync, "\x1b[7mold\x1b[?2026h\r\x1b[0;9mnew", 1000);
ok(termLines(atSync)[0][0].text === "old"
  && styleCss(termLines(atSync)[0][0].style)?.backgroundColor === TERM_FG
  && dq(atSync, "m") === "\x1bP1$r0;9m\x1b\\",
  "sync: snapshot keeps inverse frame, DECRQSS reports live strike");
feedTerm(atSync, "\x1b[?2026l", 1000);
ok(termLines(atSync)[0][0].text === "new"
  && styleCss(termLines(atSync)[0][0].style)?.textDecoration === "line-through",
  "sync: ESU presents strike frame whole");
// split across chunks; per-tab isolation
const atSplit = createTerm(80, 24);
feedTerm(atSplit, "\x1b[7;5"); feedTerm(atSplit, "3mX");
ok(styleCss(termLines(atSplit)[0][0].style)?.textDecoration === "overline"
  && styleCss(termLines(atSplit)[0][0].style)?.backgroundColor === TERM_FG,
  "attributes: SGR split across chunks applies whole");
const atTabs = createTermTabs();
const atTA = addTermTab(atTabs, { cols: 20, rows: 6 });
const atTB = addTermTab(atTabs, { cols: 20, rows: 6 });
feedTab(atTabs, atTA.key, "\x1b[7mA");
feedTab(atTabs, atTB.key, "B");
ok(styleCss(termLines(atTA.term)[0][0].style)?.backgroundColor === TERM_FG
  && styleCss(termLines(atTB.term)[0][0].style) === undefined,
  "attributes: per-tab isolation");

// --- SGR font/fraktur/proportional/framed/ideogram/script
// attributes (red probe first: 11-21/26/51/52/60-64/73/74
// all swallowed, styleCss emitted nothing, DECRQSS m
// reported plain 0m -- 12 failures; the old "unimplemented
// never reported" DECRQSS assertion above is repinned) ---
// alternate fonts 11-19: nine distinct faces, one slot,
// 10 back to primary (inherit mono, no fontFamily)
const saFonts = new Set();
for (let p = 11; p <= 19; p++) saFonts.add(atCss(`\x1b[${p}m`)?.fontFamily);
ok(saFonts.size === 9 && !saFonts.has(undefined),
  "alt fonts: 11-19 nine distinct faces");
ok(atCss("\x1b[11;19m")?.fontFamily === atCss("\x1b[19m")?.fontFamily
  && atCss("\x1b[19;11m")?.fontFamily === atCss("\x1b[11m")?.fontFamily
  && atCss("\x1b[11;10m") === undefined && atCss("\x1b[10m") === undefined,
  "alt fonts: last wins in one slot, 10 primary clears");
// fraktur 20: blackletter stack, alternative to italic,
// 23 clears both, font slot independent underneath
ok(/Unifraktur|Old English/.test(atCss("\x1b[20m")?.fontFamily || "")
  && atCss("\x1b[3;20m")?.fontStyle === undefined
  && atCss("\x1b[20;3m")?.fontFamily === undefined
  && atCss("\x1b[20;3m")?.fontStyle === "italic",
  "fraktur: renders, replaces italic and vice versa");
ok(atCss("\x1b[20;23m") === undefined && atCss("\x1b[3;23m") === undefined
  && atCss("\x1b[11;20;23m")?.fontFamily === atCss("\x1b[11m")?.fontFamily,
  "23: clears italic+fraktur, alt font underneath survives");
// 21 doubly underlined = underline enum double (4:2 state)
ok(atCss("\x1b[21m")?.textDecoration === "underline"
  && atCss("\x1b[21m")?.textDecorationStyle === "double"
  && atCss("\x1b[4;21m")?.textDecorationStyle === "double"
  && atCss("\x1b[21;4m")?.textDecorationStyle === "solid"
  && atCss("\x1b[21;24m") === undefined
  && atCss("\x1b[1;21m")?.fontWeight === 700,
  "21: double underline, 4/24 interplay, bold untouched");
// proportional spacing 26/50; font/fraktur faces win over it
ok(atCss("\x1b[26m")?.fontFamily
  && atCss("\x1b[26;50m") === undefined
  && atCss("\x1b[50;26m")?.fontFamily === atCss("\x1b[26m")?.fontFamily
  && atCss("\x1b[26;11m")?.fontFamily === atCss("\x1b[11m")?.fontFamily
  && atCss("\x1b[11;26;50m")?.fontFamily === atCss("\x1b[11m")?.fontFamily,
  "proportional: 26 on / 50 off, alt font face takes precedence");
// framed 51 / encircled 52: one slot, 54 clears either,
// overline composes, conceal hides the outline too
ok(atCss("\x1b[51m")?.outline === "1px solid currentColor"
  && atCss("\x1b[51m")?.borderRadius === undefined
  && atCss("\x1b[52m")?.outline === "1px solid currentColor"
  && atCss("\x1b[52m")?.borderRadius === "50%",
  "framed/encircled: outline, encircled rounded");
ok(atCss("\x1b[51;52m")?.borderRadius === "50%"
  && atCss("\x1b[52;51m")?.borderRadius === undefined
  && atCss("\x1b[51;54m") === undefined
  && atCss("\x1b[52;54m") === undefined
  && atCss("\x1b[51;53;54m")?.textDecoration === "overline"
  && atCss("\x1b[51;53;55m")?.outline !== undefined,
  "framed/encircled: mutually exclusive, 54/55 scope exact");
ok(atCss("\x1b[8;51m")?.color === "transparent"
  && atCss("\x1b[7;51m")?.color === TERM_BG,
  "framed: conceal/inverse compose via currentColor");
// ideogram 60-65: sides compose, replace within a side,
// independent of underline/overline, 65 clears all three
ok(atCss("\x1b[60m")?.textDecoration === "underline"
  && atCss("\x1b[61m")?.textDecorationStyle === "double"
  && atCss("\x1b[62m")?.textDecoration === "overline"
  && atCss("\x1b[63m")?.textDecoration === "overline"
  && atCss("\x1b[63m")?.textDecorationStyle === "double"
  && atCss("\x1b[64m")?.textEmphasis === "filled dot",
  "ideogram: 60-64 render under/over/stress");
ok(atCss("\x1b[60;62m")?.textDecoration === "underline overline"
  && atCss("\x1b[61;60m")?.textDecorationStyle === undefined
  && atCss("\x1b[60;61m")?.textDecorationStyle === "double"
  && atCss("\x1b[60;62;64;65m") === undefined,
  "ideogram: sides compose, within-side replace, 65 clears");
ok(atCss("\x1b[4;60;24m")?.textDecoration === "underline"
  && atCss("\x1b[53;62;55m")?.textDecoration === "overline"
  && atCss("\x1b[60;65m") === undefined
  && atCss("\x1b[4:3;61m")?.textDecorationStyle === "wavy"
  && atCss("\x1b[58;5;196;60m")?.textDecorationColor === undefined,
  "ideogram: independent of 4/53, styled underline owns style, 58 not leaked");
// superscript 73 / subscript 74: one slot, 75 clears
ok(atCss("\x1b[73m")?.verticalAlign === "super"
  && atCss("\x1b[74m")?.verticalAlign === "sub"
  && atCss("\x1b[73m")?.fontSize === "0.75em"
  && atCss("\x1b[73;74m")?.verticalAlign === "sub"
  && atCss("\x1b[74;73m")?.verticalAlign === "super"
  && atCss("\x1b[73;75m") === undefined
  && atCss("\x1b[74;75m") === undefined,
  "script: 73/74 mutually exclusive, 75 clears either");
// batch order, SGR 0 scope, reserved codes stay inert
ok(atCss("\x1b[11;20;26;51;60;73;0m") === undefined
  && atCss("\x1b[0;51m")?.outline !== undefined
  && atCss("\x1b[56;57;66;72;76m") === undefined,
  "SGR 0 clears new attributes; reserved 56/57/66/72/76 inert");
// DECRQSS m: full new matrix numeric order, replayable,
// off codes drop theirs, 21 reports as 4:2
const saDq = createTerm(80, 24);
feedTerm(saDq, "\x1b[11;20;26;51;60;62;64;73m");
ok(dq(saDq, "m") === "\x1bP1$r0;11;20;26;51;60;62;64;73m\x1b\\",
  "DECRQSS m: font/fraktur/proportional/framed/ideogram/script");
feedTerm(saDq, "\x1b[10;23;50;54;65;75m");
ok(dq(saDq, "m") === "\x1bP1$r0m\x1b\\",
  "DECRQSS m: 10/23/50/54/65/75 drop their attributes");
feedTerm(saDq, "\x1b[21;31m");
ok(dq(saDq, "m") === "\x1bP1$r0;4:2;31m\x1b\\",
  "DECRQSS m: 21 double underline reports as 4:2 with color");
// DECSC/DECRC, DECSTR, RIS, alt rendition global
const saSave = createTerm(80, 24);
feedTerm(saSave, "\x1b[12;26;52;61;74m\x1b7\x1b[0mA\x1b8B");
ok(dq(saSave, "m") === "\x1bP1$r0;12;26;52;61;74m\x1b\\"
  && styleCss(termLines(saSave)[0].find((s) => s.text === "B").style)
    ?.borderRadius === "50%",
  "new attributes: DECSC/DECRC saves and restores");
feedTerm(saSave, "\x1b[!p");
ok(dq(saSave, "m") === "\x1bP1$r0m\x1b\\", "new attributes: DECSTR resets");
feedTerm(saSave, "\x1b[20;51;73m\x1bc");
ok(dq(saSave, "m") === "\x1bP1$r0m\x1b\\", "new attributes: RIS resets");
const saAlt = createTerm(80, 24);
feedTerm(saAlt, "main\x1b[?47h\x1b[51;73mALT\x1b[?47l");
ok(termText(saAlt) === "main"
  && dq(saAlt, "m") === "\x1bP1$r0;51;73m\x1b\\",
  "new attributes: alt cells gone on exit, rendition global");
// wide char + trailing framed/ideogram blanks paint
const saWide = createTerm(20, 4);
feedTerm(saWide, "\x1b[51m\u4e2d\x1b[0m\r\n\x1b[52mAB   \x1b[0m\r\n\x1b[60mCD   \x1b[0m\r\nplain   \r\nx");
ok(termLines(saWide)[0][0].text === "\u4e2d"
  && styleCss(termLines(saWide)[0][0].style)?.outline !== undefined
  && termLines(saWide)[1][0].text === "AB   "
  && termLines(saWide)[2][0].text === "CD   "
  && termLines(saWide)[3][0].text === "plain",
  "framed wide char whole; trailing framed/ideogram blanks kept");
// split across chunks
const saSplit = createTerm(80, 24);
feedTerm(saSplit, "\x1b[5"); feedTerm(saSplit, "1;7"); feedTerm(saSplit, "3mX");
ok(styleCss(termLines(saSplit)[0][0].style)?.outline !== undefined
  && styleCss(termLines(saSplit)[0][0].style)?.verticalAlign === "super",
  "new attributes: SGR split across chunks applies whole");


// --- PTY UTF-8 split across frames / reconnect ---
// Backend chunks cut at arbitrary byte offsets (live read /
// 64KiB replay slices); a character straddling frames, a
// meta frame, or a disconnect (cursor resumes mid-character)
// must reassemble, never U+FFFD per half.
{
  const enc = new TextEncoder();
  for (const [ch, label] of [["\u00e9", "2-byte"], ["\u4e2d", "3-byte"],
      ["\u{1f600}", "4-byte"]]) {
    const b = enc.encode(ch);
    for (let i = 1; i < b.length; i++) {
      const d = createPtyDecoder();
      const f1 = parsePtyFrame(b.slice(0, i), d);
      const f2 = parsePtyFrame(b.slice(i), d);
      ok(f1.text === "" && f2.text === ch
        && f1.bytes === i && f2.bytes === b.length - i,
        `utf8 split ${label} at ${i}: held, reassembled, bytes raw`);
    }
  }
  // byte-by-byte whole string, ArrayBuffer frames included
  const whole = "a\u4e2d\u6587b\u{1f600}c";
  const wb = enc.encode(whole);
  const d1 = createPtyDecoder();
  let joined = "";
  for (let i = 0; i < wb.length; i++)
    joined += parsePtyFrame(wb.slice(i, i + 1).buffer, d1).text;
  ok(joined === whole, "utf8 split: byte-by-byte reassembles");
  // meta frame between the halves does not enter the decoder
  const d2 = createPtyDecoder();
  const cb = enc.encode("\u4e2d");
  const m1 = parsePtyFrame(cb.slice(0, 2), d2);
  const mm = parsePtyFrame(new Uint8Array([0, ...enc.encode('{"cursor":2}')]), d2);
  const m2 = parsePtyFrame(cb.slice(2), d2);
  ok(m1.text === "" && mm.kind === "meta" && mm.cursor === 2 && m2.text === "\u4e2d",
    "utf8 split: meta between halves harmless");
  // empty binary frame neither flushes nor emits
  const d3 = createPtyDecoder();
  parsePtyFrame(cb.slice(0, 1), d3);
  ok(parsePtyFrame(new Uint8Array(0), d3).text === ""
    && parsePtyFrame(cb.slice(1), d3).text === "\u4e2d",
    "utf8 split: empty frame keeps held bytes");
  // truly invalid bytes: U+FFFD, following text not swallowed
  const d4 = createPtyDecoder();
  ok(parsePtyFrame(new Uint8Array([0xff, 0xfe, 0x61]), d4).text === "\ufffd\ufffda",
    "utf8 invalid: 0xff 0xfe become FFFD, text survives");
  const d5 = createPtyDecoder();
  parsePtyFrame(new Uint8Array([0xe4, 0xb8]), d5);
  ok(parsePtyFrame(new Uint8Array([0x41]), d5).text === "\ufffdA",
    "utf8 invalid: bad continuation FFFD then ASCII");
  const d6 = createPtyDecoder();
  ok(parsePtyFrame(new Uint8Array([0xc0, 0xaf, 0x62]), d6).text === "\ufffd\ufffdb",
    "utf8 invalid: overlong sequence rejected, text survives");
  // string frames: verbatim + own byte count; a held half
  // can no longer complete, so it flushes as one FFFD first
  const d7 = createPtyDecoder();
  const sf = parsePtyFrame("\u4e2d\u6587", d7);
  ok(sf.text === "\u4e2d\u6587" && sf.bytes === 6,
    "utf8 string frame: verbatim, byte count unchanged");
  parsePtyFrame(cb.slice(0, 2), d7);
  const sf2 = parsePtyFrame("xy", d7);
  ok(sf2.text === "\ufffdxy" && sf2.bytes === 2,
    "utf8 string frame: held half flushes FFFD, bytes own only");
  // tab level: split, disconnect, reconnect same session,
  // replay resumes mid-character and completes it
  const us = createTermTabs();
  const ua = addTermTab(us); const ub = addTermTab(us);
  setTabSession(us, ua.key, { id: "pty-ua", cwd: "/w", command: "/bin/sh" });
  setTabSession(us, ub.key, { id: "pty-ub", cwd: "/w", command: "/bin/sh" });
  markTabConnected(us, ua.key); markTabConnected(us, ub.key);
  const ubytes = enc.encode("\u4e2d\u6587\u{1f600}");
  tabPtyFrame(us, ua.key, ubytes.slice(0, 4)); // 中 + 1 byte of 文
  ok(termText(ua.term).includes("\u4e2d") && !termText(ua.term).includes("\ufffd")
    && ua.cursor === 4,
    "utf8 tab: partial char held, cursor counts raw bytes");
  const uplan = planTermReconnect(us, ua.key, 1006);
  ok(uplan.action === "reconnect" && uplan.cursor === 4,
    "utf8 tab: reconnect resumes at byte cursor mid-character");
  markTabConnected(us, ua.key); // new socket, same tab/session
  tabPtyFrame(us, ua.key, new Uint8Array([0, ...enc.encode('{"cursor":4}')]));
  tabPtyFrame(us, ua.key, ubytes.slice(4));
  ok(termText(ua.term).includes("\u4e2d\u6587\u{1f600}")
    && !termText(ua.term).includes("\ufffd") && ua.cursor === ubytes.length,
    "utf8 tab: character completes across reconnect");
  // per-tab isolation: B's continuation bytes do not
  // complete A's held half, and A still completes after
  tabPtyFrame(us, ua.key, cb.slice(0, 2));
  tabPtyFrame(us, ub.key, cb.slice(2));
  ok(termText(ub.term).includes("\ufffd") && !termText(ub.term).includes("\u4e2d"),
    "utf8 tab: new tab decoder not polluted by other tab half");
  tabPtyFrame(us, ua.key, cb.slice(2));
  ok((termText(ua.term).match(/\u4e2d/g) || []).length === 2,
    "utf8 tab: first tab half still completes after isolation");
  // restart = fresh session: held half dropped, continuation
  // alone is invalid, not the old character
  tabPtyFrame(us, ua.key, cb.slice(0, 2));
  restartTermTab(us, ua.key);
  setTabSession(us, ua.key, { id: "pty-ua2", cwd: "/w", command: "/bin/sh" });
  tabPtyFrame(us, ua.key, cb.slice(2));
  ok(termText(ua.term).includes("\ufffd") && !termText(ua.term).includes("\u4e2d")
    && ua.cursor === 1,
    "utf8 tab: restart resets decoder, no stale half");
  // different session id without restart also resets
  tabPtyFrame(us, ub.key, cb.slice(0, 2));
  setTabSession(us, ub.key, { id: "pty-ub2", cwd: "/w", command: "/bin/sh" });
  const beforeB = termText(ub.term);
  tabPtyFrame(us, ub.key, cb.slice(2));
  ok(!termText(ub.term).includes("\u4e2d")
    && termText(ub.term).length > beforeB.length,
    "utf8 tab: new session id resets decoder");
  // same session id reattach keeps the held half
  tabPtyFrame(us, ub.key, cb.slice(0, 2));
  setTabSession(us, ub.key, { id: "pty-ub2", cwd: "/w", command: "/bin/sh" });
  tabPtyFrame(us, ub.key, cb.slice(2));
  ok(termText(ub.term).includes("\u4e2d"),
    "utf8 tab: same session reattach keeps held half");
  // closed tab frames drop (decoder discarded with tab)
  ok(tabPtyFrame(us, "nope", cb) === null,
    "utf8 tab: unknown tab frame dropped");
}

// --- pending permission/form resync (red probe first: fetch
// only ran on SSE reconnect behind openedOnce, select/boot
// never fetched, reconnect blind-overwrote the whole table
// with no pane sessionId check; probe 0 pass / 6 fail) ---
{
  // backend shapes: {data:[{id,sessionID,action,resources}]}
  const perms = normPendingPerms({ data: [
    { id: "p1", sessionID: "s1", action: "bash", resources: ["ls", "pwd"] },
    { id: "p2", sessionID: "s2", action: "edit", resources: [] },
    { sessionID: "s1", action: "noid" },
    "junk",
  ] }, "s1");
  ok(Object.keys(perms).length === 1 && perms.p1.sessionId === "s1",
    "pending perms: other-session and id-less rows dropped");
  ok(perms.p1.label === "bash — ls, pwd", "pending perms: action + resources label");
  ok(Object.keys(normPendingPerms({ data: [] }, "s1")).length === 0
    && Object.keys(normPendingPerms(null, "s1")).length === 0,
    "pending perms: empty/null payload, no fake cards");
  ok(normPendingPerms([{ id: "p9", permission: "external_directory" }], "s1").p9.label
    === "external_directory", "pending perms: bare array, no session field kept");
  const forms = normPendingForms({ data: [
    { id: "f1", sessionID: "s1", title: "Pick", fields: [{ name: "a" }] },
    { id: "f2", sessionID: "other", title: "Nope", fields: [] },
  ] }, "s1");
  ok(Object.keys(forms).length === 1 && forms.f1.title === "Pick"
    && forms.f1.fields[0].name === "a" && forms.f1.sessionId === "s1",
    "pending forms: shape kept, other session dropped");
  ok(Object.keys(normPendingForms({ data: [] }, "s1")).length === 0,
    "pending forms: empty payload, no fake cards");

  // tracker merge: plain resync replaces stale table
  const tr = createPendingTracker();
  let tok = tr.begin("s1");
  let merged = tr.merge(tok, "s1", { old: { id: "old" } }, { p1: { id: "p1" } });
  ok(merged.p1 && !merged.old, "pending merge: snapshot replaces stale cards");
  // answered during fetch: snapshot still has it, must not resurrect
  tok = tr.begin("s1");
  tr.note("p1", "removed");
  merged = tr.merge(tok, "s1", {}, { p1: { id: "p1" }, p2: { id: "p2" } });
  ok(!merged.p1 && merged.p2, "pending merge: answered mid-fetch not resurrected");
  // asked during fetch: snapshot lacks it, live card survives
  tok = tr.begin("s1");
  tr.note("p3", "added");
  merged = tr.merge(tok, "s1", { p3: { id: "p3", label: "live" } }, { p2: { id: "p2" } });
  ok(merged.p3.label === "live" && merged.p2, "pending merge: asked mid-fetch kept");
  // asked then answered during fetch
  tok = tr.begin("s1");
  tr.note("p4", "added"); tr.note("p4", "removed");
  merged = tr.merge(tok, "s1", {}, { p4: { id: "p4" } });
  ok(!merged.p4, "pending merge: add-then-remove mid-fetch stays gone");
  // pane switched away before snapshot lands: dropped whole
  tok = tr.begin("s1");
  ok(tr.merge(tok, "s2", {}, { p1: { id: "p1" } }) === null,
    "pending merge: pane on another session drops snapshot");
  ok(tr.merge(tok, null, {}, { p1: { id: "p1" } }) === null,
    "pending merge: pane cleared drops snapshot");
  // superseded fetch (rapid A->B, or select racing reconnect)
  const stale = tr.begin("s1");
  const fresh = tr.begin("s2");
  ok(tr.merge(stale, "s1", {}, { p1: { id: "p1" } }) === null,
    "pending merge: superseded fetch dropped");
  ok(tr.merge(fresh, "s2", {}, { p9: { id: "p9" } }).p9,
    "pending merge: newest fetch applies");
  // invalidate (session cleared) kills in-flight fetch
  const inflight = tr.begin("s2");
  tr.invalidate();
  ok(tr.merge(inflight, "s2", {}, { p9: { id: "p9" } }) === null,
    "pending merge: invalidate drops in-flight fetch");
  // per-kind isolation: perm fetch does not supersede form fetch
  const tp = createPendingTracker(), tf = createPendingTracker();
  const tokP = tp.begin("s1"), tokF = tf.begin("s1");
  tp.note("p1", "removed");
  ok(tf.merge(tokF, "s1", {}, { f1: { id: "f1" } }).f1
    && !tp.merge(tokP, "s1", {}, { p1: { id: "p1" } }).p1,
    "pending merge: perm/form trackers independent");

  // wiring: select (boot first-open + switch) and SSE
  // reconnect share loadPending; no blind overwrite remains
  const appSrc = readFileSync(new URL("./src/App.jsx", import.meta.url), "utf8");
  const selBody = appSrc.slice(appSrc.indexOf("const selectSession"),
    appSrc.indexOf("const selectedModel"));
  ok(/loadPending\(pane\.idx, id/.test(selBody),
    "pending wiring: selectSession refetches pending");
  ok(/selectSession\(panesRef\.current\[0\], first\.id\)/.test(appSrc),
    "pending wiring: boot first-open routes through selectSession");
  ok(/loadPending\(pane\.idx, pane\.sessionId\)/.test(appSrc),
    "pending wiring: SSE reconnect refetches pending");
  ok(!/updatePane\(pane\.idx, \(p\) => \(\{ \.\.\.p, perms \}\)\)/.test(appSrc)
    && !/updatePane\(pane\.idx, \(p\) => \(\{ \.\.\.p, forms \}\)\)/.test(appSrc),
    "pending wiring: no blind whole-table overwrite");
  ok((appSrc.match(/\.note\(/g) || []).length >= 6,
    "pending wiring: SSE add/done + local reply note touches");
  ok(/pendingFailed/.test(appSrc), "pending wiring: fetch failure toasts on select path");
}

// History pagination: backend cursor.next is a string on every
// non-empty page (null only when empty), so a short page must
// report hasOlder=false despite the cursor, a full page may
// have older history, and continuation keeps the page size.
{
  const page = (count, next) => ({
    data: Array.from({ length: count }, (_, i) => ({ id: "m" + (count - i) })),
    cursor: { previous: count ? "prev" : null, next },
  });
  ok(HISTORY_PAGE_SIZE === 200, "history page size 200");
  ok(historyPath("ses 1", null) === "/api/session/ses%201/message?order=desc&limit=200",
    "history first page path");
  ok(historyPath("ses1", "a+b/c=") ===
    "/api/session/ses1/message?cursor=a%2Bb%2Fc%3D&limit=200",
    "history continuation keeps limit=200 (no drop to backend default 50)");
  for (const count of [1, 3, 50, 199]) {
    const r = parseHistoryPage(page(count, "next-cursor"));
    ok(r.items.length === count && r.hasOlder === false && r.cursor === null,
      `history short page ${count} hasOlder false despite cursor.next`);
  }
  const full = parseHistoryPage(page(200, "next-cursor"));
  ok(full.hasOlder === true && full.cursor === "next-cursor",
    "history full page hasOlder true");
  ok(full.items[0].id === "m1" && full.items[199].id === "m200",
    "history page reversed to oldest-first display order");
  const empty = parseHistoryPage(page(0, null), "next-cursor");
  ok(empty.items.length === 0 && empty.hasOlder === false && empty.cursor === null,
    "history empty continuation page ends pagination");
  const exact = parseHistoryPage(page(200, "same"), "same");
  ok(exact.hasOlder === false && exact.cursor === null,
    "history repeated cursor ends pagination (no loop)");
  const noCursor = parseHistoryPage(page(200, null));
  ok(noCursor.hasOlder === false && noCursor.cursor === null,
    "history full page without cursor hasOlder false");
  const bare = parseHistoryPage([{ id: "a" }, { id: "b" }]);
  ok(bare.items[0].id === "b" && bare.hasOlder === false,
    "history bare array tolerated");
  const appSrc2 = readFileSync(new URL("./src/App.jsx", import.meta.url), "utf8");
  ok(/parseHistoryPage\(data, prevCursor\)/.test(appSrc2)
    && /historyPath\(pane\.sessionId, prevCursor\)/.test(appSrc2)
    && !/hasOlder: !!cursor/.test(appSrc2),
    "history wiring: App.jsx uses lib/history, no cursor-presence hasOlder");
}


// host metrics badge formatting (cxu SystemMetricsTopBarBadge)
ok(formatBytes(null) === "—", "hm bytes null dash");
ok(formatBytes(0) === "0 B", "hm bytes zero");
ok(formatBytes(1536) === "1.5 KB", "hm bytes kb");
ok(formatBytes(100.8 * 1024 * 1024) === "100.8 MB", "hm bytes mb");
ok(formatPercent(null) === "—" && formatPercent(52.4) === "52%", "hm percent");
ok(formatUptime(null) === "—", "hm uptime null");
ok(formatUptime(8 * 86400 + 22 * 3600) === "8天 22小时", "hm uptime days");
ok(progressColor(52) === "ok" && progressColor(65) === "warn" && progressColor(85) === "error".replace("error","bad"), "hm progress thresholds");
ok(progressColor(null) === "", "hm progress null");
ok(fpsColor(161) === "ok" && fpsColor(40) === "warn" && fpsColor(20) === "bad", "hm fps color");


// --- live delta step segmentation (connectivity scan residual 6) ---
// Backend: each step rotates assistantMessageID, text/reasoning
// ordinals restart at 0; ended carries full text. The old
// single liveText glued text/tool/text and rendered fixed
// reasoning->text->tools order with no ended reconciliation.
{
  const ev = (type, data) => classifyEvent(JSON.stringify({ type, data: { sessionID: "s", ...data } }));
  const feed = (list) => list.reduce((segs, e) => applyLiveEvent(segs, e), []);
  const shape = (segs) => segs.map((x) => x.kind + ":" + (x.kind === "tool" ? x.label : x.text)).join("|");
  const tool = (assistantMessageID, id, label) =>
    ({ ...ev("session.tool.called", { assistantMessageID, id }), toolKey: id, toolLabel: label });
  const d = ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "x" });
  ok(d.kind === "text" && d.phase === "delta" && d.assistantMessageID === "A1" && d.ordinal === 0 && d.delta === "x",
    "live classify text.delta id/ordinal/phase");
  const e1 = ev("session.text.ended", { assistantMessageID: "A1", ordinal: 0, text: "full" });
  ok(e1.kind === "text" && e1.phase === "ended" && e1.text === "full" && !e1.delta,
    "live classify text.ended full text, no delta");
  ok(ev("session.reasoning.started", { assistantMessageID: "A1", ordinal: 0 }).phase === "started",
    "live classify reasoning.started");
  const r1 = ev("session.reasoning.ended", { assistantMessageID: "A1", ordinal: 0, text: "think" });
  ok(r1.kind === "reasoning" && r1.phase === "ended" && r1.text === "think",
    "live classify reasoning.ended");
  ok(ev("session.tool.called", { assistantMessageID: "A1", id: "c1" }).assistantMessageID === "A1",
    "live classify tool assistantMessageID");
  ok(shape(feed([
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "先看" }),
    tool("A1", "c1", "bash · running"),
    ev("session.text.delta", { assistantMessageID: "A2", ordinal: 0, delta: "再看" }),
  ])) === "text:先看|tool:bash · running|text:再看", "live multi-step text/tool/text separate+ordered");
  ok(shape(feed([
    ev("session.reasoning.delta", { assistantMessageID: "A1", ordinal: 0, delta: "想" }),
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "说" }),
    tool("A1", "c1", "bash"),
    ev("session.text.delta", { assistantMessageID: "A2", ordinal: 0, delta: "结" }),
  ])) === "reasoning:想|text:说|tool:bash|text:结", "live interleave order, not fixed reasoning/text/tools");
  ok(shape(feed([
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "ab" }),
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "cd" }),
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 1, delta: "ef" }),
  ])) === "text:abcd|text:ef", "live same ordinal appends, ordinal 1 separate");
  ok(shape(feed([
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "abc" }),
    ev("session.text.ended", { assistantMessageID: "A1", ordinal: 0, text: "abcdef" }),
  ])) === "text:abcdef", "live ended fills missed delta without duplicating shown text");
  let segs = feed([ev("session.text.ended", { assistantMessageID: "A1", ordinal: 0, text: "only" })]);
  ok(shape(segs) === "text:only", "live ended alone creates segment (disconnect)");
  segs = applyLiveEvent(segs, ev("session.text.ended", { assistantMessageID: "A1", ordinal: 0, text: "only" }));
  ok(shape(segs) === "text:only" && segs.length === 1, "live ended idempotent");
  segs = applyLiveEvent(segs, ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "LATE" }));
  ok(shape(segs) === "text:only", "live late delta after ended ignored");
  ok(shape(feed([
    ev("session.text.started", { assistantMessageID: "A1", ordinal: 0 }),
    tool("A1", "c1", "bash"),
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "hi" }),
  ])) === "text:hi|tool:bash", "live started anchors order before tool");
  ok(shape(feed([
    tool("A1", "c1", "bash · running"),
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "mid" }),
    { ...ev("session.tool.success", { assistantMessageID: "A1", id: "c1" }), toolKey: "c1", toolLabel: "bash · done" },
    tool("A2", "c1", "bash · running"),
  ])) === "tool:bash · done|text:mid|tool:bash · running", "live tool updates in place, same id next step separate");
  ok(shape(feed([
    ev("session.text.delta", { delta: "one" }),
    { ...ev("session.tool.called", { id: "c9" }), toolKey: "c9", toolLabel: "bash" },
    ev("session.text.delta", { delta: "two" }),
  ])) === "text:one|tool:bash|text:two", "live legacy events without ids still separate");
  ok(shape(feed([
    ev("session.reasoning.delta", { assistantMessageID: "A1", ordinal: 0, delta: "th" }),
    ev("session.reasoning.ended", { assistantMessageID: "A1", ordinal: 0, text: "thinking" }),
  ])) === "reasoning:thinking", "live reasoning ended reconciles");
  const before = feed([ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "a" })]);
  const snapshot = JSON.stringify(before);
  applyLiveEvent(before, ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "b" }));
  ok(JSON.stringify(before) === snapshot && before.length === 1, "live input segments not mutated");
  ok(shape(feed([
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "old" }),
    ev("session.text.ended", { assistantMessageID: "A1", ordinal: 0, text: "old" }),
    ev("session.text.started", { assistantMessageID: "A1", ordinal: 0 }),
    ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "new" }),
  ])) === "text:old|text:new", "live ordinal reuse after ended starts fresh segment");
  ok(shape(feed([
    ev("session.text.delta", { delta: "one" }),
    ev("session.text.ended", { text: "one" }),
    ev("session.text.delta", { delta: "two" }),
  ])) === "text:one|text:two", "live legacy delta after ended is next block");
  ok(feed([ev("session.text.delta", { assistantMessageID: "A1", ordinal: 0, delta: "" })]).length === 0,
    "live empty delta creates no segment");
  const appSrc = readFileSync(new URL("./src/App.jsx", import.meta.url), "utf8");
  const chatSrc = readFileSync(new URL("./src/components/ChatPane.jsx", import.meta.url), "utf8");
  ok(/applyLiveEvent/.test(appSrc) && /liveSegments/.test(appSrc) && !/liveText|liveReasoning|liveTools/.test(appSrc),
    "live wiring: App segments by step, no single-string live state");
  ok(/liveSegments/.test(chatSrc) && !/liveText|liveReasoning|liveTools/.test(chatSrc),
    "live wiring: ChatPane renders segments in arrival order");
  ok((appSrc.match(/liveSegments: \[\]/g) || []).length >= 3,
    "live wiring: send/done/session-switch clear segments");
}

console.log(`cxu-web web-src tests: ${n} passed`);
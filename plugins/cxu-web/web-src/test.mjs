// Pure-logic tests migrated from the previous front-end:
// markdown, diff coloring, shape normalization, SSE classify.
import assert from "node:assert";
import { markdown, diffLines, esc } from "./src/lib/markdown.js";
import { classifyEvent, normModels, normRelay, normSession, msgParts, toolSummary } from "./src/lib/normalize.js";
import { asArray, unwrap } from "./src/lib/api.js";
import { themeById, THEMES } from "./src/lib/theme.js";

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
ok(toolSummary({ tool: "bash", state: { status: "completed", output: "ok" } }, "tool").cls === "ok", "toolSummary");
ok(classifyEvent(JSON.stringify({ type: "session.text.delta", properties: { sessionID: "s", delta: "x" } })).kind === "text", "sse text");
ok(classifyEvent(JSON.stringify({ type: "session.reasoning.delta", properties: { delta: "y" } })).kind === "reasoning", "sse reasoning");
ok(classifyEvent(JSON.stringify({ type: "session.execution.succeeded", properties: {} })).kind === "done", "sse done");
ok(classifyEvent(JSON.stringify({ type: "permission.asked", properties: { id: "1" } })).kind === "permission", "sse permission");
ok(classifyEvent("not json") === null, "sse bad json");
ok(themeById("dark").id === "codex-dark", "theme migrate dark");
ok(themeById("nope").id === "codex-dark", "theme fallback");
ok(THEMES.length >= 12, "theme list");
console.log(`cxu-web web-src tests: ${n} passed`);

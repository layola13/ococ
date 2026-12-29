// Tiny self-made markdown (escaped first), same coverage as
// the previous front-end. Pure function, unit-tested.
export const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
function mdInline(s) {
  return s
    .replace(/`([^`\n]+)`/g, "<code>$1</code>")
    .replace(/!\[([^\]]*)\]\((https?:[^)\s]+|data:image\/[^)\s]+)\)/g, '<img alt="$1" src="$2" style="max-width:100%;border-radius:8px">')
    .replace(/\[([^\]]+)\]\((https?:[^)\s]+)\)/g, '<a href="$2" target="_blank" rel="noopener noreferrer">$1</a>')
    .replace(/\*\*([^*]+)\*\*/g, "<strong>$1</strong>").replace(/__([^_]+)__/g, "<strong>$1</strong>")
    .replace(/(^|[^*])\*([^*\n]+)\*/g, "$1<em>$2</em>").replace(/~~([^~]+)~~/g, "<del>$1</del>");
}
export function markdown(src) {
  const blocks = [];
  let s = esc(src ?? "");
  s = s.replace(/```([\w+-]*)\n?([\s\S]*?)(?:```|$)/g, (m, lang, code) => {
    blocks.push("<pre><code>" + code.replace(/\n$/, "") + "</code></pre>");
    return "\u0001" + (blocks.length - 1) + "\u0002";
  });
  const lines = s.split("\n"), out = [];
  let list = null, para = [], table = [];
  const flushP = () => { if (para.length) { out.push("<p>" + mdInline(para.join("<br>")) + "</p>"); para = []; } };
  const flushL = () => { if (list) { out.push("</" + list + ">"); list = null; } };
  const flushT = () => {
    if (table.length > 1) {
      const rows = table.filter((r) => !/^\|?[\s:|-]+\|?$/.test(r));
      out.push("<table>" + rows.map((r, i) => "<tr>" + r.replace(/^\||\|$/g, "").split("|").map((c) => "<" + (i ? "td" : "th") + ">" + mdInline(c.trim()) + "</" + (i ? "td" : "th") + ">").join("") + "</tr>").join("") + "</table>");
    } else if (table.length) para.push(table[0]);
    table = [];
  };
  for (const raw of lines) {
    const line = raw.replace(/\s+$/, "");
    let m;
    if (/^\u0001\d+\u0002$/.test(line.trim())) { flushP(); flushL(); flushT(); out.push(line.trim()); continue; }
    if (/^\|.*\|$/.test(line.trim())) { flushP(); flushL(); table.push(line.trim()); continue; }
    flushT();
    if (!line.trim()) { flushP(); flushL(); continue; }
    if ((m = line.match(/^(#{1,4})\s+(.*)$/))) { flushP(); flushL(); out.push("<h" + m[1].length + ">" + mdInline(m[2]) + "</h" + m[1].length + ">"); continue; }
    if (/^\s*(-{3,}|\*{3,}|_{3,})\s*$/.test(line)) { flushP(); flushL(); out.push("<hr>"); continue; }
    if ((m = line.match(/^\s*&gt;\s?(.*)$/))) { flushP(); flushL(); out.push("<blockquote>" + mdInline(m[1]) + "</blockquote>"); continue; }
    if ((m = line.match(/^\s*[-*+]\s+(.*)$/))) { flushP(); if (list !== "ul") { flushL(); out.push("<ul>"); list = "ul"; } out.push("<li>" + mdInline(m[1]) + "</li>"); continue; }
    if ((m = line.match(/^\s*\d+[.)]\s+(.*)$/))) { flushP(); if (list !== "ol") { flushL(); out.push("<ol>"); list = "ol"; } out.push("<li>" + mdInline(m[1]) + "</li>"); continue; }
    flushL(); para.push(line);
  }
  flushP(); flushL(); flushT();
  return out.join("\n").replace(/\u0001(\d+)\u0002/g, (m, i) => blocks[+i] || "");
}
export function diffLines(diff) {
  return String(diff).split("\n").map((l) => ({
    text: l || " ",
    cls: l.startsWith("+") && !l.startsWith("+++") ? "d-add"
      : l.startsWith("-") && !l.startsWith("---") ? "d-del"
      : l.startsWith("@@") ? "d-hunk"
      : /^(diff |index |---|\+\+\+)/.test(l) ? "d-head" : "",
  }));
}

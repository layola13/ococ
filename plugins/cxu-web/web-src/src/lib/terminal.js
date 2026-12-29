// Pure terminal logic for the PTY tab: ANSI/VT parsing into a
// cell grid, SGR colors, alt-screen buffer, East Asian wide /
// emoji / zero-width character widths, keyboard mapping, and
// the /api/pty websocket frame contract. Frame contract
// mirrors the existing web bundle (web/assets/app.js): text
// frames are output, binary frames starting with \0 carry
// {cursor} JSON meta, input is raw keys sent verbatim. No DOM
// here; the component renders termLines() spans.

const PALETTE = [
  "#3f3f46", "#ef4444", "#22c55e", "#eab308",
  "#3b82f6", "#d946ef", "#06b6d4", "#e4e4e7",
  "#71717a", "#f87171", "#4ade80", "#facc15",
  "#60a5fa", "#e879f9", "#22d3ee", "#fafafa",
];
export function color256(n) {
  n = Math.max(0, Math.min(255, n | 0));
  if (n < 16) return PALETTE[n];
  if (n >= 232) { const v = 8 + (n - 232) * 10; return `rgb(${v},${v},${v})`; }
  const c = n - 16, step = (v) => (v === 0 ? 0 : 55 + v * 40);
  return `rgb(${step(Math.floor(c / 36))},${step(Math.floor(c / 6) % 6)},${step(c % 6)})`;
}

// Default text colors; styles.css pre.term uses the same
// values, and OSC 10/11 queries report them (or the values
// a program set via OSC 10/11) instead of inventing colors.
export const TERM_FG = "#e6e6e6";
export const TERM_BG = "#0b0e14";
// Underline is a style enum, not a boolean (kitty styled
// underlines): 0 none, 1 single, 2 double, 3 curly,
// 4 dotted, 5 dashed; underlineColor is its own CSS color
// (SGR 58/59), independent of fg. Blink is likewise an
// enum (ECMA-48): 0 off, 5 slow, 6 fast. The remaining
// ECMA-48 rendition attributes: booleans inverse (7/27),
// conceal (8/28), strikethrough (9/29), overline (53/55),
// fraktur (20, cleared by 23 with italic -- the two are
// alternatives), proportional spacing (26/50) and ideogram
// stress marking (64, cleared by 65); enums font (10
// primary = 0, 11-19 alternate fonts 1-9), frame (51
// framed / 52 encircled, mutually exclusive, 54 clears
// either), ideogram underline-or-right-line (60 single /
// 61 double) and overline-or-left-line (62 single / 63
// double, 65 clears both plus stress) and script (73
// superscript / 74 subscript, mutually exclusive, 75
// clears either). SGR 21 (doubly underlined) is the
// underline enum's double value, the same state as 4:2.
// This object is the single source of truth: SGR,
// DECSC/DECRC (style spread), DECRQSS m and styleCss all
// read these fields, so saved/restored/reset rendition
// can never drift from what is rendered or reported.
const blankStyle = () => ({ fg: null, bg: null, bold: false, dim: false, italic: false, underline: 0, underlineColor: null, blink: 0, inverse: false, conceal: false, strike: false, overline: false, font: 0, fraktur: false, proportional: false, frame: 0, ideoUnder: 0, ideoOver: 0, ideoStress: false, script: 0 });
const UNDERLINE_CSS = ["solid", "double", "wavy", "dotted", "dashed"];
// Alternate fonts (SGR 11-19) are implementation-defined
// in ECMA-48; these are this terminal's nine faces, all
// proportional generic stacks (no webfont is fetched, so
// a face the browser lacks falls back within its stack).
// Fraktur (20) asks for a blackletter face and falls back
// to serif. Proportional spacing (26) alone swaps the
// monospace cell font for a proportional sans; with an
// alternate font or fraktur selected that face already
// spaces proportionally, so it wins. The cell grid model
// never changes: only the painted advance of such a span
// differs, shifting following spans on the line.
const ALT_FONT_CSS = [null,
  "Georgia,'Times New Roman',serif",
  "'Helvetica Neue',Helvetica,Arial,sans-serif",
  "'Segoe Script','Brush Script MT',cursive",
  "Impact,'Arial Black',fantasy",
  "'Palatino Linotype',Palatino,'Book Antiqua',serif",
  "Verdana,Geneva,sans-serif",
  "'Trebuchet MS',Helvetica,sans-serif",
  "Didot,'Bodoni MT','Playfair Display',serif",
  "'Lucida Sans Unicode','Lucida Grande',sans-serif"];
const FRAKTUR_CSS =
  "'UnifrakturMaguntia','Old English Text MT','Cloister Black',serif";
const PROPORTIONAL_CSS =
  "system-ui,'Segoe UI',Roboto,Helvetica,Arial,sans-serif";
// [opts] carries the presented frame's default colors and
// DECSCNM reverse-video flag ({ fg, bg, reverseVideo },
// from termPresentation) so inverse can resolve against
// the terminal defaults a program set via OSC 10/11, not
// just TERM_FG/TERM_BG. Inverse and reverse video compose
// as XOR (xterm: ?5 swaps every cell, SGR 7 swaps its own
// cell, both together cancel for that cell); the swap
// exchanges the effective fg/bg, resolving a missing side
// against the opposite default. The underline color is
// NOT swapped (xterm/kitty: SGR 58 is independent of the
// fg/bg pair; with no 58 color the decoration follows
// currentColor, i.e. the swapped fg, as in xterm).
export function styleCss(st, opts) {
  if (!st) return undefined;
  const css = {};
  const swap = !!st.inverse !== !!(opts && opts.reverseVideo);
  let fg = st.fg || null, bg = st.bg || null;
  if (swap) {
    const dFg = (opts && opts.fg) || TERM_FG;
    const dBg = (opts && opts.bg) || TERM_BG;
    const f = bg || dBg, b = fg || dFg;
    fg = f; bg = b;
  }
  if (fg) css.color = fg;
  if (bg) css.backgroundColor = bg;
  if (st.bold) css.fontWeight = 700;
  if (st.dim) css.opacity = 0.65;
  if (st.italic) css.fontStyle = "italic";
  // Font selection: fraktur (20) over alternate font
  // (11-19) over proportional spacing (26); primary font
  // (10) with none of them inherits the terminal mono.
  if (st.fraktur) css.fontFamily = FRAKTUR_CSS;
  else if (st.font >= 1 && st.font <= 9)
    css.fontFamily = ALT_FONT_CSS[st.font];
  else if (st.proportional) css.fontFamily = PROPORTIONAL_CSS;
  // Framed (51) / encircled (52): an outline in the
  // (possibly inverse-swapped) foreground around the
  // span; encircled rounds it to an ellipse. Outline
  // paints without reflowing the line; adjacent framed
  // cells merge into one span, so the frame wraps the
  // run, not each cell (documented residual).
  if (st.frame === 51 || st.frame === 52) {
    css.outline = "1px solid currentColor";
    css.outlineOffset = "-1px";
    if (st.frame === 52) css.borderRadius = "50%";
  }
  // Superscript (73) / subscript (74): raised/lowered
  // smaller glyphs; the grid cell is unchanged.
  if (st.script === 73 || st.script === 74) {
    css.verticalAlign = st.script === 73 ? "super" : "sub";
    css.fontSize = "0.75em";
  }
  // Ideogram stress marking (64): emphasis dots, colored
  // by currentColor (so conceal/inverse compose as with
  // decorations).
  if (st.ideoStress) css.textEmphasis = "filled dot";
  // Decorations compose: underline / line-through /
  // overline stack in one textDecoration, and the
  // ideogram lines (60/61 under-or-right, 62/63
  // over-or-left; horizontal text takes the under/over
  // reading) add their line to the same stack. CSS has a
  // single decoration style/color per element, so a
  // styled or colored underline lends its style/color to
  // a strike or overline on the same cell (documented
  // residual); the underline itself is never displaced
  // by them. A double ideogram line (61/63) likewise
  // lends "double" when no styled underline (4:2-4:5)
  // already owns the style.
  const ul = st.underline === true ? 1 : st.underline | 0;
  const lines = [];
  if ((ul >= 1 && ul <= 5) || st.ideoUnder) lines.push("underline");
  if (st.strike) lines.push("line-through");
  if (st.overline || st.ideoOver) lines.push("overline");
  if (lines.length) {
    css.textDecoration = lines.join(" ");
    if (ul >= 2 && ul <= 5)
      css.textDecorationStyle = UNDERLINE_CSS[ul - 1];
    else if (st.ideoUnder === 61 || st.ideoOver === 63)
      css.textDecorationStyle = "double";
    else if (ul === 1) css.textDecorationStyle = "solid";
    if (ul >= 1 && ul <= 5) {
      // No underline, no decoration color either: a retained
      // SGR 58 color (24 / 4:0 keep it, see applySgr) must
      // not leak residual CSS onto undecorated text, and it
      // never colors a lone strike/overline/ideogram line.
      if (st.underlineColor) css.textDecorationColor = st.underlineColor;
    }
  }
  // Conceal (SGR 8): glyphs and decorations transparent
  // (the frame outline and stress dots follow currentColor,
  // so they hide with the glyphs), background untouched,
  // text itself retained in the span (selection/copy still
  // yields it, as in xterm).
  if (st.conceal) {
    css.color = "transparent";
    if (lines.length) css.textDecorationColor = "transparent";
  }
  // Blink (SGR 5 slow / 6 fast): CSS animation to
  // transparent, stepped so the cell is either fully shown
  // or fully hidden (xterm toggles the fg, bg stays).
  // Alternate direction makes the period 2x duration:
  // slow 1s (60/min, ECMA <150), fast 0.34s (~176/min,
  // ECMA >150). Keyframes + prefers-reduced-motion live in
  // styles.css (cxu-term-blink); reduced motion wins over
  // this inline animation via !important there.
  if (st.blink === 5 || st.blink === 6) {
    css.animationName = "cxu-term-blink";
    css.animationDuration = st.blink === 6 ? "0.17s" : "0.5s";
    css.animationTimingFunction = "steps(1, end)";
    css.animationDirection = "alternate";
    css.animationIterationCount = "infinite";
  }
  return Object.keys(css).length ? css : undefined;
}

// --- Character widths ---
// Compact range tables, no dependency. Wide = Unicode
// EastAsianWidth W (Wide) and F (Fullwidth) ranges, plus
// common emoji-presentation ranges that terminals render
// two cells wide. Zero = combining marks (main Mn/Me
// blocks), variation selectors, ZWJ/ZWNJ/ZWSP and emoji
// skin-tone modifiers. Ambiguous (EAW A) stays 1, the
// usual non-CJK terminal default.
const WIDE_RANGES = [
  [0x1100, 0x115f], [0x2329, 0x232a], [0x2e80, 0x303e],
  [0x3040, 0x33ff], [0x3400, 0x4dbf], [0x4e00, 0x9fff],
  [0xa000, 0xa4cf], [0xac00, 0xd7a3], [0xf900, 0xfaff],
  [0xfe10, 0xfe19], [0xfe30, 0xfe6f], [0xff00, 0xff60],
  [0xffe0, 0xffe6], [0x16fe0, 0x16fe4], [0x17000, 0x187f7],
  [0x18800, 0x18cd5], [0x1b000, 0x1b152], [0x1b164, 0x1b167],
  [0x1b170, 0x1b2fb], [0x1f004, 0x1f004], [0x1f0cf, 0x1f0cf],
  [0x1f18e, 0x1f18e], [0x1f191, 0x1f19a], [0x1f200, 0x1f202],
  [0x1f210, 0x1f23b], [0x1f240, 0x1f248], [0x1f250, 0x1f251],
  [0x1f260, 0x1f265], [0x20000, 0x2fffd], [0x30000, 0x3fffd],
  // emoji presentation (terminals: 2 cells)
  [0x203c, 0x203c], [0x2049, 0x2049], [0x2122, 0x2122],
  [0x2139, 0x2139], [0x2194, 0x2199], [0x21a9, 0x21aa],
  [0x231a, 0x231b], [0x2328, 0x2328], [0x23cf, 0x23cf],
  [0x23e9, 0x23f3], [0x23f8, 0x23fa], [0x24c2, 0x24c2],
  [0x25aa, 0x25ab], [0x25b6, 0x25b6], [0x25c0, 0x25c0],
  [0x25fb, 0x25fe], [0x2600, 0x27bf], [0x2934, 0x2935],
  [0x2b00, 0x2bff], [0x3030, 0x3030], [0x303d, 0x303d],
  [0x3297, 0x3297], [0x3299, 0x3299], [0x1f000, 0x1f02f],
  [0x1f300, 0x1f64f], [0x1f680, 0x1f6ff], [0x1f900, 0x1f9ff],
  [0x1fa70, 0x1faff],
];
const ZERO_RANGES = [
  [0x0300, 0x036f], [0x0483, 0x0489], [0x0591, 0x05bd],
  [0x05bf, 0x05bf], [0x05c1, 0x05c2], [0x05c4, 0x05c7],
  [0x0610, 0x061a], [0x064b, 0x065f], [0x0670, 0x0670],
  [0x06d6, 0x06dc], [0x06df, 0x06e4], [0x06e7, 0x06e8],
  [0x06ea, 0x06ed], [0x0711, 0x0711], [0x0730, 0x074a],
  [0x07a6, 0x07b0], [0x07eb, 0x07f3], [0x0816, 0x0819],
  [0x081b, 0x0823], [0x0825, 0x0827], [0x0829, 0x082d],
  [0x0859, 0x085b], [0x08d3, 0x0902], [0x093a, 0x093c],
  [0x0941, 0x0948], [0x094d, 0x094d], [0x0951, 0x0957],
  [0x0962, 0x0963], [0x0981, 0x0981], [0x09bc, 0x09bc],
  [0x09c1, 0x09c4], [0x09cd, 0x09cd], [0x09e2, 0x09e3],
  [0x0a01, 0x0a02], [0x0a3c, 0x0a3c], [0x0a41, 0x0a42],
  [0x0a47, 0x0a48], [0x0a4b, 0x0a4d], [0x0a51, 0x0a51],
  [0x0a70, 0x0a71], [0x0a75, 0x0a75], [0x0a81, 0x0a82],
  [0x0abc, 0x0abc], [0x0ac1, 0x0ac5], [0x0ac7, 0x0ac8],
  [0x0acd, 0x0acd], [0x0ae2, 0x0ae3], [0x0b01, 0x0b01],
  [0x0b3c, 0x0b3c], [0x0b3f, 0x0b3f], [0x0b41, 0x0b44],
  [0x0b4d, 0x0b4d], [0x0b56, 0x0b56], [0x0b62, 0x0b63],
  [0x0b82, 0x0b82], [0x0bc0, 0x0bc0], [0x0bcd, 0x0bcd],
  [0x0c3e, 0x0c40], [0x0c46, 0x0c48], [0x0c4a, 0x0c4d],
  [0x0c55, 0x0c56], [0x0c62, 0x0c63], [0x0c81, 0x0c81],
  [0x0cbc, 0x0cbc], [0x0cbf, 0x0cbf], [0x0cc6, 0x0cc6],
  [0x0ccc, 0x0ccd], [0x0ce2, 0x0ce3], [0x0d01, 0x0d01],
  [0x0d41, 0x0d44], [0x0d4d, 0x0d4d], [0x0d62, 0x0d63],
  [0x0dca, 0x0dca], [0x0dd2, 0x0dd4], [0x0dd6, 0x0dd6],
  [0x0e31, 0x0e31], [0x0e34, 0x0e3a], [0x0e47, 0x0e4e],
  [0x0eb1, 0x0eb1], [0x0eb4, 0x0eb9], [0x0ebb, 0x0ebc],
  [0x0ec8, 0x0ecd], [0x0f18, 0x0f19], [0x0f35, 0x0f35],
  [0x0f37, 0x0f37], [0x0f39, 0x0f39], [0x0f71, 0x0f7e],
  [0x0f80, 0x0f84], [0x0f86, 0x0f87], [0x0f8d, 0x0f97],
  [0x0f99, 0x0fbc], [0x0fc6, 0xfc6], [0x102d, 0x1030],
  [0x1032, 0x1037], [0x1039, 0x103a], [0x103d, 0x103e],
  [0x1058, 0x1059], [0x105e, 0x1060], [0x1071, 0x1074],
  [0x1082, 0x1082], [0x1085, 0x1086], [0x108d, 0x108d],
  [0x109d, 0x109d], [0x1160, 0x11ff], [0x135d, 0x135f],
  [0x1712, 0x1714], [0x1732, 0x1734], [0x1752, 0x1753],
  [0x1772, 0x1773], [0x17b4, 0x17b5], [0x17b7, 0x17bd],
  [0x17c6, 0x17c6], [0x17c9, 0x17d3], [0x17dd, 0x17dd],
  [0x180b, 0x180e], [0x18a9, 0x18a9], [0x1920, 0x1922],
  [0x1927, 0x1928], [0x1932, 0x1932], [0x1939, 0x193b],
  [0x1a17, 0x1a18], [0x1a1b, 0x1a1b], [0x1a56, 0x1a56],
  [0x1a58, 0x1a5e], [0x1a60, 0x1a60], [0x1a62, 0x1a62],
  [0x1a65, 0x1a6c], [0x1a73, 0x1a7c], [0x1a7f, 0x1a7f],
  [0x1ab0, 0x1abe], [0x1b00, 0x1b03], [0x1b34, 0x1b34],
  [0x1b36, 0x1b3a], [0x1b3c, 0x1b3c], [0x1b42, 0x1b42],
  [0x1b6b, 0x1b73], [0x1b80, 0x1b81], [0x1ba2, 0x1ba5],
  [0x1ba8, 0x1ba9], [0x1bab, 0x1bad], [0x1be6, 0x1be6],
  [0x1be8, 0x1be9], [0x1bed, 0x1bed], [0x1bef, 0x1bf1],
  [0x1c2c, 0x1c33], [0x1c36, 0x1c37], [0x1cd0, 0x1cd2],
  [0x1cd4, 0x1ce0], [0x1ce2, 0x1ce8], [0x1ced, 0x1ced],
  [0x1cf4, 0x1cf4], [0x1cf8, 0x1cf9], [0x1dc0, 0x1dff],
  [0x200b, 0x200f], [0x202a, 0x202e], [0x2060, 0x2064],
  [0x2066, 0x206f], [0x20d0, 0x20f0], [0x2cef, 0x2cf1],
  [0x2d7f, 0x2d7f], [0x2de0, 0x2dff], [0x302a, 0x302d],
  [0x3099, 0x309a], [0xa66f, 0xa672], [0xa674, 0xa67d],
  [0xa69e, 0xa69f], [0xa6f0, 0xa6f1], [0xa802, 0xa802],
  [0xa806, 0xa806], [0xa80b, 0xa80b], [0xa825, 0xa826],
  [0xa8c4, 0xa8c4], [0xa8e0, 0xa8f1], [0xa926, 0xa92d],
  [0xa947, 0xa951], [0xa980, 0xa982], [0xa9b3, 0xa9b3],
  [0xa9b6, 0xa9b9], [0xa9bc, 0xa9bc], [0xa9e5, 0xa9e5],
  [0xaa29, 0xaa2e], [0xaa31, 0xaa32], [0xaa35, 0xaa36],
  [0xaa43, 0xaa43], [0xaa4c, 0xaa4c], [0xaa7c, 0xaa7c],
  [0xaab0, 0xaab0], [0xaab2, 0xaab4], [0xaab7, 0xaab8],
  [0xaabe, 0xaabf], [0xaac1, 0xaac1], [0xaaec, 0xaaed],
  [0xaaf6, 0xaaf6], [0xabe5, 0xabe5], [0xabe8, 0xabe8],
  [0xabed, 0xabed], [0xfb1e, 0xfb1e], [0xfe00, 0xfe0f],
  [0xfe20, 0xfe2f], [0xfeff, 0xfeff], [0xfff9, 0xfffb],
  [0x101fd, 0x101fd], [0x102e0, 0x102e0], [0x10376, 0x1037a],
  [0x10a01, 0x10a03], [0x10a05, 0x10a06], [0x10a0c, 0x10a0f],
  [0x10a38, 0x10a3a], [0x10a3f, 0x10a3f], [0x10ae5, 0x10ae6],
  [0x11001, 0x11001], [0x11038, 0x11046], [0x1107f, 0x11081],
  [0x110b3, 0x110b6], [0x110b9, 0x110ba], [0x11100, 0x11102],
  [0x11127, 0x1112b], [0x1112d, 0x11134], [0x11173, 0x11173],
  [0x11180, 0x11181], [0x111b6, 0x111be], [0x111ca, 0x111cc],
  [0x1122f, 0x11231], [0x11234, 0x11234], [0x11236, 0x11237],
  [0x112df, 0x112df], [0x112e3, 0x112ea], [0x11300, 0x11301],
  [0x1133c, 0x1133c], [0x11340, 0x11340], [0x11366, 0x1136c],
  [0x11370, 0x11374], [0x11438, 0x1143f], [0x11442, 0x11444],
  [0x11446, 0x11446], [0x114b3, 0x114b8], [0x114ba, 0x114ba],
  [0x114bf, 0x114c0], [0x114c2, 0x114c3], [0x115b2, 0x115b5],
  [0x115bc, 0x115bd], [0x115bf, 0x115c0], [0x115dc, 0x115dd],
  [0x11633, 0x1163a], [0x1163d, 0x1163d], [0x1163f, 0x11640],
  [0x116ab, 0x116ab], [0x116ad, 0x116ad], [0x116b0, 0x116b5],
  [0x116b7, 0x116b7], [0x1171d, 0x1171f], [0x11722, 0x11725],
  [0x11727, 0x1172b], [0x11c30, 0x11c36], [0x11c38, 0x11c3d],
  [0x11c3f, 0x11c3f], [0x11c92, 0x11ca7], [0x11caa, 0x11cb0],
  [0x11cb2, 0x11cb3], [0x11cb5, 0x11cb6], [0x16af0, 0x16af4],
  [0x16b30, 0x16b36], [0x16f8f, 0x16f92], [0x1bc9d, 0x1bc9e],
  [0x1d167, 0x1d169], [0x1d173, 0x1d182], [0x1d185, 0x1d18b],
  [0x1d1aa, 0x1d1ad], [0x1d242, 0x1d244], [0x1da00, 0x1da36],
  [0x1da3b, 0x1da6c], [0x1da75, 0x1da75], [0x1da84, 0x1da84],
  [0x1da9b, 0x1da9f], [0x1daa1, 0x1daaf], [0x1e8d0, 0x1e8d6],
  [0x1f3fb, 0x1f3ff], [0xe0100, 0xe01ef],
];
WIDE_RANGES.sort((a, b) => a[0] - b[0]);
ZERO_RANGES.sort((a, b) => a[0] - b[0]);
const inRanges = (ranges, cp) => {
  let lo = 0, hi = ranges.length - 1;
  while (lo <= hi) {
    const mid = (lo + hi) >> 1;
    if (cp < ranges[mid][0]) hi = mid - 1;
    else if (cp > ranges[mid][1]) lo = mid + 1;
    else return true;
  }
  return false;
};
export function charWidth(ch) {
  if (!ch) return 0;
  const cp = ch.codePointAt(0);
  if (cp < 0x20 || (cp >= 0x7f && cp < 0xa0)) return 0;
  if (inRanges(ZERO_RANGES, cp)) return 0;
  if (inRanges(WIDE_RANGES, cp)) return 2;
  return 1;
}
export const isWide = (ch) => charWidth(ch) === 2;

// --- Terminal state ---
// Main buffer is a scrollback (rows grows, capped); the
// alternate buffer is a fixed screenRows x cols screen.
// term.rows/row/col always describe the active buffer.
// Entering alt stashes the whole main state in term.main
// (buffer, cursor, scroll position, scroll region); the
// DEC saved-cursor slot (ESC 7 / CSI s / DECSET 1048 /
// 1049) is separate, as in xterm.
const MAX_ROWS = 2000;
const clampInt = (v, d, lo, hi) => {
  const n = Math.floor(v);
  return Number.isFinite(n) && n > 0 ? Math.max(lo, Math.min(hi, n)) : d;
};
export function createTerm(cols, screenRows) {
  return {
    rows: [[]], row: 0, col: 0, style: blankStyle(), saved: null,
    pending: "", cols: clampInt(cols, 80, 1, 1000),
    screenRows: clampInt(screenRows, 24, 1, 500),
    alt: false, main: null, altSaved: null, scrollTop: null,
    wrapPending: false, wrapMode: true, joinNext: false, region: null,
    // Query replies (DSR/DA/DECRQM/XTWINOPS/OSC...) queue
    // here; the component drains them onto the same PTY
    // websocket that keyboard input uses, per tab.
    replies: "",
    // OSC 52 clipboard writes queue here in order ("" is a
    // clear); the component drains them to the browser
    // clipboard per tab. clipboardChars bounds the queue.
    clipboard: [], clipboardChars: 0,
    // Set while an overlong OSC/DCS/... string is being
    // discarded through its terminator, so its payload
    // never reaches the screen: { osc, esc } where esc
    // means the last chunk ended on ESC (split ST).
    stringDiscard: null,
    // Origin mode (DECOM ?6), per buffer like the scroll
    // region: stashed/restored with main/alt on switch.
    originMode: false,
    // Left/right margin mode (DECLRMM ?69) + margins
    // (DECSLRM, 0-based inclusive), per buffer like the
    // scroll region. Margins are full width whenever ?69
    // is reset, so margin-unaware paths see the screen.
    marginMode: false,
    margins: { left: 0, right: clampInt(cols, 80, 1, 1000) - 1 },
    // Tab stops (HT/HTS/TBC/CHT/CBT), per buffer like the
    // margins (xterm.js Buffer.tabs is buffer-level): main
    // and alt each own a set, stashed/restored on switch,
    // a fresh alt starts from defaults. Default stops are
    // every 8 columns (0-based 8,16,...). DECSC does not
    // save them; DECSTR/RIS reset them to defaults.
    tabStops: defaultTabStops(clampInt(cols, 80, 1, 1000)),
    // Tracked modes, so DECRQM answers match real state:
    // 1 app cursor keys, 6 origin, 25 cursor visible, 66 app keypad,
    // 67 backarrow sends BS, 1004 focus events, 2004
    // bracketed paste; 5 reverse video; ANSI 4 insert,
    // 20 newline mode. 1048 flag = cursor saved via
    // DECSET 1048/1049 and not yet restored via DECRST.
    // Mouse tracking 1000/1002/1003, encodings 1005
    // (UTF-8) / 1006 (SGR) / 1015 (urxvt) / 1016 (SGR
    // pixel) and alternate scroll 1007 are
    // terminal-global (not per buffer: alt switches keep
    // them), DECSC does not save them, and DECSTR / RIS
    // reset them (1007 default off, the xterm
    // alternateScroll resource default). The tracking
    // flags are independent and reporting gates on their
    // union (1003 motion implies the 1002 drag and 1000
    // press/release sets); the encoding flags are one
    // mutually exclusive slot (setting one clears the
    // others, last DECSET wins -- see applyDecMode); an
    // encoding alone, with no tracking mode, reports
    // nothing.
    modes: { appCursor: false, cursorVisible: true, appKeypad: false,
      backarrowBS: false, focus: false, bracketedPaste: false,
      savedCursor: false, mouse1000: false, mouse1002: false,
      mouse1003: false, mouseUtf8: false, mouseSgr: false,
      mouseUrxvt: false, mouseSgrPixel: false,
      alternateScroll: false },
    reverseVideo: false, insertMode: false, newlineMode: false,
    title: "", iconLabel: "", fg: TERM_FG, bg: TERM_BG,
    cursorColor: null, cursorStyle: 0, palette: {}, cellPx: null,
    // Browser-measured window/screen geometry for XTWINOPS
    // 13t/13;2t/15t/14;2t, fed by the component via
    // setTermWindowGeometry; null until measured, and a
    // report with no measured value is never answered.
    windowGeometry: null,
    // How the current SGR fg/bg/underline-color were set
    // ("31", "38;5;196", "58;2;r;g;b"), for DECRQSS m: the
    // style itself only keeps the rendered CSS color,
    // which cannot tell a palette index from an
    // equal-valued truecolor.
    sgrFg: null, sgrBg: null, sgrUl: null,
    // DECSCA character protection attribute (CSI Ps " q):
    // the current setting verbatim (0 or 2 erasable, 1
    // protected), reported as-is by DECRQSS "q. Like the
    // rendition style it is terminal-global across the
    // main/alt buffers (not per buffer like region/margins)
    // and per term, so per tab; DECSC saves it and DECRC
    // restores it (VT), DECSTR/RIS reset it to 0. Cells
    // written while it is 1 carry cell.prot; no visual
    // marking (xterm shows none either).
    protect: 0,
    // SPA/EPA guarded area (ESC V / ESC W, ECMA-48
    // START/END OF PROTECTED AREA; xterm ctlseqs lists
    // them as the C1 controls SPA 0x96 / EPA 0x97): a
    // boolean write-time state, no nesting count, an
    // unmatched EPA is a no-op. Cells written while it
    // is set carry cell.guard, a second protection bit
    // distinct from DECSCA's cell.prot: ordinary erase
    // (ED/EL/ECH) spares guarded cells while ERASURE MODE
    // (ANSI mode 6, erm below) is reset -- ECMA-48 makes
    // those erasures depend on ERM, reset (PROTECT) being
    // the default -- and erases them like any other cell
    // while ERM is set (ALL). DECSED/DECSEL spare both
    // kinds regardless of ERM, while the
    // DEC rectangle ops honour only the DECSCA bit
    // (DECSERA) or neither (DECERA). Like DECSCA it is
    // terminal-global across main/alt and per tab, with
    // no visual marking and no DECRQSS report (the "q
    // report is DECSCA's alone, SPA never touches it);
    // unlike DECSCA, DECSC does not save it and DECRC
    // does not restore or end it. DECSTR and RIS end the
    // state for new text; cells already guarded stay
    // guarded until overwritten or erased by an op that
    // does not honour the bit.
    guarded: false,
    // DECSACE attribute change extent (CSI Ps * x, VT420;
    // note $ x is DECFRA, a different control): the
    // current setting verbatim -- 0 or 1 = stream (the
    // DECCARA/DECRARA positions run from the start cell
    // to the end cell, wrapping), 2 = exact rectangle.
    // VT510 marks Ps 0 "(default)", so a fresh terminal
    // (and RIS, which rebuilds one) starts in stream
    // extent, and an omitted Ps in CSI * x selects 0.
    // Terminal-global across main/alt like DECSCA above
    // (not per buffer), per term so per tab. DECSC does
    // not save it (not in the VT510 DECSC list) and
    // DECSTR does not reset it (not in the VT510 DECSTR
    // table, which resets only the listed functions);
    // reported as-is by DECRQSS *x. See applyRect.
    attrExtent: 0,
    // ERM, ERASURE MODE (ANSI mode 6, CSI 6h / CSI 6l,
    // ECMA-48): reset (PROTECT, the default) ordinary
    // ED/EL/ECH spare SPA-guarded cells; set (ALL) they
    // erase guarded cells too, taking the exact no-guard
    // paths. The DEC selective/rectangle erasures
    // (DECSED/DECSEL/DECSERA/DECERA) never consult it.
    // Terminal-global across main/alt like the guarded
    // state it governs, per tab; not saved by DECSC.
    // DECSTR and RIS reset it. CSI ?6h/l is DECOM, a
    // different mode entirely. DECRQM CSI 6 $ p reports
    // the real state (1 set / 2 reset).
    erm: false,
    // XTSAVE one-level saved DEC private mode values
    // (terminal-global, like the modes themselves except
    // the per-buffer ones, which restore into whichever
    // buffer is active). savedMargins rides with ?69:
    // saving DECLRMM saves the DECSLRM margin values too,
    // so XTRESTORE ?69 restores enable + margins, not
    // just the enable flag. DECSTR keeps both (it does
    // not clear saved modes); RIS clears both (fresh
    // createTerm). Resize clamps savedMargins in the
    // DECSC saved-margins caliber (see resizeTerm).
    savedModes: {}, savedMargins: null,
    // Kitty keyboard protocol flag stacks, one per screen
    // (main / alternate independent, spec requirement):
    // the active flags are the top of the active screen's
    // stack, 0 when empty. Per term, so per tab. RIS
    // clears both (fresh createTerm); DECSTR preserves
    // them (ghostty semantics, see the DECSTR handler).
    kitty: { main: [], alt: [] },
    // Kitty event serial counter (flag 32 report-serials;
    // last serial issued, 0 = none yet). One per term, so
    // per tab, shared by the main/alt screens and by key
    // and reported mouse events (the spec shares one
    // serial space between them). DECSTR and RIS preserve
    // it: a serial must stay distinct from recently
    // reported ones, so a reset must not restart it at 1
    // and alias an event the program may still reference.
    kittySerial: 0,
    // Synchronized output (?2026 BSU/ESU): null when the
    // mode is reset; while set, the live grid keeps
    // parsing (queries, OSC 52 and input modes stay live)
    // but presentation is the snapshot taken at BSU --
    // { deadline, chars, lines, alt, scrollTop,
    // reverseVideo, fg, bg, cursorStyle, cursorColor,
    // title, iconLabel } -- so termLines/termPresentation
    // keep showing the last whole frame until ESU, the
    // timeout, the volume cap, a geometry resize, DECSTR
    // or RIS ends the hold and the live frame presents
    // at once. Per term, so per tab; terminal-global
    // across main/alt (an alt switch inside the hold is
    // itself held). See beginSync below.
    sync: null,
  };
}
// Append a query reply; capped so a program spamming
// queries in one chunk cannot grow the queue without bound
// (the component drains after every frame).
const MAX_REPLIES = 65536;
function reply(term, s) {
  if (term.replies.length < MAX_REPLIES) term.replies += s;
}
export function takeTermReplies(term) {
  const r = term.replies || "";
  term.replies = "";
  return r;
}
// --- Synchronized output (DEC private mode 2026) ---
// Contour vt-extensions semantics: CSI ?2026h (BSU) begins
// a synchronized update -- render calls keep showing the
// last rendered state -- and CSI ?2026l (ESU) ends it,
// presenting the latest grid as one frame. DECRQM ?2026
// answers 1 set / 2 reset (never 4: the mode is really
// implemented). The grid itself is NOT buffered raw: it
// keeps parsing live, so query replies (DSR/DA/DECRQM/
// DECRQSS/XTGETTCAP/OSC color), OSC 52 clipboard writes
// and input modes (mouse/focus/bracketed paste/kitty)
// take effect immediately during the hold -- a program
// waiting on a reply inside a frame must not deadlock --
// only presentation (termLines spans incl. the cursor,
// alt-ness/scroll, reverse video, fg/bg, cursor
// style/color, title) is frozen at the BSU snapshot.
// Anti-freeze bounds, both force-ending the hold and
// resetting the mode (ghostty caliber: the renderer
// resets the mode when its limit expires, so DECRQM and
// the presented state stay consistent and a late ESU is
// a no-op): a time limit and a volume limit. The contour
// spec sets no timeout consensus; ghostty's common limit
// is 1 s, contour's current implementation resumes after
// 150 ms. This web terminal picks 1 s: frames arrive over
// a websocket and a slow link can split one frame across
// more than 150 ms, where expiring early would tear
// exactly what BSU exists to prevent, while 1 s still
// bounds a crashed/hung program's freeze. The deadline
// is taken at the first BSU; a nested/repeated BSU is a
// no-op and never extends it (ghostty: setting the mode
// again during a hold does nothing), and one ESU ends
// the hold (a boolean mode, no nesting count). The
// component arms a timer for the deadline and calls
// expireSyncOutput; feedTerm also expires at entry, so a
// missed timer cannot freeze the tab. [now] is injectable
// (feedTerm's third argument) so tests never really wait.
// Volume: input characters received while the mode is set
// are counted at chunk granularity (a chunk that begins
// the hold counts whole, conservatively); past
// SYNC_MAX_CHARS the hold force-ends at that chunk's end
// and the frame presents -- tearing, never data loss,
// and no unbounded hold. A geometry-changing resize also
// breaks the hold (the snapshot is the old geometry; the
// spec allows breaking sync on resize and ghostty/
// wintty do), as do DECSTR and RIS; a same-size resize
// keeps it. XTSAVE/XTRESTORE ?2026 ride the generic
// savedModes path: saving during a hold saves 1, and
// restoring a saved set begins a fresh hold (snapshot of
// the then-current frame, fresh deadline), restoring a
// saved reset ends the hold like ESU.
export const SYNC_TIMEOUT_MS = 1000;
export const SYNC_MAX_CHARS = 2 * 1024 * 1024;
export const syncOutputActive = (term) => !!(term && term.sync);
export const syncDeadline = (term) =>
  (term && term.sync ? term.sync.deadline : null);
function beginSync(term, now) {
  if (term.sync) return; // nested BSU: hold + deadline kept
  term.sync = {
    deadline: (typeof now === "number" && Number.isFinite(now)
      ? now : Date.now()) + SYNC_TIMEOUT_MS,
    chars: 0,
    lines: computeTermLines(term),
    alt: term.alt, scrollTop: term.scrollTop,
    reverseVideo: term.reverseVideo, fg: term.fg, bg: term.bg,
    cursorStyle: term.cursorStyle, cursorColor: term.cursorColor,
    title: term.title, iconLabel: term.iconLabel,
  };
}
function endSync(term) {
  // The user may have scrolled the presented snapshot
  // during the hold; if the live buffer is still the one
  // that was presented, that position becomes the live
  // scroll position. If the buffer switched under the
  // hold, the snapshot scroll belongs to the old buffer
  // and is discarded (the new buffer keeps its own).
  if (term.sync && term.sync.alt === term.alt
      && term.sync.scrollTop !== undefined)
    term.scrollTop = term.sync.scrollTop;
  term.sync = null;
}
// Force-end an expired hold; returns true when it flushed
// (the caller re-renders). Before the deadline, or with
// no hold, it is a no-op -- a stale timer for an earlier
// frame never ends a later frame's hold early.
export function expireSyncOutput(term, now) {
  if (!term || !term.sync) return false;
  const at = typeof now === "number" && Number.isFinite(now)
    ? now : Date.now();
  if (at < term.sync.deadline) return false;
  endSync(term);
  return true;
}
// What the component may paint right now: the BSU snapshot
// while a hold is active, the live fields otherwise. Input
// paths (mouse/keyboard/focus/paste) deliberately keep
// reading the live term, not this.
export function termPresentation(term) {
  if (term && term.sync) return term.sync;
  return {
    alt: term.alt, scrollTop: term.scrollTop,
    reverseVideo: term.reverseVideo, fg: term.fg, bg: term.bg,
    cursorStyle: term.cursorStyle, cursorColor: term.cursorColor,
    title: term.title, iconLabel: term.iconLabel,
  };
}
// Scroll position of the presented frame: while held, the
// user scrolls the snapshot, so their position is kept on
// the snapshot (writing the live term's scrollTop would
// corrupt the held buffer's own saved scroll).
export const presentedScrollTop = (term) =>
  (term && term.sync ? term.sync.scrollTop : term.scrollTop);
export function setPresentedScrollTop(term, value) {
  if (term && term.sync) term.sync.scrollTop = value;
  else if (term) term.scrollTop = value;
}
// --- Kitty keyboard protocol state ---
// Progressive-enhancement flags: 1 disambiguate escape
// codes, 2 report event types (repeat/release), 4 report
// alternate keys, 8 report all keys as escape codes, 16
// report associated text, 32 report serials. Only these
// bits are supported: unknown bits are masked off on
// push/set, so the CSI ? u query only ever reports flags
// this terminal really implements.
// CSI > flags u pushes (flags omitted = 0), CSI < n u
// pops n entries (omitted = 1, explicit 0 pops none,
// popping past empty leaves flags 0), CSI = flags;mode u
// sets the top entry (mode 1 replace, the default; 2 set
// bits; 3 clear bits; set on an empty stack creates an
// entry for modes 1/2 and is a no-op for mode 3), CSI ? u
// queries and replies CSI ? flags u on the reply queue.
// Each screen owns its stack; entering/leaving the
// alternate screen only switches which stack is active,
// neither is cleared by the switch. Stack depth is
// capped at 16 per screen; a push onto a full stack
// evicts the oldest entry (spec requirement).
export const KITTY_MAX_STACK = 16;
const KITTY_KNOWN_FLAGS = 63;
// Serials run 1..2147483647 and wrap back to 1, never 0
// (kitty keyboard + mouse serial spec). Programs must
// treat them as opaque and compare only for equality;
// this terminal issues them in increasing order by 1 per
// reported event (the spec allows any unspecified
// increase, and gaps appear where a reported mouse event
// consumed one without a serial field to carry it).
export const KITTY_SERIAL_MAX = 2147483647;
function nextKittySerial(term) {
  const cur = term && Number.isFinite(term.kittySerial)
    ? Math.floor(term.kittySerial) : 0;
  const next = cur >= KITTY_SERIAL_MAX || cur < 0 ? 1 : cur + 1;
  if (term) term.kittySerial = next;
  return next;
}
function kittyStack(term) {
  if (!term.kitty) term.kitty = { main: [], alt: [] };
  return term.alt ? term.kitty.alt : term.kitty.main;
}
export function kittyFlags(term) {
  if (!term || !term.kitty) return 0;
  const stack = term.alt ? term.kitty.alt : term.kitty.main;
  return stack.length ? stack[stack.length - 1] : 0;
}
// Push/pop/set from applyCsi. [body] is the raw parameter
// text: colon sub-parameters or extra fields are
// malformed here and the whole sequence is ignored
// (never applied, never answered).
function applyKitty(term, params, prefix, body) {
  if (!/^\d*(;\d*)?$/.test(body)) return;
  const stack = kittyStack(term);
  const flags = (params[0] || 0) & KITTY_KNOWN_FLAGS;
  if (prefix === ">") {
    if (params.length > 1) return;
    stack.push(flags);
    if (stack.length > KITTY_MAX_STACK) stack.shift();
  } else if (prefix === "<") {
    if (params.length > 1) return;
    const n = params.length === 0 || params[0] == null ? 1 : params[0];
    stack.length = Math.max(0, stack.length - n);
  } else if (prefix === "=") {
    const mode = params.length < 2 || params[1] == null ? 1 : params[1];
    if (mode !== 1 && mode !== 2 && mode !== 3) return;
    if (!stack.length) {
      if (mode !== 3) stack.push(flags);
      return;
    }
    const top = stack.length - 1;
    stack[top] = mode === 1 ? flags
      : mode === 2 ? stack[top] | flags
      : stack[top] & ~flags & KITTY_KNOWN_FLAGS;
  }
}
// OSC 52 clipboard writes: bounded queue, drained by the
// component after every frame. A single Pd is capped at
// OSC52_MAX_B64 base64 characters (~768 KiB decoded);
// longer payloads are dropped whole, never partially
// written and never treated as a clear. The queue cap
// drops further writes from a spamming program in one
// chunk; a clear ("") always queues.
export const OSC52_MAX_B64 = 1048576;
const MAX_CLIPBOARD_QUEUE = 4194304;
function queueClipboard(term, text) {
  if (!term.clipboard) { term.clipboard = []; term.clipboardChars = 0; }
  if (term.clipboardChars + text.length > MAX_CLIPBOARD_QUEUE) return;
  term.clipboard.push(text);
  term.clipboardChars += text.length;
}
export function takeTermClipboard(term) {
  const c = term.clipboard || [];
  term.clipboard = [];
  term.clipboardChars = 0;
  return c;
}
// Drain helper for the component: write each queued text
// to the browser clipboard in order (a later write/clear
// must not be overtaken by an earlier async one). The
// clipboard API is permission- and focus-dependent and
// may be absent (insecure context); every failure is
// swallowed so rendering/input never block or crash.
export function writeClipboardTexts(texts, clip) {
  if (!texts || !texts.length || !clip
      || typeof clip.writeText !== "function") return Promise.resolve();
  let chain = Promise.resolve();
  for (const text of texts)
    chain = chain.then(() => clip.writeText(text)).catch(() => {});
  return chain;
}
// Cursor position for CPR, 1-based and screen-relative:
// in the main buffer the visible screen is the last
// screenRows scrollback rows (the component sticks to the
// bottom), in alt it is the alt screen itself. A pending
// wrap reports the last column, as xterm does.
function cursorPos(term) {
  let row = term.row;
  if (!term.alt && term.rows.length > term.screenRows) {
    row -= term.rows.length - term.screenRows;
  }
  // Origin mode: CPR/DECXCPR report relative to the
  // scroll-region origin, mirroring CUP addressing; the
  // column origin is the left margin. Without origin the
  // column is absolute even when margins are set.
  // Wrap-pending reports the right margin / last column.
  if (term.originMode) row -= regionOf(term).top;
  row = Math.max(0, Math.min(term.screenRows - 1, row));
  let col = effCol(term);
  if (term.originMode) {
    const m = marginsOf(term);
    col = Math.max(0, Math.min(m.right - m.left, col - m.left));
  } else col = Math.max(0, Math.min(term.cols - 1, col));
  return { row: row + 1, col: col + 1 };
}
export function setTermCellSize(term, widthPx, heightPx) {
  const w = Math.round(widthPx), h = Math.round(heightPx);
  if (w > 0 && h > 0) term.cellPx = { w, h };
  return term;
}
// Browser-measured geometry for the XTWINOPS position /
// window-pixel / screen-pixel reports (13t, 13;2t, 15t,
// 14;2t), fed by the component at the same measurement
// point that feeds the cell size. All values are CSS
// pixels, the same unit as cellPx and the 14t/16t reports
// (devicePixelRatio is deliberately not applied, so the
// reports stay mutually consistent under zoom/HiDPI).
// Positions (windowX/Y, textX/Y) may legitimately be 0 or
// negative (window partly off-screen, a display left of /
// above the primary), so any finite number is accepted;
// sizes (windowWidth/Height, screenWidth/Height) must
// round to a positive integer. Validation is per field:
// an invalid field (non-number, NaN, infinite, or a
// non-positive size) keeps its previous measured value,
// or stays unmeasured (null) if never fed, and a report
// whose fields are unmeasured is not answered at all --
// no default geometry is ever invented.
export function setTermWindowGeometry(term, geo) {
  if (!term || !geo || typeof geo !== "object") return term;
  const cur = term.windowGeometry || {
    windowX: null, windowY: null, textX: null, textY: null,
    windowWidth: null, windowHeight: null,
    screenWidth: null, screenHeight: null,
  };
  const pos = (v) => (typeof v === "number" && Number.isFinite(v)
    ? Math.round(v) : null);
  const size = (v) => {
    const n = pos(v);
    return n != null && n > 0 ? n : null;
  };
  for (const k of ["windowX", "windowY", "textX", "textY"]) {
    const v = pos(geo[k]);
    if (v != null) cur[k] = v;
  }
  for (const k of ["windowWidth", "windowHeight",
                   "screenWidth", "screenHeight"]) {
    const v = size(geo[k]);
    if (v != null) cur[k] = v;
  }
  term.windowGeometry = cur;
  return term;
}
const blankScreen = (term) => Array.from({ length: term.screenRows }, () => []);
function ensureRow(term, r) {
  const cap = term.alt ? term.screenRows : Infinity;
  while (term.rows.length <= r && term.rows.length < cap) term.rows.push([]);
}
function curLine(term) {
  if (term.alt) term.row = Math.max(0, Math.min(term.screenRows - 1, term.row));
  ensureRow(term, term.row);
  return term.rows[term.row];
}
const isCont = (line, c) => !!line[c] && line[c].ch === "";
const isWideHead = (line, c) => !!line[c] && line[c].ch !== "" && charWidth(line[c].ch) === 2;
// Blank one cell, taking the other half of a wide char with it.
function blankCell(line, c) {
  if (c < 0 || c >= line.length || !line[c]) return;
  if (isCont(line, c) && isWideHead(line, c - 1)) line[c - 1] = { ch: " ", st: null };
  if (isWideHead(line, c) && isCont(line, c + 1)) line[c + 1] = { ch: " ", st: null };
  line[c] = { ch: " ", st: null };
}
// Selective erase one cell: a protected cell (DECSCA 1
// at write time) is kept whole, and so is its wide-char
// other half -- blanking one half would orphan the
// protected half. DECSED/DECSEL pass honorGuard and also
// keep SPA-guarded cells; DECSERA does not (it honours
// only the DECSCA bit, see guarded above). An erased
// cell becomes a space keeping its rendition (selective
// erase does not affect character attributes, VT510),
// unlike ED/EL's plain blank.
function selectiveBlank(line, c, honorGuard) {
  if (c < 0 || c >= line.length || !line[c]) return;
  const pair = isCont(line, c) ? c - 1
    : isWideHead(line, c) && isCont(line, c + 1) ? c + 1 : -1;
  const kept = (cell) => cell && (cell.prot || (honorGuard && cell.guard));
  if (kept(line[c]) || (pair >= 0 && kept(line[pair]))) return;
  const st = line[c].st ? { ...line[c].st } : null;
  if (pair >= 0 && line[pair]) {
    const pst = line[pair].st ? { ...line[pair].st } : null;
    line[pair] = { ch: " ", st: pst };
  }
  line[c] = { ch: " ", st };
}
// Ordinary erase (ED/EL/ECH) one cell under SPA guard:
// a guarded cell (or guarded wide-char other half) is
// kept whole, character and rendition; anything else
// takes the plain ED/EL blank, DECSCA cells included.
function guardedBlank(line, c) {
  if (c < 0 || c >= line.length || !line[c]) return;
  const pair = isCont(line, c) ? c - 1
    : isWideHead(line, c) && isCont(line, c + 1) ? c + 1 : -1;
  if (line[c].guard || (pair >= 0 && line[pair] && line[pair].guard)) return;
  blankCell(line, c);
}
const rangeHasGuard = (line, from, to) => !!line
  && line.slice(Math.max(0, from), to + 1).some((cell) => cell && cell.guard);
const rowsHaveGuard = (term, from, to) => term.rows
  .slice(Math.max(0, from), to + 1)
  .some((row) => rangeHasGuard(row, 0, row ? row.length - 1 : -1));
const rowAllBlank = (line) => !line || line.every((cell) => !cell || cell.ch === " " || cell.ch === "");
// Before overwriting cell c, blank the far half of any wide
// char that c belongs to.
function clearPairAt(line, c) {
  if (isCont(line, c) && isWideHead(line, c - 1)) line[c - 1] = { ch: " ", st: null };
  if (isWideHead(line, c) && isCont(line, c + 1)) line[c + 1] = { ch: " ", st: null };
}
// --- Rectangular area ops (DECERA CSI Pt;Pl;Pb;Pr $ z,
// DECSERA CSI Pt;Pl;Pb;Pr $ {, DECFRA CSI Pc;Pt;Pl;Pb;Pr
// $ x, DECCARA CSI Pt;Pl;Pb;Pr;Ps... $ r, DECRARA
// CSI Pt;Pl;Pb;Pr;Ps... $ t, DECCRA
// CSI Pts;Pls;Pbs;Prs;Pps;Ptd;Pld;Ppd $ v, DECSACE
// CSI Ps * x selecting the DECCARA/DECRARA extent;
// VT400/VT420, xterm ctlseqs) ---
// Coordinates are 1-based inclusive on the visible screen
// (in the main buffer the last screenRows scrollback rows,
// so scrollback above the screen is never touched; in alt
// the alt screen itself). Omitted/0 Pt and Pl default to
// 1, Pb and Pr to the screen bottom/right; every value
// clamps to the screen, and a rectangle left inverted
// (Pt > Pb or Pl > Pr after defaults/clamping) is ignored
// whole. Origin mode (DECOM) counts rows from the scroll
// region top and columns from the left margin, clamped
// inside that rectangle, mirroring CUP; without origin
// the scroll region and margins do not limit the area
// (VT510: not affected by the page margins). Extra
// parameters past the rectangle are ignored (xterm
// Param() caliber) except DECCARA/DECRARA, whose
// parameters past Pr are the attribute list, and
// DECCRA's parameters past Prs are its source page,
// target top/left and target page (eight in all); a
// private prefix, a doubled
// intermediate or colon sub-parameters are a different
// control and never reach here. The cursor and any
// wrap-pending are untouched, as in xterm. DECERA erases
// protected and SPA-guarded cells too and leaves plain
// blanks, the ED/EL caliber (never the current pen);
// DECSERA keeps DECSCA protected cells only -- a
// guarded-only cell erases -- and erased cells keep
// their rendition, the DECSED/DECSEL caliber; DECFRA
// fills in the current SGR pen, current DECSCA setting
// and current guarded state, as printing does,
// and its Pc must be 32..126 or 160..255 (VT510) or the
// whole sequence is ignored. DECCARA/DECRARA change or
// reverse rendition in place (characters, DECSCA
// protection and the current pen untouched; protected
// cells are not exempt, protection is selective-erase
// only). Their Ps list applies cumulatively in order,
// an omitted or empty Ps defaults to 0 (VT510), and
// only the VT/xterm attribute set is recognised --
// every other value (dim 2, italic 3, strike 9, colors,
// ...) is ignored, never widened to full SGR. DECCARA:
// 0 clears bold/underline/blink/inverse (xterm ctlseqs:
// SGR 0 here resets modes 1/4/5/7 only, so conceal --
// the xterm extension 8 -- survives 0 and needs 28, and
// dim/italic/strike/overline/colors/underline color are
// likewise untouched), 1/4/5/7/8 set bold / single
// underline / slow blink / inverse / conceal (the SGR
// caliber: 4 replaces a styled underline with single,
// 5 replaces fast blink with slow), 22/24/25/27/28
// clear bold / underline (its SGR 58 color kept, as
// SGR 24) / blink / inverse / conceal; 22 clears bold
// only, never dim (VT510 "no bold"). DECRARA reverses
// only 0/1/4/5/7/8: 0 reverses bold/underline/blink/
// inverse (not conceal), 1/7/8 toggle bold/inverse/
// conceal, 4 toggles underline off (any style) or to
// single, 5 toggles blink off (slow or fast) or to
// slow; 22/24/25/27/28 do not reverse anything and are
// ignored (VT510: all other values ignored). DECSACE
// (CSI Ps * x; $ x above is DECFRA) selects the extent
// of DECCARA/DECRARA only -- DECERA/DECSERA/DECFRA/
// DECCRA are always exact rectangles. Ps 0 (the VT510
// default, so also the power-on/RIS state and the
// omitted-Ps value) and Ps 1 are the stream extent:
// Pt;Pl and Pb;Pr are the start and end cells and the
// change runs from start to end wrapping at the screen
// edges (first row start..right edge, middle rows
// whole, last row left edge..end; a single row is just
// start..end). Ps 2 is the exact rectangle. Any other
// Ps, extra parameters, a private prefix, a doubled
// intermediate or colon sub-parameters leave the
// setting untouched. Coordinates default/clamp exactly
// as the rectangle ones (origin mode counts the start
// and end from the region top + left margin, clamped
// inside), but the wrapping itself ignores origin mode
// (ctlseqs): a stream row segment runs to the screen
// edge, not to the margin, even under DECOM. A stream
// whose end precedes its start in row-major order
// (Pb < Pt, or same row Pr < Pl) is ignored whole;
// Pl > Pr across rows is a valid stream, not an
// inverted rectangle. In stream extent only cells
// where a character was drawn are affected (ctlseqs):
// here that is an existing sparse cell (a styled space
// counts, it was drawn); undrawn positions are neither
// changed nor materialised, and no rows are created.
// In rectangle extent undrawn cells are first filled
// with a space, as before (materialised below). A
// wide char straddling the rectangle edge is never
// split: erasing or filling one half takes the whole
// char (blanking the far half outside the rectangle),
// a DECSCA-protected wide char survives DECSERA whole
// (a guarded-only one erases whole), and
// DECCARA/DECRARA apply to both halves exactly once
// (never a double reversal). Erase ops never
// materialise rows for empty area; DECFRA does, down to
// its bottom row, and so do DECCARA/DECRARA in
// rectangle extent (xterm's grid is dense:
// inverse/underline blanks paint, and a later reversal
// must see the toggled state) -- in stream extent they
// materialise nothing (drawn cells only, above). A row
// left all blank by erase/fill detaches from its wrap
// predecessor (DECSEL caliber); a partial edit keeps
// the wrapped flag, like ECH/ICH/DCH here, and an
// attribute-only change never detaches it.
// DECCRA copies the source rectangle cell for cell --
// character, rendition, DECSCA protection and SPA
// guard together,
// deep-copied so later edits to either side never alias
// -- to the target top/left on the target page. This is
// a single-page terminal: Pps/Ppd omitted or 0 default
// to page 1 (VT510), and a page other than 1 does not
// exist, so the whole sequence is ignored. The target
// top/left default to 1;1, count from the same origin
// as the source rectangle (scroll-region top + left
// margin under DECOM, screen top-left otherwise) and
// clamp into those bounds like every other rectangle
// coordinate here; the copied extent then clips at the
// bottom/right bound, never wrapping or scrolling.
// The source is snapshotted before any write, so an
// overlapping copy has memmove semantics. A protected
// or guarded destination cell is overwritten like any
// other (copy is not selective erase) and the copied
// protection/guard is the source cell's, never the
// current DECSCA/guarded setting;
// the current pen, cursor and wrap-pending are
// untouched. Empty source cells copy as plain blanks
// (the dense-grid caliber) and destination rows
// materialise down to the clipped bottom, as DECFRA
// does. Wide chars are never split: a source edge
// cutting one copies that cell as a plain blank (the
// far half outside the source is untouched, the
// rectangle does not expand), overwriting one half at
// the destination blanks the far half outside the
// destination rectangle, and a copied head whose
// continuation clips off the right bound becomes a
// plain blank instead of an orphan.
function rectBounds(term) {
  const base = screenTop(term), region = regionOf(term);
  const m = marginsOf(term), org = term.originMode;
  return {
    topBound: base + (org ? region.top : 0),
    bottomBound: base + (org ? region.bottom : term.screenRows - 1),
    leftBound: org ? m.left : 0,
    rightBound: org ? m.right : term.cols - 1,
  };
}
// The four coordinates with defaults/clamping/origin
// counting applied, before any validity rule: rectangle
// ops reject either inversion, a DECSACE stream rejects
// only an end before its start in row-major order.
function rectCoords(term, params, at) {
  const { topBound, bottomBound, leftBound, rightBound } =
    rectBounds(term);
  const coord = (v, dflt, origin, lo, hi) => Math.max(lo,
    Math.min(hi, origin + (v == null || v === 0 ? dflt : v) - 1));
  const top = coord(params[at], 1, topBound, topBound, bottomBound);
  const left = coord(params[at + 1], 1, leftBound, leftBound, rightBound);
  const bottom = coord(params[at + 2], term.screenRows,
    topBound, topBound, bottomBound);
  const right = coord(params[at + 3], term.cols,
    leftBound, leftBound, rightBound);
  return { top, left, bottom, right };
}
function rectArea(term, params, at) {
  const r = rectCoords(term, params, at);
  return r.top > r.bottom || r.left > r.right ? null : r;
}
// One cell's DECCARA (reverse=false) / DECRARA
// (reverse=true) attribute list, in order; see the
// rectangular-area comment above for the exact set.
function rectAttr(st, attrs, reverse) {
  for (const raw of attrs) {
    const p = raw == null ? 0 : raw; // omitted Ps = 0
    if (reverse) {
      if (p === 0) {
        st.bold = !st.bold;
        st.underline = st.underline ? 0 : 1;
        st.blink = st.blink ? 0 : 5;
        st.inverse = !st.inverse;
      }
      else if (p === 1) st.bold = !st.bold;
      else if (p === 4) st.underline = st.underline ? 0 : 1;
      else if (p === 5) st.blink = st.blink ? 0 : 5;
      else if (p === 7) st.inverse = !st.inverse;
      else if (p === 8) st.conceal = !st.conceal;
    } else {
      if (p === 0) {
        st.bold = false; st.underline = 0;
        st.blink = 0; st.inverse = false;
      }
      else if (p === 1) st.bold = true;
      else if (p === 4) st.underline = 1;
      else if (p === 5) st.blink = 5;
      else if (p === 7) st.inverse = true;
      else if (p === 8) st.conceal = true;
      else if (p === 22) st.bold = false;
      else if (p === 24) st.underline = 0;
      else if (p === 25) st.blink = 0;
      else if (p === 27) st.inverse = false;
      else if (p === 28) st.conceal = false;
    }
  }
}
function applyRect(term, params, final) {
  let r, detach = null; // DECCRA detaches at the target
  if (final === "x") { // DECFRA
    const pc = params[0];
    if (pc == null || !((pc >= 32 && pc <= 126)
        || (pc >= 160 && pc <= 255))) return;
    r = rectArea(term, params, 1);
    if (!r) return;
    const ch = String.fromCodePoint(pc);
    ensureRow(term, r.bottom);
    for (let row = r.top; row <= r.bottom; row++) {
      const line = term.rows[row];
      while (line.length <= r.right) line.push({ ch: " ", st: null });
      for (let c = r.left; c <= r.right; c++) {
        clearPairAt(line, c);
        const cell = { ch, st: { ...term.style } };
        if (term.protect === 1) cell.prot = true;
        if (term.guarded) cell.guard = true;
        line[c] = cell;
      }
    }
  } else if (final === "r" || final === "t") {
    // DECCARA ($ r) / DECRARA ($ t): attributes past Pr,
    // defaulting to [0] when the list is absent entirely.
    // DECSACE extent: 2 = exact rectangle (materialising
    // undrawn cells), 0/1 = stream start..end wrapping
    // at the screen edges, drawn cells only.
    const stream = (term.attrExtent | 0) !== 2;
    r = stream ? rectCoords(term, params, 0)
      : rectArea(term, params, 0);
    if (!r || (stream && (r.top > r.bottom
        || (r.top === r.bottom && r.left > r.right)))) return;
    const attrs = params.length > 4 ? params.slice(4) : [0];
    if (!stream) ensureRow(term, r.bottom);
    const done = new Set(); // wide pair: apply once only
    for (let row = r.top; row <= r.bottom; row++) {
      // Stream row segment: wrapping ignores origin mode,
      // so segments run to the screen edges; the start
      // and end columns themselves were already counted
      // and clamped by rectCoords. Rectangle: r.left..
      // r.right on every row, as before.
      const segLeft = !stream || row === r.top ? r.left : 0;
      const segRight = !stream || row === r.bottom
        ? r.right : term.cols - 1;
      let line = term.rows[row];
      if (!line) {
        if (stream) continue; // undrawn row: never made
        line = term.rows[row]; // ensureRow made it
      }
      if (!stream)
        while (line.length <= segRight)
          line.push({ ch: " ", st: null });
      for (let c = segLeft; c <= segRight; c++) {
        if (stream && !line[c]) continue; // undrawn cell
        const pair = isCont(line, c) ? c - 1
          : isWideHead(line, c) && isCont(line, c + 1) ? c + 1 : -1;
        for (const cc of pair >= 0 ? [c, pair] : [c]) {
          const key = row + ":" + cc;
          if (done.has(key)) continue;
          done.add(key);
          const cell = line[cc];
          if (!cell) continue;
          if (!cell.st) cell.st = blankStyle();
          rectAttr(cell.st, attrs, final === "t");
        }
      }
    }
    return; // content unchanged: no wrapped detach below
  } else if (final === "v") { // DECCRA copy
    const page = (v) => (v == null || v === 0 ? 1 : v);
    if (page(params[4]) !== 1 || page(params[7]) !== 1) return;
    r = rectArea(term, params, 0);
    if (!r) return;
    const b = rectBounds(term);
    const coord = (v, origin, lo, hi) => Math.max(lo,
      Math.min(hi, origin + (v == null || v === 0 ? 1 : v) - 1));
    const dTop = coord(params[5], b.topBound, b.topBound, b.bottomBound);
    const dLeft = coord(params[6], b.leftBound, b.leftBound, b.rightBound);
    const height = Math.min(r.bottom - r.top, b.bottomBound - dTop);
    const width = Math.min(r.right - r.left, b.rightBound - dLeft);
    const dBottom = dTop + height, dRight = dLeft + width;
    // Snapshot the source first (memmove overlap), with
    // wide chars cut by the source edge blanked whole.
    const snap = [];
    for (let i = 0; i <= height; i++) {
      const line = term.rows[r.top + i] || [];
      const rowCells = [];
      for (let j = 0; j <= width; j++) {
        const c = r.left + j, cell = line[c];
        const cut = (isCont(line, c) && c === r.left)
          || (isWideHead(line, c) && c === r.right
            && isCont(line, c + 1));
        if (!cell || cut) rowCells.push({ ch: " ", st: null });
        else {
          const copy = { ch: cell.ch,
            st: cell.st ? { ...cell.st } : null };
          if (cell.prot) copy.prot = true;
          if (cell.guard) copy.guard = true;
          rowCells.push(copy);
        }
      }
      snap.push(rowCells);
    }
    ensureRow(term, dBottom);
    // Blank far halves of wide chars the destination
    // overwrites, all before writing: clearing pair by
    // pair while writing would blank a just-copied head
    // when its continuation cell is reached.
    for (let row = dTop; row <= dBottom; row++) {
      const line = term.rows[row];
      while (line.length <= dRight) line.push({ ch: " ", st: null });
      for (let c = dLeft; c <= dRight; c++) clearPairAt(line, c);
    }
    for (let i = 0; i <= height; i++) {
      const line = term.rows[dTop + i];
      for (let j = 0; j <= width; j++) {
        let cell = snap[i][j];
        // A copied wide head at the clipped right edge
        // has no room for its continuation: plain blank.
        if (j === width && cell.ch !== "" && charWidth(cell.ch) === 2)
          cell = { ch: " ", st: null };
        line[dLeft + j] = cell;
      }
    }
    detach = { top: dTop, bottom: dBottom };
  } else { // DECERA ($ z) / DECSERA ($ {)
    r = rectArea(term, params, 0);
    if (!r) return;
    const blank = final === "z" ? blankCell
      : (l, c) => selectiveBlank(l, c); // DECSERA: DECSCA bit only
    for (let row = r.top; row <= r.bottom; row++) {
      const line = term.rows[row];
      if (!line) continue;
      for (let c = r.left; c <= r.right; c++) blank(line, c);
    }
  }
  const det = detach || r;
  for (let row = det.top; row <= det.bottom; row++) {
    const line = term.rows[row];
    if (line && rowAllBlank(line)) {
      clearWrapped(line); clearWrapped(term.rows[row + 1]);
    }
  }
}
// Repair orphaned wide halves after insert/delete/truncate.
function fixLine(line) {
  for (let c = 0; c < line.length; c++) {
    if (isCont(line, c) && !isWideHead(line, c - 1)) line[c] = { ch: " ", st: null };
    else if (isWideHead(line, c) && !isCont(line, c + 1)) line[c] = { ch: " ", st: null };
  }
}
// A row with .wrapped === true is an autowrap continuation
// of the row above (xterm BufferLine.isWrapped): the two
// are one logical line and resize reflow joins/splits them
// together. Explicit LF/CR lines carry no flag and never
// merge. Erasing a whole row, overwriting a continuation
// row from column 0, or shifting rows so a continuation's
// predecessor changes clears the flag (content stays, it
// just becomes its own logical line).
const clearWrapped = (row) => { if (row) delete row.wrapped; };
// --- Left/right margins (DECLRMM ?69 / DECSLRM) ---
// xterm semantics: ?69 enables margin mode, CSI Pl;Pr s
// then sets the margins (without ?69 that sequence is
// SCOSC save-cursor, never margins). Resetting ?69
// restores full-width margins. Set/reset and DECSLRM all
// home the cursor (homeCursor: region top + left margin
// under origin mode, screen top-left otherwise, the same
// caliber as DECOM/DECSTBM). Inside the margins, wrap,
// cursor motion and scrolling/editing stop at the margin
// columns and columns outside the margins are preserved;
// a cursor outside the margins keeps absolute positioning
// and movement in its outside segment (see cursorRight /
// cursorLeft / segmentRight for the exact rules).
const marginsOf = (term) => term.margins || { left: 0, right: term.cols - 1 };
const fullMargins = (term) => ({ left: 0, right: term.cols - 1 });
const narrowMargins = (term) => {
  const m = marginsOf(term);
  return !!term.marginMode && (m.left > 0 || m.right < term.cols - 1);
};
const inMargins = (term, col = term.col) => {
  const m = marginsOf(term);
  return col >= m.left && col <= m.right;
};
// Visual cursor column: wrap-pending sits one past the
// right margin (or screen edge) but displays/reports on it.
const effCol = (term) => term.wrapPending ? Math.max(0, term.col - 1) : term.col;
// Right bound for ICH/DCH/insert-mode shifts: the right
// margin for a cursor inside the margins, else the screen
// edge. With margin mode on, a cursor outside the margins
// makes ICH/DCH (and insert-mode shifting) a no-op, as in
// xterm (InsertChar/DeleteChar return early there); ECH
// and EL/ED ignore the margins entirely (see case "X").
function segmentRight(term, col) {
  if (!term.marginMode) return term.cols - 1;
  const m = marginsOf(term);
  return col < m.left ? m.left - 1 : col <= m.right ? m.right : term.cols - 1;
}
const blankCellObj = () => ({ ch: " ", st: null });
function writeSegment(line, col, segRight, seg) {
  while (line.length <= segRight) line.push(blankCellObj());
  for (let c = col; c <= segRight; c++) line[c] = seg[c - col] || blankCellObj();
  // Trim trailing plain blanks, but never below col: the
  // caller may print at col next and must not leave holes.
  while (line.length > col && line[line.length - 1]
      && isPlainBlank(line[line.length - 1])) line.pop();
  fixLine(line);
}
function insertCells(term, line, col, count) {
  if (term.marginMode && !inMargins(term, col)) return;
  const segRight = segmentRight(term, col);
  if (col > segRight || count <= 0) return;
  count = Math.min(count, segRight - col + 1);
  const seg = [];
  for (let c = col; c <= segRight; c++) seg.push(line[c] || blankCellObj());
  for (let k = 0; k < count; k++) seg.unshift(blankCellObj());
  seg.length = segRight - col + 1;
  writeSegment(line, col, segRight, seg);
}
function deleteCells(term, line, col, count) {
  if (term.marginMode && !inMargins(term, col)) return;
  const segRight = segmentRight(term, col);
  if (col > segRight || count <= 0) return;
  count = Math.min(count, segRight - col + 1);
  const seg = [];
  for (let c = col; c <= segRight; c++) seg.push(line[c] || blankCellObj());
  seg.splice(0, count);
  while (seg.length < segRight - col + 1) seg.push(blankCellObj());
  writeSegment(line, col, segRight, seg);
}
// Scroll only the margin columns of rows top..bottom;
// columns outside the margins keep their screen position
// on every row. Scrolled-out margin segments are
// discarded (xterm does not save partial-width scrolls to
// scrollback). Affected rows stop being wrap continuations:
// their margin segment's predecessor changed.
function scrollCols(term, top, bottom, n, down) {
  const { left, right } = marginsOf(term);
  n = Math.min(n, bottom - top + 1);
  if (n <= 0 || bottom < top) return;
  ensureRow(term, bottom);
  const segs = [];
  for (let r = top; r <= bottom; r++) {
    const line = term.rows[r] || [], seg = [];
    for (let c = left; c <= right; c++) seg.push(line[c] || blankCellObj());
    segs.push(seg);
  }
  const blankSeg = () => Array.from({ length: right - left + 1 }, blankCellObj);
  const moved = down
    ? [...Array.from({ length: n }, blankSeg), ...segs.slice(0, segs.length - n)]
    : [...segs.slice(n), ...Array.from({ length: n }, blankSeg)];
  for (let r = top; r <= bottom; r++) {
    const line = term.rows[r];
    while (line.length <= right) line.push(blankCellObj());
    for (let c = left; c <= right; c++) line[c] = moved[r - top][c - left];
    while (line.length && line[line.length - 1]
        && isPlainBlank(line[line.length - 1])) line.pop();
    fixLine(line);
    clearWrapped(line);
  }
  clearWrapped(term.rows[bottom + 1]);
}
function scrollRegion(term, top, bottom, n, down, marginCols = false) {
  if (marginCols && narrowMargins(term)) {
    scrollCols(term, top, bottom, n, down);
    return;
  }
  n = Math.min(n, bottom - top + 1);
  for (let k = 0; k < n; k++) {
    if (down) {
      term.rows.splice(bottom, 1); term.rows.splice(top, 0, []);
      clearWrapped(term.rows[top + 1]); // predecessor is now the blank
    } else {
      term.rows.splice(top, 1); term.rows.splice(bottom, 0, []);
      clearWrapped(term.rows[top]); // its predecessor scrolled off
    }
  }
  while (term.rows.length < term.screenRows) term.rows.push([]);
  term.rows.length = Math.min(term.rows.length, term.screenRows);
}
const regionOf = (term) => term.region || { top: 0, bottom: term.screenRows - 1 };
// Origin mode (DECOM, DEC private mode 6): cursor
// addressing is relative to the scroll region's top-left
// (column origin is the left margin when DECLRMM ?69
// margins are set, else column 1)
// and the cursor cannot move outside the region. Setting
// or resetting the mode homes the cursor (region top-left
// when set, screen top-left when reset), as does DECSTBM.
// In the main buffer the region is screen-relative: the
// visible screen is the last screenRows scrollback rows,
// so bounds are offset by that window's top. Alt bounds
// are the alt screen's own rows.
const screenTop = (term) => term.alt ? 0
  : Math.max(0, term.rows.length - term.screenRows);
function originBounds(term) {
  const { top, bottom } = regionOf(term);
  const base = screenTop(term);
  return { top: base + top, bottom: base + bottom };
}
function clampOrigin(term) {
  if (!term.originMode) return;
  const b = originBounds(term), m = marginsOf(term);
  term.row = Math.max(b.top, Math.min(b.bottom, term.row));
  term.col = Math.max(m.left, Math.min(m.right, term.col));
  ensureRow(term, term.row);
}
// Home: origin mode homes to the region top + left
// margin; otherwise screen top-left (column 1), even
// when margins are set. DECOM, DECSTBM, DECLRMM and
// DECSLRM all home through here.
function homeCursor(term) {
  term.row = term.originMode ? originBounds(term).top : screenTop(term);
  term.col = term.originMode ? marginsOf(term).left : 0;
  term.wrapPending = false;
  ensureRow(term, term.row);
}
// CUF/HPR: a cursor at or left of the right margin stops
// at the right margin (entering the margins from the left
// is allowed, crossing the right margin is not); a cursor
// already right of the margin moves to the screen edge.
// Wrap-pending CUF stays on the margin/edge it pends on.
function cursorRight(term, n, wasPending) {
  const m = marginsOf(term);
  if (wasPending) { term.col = Math.min(term.col - 1, term.cols - 1); return; }
  if (term.marginMode && term.col > m.right)
    term.col = Math.min(term.col + n, term.cols - 1);
  else if (term.marginMode) term.col = Math.min(term.col + n, m.right);
  else term.col = Math.min(term.col + n, term.cols - 1);
}
// CUB/HPB/BS: a cursor at or right of the left margin
// stops at the left margin (entering from the right is
// allowed, crossing the left margin is not); a cursor
// already left of the margin moves to column 1.
function cursorLeft(term, n) {
  const m = marginsOf(term);
  if (term.marginMode && term.col >= m.left)
    term.col = Math.max(term.col - n, m.left);
  else term.col = Math.max(term.col - n, 0);
}
// --- Tab stops (HT / HTS ESC H / TBC CSI g / CHT CSI I /
// CBT CSI Z) ---
// Per-buffer set of 0-based stop columns, defaults every 8
// (8,16,...). Forward tabbing is bounded like CUF/HT
// always was here: a cursor at or left of the right margin
// stops at the right margin, a cursor right of it may use
// stops out to the screen edge; with no further stop it
// lands on that bound. Backward tabbing is the CUB mirror:
// a cursor at or right of the left margin floors at the
// left margin, a cursor left of it floors at column 1.
// Wrap-pending acts from the displayed edge/margin column
// and clears (BS/CUB caliber); HTS/TBC set/clear that same
// displayed column. Resize follows xterm.js
// BufferSet.resize -> setupTabStops(newCols) on both
// buffers: fill every 8 columns starting from the last
// stop before the new width (the anchor; column 1 when
// there is none), which fills defaults into widened space
// and can resurrect a cleared stop or continue a custom
// anchor's spacing, exactly as xterm.js does; stops beyond
// the new width are kept and work again after widening
// back. A rows-only resize refills the same way (the
// geometry changed, so BufferSet.resize runs); only a
// same-size resize is a no-op and refills nothing, which
// matches xterm.js Terminal.resize returning early when
// neither dimension changed. Refill is anchor-based, not
// a defaults reset: a cleared stop before the anchor
// stays cleared, a custom anchor's spacing continues.
function defaultTabStops(cols) {
  const stops = new Set();
  for (let c = 8; c < cols; c += 8) stops.add(c);
  return stops;
}
const tabStopsOf = (term) =>
  term.tabStops || (term.tabStops = defaultTabStops(term.cols));
function fillTabStops(stops, newCols) {
  if (!stops || stops.has(newCols)) return; // xterm.js: i=newCols already a stop
  let anchor = 0;
  for (const c of stops) if (c < newCols && c > anchor) anchor = c;
  for (let c = anchor; c < newCols; c += 8) if (c > 0) stops.add(c);
}
function forwardTab(term, count) {
  const m = marginsOf(term), eff = effCol(term);
  const bound = term.marginMode && eff <= m.right ? m.right : term.cols - 1;
  const stops = tabStopsOf(term);
  let col = Math.min(eff, bound);
  for (let k = 0; k < count && col < bound; k++) {
    let next = Infinity;
    for (const c of stops) if (c > col && c < next) next = c;
    col = next === Infinity ? bound : Math.min(next, bound);
  }
  term.col = col; term.wrapPending = false; term.joinNext = false;
}
function backwardTab(term, count) {
  const m = marginsOf(term), eff = effCol(term);
  const floor = term.marginMode && eff >= m.left ? m.left : 0;
  const stops = tabStopsOf(term);
  let col = Math.max(eff, floor);
  for (let k = 0; k < count && col > floor; k++) {
    let prev = -Infinity;
    for (const c of stops) if (c < col && c > prev) prev = c;
    col = prev === -Infinity ? floor : Math.max(prev, floor);
  }
  term.col = col; term.wrapPending = false; term.joinNext = false;
}
// Column a CR/NEL/CNL/CPL returns to: the left margin
// when the cursor is inside the margins (or origin mode,
// which keeps it there), else column 1.
const carriageCol = (term) =>
  (term.originMode || (term.marginMode && inMargins(term, effCol(term))))
    ? marginsOf(term).left : 0;
// Scroll the main buffer's visible scroll region in place
// (sub-region origin mode): lines above/below the region
// stay put; the line scrolled out of a sub-region is
// discarded, as in xterm (only top-anchored scrolling
// saves lines to scrollback, handled in lineFeed).
function scrollMainRegion(term, down) {
  const b = originBounds(term);
  if (narrowMargins(term)) { scrollCols(term, b.top, b.bottom, 1, down); return; }
  ensureRow(term, b.bottom);
  if (down) {
    term.rows.splice(b.bottom, 1); term.rows.splice(b.top, 0, []);
    clearWrapped(term.rows[b.top + 1]);
  } else {
    term.rows.splice(b.top, 1); term.rows.splice(b.bottom, 0, []);
    clearWrapped(term.rows[b.top]);
  }
}
function lineFeed(term) {
  const wasIn = inMargins(term, effCol(term));
  term.wrapPending = false;
  if (!term.alt && term.originMode) {
    const b = originBounds(term);
    if (term.row >= b.bottom) {
      if (regionOf(term).top === 0 && !narrowMargins(term)) {
        // Top-anchored region: insert the blank below the
        // region instead of discarding its top line, so
        // scrolled lines stay in scrollback and lines
        // below the region keep their screen position.
        // With narrow margins the scroll is column-only
        // (scrollMainRegion/scrollCols) and the scrolled-out
        // margin segment is discarded, as in xterm.
        ensureRow(term, b.bottom);
        term.rows.splice(b.bottom + 1, 0, []);
        term.row = b.bottom + 1;
      } else {
        scrollMainRegion(term, false);
        term.row = b.bottom;
      }
    } else term.row++;
    ensureRow(term, term.row);
    return;
  }
  if (!term.alt) {
    // Narrow margins, cursor inside them at the visible
    // region bottom: scroll only the margin columns so
    // outside columns keep their screen position, instead
    // of appending a scrollback row that shifts them.
    if (narrowMargins(term) && wasIn) {
      const { top, bottom } = regionOf(term), base = screenTop(term);
      if (term.row === base + bottom) {
        scrollCols(term, base + top, base + bottom, 1, false);
        return;
      }
    }
    term.row++; ensureRow(term, term.row); return;
  }
  const { top, bottom } = regionOf(term);
  if (term.row === bottom && (!term.marginMode || wasIn))
    scrollRegion(term, top, bottom, 1, false, true);
  else if (term.row < term.screenRows - 1) term.row++;
  else scrollRegion(term, 0, term.screenRows - 1, 1, false);
}
function reverseIndex(term) {
  const wasIn = inMargins(term, effCol(term));
  term.wrapPending = false;
  if (!term.alt && term.originMode) {
    const b = originBounds(term);
    if (term.row <= b.top) { scrollMainRegion(term, true); term.row = b.top; }
    else term.row--;
    ensureRow(term, term.row);
    return;
  }
  if (!term.alt) {
    if (narrowMargins(term) && wasIn) {
      const { top, bottom } = regionOf(term), base = screenTop(term);
      if (term.row === base + top) {
        scrollCols(term, base + top, base + bottom, 1, true);
        return;
      }
    }
    term.row = Math.max(0, term.row - 1); return;
  }
  const { top, bottom } = regionOf(term);
  if (term.row === top && (!term.marginMode || wasIn))
    scrollRegion(term, top, bottom, 1, true, true);
  else term.row = Math.max(0, term.row - 1);
}
// Cell a combining / ZWJ-joined char attaches to: the last
// printed cell left of the cursor.
function attachCell(term) {
  const line = curLine(term);
  let c = Math.min(term.col, term.cols) - 1;
  if (isCont(line, c)) c--;
  return c >= 0 && line[c] && line[c].ch !== "" ? line[c] : null;
}
function putChar(term, ch) {
  const w = charWidth(ch);
  if (w === 0) {
    const cell = attachCell(term);
    if (cell) cell.ch += ch;
    if (ch === "\u200d") term.joinNext = true;
    return;
  }
  if (term.joinNext) {
    term.joinNext = false;
    const cell = attachCell(term);
    if (cell) { cell.ch += ch; return; }
  }
  const m = marginsOf(term);
  // Wrap target column: the left margin when the pending /
  // wide-char edge is the right margin, else column 1
  // (printing outside the margins wraps at the screen edge
  // back to column 1, as in xterm).
  const wrapTo = (edgeCol) =>
    (term.marginMode && edgeCol >= m.left && edgeCol <= m.right) ? m.left : 0;
  let wrappedNow = false;
  const doWrap = (edgeCol) => {
    term.col = wrapTo(edgeCol); lineFeed(term); wrappedNow = true;
    const line = curLine(term);
    line.wrapped = true;
    // Leading margin blanks are filler, not typed content:
    // pad-mark them so reflow drops them instead of joining
    // them into the logical line as spaces.
    while (line.length < term.col) line.push({ ch: " ", st: null, pad: true });
  };
  if (term.wrapPending) {
    const pendingCol = term.col - 1;
    term.wrapPending = false;
    if (term.wrapMode) doWrap(pendingCol);
    else term.col = Math.min(pendingCol, term.cols - 1);
  }
  if (term.col >= term.cols) term.col = term.cols - 1;
  const colBefore = term.col;
  const rightEdge = (term.marginMode && inMargins(term, colBefore))
    ? m.right : term.cols - 1;
  if (w === 2 && term.col === rightEdge) {
    // A wide char never splits across the right margin /
    // line end: blank that cell and wrap the whole char
    // (xterm), or drop it to a blank when autowrap is off.
    const line = curLine(term);
    while (line.length < term.col) line.push({ ch: " ", st: null });
    clearPairAt(line, term.col);
    // pad: filler blank, not typed content; reflow drops it
    // instead of turning it into a real space.
    line[term.col] = { ch: " ", st: { ...term.style }, pad: true };
    if (!term.wrapMode) return;
    doWrap(rightEdge);
  }
  // Printing from column 1 / the left margin other than via
  // autowrap (CR/CUP then print) starts a new logical line.
  if (!wrappedNow && (term.col === 0
      || (term.marginMode && term.col === m.left))) clearWrapped(curLine(term));
  const line = curLine(term);
  while (line.length < term.col) line.push({ ch: " ", st: null });
  if (term.insertMode) insertCells(term, line, term.col, w); // ANSI 4, segment-bound
  clearPairAt(line, term.col);
  if (w === 2) clearPairAt(line, term.col + 1);
  line[term.col] = { ch, st: { ...term.style } };
  if (w === 2) line[term.col + 1] = { ch: "", st: { ...term.style } };
  if (term.protect === 1) { // DECSCA protected at write time
    line[term.col].prot = true;
    if (w === 2) line[term.col + 1].prot = true;
  }
  if (term.guarded) { // SPA guarded at write time
    line[term.col].guard = true;
    if (w === 2) line[term.col + 1].guard = true;
  }
  term.col += w;
  if (term.col > rightEdge) {
    if (term.wrapMode) { term.col = rightEdge + 1; term.wrapPending = true; }
    else term.col = rightEdge;
  }
}
function saveCursor(term) {
  // DECSC also saves origin mode, autowrap and the
  // left/right margins + ?69 state (VT/xterm). A pending
  // wrap saves the margin/edge column it pends on.
  term.saved = { row: term.row,
    col: Math.min(effCol(term), term.cols - 1),
    style: { ...term.style }, alt: term.alt,
    sgrFg: term.sgrFg ?? null, sgrBg: term.sgrBg ?? null,
    sgrUl: term.sgrUl ?? null,
    originMode: term.originMode, wrapMode: term.wrapMode,
    protect: term.protect | 0,
    marginMode: !!term.marginMode, margins: { ...marginsOf(term) } };
}
function restoreCursor(term) {
  const s = term.saved;
  if (!s) return;
  term.row = term.alt ? Math.min(s.row, term.screenRows - 1) : s.row;
  term.col = Math.min(s.col, term.cols - 1);
  term.style = { ...s.style };
  if (s.sgrFg !== undefined) term.sgrFg = s.sgrFg;
  if (s.sgrBg !== undefined) term.sgrBg = s.sgrBg;
  if (s.sgrUl !== undefined) term.sgrUl = s.sgrUl;
  if (s.originMode !== undefined) term.originMode = s.originMode;
  if (s.wrapMode !== undefined) term.wrapMode = s.wrapMode;
  if (s.protect !== undefined) term.protect = s.protect;
  if (s.marginMode !== undefined) {
    term.marginMode = s.marginMode;
    term.margins = s.marginMode && s.margins
      ? clampMargins(term, s.margins) : fullMargins(term);
  }
  term.wrapPending = false; term.joinNext = false;
  ensureRow(term, term.row);
  clampOrigin(term);
}
// Clamp a margins pair into the current geometry, keeping
// left < right whenever the screen is at least 2 columns.
function clampMargins(term, m) {
  if (term.cols <= 1) return { left: 0, right: 0 };
  const right = Math.max(1, Math.min(m.right, term.cols - 1));
  const left = Math.max(0, Math.min(m.left, right - 1));
  return { left, right };
}
// DECSET 47/1047/1049 enter, DECRST leave, xterm semantics:
// 47 = alt (contents kept between switches), 1047 = alt
// clearing first / leave clearing alt, 1048 = save/restore
// cursor as DECSC/DECRC, 1049 = 1048 + 1047 combined.
// Re-entering while already in alt, or leaving while in
// main, is a no-op: the stashed main buffer and the saved
// cursor are never overwritten by a malformed sequence.
function enterAlt(term, mode) {
  if (term.alt) return;
  if (mode === 1049) saveCursor(term);
  term.main = { rows: term.rows, row: term.row, col: term.col,
    scrollTop: term.scrollTop, region: term.region,
    originMode: term.originMode,
    marginMode: !!term.marginMode, margins: { ...marginsOf(term) },
    tabStops: term.tabStops,
    wrapPending: term.wrapPending,
    altStartRow: Math.min(term.row, term.screenRows - 1) };
  term.alt = true;
  if (mode === 47 && term.altSaved) {
    term.rows = term.altSaved.rows; term.region = term.altSaved.region;
    term.scrollTop = term.altSaved.scrollTop;
    term.originMode = !!term.altSaved.originMode;
    term.marginMode = !!term.altSaved.marginMode;
    term.margins = term.marginMode && term.altSaved.margins
      ? clampMargins(term, term.altSaved.margins) : fullMargins(term);
    term.tabStops = term.altSaved.tabStops || defaultTabStops(term.cols);
    normalizeScreen(term, term.rows);
  } else {
    term.rows = blankScreen(term); term.region = null; term.scrollTop = null;
    term.originMode = false;
    term.marginMode = false; term.margins = fullMargins(term);
    term.tabStops = defaultTabStops(term.cols); // fresh alt, like margins
  }
  term.row = term.main.altStartRow;
  term.col = Math.min(term.col, term.cols - 1);
  term.wrapPending = false; term.joinNext = false;
  clampOrigin(term);
}
function exitAlt(term, mode) {
  if (!term.alt || !term.main) return;
  term.altSaved = mode === 1047 ? null
    : { rows: term.rows, region: term.region, scrollTop: term.scrollTop,
        originMode: term.originMode, tabStops: term.tabStops,
        marginMode: !!term.marginMode, margins: { ...marginsOf(term) } };
  const main = term.main;
  term.alt = false; term.main = null;
  term.rows = main.rows; term.region = main.region;
  term.scrollTop = main.scrollTop;
  term.originMode = !!main.originMode;
  term.marginMode = !!main.marginMode;
  term.margins = term.marginMode && main.margins
    ? clampMargins(term, main.margins) : fullMargins(term);
  term.tabStops = main.tabStops || defaultTabStops(term.cols);
  if (mode === 1049) {
    if (term.saved && !term.saved.alt) restoreCursor(term);
    else { term.row = main.row; term.col = Math.min(main.col, term.cols - 1); }
    const edge = term.marginMode ? marginsOf(term).right : term.cols - 1;
    term.wrapPending = main.wrapPending && term.col >= edge;
    if (term.wrapPending) term.col = edge + 1;
  } else {
    // No cursor restore: the alt cursor carries back,
    // offset from where it entered the alt screen.
    term.row = Math.max(0, main.row + (term.row - main.altStartRow));
    term.col = Math.min(term.col, term.cols - 1);
    term.wrapPending = false;
  }
  term.joinNext = false;
  ensureRow(term, term.row);
  clampOrigin(term);
}
function normalizeScreen(term, rows) {
  rows.length = Math.min(rows.length, term.screenRows);
  while (rows.length < term.screenRows) rows.push([]);
  for (const line of rows) {
    if (line.length > term.cols) line.length = term.cols;
    fixLine(line);
  }
  return rows;
}
// --- Main-buffer resize reflow (xterm semantics) ---
// Logical lines (a row plus its .wrapped continuations) are
// re-wrapped at the new width: narrowing splits, widening
// rejoins, explicit LF/CR lines never merge. Wide chars
// never split (a pad blank fills a 1-column remainder, as
// in putChar, and pad blanks from the old layout are dropped
// rather than becoming spaces). Cell styles travel with
// their cells. Cursor/saved-cursor positions map by logical
// offset within their line, wrap-pending preserved when the
// offset lands exactly on the new right edge. The alt
// buffer does not reflow (xterm): it is padded/truncated.
// Trailing plain blanks of a logical line are trimmed
// (background-styled blanks are content and stay); the
// scrollback cap still applies, dropping oldest rows.
const cellWidth = (cell) => (cell.ch === "" ? 0 : charWidth(cell.ch));
const isPlainBlank = (cell) => cell.ch === " " && !(cell.st && cell.st.bg);
function reflowRows(rows, newCols, points) {
  for (const row of rows) fixLine(row);
  const out = [];
  const mapped = points.map(() => null);
  let i = 0;
  while (i < rows.length) {
    let j = i + 1;
    while (j < rows.length && rows[j].wrapped) j++;
    // Collect the logical line's cells and each row's
    // starting logical offset / contributed width.
    const cells = [], rowStart = [], rowWidth = [], rowPadDrop = [];
    let width = 0;
    for (let r = i; r < j; r++) {
      rowStart.push(width);
      let kept = rows[r].slice();
      // Continuation rows printed at a left margin carry
      // pad-marked leading blanks: filler, not logical-line
      // spaces, so reflow drops them (cursor offsets below
      // subtract the same count).
      let padDrop = 0;
      if (r > i) while (kept.length && kept[0].pad) { kept.shift(); padDrop++; }
      rowPadDrop.push(padDrop);
      if (r < j - 1) { // wraps to next: drop the pad blank
        if (kept.length && kept[kept.length - 1].pad) kept.pop();
      } else {
        while (kept.length && (kept[kept.length - 1].pad
          || isPlainBlank(kept[kept.length - 1]))) kept.pop();
      }
      let w = 0;
      for (const cell of kept) w += cellWidth(cell);
      rowWidth.push(w); width += w;
      cells.push(...kept);
    }
    // Lay the cells out at the new width, recording the
    // display position of every logical offset boundary.
    const laid = [[]], bounds = new Map();
    let lr = 0, lc = 0, offset = 0;
    for (let k = 0; k < cells.length; k++) {
      const cell = cells[k];
      if (cell.ch === "") continue; // continuation, with head
      const w = cellWidth(cell) || 1;
      if (lc >= newCols) { laid.push([]); lr++; lc = 0; }
      if (w === 2 && lc === newCols - 1 && newCols > 1) {
        laid[lr].push({ ch: " ", st: cell.st ? { ...cell.st } : null, pad: true });
        laid.push([]); lr++; lc = 0;
      }
      bounds.set(offset, { row: lr, col: lc });
      if (w === 2) bounds.set(offset + 1, { row: lr, col: lc }); // on the head
      laid[lr].push(cell);
      if (w === 2) {
        const cont = cells[k + 1];
        laid[lr].push(cont && cont.ch === "" ? cont : { ch: "", st: cell.st });
      }
      lc += w; offset += w;
      bounds.set(offset, { row: lr, col: lc });
    }
    const groupStart = out.length;
    points.forEach((pt, pi) => {
      if (pt.row < i || pt.row >= j) return;
      const local = pt.row - i;
      // Cursor past a shortened non-final row clamps to that
      // row's end; past the final row it keeps its offset.
      const ptCol = Math.max(0, pt.col - rowPadDrop[local]);
      const col = local < j - i - 1
        ? Math.min(ptCol, rowWidth[local]) : ptCol;
      const at = rowStart[local] + col;
      let pos;
      if (at <= offset && bounds.has(at)) pos = { ...bounds.get(at) };
      else { // beyond the text: advance from the end position
        const v = lr * newCols + lc + Math.max(0, at - offset);
        pos = { row: Math.floor(v / newCols), col: v % newCols };
      }
      let pending = false;
      if (pos.col === newCols) pending = true; // after a full row
      else if (pt.pending && pos.col === 0 && pos.row > 0 && at > 0) {
        pos = { row: pos.row - 1, col: newCols }; pending = true;
      }
      while (laid.length <= pos.row) laid.push([]);
      mapped[pi] = { row: groupStart + pos.row, col: pos.col, pending };
    });
    laid.forEach((row, k) => { if (k > 0) row.wrapped = true; });
    out.push(...laid);
    i = j;
  }
  if (!out.length) out.push([]);
  if (out.length > MAX_ROWS) {
    const drop = out.length - MAX_ROWS;
    out.splice(0, drop);
    clearWrapped(out[0]);
    for (const m of mapped) if (m) m.row = Math.max(0, m.row - drop);
  }
  return { rows: out, mapped };
}
// Reflow one main-buffer state (the term itself, or the
// stashed main while alt is active) plus a main saved cursor.
function reflowMain(term, state, newCols) {
  const oldLen = state.rows.length;
  // Cursor/saved rows can sit past the last row (DL to the
  // end, CUP into empty space): pad so they map, not crash.
  const padTo = Math.max(state.row,
    term.saved && !term.saved.alt ? term.saved.row : 0);
  while (state.rows.length <= padTo) state.rows.push([]);
  const points = [{ row: state.row, col: state.col, pending: state.wrapPending }];
  const savedMain = term.saved && !term.saved.alt ? term.saved : null;
  if (savedMain) points.push({ row: savedMain.row, col: savedMain.col, pending: false });
  const { rows, mapped } = reflowRows(state.rows, newCols, points);
  state.rows = rows;
  state.row = mapped[0].row; state.col = mapped[0].col;
  state.wrapPending = mapped[0].pending;
  if (savedMain) {
    savedMain.row = mapped[1].row;
    savedMain.col = Math.min(mapped[1].col, newCols - 1);
  }
  // scrollTop is a pixel offset owned by the component;
  // scale it with the row count so the same content stays
  // in view (null = stick to bottom, untouched).
  if (typeof state.scrollTop === "number" && oldLen > 0
      && rows.length !== oldLen) {
    state.scrollTop = Math.round(state.scrollTop * rows.length / oldLen);
  }
}
// Resize: the main buffer (active, or stashed under alt)
// reflows at the new column width; the alt screen (and a
// stashed alt screen) is padded / truncated to the new
// geometry, wide chars cut by the new right edge blanked
// whole. A rows-only change does not touch main content.
export function resizeTerm(term, cols, screenRows) {
  const newCols = clampInt(cols, term.cols, 1, 1000);
  const colsChanged = newCols !== term.cols;
  const newRows = clampInt(screenRows, term.screenRows, 1, 500);
  const rowsChanged = newRows !== term.screenRows;
  // A geometry change breaks a synchronized-output hold:
  // the BSU snapshot is the old geometry, so the live
  // (resized) frame presents at once and the mode resets;
  // a same-size resize keeps the hold untouched.
  if (colsChanged || rowsChanged) endSync(term);
  // A wrap pending on the right margin survives resize
  // (margins clamp below, the pending column follows).
  const pendingMargin = term.wrapPending && term.marginMode
    && effCol(term) === marginsOf(term).right;
  term.cols = newCols;
  term.screenRows = newRows;
  const clampRegion = (holder) => {
    if (!holder || !holder.region) return;
    holder.region.top = Math.max(0,
      Math.min(holder.region.top, term.screenRows - 1));
    holder.region.bottom = Math.min(holder.region.bottom,
      term.screenRows - 1);
    if (holder.region.top >= holder.region.bottom) holder.region = null;
  };
  if (term.alt) {
    normalizeScreen(term, term.rows);
    term.row = Math.min(term.row, term.screenRows - 1);
    if (colsChanged && term.main) reflowMain(term, term.main, newCols);
  } else if (colsChanged) {
    reflowMain(term, term, newCols);
  }
  clampRegion(term); clampRegion(term.main); clampRegion(term.altSaved);
  const clampHolderMargins = (holder) => {
    if (!holder) return;
    holder.margins = holder.marginMode && holder.margins
      ? clampMargins(term, holder.margins) : fullMargins(term);
  };
  clampHolderMargins(term); clampHolderMargins(term.main);
  clampHolderMargins(term.altSaved);
  if (colsChanged || rowsChanged) {
    // xterm.js BufferSet.resize -> setupTabStops(newCols) on
    // both buffers whenever the geometry changed, rows-only
    // included; same-size resize refills nothing
    fillTabStops(term.tabStops, newCols);
    if (term.main) fillTabStops(term.main.tabStops, newCols);
    if (term.altSaved) fillTabStops(term.altSaved.tabStops, newCols);
  }
  if (term.saved && term.saved.margins) {
    term.saved.margins = term.saved.marginMode
      ? clampMargins(term, term.saved.margins) : fullMargins(term);
  }
  // XTSAVE ?69 saved margins clamp the same way (a saved
  // disabled state tracks the full width, so restoring it
  // after a widen still gives the current full width).
  if (term.savedMargins) {
    term.savedMargins = term.savedModes[69] === 1
      ? clampMargins(term, term.savedMargins) : fullMargins(term);
  }
  if (term.altSaved) normalizeScreen(term, term.altSaved.rows);
  clampOrigin(term);
  if (term.saved && term.saved.col > term.cols - 1) {
    term.saved.col = term.cols - 1;
  }
  if (pendingMargin) {
    term.wrapPending = true;
    term.col = marginsOf(term).right + 1;
  } else if (term.wrapPending && term.col === term.cols) {
    // pending wrap exactly at the new right edge: keep it
  } else if (term.col > term.cols - 1) {
    term.col = term.cols - 1; term.wrapPending = false;
  } else if (term.wrapPending) {
    term.wrapPending = false; // widened: room after the char
  }
  return term;
}

const paletteColor = (term, n) => term.palette[n] || color256(n);
// SGR (CSI ... m), parsed from the raw parameter body:
// colon sub-parameters (4:3 styled underline, 58:2::r:g:b
// underline color, 38/48 colon colors) are invisible to
// the generic ;-split numeric params, which would read
// 4:0 as plain 4 and reinterpret 58;2;r;g;b operands as
// dim/bold/fg. Semantics follow kitty/xterm/WezTerm:
// 4 = 4:1 single, 4:0..4:5 none/single/double/curly/
// dotted/dashed, 24 clears the style only (the SGR 58
// color is an independent attribute, kept until 59 or
// SGR 0, so re-enabling underline revives it), 59 resets
// the underline color to default (the text color).
// Extended colors (38/48/58) accept semicolon and colon
// forms alike, components clamp to 0..255 (the existing
// 38/48 caliber), and a recognized 5/2 introducer always
// consumes its operand slots positionally: a truncated
// or malformed color sets nothing and its operands are
// never reinterpreted as other attributes. Malformed
// colon tokens (4:6+, 4: with empty/overlong sub-param,
// unknown sub-parameter heads) are ignored whole and
// never mis-set; an unknown color mode (58;1) is not an
// introducer, so the following parameter still applies,
// as 38;1 always behaved here.
function applySgr(term, body) {
  const tokens = body === "" ? ["0"] : String(body).split(";");
  const clamp255 = (v) => {
    const n = Number(v);
    return Number.isFinite(n) ? Math.max(0, Math.min(255, Math.floor(n))) : 255;
  };
  const isNum = (t) => t != null && /^\d+$/.test(t);
  const setColor = (head, css, spec) => {
    if (head === 38) { term.style.fg = css; term.sgrFg = spec; }
    else if (head === 48) { term.style.bg = css; term.sgrBg = spec; }
    else { term.style.underlineColor = css; term.sgrUl = spec; }
  };
  const setIndexed = (head, v) => {
    const idx = clamp255(v);
    setColor(head, paletteColor(term, idx), `${head};5;${idx}`);
  };
  const setRgb = (head, r, g, b) => {
    const [cr, cg, cb] = [clamp255(r), clamp255(g), clamp255(b)];
    setColor(head, `rgb(${cr},${cg},${cb})`, `${head};2;${cr};${cg};${cb}`);
  };
  // Colon color token: 58:5:n, 58:2:r:g:b, 58:2::r:g:b
  // (empty color-space slot), 58:2:cs:r:g:b (color space
  // ignored), and the double-colon spellings some
  // terminfo values emit (58::2::r::g::b). Empty slots
  // are dropped before counting, so a missing component
  // still fails the count and sets nothing.
  const applyColonColor = (head, parts) => {
    const nums = parts.slice(1).filter((x) => x !== "");
    if (!nums.every(isNum)) return;
    if (nums[0] === "5" && nums.length === 2) setIndexed(head, nums[1]);
    else if (nums[0] === "2" && nums.length === 4)
      setRgb(head, nums[1], nums[2], nums[3]);
    else if (nums[0] === "2" && nums.length === 5)
      setRgb(head, nums[2], nums[3], nums[4]); // drop color space
  };
  for (let i = 0; i < tokens.length; i++) {
    const tok = tokens[i];
    if (tok.includes(":")) {
      const parts = tok.split(":");
      const head = isNum(parts[0]) ? Number(parts[0]) : null;
      if (head === 4 && parts.length === 2 && /^\d{1,3}$/.test(parts[1])) {
        const v = Number(parts[1]);
        if (v <= 5) term.style.underline = v;
      } else if (head === 38 || head === 48 || head === 58) {
        applyColonColor(head, parts);
      }
      continue; // any other colon token: ignored whole
    }
    if (!isNum(tok)) continue; // empty parameter: ignored
    const p = Number(tok);
    if (p === 0) {
      term.style = blankStyle();
      term.sgrFg = null; term.sgrBg = null; term.sgrUl = null;
    }
    else if (p === 1) term.style.bold = true;
    else if (p === 2) term.style.dim = true;
    // Italic (3) and fraktur (20) are alternatives: each
    // replaces the other, 23 clears both (ECMA-48 "not
    // italicized, not fraktur").
    else if (p === 3) { term.style.italic = true; term.style.fraktur = false; }
    else if (p === 4) term.style.underline = 1;
    // ECMA-48 rendition attributes, each with its own off
    // code; blink slow/fast share one field (6 replaces 5
    // and vice versa, 25 clears either). 22 clears only
    // bold/dim and 24 only underline: neither touches
    // these, and SGR 0 (blankStyle) clears all of them.
    else if (p === 5) term.style.blink = 5;
    else if (p === 6) term.style.blink = 6;
    else if (p === 7) term.style.inverse = true;
    else if (p === 8) term.style.conceal = true;
    else if (p === 9) term.style.strike = true;
    // Font selection: 10 primary, 11-19 alternate 1-9
    // (last wins, one slot); 20 fraktur (above); 21
    // doubly underlined, the underline enum's double
    // value (the same state 4:2 sets; 24 clears either
    // spelling, DECRQSS reports it as 4:2).
    else if (p === 10) term.style.font = 0;
    else if (p >= 11 && p <= 19) term.style.font = p - 10;
    else if (p === 20) { term.style.fraktur = true; term.style.italic = false; }
    else if (p === 21) term.style.underline = 2;
    else if (p === 22) { term.style.bold = false; term.style.dim = false; }
    else if (p === 23) { term.style.italic = false; term.style.fraktur = false; }
    else if (p === 24) term.style.underline = 0; // color kept (above)
    else if (p === 25) term.style.blink = 0;
    else if (p === 26) term.style.proportional = true;
    else if (p === 27) term.style.inverse = false;
    else if (p === 28) term.style.conceal = false;
    else if (p === 29) term.style.strike = false;
    else if (p === 50) term.style.proportional = false;
    // Framed (51) / encircled (52) share one slot, last
    // wins; 54 clears either. Overline (53/55) is its
    // own attribute and composes with both.
    else if (p === 51 || p === 52) term.style.frame = p;
    else if (p === 53) term.style.overline = true;
    else if (p === 54) term.style.frame = 0;
    else if (p === 55) term.style.overline = false;
    // Ideogram lines: 60/61 underline-or-right (single /
    // double) and 62/63 overline-or-left replace within
    // their side and compose across sides; 64 stress
    // marking; 65 clears all three. They are independent
    // of underline (4/21/24) and overline (53/55).
    else if (p === 60 || p === 61) term.style.ideoUnder = p;
    else if (p === 62 || p === 63) term.style.ideoOver = p;
    else if (p === 64) term.style.ideoStress = true;
    else if (p === 65) {
      term.style.ideoUnder = 0; term.style.ideoOver = 0;
      term.style.ideoStress = false;
    }
    // Superscript (73) / subscript (74) share one slot,
    // last wins; 75 clears either.
    else if (p === 73 || p === 74) term.style.script = p;
    else if (p === 75) term.style.script = 0;
    else if (p >= 30 && p <= 37) { term.style.fg = paletteColor(term, p - 30); term.sgrFg = String(p); }
    else if (p >= 90 && p <= 97) { term.style.fg = paletteColor(term, p - 90 + 8); term.sgrFg = String(p); }
    else if (p >= 40 && p <= 47) { term.style.bg = paletteColor(term, p - 40); term.sgrBg = String(p); }
    else if (p >= 100 && p <= 107) { term.style.bg = paletteColor(term, p - 100 + 8); term.sgrBg = String(p); }
    else if (p === 39) { term.style.fg = null; term.sgrFg = null; }
    else if (p === 49) { term.style.bg = null; term.sgrBg = null; }
    else if (p === 59) { term.style.underlineColor = null; term.sgrUl = null; }
    else if ((p === 38 || p === 48 || p === 58)
        && (tokens[i + 1] === "5" || tokens[i + 1] === "2")) {
      const mode = tokens[i + 1];
      const need = mode === "5" ? 1 : 3;
      const ops = tokens.slice(i + 2, i + 2 + need);
      if (ops.length === need && ops.every(isNum)) {
        if (mode === "5") setIndexed(p, ops[0]);
        else setRgb(p, ops[0], ops[1], ops[2]);
      }
      i += 1 + ops.length; // operands consumed either way
    }
  }
}
function applyDecMode(term, params, set, now) {
  for (const p of params) {
    if (p === 47 || p === 1047 || p === 1049) {
      if (set) enterAlt(term, p); else exitAlt(term, p);
      if (p === 1049) term.modes.savedCursor = set;
    } else if (p === 1048) {
      if (set) saveCursor(term); else restoreCursor(term);
      term.modes.savedCursor = set;
    } else if (p === 1) term.modes.appCursor = set; // DECCKM
    else if (p === 5) term.reverseVideo = set; // DECSCNM
    else if (p === 6) { // DECOM origin mode; set/reset homes
      term.originMode = set;
      term.wrapPending = false; term.joinNext = false;
      homeCursor(term);
    }
    else if (p === 69) { // DECLRMM left/right margin mode
      if (set) {
        if (!term.marginMode) term.margins = fullMargins(term);
        term.marginMode = true;
      } else {
        term.marginMode = false;
        term.margins = fullMargins(term); // reset: full width
      }
      term.wrapPending = false; term.joinNext = false;
      homeCursor(term); // same home caliber as DECOM
    }
    else if (p === 7) term.wrapMode = set; // DECAWM
    else if (p === 25) term.modes.cursorVisible = set; // DECTCEM
    else if (p === 66) term.modes.appKeypad = set; // DECNKM
    else if (p === 67) term.modes.backarrowBS = set; // DECBKM
    else if (p === 1000) term.modes.mouse1000 = set; // normal tracking
    else if (p === 1002) term.modes.mouse1002 = set; // button-event tracking
    else if (p === 1003) term.modes.mouse1003 = set; // any-event tracking
    else if (p === 1004) term.modes.focus = set; // focus events
    // Mouse encodings are mutually exclusive (ctlseqs
    // "Extended coordinates"): xterm keeps one encoding
    // slot, so setting one encoding clears the other
    // three (last DECSET wins, also within one combined
    // sequence, in parameter order) and DECRQM answers
    // the superseded encodings reset. Resetting the
    // current encoding leaves no encoding (X10/normal
    // reports); it does not revive an earlier encoding,
    // and resetting a non-current encoding is a no-op.
    else if (p === 1005 || p === 1006 || p === 1015 || p === 1016) {
      if (set) {
        term.modes.mouseUtf8 = p === 1005;
        term.modes.mouseSgr = p === 1006;
        term.modes.mouseUrxvt = p === 1015;
        term.modes.mouseSgrPixel = p === 1016;
      } else if (p === 1005) term.modes.mouseUtf8 = false;
      else if (p === 1006) term.modes.mouseSgr = false;
      else if (p === 1015) term.modes.mouseUrxvt = false;
      else term.modes.mouseSgrPixel = false;
    }
    else if (p === 1007) term.modes.alternateScroll = set; // alternate scroll
    else if (p === 2004) term.modes.bracketedPaste = set;
    else if (p === 2026) { // synchronized output BSU/ESU
      if (set) beginSync(term, now); else endSync(term);
    }
    // 132-column, Tektronix etc. are not implemented:
    // setting them is a no-op and DECRQM reports them
    // permanently reset (see below).
  }
}
function applyAnsiMode(term, params, set) {
  for (const p of params) {
    if (p === 4) term.insertMode = set; // IRM
    else if (p === 6) term.erm = set; // ERM erasure mode
    else if (p === 20) term.newlineMode = set; // LNM
  }
}
// DECRPM mode value: 0 not recognized, 1 set, 2 reset,
// 3 permanently set, 4 permanently reset. Tracked modes
// report their real state; known DEC/xterm modes this
// terminal cannot enter report 4; modes that are always
// in effect here (ANSI mode 2, key auto-repeat 8, Alt
// sends ESC 1039, alt-screen switching allowed 1046,
// no local echo ANSI 12) report 3; anything else is not
// recognized (0). Nothing is reported set that is not.
const DEC_PERM_RESET = new Set([
  3, 4, 9, 12, 13, 14, 18, 19, 38, 40, 41, 42, 43, 44, 45, 46,
  80, 95, 1001, 1010, 1011,
  1034, 1035, 1036, 1037, 1040, 1041, 1042, 1043, 1044,
  1045, 1050, 1051, 1052, 1053, 1060, 1061, 2027, 2031, 2048,
]);
const ANSI_PERM_RESET = new Set([
  1, 3, 5, 7, 8, 9, 10, 11, 13, 14, 15, 16, 17, 18, 19, 21, 22,
]);
function modeValue(term, priv, ps) {
  const on = (v) => (v ? 1 : 2);
  if (!priv) {
    if (ps === 4) return on(term.insertMode);
    if (ps === 6) return on(term.erm); // ERM, real state
    if (ps === 20) return on(term.newlineMode);
    if (ps === 12) return 3; // SRM: never local echo
    if (ps === 2) return 4; // KAM: keyboard never locked
    return ANSI_PERM_RESET.has(ps) ? 4 : 0;
  }
  switch (ps) {
    case 1: return on(term.modes.appCursor);
    case 2: return 3; // DECANM: always ANSI, never VT52
    case 5: return on(term.reverseVideo);
    case 6: return on(term.originMode);
    case 7: return on(term.wrapMode);
    case 8: return 3; // DECARM: browser key repeat
    case 25: return on(term.modes.cursorVisible);
    case 47: case 1047: case 1049: return on(term.alt);
    case 66: return on(term.modes.appKeypad);
    case 69: return on(term.marginMode); // DECLRMM, real state
    case 67: return on(term.modes.backarrowBS);
    case 1000: return on(term.modes.mouse1000);
    case 1002: return on(term.modes.mouse1002);
    case 1003: return on(term.modes.mouse1003);
    case 1004: return on(term.modes.focus);
    case 1005: return on(term.modes.mouseUtf8);
    case 1006: return on(term.modes.mouseSgr);
    case 1007: return on(term.modes.alternateScroll);
    case 1015: return on(term.modes.mouseUrxvt);
    case 1016: return on(term.modes.mouseSgrPixel);
    case 1039: return 3; // Alt sends ESC (keyToPty)
    case 1046: return 3; // alt-screen switching allowed
    case 1048: return on(term.modes.savedCursor);
    case 2004: return on(term.modes.bracketedPaste);
    case 2026: return on(term.sync); // synchronized output, real state
    default: return DEC_PERM_RESET.has(ps) ? 4 : 0;
  }
}
// XTSAVE / XTRESTORE (CSI ? Pm s / r): one-level saved
// values for the modes listed, restored through the same
// applyDecMode path a DECSET/DECRST would take. ?69 is
// the one mode with companion state: saving DECLRMM also
// saves the DECSLRM margin values (savedMargins), and
// restoring it restores enable + margins together --
// a saved enabled state brings its margins back even if
// DECSLRM changed them or ?69 was reset meanwhile, a
// saved disabled state restores disabled + full width.
// The restore homes exactly like a ?69 set/reset and a
// DECSLRM (homeCursor after the margins are in place, so
// origin mode homes to the restored left margin), clears
// wrap-pending the same way, and clamps the saved pair
// into the current geometry in the DECRC caliber
// (clampMargins; resize already clamps the slot too).
// Restoring a mode never saved is a no-op (cursor and
// margins untouched), the slot is not consumed by a
// restore, and re-saving overwrites it. Batch parameters
// apply in order, so ?6;69 and ?69;6 converge on the
// same home. The slot is terminal-global like
// savedModes: saving in one buffer and restoring in the
// other applies to the active buffer, the stashed
// buffer's own margins are untouched.
function saveDecModes(term, params) {
  for (const p of params) {
    if (p == null) continue;
    term.savedModes[p] = modeValue(term, true, p);
    if (p === 69) term.savedMargins = { ...marginsOf(term) };
  }
}
function restoreDecModes(term, params, now) {
  for (const p of params) {
    if (p == null || !(p in term.savedModes)) continue;
    const v = term.savedModes[p];
    if (v !== 1 && v !== 2) continue;
    if (p === 1048) term.modes.savedCursor = v === 1;
    else if (p === 69 && term.savedMargins) {
      term.marginMode = v === 1;
      term.margins = v === 1
        ? clampMargins(term, term.savedMargins) : fullMargins(term);
      term.wrapPending = false; term.joinNext = false;
      homeCursor(term); // same home caliber as ?69 / DECSLRM
    } else applyDecMode(term, [p], v === 1, now);
  }
}
// Query sequences: queue a reply, never touch the screen,
// cursor, wrap-pending or scroll state. Returns true when
// the sequence was a query (answered or deliberately not).
// Semantics follow xterm ctlseqs; capabilities claimed in
// DA1 are only those actually implemented (ANSI color 22;
// no printer/ReGIS/Sixel/UDK/locator).
function applyQuery(term, params, prefix, inter, final, body) {
  const ps = params[0];
  if (final === "n" && inter === "") {
    if (prefix === "" && params.length === 1) {
      if (ps === 5) reply(term, "\x1b[0n"); // ready, no faults
      else if (ps === 6) { const c = cursorPos(term); reply(term, `\x1b[${c.row};${c.col}R`); }
      return true;
    }
    if (prefix === "?" && (params.length === 1 || (ps === 63 && params.length === 2))) {
      const c = cursorPos(term);
      switch (ps) {
        case 6: reply(term, `\x1b[?${c.row};${c.col}R`); break; // DECXCPR
        case 15: reply(term, "\x1b[?11n"); break; // printer not ready (none)
        case 25: reply(term, "\x1b[?20n"); break; // UDK unlocked (none defined)
        case 26: reply(term, "\x1b[?27;1;0;0n"); break; // keyboard ready, North American
        case 53: case 55: reply(term, "\x1b[?50n"); break; // no locator
        case 56: reply(term, "\x1b[?57;0n"); break; // locator type unidentifiable
        case 62: reply(term, "\x1b[0*{"); break; // macro space: none
        case 63: { // memory checksum: no macros defined
          const pid = params[1] == null ? 0 : params[1];
          reply(term, `\x1bP${pid}!~0000\x1b\\`); break;
        }
        case 75: reply(term, "\x1b[?70n"); break; // data integrity: no errors
        case 85: reply(term, "\x1b[?83n"); break; // not multi-session
        default: break; // unknown DEC DSR: no reply, never invent one
      }
      return true;
    }
    return prefix === ">" || prefix === "?"; // >n disables modifiers
  }
  if (final === "c" && inter === "") {
    const only0 = params.length === 0 || (params.length === 1 && (ps === 0 || ps === null));
    if (only0 && prefix === "") reply(term, "\x1b[?62;22c"); // DA1 VT220 + ANSI color
    else if (only0 && prefix === ">") reply(term, "\x1b[>1;0;0c"); // DA2 VT220 class
    else if (only0 && prefix === "=") reply(term, "\x1bP!|00000000\x1b\\"); // DA3 unit id, zeros as xterm
    return true; // ?c is a response form, never answered
  }
  if (final === "p" && inter === "$" && (prefix === "" || prefix === "?")) {
    if (params.length === 1 && ps != null) {
      reply(term, `\x1b[${prefix}${ps};${modeValue(term, prefix === "?", ps)}$y`);
    }
    return true;
  }
  if (final === "t" && inter === "" && prefix === "") {
    // XTWINOPS reports (xterm ctlseqs). Pixel sizes only
    // when the component measured a real cell size (14t /
    // 16t) or real window/screen geometry (13t window
    // position, 13;2t text-area position, 15t screen
    // pixels, 14;2t window pixels); unmeasured reports
    // are not answered, never invented. Only the exact
    // ctlseqs forms answer: a second parameter is defined
    // solely for 13;2 and 14;2, so 13;3, 14;3, 15 with a
    // second parameter, extra fields and colon
    // sub-parameters are malformed here and ignored.
    if (!/^\d+(;\d+)?$/.test(body || "")) return true;
    const cell = term.cellPx;
    const geo = term.windowGeometry;
    if (params.length === 2) {
      if (ps === 13 && params[1] === 2
          && geo && geo.textX != null && geo.textY != null)
        reply(term, `\x1b[3;${geo.textX};${geo.textY}t`);
      else if (ps === 14 && params[1] === 2
          && geo && geo.windowWidth != null && geo.windowHeight != null)
        reply(term, `\x1b[4;${geo.windowHeight};${geo.windowWidth}t`);
      return true;
    }
    switch (ps) {
      case 11: reply(term, "\x1b[1t"); break; // not iconified
      case 13:
        if (geo && geo.windowX != null && geo.windowY != null)
          reply(term, `\x1b[3;${geo.windowX};${geo.windowY}t`);
        break;
      case 14: if (cell) reply(term, `\x1b[4;${term.screenRows * cell.h};${term.cols * cell.w}t`); break;
      case 15:
        if (geo && geo.screenWidth != null && geo.screenHeight != null)
          reply(term, `\x1b[5;${geo.screenHeight};${geo.screenWidth}t`);
        break;
      case 16: if (cell) reply(term, `\x1b[6;${cell.h};${cell.w}t`); break;
      case 18: reply(term, `\x1b[8;${term.screenRows};${term.cols}t`); break;
      case 19: reply(term, `\x1b[9;${term.screenRows};${term.cols}t`); break;
      case 20: reply(term, `\x1b]L${term.iconLabel}\x1b\\`); break;
      case 21: reply(term, `\x1b]l${term.title}\x1b\\`); break;
      default: break; // manipulations and the rest: no reply
    }
    return true;
  }
  if (final === "q" && inter === "" && prefix === ">") {
    if (params.length === 0 || (params.length === 1 && (ps === 0 || ps === null))) {
      reply(term, "\x1bP>|cxu-web-terminal\x1b\\"); // XTVERSION, no invented version
    }
    return true;
  }
  if (final === "u" && inter === "" && prefix === "?") {
    // Kitty keyboard flags query; only the parameterless
    // form is a query, CSI ? Ps u is the response form
    // and is never answered.
    if (params.length === 0) reply(term, `\x1b[?${kittyFlags(term)}u`);
    return true;
  }
  if (final === "x" && inter === "" && prefix === "") {
    // DECREQTPARM: no parity, 8 bits, 38400 baud both ways.
    if (params.length === 0 || (params.length === 1 && (ps === 0 || ps === 1 || ps === null))) {
      reply(term, `\x1b[${(ps || 0) + 2};1;1;1;1;1;0x`);
    }
    return true;
  }
  return false;
}
function applyCsi(term, params, prefix, inter, final, body, now) {
  const n = (i, d) => (params[i] == null || params[i] === 0 ? d : params[i]);
  const priv = prefix === "?";
  // Queries first: they must not clear wrap-pending or
  // otherwise disturb the screen they are reporting on.
  if (applyQuery(term, params, prefix, inter, final, body)) return;
  // Kitty keyboard push/pop/set: CSI > flags u,
  // CSI < n u, CSI = flags;mode u. Like queries these
  // never touch the screen or wrap-pending.
  if (final === "u" && inter === ""
      && (prefix === ">" || prefix === "<" || prefix === "=")) {
    applyKitty(term, params, prefix, body || "");
    return;
  }
  if (prefix === ">" || prefix === "=" || prefix === "<" || prefix === "!") return;
  if (inter !== "") {
    if (inter === '"' && final === "q" && !priv) { // DECSCA
      // CSI Ps " q: 0/2 erasable, 1 protected. An omitted
      // or out-of-range Ps, or extra parameters, are
      // ignored whole and leave the setting untouched.
      // Like SGR this never disturbs wrap-pending.
      if (params.length === 1 && params[0] != null
          && params[0] >= 0 && params[0] <= 2) term.protect = params[0];
    } else if (inter === " " && final === "q" && !priv) { // DECSCUSR
      const v = params[0] || 0;
      if (v >= 0 && v <= 6) term.cursorStyle = v;
    } else if (inter === "!" && final === "p" && !priv) { // DECSTR soft reset
      endSync(term); // soft reset ends a ?2026 hold, frame presents
      term.style = blankStyle();
      term.sgrFg = null; term.sgrBg = null; term.sgrUl = null;
      term.protect = 0; // DECSCA back to erasable
      term.guarded = false; // SPA area ended for new text
      term.erm = false; // ERM back to PROTECT (default)
      term.region = null; term.originMode = false;
      term.marginMode = false; term.margins = fullMargins(term);
      term.tabStops = defaultTabStops(term.cols);
      term.wrapMode = true; term.insertMode = false; term.newlineMode = false;
      term.modes.appCursor = false; term.modes.cursorVisible = true;
      term.modes.bracketedPaste = false; term.reverseVideo = false;
      term.modes.mouse1000 = false; term.modes.mouse1002 = false;
      term.modes.mouse1003 = false; term.modes.mouseUtf8 = false;
      term.modes.mouseSgr = false; term.modes.mouseUrxvt = false;
      term.modes.mouseSgrPixel = false;
      term.modes.alternateScroll = false;
      // Kitty keyboard stacks are preserved across DECSTR
      // (ghostty semantics; xterm has no kitty state to
      // reset, and the kitty spec only mandates the
      // per-screen stacks). RIS clears both stacks.
    } else if (inter === "*" && final === "x" && !priv) { // DECSACE
      // CSI Ps * x: 0/1 stream extent, 2 rectangle (see
      // attrExtent). Omitted Ps selects the VT510 default
      // 0; an out-of-range Ps, extra parameters or colon
      // sub-parameters are ignored whole and leave the
      // setting untouched. Never disturbs cursor or
      // wrap-pending, like DECSCA. ($ x is DECFRA below.)
      if (!(body || "").includes(":")
          && (params.length === 0
            || (params.length === 1 && params[0] != null
              && params[0] >= 0 && params[0] <= 2)))
        term.attrExtent = params.length === 0 ? 0 : params[0];
    } else if (inter === "$" && !priv
        && (final === "z" || final === "{" || final === "x"
          || final === "r" || final === "t" || final === "v")) {
      // DECERA / DECSERA / DECFRA / DECCARA / DECRARA /
      // DECCRA
      // (see applyRect). Colon
      // sub-parameters are a different form, ignored whole;
      // like DECSCA this never disturbs cursor/wrap-pending.
      if (!(body || "").includes(":")) applyRect(term, params, final);
    }
    return; // other intermediates unimplemented
  }
  if (final === "m") { if (!priv) applySgr(term, body || ""); return; }
  if (final === "h" || final === "l") {
    if (priv) applyDecMode(term, params, final === "h", now);
    else applyAnsiMode(term, params, final === "h");
    return;
  }
  if (priv && final === "s") { saveDecModes(term, params); return; }
  if (priv && final === "r") { restoreDecModes(term, params, now); return; }
  if (priv && final !== "J" && final !== "K") return; // DECSED/DECSEL share erase
  const wasPending = term.wrapPending;
  term.wrapPending = false; term.joinNext = false;
  // A pending wrap displays on the right margin / edge:
  // vertical moves and editing act from that column, not
  // one past it. CUF/CUB keep the sentinel (cursorRight /
  // cursorLeft give the xterm pending semantics), and
  // absolute addressing overwrites the column anyway.
  if (wasPending && !"CDa".includes(final)) term.col -= 1;
  const line = curLine(term);
  const clampCol = () => { term.col = Math.max(0, Math.min(term.cols - 1, term.col)); };
  const clampRow = () => {
    term.row = Math.max(0, term.alt ? Math.min(term.screenRows - 1, term.row) : term.row);
    ensureRow(term, term.row);
  };
  switch (final) {
    case "J": {
      const mode = params[0] || 0;
      if (priv) { // DECSED: selective, protected cells stay
        if (mode === 0) {
          for (let c = term.col; c < line.length; c++) selectiveBlank(line, c, true);
          for (let r = term.row + 1; r < term.rows.length; r++) {
            const row = term.rows[r];
            for (let c = 0; c < row.length; c++) selectiveBlank(row, c, true);
            if (rowAllBlank(row)) clearWrapped(row);
          }
          if (term.col === 0 && rowAllBlank(line)) clearWrapped(line);
        } else if (mode === 1) {
          for (let r = 0; r < term.row; r++) {
            const row = term.rows[r];
            for (let c = 0; c < row.length; c++) selectiveBlank(row, c, true);
            if (rowAllBlank(row)) clearWrapped(row);
          }
          for (let c = 0; c <= term.col && c < line.length; c++)
            selectiveBlank(line, c, true);
          if (rowAllBlank(line)) clearWrapped(line);
        } else if (mode === 2) {
          for (const row of term.rows) {
            for (let c = 0; c < row.length; c++) selectiveBlank(row, c, true);
            if (rowAllBlank(row)) clearWrapped(row);
          }
        } // ?3+ is not DECSED: ignored, never ED's saved-lines form
        break;
      }
      // Ordinary ED spares SPA-guarded cells in place
      // while ERM is reset (PROTECT); ERM set (ALL), or
      // none in range, takes exactly the pre-SPA paths
      // below, truncation and main-buffer reset included.
      // ED 3 (erase saved lines, xterm) clears regardless.
      if (mode === 2 && !term.erm
          && rowsHaveGuard(term, 0, term.rows.length - 1)) {
        for (const row of term.rows) {
          for (let c = 0; c < row.length; c++) guardedBlank(row, c);
          if (rowAllBlank(row)) clearWrapped(row);
        }
      } else if (mode === 2 || mode === 3) {
        if (term.alt) term.rows = blankScreen(term);
        else { term.rows = [[]]; term.row = 0; term.col = 0; }
      } else if (mode === 0 && !term.erm
          && (rangeHasGuard(line, term.col, line.length - 1)
            || rowsHaveGuard(term, term.row + 1, term.rows.length - 1))) {
        for (let c = term.col; c < line.length; c++) guardedBlank(line, c);
        if (term.col === 0 && rowAllBlank(line)) clearWrapped(line);
        for (let r = term.row + 1; r < term.rows.length; r++) {
          const row = term.rows[r];
          for (let c = 0; c < row.length; c++) guardedBlank(row, c);
          if (rowAllBlank(row)) clearWrapped(row);
        }
        if (!term.alt) while (term.rows.length > term.row + 1
            && rowAllBlank(term.rows[term.rows.length - 1]))
          term.rows.pop();
      } else if (mode === 0) {
        blankCell(line, term.col);
        line.length = Math.min(line.length, term.col);
        if (term.col === 0) clearWrapped(line);
        if (term.alt) for (let r = term.row + 1; r < term.rows.length; r++) term.rows[r] = [];
        else term.rows.length = term.row + 1;
      } else if (mode === 1 && !term.erm
          && (rangeHasGuard(line, 0, term.col)
            || rowsHaveGuard(term, 0, term.row - 1))) {
        for (let r = 0; r < term.row; r++) {
          const row = term.rows[r];
          for (let c = 0; c < row.length; c++) guardedBlank(row, c);
          if (rowAllBlank(row)) clearWrapped(row);
        }
        for (let c = 0; c <= term.col && c < line.length; c++)
          guardedBlank(line, c);
        if (rowAllBlank(line)) clearWrapped(line);
      } else if (mode === 1) {
        for (let r = 0; r < term.row; r++) term.rows[r] = [];
        for (let c = 0; c <= term.col && c < line.length; c++) blankCell(line, c);
        clearWrapped(line); // rows above are blank now
      }
      break;
    }
    case "K": {
      const mode = params[0] || 0;
      if (priv) { // DECSEL: selective, protected cells stay
        if (mode === 0) {
          for (let c = term.col; c < line.length; c++) selectiveBlank(line, c, true);
        } else if (mode === 1) {
          for (let c = 0; c <= term.col && c < line.length; c++)
            selectiveBlank(line, c, true);
        } else if (mode === 2) {
          for (let c = 0; c < line.length; c++) selectiveBlank(line, c, true);
        } // ?3+ ignored whole
        if (mode <= 2 && rowAllBlank(line)) {
          clearWrapped(line); clearWrapped(term.rows[term.row + 1]);
        }
        break;
      }
      // Ordinary EL spares SPA-guarded cells in place
      // while ERM is reset; ERM set, or no guard in
      // range, keeps the exact pre-SPA truncation/detach
      // paths.
      if (mode === 0 && !term.erm
          && rangeHasGuard(line, term.col, line.length - 1)) {
        for (let c = term.col; c < line.length; c++) guardedBlank(line, c);
        if (term.col === 0 && rowAllBlank(line)) {
          clearWrapped(line); clearWrapped(term.rows[term.row + 1]);
        }
      } else if (mode === 0) {
        blankCell(line, term.col);
        line.length = Math.min(line.length, term.col);
        if (term.col === 0) { // whole line gone: detach both sides
          clearWrapped(line); clearWrapped(term.rows[term.row + 1]);
        }
      } else if (mode === 1) {
        for (let c = 0; c <= term.col && c < line.length; c++)
          if (term.erm) blankCell(line, c); else guardedBlank(line, c);
        if (term.col >= line.length - 1 && rowAllBlank(line)) {
          clearWrapped(line); clearWrapped(term.rows[term.row + 1]);
        }
      } else if (mode === 2 && !term.erm
          && rangeHasGuard(line, 0, line.length - 1)) {
        for (let c = 0; c < line.length; c++) guardedBlank(line, c);
        if (rowAllBlank(line)) clearWrapped(term.rows[term.row + 1]);
      } else if (mode === 2) {
        term.rows[term.row] = [];
        clearWrapped(term.rows[term.row + 1]);
      }
      break;
    }
    case "H": case "f":
      // CUP/HVP: region-relative (row from region top,
      // column from left margin) and clamped inside the
      // region+margins under origin mode; absolute screen
      // addressing otherwise, so a non-origin cursor can
      // be positioned outside the margins.
      term.row = (term.originMode ? originBounds(term).top : 0) + n(0, 1) - 1;
      term.col = (term.originMode ? marginsOf(term).left : 0) + n(1, 1) - 1;
      clampOrigin(term); clampRow(); clampCol(); break;
    case "A": term.row -= n(0, 1); clampOrigin(term); clampRow(); break;
    case "B": term.row += n(0, 1); clampOrigin(term); clampRow(); break;
    case "C": case "a": cursorRight(term, n(0, 1), wasPending); break;
    case "D": cursorLeft(term, n(0, 1)); break;
    case "I": forwardTab(term, n(0, 1)); break; // CHT, margin-bound
    case "Z": backwardTab(term, n(0, 1)); break; // CBT, margin-bound
    case "g": { // TBC: 0/missing clears cursor column, 3 clears
      // all; any other parameter (or several) is ignored whole
      if (params.length === 0
          || (params.length === 1 && (params[0] == null || params[0] === 0)))
        tabStopsOf(term).delete(term.col);
      else if (params.length === 1 && params[0] === 3)
        tabStopsOf(term).clear();
      break;
    }
    case "E": term.row += n(0, 1); term.col = carriageCol(term);
      clampOrigin(term); clampRow(); break;
    case "F": term.row -= n(0, 1); term.col = carriageCol(term);
      clampOrigin(term); clampRow(); break;
    case "G": case "`": // CHA/HPA: left-margin-relative under origin
      term.col = (term.originMode ? marginsOf(term).left : 0) + n(0, 1) - 1;
      clampOrigin(term); clampCol(); break;
    case "d": // VPA: line is region-relative under origin mode
      term.row = (term.originMode ? originBounds(term).top : 0) + n(0, 1) - 1;
      clampOrigin(term); clampRow(); break;
    case "s": {
      // The key distinction: with DECLRMM (?69) set this is
      // DECSLRM set-margins; without it, CSI s (with or
      // without parameters) is SCOSC save-cursor and must
      // never be swallowed as margins.
      if (!term.marginMode) { saveCursor(term); break; }
      // DECSLRM Pl;Pr: missing/0 default to 1 / screen
      // width, values clamp to the screen, and an invalid
      // pair (Pl >= Pr after defaults/clamping) is ignored
      // entirely, margins and cursor unchanged (xterm).
      const pl = Math.max(1, Math.min(n(0, 1), term.cols));
      const pr = Math.max(1, Math.min(
        params[1] == null || params[1] === 0 ? term.cols : params[1], term.cols));
      if (pl < pr) {
        term.margins = { left: pl - 1, right: pr - 1 };
        homeCursor(term);
      }
      break;
    }
    case "u": if (params.length === 0) restoreCursor(term); break; // SCORC; kitty forms carry a prefix, Ps u ignored
    case "X": { // ECH: the right margin has no effect (xterm
      // ClearRight / ghostty): erase up to the screen edge.
      // EL/ED likewise erase whole line/screen parts and
      // ignore the left/right margins.
      const count = n(0, 1);
      const end = Math.min(term.col + count - 1, term.cols - 1);
      // ECH spares SPA-guarded cells while ERM is reset,
      // like ED/EL; ERM set erases them too. Unguarded
      // cells take the plain blank either way.
      for (let c = term.col; c <= end && c < line.length; c++)
        if (term.erm) blankCell(line, c); else guardedBlank(line, c);
      if (term.col === 0 && end >= line.length - 1 && rowAllBlank(line)) {
        clearWrapped(line); clearWrapped(term.rows[term.row + 1]);
      }
      break;
    }
    case "P": deleteCells(term, line, term.col, n(0, 1)); break; // DCH, margin-bound
    case "@": insertCells(term, line, term.col, n(0, 1)); break; // ICH, margin-bound
    case "L": case "M": {
      const count = n(0, 1);
      // IL/DL act only when the cursor is inside the
      // scrolling region rectangle: with narrow margins a
      // cursor outside the margin columns is a no-op, and
      // inside, only the margin columns shift (outside
      // columns keep their screen position on every row).
      if (narrowMargins(term) && !inMargins(term)) break;
      let acted = false;
      // IL pushes the cursor row down behind a blank, DL
      // pulls the row below up behind a new predecessor:
      // either way that row stops being a continuation.
      if (final === "L") clearWrapped(term.rows[term.row]);
      if (term.alt) {
        const { top, bottom } = regionOf(term);
        if (term.row >= top && term.row <= bottom) {
          acted = true;
          if (narrowMargins(term)) {
            scrollCols(term, term.row, bottom, count, final === "L");
          } else {
            for (let k = 0; k < count; k++) {
              if (final === "L") { term.rows.splice(bottom, 1); term.rows.splice(term.row, 0, []); }
              else { term.rows.splice(term.row, 1); term.rows.splice(bottom, 0, []); }
            }
            normalizeScreen(term, term.rows);
          }
        }
        if (final === "M") clearWrapped(term.rows[term.row]);
      } else if (term.originMode) {
        const b = originBounds(term);
        if (term.row >= b.top && term.row <= b.bottom) {
          acted = true;
          if (narrowMargins(term)) {
            scrollCols(term, term.row, b.bottom, count, final === "L");
          } else {
            ensureRow(term, b.bottom);
            for (let k = 0; k < count; k++) {
              if (final === "L") { term.rows.splice(b.bottom, 1); term.rows.splice(term.row, 0, []); }
              else { term.rows.splice(term.row, 1); term.rows.splice(b.bottom, 0, []); }
            }
          }
        }
        if (final === "M") clearWrapped(term.rows[term.row]);
      } else if (narrowMargins(term)) {
        // Main buffer, no origin: IL/DL already operate on
        // scrollback rows here, so shift only the margin
        // columns from the cursor row to the visible bottom.
        const bottom = Math.max(term.rows.length - 1,
          screenTop(term) + term.screenRows - 1);
        scrollCols(term, term.row, bottom, count, final === "L");
        acted = true;
      } else if (final === "L") {
        for (let k = 0; k < count; k++) term.rows.splice(term.row, 0, []);
        acted = true;
      } else {
        term.rows.splice(term.row, count);
        if (!term.rows.length) term.rows = [[]];
        clearWrapped(term.rows[term.row]);
        acted = true;
      }
      // IL/DL move the cursor to the left margin (column 1
      // without margin mode), VT/xterm; a no-op IL/DL
      // (outside the region rectangle) leaves it put.
      if (acted) term.col = term.marginMode ? marginsOf(term).left : 0;
      break;
    }
    case "S": case "T": { // SU/SD scroll the region rectangle
      const down = final === "T", count = n(0, 1);
      if (term.alt) {
        const r = regionOf(term);
        scrollRegion(term, r.top, r.bottom, count, down, true);
      } else if (term.originMode) {
        if (narrowMargins(term)) {
          const b = originBounds(term);
          scrollCols(term, b.top, b.bottom, count, down);
        } else for (let k = 0; k < count; k++) scrollMainRegion(term, down);
      } else if (term.marginMode) {
        // Main buffer with margins: SU/SD scroll the
        // visible region's margin columns (full-width
        // margins scroll whole visible rows); without
        // margins main SU/SD stays a no-op as before.
        const r = regionOf(term), base = screenTop(term);
        scrollCols(term, base + r.top, base + r.bottom, count, down);
      }
      break;
    }
    case "r": { // DECSTBM scroll region, cursor home
      const top = n(0, 1) - 1;
      const bottom = (params[1] == null || params[1] === 0 ? term.screenRows : params[1]) - 1;
      term.region = bottom > top && top >= 0 && bottom < term.screenRows
        ? { top, bottom } : null;
      homeCursor(term); // region top under origin, else screen top
      break;
    }
    default: break; // unimplemented finals ignored, queries handled above
  }
}

// --- OSC queries ---
// Color specs: "?" query, rgb:r/g/b (1-4 hex digits each),
// #rgb/#rrggbb/#rrrgggbbb/#rrrrggggbbbb. Stored normalized
// #rrggbb; replies use rgb:rrrr/gggg/bbbb as xterm does.
function parseColorSpec(spec) {
  let m = /^rgb:([0-9a-f]{1,4})\/([0-9a-f]{1,4})\/([0-9a-f]{1,4})$/i.exec(spec);
  if (m) {
    const ch = (h) => Math.round(parseInt(h, 16) * 255 / (16 ** h.length - 1));
    return "#" + [m[1], m[2], m[3]].map((h) => ch(h).toString(16).padStart(2, "0")).join("");
  }
  m = /^#([0-9a-f]+)$/i.exec(spec);
  if (m && [3, 6, 9, 12].includes(m[1].length)) {
    const w = m[1].length / 3;
    const ch = (h) => Math.round(parseInt(h, 16) * 255 / (16 ** w - 1));
    return "#" + [0, 1, 2].map((k) => ch(m[1].slice(k * w, (k + 1) * w)).toString(16).padStart(2, "0")).join("");
  }
  return null;
}
const colorReply = (hex) => "rgb:" + [1, 3, 5]
  .map((k) => hex.slice(k, k + 2).repeat(2)).join("/");
// Strict RFC 4648 base64 (standard alphabet; padding
// optional, as many senders omit it) decoded as UTF-8.
// Invalid UTF-8 bytes become U+FFFD: selection data is
// bytes in xterm, but the browser clipboard holds text.
// Returns null when Pd is not base64 at all.
function decodeOsc52(pd) {
  if (!/^[A-Za-z0-9+/]*={0,2}$/.test(pd)) return null;
  const pad = pd.endsWith("==") ? 2 : pd.endsWith("=") ? 1 : 0;
  const core = pd.length - pad;
  if (pad ? pd.length % 4 !== 0 || core % 4 !== (pad === 1 ? 3 : 2)
      : core % 4 === 1) return null;
  try {
    const bin = atob(pd + "=".repeat((4 - pd.length % 4) % 4));
    const bytes = Uint8Array.from(bin, (c) => c.charCodeAt(0));
    return new TextDecoder("utf-8").decode(bytes);
  } catch { return null; }
}
// term is any object with fg/bg/cursorColor/palette/title;
// replies and clipboard writes queue on term. Unknown OSC
// codes are deliberately not answered.
function applyOsc(term, body, termSeq) {
  const semi = body.indexOf(";");
  const code = semi === -1 ? body : body.slice(0, semi);
  const rest = semi === -1 ? "" : body.slice(semi + 1);
  if (code === "0" || code === "2") term.title = rest;
  if (code === "0" || code === "1") term.iconLabel = rest;
  if (code === "52") {
    // OSC 52 ; Pc ; Pd (xterm ctlseqs, Manipulate
    // Selection Data). Pc lists selections: c clipboard,
    // p primary, q secondary, s select, 0-7 cut buffers;
    // empty Pc is cs0 in current ctlseqs (the configurable
    // primary/clipboard selection plus cut-buffer 0). The
    // browser has exactly one clipboard, so empty Pc or
    // any of c/p/q/s writes it (p/q/s collapse onto it);
    // a Pc naming only cut buffers, or no known selection
    // at all, writes nothing -- cut buffers do not exist
    // here and are not silently redirected. Unknown Pc
    // characters are ignored, as xterm ignores them.
    const semi2 = rest.indexOf(";");
    if (semi2 === -1) return; // no Pc;Pd form: malformed, ignore
    const pc = rest.slice(0, semi2), pd = rest.slice(semi2 + 1);
    if (pc !== "" && !/[cpqs]/.test(pc)) return;
    // Pd "?" is a query: never answered and the clipboard
    // is never read back to the PTY -- the browser API is
    // async and permission-gated, and echoing clipboard
    // contents to whatever program asked is exactly the
    // leak OSC 52 queries are notorious for.
    if (pd === "?") return;
    if (pd.length > OSC52_MAX_B64) return; // dropped whole
    // ctlseqs: Pd that is neither base64 nor "?" clears
    // the selection; empty Pd is base64 for "" and clears
    // too. Both queue a clear.
    queueClipboard(term, decodeOsc52(pd) ?? "");
    return;
  }
  if (code === "4") {
    const parts = rest.split(";");
    for (let i = 0; i + 1 < parts.length; i += 2) {
      const idx = parseInt(parts[i], 10);
      if (!(idx >= 0 && idx <= 255)) continue;
      if (parts[i + 1] === "?") {
        const cur = parseColorSpec(paletteColor(term, idx).startsWith("rgb(")
          ? "#" + paletteColor(term, idx).match(/\d+/g).map((v) => (+v).toString(16).padStart(2, "0")).join("")
          : paletteColor(term, idx));
        if (cur) reply(term, `\x1b]4;${idx};${colorReply(cur)}${termSeq}`);
      } else {
        const c = parseColorSpec(parts[i + 1]);
        if (c) term.palette[idx] = c;
      }
    }
    return;
  }
  const slot = code === "10" ? "fg" : code === "11" ? "bg" : code === "12" ? "cursorColor" : null;
  if (slot) {
    if (rest === "?") {
      const cur = term[slot] || term.fg;
      reply(term, `\x1b]${code};${colorReply(cur)}${termSeq}`);
    } else {
      const c = parseColorSpec(rest);
      if (c) term[slot] = c;
    }
  }
}

// --- DCS queries: DECRQSS / XTGETTCAP ---
// xterm ctlseqs semantics. Replies queue through the same
// bounded reply() channel as DSR/DA and never touch the
// screen, cursor, wrap-pending or scroll state. Only state
// this terminal really tracks is reported; everything else
// is the invalid reply (current ctlseqs: DCS 0 $ r ST /
// DCS 0 + r ST, the request Pt is not echoed back).
// DECRQSS (DCS $ q Pt ST): valid Pt here are m (SGR),
// r (DECSTBM), s (DECSLRM), SP q (DECSCUSR), "q
// (DECSCA, reported as the current 0/1/2 setting) and
// *x (DECSACE, likewise the current 0/1/2 extent),
// answered with the CSI string that would set the
// current value. The other ctlseqs Pt values have no
// state here and are answered invalid, never invented:
// "p DECSCL (conformance level not settable), t
// DECSLPP, $ | DECSCPP, $ } DECSASD, $ ~ DECSSDT,
// ) { DECSTGLT, * | DECSNLS, and any unknown/malformed Pt.
function cssTriple(css) {
  if (!css) return null;
  let m = /^#([0-9a-f]{6})$/i.exec(css);
  if (m) return [0, 2, 4].map((k) => parseInt(m[1].slice(k, k + 2), 16));
  m = /^rgb\((\d+),(\d+),(\d+)\)$/.exec(css);
  if (m) return [1, 2, 3].map((k) =>
    Math.max(0, Math.min(255, parseInt(m[k], 10))));
  return null;
}
// SGR color parameter for a rendered CSS color, used only
// when no recorded spec exists: the first palette entry
// with the same rendered value (basic codes preferred),
// else the exact truecolor. Semicolon form throughout:
// that is the form this terminal's own SGR parser accepts.
function sgrColorParam(term, css, bg) {
  const t = cssTriple(css);
  if (!t) return null;
  for (let n = 0; n < 256; n++) {
    const p = cssTriple(paletteColor(term, n));
    if (p && p[0] === t[0] && p[1] === t[1] && p[2] === t[2]) {
      if (n < 8) return String((bg ? 40 : 30) + n);
      if (n < 16) return String((bg ? 100 : 90) + n - 8);
      return `${bg ? 48 : 38};5;${n}`;
    }
  }
  return `${bg ? 48 : 38};2;${t[0]};${t[1]};${t[2]}`;
}
function sgrReport(term) {
  const st = term.style, parts = ["0"];
  if (st.bold) parts.push("1");
  if (st.dim) parts.push("2");
  if (st.italic) parts.push("3");
  // Underline style: plain 4 for single (the form every
  // SGR parser accepts), 4:n for double/curly/dotted/
  // dashed; the 58 color follows in semicolon form like
  // fg/bg, reported whenever set -- including while the
  // style is off, since 24 / 4:0 keep the color and a
  // replay of this report must restore that state.
  const ul = st.underline === true ? 1 : st.underline | 0;
  if (ul === 1) parts.push("4");
  else if (ul >= 2 && ul <= 5) parts.push(`4:${ul}`);
  // Every rendition attribute is really rendered
  // (styleCss), so all report in numeric order before
  // the colors; blink reports its rate (5 slow / 6
  // fast), the font slot its 11-19 selection (primary
  // 10 is the 0 default, unreported), frame/ideogram/
  // script slots their set code. A replay of the report
  // restores the same style (21 comes back as 4:2).
  if (st.blink === 5 || st.blink === 6) parts.push(String(st.blink));
  if (st.inverse) parts.push("7");
  if (st.conceal) parts.push("8");
  if (st.strike) parts.push("9");
  if (st.font >= 1 && st.font <= 9) parts.push(String(10 + st.font));
  if (st.fraktur) parts.push("20");
  if (st.proportional) parts.push("26");
  if (st.frame === 51 || st.frame === 52) parts.push(String(st.frame));
  if (st.overline) parts.push("53");
  if (st.ideoUnder) parts.push(String(st.ideoUnder));
  if (st.ideoOver) parts.push(String(st.ideoOver));
  if (st.ideoStress) parts.push("64");
  if (st.script === 73 || st.script === 74) parts.push(String(st.script));
  if (term.sgrUl) parts.push(term.sgrUl);
  else if (st.underlineColor) {
    const t = cssTriple(st.underlineColor);
    if (t) parts.push(`58;2;${t[0]};${t[1]};${t[2]}`);
  }
  const fg = term.sgrFg || sgrColorParam(term, st.fg, false);
  const bg = term.sgrBg || sgrColorParam(term, st.bg, true);
  if (fg) parts.push(fg);
  if (bg) parts.push(bg);
  return parts.join(";") + "m";
}
// XTGETTCAP (DCS + q Pt ST): Pt is ;-separated hex-encoded
// capability names; the reply carries hex(name)=hex(value)
// for each name really supported here, in request order,
// or the invalid reply when none are. The table is kept
// consistent with the DA1 claim (?62;22, ANSI color) and
// the PTY backend's TERM=xterm-256color: 256 palette
// colors and truecolor SGR are really rendered (RGB is
// the ncurses direct-color value, bits per channel; Tc
// is its boolean form, empty value), and styled/colored
// underlines are really rendered, so Smulx/Setulc carry
// their terminfo values: Smulx takes the style number,
// Setulc takes ONE packed 24-bit RGB parameter and
// decomposes it (the tmux terminal-overrides spelling
// doubles every colon because colon separates override
// entries there; the stored terminfo value -- and the
// SGR this terminal parses -- is the single-colon form
// below, empty color-space slot included), and
// synchronized output is really held/presented, so Sync
// carries its terminfo value (the tmux tty-features
// form: one parameter, 1 emits CSI ?2026h BSU, any other
// value -- 2 or 0 -- emits CSI ?2026l ESU), and the
// rendition attributes are really rendered, so the
// standard terminfo names rev/blink/invis and the ncurses
// extended smxx/rmxx (strikethrough enter/exit, verified
// in xterm-256color's extended entry) carry their SGR
// values. Overline has no terminfo capability name in
// that entry (Smol/Rmol appear only as library sugar
// names), so none is claimed for it; fast blink likewise
// has no capability (blink is the slow form). Nothing
// else is claimed: no Ms (OSC 52 writes are best-effort
// through the permission/focus-gated async browser
// clipboard and the query form is never answered, so the
// capability cannot be promised consistently), no pairs (fg/bg
// combos are not pair-limited here), no key or size
// capabilities (outside the ctlseqs XTGETTCAP scope;
// size is XTWINOPS 18t). Names are case-sensitive: co is
// columns, not colors, and is not answered.
const XTGETTCAP = {
  TN: "xterm-256color", name: "xterm-256color",
  Co: "256", colors: "256",
  RGB: "8/8/8", Tc: "",
  Smulx: "\x1b[4:%p1%dm",
  Setulc: "\x1b[58:2::%p1%{65536}%/%d:%p1%{256}%/%{255}%&%d:%p1%{255}%&%d%;m",
  Sync: "\x1b[?2026%?%p1%{1}%-%tl%eh%;",
  rev: "\x1b[7m", blink: "\x1b[5m", invis: "\x1b[8m",
  smxx: "\x1b[9m", rmxx: "\x1b[29m",
};
const hexEncode = (s) => [...s]
  .map((c) => c.charCodeAt(0).toString(16).padStart(2, "0")).join("");
function applyDcs(term, body) {
  if (body.startsWith("$q")) { // DECRQSS
    const pt = body.slice(2);
    let value = null;
    if (pt === "m") value = sgrReport(term);
    else if (pt === "r") {
      const r = regionOf(term);
      value = `${r.top + 1};${r.bottom + 1}r`;
    } else if (pt === "s") {
      const m = marginsOf(term);
      value = `${m.left + 1};${m.right + 1}s`;
    } else if (pt === '"q') { // DECSCA current setting, verbatim
      value = `${term.protect | 0}"q`;
    } else if (pt === " q") {
      value = `${Math.max(0, Math.min(6, term.cursorStyle | 0))} q`;
    } else if (pt === "*x") { // DECSACE current extent, verbatim
      value = `${term.attrExtent | 0}*x`;
    }
    reply(term, value === null ? "\x1bP0$r\x1b\\" : `\x1bP1$r${value}\x1b\\`);
    return;
  }
  if (body.startsWith("+q")) { // XTGETTCAP
    const pairs = [];
    // Bounded work: at most 64 names, each at most 64
    // decoded characters; malformed entries (empty, odd
    // length, non-hex) are skipped, never answered.
    for (const entry of body.slice(2).split(";").slice(0, 64)) {
      if (entry.length < 2 || entry.length > 128 || entry.length % 2
          || !/^[0-9a-fA-F]+$/.test(entry)) continue;
      let name = "";
      for (let k = 0; k < entry.length; k += 2)
        name += String.fromCharCode(parseInt(entry.slice(k, k + 2), 16));
      if (Object.prototype.hasOwnProperty.call(XTGETTCAP, name))
        pairs.push(`${hexEncode(name)}=${hexEncode(XTGETTCAP[name])}`);
    }
    reply(term, pairs.length
      ? `\x1bP1+r${pairs.join(";")}\x1b\\` : "\x1bP0+r\x1b\\");
    return;
  }
  // Every other DCS (UDK, XTSETTCAP +p, XTGETXRES +Q,
  // graphics...) is swallowed exactly as before.
}

// Consume a discarded overlong string: returns the index
// just past its terminator (BEL for OSC, ST otherwise), or
// -1 when this chunk is all payload. A trailing ESC is
// remembered so an ST split across chunks still ends it.
function scanStringDiscard(term, s) {
  const d = term.stringDiscard;
  let i = 0;
  if (d.esc) {
    if (s.startsWith("\\")) return 1;
    if (s.length) d.esc = false;
  }
  while (i < s.length) {
    if (d.osc && s[i] === "\x07") return i + 1;
    if (s[i] === "\x1b") {
      if (i === s.length - 1) { d.esc = true; return -1; }
      if (s[i + 1] === "\\") return i + 2;
    }
    i++;
  }
  return -1;
}
// Feed one output chunk; incomplete escape sequences (and a
// split surrogate pair) at the chunk tail are held in
// term.pending for the next chunk. [now] (ms epoch) is the
// injectable clock for the ?2026 hold deadline; it defaults
// to Date.now() and tests pass explicit values.
export function feedTerm(term, chunk, now) {
  const at = typeof now === "number" && Number.isFinite(now)
    ? now : Date.now();
  // An expired ?2026 hold force-ends before this chunk is
  // parsed, even if the component timer has not fired yet:
  // the chunk (including a late ESU, then a no-op) is live.
  expireSyncOutput(term, at);
  const text = String(chunk ?? "");
  // Volume bound for the hold, counted at chunk granularity
  // (see beginSync): checked after the chunk is parsed, so
  // an over-volume frame presents whole at the chunk's end.
  const countSyncChunk = () => {
    if (!term.sync) return;
    term.sync.chars += text.length;
    if (term.sync.chars > SYNC_MAX_CHARS) endSync(term);
  };
  let s = term.pending + text;
  term.pending = "";
  if (term.stringDiscard) {
    const past = scanStringDiscard(term, s);
    if (past === -1) { countSyncChunk(); return term; }
    term.stringDiscard = null;
    s = s.slice(past);
  }
  let i = 0;
  while (i < s.length) {
    const ch = s[i];
    if (ch === "\x1b") {
      const rest = s.slice(i);
      if (rest.length < 2) { term.pending = rest; break; }
      const kind = rest[1];
      if (kind === "[") {
        const m = rest.match(/^\x1b\[([0-9;:?><=]*)([ -/]*)([@-~])/);
        if (!m) { if (rest.length < 64) { term.pending = rest; break; } i += 2; continue; }
        // Private prefix is a single leading ? > = < byte;
        // anything else (repeated/misplaced) is malformed
        // and must not be answered or applied.
        let prefix = "", body = m[1];
        if (/^[?><=]/.test(body)) { prefix = body[0]; body = body.slice(1); }
        if (/[?><=]/.test(body)) prefix = "!";
        const params = body.split(";").map((x) => (x === "" ? null : parseInt(x, 10)));
        applyCsi(term, params.length === 1 && params[0] === null ? [] : params, prefix, m[2], m[3], body, at);
        i += m[0].length; continue;
      }
      if (kind === "]" || kind === "P" || kind === "X" || kind === "^" || kind === "_") {
        // OSC / DCS / SOS / PM / APC strings: title, hyperlink,
        // graphics payloads; ends BEL (OSC only) or ST.
        // OSC 52 may carry up to OSC52_MAX_B64 of base64, so
        // its pending cap is that plus framing slack; other
        // strings keep the 64 KiB cap. An overlong string is
        // discarded through its terminator (stringDiscard)
        // instead of dropping just this chunk, so payload
        // arriving in later chunks never prints as text.
        const end = kind === "]" ? rest.search(/\x07|\x1b\\/) : rest.search(/\x1b\\/);
        if (end === -1) {
          const cap = kind === "]" && rest.startsWith("\x1b]52;")
            ? OSC52_MAX_B64 + 64 : 65536;
          if (rest.length < cap) { term.pending = rest; break; }
          term.stringDiscard = { osc: kind === "]", esc: rest.endsWith("\x1b") };
          i = s.length; continue;
        }
        if (kind === "]") {
          // OSC title/color/palette queries; reply uses the
          // same terminator the query used (BEL or ST).
          applyOsc(term, rest.slice(2, end), rest[end] === "\x07" ? "\x07" : "\x1b\\");
        } else if (kind === "P") {
          // DCS queries (DECRQSS / XTGETTCAP); other DCS
          // strings stay swallowed inside applyDcs.
          applyDcs(term, rest.slice(2, end));
        }
        i += end + (rest[end] === "\x07" ? 1 : 2); continue;
      }
      if (kind === "(" || kind === ")" || kind === "#" || kind === "%") {
        if (rest.length < 3) { term.pending = rest; break; }
        i += 3; continue;
      }
      if (kind === "V") term.guarded = true; // SPA, wrap-pending kept
      else if (kind === "W") term.guarded = false; // EPA
      else if (kind === "7") saveCursor(term);
      else if (kind === "8") restoreCursor(term);
      else if (kind === "H") { // HTS: set stop at displayed column
        term.col = effCol(term);
        tabStopsOf(term).add(term.col);
        term.wrapPending = false; term.joinNext = false;
      }
      else if (kind === "D") lineFeed(term); // IND
      else if (kind === "E") { term.col = carriageCol(term); lineFeed(term); } // NEL
      else if (kind === "M") reverseIndex(term); // RI
      else if (kind === "Z") reply(term, "\x1b[?62;22c"); // DECID = DA1
      else if (kind === "c") { // RIS full reset, geometry/queues kept
        const { cols, screenRows, replies, cellPx, windowGeometry,
          clipboard, clipboardChars, kittySerial } = term;
        Object.assign(term, createTerm(cols, screenRows));
        term.replies = replies; term.cellPx = cellPx;
        term.windowGeometry = windowGeometry;
        term.clipboard = clipboard; term.clipboardChars = clipboardChars;
        // The kitty flag stacks clear with the fresh term,
        // but the event serial counter survives: restarting
        // it would alias serials reported before the reset.
        term.kittySerial = kittySerial || 0;
      }
      i += 2; continue;
    }
    if (ch === "\r") { // CR: left margin inside margins, else column 1
      term.col = carriageCol(term);
      term.wrapPending = false; term.joinNext = false;
    }
    else if (ch === "\n" || ch === "\x0b" || ch === "\x0c") {
      term.joinNext = false;
      if (term.newlineMode) term.col = carriageCol(term); // ANSI 20 LNM
      lineFeed(term);
    }
    else if (ch === "\b" || ch === "\x7f") { // BS stops at left margin
      cursorLeft(term, 1);
      term.wrapPending = false; term.joinNext = false;
    } else if (ch === "\t") { // HT to next tab stop, margin-bound
      forwardTab(term, 1);
    } else if (ch === "\x96") term.guarded = true; // SPA, C1 form
    else if (ch === "\x97") term.guarded = false; // EPA, C1 form
    else if (ch >= " " && !(ch >= "\x7f" && ch <= "\x9f")) {
      const cp = s.codePointAt(i);
      if (cp >= 0xd800 && cp <= 0xdbff && i === s.length - 1) { term.pending = ch; break; }
      const full = String.fromCodePoint(cp);
      putChar(term, full); i += full.length; continue;
    }
    i++;
  }
  if (!term.alt && term.rows.length > MAX_ROWS) {
    const drop = term.rows.length - MAX_ROWS;
    term.rows.splice(0, drop); term.row = Math.max(0, term.row - drop);
    clearWrapped(term.rows[0]); // its predecessor was dropped
    if (term.saved && !term.saved.alt) term.saved.row = Math.max(0, term.saved.row - drop);
  }
  countSyncChunk();
  return term;
}

// Render model: lines of {text, style} spans, trailing blanks
// trimmed, adjacent same-style cells merged. Wide chars are
// one cell + a continuation cell (skipped here); combining /
// ZWJ-joined sequences live in the head cell's text. While a
// ?2026 hold is active this returns the BSU snapshot spans
// (the last whole frame), never the live grid, so no render
// path can paint a half-drawn frame; computeTermLines is
// the live-grid computation the snapshot is taken with.
export function termLines(term) {
  if (term && term.sync) return term.sync.lines;
  return computeTermLines(term);
}
function computeTermLines(term) {
  // Cursor cell (mode 25 visible): marked on its span so
  // the component can paint it; padded with blanks when it
  // sits past the written text. Wide-char continuation
  // maps back to the head cell.
  let curRow = -1, curCol = -1;
  if (term.modes && term.modes.cursorVisible) {
    curRow = term.row;
    curCol = Math.max(0, Math.min(term.cols - 1, effCol(term)));
    const line = term.rows[curRow];
    if (line && isCont(line, curCol)) curCol--;
  }
  return term.rows.map((line, r) => {
    let end = line.length;
    // Trailing blanks trim only when nothing would paint:
    // a bg, an inverse swap, a decoration line (under/
    // strike/overline/ideogram lines all draw across
    // spaces), a frame outline or stress dots keep them.
    while (end > 0 && (line[end - 1].ch === " " || line[end - 1].ch === "")
        && !line[end - 1].st?.bg && !line[end - 1].st?.inverse
        && !line[end - 1].st?.strike && !line[end - 1].st?.overline
        && !line[end - 1].st?.underline && !line[end - 1].st?.frame
        && !line[end - 1].st?.ideoUnder && !line[end - 1].st?.ideoOver
        && !line[end - 1].st?.ideoStress) end--;
    if (r === curRow) end = Math.max(end, curCol + 1);
    const spans = [];
    for (let c = 0; c < end; c++) {
      const cell = line[c] || { ch: " ", st: null };
      if (cell.ch === "") continue; // wide-char continuation
      const cursor = r === curRow && c === curCol;
      const key = (cell.st ? JSON.stringify(cell.st) : "") + (cursor ? "|cur" : "");
      const last = spans[spans.length - 1];
      if (last && last.key === key) last.text += cell.ch;
      else spans.push({ text: cell.ch, style: cell.st, key, cursor });
    }
    return spans.map(({ text, style, cursor }) => ({ text, style, cursor }));
  });
}
// Plain screen text; trailing blanks (incl. cursor padding)
// are not text.
export const termText = (term) => termLines(term)
  .map((l) => l.map((s) => s.text).join("").replace(/ +$/, "")).join("\n");

// KeyboardEvent-like -> raw PTY input, or null to let the
// browser handle it (meta shortcuts, IME/dead keys).
// With no kitty flags (or only the pure-enhancement flags
// 4/16) the encoding is the legacy one byte-for-byte:
// KEYMAP forms, application cursor/keypad SS3, backarrow
// BS, ctrl-letter C0 mapping, alt as ESC prefix, meta
// passed through to the browser. Kitty flags change it
// per the kitty keyboard protocol:
// - 1 disambiguate: Esc, ctrl/alt/super+key and keypad
//   keys become CSI unicode;modifiers u (modifiers =
//   1 + shift1/alt2/ctrl4/super8), functional keys use
//   the protocol forms (CSI 1;mod [ABCDEFHPQS] with the 1
//   omitted unmodified, CSI number;mod ~ for Insert/
//   Delete/PageUp/PageDown/F3/F5-F12, CSI code u for the
//   PUA functional keys), superseding DECCKM/DECNKM SS3
//   forms. Enter/Tab/Backspace stay legacy bytes
//   unmodified (shift+Tab stays CSI Z); modified they
//   become CSI 13/9/127;mod u. Plain/shifted text stays
//   plain text. Super (metaKey) is only encoded while
//   disambiguate/all-keys is on; otherwise it stays a
//   browser shortcut, as in legacy.
// - 2 event types: repeat (e.repeat) and release
//   (keyReleaseToPty, wired to keyup) add :2 / :3 to the
//   modifiers field, but only for keys whose press form
//   under the current flags is a CSI sequence; legacy
//   text/Enter/Tab/Backspace/SS3 keys report no release
//   (protocol rule). Press keeps the omitted event type.
//   Without flag 2, keyup encodes nothing at all.
// - 4 alternate keys: CSI code:shifted:base;mod u for
//   CSI-u keys when known. Shifted is the browser's
//   e.key when shift is held and it differs from the
//   unshifted code; base is the physical e.code position
//   on a US layout when that differs from the layout
//   key. Pure enhancement: alone it changes nothing.
// - 8 all keys: text keys, Enter/Tab/Backspace and the
//   modifier keys themselves (57441-57452 by e.code)
//   become CSI u too; caps/num lock modifier bits
//   (64/128) are added when e.getModifierState reports
//   them. Implies disambiguation.
// - 16 associated text: with flag 8, text-producing
//   presses append ;text-codepoint (CSI 97;;97u plain a,
//   CSI 97;2;65u shift+a); without flag 8 it is
//   undefined in the protocol and changes nothing.
// - 32 report serials: pure enhancement of the CSI
//   forms. Exactly the key events reported as CSI escape
//   codes without it are reported with it, same fields,
//   plus a fourth field: CSI code;modifiers;;serial u,
//   CSI 1;modifiers;;serial letter, CSI num;modifiers;;
//   serial ~. All fields before the serial are then
//   present: modifiers always (1 when none), the text
//   field empty when the event has no reported text
//   (no flag 16, or flag 16 without text). It causes no
//   extra events (no releases/repeats beyond flag 2, no
//   lock modifiers beyond flag 8) and changes no key
//   selection: text and legacy-byte reports (plain text,
//   Enter/Tab/Backspace bytes, Esc/ctrl/alt legacy, SS3
//   forms incl. DECCKM arrows and F1-F4/F3) have no
//   serial, while legacy CSI forms (arrows/Home/End
//   outside DECCKM, Insert/Delete/PageUp/PageDown/
//   F5-F12, shift+Tab CSI Z) gain one even with flag 32
//   alone, carrying their real modifiers in the now-
//   mandatory modifiers field. Press/repeat/release
//   each get a fresh serial. The counter is per term
//   (per tab), shared main/alt and with reported mouse
//   events, and survives push/pop, DECSTR and RIS.
// The unshifted codepoint is the lowercase layout key;
// for shifted ASCII symbols and alt-composed characters
// (macOS option+a = å) the browser only reports the
// produced character, so the unshifted key is recovered
// from the physical e.code US position (best effort on
// non-US layouts). Hyper/meta modifier bits and lock
// state without getModifierState are not available from
// browser events and are never invented. IME composition
// and dead keys encode nothing in every mode.
const KEYMAP = {
  Enter: "\r", Backspace: "\x7f", Tab: "\t", Escape: "\x1b",
  ArrowUp: "\x1b[A", ArrowDown: "\x1b[B", ArrowRight: "\x1b[C", ArrowLeft: "\x1b[D",
  Home: "\x1b[H", End: "\x1b[F", PageUp: "\x1b[5~", PageDown: "\x1b[6~",
  Delete: "\x1b[3~", Insert: "\x1b[2~",
  F1: "\x1bOP", F2: "\x1bOQ", F3: "\x1bOR", F4: "\x1bOS",
  F5: "\x1b[15~", F6: "\x1b[17~", F7: "\x1b[18~", F8: "\x1b[19~",
  F9: "\x1b[20~", F10: "\x1b[21~", F11: "\x1b[23~", F12: "\x1b[24~",
};
const APP_CURSOR_KEYS = {
  ArrowUp: "\x1bOA", ArrowDown: "\x1bOB", ArrowRight: "\x1bOC", ArrowLeft: "\x1bOD",
  Home: "\x1bOH", End: "\x1bOF",
};
const APP_KEYPAD = {
  Numpad0: "\x1bOp", Numpad1: "\x1bOq", Numpad2: "\x1bOr", Numpad3: "\x1bOs",
  Numpad4: "\x1bOt", Numpad5: "\x1bOu", Numpad6: "\x1bOv", Numpad7: "\x1bOw",
  Numpad8: "\x1bOx", Numpad9: "\x1bOy", NumpadDecimal: "\x1bOn",
  NumpadAdd: "\x1bOk", NumpadSubtract: "\x1bOm", NumpadMultiply: "\x1bOj",
  NumpadDivide: "\x1bOo", NumpadEnter: "\x1bOM", NumpadEqual: "\x1bOX",
};
// Kitty functional forms: CSI 1;mod letter / CSI num;mod ~
const KITTY_LETTER_KEYS = {
  ArrowUp: "A", ArrowDown: "B", ArrowRight: "C", ArrowLeft: "D",
  Home: "H", End: "F", F1: "P", F2: "Q", F4: "S",
};
const KITTY_TILDE_KEYS = {
  Insert: 2, Delete: 3, PageUp: 5, PageDown: 6, F3: 13,
  F5: 15, F6: 17, F7: 18, F8: 19, F9: 20, F10: 21, F11: 23, F12: 24,
};
// Kitty PUA functional codes (57358+), CSI code;mod u
const KITTY_PUA_KEYS = {
  CapsLock: 57358, ScrollLock: 57359, NumLock: 57360,
  PrintScreen: 57361, Pause: 57362, ContextMenu: 57363,
  MediaPlay: 57428, MediaPause: 57429, MediaPlayPause: 57430,
  MediaStop: 57432, MediaFastForward: 57433, MediaRewind: 57434,
  MediaTrackNext: 57435, MediaTrackPrevious: 57436,
  AudioVolumeDown: 57438, AudioVolumeUp: 57439, AudioVolumeMute: 57440,
};
for (let i = 13; i <= 35; i++) KITTY_PUA_KEYS["F" + i] = 57376 + i - 13;
const KITTY_MODIFIER_KEYS = {
  ShiftLeft: 57441, ControlLeft: 57442, AltLeft: 57443, MetaLeft: 57444,
  ShiftRight: 57447, ControlRight: 57448, AltRight: 57449, MetaRight: 57450,
};
const KITTY_KEYPAD = {
  NumpadDecimal: 57409, NumpadDivide: 57410, NumpadMultiply: 57411,
  NumpadSubtract: 57412, NumpadAdd: 57413, NumpadEnter: 57414,
  NumpadEqual: 57415, NumpadComma: 57416,
};
for (let i = 0; i <= 9; i++) KITTY_KEYPAD["Numpad" + i] = 57399 + i;
// Keypad navigation identity when NumLock is off (e.key is
// the navigation key, e.code stays the keypad position).
const KITTY_KEYPAD_NAV = {
  Numpad7: 57423, Numpad8: 57419, Numpad9: 57421, Numpad4: 57417,
  Numpad5: 57427, Numpad6: 57418, Numpad1: 57424, Numpad2: 57420,
  Numpad3: 57422, Numpad0: 57425, NumpadDecimal: 57426,
};
const NAV_KEY_NAMES = new Set(["Home", "ArrowUp", "PageUp", "ArrowLeft",
  "Clear", "ArrowRight", "End", "ArrowDown", "PageDown", "Insert", "Delete"]);
// Physical e.code -> unshifted US-layout character.
const CODE_CHAR = {
  Minus: "-", Equal: "=", BracketLeft: "[", BracketRight: "]",
  Backslash: "\\", Semicolon: ";", Quote: "'", Comma: ",",
  Period: ".", Slash: "/", Backquote: "`", Space: " ",
};
for (let i = 0; i < 26; i++)
  CODE_CHAR["Key" + String.fromCharCode(65 + i)] = String.fromCharCode(97 + i);
for (let i = 0; i <= 9; i++) CODE_CHAR["Digit" + i] = String(i);
const SHIFTED_SYMBOLS = "!@#$%^&*()_+{}|:\"<>?~";
// type: 1 press, 2 repeat, 3 release.
function encodeKey(e, term, type) {
  if (!e || e.isComposing || typeof e.key !== "string") return null;
  const key = e.key;
  if (key === "Dead" || key === "Process" || key === "Unidentified")
    return null;
  const flags = kittyFlags(term);
  const dis = flags & 9, all = flags & 8, events = flags & 2;
  const serials = flags & 32;
  if (type === 3 && !events) return null;
  if (type === 2 && !events) type = 1;
  // Meta stays a browser/OS shortcut unless the program
  // asked for disambiguated (super) reporting.
  if (e.metaKey && !dis) return null;
  const modes = term && term.modes;
  let bits = (e.shiftKey ? 1 : 0) | (e.altKey ? 2 : 0)
    | (e.ctrlKey ? 4 : 0) | (e.metaKey ? 8 : 0);
  if (all && e.getModifierState) {
    try {
      if (e.getModifierState("CapsLock")) bits |= 64;
      if (e.getModifierState("NumLock")) bits |= 128;
    } catch { /* lock state unavailable: not reported */ }
  }
  const mod = 1 + bits;
  const ev = type === 1 ? "" : ":" + type;
  const csiU = (code, alt, text) => {
    let head = String(code);
    if (alt) head += alt.shifted && alt.base ? `:${alt.shifted}:${alt.base}`
      : alt.shifted ? `:${alt.shifted}` : `::${alt.base}`;
    if (serials)
      return `\x1b[${head};${mod}${ev};${text == null ? "" : text};${nextKittySerial(term)}u`;
    if (mod === 1 && type === 1)
      return text == null ? `\x1b[${head}u` : `\x1b[${head};;${text}u`;
    return `\x1b[${head};${mod}${ev}${text == null ? "" : ";" + text}u`;
  };
  const csiTilde = (num) => serials
    ? `\x1b[${num};${mod}${ev};;${nextKittySerial(term)}~`
    : mod === 1 && type === 1
      ? `\x1b[${num}~` : `\x1b[${num};${mod}${ev}~`;
  const csiLetter = (ch) => serials
    ? `\x1b[1;${mod}${ev};;${nextKittySerial(term)}${ch}`
    : mod === 1 && type === 1
      ? `\x1b[${ch}` : `\x1b[1;${mod}${ev}${ch}`;
  if (modes && modes.appKeypad && e.code && APP_KEYPAD[e.code] && !dis)
    return type === 3 ? null : APP_KEYPAD[e.code];
  if (key === "Shift" || key === "Control" || key === "Alt" || key === "Meta") {
    if (!all) return null;
    const fallback = { Shift: 57441, Control: 57442, Alt: 57443, Meta: 57444 };
    return csiU(KITTY_MODIFIER_KEYS[e.code] || fallback[key]);
  }
  if (dis && e.code && e.code.startsWith("Numpad")) {
    const nav = NAV_KEY_NAMES.has(key) ? KITTY_KEYPAD_NAV[e.code] : null;
    const kp = nav || KITTY_KEYPAD[e.code];
    if (kp) return csiU(kp);
  }
  if (key === "Escape")
    return dis ? csiU(27) : type === 3 ? null : "\x1b";
  if (key === "Enter" || key === "Tab" || key === "Backspace") {
    const code = key === "Enter" ? 13 : key === "Tab" ? 9 : 127;
    if (all) return csiU(code);
    if (dis && bits !== 0 && !(key === "Tab" && bits === 1))
      return csiU(code);
    // Legacy bytes; only shift+Tab (already a CSI form)
    // reports a release under flag 2.
    if (type === 3)
      return key === "Tab" && bits === 1 ? csiLetter("Z") : null;
    if (key === "Enter") return "\r";
    if (key === "Tab")
      return e.shiftKey ? (serials ? csiLetter("Z") : "\x1b[Z") : "\t";
    return modes && modes.backarrowBS ? "\b" : "\x7f";
  }
  if (KITTY_LETTER_KEYS[key] || KITTY_TILDE_KEYS[key]) {
    if (flags & 11) // disambiguate, event types, or all-keys
      return KITTY_LETTER_KEYS[key]
        ? csiLetter(KITTY_LETTER_KEYS[key]) : csiTilde(KITTY_TILDE_KEYS[key]);
    if (type === 3) return null;
    if (serials) {
      // Flag 32 alone: legacy CSI forms (arrows/Home/End
      // outside DECCKM, Insert/Delete/PageUp/PageDown/
      // F5-F12) gain a serial; legacy SS3 forms (DECCKM
      // arrows/Home/End, F1-F4, F3) are legacy bytes and
      // have none.
      if (modes && modes.appCursor && APP_CURSOR_KEYS[key])
        return APP_CURSOR_KEYS[key];
      if (key === "F1" || key === "F2" || key === "F4" || key === "F3")
        return KEYMAP[key];
      return KITTY_LETTER_KEYS[key]
        ? csiLetter(KITTY_LETTER_KEYS[key]) : csiTilde(KITTY_TILDE_KEYS[key]);
    }
    if (modes && modes.appCursor && APP_CURSOR_KEYS[key])
      return APP_CURSOR_KEYS[key];
    return KEYMAP[key];
  }
  if (KITTY_PUA_KEYS[key])
    return flags & 11 ? csiU(KITTY_PUA_KEYS[key]) : null;
  if ([...key].length === 1) {
    const cp = key.codePointAt(0);
    const codeChar = CODE_CHAR[e.code] || null;
    let unshifted = cp;
    if (e.altKey && cp > 127 && codeChar)
      unshifted = codeChar.codePointAt(0); // alt-composed (macOS)
    else if (e.shiftKey && codeChar && SHIFTED_SYMBOLS.includes(key))
      unshifted = codeChar.codePointAt(0); // shift+1 = ! -> 1
    else {
      const lower = key.toLowerCase();
      if (lower !== key && [...lower].length === 1 && /\p{L}/u.test(key))
        unshifted = lower.codePointAt(0);
    }
    let alt = null;
    if (flags & 4) {
      const shifted = e.shiftKey && cp >= 32 && cp !== unshifted ? cp : null;
      const base = codeChar && codeChar.codePointAt(0) !== unshifted
        ? codeChar.codePointAt(0) : null;
      if (shifted || base) alt = { shifted, base };
    }
    if (all) {
      const text = flags & 16 && type !== 3 && cp >= 32 && cp !== 127
        && !e.ctrlKey && !e.metaKey && (!e.altKey || cp > 127) ? cp : null;
      return csiU(unshifted, alt, text);
    }
    if (dis && (e.ctrlKey || e.altKey || e.metaKey))
      return csiU(unshifted, alt, null);
    if (type === 3 || key.length !== 1) return null;
    if (e.ctrlKey) {
      const up = key.toUpperCase();
      if (up >= "@" && up <= "_")
        return String.fromCharCode(up.charCodeAt(0) - 64);
      if (key === " ") return "\0";
      return null;
    }
    return (e.altKey ? "\x1b" : "") + key;
  }
  return null;
}
// term is optional; when given, DECSET 1/66/67 and the
// kitty flag stacks change the sequences as documented
// above. keyToPty is keydown (press, or repeat when
// e.repeat); keyReleaseToPty is keyup and encodes only
// under kitty flag 2 for CSI-form keys.
export function keyToPty(e, term) {
  return encodeKey(e, term, e && e.repeat ? 2 : 1);
}
export function keyReleaseToPty(e, term) {
  return encodeKey(e, term, 3);
}

// Paste input: wrapped in bracketed-paste markers only
// when the program enabled DECSET 2004; embedded markers
// are stripped so pasted text cannot end the paste early.
export function pasteText(term, text) {
  const s = String(text ?? "");
  if (!term || !term.modes || !term.modes.bracketedPaste) return s;
  return "\x1b[200~" + s.replace(/\x1b\[20[01]~/g, "") + "\x1b[201~";
}
// DECSET 1004 focus reporting; null when not enabled.
// Terminal image paste / file drop (cxu web F27): files go
// through the authed cxu-web upload route into a controlled
// server directory; the returned real paths are inserted
// into the active PTY shell-quoted, space-separated, with a
// trailing space and NO newline (never auto-enter). Cap
// matches the server and the composer attachment cap.
export const TERM_UPLOAD_MAX = 12 * 1024 * 1024;
// POSIX single-quote: everything literal except ' itself,
// which closes, escapes, and reopens ('\'').
export const shellQuotePath = (p) =>
  "'" + String(p).replace(/'/g, "'\\''") + "'";
export const termUploadInsert = (paths) =>
  paths.length ? paths.map(shellQuotePath).join(" ") + " " : "";
// Files from a paste event: clipboardData.files first, then
// items (some browsers expose pasted images only there).
export function termPasteFiles(cd) {
  if (!cd) return [];
  const files = [...(cd.files || [])].filter(Boolean);
  if (files.length) return files;
  return [...(cd.items || [])]
    .filter((it) => it && it.kind === "file" && it.getAsFile)
    .map((it) => it.getAsFile())
    .filter(Boolean);
}
export const termDropFiles = (dt) =>
  dt ? [...(dt.files || [])].filter(Boolean) : [];
// Upload sequentially via uploadOne(file) -> server path.
// All-or-nothing: sizes are checked before any upload, and
// any failure returns insert "" so no partial path list is
// ever typed into the shell.
export async function uploadTermFiles(files, uploadOne) {
  const list = [...(files || [])];
  if (!list.length) return { insert: "", paths: [], error: null };
  const big = list.find((f) => f && f.size > TERM_UPLOAD_MAX);
  if (big)
    return { insert: "", paths: [],
      error: "too large (max 12MB): " + (big.name || "file") };
  const paths = [];
  for (const f of list) {
    try {
      const path = await uploadOne(f);
      if (!path) throw new Error("server returned no path");
      paths.push(path);
    } catch (e) {
      return { insert: "", paths: [],
        error: ((f && f.name) || "file") + ": "
          + (e && e.message ? e.message : String(e)) };
    }
  }
  return { insert: termUploadInsert(paths), paths, error: null };
}
export function focusEvent(term, focused) {
  if (!term || !term.modes || !term.modes.focus) return null;
  return focused ? "\x1b[I" : "\x1b[O";
}

// --- Mouse reporting (DECSET 1000/1002/1003 tracking,
// --- encodings 1005 UTF-8 / 1006 SGR / 1015 urxvt /
// --- 1016 SGR-pixel) ---
// xterm ctlseqs semantics. Tracking gates which events
// report at all: 1000 press/release only, 1002 adds
// motion while a button is held, 1003 adds all motion
// (no-button motion button code 3); wheel reports under
// any tracking mode. An encoding alone reports nothing.
// The component owns the browser-side policy (Shift
// bypass for text selection, touch never reported);
// this pure helper owns gating + encoding so both are
// unit-tested.
// Event: { type: "press"|"release"|"motion"|"wheel",
//   button: 0|1|2 (left/middle/right; null = no button,
//   motion only), x, y: 1-based cell coordinates,
//   px, py: 1-based pixel coordinates from the same
//   grid origin (1016 only; missing px/py falls back
//   to the cell's origin pixel via term.cellPx, else
//   to the cell coordinates),
//   shift/meta/ctrl: modifier booleans (meta = Alt),
//   deltaX/deltaY: wheel deltas, sign only }.
// Button code Cb: button + 32 for motion, wheel 64 up /
// 65 down / 66 left / 67 right, modifiers shift +4,
// meta +8, ctrl +16.
// Encodings (ctlseqs "Extended coordinates"):
// - SGR-pixel (1016): same shape as SGR, CSI < Cb;Px;Py
//   M with final m for release and the button code
//   retained, but Px/Py are pixels (xterm counts pixels
//   from 1 like cells), clamped >= 1, uncapped.
// - SGR (1006): CSI < Cb;Cx;Cy M/m as above with cell
//   coordinates clamped >= 1, uncapped.
// - urxvt (1015): CSI Cb;Cx;Cy M decimal, Cb keeps the
//   X10 +32 (release code 3+32), final always M,
//   coordinates clamped >= 1, uncapped.
// - UTF-8 (1005): CSI M plus Cb/Cx/Cy each value+32
//   encoded as a UTF-8 codepoint (Cb included, per
//   ctlseqs), release button code 3, coordinates
//   clamped to 1..2015 (2015+32 = 2047, the largest
//   two-byte UTF-8 value; below 95 the bytes are
//   identical to X10).
// - X10/normal (no encoding): CSI M plus three bytes
//   each value+32, release button code 3 (which button
//   is not said), coordinates clamped to 1..223 so the
//   byte stays <= 255.
// Encodings are mutually exclusive: ctlseqs calls the
// protocol encodings mutually exclusive and xterm keeps
// a single encoding slot, so applyDecMode clears the
// other three flags when one encoding is set (last
// DECSET wins, parameter order within a combined
// sequence; a program enabling 1006 then 1016 gets
// pixels, 1016 then 1006 gets SGR cells). Resetting
// the current encoding leaves no encoding (X10/normal
// below); no earlier encoding revives. DECRQM answers
// only the current encoding set, the rest reset. The
// branch order below is therefore just dispatch on the
// one flag that can be set, not a priority.
export const mouseTracking = (term) => !!(term && term.modes
  && (term.modes.mouse1000 || term.modes.mouse1002 || term.modes.mouse1003));
export function encodeMouse(term, ev) {
  if (!mouseTracking(term) || !ev) return null;
  const modes = term.modes;
  const mods = (ev.shift ? 4 : 0) + (ev.meta ? 8 : 0) + (ev.ctrl ? 16 : 0);
  let cb, release = false;
  if (ev.type === "press" || ev.type === "release") {
    if (ev.button !== 0 && ev.button !== 1 && ev.button !== 2) return null;
    cb = ev.button + mods;
    release = ev.type === "release";
  } else if (ev.type === "motion") {
    if (ev.button == null) {
      if (!modes.mouse1003) return null;
      cb = 3 + 32 + mods;
    } else {
      if (ev.button !== 0 && ev.button !== 1 && ev.button !== 2) return null;
      if (!modes.mouse1002 && !modes.mouse1003) return null;
      cb = ev.button + 32 + mods;
    }
  } else if (ev.type === "wheel") {
    if (ev.deltaY) cb = (ev.deltaY < 0 ? 64 : 65) + mods;
    else if (ev.deltaX) cb = (ev.deltaX < 0 ? 66 : 67) + mods;
    else return null;
  } else return null;
  const x = Math.max(1, Math.floor(ev.x) || 1);
  const y = Math.max(1, Math.floor(ev.y) || 1);
  let out;
  if (modes.mouseSgrPixel) {
    const cell = term.cellPx;
    const px = Math.max(1, Number.isFinite(ev.px) ? Math.floor(ev.px)
      : cell ? (x - 1) * cell.w + 1 : x);
    const py = Math.max(1, Number.isFinite(ev.py) ? Math.floor(ev.py)
      : cell ? (y - 1) * cell.h + 1 : y);
    out = `\x1b[<${cb};${px};${py}${release ? "m" : "M"}`;
  } else if (modes.mouseSgr) out = `\x1b[<${cb};${x};${y}${release ? "m" : "M"}`;
  else if (modes.mouseUrxvt)
    out = `\x1b[${(release ? 3 + mods : cb) + 32};${x};${y}M`;
  else if (modes.mouseUtf8) {
    const ch = (v) => String.fromCodePoint(Math.min(2015, v) + 32);
    out = "\x1b[M" + ch(release ? 3 + mods : cb) + ch(x) + ch(y);
  } else {
    const byte = (v) => String.fromCharCode(Math.min(223, v) + 32);
    out = "\x1b[M" + byte(release ? 3 + mods : cb) + byte(x) + byte(y);
  }
  // Key and mouse events share one serial space (kitty
  // serial spec): a reported mouse event consumes a
  // serial even though the xterm mouse encodings have no
  // field to carry it, so a later key serial can never
  // alias this mouse event. Unreported events (gated
  // above, returned null) consume nothing.
  nextKittySerial(term);
  return out;
}
// Bounded motion stream for the component: a motion
// report identical to the last reported event is
// dropped, so pointermove spam cannot flood the PTY.
// Dedup follows the encoding for free: cell encodings
// dedupe per cell/button/modifiers, 1016 dedupes per
// pixel (a new pixel in the same cell still reports,
// an identical pixel does not). Press / release /
// wheel always report and re-arm the gate.
export function createMouseGate() {
  let last = null;
  return {
    report(term, ev) {
      const serialBefore = term && term.kittySerial;
      const out = encodeMouse(term, ev);
      if (!out) return null;
      if (ev.type === "motion" && out === last) {
        // Dropped, not reported: give the serial back so
        // only reported mouse events consume one.
        if (term) term.kittySerial = serialBefore || 0;
        return null;
      }
      last = out;
      return out;
    },
    reset() { last = null; },
  };
}

// --- Alternate scroll (DECSET 1007) ---
// xterm ctlseqs: 1007 enables Alternate Scroll Mode
// (the alternateScroll resource, default off). While
// the alternate screen is displayed, wheel up/down
// sends cursor-up/down keys instead of scrolling
// scrollback. Mouse tracking (1000/1002/1003) takes
// precedence: with any tracking mode on, the wheel is
// a mouse report (encodeMouse) and never cursor keys;
// an encoding alone (1005/1006/1015/1016) does not
// take the wheel. On the
// main buffer, or with 1007 reset, the wheel is the
// native scroll it always was. The synthesized keys
// follow DECCKM exactly like real arrow keys (keyToPty):
// CSI A/B normally, SS3 A/B under application cursor
// keys, and CSI A/B again while kitty keyboard flags
// 1/2/8 make real arrows take the CSI form; under kitty
// flag 32 the CSI form carries a serial per synthesized
// key (CSI 1;1;;serial A/B), the SS3 form none.
// Horizontal wheel is not converted (xterm only
// rebinds the vertical scroll-back/scroll-forw actions).
export const alternateScrollActive = (term) => !!(term && term.alt
  && term.modes && term.modes.alternateScroll && !mouseTracking(term));
// Deterministic wheel->lines conversion with sub-line
// accumulation, so trackpad pixel deltas are neither
// rounded away nor amplified: the event delta is
// normalized to pixels (deltaMode 0 pixels as-is, 1
// lines x linePx, 2 pages x linePx x screenRows; an
// unusable linePx falls back to 16), added to a signed
// remainder, and whole lines (truncation toward zero)
// emit one cursor key each, the remainder carrying to
// the next event (a direction reversal first cancels
// the remainder). One event emits at most 100 keys and
// drops any excess, so a huge delta cannot flood the
// PTY. A wheel event arriving while alternate scroll
// is inactive (main buffer, 1007 off, tracking on)
// clears the remainder, as does switching terms, so
// no stale fraction leaks into a later gesture.
const ALT_SCROLL_MAX_KEYS = 100;
export function createAlternateScrollGate() {
  let acc = 0, lastTerm = null;
  return {
    report(term, ev) {
      if (term !== lastTerm) { acc = 0; lastTerm = term; }
      if (!alternateScrollActive(term)) { acc = 0; return null; }
      if (!ev || !Number.isFinite(ev.deltaY) || !ev.deltaY) return null;
      const linePx = Number.isFinite(ev.linePx) && ev.linePx > 0
        ? ev.linePx : 16;
      const unit = ev.deltaMode === 1 ? linePx
        : ev.deltaMode === 2
          ? linePx * Math.max(1, Math.floor(term.screenRows) || 1)
          : 1;
      acc += ev.deltaY * unit;
      let lines = Math.trunc(acc / linePx);
      if (!lines) return null;
      if (Math.abs(lines) > ALT_SCROLL_MAX_KEYS) {
        lines = Math.sign(lines) * ALT_SCROLL_MAX_KEYS;
        acc = 0; // excess dropped, never a backlog
      } else acc -= lines * linePx;
      const flags = kittyFlags(term);
      if (term.modes.appCursor && !(flags & 11))
        return (lines < 0 ? "\x1bOA" : "\x1bOB").repeat(Math.abs(lines));
      const letter = lines < 0 ? "A" : "B";
      if (!(flags & 32)) return `\x1b[${letter}`.repeat(Math.abs(lines));
      let out = "";
      for (let i = 0; i < Math.abs(lines); i++)
        out += `\x1b[1;1;;${nextKittySerial(term)}${letter}`;
      return out;
    },
    reset() { acc = 0; lastTerm = null; },
  };
}

// Streaming UTF-8 decoder for one PTY session's output.
// Backend chunks are raw bytes cut at arbitrary boundaries
// (live Unix.read up to 64KiB, replay in fixed 64KiB
// slices), so a multi-byte character can straddle two
// frames -- or a disconnect, since the tab cursor counts
// raw bytes and reconnect replay resumes mid-character.
// decode(..., {stream:true}) holds an incomplete trailing
// sequence instead of emitting U+FFFD for each half, and
// the held bytes complete when the next frame arrives;
// truly invalid bytes still yield U+FFFD without swallowing
// following text. One decoder per tab, kept across
// same-session reconnects, reset for a fresh session so a
// stale half-sequence never pollutes it.
export function createPtyDecoder() {
  let decoder = new TextDecoder("utf-8");
  return {
    decode(bytes) { return decoder.decode(bytes, { stream: true }); },
    // End-of-stream flush: any held incomplete sequence is
    // genuinely truncated, so it surfaces as U+FFFD (once)
    // and the decoder returns to a clean state.
    flush() { const text = decoder.decode(); decoder = new TextDecoder("utf-8"); return text; },
    reset() { decoder = new TextDecoder("utf-8"); },
  };
}
// WS frame -> {kind:"output",text,bytes} | {kind:"meta",cursor}.
// Accepts string, ArrayBuffer, or Uint8Array (tests). [bytes]
// is the frame's UTF-8 byte length: the backend cursor counts
// bytes, so a tab advances its cursor by bytes displayed even
// if the trailing meta frame is lost in a disconnect; the meta
// frame that follows each chunk then confirms it exactly.
// [stream] is the tab's createPtyDecoder() state: binary
// output decodes through it so split characters reassemble;
// meta frames (leading 0) never enter it, so a meta frame
// between the two halves of a character is harmless. A
// string frame is already decoded text (legacy/text-frame
// peers): it passes through verbatim, flushing any held
// half-sequence first as U+FFFD since that sequence can no
// longer complete; its byte count is its own UTF-8 length
// (held bytes were counted by the frame that carried them).
// Without [stream] decoding is one-shot, as before.
export function parsePtyFrame(data, stream) {
  if (typeof data === "string") {
    const held = stream ? stream.flush() : "";
    return { kind: "output", text: held + data,
      bytes: new TextEncoder().encode(data).length };
  }
  const bytes = data instanceof Uint8Array ? data : new Uint8Array(data);
  if (bytes[0] === 0) {
    try { return { kind: "meta", cursor: JSON.parse(new TextDecoder().decode(bytes.slice(1))).cursor }; }
    catch { return { kind: "meta", cursor: null }; }
  }
  return { kind: "output",
    text: stream ? stream.decode(bytes) : new TextDecoder().decode(bytes),
    bytes: bytes.length };
}
export function ptyConnectUrl(loc, id, ticket, cursor) {
  const scheme = loc.protocol === "https:" ? "wss:" : "ws:";
  return `${scheme}//${loc.host}/api/pty/${encodeURIComponent(id)}/connect`
    + `?ticket=${encodeURIComponent(ticket)}&cursor=${cursor || 0}`;
}
export const clampSize = (cols, rows) => ({
  cols: Math.max(20, Math.min(500, Math.floor(cols) || 80)),
  rows: Math.max(5, Math.min(200, Math.floor(rows) || 24)),
});
export function estimateSize(widthPx, heightPx, charPx, linePx) {
  if (!widthPx || !heightPx || !charPx || !linePx) return clampSize(80, 24);
  return clampSize(Math.floor(widthPx / charPx), Math.floor(heightPx / linePx));
}

// --- Multi-tab terminal state machine (pure, no DOM/WS) ---
// Each tab owns an independent PTY session id, output buffer
// (createTerm), status and cursor; switching only changes
// activeKey, background tabs keep buffering. The component
// owns sockets keyed by tab.key and DELETEs only the closed
// tab's own id. Seq numbers are never reused, so titles stay
// distinguishable after closes.
export function createTermTabs() {
  return { tabs: [], activeKey: null, nextSeq: 1 };
}
export function addTermTab(state, size) {
  const seq = state.nextSeq++;
  const tab = {
    key: "term-" + seq, seq, id: null,
    term: createTerm(size && size.cols, size && size.rows),
    status: "starting", error: null, cursor: 0, size: size || null,
    decoder: createPtyDecoder(),
    attempts: 0, dead: false,
    cwd: "", command: "", title: "",
  };
  state.tabs.push(tab);
  state.activeKey = tab.key;
  return tab;
}
export const findTermTab = (state, key) => state.tabs.find((x) => x.key === key) || null;
export const activeTermTab = (state) => findTermTab(state, state.activeKey);
export const isTabLive = (tab) => !!tab && (tab.status === "starting"
  || tab.status === "connected" || tab.status === "reconnecting");
export function setTabSession(state, key, session) {
  const tab = findTermTab(state, key);
  if (!tab || !session) return null;
  // A different session id is a fresh byte stream: drop any
  // half-character held from the previous session. Same id
  // (reattach) keeps it, so replay from the byte cursor can
  // complete a character split by the disconnect.
  if (tab.id && session.id && tab.id !== session.id && tab.decoder)
    tab.decoder.reset();
  tab.id = session.id || null; tab.dead = false;
  tab.cwd = session.cwd || "";
  tab.command = session.command || "";
  tab.title = session.title || "";
  if (session.size) { tab.size = session.size; resizeTerm(tab.term, session.size.cols, session.size.rows); }
  return tab;
}
export function setTabStatus(state, key, status, error) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  tab.status = status;
  if (error !== undefined) tab.error = error;
  return tab;
}
// A failed create/connect marks only its own tab; existing
// tabs keep their sessions, buffers and status.
export function failTermTab(state, key, error) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  tab.status = "error"; tab.error = error || null; tab.id = null;
  tab.attempts = 0; tab.dead = false;
  return tab;
}
// Retry reuses the same tab (same seq/title slot) with a
// fresh buffer; other tabs are untouched.
export function restartTermTab(state, key, size) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  tab.term = createTerm(size && size.cols, size && size.rows);
  tab.size = size || null;
  tab.status = "starting"; tab.error = null;
  tab.id = null; tab.cursor = 0; tab.cwd = ""; tab.command = ""; tab.title = "";
  tab.decoder = createPtyDecoder();
  tab.attempts = 0; tab.dead = false;
  state.activeKey = tab.key;
  return tab;
}
// Output routes strictly by tab key; frames for a closed
// (removed) tab are dropped, never resurrect it.
export function feedTab(state, key, text, now) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  feedTerm(tab.term, text, now);
  return tab;
}
export function tabFrame(state, key, frame, now) {
  const tab = findTermTab(state, key);
  if (!tab || !frame) return null;
  if (frame.kind === "meta") { if (frame.cursor != null) tab.cursor = frame.cursor; }
  else {
    feedTerm(tab.term, frame.text, now);
    // Advance by displayed bytes so a drop between this frame
    // and its trailing meta cannot replay it as a duplicate;
    // the meta (when it arrives) is authoritative.
    tab.cursor += frame.bytes != null ? frame.bytes
      : new TextEncoder().encode(frame.text || "").length;
  }
  return tab;
}
// Raw WS message -> tab: parse through the tab's own
// streaming decoder (created on demand for hand-built tabs),
// then apply. Frames for a closed tab drop before decoding.
// The decoder lives on the tab, so it survives socket
// reconnects to the same session and is reset only by
// restart / a different session id (see above).
export function tabPtyFrame(state, key, data, now) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  if (!tab.decoder) tab.decoder = createPtyDecoder();
  return tabFrame(state, key, parsePtyFrame(data, tab.decoder), now);
}
// --- Same-session reconnect planning (pure) ---
// A dropped socket keeps the tab's session id, buffer and byte
// cursor; reconnecting reattaches to the same PTY with
// ?cursor= so the backend replays only output produced while
// disconnected. Only a dead session (server close 4404 =
// exited/vanished, 1000 = session ended) or a tab with no
// session falls back to delete + recreate, so retry never
// leaks the old shell. Transient drops retry with backoff up
// to a bound, then park in "closed" (id/cursor kept) for a
// manual retry that reattaches the same session first.
export const TERM_RECONNECT_MAX = 10;
export const reconnectDelay = (attempt) =>
  Math.min(5000, 250 * 2 ** Math.max(0, attempt || 0));
export function markTabConnected(state, key) {
  const tab = findTermTab(state, key);
  if (!tab) return null;
  tab.status = "connected"; tab.attempts = 0; tab.dead = false; tab.error = null;
  return tab;
}
export function planTermReconnect(state, key, closeCode) {
  const tab = findTermTab(state, key);
  if (!tab) return { action: "gone" };
  if (!tab.id) { tab.status = "closed"; return { action: "closed" }; }
  if (closeCode === 4404 || closeCode === 1000) {
    tab.dead = true; tab.status = "closed"; tab.attempts = 0;
    return { action: "dead", id: tab.id, cursor: tab.cursor };
  }
  if (tab.attempts >= TERM_RECONNECT_MAX) {
    tab.status = "closed";
    return { action: "giveup", id: tab.id, cursor: tab.cursor };
  }
  const delay = reconnectDelay(tab.attempts);
  tab.attempts += 1;
  tab.status = "reconnecting";
  return { action: "reconnect", id: tab.id, cursor: tab.cursor,
    delay, attempt: tab.attempts };
}
// Manual retry: reattach the same session (buffer/cursor kept)
// unless it is known dead, in which case the caller DELETEs
// deleteId and creates fresh; no session creates fresh.
export function planTermRetry(state, key) {
  const tab = findTermTab(state, key);
  if (!tab) return { action: "gone" };
  if (isTabLive(tab)) return { action: "live", id: tab.id };
  if (tab.id && !tab.dead) {
    tab.attempts = 0; tab.error = null; tab.status = "reconnecting";
    return { action: "reattach", id: tab.id, cursor: tab.cursor };
  }
  if (tab.id && tab.dead) return { action: "recreate", deleteId: tab.id };
  return { action: "create" };
}
export function selectTermTab(state, key) {
  if (!findTermTab(state, key)) return activeTermTab(state);
  state.activeKey = key;
  return activeTermTab(state);
}
// Removes and returns the tab (component closes its socket
// and DELETEs tab.id). Closing the active tab activates the
// right neighbor, else the left, else the empty state.
export function closeTermTab(state, key) {
  const idx = state.tabs.findIndex((x) => x.key === key);
  if (idx === -1) return null;
  const [removed] = state.tabs.splice(idx, 1);
  if (state.activeKey === key) {
    const next = state.tabs[idx] || state.tabs[idx - 1] || null;
    state.activeKey = next ? next.key : null;
  }
  return removed;
}
const baseName = (p) => {
  const parts = String(p || "").split(/[\\/]/).filter(Boolean);
  return parts.length ? parts[parts.length - 1] : "";
};
// Title from what the backend actually returned: seq plus
// cwd basename, else command basename, else seq alone.
export function termTabTitle(tab, label) {
  const suffix = baseName(tab && tab.cwd) || baseName(tab && tab.command);
  return label + " " + (tab ? tab.seq : "") + (suffix ? " · " + suffix : "");
}

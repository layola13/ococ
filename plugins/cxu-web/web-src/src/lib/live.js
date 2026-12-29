// Live streaming segments for one running turn.
//
// Backend shape (lib/server_events.ml turn publisher): each
// provider step is its own assistant message -- the id rotates
// per step and text/reasoning ordinals restart at 0 (counted
// separately). session.text/reasoning started/delta/ended
// carry assistantMessageID+ordinal, ended carries the full
// text; tool events carry assistantMessageID+id. Deltas batch
// for 100ms but block starts/ends flush first, so arrival
// order on the single SSE stream is the model's order.
//
// The old front-end appended every delta into one liveText /
// liveReasoning string and rendered reasoning -> text -> tools
// in fixed order, so a multi-step text/tool/text turn glued
// together with no separator and tools always sank to the
// bottom. Here each (assistantMessageID, kind, ordinal) block
// and each (assistantMessageID, tool id) is its own segment,
// kept in arrival order; rendering walks the array as-is.
//
// ended reconciles: the segment text becomes the full text
// from the event (replace, never append), so deltas lost to a
// disconnect are filled in and shown text is not duplicated.
// An ended with no prior started/delta creates the segment at
// its arrival position. A delta arriving after its segment
// ended is late/duplicate and ignored. Events without ids
// (legacy shapes) segment by adjacency: a text/reasoning delta
// continues the last segment only when it is the same kind, so
// text/tool/text still separates instead of gluing.
//
// Pure and immutable: returns a new array (or the input when
// nothing changed), never mutates the segments passed in.

const baseKey = (kind, assistantMessageID, ordinal, toolKey) =>
  kind + "|" + (assistantMessageID || "") + "|" + (kind === "tool" ? toolKey || "" : ordinal == null ? "" : ordinal);

function lastIndexOfBase(segments, base) {
  for (let i = segments.length - 1; i >= 0; i--)
    if (segments[i].base === base) return i;
  return -1;
}

function createSegment(segments, fields) {
  const base = baseKey(fields.kind, fields.assistantMessageID, fields.ordinal, fields.toolKey);
  const occurrence = segments.filter((s) => s.base === base).length;
  return { base, key: base + "#" + occurrence, text: "", label: "", ended: false, ...fields };
}

function replaceAt(segments, idx, segment) {
  const next = segments.slice();
  next[idx] = segment;
  return next;
}

export function applyLiveEvent(segments, ev) {
  if (!ev || !Array.isArray(segments)) return segments;
  if (ev.kind === "tool") {
    const toolKey = String(ev.toolKey || "tool");
    const assistantMessageID = ev.assistantMessageID || null;
    let idx = lastIndexOfBase(segments, baseKey("tool", assistantMessageID, null, toolKey));
    if (idx < 0) {
      // A later tool event may omit the assistant id (or the
      // first one did): adopt the existing segment for this
      // tool id instead of splitting it at a new position.
      for (let i = segments.length - 1; i >= 0; i--) {
        const s = segments[i];
        if (s.kind === "tool" && s.toolKey === toolKey
          && (!s.assistantMessageID || !assistantMessageID)) { idx = i; break; }
      }
    }
    if (idx < 0)
      return [...segments, createSegment(segments, { kind: "tool", assistantMessageID,
        ordinal: null, toolKey, label: ev.toolLabel || toolKey })];
    const prev = segments[idx];
    return replaceAt(segments, idx, { ...prev,
      assistantMessageID: prev.assistantMessageID || assistantMessageID,
      label: ev.toolLabel || prev.label });
  }
  if (ev.kind !== "text" && ev.kind !== "reasoning") return segments;
  const kind = ev.kind;
  const assistantMessageID = ev.assistantMessageID || null;
  const ordinal = typeof ev.ordinal === "number" ? ev.ordinal : null;
  const phase = ev.phase || "delta";
  const legacy = !assistantMessageID && ordinal == null;
  let idx;
  if (legacy) {
    // No identity on the wire: continue only an adjacent
    // same-kind segment; anything else starts a new segment.
    const last = segments[segments.length - 1];
    idx = last && last.kind === kind && last.legacy ? segments.length - 1 : -1;
    if (idx >= 0 && segments[idx].ended) {
      // Without identity an ended block cannot absorb what
      // follows: a repeat of the same full text is idempotent,
      // anything else is the next block.
      if (phase === "ended" && segments[idx].text === String(ev.text ?? "")) return segments;
      idx = -1;
    }
    if (phase === "started" && idx >= 0 && segments[idx].text) idx = -1;
  } else {
    idx = lastIndexOfBase(segments, baseKey(kind, assistantMessageID, ordinal, null));
  }
  if (phase === "started") {
    if (idx >= 0 && !segments[idx].ended) return segments;
    // No segment yet, or the same key already ended (ordinal
    // reused): anchor a fresh segment at this position so
    // later deltas land here, not before intervening tools.
    return [...segments, createSegment(segments, { kind, assistantMessageID, ordinal, legacy })];
  }
  if (phase === "ended") {
    const full = String(ev.text ?? "");
    if (idx < 0)
      return [...segments, createSegment(segments, { kind, assistantMessageID, ordinal, legacy,
        text: full, ended: true })];
    const prev = segments[idx];
    if (prev.ended && prev.text === full) return segments;
    return replaceAt(segments, idx, { ...prev, text: full, ended: true });
  }
  // delta
  const chunk = String(ev.delta ?? "");
  if (!chunk) return segments;
  if (idx < 0)
    return [...segments, createSegment(segments, { kind, assistantMessageID, ordinal, legacy, text: chunk })];
  const prev = segments[idx];
  if (prev.ended) return segments; // late delta after reconcile
  return replaceAt(segments, idx, { ...prev, text: prev.text + chunk });
}

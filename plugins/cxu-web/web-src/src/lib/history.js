// Message-history pagination over GET /api/session/:id/message.
//
// Backend contract (lib/server_handlers.ml session_messages,
// original caliber): order=desc returns the newest page first;
// cursor.next anchors at the page's last (oldest) message and
// following it returns the next older page. Both cursors are
// always present as strings on a non-empty page and null only
// on an empty page -- cursor presence therefore does NOT mean
// more history exists. A page shorter than the requested limit
// is provably the oldest page; a full page may or may not have
// older messages behind it (the next fetch settles it: an empty
// or short page ends pagination). limit defaults to 50 on the
// backend, so continuation requests must repeat the page size
// or pages silently shrink.
import { asArray } from "./api.js";

export const HISTORY_PAGE_SIZE = 200;

export function historyPath(sessionId, cursor) {
  const base = "/api/session/" + encodeURIComponent(sessionId) + "/message";
  return cursor
    ? base + "?cursor=" + encodeURIComponent(cursor) + "&limit=" + HISTORY_PAGE_SIZE
    : base + "?order=desc&limit=" + HISTORY_PAGE_SIZE;
}

// Parse one history response into display order (oldest first)
// plus the continuation cursor and whether older history may
// exist. prevCursor is the cursor this page was fetched with
// (null for the first page): a backend that hands back the same
// cursor would loop forever, so treat it as end of history.
export function parseHistoryPage(data, prevCursor = null) {
  const items = [...asArray(data, ["messages"])].reverse();
  const raw = data && typeof data === "object" && !Array.isArray(data) ? data : null;
  const cursorObj = (raw && raw.cursor) ||
    (raw && raw.data && typeof raw.data === "object" && !Array.isArray(raw.data) ? raw.data.cursor : null);
  const next = cursorObj && typeof cursorObj === "object" ? cursorObj.next : cursorObj;
  const cursor = typeof next === "string" && next !== "" ? next : null;
  const hasOlder = !!cursor && cursor !== prevCursor &&
    items.length >= HISTORY_PAGE_SIZE;
  return { items, cursor: hasOlder ? cursor : null, hasOlder };
}

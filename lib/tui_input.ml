(* TUI prompt input editing mirroring opencode's prompt textarea.
   Evidence (original source read as plain text only):
   - packages/tui/src/component/prompt/index.tsx: shell mode entry/exit,
     history previous/next cursor rules, submit/exit words, paste folding
     ([Pasted ~N lines] at >= 3 lines or > 150 chars), clear-prompt draft
     retention (>= 20 trimmed chars), external editor flow.
   - packages/tui/src/component/prompt/autocomplete.tsx: @ reference and
     / command completion, option ordering, select/complete/hide keys,
     empty messages.
   - packages/tui/src/prompt/history.tsx: MAX_HISTORY_ENTRIES = 50,
     consecutive-duplicate suppression, draft save/restore on move.
   - packages/tui/src/prompt/display.ts: mention/slash trigger rules.
   - packages/tui/src/prompt/content.ts: normalizePromptContent.
   - packages/tui/src/editor.ts: $VISUAL/$EDITOR, temp .md file, error
     wording.
   - packages/tui/src/config/keybind.ts: input and prompt bindings bindings.
   Pure state/step like Tui; terminal wiring is the caller's job. Cursor
   and ranges are byte offsets into the UTF-8 text; cursor movement
   and deletion are by grapheme cluster (the original measures editor
   cells/graphemes via OpenTUI), so combining marks, ZWJ emoji and
   flags move/delete as one unit. *)

type mode = Normal | Shell

type pasted = { text : string; label : string; start : int; stop : int }

type mention_kind = File | Agent | Skill | Reference

type mention = {
  kind : mention_kind;
  name : string;
  start : int;
  stop : int;
  text : string; (* "@name" as shown *)
  (* Server path for a reference mention (reference-completion.ts
     resolveReferenceFile): the alias display name resolves under
     the reference root, so the submitted file uri points there,
     not at a same-named path in the project. None for project
     files/agents/skills. *)
  path : string option;
}

(* Inline attachment chip (prompt/attachment.ts): [Image N]/[PDF N]
   virtual text in the composer, uri carried to submit files. *)
(* prompt/history.tsx PromptFile: uri/name/description/mention
   plus the TUI-only path (local file a paste was read from) and
   server (origin of the server whose machine a file: uri without
   a path or an @ mention names). label is mention.text; an empty
   label is a mentionless attachment (codec.ts projected prompt:
   mention may be absent, attachment.ts
   preserveMentionlessPromptAttachments keeps it). *)
type file_chip = {
  uri : string;
  name : string option;
  description : string option;
  path : string option;
  server : string option;
  label : string;
  start : int;
  stop : int;
}

type history_entry = {
  text : string;
  mode : mode;
  pasted : pasted list;
  mentions : mention list;
  files : file_chip list;
  (* The prompt-history/stash JSON this entry was read from, when
     it was. parsePromptInfo spreads the parsed object, so a
     history rewrite (load self-heal, trim) writes unknown
     top-level and nested fields back verbatim; the typed fields
     above alone dropped them. Entry_to_json returns this
     verbatim while the entry is unchanged and merges its
     unknown fields under the regenerated shape once edited. *)
  raw : Json.t option;
}

let max_history_entries = 50
let draft_retention_min_chars = 20

(* --- autocomplete types (autocomplete.tsx AutocompleteOption) --- *)

type option_kind = OFile | OAgent | OSkill | OReference | OCommand

type completion_option = {
  display : string;
  value : string; (* inserted name/path, without @ or / *)
  description : string option;
  kind : option_kind;
  is_directory : bool;
  aliases : string list;
  queueable : bool; (* server commands *)
  takes_arguments : bool; (* slash commands with arguments *)
  command_id : string option; (* keymap command id (plugin slash) *)
  plugin_owner : string option; (* owning TUI plugin (toggle gate) *)
  server_path : string option; (* reference root / nested entry *)
}

let completion_option ?description ?(is_directory = false) ?(aliases = [])
    ?(queueable = false) ?(takes_arguments = false) ?command_id
    ?plugin_owner ?server_path ~kind ~display value =
  {
    display;
    value;
    description;
    kind;
    is_directory;
    aliases;
    queueable;
    takes_arguments;
    command_id;
    plugin_owner;
    server_path;
  }

type autocomplete_mode = Reference | Command | Directory

type autocomplete = {
  mode : autocomplete_mode;
  index : int; (* byte offset of the @ or / trigger *)
  query : string;
  options : completion_option list;
  selected : int;
  failed : bool; (* directory search failed (file.list error) *)
  (* autocomplete.tsx confirming: destructive id (a recent
     directory's absolute path) armed by the first ctrl+d *)
  confirming : string option;
}

type candidates = {
  files : completion_option list; (* already fuzzy-ranked by file search *)
  agents : completion_option list;
  skills : completion_option list;
  references : completion_option list;
  commands : completion_option list;
  (* location directory for /cd argument completion
     (directory-completion.ts); "" = process cwd *)
  directory_root : string;
  (* prompt/directory-recents.ts list(projectID): absolute
     directories, most recently used first; shown as the
     supplemental /cd options while the query is empty *)
  directory_recents : string list;
  (* prompt/frecency.tsx store: (absolute path, frequency,
     lastOpen ms), loaded and bumped on a pick like the original.
     It never moves the ranking: the fuzzysort scoreFn scales by
     1 + frecency only for an option carrying a path, and no
     non-file option does (a reference alias's path lives on the
     part insertPart records, not on the option); file options
     are pre-ranked and untouched (par462). *)
  frecency : (string * float * float) list;
}

let no_candidates =
  {
    files = [];
    agents = [];
    skills = [];
    references = [];
    commands = [];
    directory_root = "";
    directory_recents = [];
    frecency = [];
  }

(* Undo/redo snapshot: OpenTUI restores the deleted chip's extmark
   with its data (prompt/index.tsx syncExtmarksWithPromptParts), so
   a snapshot carries pasted/mention chips, not just text+cursor. *)
type snapshot = {
  snap_text : string;
  snap_cursor : int;
  snap_pasted : pasted list;
  snap_mentions : mention list;
  snap_files : file_chip list;
}

type state = {
  text : string;
  cursor : int;
  anchor : int option; (* selection anchor; cursor is the moving end *)
  mode : mode;
  width : int; (* textarea inner width, for visual-line movement *)
  paste_full : bool; (* config prompt.paste = "full" *)
  pasted : pasted list;
  mentions : mention list;
  files : file_chip list;
  history : history_entry list; (* chronological *)
  history_index : int; (* 0 = draft, negative = into history *)
  draft : history_entry option;
  undo : snapshot list;
  redo : snapshot list;
  autocomplete : autocomplete option;
  dismissed : string option; (* value at which autocomplete was dismissed *)
  goal_col : int option; (* remembered column for up/down *)
  (* draft-stash.ts restored: prompts an undo/revert appended,
     oldest first, as (text, byte offset append_entry put it at),
     so redo takes back exactly those segments *)
  restored : (string * int) list;
  (* /cxu-tips (user 2026-12-26, T3 Code prompt prediction):
     ghost-text prompt suggestion from history + common phrases,
     Tab accepts. Off unless cli.json "tips": true (cxu plugin
     writes it; core syncs the flag, first frame never waits). *)
  tips : bool;
  hint_state : string list; (* slash ghost context: goal:paused etc *)
}

let create ?(width = 80) ?(paste_full = false) ?(history = []) () =
  {
    text = "";
    cursor = 0;
    anchor = None;
    mode = Normal;
    width = max 1 width;
    paste_full;
    pasted = [];
    mentions = [];
    files = [];
    history;
    history_index = 0;
    draft = None;
    undo = [];
    redo = [];
    autocomplete = None;
    dismissed = None;
    goal_col = None;
    restored = [];
    tips = false;
    hint_state = [];
  }

let of_text ?width ?paste_full ?history text =
  let s = create ?width ?paste_full ?history () in
  { s with text; cursor = String.length text }

(* A fresh composer in place of [state] (ref.set/reset, stash
   restore, fork/undo restore): the prompt history provider and
   the prompt.paste config live outside the composer in the
   original, so replacing the draft keeps both. *)
let fresh state =
  {
    (create ~width:state.width ~paste_full:state.paste_full
       ~history:state.history ())
    with
    tips = state.tips;
    hint_state = state.hint_state;
  }

(* --- UTF-8 helpers --- *)

let cp_len s i =
  let c = Char.code s.[i] in
  if c < 0x80 then 1 else if c < 0xE0 then 2 else if c < 0xF0 then 3 else 4

let cp_at s i =
  let c = Char.code s.[i] in
  if c < 0x80 then c
  else if c < 0xE0 then ((c land 0x1F) lsl 6) lor (Char.code s.[i + 1] land 0x3F)
  else if c < 0xF0 then
    ((c land 0x0F) lsl 12)
    lor ((Char.code s.[i + 1] land 0x3F) lsl 6)
    lor (Char.code s.[i + 2] land 0x3F)
  else
    ((c land 0x07) lsl 18)
    lor ((Char.code s.[i + 1] land 0x3F) lsl 12)
    lor ((Char.code s.[i + 2] land 0x3F) lsl 6)
    lor (Char.code s.[i + 3] land 0x3F)

let next_cp s i = min (String.length s) (i + cp_len s i)

let prev_cp s i =
  let rec go j = if j <= 0 || Char.code s.[j] land 0xC0 <> 0x80 then j else go (j - 1) in
  go (i - 1)

(* Grapheme-cluster boundaries for cursor movement/deletion.
   Code-point steps landed inside combining sequences, ZWJ emoji
   and regional-indicator flags, so left/backspace split clusters
   (the 2.6.1 non-ASCII input crash class). *)
let prev_grapheme s i =
  let i = max 0 (min i (String.length s)) in
  if i = 0 then 0
  else
    let prefix = String.sub s 0 i in
    match List.rev (Tui_util.graphemes prefix) with
    | [] -> 0
    | last :: _ -> i - String.length last

let next_grapheme s i =
  let i = max 0 (min i (String.length s)) in
  if i >= String.length s then String.length s
  else
    match Tui_util.graphemes (String.sub s i (String.length s - i)) with
    | [] -> String.length s
    | first :: _ -> i + String.length first

let cp_count s =
  let rec go i acc = if i >= String.length s then acc else go (next_cp s i) (acc + 1) in
  go 0 0

(* JS String.length: UTF-16 code units. The original's paste-fold
   (> 150) and draft-retention (>= 20) thresholds measure this,
   so an astral character counts 2, not 1 code point. *)
let utf16_length s =
  let rec go i acc =
    if i >= String.length s then acc
    else go (next_cp s i) (acc + if cp_at s i >= 0x10000 then 2 else 1)
  in
  go 0 0

(* JS /\s/ and String.trim (prompt/display.ts triggers,
   submitInner trim, description collapse): NBSP, U+3000 and
   U+FEFF count; U+0085 (NEL, Rust White_Space) does not. *)
let is_whitespace_cp cp =
  (cp >= 0x09 && cp <= 0x0D)
  || cp = 0x20 || cp = 0xA0 || cp = 0x1680
  || (cp >= 0x2000 && cp <= 0x200A)
  || cp = 0x2028 || cp = 0x2029 || cp = 0x202F || cp = 0x205F
  || cp = 0x3000 || cp = 0xFEFF

let trim_unicode s =
  let n = String.length s in
  let rec first i =
    if i < n && is_whitespace_cp (cp_at s i) then first (next_cp s i) else i
  in
  let rec last i =
    if i > 0 then
      let j = prev_cp s i in
      if is_whitespace_cp (cp_at s j) then last j else i
    else i
  in
  let a = first 0 in
  let b = max a (last n) in
  String.sub s a (b - a)

let trim_end_unicode s =
  let rec last i =
    if i > 0 then
      let j = prev_cp s i in
      if is_whitespace_cp (cp_at s j) then last j else i
    else i
  in
  String.sub s 0 (last (String.length s))

(* split_whitespace().join(" "): description rows collapse every
   Unicode whitespace run, edges dropped. *)
let collapse_whitespace s =
  let buf = Buffer.create (String.length s) in
  let pending = ref false in
  let rec go i =
    if i < String.length s then
      let j = next_cp s i in
      if is_whitespace_cp (cp_at s i) then begin
        if Buffer.length buf > 0 then pending := true;
        go j
      end
      else begin
        if !pending then Buffer.add_char buf ' ';
        pending := false;
        Buffer.add_substring buf s i (j - i);
        go j
      end
  in
  go 0;
  Buffer.contents buf

(* JS String.prototype.toLowerCase is full Unicode
   (directory-completion.ts directoryAutocompleteMatches,
   reference-completion.ts listReferenceEntries): Armenian,
   Cherokee, Georgian, Greek Extended, Deseret and every other
   cased script lower too, not just the Latin/Greek/Cyrillic
   ranges directory names usually meet. Fuzzy.lowercase_string
   already carries the full table (U+0130 multi-codepoint and
   the Final_Sigma condition included), so delegate. *)
let lowercase_unicode s = Fuzzy.lowercase_string s

(* Display width of a byte range, measured as the renderer does
   (Tui_util grapheme widths): combining marks and ZWJ sequences
   count once, so up/down goal columns agree with the painted
   cursor. *)
let text_width_range s a b =
  Tui_util.string_width (String.sub s a (b - a))

let is_space_cp cp = cp = 0x20 || cp = 0x09 || cp = 0x0A || cp = 0x0D

let is_word_cp cp =
  (cp >= 0x30 && cp <= 0x39)
  || (cp >= 0x41 && cp <= 0x5A)
  || (cp >= 0x61 && cp <= 0x7A)
  || cp = 0x5F || cp >= 0x80

(* --- line geometry --- *)

let line_start s i =
  let rec go j = if j <= 0 || s.[j - 1] = '\n' then j else go (j - 1) in
  go i

let line_end s i =
  let rec go j = if j >= String.length s || s.[j] = '\n' then j else go (j + 1) in
  go i

(* Visual rows: the same soft wrap the renderer uses
   (Tui_util.wrap_rows: word wrap, hard-break long words), so
   up/down movement, rendering and cursor position agree. *)
let visual_rows state = Tui_util.wrap_rows state.width state.text

let visual_row_index state cursor =
  let row, _ = Tui_util.wrap_cursor state.width state.text cursor in
  row

let visual_row state cursor =
  let rows = visual_rows state in
  let index = visual_row_index state cursor in
  match List.nth_opt rows index with
  | Some row -> row
  | None -> (String.length state.text, String.length state.text)

let visual_col state cursor =
  let _, col = Tui_util.wrap_cursor state.width state.text cursor in
  col

let offset_at_visual_col state row_start row_end col =
  let s = state.text in
  let rec go i acc =
    if i >= row_end || acc >= col then i
    else
      let j = min row_end (next_grapheme s i) in
      let w = text_width_range s i j in
      if acc + w > col then i else go j (acc + w)
  in
  go row_start 0

(* --- range bookkeeping for pasted/mention chips --- *)

(* An edit replacing [a,b) with [len] bytes: chips fully before stay, chips
   after shift, overlapping chips are dropped (their extmark text changed). *)
let adjust_range a b len (start, stop) =
  if stop <= a then Some (start, stop)
  else if start >= b then
    let shift = len - (b - a) in
    Some (start + shift, stop + shift)
  else None

(* syncExtmarksWithPromptParts (onContentChange) rebuilds the
   agents/skills/pasted lists from extmarks alone, and
   restoreExtmarksFromPrompt only marks a part whose mention
   text is non-empty -- so a mentionless (or empty-text)
   agent/skill and an empty-label pasted part, restored from
   history/the stash/a projected prompt, survive a submit made
   without editing but drop on the first content edit, wherever
   it lands. Files are the exception:
   preserveMentionlessPromptAttachments keeps a mentionless
   attachment in place through any edit. *)
let sync_keeps_mention (m : mention) =
  not (m.text = "" && (m.kind = Agent || m.kind = Skill))

let adjust_chips state a b len =
  let pasted =
    List.filter_map
      (fun (p : pasted) ->
        if p.label = "" then None
        else
          match adjust_range a b len (p.start, p.stop) with
          | Some (start, stop) -> Some { p with start; stop }
          | None -> None)
      state.pasted
  in
  let mentions =
    List.filter_map
      (fun (m : mention) ->
        if not (sync_keeps_mention m) then None
        else if m.text = "" then Some m
        else
          match adjust_range a b len (m.start, m.stop) with
          | Some (start, stop) -> Some { m with start; stop }
          | None -> None)
      state.mentions
  in
  let files =
    List.filter_map
      (fun (f : file_chip) ->
        if f.label = "" then Some f
        else
          match adjust_range a b len (f.start, f.stop) with
          | Some (start, stop) -> Some { f with start; stop }
          | None -> None)
      state.files
  in
  (pasted, mentions, files)

(* --- core edit --- *)

let selection_range state =
  match state.anchor with
  | None -> None
  | Some anchor ->
      if anchor = state.cursor then None
      else Some (min anchor state.cursor, max anchor state.cursor)

let selected_text state =
  match selection_range state with
  | None -> ""
  | Some (a, b) -> String.sub state.text a (b - a)

(* prompt/part.ts expandTrackedPastedText: ranges expand right
   to left (descending start, stable for equal starts) over the
   result, but each slice index is promptOffsetIndex(text,
   offset) -- the last grapheme boundary at most the offset in
   the ORIGINAL text, so a stale range a history entry carried
   past the text clamps to its end (the part appends), a
   negative one to 0, an inverted one duplicates the span
   between its ends, and an offset inside a grapheme snaps to
   the boundary before it.  JS slice then clamps an index past
   the (possibly shrunk) result to its length. *)
let expand_tracked text ranges =
  let boundaries =
    let _, acc =
      List.fold_left
        (fun (at, acc) grapheme ->
          let next = at + String.length grapheme in
          (next, next :: acc))
        (0, [ 0 ]) (Tui_util.graphemes text)
    in
    List.rev acc
  in
  let offset_index offset =
    List.fold_left
      (fun best boundary -> if boundary <= offset then boundary else best)
      0 boundaries
  in
  ranges
  |> List.stable_sort (fun (a, _, _) (b, _, _) -> compare b a)
  |> List.fold_left
       (fun result (start, stop, part) ->
         let a = offset_index start and b = offset_index stop in
         let len = String.length result in
         String.sub result 0 (min a len)
         ^ part
         ^ String.sub result (min b len) (len - min b len))
       text

(* component/prompt/index.tsx getClipboardText: a selection inside
   the composer expands only the pasted chips fully inside its
   range, at their tracked offsets (prompt/part.ts
   expandTrackedPastedText) -- a label typed by hand, or a chip
   the selection only partly covers, copies as written. The
   placeholder search is only for a selection spanning other
   renderables, whose text is not the textarea's own. *)
let selected_text_expanded state =
  match selection_range state with
  | None -> ""
  | Some (a, b) ->
      let parts =
        List.filter_map
          (fun (p : pasted) ->
            if p.start >= a && p.stop <= b then
              Some (p.start - a, p.stop - a, p.text)
            else None)
          state.pasted
      in
      expand_tracked (String.sub state.text a (b - a)) parts

let snapshot_of state =
  {
    snap_text = state.text;
    snap_cursor = state.cursor;
    snap_pasted = state.pasted;
    snap_mentions = state.mentions;
    snap_files = state.files;
  }

let replace state a b insert =
  if a = b && insert = "" then state
  else
  let text =
    String.sub state.text 0 a ^ insert
    ^ String.sub state.text b (String.length state.text - b)
  in
  let pasted, mentions, files = adjust_chips state a b (String.length insert) in
  {
    state with
    text;
    cursor = a + String.length insert;
    anchor = None;
    pasted;
    mentions;
    files;
    undo = snapshot_of state :: state.undo;
    redo = [];
    goal_col = None;
  }

let insert_text state insert =
  match selection_range state with
  | Some (a, b) -> replace state a b insert
  | None -> replace state state.cursor state.cursor insert

let delete_range state a b = if a = b then state else replace state a b ""

(* --- word movement (input.word.forward/backward) --- *)

let word_forward s i =
  let n = String.length s in
  let rec skip_space j =
    if j < n && is_space_cp (cp_at s j) then skip_space (next_cp s j) else j
  in
  let rec skip_word j =
    if j < n && is_word_cp (cp_at s j) then skip_word (next_cp s j) else j
  in
  let rec skip_punct j =
    if j < n && (not (is_space_cp (cp_at s j))) && not (is_word_cp (cp_at s j))
    then skip_punct (next_cp s j)
    else j
  in
  let j = skip_space i in
  if j >= n then n else if is_word_cp (cp_at s j) then skip_word j else skip_punct j

let word_backward s i =
  let rec skip_space j =
    if j > 0 && is_space_cp (cp_at s (prev_cp s j)) then skip_space (prev_cp s j)
    else j
  in
  let rec skip_word j =
    if j > 0 && is_word_cp (cp_at s (prev_cp s j)) then skip_word (prev_cp s j)
    else j
  in
  let rec skip_punct j =
    if
      j > 0
      && (let cp = cp_at s (prev_cp s j) in
          (not (is_space_cp cp)) && not (is_word_cp cp))
    then skip_punct (prev_cp s j)
    else j
  in
  let j = skip_space i in
  if j <= 0 then 0
  else if is_word_cp (cp_at s (prev_cp s j)) then skip_word j
  else skip_punct j

(* --- history (prompt/history.tsx) --- *)

let append_history state (entry : history_entry) =
  let duplicate =
    match List.rev state.history with
    | last :: _ ->
        (* isDuplicateEntry: JSON.stringify of the whole entry *)
        last.text = entry.text && last.mode = entry.mode
        && last.pasted = entry.pasted && last.mentions = entry.mentions
        && last.files = entry.files
    | [] -> false
  in
  if duplicate then { state with history_index = 0; draft = None }
  else
    let history = state.history @ [ entry ] in
    let history =
      let excess = List.length history - max_history_entries in
      if excess > 0 then List.filteri (fun i _ -> i >= excess) history else history
    in
    { state with history; history_index = 0; draft = None }

(* usePromptHistory.move: index 0 is the live draft, -1 the newest entry.
   Moving while the shown entry was edited is refused. Only [next]
   is bounds-checked: a stale index past the oldest entry (the
   history shrank under it) reads entries.at(index) as undefined,
   so a non-empty prompt is refused but an empty one steps back
   into range instead of sticking forever. *)
let history_move state direction =
  let next = state.history_index + direction in
  if next < -List.length state.history || next > 0 then None
  else if
    state.history_index < 0
    && state.text <> ""
    && (let at = List.length state.history + state.history_index in
        match if at < 0 then None else List.nth_opt state.history at with
        | Some entry -> entry.text
        | None -> "")
       <> state.text
  then None
  else
    let draft =
      if state.history_index = 0 then
        Some
          {
            text = state.text;
            mode = state.mode;
            pasted = state.pasted;
            mentions = state.mentions;
            files = state.files;
            raw = None;
          }
      else state.draft
    in
    if next <> 0 then
      let entry =
        List.nth state.history (List.length state.history + next)
      in
      Some (entry, { state with history_index = next; draft })
    else
      match draft with
      | Some entry -> Some (entry, { state with history_index = 0; draft = None })
      | None -> None

let apply_history_entry state (entry : history_entry) cursor_at_end =
  {
    state with
    text = entry.text;
    mode = entry.mode;
    pasted = entry.pasted;
    mentions = entry.mentions;
    files = entry.files;
    cursor = (if cursor_at_end then String.length entry.text else 0);
    anchor = None;
    autocomplete = None;
    goal_col = None;
    (* history recall is input.setText(item.text): the textarea
       undo/redo stacks do not survive it *)
    undo = [];
    redo = [];
  }

(* prompt/history.tsx appendPrompt + draft-stash.ts
   appendToSessionPrompt: a restored prompt (undo/revert) is
   appended after anything already typed, separated by a blank
   line, in normal mode; its chips shift by the separator offset
   and the draft's own chips stay. Cursor lands at the end
   (composer.set gotoBufferEnd). The append is recorded for redo
   unless [redoable] is false (a fork's restored prompt, a queued
   undo: no revert is staged for redo to take back). *)
let append_entry ?(redoable = true) state (entry : history_entry) =
  let offset =
    if state.text = "" then 0 else String.length state.text + 2
  in
  (* appendPrompt shifts every mention that is present, empty
     text included; only an absent mention stays. Absent is the
     empty text at (0, 0) here (entry_of_json's mentionless
     shape), so an empty-text range elsewhere is a present
     mention and shifts like any other. *)
  let shift_mention (m : mention) =
    if m.text = "" && m.start = 0 && m.stop = 0 then m
    else { m with start = m.start + offset; stop = m.stop + offset }
  in
  let shift_file (f : file_chip) =
    if f.label = "" && f.start = 0 && f.stop = 0 then f
    else { f with start = f.start + offset; stop = f.stop + offset }
  in
  let text =
    if state.text = "" then entry.text
    else state.text ^ "\n\n" ^ entry.text
  in
  {
    state with
    text;
    cursor = String.length text;
    anchor = None;
    mode = Normal;
    pasted =
      state.pasted
      @ List.map
          (fun (p : pasted) ->
            { p with start = p.start + offset; stop = p.stop + offset })
          entry.pasted;
    mentions = state.mentions @ List.map shift_mention entry.mentions;
    files = state.files @ List.map shift_file entry.files;
    autocomplete = None;
    history_index = 0;
    draft = None;
    goal_col = None;
    (* appendToSessionPrompt is composer.set: input.setText,
       so the textarea undo/redo stacks do not survive it *)
    undo = [];
    redo = [];
    restored =
      (if redoable && entry.text <> "" then
         state.restored @ [ (entry.text, offset) ]
       else state.restored);
  }

(* prompt/history.tsx removePrompt (draft-stash.ts
   clearRestoredSessionPrompt on redo): take back the restored
   segment only where append_entry recorded putting it, leaving
   anything typed after it; an edited or moved segment, and an
   identical segment typed by hand elsewhere, stay. The blank
   separator before it goes only while it is still there. Chips
   inside the removed range go with it; later chips shift left
   by the removed span. A removal is a composer.set: cursor at
   the end, history navigation reset. *)
let remove_restored_at state text at =
  let n = String.length state.text and m = String.length text in
  if
    text = "" || at < 0 || at + m > n
    || String.sub state.text at m <> text
  then state
  else
    let stop = at + m in
    let separator =
      at >= 2 && String.sub state.text (at - 2) 2 = "\n\n"
    in
    let start = if separator then at - 2 else at in
    let prefix = String.sub state.text 0 start in
    let suffix = String.sub state.text stop (n - stop) in
    let joiner =
      if
        prefix <> "" && suffix <> ""
        && not (String.ends_with ~suffix:"\n" prefix)
        && not (String.starts_with ~prefix:"\n" suffix)
      then "\n\n"
      else ""
    in
    let next_text = prefix ^ joiner ^ suffix in
    (* removePrompt's move, not a plain delta shift: each offset
       goes through promptOffsetIndex (the last grapheme boundary
       at most the offset, so a stale offset past the text clamps
       to its end and a negative one to 0), then the result is
       measured over text.slice(0, start + joiner + oldIndex -
       end) -- a negative slice end counts back from the new
       text's end.  An empty range sitting exactly at [start]
       (the separator's first byte) escapes the overlap drop and
       lands there, never at a negative offset; a range after
       the segment on a grapheme boundary shifts by the delta
       exactly as before. *)
    let boundaries =
      let _, acc =
        List.fold_left
          (fun (at, acc) grapheme ->
            let next = at + String.length grapheme in
            (next, next :: acc))
          (0, [ 0 ]) (Tui_util.graphemes state.text)
      in
      List.rev acc
    in
    let move offset =
      let old_index =
        List.fold_left
          (fun best boundary ->
            if boundary <= offset then boundary else best)
          0 boundaries
      in
      let index = start + String.length joiner + (old_index - stop) in
      let len = String.length next_text in
      if index >= 0 then min index len else max (len + index) 0
    in
    let shift_range range_start range_stop =
      if range_start < stop && range_stop > start then None
      else if range_start < start then Some (range_start, range_stop)
      else Some (move range_start, move range_stop)
    in
    {
      state with
      text = next_text;
      cursor = String.length next_text;
      anchor = None;
      pasted =
        List.filter_map
          (fun (p : pasted) ->
            Option.map
              (fun (start, stop) -> { p with start; stop })
              (shift_range p.start p.stop))
          state.pasted;
      (* removePrompt likewise: a part with no mention stays, a
         present empty-text mention overlapping the segment drops
         with it and a later one shifts; absent is empty text at
         (0, 0), as in append_entry *)
      mentions =
        List.filter_map
          (fun (mention : mention) ->
            if mention.text = "" && mention.start = 0 && mention.stop = 0
            then Some mention
            else
              Option.map
                (fun (start, stop) -> { mention with start; stop })
                (shift_range mention.start mention.stop))
          state.mentions;
      files =
        List.filter_map
          (fun (f : file_chip) ->
            if f.label = "" && f.start = 0 && f.stop = 0 then Some f
            else
              Option.map
                (fun (start, stop) -> { f with start; stop })
                (shift_range f.start f.stop))
          state.files;
      autocomplete = None;
      history_index = 0;
      draft = None;
      goal_col = None;
      (* clearRestoredSessionPrompt is composer.set too:
         input.setText clears the undo/redo stacks *)
      undo = [];
      redo = [];
    }

(* Take back the newest recorded segment with [entry]'s text;
   with no record (never appended here, or already forgotten)
   nothing leaves, as clearRestoredSessionPrompt with no entries. *)
let remove_restored state (entry : history_entry) =
  let rec take acc = function
    | [] -> None
    | (text, at) :: rest when text = entry.text ->
        Some (at, List.rev (List.rev acc @ rest))
    | item :: rest -> take (item :: acc) rest
  in
  match take [] (List.rev state.restored) with
  | None -> state
  | Some (at, restored) ->
      remove_restored_at { state with restored } entry.text at

(* clearRestoredSessionPrompt: every recorded segment leaves,
   newest first, and the record is dropped either way. *)
let clear_restored state =
  let state =
    List.fold_left
      (fun state (text, at) -> remove_restored_at state text at)
      state (List.rev state.restored)
  in
  { state with restored = [] }

(* Record a restored segment appended outside append_entry (the
   text-only revert settle), at the offset it was put. *)
let record_restored state text at =
  if text = "" then state
  else { state with restored = state.restored @ [ (text, at) ] }

(* Chips are virtual extmarks (restoreExtmarksFromPrompt marks
   every part whose mention text is non-empty; pasteAttachment /
   pasteText / insertPart create the same marks). A mentionless
   or empty-text part has no mark and steps as plain text. *)
let chip_ranges state =
  List.filter_map
    (fun (p : pasted) ->
      if p.label <> "" && p.start < p.stop then Some (p.start, p.stop)
      else None)
    state.pasted
  @ List.filter_map
      (fun (m : mention) ->
        if m.text <> "" && m.start < m.stop then Some (m.start, m.stop)
        else None)
      state.mentions
  @ List.filter_map
      (fun (f : file_chip) ->
        if f.label <> "" && f.start < f.stop then Some (f.start, f.stop)
        else None)
      state.files

(* A vertical move whose target lands strictly inside a virtual
   extmark leaves the cursor outside it: up (and the wheel step
   up) to the label's start -- extmark-wheel, and
   extmark-wrapped-up, where up from the end of a mention
   wrapped over three rows moves before the mention -- down to
   its end, the forward edge. Landing exactly on an edge stays.
   The remembered goal column is the caller's to keep. *)
let snap_vertical state direction target =
  match
    List.filter
      (fun (start, stop) -> start < target && target < stop)
      (chip_ranges state)
  with
  | [] -> target
  | ranges ->
      if direction < 0 then
        List.fold_left (fun acc (start, _) -> min acc start) target ranges
      else List.fold_left (fun acc (_, stop) -> max acc stop) target ranges

(* The mouse ending inside a virtual extmark likewise leaves the
   cursor outside it (cli-rs parity extmark-mouse, deviation
   OT2064: TS moves the cursor already on the press): a click to
   the label's nearer edge, a drag to the side it came from, a
   double-click selecting the whole label with the cursor at its
   end. Landing exactly on an edge stays. A pasted label's press
   expands it instead (prompt/index.tsx onMouseDown), but a drag
   ending inside one snaps like any other mark. *)
let mouse_snap_nearer state offset =
  match
    List.filter
      (fun (start, stop) -> start < offset && offset < stop)
      (chip_ranges state)
  with
  | [] -> offset
  | ranges ->
      let start =
        List.fold_left (fun acc (start, _) -> min acc start) offset ranges
      in
      let stop =
        List.fold_left (fun acc (_, stop) -> max acc stop) offset ranges
      in
      if offset - start <= stop - offset then start else stop

let mouse_snap_from state ~from offset =
  match
    List.filter
      (fun (start, stop) -> start < offset && offset < stop)
      (chip_ranges state)
  with
  | [] -> offset
  | ranges ->
      let start =
        List.fold_left (fun acc (start, _) -> min acc start) offset ranges
      in
      let stop =
        List.fold_left (fun acc (_, stop) -> max acc stop) offset ranges
      in
      if from <= start then start
      else if from >= stop then stop
      else mouse_snap_nearer state offset

(* The mark a double-click at [offset] selects whole: the press
   cell sits on the label, its first cell included. *)
let chip_span_at state offset =
  match
    List.filter
      (fun (start, stop) -> start <= offset && offset < stop)
      (chip_ranges state)
  with
  | [] -> None
  | ranges ->
      Some
        ( List.fold_left (fun acc (start, _) -> min acc start) offset ranges,
          List.fold_left (fun acc (_, stop) -> max acc stop) offset ranges )

(* prompt.history.previous: up first moves within the textarea; only at
   offset 0 does it recall history. On the first visual row but not offset
   0, up jumps to offset 0. *)
(* input.move.up alone (prompt.history.previous unbound): cursor
   movement only, no history recall at offset 0. *)
let move_up_cursor state =
  if state.cursor = 0 then state
  else
    let index = visual_row_index state state.cursor in
    if index = 0 then { state with cursor = 0; anchor = None }
    else
      let col =
        Option.value state.goal_col
          ~default:(visual_col state state.cursor)
      in
      let rs, re = List.nth (visual_rows state) (index - 1) in
      {
        state with
        cursor = snap_vertical state (-1) (offset_at_visual_col state rs re col);
        anchor = None;
        goal_col = Some col;
      }

let history_previous state =
  if state.cursor <> 0 then move_up_cursor state
  else
    match history_move state (-1) with
    | None -> state
    | Some (entry, state) -> apply_history_entry state entry false

let move_down_cursor state =
  let len = String.length state.text in
  if state.cursor = len then state
  else
    let rows = visual_rows state in
    let index = visual_row_index state state.cursor in
    if index >= List.length rows - 1 then
      { state with cursor = len; anchor = None }
    else
      let col =
        Option.value state.goal_col
          ~default:(visual_col state state.cursor)
      in
      let rs, re = List.nth rows (index + 1) in
      {
        state with
        cursor = snap_vertical state 1 (offset_at_visual_col state rs re col);
        anchor = None;
        goal_col = Some col;
      }

let history_next state =
  let len = String.length state.text in
  if state.cursor <> len then move_down_cursor state
  else
    match history_move state 1 with
    | None -> state
    | Some (entry, state) -> apply_history_entry state entry true

(* --- paste (prompt/index.tsx pasteInputText) --- *)

let strip_ansi s =
  let buf = Buffer.create (String.length s) in
  let n = String.length s in
  (* C1 introducers (U+0090/98/9B/9D/9E/9F) start the same
     sequences as their ESC forms; paste.rs strips those too. *)
  let c1 i =
    if i + 1 < n && Char.code s.[i] = 0xC2 then
      match Char.code s.[i + 1] with
      | 0x90 | 0x98 | 0x9B | 0x9D | 0x9E | 0x9F as cp -> Some cp
      | _ -> None
    else None
  in
  let is_st j =
    (s.[j] = '\027' && j + 1 < n && s.[j + 1] = '\\')
    || (j + 1 < n && Char.code s.[j] = 0xC2 && Char.code s.[j + 1] = 0x9C)
  in
  let rec go i =
    if i < n then
      if s.[i] = '\027' && i + 1 < n && s.[i + 1] = '[' || c1 i = Some 0x9B
      then begin
        let rec skip j =
          if j < n && not (s.[j] >= '@' && s.[j] <= '~') then skip (j + 1)
          else j + 1
        in
        go (skip (i + 2))
      end
      else if
        (s.[i] = '\027' && i + 1 < n
         && (s.[i + 1] = 'P' || s.[i + 1] = 'X' || s.[i + 1] = '^'
             || s.[i + 1] = '_'))
        || (match c1 i with Some (0x90 | 0x98 | 0x9E | 0x9F) -> true | _ -> false)
      then begin
        (* DCS/SOS/PM/APC string sequences end at ST *)
        let rec skip j =
          if j >= n then n
          else if is_st j then j + 2
          else skip (j + 1)
        in
        go (skip (i + 2))
      end
      else if
        (s.[i] = '\027' && i + 1 < n && s.[i + 1] = ']') || c1 i = Some 0x9D
      then begin
        let rec skip j =
          if j >= n then n
          else if s.[j] = '\007' then j + 1
          else if is_st j then j + 2
          else skip (j + 1)
        in
        go (skip (i + 2))
      end
      else if s.[i] = '\027' then begin
        (* nF/Fs escape sequences (e.g. ESC ( B charset, ESC =):
           intermediates 0x20-0x2F then a final 0x30-0x7E *)
        let rec skip j =
          if j < n && s.[j] >= ' ' && s.[j] <= '/' then skip (j + 1) else j
        in
        let j = skip (i + 1) in
        go (if j < n && s.[j] >= '0' && s.[j] <= '~' then j + 1 else j)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

let normalize_newlines s =
  let buf = Buffer.create (String.length s) in
  let n = String.length s in
  let rec go i =
    if i < n then
      if s.[i] = '\r' then begin
        Buffer.add_char buf '\n';
        go (if i + 1 < n && s.[i + 1] = '\n' then i + 2 else i + 1)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Buffer.contents buf

let count_lines s =
  let rec go i acc =
    if i >= String.length s then acc
    else go (i + 1) (if s.[i] = '\n' then acc + 1 else acc)
  in
  go 0 1

let paste state raw =
  let normalized = normalize_newlines (strip_ansi raw) in
  let content = trim_unicode normalized in
  let line_count = count_lines content in
  if (line_count >= 3 || utf16_length content > 150) && not state.paste_full then
    (* Pasting the same folded text again next to its chip expands it. *)
    let adjacent =
      List.find_opt
        (fun (p : pasted) ->
          (p.stop = state.cursor || p.stop + 1 = state.cursor)
          && p.text = content)
        state.pasted
    in
    match adjacent with
    | Some p ->
        (* expandPastedText: setSelection(start, end) then one
           insertText, so one undo restores the folded chip *)
        replace state p.start p.stop p.text
    | None ->
        let label = Printf.sprintf "[Pasted ~%d lines]" line_count in
        let start =
          match selection_range state with Some (a, _) -> a | None -> state.cursor
        in
        let state = insert_text state (label ^ " ") in
        {
          state with
          pasted =
            state.pasted
            @ [ { text = content; label; start; stop = start + String.length label } ];
        }
  else insert_text state normalized

(* pasteAttachment: insert [Image N] label + space, chip carries uri *)
let insert_file_chip ?description ?server state ~uri ~name ~path ~label =
  let start =
    match selection_range state with Some (a, _) -> a | None -> state.cursor
  in
  let state = insert_text state (label ^ " ") in
  {
    state with
    files =
      state.files
      @ [
          {
            uri;
            name;
            description;
            path;
            server;
            label;
            start;
            stop = start + String.length label;
          };
        ];
  }

(* pasteText for SVG: folded chip with [SVG: name] label *)
let insert_pasted_chip state ~text ~label =
  let start =
    match selection_range state with Some (a, _) -> a | None -> state.cursor
  in
  let state = insert_text state (label ^ " ") in
  {
    state with
    pasted =
      state.pasted @ [ { text; label; start; stop = start + String.length label } ];
  }

(* expandTrackedPastedText: submission/editor text with chips expanded. *)
let expanded_text state =
  expand_tracked state.text
    (List.map (fun (p : pasted) -> (p.start, p.stop, p.text)) state.pasted)

(* --- autocomplete triggers (prompt/display.ts) --- *)

(* parse.rs mention/slash triggers: the char before must be
   Unicode whitespace and the query holds none. *)
let has_whitespace s =
  let rec go i =
    i < String.length s
    && (is_whitespace_cp (cp_at s i) || go (next_cp s i))
  in
  go 0

let before_is_whitespace s index =
  index = 0 || is_whitespace_cp (cp_at s (prev_cp s index))

let mention_trigger text cursor =
  let before = String.sub text 0 cursor in
  let rec find i =
    if i < 0 then None
    else if before.[i] = '@' then Some i
    else find (i - 1)
  in
  match find (String.length before - 1) with
  | None -> None
  | Some index ->
      let query = String.sub before index (String.length before - index) in
      let before_ok = before_is_whitespace before index in
      let has_ws = has_whitespace query in
      if before_ok && not has_ws then Some index else None

let slash_trigger text cursor =
  let before = String.sub text 0 cursor in
  let rec find i =
    if i < 0 then None
    else if before.[i] <> '/' then find (i - 1)
    else
      let query = String.sub before i (String.length before - i) in
      let before_ok = before_is_whitespace before i in
      if not before_ok then find (i - 1)
      else
        let has_ws = has_whitespace query in
        let inner_slash =
          String.length query > 1
          && (let rec go j =
                j < String.length query && (query.[j] = '/' || go (j + 1))
              in
              go 1)
        in
        if has_ws || inner_slash then None else Some i
  in
  find (String.length before - 1)

(* prompt/parse.ts parseSlashHead(text, /\s/): the head must start
   at offset 0 (a leading space makes it an ordinary prompt), the
   separator is any JS whitespace, and arguments are verbatim
   after that one separator. "/" alone has an empty name. *)
let slash_head_js text =
  if text = "" || text.[0] <> '/' then None
  else
    let rec find i =
      if i >= String.length text then None
      else if is_whitespace_cp (cp_at text i) then Some (i, next_cp text i)
      else find (next_cp text i)
    in
    match find 1 with
    | None -> Some (String.sub text 1 (String.length text - 1), "")
    | Some (split, after) ->
        Some
          ( String.sub text 1 (split - 1),
            String.sub text after (String.length text - after) )

(* prompt/autocomplete.tsx: fuzzysort.go over value (trimEnd),
   description for slash commands only, and aliases joined with a
   space; threshold 0.5 for references, 0 for commands, limit 10;
   a prefix or alias match doubles the score. User-ordered
   deviation (2026-12-26): plugin command families (/cxu-...,
   /cxu-relay-...) outgrew the limit, so command prefix matches are
   never truncated -- all of them list first (the popup scrolls),
   and non-prefix fuzzy matches only fill the list up to the
   original 10. Reference filtering keeps the original limit.
   The scoreFn's
   1 + frecency factor reads obj.path, which no non-file option
   carries -- skills, reference aliases, agents and commands are
   built without one (the alias's name is the inserted part's
   path, counted by updateFrecency on a pick, not the option's),
   and file options with a path are appended pre-ranked, never
   fuzzied -- so frecency never reorders this list (par462;
   Rust autocomplete/mod.rs rank() likewise reads item.path,
   None for every ranked item). *)
let fuzzy_score query target = Fuzzy.single_score query target

let trim_end s = trim_end_unicode s

let starts_with prefix s =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let matched_alias query (opt : completion_option) =
  if starts_with ("/" ^ query) opt.display then None
  else
    match List.find_opt (fun alias -> alias = query) opt.aliases with
    | Some _ as found -> found
    | None -> List.find_opt (fun alias -> starts_with query alias) opt.aliases

let filter_options mode query options =
  if query = "" then options
  else begin
    let arr = Array.of_list options in
    let threshold = match mode with Reference -> 0.5 | Command | Directory -> 0.0 in
    let prefix = match mode with Reference -> "@" | Command | Directory -> "/" in
    (* autocomplete.tsx: search and target both strip a #line-range
       suffix; the target is value ?? display (non-file options carry
       no value, so "@agent" / "/command" with the prefix). *)
    let search = Tui_util.strip_file_line_range query in
    let target (opt : completion_option) =
      Tui_util.strip_file_line_range
        (trim_end
           (if starts_with prefix opt.display then opt.display else opt.value))
    in
    let is_prefix (opt : completion_option) =
      starts_with (prefix ^ query) (target opt)
      || matched_alias query opt <> None
    in
    (* command mode ranks every candidate so no prefix match can
       fall below the cut; reference/directory keep limit 10 *)
    let limit =
      match mode with
      | Command -> List.length options
      | Reference | Directory -> 10
    in
    Fuzzy.go ~threshold ~limit
      ~keys:(fun (opt : completion_option) ->
        [
          Some (target opt);
          (match mode with Command -> opt.description | Reference | Directory -> None);
          Some (String.concat " " opt.aliases);
        ])
      ~score_fn:(fun _scores combined index ->
        if is_prefix arr.(index) then combined *. 2.0 else combined)
      search options
    |> List.map (fun i -> arr.(i))
    |> (fun ranked ->
         match mode with
         | Reference | Directory -> ranked
         | Command ->
             (* prefix matches first, all of them; fuzzy matches
                fill only up to the original 10 rows total *)
             let prefix_matches, rest = List.partition is_prefix ranked in
             let fill = max 0 (10 - List.length prefix_matches) in
             prefix_matches
             @ List.filteri (fun i _ -> i < fill) rest)
    |> List.map (fun (opt : completion_option) ->
           match matched_alias query opt with
           | None -> opt
           | Some alias ->
               let shown = "/" ^ alias in
               {
                 opt with
                 display =
                   shown
                   ^ String.make
                       (max 0
                          (utf16_length opt.display - utf16_length shown))
                       ' ';
               })
  end

(* reference-completion.ts mentionSearchBase: strip a complete
   #start(-end)? suffix and a bare trailing # while typing. *)
let mention_search_base query =
  let base = Tui_util.strip_file_line_range query in
  if String.length base > 1 && String.ends_with ~suffix:"#" base then
    String.sub base 0 (String.length base - 1)
  else base

(* File options come from file.find (limit 20, already fuzzy
   ranked); candidates carry the walked index, so rank here.
   Reference-directory entries (kind OReference in files) only
   surface inside their alias, never in the project listing. *)
let rank_files query files =
  let project =
    List.filter (fun (o : completion_option) -> o.kind <> OReference) files
  in
  let base = mention_search_base query in
  if base = "" then List.filteri (fun i _ -> i < 20) project
  else begin
    let arr = Array.of_list project in
    Fuzzy.go ~limit:20
      ~keys:(fun (opt : completion_option) -> [ Some opt.value ])
      ~score_fn:(fun _scores combined _index -> combined)
      base project
    |> List.map (fun i -> arr.(i))
  end

let with_line_range query options =
  match (Tui_util.parse_file_line_range query).line_range with
  | None -> options
  | Some (start_line, end_line) ->
      (* autocomplete.tsx createFilePart filename: the JS double
         prints as String(startLine), exponent form included *)
      let suffix =
        "#"
        ^ Json.js_number_text start_line
        ^
        match end_line with
        | None -> "-"
        | Some e when e <> start_line -> "-" ^ Json.js_number_text e
        | Some _ -> ""
      in
      List.map
        (fun (opt : completion_option) ->
          if opt.is_directory then opt
          else
            {
              opt with
              value = opt.value ^ suffix;
              display = opt.display ^ suffix;
            })
        options

(* --- /cd argument completion (prompt/directory-completion.ts +
   autocomplete.tsx directory mode; component/prompt/index.tsx
   argumentAutocomplete maps only session.cd to "directory") --- *)

(* User-reported cd forms (2026-12-26): "//cd ococ" went to the
   model as an ordinary prompt and "/cd../ococ/" sat in an empty
   command popup eating Enter. Upstream parseSlashHead does the
   same (name "/cd" / "cd../ococ/" matches no command), but the
   user expects these to switch directory, so ococ normalizes
   them to "/cd <path>" -- a deliberate, cd-only deviation.
   "/cdfoo", "/cd.txt" and "//models" stay ordinary prompts. *)
let cd_path_start text i =
  (* a path glued to the cd head: /abs, ./rel, ../rel, ~, ~/rel *)
  i < String.length text
  &&
  match text.[i] with
  | '/' -> true
  | '.' ->
      i + 1 >= String.length text
      || text.[i + 1] = '/' || text.[i + 1] = '.'
  | '~' -> i + 1 >= String.length text || text.[i + 1] = '/'
  | _ -> false

let normalize_cd_slash text =
  if starts_with "//cd" text then
    if String.length text = 4 then "/cd"
    else if is_whitespace_cp (cp_at text 4) then
      String.sub text 1 (String.length text - 1)
    else if cd_path_start text 4 then
      "/cd " ^ String.sub text 4 (String.length text - 4)
    else text
  else if starts_with "/cd" text && cd_path_start text 3 then
    "/cd " ^ String.sub text 3 (String.length text - 3)
  else text

(* slashArgumentAutocomplete: a slash head with arguments whose
   command takes a directory argument; the argument starts one
   cell after the head separator. Only /cd qualifies. The
   normalized cd forms above complete directories too, so their
   popup is the directory list, not "No matching commands". *)
let directory_argument_index text cursor =
  let before = String.sub text 0 cursor in
  if starts_with "//cd" before && String.length before > 4 then
    if is_whitespace_cp (cp_at before 4) then Some (next_cp before 4)
    else if cd_path_start before 4 then Some 4
    else None
  else if starts_with "/cd" before && cd_path_start before 3 then Some 3
  else if String.length before < 2 || before.[0] <> '/' then None
  else
    (* slash_head: first Unicode whitespace ends the head, the
       argument starts after that one char *)
    let rec find i =
      if i >= String.length before then None
      else if is_whitespace_cp (cp_at before i) then Some i
      else find (next_cp before i)
    in
    match find 1 with
    | None -> None
    | Some sep ->
        if String.sub before 1 (sep - 1) = "cd" then
          Some (next_cp before sep)
        else None

(* directoryAutocompleteSearch: resolve the query's parent
   directory, the value prefix to keep, and the leaf query. *)
let directory_search ~root ~home query =
  let rec search query root prefix =
    match String.rindex_opt query '/' with
    | None -> (root, prefix, query)
    | Some separator ->
        let parent = String.sub query 0 (separator + 1) in
        (* directorySearch resolves with path.resolve(root, parent):
           an absolute parent discards the root, so "~//etc"
           searches / (the typed prefix keeps "~/"), not home *)
        search
          (String.sub query (separator + 1)
             (String.length query - separator - 1))
          (if starts_with "/" parent then parent
           else Filename.concat root parent)
          (prefix ^ parent)
  in
  if query = "~" then (home, "~/", "")
  else if starts_with "~/" query then
    search (String.sub query 2 (String.length query - 2)) home "~/"
  else if
    (* /^(?:\.\.\/)*\.\.$/ : "..", "../..", ... -- the chain must
       end in "..", so "../" and "../../" fall through to
       directorySearch, whose prefix is the typed parent itself
       ("../"), not one level more ("../../") *)
    let rec dots i =
      String.length query - i >= 2
      && String.sub query i 2 = ".."
      && (i + 2 = String.length query
          || (query.[i + 2] = '/' && dots (i + 3)))
    in
    dots 0
  then (Filename.concat root query, query ^ "/", "")
  else if starts_with "/" query then
    search (String.sub query 1 (String.length query - 1)) "/" "/"
  else search query root ""

(* directoryAutocompleteMatches: dot-directories stay hidden
   until the leaf query is non-empty; prefix match is
   case-insensitive. *)
let directory_matches name query =
  let rec strip i =
    if i < String.length name && (name.[i] = '/' || name.[i] = '\\')
    then strip (i + 1)
    else i
  in
  let start = strip 0 in
  let value = String.sub name start (String.length name - start) in
  if query = "" && starts_with "." value then false
  else
    starts_with (lowercase_unicode query) (lowercase_unicode value)

(* path.resolve lexical normalization for a POSIX absolute path:
   "." and empty segments drop, ".." pops (never past the root).
   directoryAutocompleteSearch resolves the search directory, so
   the exact row's absolute and subdirectory absolutes are the
   resolved forms the recent-directory dedup compares against;
   an unresolved "/proj/../" never matched a recent "/". *)
let normalize_posix_path path =
  if path = "" || path.[0] <> '/' then path
  else
    let segments =
      List.fold_left
        (fun acc segment ->
          match segment with
          | "" | "." -> acc
          | ".." -> ( match acc with _ :: rest -> rest | [] -> [])
          | segment -> segment :: acc)
        [] (String.split_on_char '/' path)
    in
    "/" ^ String.concat "/" (List.rev segments)

(* directoryAutocomplete: the exact typed directory first (when
   the query already names one), then matching subdirectories of
   the search directory as prefix ^ basename ^ "/". A failed
   file.list yields no options at all (not even the exact value)
   and the popup reads "Could not search directories. Keep
   typing to try again." (autocomplete.tsx emptyMessage). *)
let directory_options candidates query =
  let root =
    if candidates.directory_root <> "" then candidates.directory_root
    else Sys.getcwd ()
  in
  (* autocomplete.tsx passes paths.home (Global.Path.home:
     OPENCODE_TEST_HOME, else os.homedir() -- USERPROFILE on
     Windows, the passwd entry when $HOME is unset), not $HOME
     alone, so ~/ completion works where $HOME is absent *)
  let home =
    match (Platform.Paths.current ()).Platform.Paths.home with
    | "" -> root
    | home -> home
  in
  let directory, prefix, leaf = directory_search ~root ~home query in
  let directory = normalize_posix_path directory in
  let exact =
    if query <> "" && prefix <> "" && leaf = "" then
      [
        completion_option ~is_directory:true ~kind:OFile ~display:query
          ~server_path:directory query;
      ]
    else []
  in
  let entries, failed =
    try (Sys.readdir directory |> Array.to_list, false)
    with Sys_error _ -> ([], true)
  in
  let subdirectories =
    entries
    |> List.filter (fun name ->
           (* file.list keeps only file/directory entries: a
              symlinked directory is a symlink entry there, so
              /cd never offers one (Sys.is_directory follows) *)
           (try
              (Unix.lstat (Filename.concat directory name)).Unix.st_kind
              = Unix.S_DIR
            with Unix.Unix_error _ -> false)
           && directory_matches name leaf)
    (* file.list sorts directories by path localeCompare, not
       bytes: apple before Banana before Zebra *)
    |> List.sort (fun a b ->
           let sep = String.make 1 Platform.path_sep in
           Fuzzy.locale_compare
             (directory ^ sep ^ a ^ sep)
             (directory ^ sep ^ b ^ sep))
    |> List.map (fun name ->
           (* directoryAutocompleteResultValue: the basename + "/"
              sheds any leading slashes/backslashes, so a POSIX
              directory whose name starts with a backslash (or is a lone
              backslash, whose value
              collapses to the prefix alone) completes without
              them; the server path keeps the real name *)
           let leaf = name ^ "/" in
           let rec strip i =
             if i < String.length leaf && (leaf.[i] = '/' || leaf.[i] = '\\')
             then strip (i + 1)
             else i
           in
           let start = strip 0 in
           let value =
             prefix ^ String.sub leaf start (String.length leaf - start)
           in
           completion_option ~is_directory:true ~kind:OFile ~display:value
             ~server_path:(Filename.concat directory name) value)
  in
  if failed then ([], true) else (exact @ subdirectories, false)

(* directory-completion.ts directoryRecentValue: home itself is
   "~", under home "~/rel", anything else the absolute path. *)
let directory_recent_value ~home directory =
  (* path.relative resolves both sides first: "/home/u/./src"
     is "~/src", "/home/u/../x" is outside and stays as stored.
     A relative (or empty) side resolves against the cwd, so
     home "." with directory "src" is "~/src", while an empty
     home never swallows an absolute directory. *)
  let resolve path =
    normalize_posix_path
      (if Filename.is_relative path then
         Filename.concat (Sys.getcwd ()) path
       else path)
  in
  let home = resolve home in
  let resolved = resolve directory in
  if resolved = home then "~"
  else if
    String.length resolved > String.length home
    && String.sub resolved 0 (String.length home) = home
    && (home = "/" || resolved.[String.length home] = '/')
  then
    "~/"
    ^ String.sub resolved
        (String.length home + if home = "/" then 0 else 1)
        (String.length resolved - String.length home
        - if home = "/" then 0 else 1)
  else directory

(* component/prompt/index.tsx directoryOptions: recent
   directories for the project, only while the query is empty,
   described "recent" and carrying the ctrl+d destructive
   remove (id = absolute directory, in server_path). *)
let directory_recent_options candidates =
  (* prompt/index.tsx directoryRecentValue(item.directory,
     paths.home), as in directory_options above *)
  let home =
    match (Platform.Paths.current ()).Platform.Paths.home with
    | "" -> candidates.directory_root
    | home -> home
  in
  List.map
    (fun directory ->
      let value = directory_recent_value ~home directory in
      completion_option ~is_directory:true ~kind:OFile ~display:value
        ~description:"recent" ~server_path:directory value)
    candidates.directory_recents

let is_directory_recent (opt : completion_option) =
  opt.description = Some "recent" && opt.server_path <> None

let take n list = List.filteri (fun i _ -> i < n) list

(* Autocomplete.onInput: slash at offset 0 opens command completion, an @
   trigger opens reference completion; whitespace or moving before the
   trigger hides it. Options: reference = skills, references, agents
   (fuzzy) then files (pre-ranked), capped at 10; command = commands
   sorted by display, prefix matches uncapped (filter_options). *)
let refresh_autocomplete state candidates =
  if state.dismissed = Some state.text then { state with autocomplete = None }
  else
    let state = { state with dismissed = None } in
    (* Autocomplete.onInput: while visible, only whitespace in the
       trigger..cursor span (or cursor at/before the trigger) hides
       it; the mode/index stay, so "@a@b" and "/a/b" keep completing
       instead of re-running trigger detection. Options recompute
       and selection resets (the options effect). Empty search is
       not capped at 10 (only the fuzzysort branch slices). *)
    let options_for mode query =
      match mode with
      | Directory ->
          (* autocomplete.tsx fileSearchKey computes
             mentionSearchBase(search()) before the mode branch,
             so the directory search (and the recents callback,
             which reads the resolved query) also sheds a
             #line-range suffix or a bare trailing #: "/cd
             foo#12" completes directories matching "foo", and
             selecting one replaces the whole argument *)
          let query = mention_search_base query in
          let options, failed = directory_options candidates query in
          (* autocomplete.tsx supplementalDirectoryOptions: only
             a resolved search with an empty query prepends the
             recents, and a searched directory already listed
             as a recent is not repeated (dedup by absolute) *)
          if query <> "" || failed then options
          else
            let recents = directory_recent_options candidates in
            let recent_absolutes =
              List.filter_map
                (fun (o : completion_option) -> o.server_path)
                recents
            in
            recents
            @ List.filter
                (fun (o : completion_option) ->
                  match o.server_path with
                  | Some absolute -> not (List.mem absolute recent_absolutes)
                  | None -> true)
                options
      | Command ->
          let commands =
            (* command_items sorts by localeCompare, not bytes:
               "/a" before "/A", punctuation before digits; the JS
               sort is stable, so duplicate displays keep their
               registration order *)
            List.stable_sort
              (fun (a : completion_option) (b : completion_option) ->
                Fuzzy.locale_compare a.display b.display)
              candidates.commands
          in
          if query = "" then commands
          else filter_options Command query commands
      | Reference -> (
          (* reference-completion.ts matchReferenceQuery: exact
             @alias lists only that reference -- every row the
             alias names, when references repeat a name (the
             options memo filters referenceAliases by display);
             @alias/... lists direct entries inside it (leaf
             substring, limit 20). *)
          let base = mention_search_base query in
          let exact =
            List.filter
              (fun (o : completion_option) -> o.value = base)
              candidates.references
          in
          let nested =
            candidates.references
            |> List.filter (fun (o : completion_option) ->
                   starts_with (o.value ^ "/") base)
            (* toSorted is stable: among same-named references the
               first registered root is the one listed inside *)
            |> List.stable_sort (fun (a : completion_option) b ->
                   compare (String.length b.value) (String.length a.value))
            |> (function [] -> None | first :: _ -> Some first)
          in
          match (exact, nested) with
          | _ :: _, _ -> exact
          | [], Some reference ->
              let subquery =
                String.sub base
                  (String.length reference.value + 1)
                  (String.length base - String.length reference.value - 1)
              in
              let dir, leaf =
                match String.rindex_opt subquery '/' with
                | None -> ("", subquery)
                | Some slash ->
                    ( String.sub subquery 0 slash,
                      String.sub subquery (slash + 1)
                        (String.length subquery - slash - 1) )
              in
              let leaf = lowercase_unicode leaf in
              (* listReferenceEntries: ".." segments list nothing,
                 empty and "." segments are skipped while walking,
                 so "@alias/./src/" and "@alias/src//" list src.
                 The walk splits on the server path flavor's
                 separators (serverPathFlavor of the reference
                 root): a Windows root splits the typed subdir on
                 backslashes too, so "@alias/src\sub/leaf" walks
                 src/sub there, while a POSIX root keeps the
                 backslash as a filename character. An absolute
                 typed subdir (win32.isAbsolute: rooted or a
                 drive path) lists nothing either way. *)
              let win_flavor =
                match reference.server_path with
                | None -> false
                | Some root ->
                    let n = String.length root in
                    (n >= 3
                     && ((root.[0] >= 'a' && root.[0] <= 'z')
                         || (root.[0] >= 'A' && root.[0] <= 'Z'))
                     && root.[1] = ':'
                     && (root.[2] = '\\' || root.[2] = '/'))
                    || starts_with "\\\\" root
                    || (n >= 3 && root.[0] = '/' && root.[1] = '/'
                        && root.[2] <> '/')
              in
              let dir_segments =
                if dir = "" then []
                else if win_flavor then
                  String.split_on_char '/'
                    (String.map
                       (fun c -> if c = '\\' then '/' else c)
                       dir)
                else String.split_on_char '/' dir
              in
              let absolute_dir =
                starts_with "/" dir
                || (win_flavor
                    && (starts_with "\\" dir
                        || (String.length dir >= 3
                            && ((dir.[0] >= 'a' && dir.[0] <= 'z')
                                || (dir.[0] >= 'A' && dir.[0] <= 'Z'))
                            && dir.[1] = ':'
                            && (dir.[2] = '\\' || dir.[2] = '/'))))
              in
              if List.mem ".." dir_segments || absolute_dir then []
              else
                let dir =
                  dir_segments
                  |> List.filter (fun segment -> segment <> "" && segment <> ".")
                  |> String.concat "/"
                in
                (* listReferenceEntries walks only the matched
                   reference's root: when references repeat a name
                   (or a longer alias shadows a shorter one's
                   subtree), entries walked from another root share
                   the alias prefix but are not listed.  An entry
                   without a server path carries no root to judge
                   by and stays. *)
                let under_reference_root (o : completion_option) =
                  match (reference.server_path, o.server_path) with
                  | Some root, Some path ->
                      let root =
                        let n = String.length root in
                        if
                          n > 1
                          && (root.[n - 1] = '/' || root.[n - 1] = '\\')
                        then String.sub root 0 (n - 1)
                        else root
                      in
                      starts_with (root ^ "/") path
                      || starts_with (root ^ "\\") path
                      || (root = "/" && starts_with "/" path)
                  | _ -> true
                in
                candidates.files
              |> List.filter (fun (o : completion_option) ->
                     o.kind = OReference
                     && starts_with (reference.value ^ "/") o.value
                     && under_reference_root o)
              |> List.filter (fun (o : completion_option) ->
                     let rest =
                       String.sub o.value
                         (String.length reference.value + 1)
                         (String.length o.value
                         - String.length reference.value - 1)
                     in
                     let rest =
                       if String.ends_with ~suffix:"/" rest then
                         String.sub rest 0 (String.length rest - 1)
                       else rest
                     in
                     let parent, name =
                       match String.rindex_opt rest '/' with
                       | None -> ("", rest)
                       | Some slash ->
                           ( String.sub rest 0 slash,
                             String.sub rest (slash + 1)
                               (String.length rest - slash - 1) )
                     in
                     parent = dir
                     && (leaf = ""
                         || lowercase_unicode name
                            |> fun lower ->
                            let rec contains i =
                              i + String.length leaf <= String.length lower
                              && (String.sub lower i (String.length leaf)
                                  = leaf
                                  || contains (i + 1))
                            in
                            contains 0))
                (* visibleFileOptions rows carry no kind label;
                   only the alias row is labelled "reference" *)
                |> List.map (fun (o : completion_option) -> { o with kind = OFile })
                |> take 20 |> with_line_range query
          | [], None ->
              let non_file =
                candidates.skills @ candidates.references @ candidates.agents
              in
              let files = with_line_range query (rank_files query candidates.files) in
              if query = "" then non_file @ files
              else
                take 10
                  (filter_options Reference query non_file
                  @ files))
    in
    (* only the directory search can fail (file.list error) *)
    let failed_for mode query =
      match mode with
      | Directory ->
          snd (directory_options candidates (mention_search_base query))
      | Command | Reference -> false
    in
    let span_has_ws index =
      has_whitespace (String.sub state.text index (state.cursor - index))
    in
    (* refresh(): selection resets only when the search text
       changes; a same-search refresh (delete after the cursor,
       catalog sync) keeps it, clamped to the new options. *)
    let selected_for mode index query options =
      match state.autocomplete with
      | Some old
        when old.mode = mode && old.index = index && old.query = query ->
          min old.selected (max 0 (List.length options - 1))
      | _ -> 0
    in
    (* the filter effect clears confirming whenever the search
       text changes; a same-search refresh keeps the armed row *)
    let confirming_for mode index query =
      match state.autocomplete with
      | Some old
        when old.mode = mode && old.index = index && old.query = query ->
          old.confirming
      | _ -> None
    in
    match directory_argument_index state.text state.cursor with
    | Some index ->
        (* onInput checks the slash argument first, ahead of the
           visible-popup whitespace rule: "/cd foo bar" keeps
           completing directories with the whole argument as
           query. *)
        let query = String.sub state.text index (state.cursor - index) in
        let options = options_for Directory query in
        let failed = failed_for Directory query in
        let selected = selected_for Directory index query options in
        let confirming = confirming_for Directory index query in
        {
          state with
          autocomplete =
            Some
              { mode = Directory; index; query; options; selected; failed; confirming };
        }
    | None -> (
        match state.autocomplete with
        | Some ac when state.cursor <= ac.index || span_has_ws ac.index ->
        { state with autocomplete = None }
    | Some ac ->
        (* Directory index is the argument start itself; the
           other modes index the trigger char. *)
        let start = if ac.mode = Directory then ac.index else ac.index + 1 in
        let query = String.sub state.text start (state.cursor - start) in
        let options = options_for ac.mode query in
        let failed = failed_for ac.mode query in
        let selected = selected_for ac.mode ac.index query options in
        let confirming = confirming_for ac.mode ac.index query in
        {
          state with
          autocomplete =
            Some { ac with query; options; selected; failed; confirming };
        }
    | None ->
        if state.cursor = 0 then { state with autocomplete = None }
        else
          match slash_trigger state.text state.cursor with
          | Some 0 ->
              let query = String.sub state.text 1 (state.cursor - 1) in
              let options = options_for Command query in
              let failed = false in
              {
                state with
                autocomplete =
                  Some
                    {
                      mode = Command;
                      index = 0;
                      query;
                      options;
                      selected = 0;
                      failed;
                      confirming = None;
                    };
              }
          | _ -> (
              match mention_trigger state.text state.cursor with
              | None -> { state with autocomplete = None }
              | Some index ->
                  let query =
                    String.sub state.text (index + 1)
                      (state.cursor - index - 1)
                  in
                  let options = options_for Reference query in
                  let failed = false in
                  {
                    state with
                    autocomplete =
                      Some
                        {
                          mode = Reference;
                          index;
                          query;
                          options;
                          selected = 0;
                          failed;
                          confirming = None;
                        };
                  }))

(* autocomplete.tsx emptyMessage: a failed search reads as an
   error with a retry hint, not as no matches. *)
(* Official plugin slash names (cxu/swarm/savm-safe/priten-rule
   packages). When the plugin is not installed (or this is a
   lite build with no plugin host) the command is absent from
   candidates; the user must see an install hint, not a bare
   "No matching commands" with Enter doing nothing (user report
   2026-12-26: /swarm panel did not come up on 0.1.201). *)
let known_plugin_slash name =
  let prefix p =
    String.length name >= String.length p
    && String.sub name 0 (String.length p) = p
  in
  List.mem name
    [
      "swarm";
      "swarm-threads";
      "cxu-replay";
      "cxu-share";
      "cxu-git";
      "cxu-explorer";
      "cxu-theme";
      "cxu-lang";
      "cxu-splitview";
      "cxu-access";
      "cxu-save";
      "cxu-logo";
      "cxu-tips";
      "cxu-savmtool";
      "cxu-savmtool-config";
      "savm-safe";
      "savm-safe-config";
      "priten-rule";
      "priten-auto";
      "cxu-web";
    ]
  || prefix "cxu-relay-"

let plugin_slash_package name =
  if name = "swarm" || name = "swarm-threads" then "swarm"
  else if name = "savm-safe" || name = "savm-safe-config" then
    "savm-safe"
  else if name = "priten-rule" || name = "priten-auto" then "priten-rule"
  else if name = "cxu-web" then "cxu"
  else if name = "cxu-savmtool" || name = "cxu-savmtool-config"
  then "cxu-savmtool"
  else "cxu"

let plugin_slash_install_hint name =
  let pkg = plugin_slash_package name in
  Printf.sprintf
    "/%s needs the %s plugin: install %s-plugin-*.tgz into \
     ~/.config/opencode/plugins/%s (full build only, lite has \
     no plugin host), then restart"
    name pkg pkg pkg

let autocomplete_empty_message ?(failed = false) ?query = function
  | Command -> (
      match query with
      | Some q when known_plugin_slash q ->
          plugin_slash_install_hint q
      | _ -> "No matching commands")
  | Reference ->
      if failed then "Could not search files. Keep typing to try again."
      else "No matching files, agents, or references"
  | Directory ->
      if failed then
        "Could not search directories. Keep typing to try again."
      else "No matching directories"

let autocomplete_move state direction =
  match state.autocomplete with
  | None -> state
  | Some ac ->
      let count = List.length ac.options in
      if count = 0 then state
      else
        (* ui/select-controller.ts moveSelection wrap (autocomplete
           move): past either end jumps to the opposite end, not
           modulo -- a stale selection past a shrunk list (async
           results landing under the same search) goes to row 0
           either way, as dialog-select's move already does *)
        let raw = ac.selected + direction in
        let selected =
          if raw < 0 then count - 1 else if raw >= count then 0 else raw
        in
        (* moveTo: a different row disarms the destructive confirm *)
        let confirming =
          if selected <> ac.selected then None else ac.confirming
        in
        { state with autocomplete = Some { ac with selected; confirming } }

type action =
  | Continue
  | Remove_directory_recent of string
      (* autocomplete destructive run: drop this recent directory *)
  | Submit of { text : string; mode : mode; files : file_chip list }
  | Run_command of string (* slash command without arguments *)
  | Open_editor of string (* expanded prompt text for the editor *)
  | Exit

let mention_kind_of_option = function
  | OFile -> File
  | OAgent -> Agent
  | OSkill -> Skill
  | OReference -> Reference
  | OCommand -> File

(* insertPart: replace trigger..cursor with @value, plus a trailing space
   unless one already follows; record the mention chip. *)
let select_reference state ac opt =
  (* insertPart: file dedup is by URI (name+server path here), so
     a same-named file under a reference root is its own part.
     A skill already attached returns before inserting,
     so the typed "@query" stays and only the popup closes. Agents
     are pushed again (no dedup); a second chip for an attached
     file (references are file parts too) moves the first part's
     mention instead of adding one. *)
  if
    opt.kind = OSkill
    && List.exists
         (fun (m : mention) -> m.kind = Skill && m.name = opt.value)
         state.mentions
  then
    (* select() hides the popup before onSelect, and insertPart
       returns without a text change, so no onInput reopens it;
       dismissed keeps the stateless refresh from resurrecting it
       until the text changes *)
    ({ state with autocomplete = None; dismissed = Some state.text }, Continue)
  else
    let needs_space =
      state.cursor >= String.length state.text
      || state.text.[state.cursor] <> ' '
    in
    let shown = "@" ^ opt.value in
    let state =
      replace state ac.index state.cursor
        (shown ^ if needs_space then " " else "")
    in
    let mention =
      {
        kind = mention_kind_of_option opt.kind;
        name = opt.value;
        start = ac.index;
        stop = ac.index + String.length shown;
        text = shown;
        path = opt.server_path;
      }
    in
    (* insertPart dedups file parts by URI across the whole
       files list: a mentionless attachment for the same file
       (a restored prompt's file part) stays the only part and
       stays mentionless, and a mentioned chip's range moves.
       Here the chip list is separate from mentions, so match it
       by name (and the reference root, when there is one)
       before adding a second part for the same file. The URI
       itself is the identity, whatever name or mention text the
       part was restored with (a history part whose name differs
       from its mention stays a chip, codec.ts/par602): a chip
       whose file: uri names this option's path -- the reference
       server path, or the local value resolved like
       mention_uri -- with the same line-range query dedups too,
       and its mention text becomes the newly inserted one. A
       different range query is a different URI and does not. *)
    let parsed_value = Tui_util.parse_file_line_range opt.value in
    let expected_paths =
      match opt.server_path with
      | Some root ->
          let trimmed =
            if
              String.length root > 1
              && root.[String.length root - 1] = '/'
            then String.sub root 0 (String.length root - 1)
            else root
          in
          [ root; trimmed ]
      | None ->
          [
            normalize_posix_path
              (if Filename.is_relative parsed_value.base then
                 Filename.concat (Sys.getcwd ()) parsed_value.base
               else parsed_value.base);
          ]
    in
    let percent_decode text =
      let buf = Buffer.create (String.length text) in
      let rec go i =
        if i < String.length text then begin
          if
            text.[i] = '%' && i + 2 < String.length text
            && (match
                  int_of_string_opt ("0x" ^ String.sub text (i + 1) 2)
                with
                | Some code ->
                    Buffer.add_char buf (Char.chr code);
                    true
                | None -> false)
          then go (i + 3)
          else begin
            Buffer.add_char buf text.[i];
            go (i + 1)
          end
        end
      in
      go 0;
      Buffer.contents buf
    in
    let uri_matches uri =
      if not (starts_with "file://" uri) then false
      else
        let rest = String.sub uri 7 (String.length uri - 7) in
        let path, query =
          match String.index_opt rest '?' with
          | Some at ->
              ( String.sub rest 0 at,
                Some
                  (String.sub rest (at + 1)
                     (String.length rest - at - 1)) )
          | None -> (rest, None)
        in
        let path =
          if starts_with "/" path then path
          else
            match String.index_opt path '/' with
            | Some at ->
                let host = String.sub path 0 at in
                if host = "" || host = "localhost" then
                  String.sub path at (String.length path - at)
                else "//" ^ path
            | None -> "//" ^ path
        in
        let range_matches =
          match (parsed_value.line_range, query) with
          | None, (None | Some "") -> true
          | Some (start_line, end_line), Some query ->
              let params =
                String.split_on_char '&' query
                |> List.map (fun pair ->
                       match String.index_opt pair '=' with
                       | Some at ->
                           ( String.sub pair 0 at,
                             percent_decode
                               (String.sub pair (at + 1)
                                  (String.length pair - at - 1)) )
                       | None -> (pair, ""))
              in
              params
              = ([ ("start", Json.js_number_text start_line) ]
                @
                match end_line with
                | Some end_line ->
                    [ ("end", Json.js_number_text end_line) ]
                | None -> [])
          | _ -> false
        in
        range_matches
        && List.mem (percent_decode path) expected_paths
    in
    let same_file_chip (f : file_chip) =
      (opt.kind = OFile || opt.kind = OReference)
      && (uri_matches f.uri
          || ((f.label = "" || f.label = shown)
              && (f.name = Some opt.value
                  || (f.name = None && f.label = shown))
              &&
              match opt.server_path with
              | None -> true
              | Some root ->
                  f.path = Some root || f.uri = "file://" ^ root
                  || f.uri = "file://" ^ root ^ "/"
                  || starts_with ("file://" ^ root ^ "/") f.uri))
    in
    let chip_matched = List.exists same_file_chip state.files in
    let files =
      if not chip_matched then state.files
      else
        let moved = ref false in
        List.map
          (fun (f : file_chip) ->
            if (not !moved) && same_file_chip f && f.label <> "" then begin
              moved := true;
              (* insertPart rewrites the kept part's mention text
                 to the newly inserted one *)
              {
                f with
                label = shown;
                start = mention.start;
                stop = mention.stop;
              }
            end
            else f)
          state.files
    in
    let mentions =
      if chip_matched then state.mentions
      else if opt.kind = OFile || opt.kind = OReference then
        let moved = ref false in
        let mentions =
          List.map
            (fun (m : mention) ->
              if
                (not !moved)
                && (m.kind = File || m.kind = Reference)
                && ((m.name = opt.value && m.path = opt.server_path)
                    (* the same URI under another display name:
                       the kept part's mention is rewritten, not
                       duplicated (insertPart) *)
                    || (let parsed_name =
                          Tui_util.parse_file_line_range m.name
                        in
                        parsed_name.line_range
                        = parsed_value.line_range
                        &&
                        match m.path with
                        | Some path -> List.mem path expected_paths
                        | None ->
                            List.mem
                              (normalize_posix_path
                                 (if
                                    Filename.is_relative
                                      parsed_name.base
                                  then
                                    Filename.concat (Sys.getcwd ())
                                      parsed_name.base
                                  else parsed_name.base))
                              expected_paths))
              then begin
                moved := true;
                mention
              end
              else m)
            state.mentions
        in
        if !moved then mentions else mentions @ [ mention ]
      else state.mentions @ [ mention ]
    in
    ({ state with mentions; files; autocomplete = None }, Continue)

(* insertSlash: delete from line start to cursor, insert "/name ". *)
let insert_slash state name =
  (* insertSlash deletes (0,0)..cursor, not just the line start *)
  let state = replace state 0 state.cursor ("/" ^ name ^ " ") in
  { state with autocomplete = None }

let autocomplete_select state =
  match state.autocomplete with
  | None -> (state, Continue)
  | Some ac -> (
      match
        (if ac.selected < 0 then None
         else List.nth_opt ac.options ac.selected)
      with
      | None -> (state, Continue)
      | Some opt -> (
          match ac.mode with
          | Directory ->
              (* select() directory branch: insertDirectory, then
                 dismissedValue = the new text, so the popup stays
                 closed until the text changes again *)
              let state = replace state ac.index state.cursor opt.value in
              ( {
                  state with
                  autocomplete = None;
                  dismissed = Some state.text;
                },
                Continue )
          | Reference -> select_reference state ac opt
          | Command ->
              if opt.queueable || opt.takes_arguments then
                (insert_slash state opt.value, Continue)
              else
                (* keymap slash command without arguments runs at once;
                   the typed /token is removed first (hide(true)) *)
                let state = delete_range state ac.index state.cursor in
                ({ state with autocomplete = None },
                 Run_command
                   (Option.value opt.command_id ~default:opt.value))))

(* prompt.autocomplete.complete (tab): directories expand in place. *)
let strip_at value =
  if starts_with "@" value then
    String.sub value 1 (String.length value - 1)
  else value

let autocomplete_complete state =
  match state.autocomplete with
  | Some ac -> (
      match
        (if ac.selected < 0 then None
         else List.nth_opt ac.options ac.selected)
      with
      | Some opt when opt.is_directory && ac.mode = Directory ->
          (* expandDirectory: displayText is (value ?? display)
             .trimEnd() first -- a recent directory whose name
             ends in whitespace expands without it -- and one
             leading "@" is stripped from it (selectedPath), so
             a directory whose name starts with "@" expands
             without it in both modes; then the directory branch
             adds a trailing path.sep (a backslash on Windows,
             unlike the reference branch's fixed "/"), selection
             reset; the caller's refresh recomputes the listing
             for the new query *)
          let value = strip_at (trim_end_unicode opt.value) in
          let sep = String.make 1 Platform.path_sep in
          let path =
            if String.ends_with ~suffix:sep value then value
            else value ^ sep
          in
          let state = replace state ac.index state.cursor path in
          ({ state with autocomplete = Some { ac with selected = 0; confirming = None } }, Continue)
      | Some opt when opt.is_directory && ac.mode = Reference ->
          let value = strip_at (trim_end_unicode opt.value) in
          let path =
            if String.ends_with ~suffix:"/" value then value
            else if String.ends_with ~suffix:"\\" value then
              String.sub value 0 (String.length value - 1) ^ "/"
            else value ^ "/"
          in
          let state = replace state ac.index state.cursor ("@" ^ path) in
          ({ state with autocomplete = Some { ac with selected = 0; confirming = None } }, Continue)
      | _ -> autocomplete_select state)
  | None -> (state, Continue)

(* prompt.autocomplete.destructive (ctrl+d, hardcoded in the
   autocomplete layer): first press arms the confirm row, second
   runs the remove and clamps the selection to the shrunk list.
   Only directory recents carry a destructive action. *)
let autocomplete_destructive state =
  match state.autocomplete with
  | Some ac -> (
      match List.nth_opt ac.options ac.selected with
      | Some opt when is_directory_recent opt -> (
          let id = Option.get opt.server_path in
          if ac.confirming <> Some id then
            ( { state with autocomplete = Some { ac with confirming = Some id } },
              Continue )
          else
            let options =
              List.filter
                (fun (o : completion_option) -> o.server_path <> Some id)
                ac.options
            in
            let selected =
              max 0 (min ac.selected (List.length ac.options - 2))
            in
            ( {
                state with
                autocomplete =
                  Some { ac with options; selected; confirming = None };
              },
              Remove_directory_recent id ))
      | _ -> (state, Continue))
  | None -> (state, Continue)

let autocomplete_destructive_selected state =
  match state.autocomplete with
  | Some ac -> (
      match List.nth_opt ac.options ac.selected with
      | Some opt -> is_directory_recent opt
      | None -> false)
  | None -> false

let autocomplete_hide state remove_token =
  match state.autocomplete with
  | None -> state
  | Some ac ->
      let state =
        if remove_token && ac.mode = Command then
          delete_range state ac.index state.cursor
        else state
      in
      { state with autocomplete = None; dismissed = Some state.text }

(* --- external editor (editor.ts + prompt/index.tsx prompt.editor) --- *)

let editor_command () =
  match Sys.getenv_opt "VISUAL" with
  | Some v when v <> "" -> Some v
  | _ -> (
      match Sys.getenv_opt "EDITOR" with
      | Some v when v <> "" -> Some v
      | _ -> None)

(* normalizePromptContent: a single trailing newline on single-line
   content is the editor's, not the prompt's. *)
let normalize_editor_content content =
  let strip suffix =
    if String.ends_with ~suffix content then
      let body =
        String.sub content 0 (String.length content - String.length suffix)
      in
      if String.contains body '\n' || String.contains body '\r' then content
      else body
    else content
  in
  if String.ends_with ~suffix:"\r\n" content then strip "\r\n"
  else if String.ends_with ~suffix:"\n" content then strip "\n"
  else content

(* After the editor: empty result keeps the prompt; otherwise text is the
   normalized content, pasted chips are gone (expanded before editing),
   mentions realign to their text, cursor at end. *)
let apply_editor_result state = function
  | None -> state
  | Some content ->
      if content = "" then state
      else
        let text = normalize_editor_content content in
        (* realign_mentions: files/agents/skills together, longer
           texts claim occurrences first (UTF-16 length, locale
           tie-break), each group paired to the nearest available
           occurrences; a part whose text is gone drops, an
           empty-text part stays. Attachment chips realign by
           their label like file mentions. The old ranges first
           shift by the pasted expansion the editor text carries
           (prompt/mention.ts expandPromptInputPastedText: a chip
           ending at or before the mention moves it by the
           expanded length minus the label span), so the nearest
           pairing measures from where the mention sat in the
           text the user edited, not the folded composer text. *)
        let shift start =
          start
          + List.fold_left
              (fun acc (p : pasted) ->
                if p.stop <= start then
                  acc + String.length p.text - (p.stop - p.start)
                else acc)
              0 state.pasted
        in
        let items =
          List.mapi
            (fun i (m : mention) ->
              (i, shift m.start, shift m.start + (m.stop - m.start), m.text))
            state.mentions
          @ List.mapi
              (fun i (f : file_chip) ->
                ( List.length state.mentions + i,
                  shift f.start,
                  shift f.start + (f.stop - f.start),
                  f.label ))
              state.files
        in
        let aligned = Array.make (List.length items) None in
        let groups =
          List.fold_left
            (fun groups ((_, _, _, label) as item) ->
              if label = "" then begin
                let index, start, stop, _ = item in
                aligned.(index) <- Some (start, stop);
                groups
              end
              else
                match List.assoc_opt label groups with
                | Some _ ->
                    List.map
                      (fun (key, list) ->
                        if key = label then (key, item :: list)
                        else (key, list))
                      groups
                | None -> (label, [ item ]) :: groups)
            [] items
        in
        let groups =
          List.sort
            (fun (a, _) (b, _) ->
              let by_len = compare (utf16_length b) (utf16_length a) in
              if by_len <> 0 then by_len else Fuzzy.locale_compare a b)
            groups
        in
        let protected = ref [] in
        List.iter
          (fun (label, group) ->
            let occurrences =
              let rec go from acc =
                if from + String.length label > String.length text then
                  List.rev acc
                else if
                  String.sub text from (String.length label) = label
                then go (from + String.length label) (from :: acc)
                else go (from + 1) acc
              in
              go 0 []
            in
            let available =
              List.filter
                (fun start ->
                  not
                    (List.exists
                       (fun (a, b) ->
                         start < b && start + String.length label > a)
                       !protected))
                occurrences
            in
            (* assign: most pairs, then least total distance from
               the old starts; matched, skip item, skip candidate
               in that order on ties *)
            let group =
              List.sort
                (fun (i, a, _, _) (j, b, _, _) ->
                  let by_start = compare a b in
                  if by_start <> 0 then by_start else compare i j)
                group
            in
            let items_arr = Array.of_list group in
            let cands = Array.of_list available in
            let ni = Array.length items_arr and nc = Array.length cands in
            let best = Array.make ((ni + 1) * (nc + 1)) (0, 0) in
            let at i j = best.(i * (nc + 1) + j) in
            let matched i j =
              let pairs, dist = at (i + 1) (j + 1) in
              let _, old, _, _ = items_arr.(i) in
              (pairs + 1, dist + abs (cands.(j) - old))
            in
            let better (p1, d1) (p2, d2) =
              if p1 <> p2 then p1 > p2 else d1 < d2
            in
            for i = ni - 1 downto 0 do
              for j = nc - 1 downto 0 do
                let value =
                  List.fold_left
                    (fun acc next -> if better next acc then next else acc)
                    (matched i j)
                    [ at (i + 1) j; at i (j + 1) ]
                in
                best.(i * (nc + 1) + j) <- value
              done
            done;
            let rec walk i j =
              if i < ni && j < nc then
                if at i j = matched i j then begin
                  let index, _, _, _ = items_arr.(i) in
                  aligned.(index) <-
                    Some (cands.(j), cands.(j) + String.length label);
                  walk (i + 1) (j + 1)
                end
                else if at i j = at (i + 1) j then walk (i + 1) j
                else walk i (j + 1)
            in
            walk 0 0;
            protected :=
              List.map
                (fun start -> (start, start + String.length label))
                occurrences
              @ !protected)
          groups;
        let mentions =
          List.filter_map
            (fun (i, (m : mention)) ->
              match aligned.(i) with
              | None -> None
              | Some (start, stop) -> Some { m with start; stop })
            (List.mapi (fun i m -> (i, m)) state.mentions)
        in
        let files =
          List.filter_map
            (fun (i, (f : file_chip)) ->
              match aligned.(List.length state.mentions + i) with
              | None -> None
              | Some (start, stop) -> Some { f with start; stop })
            (List.mapi (fun i f -> (i, f)) state.files)
        in
        {
          state with
          text;
          cursor = String.length text;
          anchor = None;
          pasted = [];
          mentions;
          files;
          autocomplete = None;
          (* prompt.editor applies the result with input.setText:
             undo/redo do not survive it *)
          undo = [];
          redo = [];
        }

(* openEditor: temp <millis>.md, editor split on spaces, inherit stdio,
   suspend/resume around it, exact error wording. *)
let open_editor ?cwd ?(suspend = fun () -> ()) ?(resume = fun () -> ()) value =
  match editor_command () with
  | None -> Error "Set $VISUAL or $EDITOR to open an external editor"
  | Some editor -> (
      (* owner-only, newly created temp file: the draft may hold
         a pasted secret; a taken stamp bumps by one *)
      let create () =
        let stamp =
          ref (int_of_float (Unix.gettimeofday () *. 1000.))
        in
        let rec go () =
          let file =
            Filename.concat (Filename.get_temp_dir_name ())
              (Printf.sprintf "%d.md" !stamp)
          in
          match
            Unix.openfile file
              [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_EXCL ]
              0o600
          with
          | fd ->
              let oc = Unix.out_channel_of_descr fd in
              (try
                 output_string oc value;
                 close_out oc;
                 Ok file
               with Sys_error message ->
                 (try close_out oc with Sys_error _ -> ());
                 (try Sys.remove file with Sys_error _ -> ());
                 Error message)
          | exception Unix.Unix_error (Unix.EEXIST, _, _) ->
              incr stamp;
              go ()
          | exception Unix.Unix_error (error, _, _) ->
              Error (Unix.error_message error)
        in
        go ()
      in
      match create () with
      | Error _ as error -> error
      | Ok file ->
          suspend ();
          (* waitpid reports OCaml's abstract signal numbers; the
             original's exit signal is Node's name string, so an
             editor killed by SIGSEGV/SIGUSR1 reads as that name,
             not a number *)
          let signal_name signal =
            let table =
              [
                (Sys.sighup, "SIGHUP"); (Sys.sigint, "SIGINT");
                (Sys.sigquit, "SIGQUIT"); (Sys.sigill, "SIGILL");
                (Sys.sigtrap, "SIGTRAP"); (Sys.sigabrt, "SIGABRT");
                (Sys.sigbus, "SIGBUS"); (Sys.sigfpe, "SIGFPE");
                (Sys.sigkill, "SIGKILL"); (Sys.sigusr1, "SIGUSR1");
                (Sys.sigsegv, "SIGSEGV"); (Sys.sigusr2, "SIGUSR2");
                (Sys.sigpipe, "SIGPIPE"); (Sys.sigalrm, "SIGALRM");
                (Sys.sigterm, "SIGTERM"); (Sys.sigchld, "SIGCHLD");
                (Sys.sigcont, "SIGCONT"); (Sys.sigstop, "SIGSTOP");
                (Sys.sigtstp, "SIGTSTP"); (Sys.sigttin, "SIGTTIN");
                (Sys.sigttou, "SIGTTOU"); (Sys.sigurg, "SIGURG");
                (Sys.sigxcpu, "SIGXCPU"); (Sys.sigxfsz, "SIGXFSZ");
                (Sys.sigvtalrm, "SIGVTALRM"); (Sys.sigprof, "SIGPROF");
                (Sys.sigpoll, "SIGIO"); (Sys.sigsys, "SIGSYS");
              ]
            in
            match List.assoc_opt signal table with
            | Some name -> name
            | None when signal > 0 ->
                (* an OS signal with no Sys code arrives as its
                   positive number; name it from the Linux table *)
                let names =
                  [
                    "SIGHUP"; "SIGINT"; "SIGQUIT"; "SIGILL"; "SIGTRAP";
                    "SIGABRT"; "SIGBUS"; "SIGFPE"; "SIGKILL"; "SIGUSR1";
                    "SIGSEGV"; "SIGUSR2"; "SIGPIPE"; "SIGALRM"; "SIGTERM";
                    "SIGSTKFLT"; "SIGCHLD"; "SIGCONT"; "SIGSTOP";
                    "SIGTSTP"; "SIGTTIN"; "SIGTTOU"; "SIGURG"; "SIGXCPU";
                    "SIGXFSZ"; "SIGVTALRM"; "SIGPROF"; "SIGWINCH"; "SIGIO";
                    "SIGPWR"; "SIGSYS";
                  ]
                in
                (match List.nth_opt names (signal - 1) with
                 | Some name -> name
                 | None -> string_of_int signal)
            | None -> string_of_int signal
          in
          let result =
            try
              (* editor.split(" "): empty parts stay arguments *)
              let parts = String.split_on_char ' ' editor in
              let argv = Array.of_list (parts @ [ file ]) in
              (* editor.ts: cwd is used when it existsSync, not
                 only when it is a directory -- an existing file
                 (or an unsearchable directory) is handed to
                 spawn and fails there, rather than silently
                 falling back to the process cwd and opening the
                 editor anyway. A missing path (broken symlink
                 included) does fall back. *)
              let restore_cwd =
                match cwd with
                | Some dir when dir <> "" && Sys.file_exists dir ->
                    let here = Sys.getcwd () in
                    Sys.chdir dir;
                    Some here
                | _ -> None
              in
              let pid =
                try
                  Platform.Process.create_process_env argv.(0) argv
                    (Unix.environment ()) Unix.stdin Unix.stdout
                    Unix.stderr
                with exn ->
                  (match restore_cwd with
                   | Some here -> Sys.chdir here
                   | None -> ());
                  raise exn
              in
              (match restore_cwd with
               | Some here -> Sys.chdir here
               | None -> ());
              match Unix.waitpid [] pid with
              | _, Unix.WEXITED 0 ->
                  let ic = open_in_bin file in
                  let content =
                    really_input_string ic (in_channel_length ic)
                  in
                  close_in ic;
                  if content = "" then Ok None else Ok (Some content)
              | _, Unix.WEXITED code ->
                  Error (Printf.sprintf "Editor exited with code %d" code)
              | _, Unix.WSIGNALED signal ->
                  Error
                    (Printf.sprintf "Editor exited with signal %s"
                       (signal_name signal))
              | _, Unix.WSTOPPED signal ->
                  Error
                    (Printf.sprintf "Editor exited with signal %s"
                       (signal_name signal))
            with
            | Unix.Unix_error (error, _, _) ->
                Error (Unix.error_message error)
            | Sys_error message -> Error message
          in
          (try Sys.remove file with Sys_error _ -> ());
          resume ();
          result)

(* --- submit / clear --- *)

let reset_composer state =
  {
    state with
    text = "";
    cursor = 0;
    anchor = None;
    pasted = [];
    mentions = [];
    files = [];
    history_index = 0;
    draft = None;
    autocomplete = None;
    goal_col = None;
    (* resetComposer is input.clear(): undo must not resurrect a
       submitted/cleared prompt, and forgetRestoredSessionPrompt
       drops the redo record with it *)
    undo = [];
    redo = [];
    restored = [];
  }

let submit state =
  if state.autocomplete <> None then (state, Continue)
  else
    let trimmed = trim_unicode state.text in
    if trimmed = "" then (state, Continue)
    else if trimmed = "exit" || trimmed = "quit" || trimmed = ":q" then
      (state, Exit)
    else
      let entry =
        {
          text = state.text;
          mode = state.mode;
          pasted = state.pasted;
          mentions = state.mentions;
          files = state.files;
          raw = None;
        }
      in
      let text = expanded_text state in
      let state = append_history state entry in
      (* a submitted shell command returns to normal mode
         (submitInner setStore("mode", "normal")); resetComposer
         alone keeps the mode, as clearPrompt does *)
      ( { (reset_composer state) with mode = Normal },
        Submit { text; mode = entry.mode; files = entry.files } )

(* prompt.clear (ctrl+c): long drafts are kept in history first. *)
let clear_prompt state =
  (* clearPrompt: trimmed length (JS .length, UTF-16 units),
     pasted, files or agents retain the draft; a skill-only
     mention does not *)
  let keep =
    utf16_length (trim_unicode state.text) >= draft_retention_min_chars
    || state.pasted <> [] || state.files <> []
    || List.exists
         (fun (m : mention) -> m.kind = File || m.kind = Agent || m.kind = Reference)
         state.mentions
  in
  let state =
    if keep then
      append_history state
        {
          text = state.text;
          mode = state.mode;
          pasted = state.pasted;
          mentions = state.mentions;
          files = state.files;
          raw = None;
        }
    else state
  in
  reset_composer state

(* --- key step (config/keybind.ts input and prompt bindings) --- *)

type key =
  | Char of string
  | Enter (* input.submit return *)
  | Newline (* input.newline shift+return/ctrl+return/alt+return/ctrl+j *)
  | Left (* left, ctrl+b *)
  | Right (* right, ctrl+f *)
  | Up (* prompt.history.previous *)
  | Down (* prompt.history.next *)
  | Move_up (* input.move.up without history recall *)
  | Move_down (* input.move.down without history recall *)
  | Select_left
  | Select_right
  | Select_up
  | Select_down
  | Line_home (* ctrl+a *)
  | Line_end (* ctrl+e *)
  | Select_line_home
  | Select_line_end
  | Visual_line_home (* alt+a *)
  | Visual_line_end (* alt+e *)
  | Select_visual_line_home (* alt+shift+a *)
  | Select_visual_line_end (* alt+shift+e *)
  | Buffer_home
  | Buffer_end
  | Select_buffer_home (* shift+home *)
  | Select_buffer_end (* shift+end *)
  | Select_all (* super+a *)
  | Word_forward (* alt+f, alt+right, ctrl+right *)
  | Word_backward (* alt+b, alt+left, ctrl+left *)
  | Select_word_forward
  | Select_word_backward
  | Backspace (* backspace, shift+backspace *)
  | Delete (* delete, shift+delete; ctrl+d only when text non-empty *)
  | Delete_line (* ctrl+shift+d *)
  | Delete_to_line_end (* ctrl+k *)
  | Delete_to_line_start (* ctrl+u *)
  | Delete_word_forward (* alt+d, alt+delete, ctrl+delete *)
  | Delete_word_backward (* ctrl+w, ctrl+backspace, alt+backspace *)
  | Undo (* ctrl+-, super+z *)
  | Redo (* ctrl+., super+shift+z *)
  | Tab (* prompt.autocomplete.complete *)
  | Ctrl_p (* prompt.autocomplete.prev *)
  | Ctrl_n (* prompt.autocomplete.next *)
  | Escape (* prompt.autocomplete.hide / exit shell mode *)
  | Ctrl_c (* prompt.clear; empty shell exits shell mode *)
  | Ctrl_d
      (* prompt.autocomplete.destructive; only routed while a
         destructive (recent directory) row is selected *)
  | Paste of string
  | Editor (* prompt.editor <leader>e, slash /editor *)
  | Other

let move_to state cursor select =
  let anchor =
    if select then
      Some (Option.value state.anchor ~default:state.cursor)
    else None
  in
  { state with cursor; anchor; goal_col = None }

(* The textarea steps over a virtual extmark as one unit: Left
   from its end lands on its start, Right from its start on its
   end, Backspace at its end and Delete at its start remove the
   whole label (cli-rs parity extmark-chips: joined labels step
   and delete one at a time; extmark-step: Left crosses the
   paste label). Word movement/deletion is not atomic (ctrl+w
   leaves a label fragment, prompt-paste.test), so only the
   single-step and vertical keys consult the marks. *)
let step_left_target state =
  match
    List.filter
      (fun (start, stop) -> start < state.cursor && state.cursor <= stop)
      (chip_ranges state)
  with
  | [] ->
      if state.cursor > 0 then prev_grapheme state.text state.cursor else 0
  | ranges ->
      List.fold_left (fun acc (start, _) -> min acc start) state.cursor ranges

let step_right_target state =
  match
    List.filter
      (fun (start, stop) -> start <= state.cursor && state.cursor < stop)
      (chip_ranges state)
  with
  | [] ->
      if state.cursor < String.length state.text then
        next_grapheme state.text state.cursor
      else state.cursor
  | ranges ->
      List.fold_left (fun acc (_, stop) -> max acc stop) state.cursor ranges

(* The chip a Backspace at its end / Delete at its start removes
   whole; the outermost when marks share the edge. *)
let chip_ending_at state =
  match
    List.filter (fun (_, stop) -> stop = state.cursor) (chip_ranges state)
  with
  | [] -> None
  | ranges ->
      Some
        (List.fold_left
           (fun acc (start, _) -> min acc start)
           state.cursor ranges)

let chip_starting_at state =
  match
    List.filter (fun (start, _) -> start = state.cursor) (chip_ranges state)
  with
  | [] -> None
  | ranges ->
      Some
        (List.fold_left
           (fun acc (_, stop) -> max acc stop)
           state.cursor ranges)

(* /cxu-tips ghost suggestion: most recent history prompt with
   the current text as prefix, else a common phrase. Only at
   end of input, normal mode, no autocomplete popup, at least
   2 chars typed, single line. Returns the suffix to show. *)
let tips_common =
  [
    "Fix the failing tests";
    "Explain this codebase";
    "Review the changes and fix any issues";
    "Run the tests and fix failures";
    "Commit and push the changes";
    "修复失败的测试";
    "检查并修复这个问题";
    "继续刚才的任务";
    "打包发小版本";
    "核实并修复";
  ]

let tips_suggestion state =
  if
    (not state.tips) || state.mode <> Normal
    || state.autocomplete <> None
    || state.cursor <> String.length state.text
    || String.length state.text < 2
    || String.contains state.text '\n'
    || String.starts_with ~prefix:"/" state.text
  then None
  else
    let prefix = state.text in
    let matches s =
      String.length s > String.length prefix
      && String.sub s 0 (String.length prefix) = prefix
    in
    let from_history =
      List.rev state.history
      |> List.find_map (fun (e : history_entry) ->
             if matches e.text then Some e.text else None)
    in
    let full =
      match from_history with
      | Some _ as hit -> hit
      | None -> List.find_opt matches tips_common
    in
    Option.map
      (fun s ->
        String.sub s (String.length prefix)
          (String.length s - String.length prefix))
      full

(* Slash argument ghost text (user 2026-12-30): typing a
   command that takes arguments shows its options in grey
   after the cursor, IME-style; Tab/Right accepts the first
   (state-relevant) option. Always on, unlike /cxu-tips.
   Returns (display, accept). *)
let slash_arg_options state name args =
  let has flag = List.mem flag state.hint_state in
  let on_off_status on_flag =
    if has on_flag then [ "off"; "status"; "on" ]
    else [ "on"; "status"; "off" ]
  in
  match (name, args) with
  | "goal", [] ->
      if has "goal:paused" then [ "resume"; "pause"; "clear"; "<objective>" ]
      else if has "goal:active" then [ "pause"; "clear"; "resume" ]
      else [ "<objective>"; "pause"; "resume"; "clear" ]
  | "update", [] ->
      (* state-aware (user 2027-01-02: /update had no visible
         parameter hint): a recorded newer release puts the
         install action first, up-to-date / never-checked puts
         check first so Tab/Right never starts an install the
         user did not ask for *)
      if has "update:available" then
        [ "all"; "main"; "plugins"; "check"; "plugin"; "status"; "cancel" ]
      else
        [ "check"; "all"; "main"; "plugins"; "plugin"; "status"; "cancel" ]
  | "update", [ "main" ] -> [ "<version>" ]
  | "update", [ "plugin" ] ->
      [ "cxu"; "cxu-savmtool"; "cxu-web"; "swarm"; "savm-safe";
        "priten-rule"; "openairouter" ]
  | "memory", [] -> on_off_status "memory:on"
  | "fps", [] -> on_off_status "fps:on"
  | "cd", [] -> [ "<path>" ]
  | "rename", [] -> [ "<title>" ]
  | ("btw" | "side"), [] -> [ "<question>" ]
  | "review", [] -> [ "commit"; "branch"; "pr" ]
  | "automation", [] -> [ "list"; "pause"; "resume"; "delete" ]
  | "cxu-web", [] -> [ "on"; "off"; "status"; "url" ]
  | ("priten-rule" | "priten-auto"), [] -> [ "on"; "off"; "status" ]
  | "cxu-save", [] -> [ "on"; "off"; "status"; "limit"; "rotate" ]
  | "cxu-save", [ "limit" ] -> [ "<n>"; "off" ]
  | "cxu-save", [ "rotate" ] -> [ "on"; "off" ]
  | "savm-safe", [] -> [ "on"; "off"; "status" ]
  | "cxu-savmtool", [] -> [ "on"; "off"; "status" ]
  | "cxu-logo", [] -> [ "on"; "off"; "status"; "set"; "badge"; "badge-pos" ]
  | "cxu-logo", [ "set" ] -> [ "<words>" ]
  | "cxu-logo", [ "badge" ] -> [ "<text>" ]
  | "cxu-logo", [ "badge-pos" ] -> [ "last"; "middle"; "first"; "bottom" ]
  | "cxu-tips", [] -> [ "on"; "off"; "status" ]
  | "cxu-replay", [] -> [ "status"; "start"; "stop"; "on"; "off" ]
  | "cxu-access", [] ->
      [ "readonlyAsk"; "workspaceAsk"; "fullAsk"; "dangerBypass"; "status" ]
  | "cxu-lang", [] -> [ "<language>" ]
  | "cxu-theme", [] -> [ "<theme>" ]
  | "cxu-share", [] -> [ "export"; "import" ]
  | "swarm-threads", [] -> [ "<n>" ]
  | _ when String.starts_with ~prefix:"cxu-relay-" name && args = [] ->
      [ "on"; "off"; "status" ]
  | _ -> []

let slash_ghost state =
  if
    state.mode <> Normal
    || (state.autocomplete <> None
        && String.contains state.text ' ')
    || state.cursor <> String.length state.text
    || String.contains state.text '\n'
    || not (String.starts_with ~prefix:"/" state.text)
  then None
  else
    let body = String.sub state.text 1 (String.length state.text - 1) in
    let parts = String.split_on_char ' ' body in
    match parts with
    | [] -> None
    | name :: rest ->
        (* rest: completed args + current partial (last) *)
        let trailing_space =
          String.length body > 0 && body.[String.length body - 1] = ' '
        in
        let args, partial =
          if rest = [] then ([], None)
          else if trailing_space then
            (List.filter (fun s -> s <> "") rest, Some "")
          else
            let rec split acc = function
              | [ last ] -> (List.rev acc, Some last)
              | x :: xs -> split (x :: acc) xs
              | [] -> (List.rev acc, None)
            in
            split [] rest
        in
        let options = slash_arg_options state name args in
        if options = [] then None
        else
          let partial = Option.value partial ~default:"" in
          let matches =
            List.filter
              (fun o ->
                String.starts_with ~prefix:partial o
                && o <> partial)
              options
          in
          (match matches with
           | [] -> None
           | first :: others ->
               let suffix =
                 String.sub first (String.length partial)
                   (String.length first - String.length partial)
               in
               let accept =
                 if String.starts_with ~prefix:"<" first then ""
                 else if rest = [] then " " ^ first
                 else suffix
               in
               let lead = if rest = [] then " " else "" in
               let display =
                 lead ^ suffix
                 ^ (match others with
                    | [] -> ""
                    | _ -> "|" ^ String.concat "|" others)
               in
               Some (display, accept))

let ghost_suggestion state =
  match slash_ghost state with
  | Some _ as hit -> hit
  | None ->
      Option.map (fun suffix -> (suffix, suffix)) (tips_suggestion state)


let step state key =
  (* Autocomplete layer claims its keys first. *)
  match (state.autocomplete, key) with
  | Some _, (Up | Ctrl_p) -> (autocomplete_move state (-1), Continue)
  | Some _, (Down | Ctrl_n) -> (autocomplete_move state 1, Continue)
  | Some _, Escape -> (autocomplete_hide state false, Continue)
  | Some _, Enter -> autocomplete_select state
  | Some _, Tab -> autocomplete_complete state
  | Some _, Ctrl_c -> (autocomplete_hide state true, Continue)
  | Some _, Ctrl_d -> autocomplete_destructive state
  | _ -> (
      match key with
      | Char "!" when state.text = "" && state.cursor = 0 && state.mode = Normal ->
          ({ state with mode = Shell }, Continue)
      | Char text -> (insert_text state text, Continue)
      | Paste text -> (paste state text, Continue)
      | Enter -> submit state
      | Newline -> (insert_text state "\n", Continue)
      | Editor -> (state, Open_editor (expanded_text state))
      | Escape ->
          if state.mode = Shell then ({ state with mode = Normal }, Continue)
          else (state, Continue)
      | Ctrl_c ->
          if state.mode = Shell && state.text = "" then
            ({ state with mode = Normal }, Continue)
          else if state.text <> "" then (clear_prompt state, Continue)
          else (state, Continue)
      | Left -> (
          match selection_range state with
          | Some (a, _) -> (move_to state a false, Continue)
          | None -> (move_to state (step_left_target state) false, Continue))
      | Right -> (
          match selection_range state with
          | Some (_, b) -> (move_to state b false, Continue)
          | None -> (
              (* Right at end accepts slash ghost (user 2026-12-30) *)
              match ghost_suggestion state with
              | Some (_, accept)
                when accept <> ""
                     && state.cursor = String.length state.text ->
                  (insert_text state accept, Continue)
              | _ -> (move_to state (step_right_target state) false, Continue)))
      | Select_left ->
          (move_to state (step_left_target state) true, Continue)
      | Select_right ->
          (move_to state (step_right_target state) true, Continue)
      | Up -> (history_previous state, Continue)
      | Down -> (history_next state, Continue)
      | Move_up -> (move_up_cursor state, Continue)
      | Move_down -> (move_down_cursor state, Continue)
      | Select_up ->
          (* input.select.up is a textarea move only; history
             recall is prompt.history.previous (plain up) *)
          let index = visual_row_index state state.cursor in
          if index = 0 then (move_to state 0 true, Continue)
          else
            let col =
              Option.value state.goal_col
                ~default:(visual_col state state.cursor)
            in
            let rs, re = List.nth (visual_rows state) (index - 1) in
            let moved =
              move_to state
                (snap_vertical state (-1)
                   (offset_at_visual_col state rs re col))
                true
            in
            ({ moved with goal_col = Some col }, Continue)
      | Select_down ->
          let rows = visual_rows state in
          let index = visual_row_index state state.cursor in
          if index >= List.length rows - 1 then
            (move_to state (String.length state.text) true, Continue)
          else
            let col =
              Option.value state.goal_col
                ~default:(visual_col state state.cursor)
            in
            let rs, re = List.nth rows (index + 1) in
            let moved =
              move_to state
                (snap_vertical state 1
                   (offset_at_visual_col state rs re col))
                true
            in
            ({ moved with goal_col = Some col }, Continue)
      | Line_home -> (move_to state (line_start state.text state.cursor) false, Continue)
      | Line_end -> (move_to state (line_end state.text state.cursor) false, Continue)
      | Select_line_home ->
          (move_to state (line_start state.text state.cursor) true, Continue)
      | Select_line_end ->
          (move_to state (line_end state.text state.cursor) true, Continue)
      | Visual_line_home ->
          let start, _ = visual_row state state.cursor in
          (move_to state start false, Continue)
      | Visual_line_end ->
          let _, stop = visual_row state state.cursor in
          (move_to state stop false, Continue)
      | Select_visual_line_home ->
          let start, _ = visual_row state state.cursor in
          (move_to state start true, Continue)
      | Select_visual_line_end ->
          let _, stop = visual_row state state.cursor in
          (move_to state stop true, Continue)
      | Buffer_home -> (move_to state 0 false, Continue)
      | Buffer_end -> (move_to state (String.length state.text) false, Continue)
      | Select_buffer_home -> (move_to state 0 true, Continue)
      | Select_buffer_end ->
          (move_to state (String.length state.text) true, Continue)
      | Select_all ->
          ({ state with anchor = Some 0; cursor = String.length state.text }, Continue)
      | Word_forward ->
          (move_to state (word_forward state.text state.cursor) false, Continue)
      | Word_backward ->
          (move_to state (word_backward state.text state.cursor) false, Continue)
      | Select_word_forward ->
          (move_to state (word_forward state.text state.cursor) true, Continue)
      | Select_word_backward ->
          (move_to state (word_backward state.text state.cursor) true, Continue)
      | Backspace ->
          if state.mode = Shell && state.cursor = 0
          then ({ state with mode = Normal }, Continue)
          else
            let state =
              match selection_range state with
              | Some (a, b) -> delete_range state a b
              | None -> (
                  match chip_ending_at state with
                  | Some start -> delete_range state start state.cursor
                  | None ->
                      if state.cursor > 0 then
                        delete_range state
                          (prev_grapheme state.text state.cursor)
                          state.cursor
                      else state)
            in
            (state, Continue)
      | Delete ->
          let state =
            match selection_range state with
            | Some (a, b) -> delete_range state a b
            | None -> (
                match chip_starting_at state with
                | Some stop -> delete_range state state.cursor stop
                | None ->
                    if state.cursor < String.length state.text then
                      delete_range state state.cursor
                        (next_grapheme state.text state.cursor)
                    else state)
          in
          (state, Continue)
      | Delete_line -> (
          match selection_range state with
          | Some (a, b) -> (delete_range state a b, Continue)
          | None ->
              let a = line_start state.text state.cursor in
              let b = line_end state.text state.cursor in
              let b = if b < String.length state.text then b + 1 else b in
              let a = if b = String.length state.text && a > 0 then a - 1 else a in
              (delete_range state a b, Continue))
      | Delete_to_line_end -> (
          match selection_range state with
          | Some (a, b) -> (delete_range state a b, Continue)
          | None ->
              (delete_range state state.cursor (line_end state.text state.cursor), Continue))
      | Delete_to_line_start -> (
          match selection_range state with
          | Some (a, b) -> (delete_range state a b, Continue)
          | None ->
              (delete_range state (line_start state.text state.cursor) state.cursor, Continue))
      | Delete_word_forward -> (
          match selection_range state with
          | Some (a, b) -> (delete_range state a b, Continue)
          | None ->
              (delete_range state state.cursor (word_forward state.text state.cursor), Continue))
      | Delete_word_backward -> (
          match selection_range state with
          | Some (a, b) -> (delete_range state a b, Continue)
          | None ->
              (delete_range state (word_backward state.text state.cursor) state.cursor, Continue))
      | Undo -> (
          match state.undo with
          | [] -> (state, Continue)
          | snap :: undo ->
              ( {
                  state with
                  text = snap.snap_text;
                  cursor = snap.snap_cursor;
                  (* undo/redo fire onContentChange too: the sync
                     rebuilds from extmarks, so a mentionless
                     agent/skill or empty-label pasted part the
                     edit dropped does not come back with the
                     text; mentionless files ride along *)
                  pasted =
                    List.filter
                      (fun (p : pasted) -> p.label <> "")
                      snap.snap_pasted;
                  mentions =
                    List.filter sync_keeps_mention snap.snap_mentions;
                  files = snap.snap_files;
                  anchor = None;
                  undo;
                  redo = snapshot_of state :: state.redo;
                  autocomplete = None;
                  goal_col = None;
                },
                Continue ))
      | Redo -> (
          match state.redo with
          | [] -> (state, Continue)
          | snap :: redo ->
              ( {
                  state with
                  text = snap.snap_text;
                  cursor = snap.snap_cursor;
                  (* undo/redo fire onContentChange too: the sync
                     rebuilds from extmarks, so a mentionless
                     agent/skill or empty-label pasted part the
                     edit dropped does not come back with the
                     text; mentionless files ride along *)
                  pasted =
                    List.filter
                      (fun (p : pasted) -> p.label <> "")
                      snap.snap_pasted;
                  mentions =
                    List.filter sync_keeps_mention snap.snap_mentions;
                  files = snap.snap_files;
                  anchor = None;
                  redo;
                  undo = snapshot_of state :: state.undo;
                  autocomplete = None;
                  goal_col = None;
                },
                Continue ))
      | Ctrl_d ->
          (* input.delete ctrl+d when no destructive row claimed it *)
          let state =
            match selection_range state with
            | Some (a, b) -> delete_range state a b
            | None -> (
                match chip_starting_at state with
                | Some stop -> delete_range state state.cursor stop
                | None ->
                    if state.cursor < String.length state.text then
                      delete_range state state.cursor
                        (next_grapheme state.text state.cursor)
                    else state)
          in
          (state, Continue)
      | Tab -> (
          match ghost_suggestion state with
          | Some (_, accept) when accept <> "" ->
              (insert_text state accept, Continue)
          | _ -> (state, Continue))
      | Ctrl_p | Ctrl_n | Other -> (state, Continue))

(* After a text-changing key the caller refreshes autocomplete with fresh
   candidates (Autocomplete.onInput); this is the combined convenience. *)
let step_with_candidates state candidates key =
  let before_ac = state.autocomplete in
  let before_text = state.text in
  let state, action = step state key in
  (* select()/complete() recheck completion on the new text
     (on_input after the edit): "/cd " opens directory
     completion, a mention picked before a following space
     reopens its list. select() hides first, so a reopened list
     is a fresh show and expandDirectory resets the selection
     explicitly: Enter/Tab never restore the pre-select
     selection. Undo/redo edits fire on_change while the popup
     stays visible, so a same-search undo keeps its selection. *)
  let recheck state =
    let state = refresh_autocomplete state candidates in
    match (before_ac, state.autocomplete) with
    | Some old, Some ac
      when old.mode = ac.mode && old.index = ac.index
           && old.query = ac.query ->
        {
          state with
          autocomplete =
            Some
              {
                ac with
                selected =
                  min old.selected (max 0 (List.length ac.options - 1));
              };
        }
    | _ -> state
  in
  let state =
    match key with
    | Char _ | Backspace | Delete | Delete_word_backward | Delete_word_forward
    | Delete_line | Delete_to_line_end | Delete_to_line_start | Newline
    | Paste _ ->
        refresh_autocomplete state candidates
    | Ctrl_d when before_ac <> None -> (
        match action with
        | Remove_directory_recent directory ->
            (* triggerDestructive removes the recent and the options
               memo recomputes (cli-rs destructive refreshes): a
               searched directory the recent had deduped away comes
               back as its own row in searched order, and duplicate
               recent rows all go. The selection clamp against the
               old length already happened in
               autocomplete_destructive; the same-search refresh
               keeps it, clamped to the new list. *)
            refresh_autocomplete state
              {
                candidates with
                directory_recents =
                  List.filter
                    (fun recent -> recent <> directory)
                    candidates.directory_recents;
              }
        | _ -> state)
    | (Enter | Tab) when before_ac <> None && action = Continue ->
        refresh_autocomplete state candidates
    | (Undo | Redo) when state.text <> before_text ->
        (* hide() sets no dismissedValue in the original (only a
           directory select does, and any different value on the
           way here already cleared that), so an undo/redo landing
           back on the escape-hidden text reopens the popup *)
        recheck { state with dismissed = None }
    | _ -> state
  in
  (state, action)

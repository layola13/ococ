(* routes/session/find.ts (2.6.6): plain case-insensitive text
   over the loaded prompts, assistant text parts and compaction
   summaries -- not reasoning or tool output. Counts are what
   markdown shows (find-view.tsx useFindHighlight reports the
   shown count back): a query that only matches concealed
   markup (fence info strings, markers) does not count, text
   the source splits but the render joins does, and rendering
   decorations the reader sees -- list bullets, the visible
   link target in "label (url)" -- are shown text and count.
   The app layer supplies the shown count per markdown part;
   a part with no shown count (user prompt, source mode) counts
   its source. Matching is the original's giu regex: Unicode
   simple case folding per code point (Unicode_norm.case_fold),
   so ß matches ẞ but not "ss" and İ matches only itself. *)

type part = {
  message_id : string;
  part_id : string;
  text : string;
  markdown : bool; (* rendered through markdown (assistant/compaction) *)
}

type match_ = { message_id : string; part_id : string; occurrence : int }

(* JS String.prototype.trim: Unicode white space, not just
   ASCII (findParts/findPattern trim with it). Byte offsets of
   the kept span are preserved; invalid bytes decode as U+FFFD
   and are kept. *)
let trim text =
  let n = String.length text in
  let rec first i =
    if i >= n then n
    else
      let cp, step = Tui_util.decode text i in
      if Fuzzy.is_js_whitespace cp then first (i + step) else i
  in
  let start = first 0 in
  let rec last i stop =
    if i >= n then stop
    else
      let cp, step = Tui_util.decode text i in
      last (i + step) (if Fuzzy.is_js_whitespace cp then stop else i + step)
  in
  let stop = last start start in
  if start = 0 && stop = n then text else String.sub text start (stop - start)

(* findParts: user prompt and compaction summary are the
   "message" part; assistant text parts are "text:<ordinal>"
   (rows.ts partID scheme). Compaction text is the trimmed
   summary, or the error of a failed compaction that was not
   cancelled (CompactionMessage renders exactly that). *)
let parts_of_messages messages =
  (* findParts walks the session rows, and rows.ts
     reduceSessionRows moves a running compaction after every
     non-pending message, so its summary is searched in that
     position, not where it was admitted. *)
  let messages =
    let running = function
      | Message.Compaction { status = Message.Compaction_running _; _ } ->
          true
      | _ -> false
    in
    let rec ordered seen = function
      | [] -> true
      | message :: rest ->
          if running message then ordered true rest
          else (not seen) && ordered seen rest
    in
    if ordered false messages then messages
    else
      let rest, pending =
        List.fold_left
          (fun (rest, pending) message ->
            if running message then (rest, message :: pending)
            else (message :: rest, pending))
          ([], []) messages
      in
      List.rev_append rest (List.rev pending)
  in
  List.concat_map
    (fun message ->
      match message with
      | Message.User { base; text; _ } ->
          if text = "" then []
          else
            [
              {
                message_id = base.id;
                part_id = "message";
                text;
                markdown = false;
              };
            ]
      | Message.Compaction { base; status; _ } ->
          (* find.ts findParts: status !== "failed" searches the
             summary, so a running compaction's partial summary
             (which CompactionMessage streams on screen) is
             searchable too; cli-rs find.rs excludes it, but the
             TS TUI is the shipped surface (par444).  A failure
             searches its error unless it was cancelled. *)
          let text =
            trim
              (match status with
               | Message.Compaction_running { summary } -> summary
               | Message.Compaction_completed { summary; _ } -> summary
               | Message.Compaction_failed { error; _ } ->
                   if error.type_ = "aborted" then "" else error.message)
          in
          if text = "" then []
          else
            [
              {
                message_id = base.id;
                part_id = "message";
                text;
                markdown = true;
              };
            ]
      | Message.Assistant { base; content; _ } ->
          let _, parts =
            List.fold_left
              (fun (ordinal, acc) part ->
                match part with
                | Message.Text { text; _ } ->
                    (* find.rs: a text part that trims to nothing
                       is not a searchable part (its ordinal still
                       counts for the parts after it) *)
                    let text = trim text in
                    ( ordinal + 1,
                      if text = "" then acc
                      else
                        {
                          message_id = base.id;
                          part_id = "text:" ^ string_of_int ordinal;
                          text;
                          markdown = true;
                        }
                        :: acc )
                | _ -> (ordinal, acc))
              (0, []) content
          in
          List.rev parts
      | _ -> [])
    messages

(* findPattern: surrounding whitespace ignored, empty query is no
   pattern. Returns the normalized needle so queries differing
   only in case/whitespace compare equal and keep the current
   match (searchFind): each code point is lowercased
   (Unicode_norm.lowercase_simple), except a character whose
   lowercase form is longer stays as typed -- İ stays İ and
   the i flag folds case. This is
   pattern identity, not folding: Σ and ς normalize differently
   (σ vs ς) even though they match the same text. *)
let pattern query =
  let text = trim query in
  if text = "" then None
  else
    let buf = Buffer.create (String.length text) in
    List.iter
      (fun cp -> Fuzzy.encode_cp buf (Unicode_norm.lowercase_simple cp))
      (Fuzzy.codepoints text);
    Some (Buffer.contents buf)

(* findRanges: non-overlapping occurrences, byte offsets.
   Code points compare by Unicode simple case folding, the
   giu regex semantics: the needle is already lowercased by
   [pattern], the text is not, and both sides fold. *)
let ranges text needle =
  match needle with
  | None -> []
  | Some needle ->
      let needle =
        Array.of_list
          (List.map Unicode_norm.case_fold (Fuzzy.codepoints needle))
      in
      let m = Array.length needle in
      if m = 0 then []
      else
        (* decoded text: folded code point + byte span *)
        let cells = ref [] in
        let rec decode i =
          if i < String.length text then begin
            let cp, step = Tui_util.decode text i in
            cells := (Unicode_norm.case_fold cp, i, i + step) :: !cells;
            decode (i + step)
          end
        in
        decode 0;
        let cells = Array.of_list (List.rev !cells) in
        let n = Array.length cells in
        if m > n then []
        else
          let matches_at i =
            let rec go j =
              j = m
              || (let cp, _, _ = cells.(i + j) in
                  cp = needle.(j) && go (j + 1))
            in
            go 0
          in
          let rec go i acc =
            if i + m > n then List.rev acc
            else if matches_at i then
              let _, start, _ = cells.(i) in
              let _, _, stop = cells.(i + m - 1) in
              go (i + m) ((start, stop) :: acc)
            else go (i + 1) acc
          in
          go 0 []

let count_in text needle = List.length (ranges text needle)

(* findMatches: every part's occurrences in transcript order, as
   many as [shown] says it displays; a part that has not
   reported a shown count counts its source. *)
let matches_of_parts ?(shown = fun _ -> None) parts needle =
  match needle with
  | None -> []
  | Some _ ->
      List.concat_map
        (fun (part : part) ->
          let count =
            match shown part with
            | Some count -> max 0 count
            | None -> List.length (ranges part.text needle)
          in
          List.init count (fun occurrence ->
              {
                message_id = part.message_id;
                part_id = part.part_id;
                occurrence;
              }))
        parts

let matches ?shown messages query =
  matches_of_parts ?shown (parts_of_messages messages) (pattern query)

let same_match a b =
  match (a, b) with
  | Some a, Some b ->
      a.message_id = b.message_id && a.part_id = b.part_id
      && a.occurrence = b.occurrence
  | _ -> false

(* Per-message match totals (CompactionMessage's "N matches"
   badge reads ctx.find.matches(messageID)). *)
let counts matches =
  List.fold_left
    (fun acc (m : match_) ->
      match List.assoc_opt m.message_id acc with
      | Some n ->
          List.map
            (fun (id, count) ->
              if id = m.message_id then (id, n + 1) else (id, count))
            acc
      | None -> acc @ [ (m.message_id, 1) ])
    [] matches

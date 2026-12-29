(* priten auto-follow-up （自动追问， user 2026-12-29, after
   0.1.214): every [interval] completed assistant rounds
   (default 5) a custom model the user picks generates one
   follow-up question from the recent context, sent as a
   labelled user message the main model answers normally.
   Default off, per session, never persisted: this state
   lives in host memory keyed by session id (cli context);
   closing/deleting the session, a restart, or a new session
   starts off with zero count.

   Cost shape (shown in the panel): generation is one side
   call to the chosen (cheap) model; the answer is a normal
   main-model turn. Enabling is probe-gated in the plugin
   panel like /cxu-save; the model name is unrestricted.

   Counting caliber: the host records one round per
   completed assistant turn (stream_turn_depth success).
   Error/interrupted rounds never reach [record_turn];
   compaction summaries are side calls, not turns, and never
   count. Guardrails: manual input pending or an interrupt
   pauses the round ([pause]), generation failure sends
   nothing ([fail]), a duplicate question sends nothing
   ([accept] refuses), and consecutive auto follow-ups
   without a manual round are capped ([Capped]). Every
   guardrail resets the cycle count so the next trigger is
   a full interval away -- no retry burn every round. *)

type turn_kind = Manual | Auto | Synthetic

type decision = Off | Counted | Due | Capped

type state = {
  mutable enabled : bool;
  mutable model : (string * string) option; (* provider, model *)
  mutable interval : int;
  mutable max_consecutive : int;
  mutable count : int; (* completed rounds in this cycle *)
  mutable consecutive : int; (* auto follow-ups since last manual *)
  mutable generating : bool; (* a due round is claimed *)
  mutable questions : string list; (* sent, newest first, capped *)
  mutable note : string; (* last guardrail/status note *)
}

let default_interval = 5
let default_max_consecutive = 3
let label = "[priten 自动追问]"

let create () =
  {
    enabled = false;
    model = None;
    interval = default_interval;
    max_consecutive = default_max_consecutive;
    count = 0;
    consecutive = 0;
    generating = false;
    questions = [];
    note = "";
  }

let valid_interval n = n >= 1 && n <= 100
let valid_max_consecutive n = n >= 1 && n <= 20

let enable state ~provider ~model ~interval ~max_consecutive =
  state.enabled <- true;
  state.model <- Some (provider, model);
  if valid_interval interval then state.interval <- interval;
  if valid_max_consecutive max_consecutive then
    state.max_consecutive <- max_consecutive;
  state.count <- 0;
  state.consecutive <- 0;
  state.generating <- false;
  state.note <- ""

let disable state =
  state.enabled <- false;
  state.model <- None;
  state.count <- 0;
  state.consecutive <- 0;
  state.generating <- false;
  state.questions <- [];
  state.note <- ""

let set_interval state n =
  if valid_interval n then begin
    state.interval <- n;
    if state.count > n then state.count <- n
  end

let set_max_consecutive state n =
  if valid_max_consecutive n then state.max_consecutive <- n

(* One completed assistant round. A manual round resets the
   consecutive-auto streak; auto and synthetic rounds count
   toward the next interval without resetting it. *)
let record_turn state kind =
  if not state.enabled then Off
  else begin
    (match kind with Manual -> state.consecutive <- 0 | _ -> ());
    state.count <- state.count + 1;
    if state.count < state.interval then Counted
    else if state.consecutive >= state.max_consecutive then begin
      state.count <- 0;
      state.note <-
        Printf.sprintf
          "consecutive auto follow-up cap reached (%d); waiting \
           for a manual round"
          state.max_consecutive;
      Capped
    end
    else Due
  end

(* Claim a due round for generation; exactly one claimant.
   The claim is released by [accept]/[fail]/[pause]. *)
let claim_due state =
  if
    state.enabled && (not state.generating)
    && state.count >= state.interval
  then begin
    state.generating <- true;
    true
  end
  else false

let end_cycle state note =
  state.count <- 0;
  state.generating <- false;
  state.note <- note

(* Manual input pending / user interrupt: pause this round. *)
let pause state reason = end_cycle state ("paused: " ^ reason)

(* Generation failed: send nothing. *)
let fail state reason = end_cycle state ("generation failed: " ^ reason)

(* Normalization for duplicate detection: trim, collapse
   whitespace, ASCII-lowercase, strip trailing question
   punctuation (ASCII and full-width). *)
let normalize question =
  let buf = Buffer.create (String.length question) in
  let pending_space = ref false in
  String.iter
    (fun c ->
      if c = ' ' || c = '\t' || c = '\n' || c = '\r' then
        pending_space := Buffer.length buf > 0
      else begin
        if !pending_space then Buffer.add_char buf ' ';
        pending_space := false;
        Buffer.add_char buf (Char.lowercase_ascii c)
      end)
    question;
  let text = Buffer.contents buf in
  let rec strip text =
    let n = String.length text in
    if n = 0 then text
    else if List.mem text.[n - 1] [ '?'; '.'; '!'; ' ' ] then
      strip (String.sub text 0 (n - 1))
    else if
      n >= 3
      && (String.sub text (n - 3) 3 = "？"
         || String.sub text (n - 3) 3 = "。"
         || String.sub text (n - 3) 3 = "！")
    then strip (String.sub text 0 (n - 3))
    else text
  in
  strip text

let is_duplicate state question =
  let normalized = normalize question in
  normalized = ""
  || List.exists
       (fun sent -> normalize sent = normalized)
       state.questions

(* Accept a generated question for sending. A duplicate is
   refused (nothing sent) and ends the cycle. *)
let accept state question =
  if is_duplicate state question then begin
    end_cycle state "duplicate question not sent";
    false
  end
  else begin
    state.questions <-
      question
      :: (let rec take n = function
            | [] -> []
            | _ :: _ when n <= 0 -> []
            | x :: rest -> x :: take (n - 1) rest
          in
          take 19 state.questions);
    state.consecutive <- state.consecutive + 1;
    end_cycle state "";
    true
  end

let wrap question = label ^ " " ^ question

let is_auto_text text =
  let text = String.trim text in
  String.length text >= String.length label
  && String.sub text 0 (String.length label) = label

(* Recent-context excerpt for the generation side call:
   newest turns last, each turn clipped, whole excerpt
   capped -- the cheap model never receives the full
   history. [turns] is oldest-first (role, text). *)
let excerpt_of_turns turns =
  let clip text limit =
    if String.length text <= limit then text
    else String.sub text 0 limit ^ "…"
  in
  let recent =
    let rec take n acc = function
      | [] -> acc
      | _ when n <= 0 -> acc
      | turn :: rest -> take (n - 1) (turn :: acc) rest
    in
    take 12 [] (List.rev turns)
  in
  let lines =
    List.map
      (fun (role, text) -> role ^ ": " ^ clip (String.trim text) 800)
      recent
  in
  let excerpt = String.concat "\n" lines in
  if String.length excerpt <= 6000 then excerpt
  else
    (* keep the tail: the newest context matters most *)
    "…"
    ^ String.sub excerpt
        (String.length excerpt - 5997)
        5997

let generation_prompt ~context =
  "priten auto-follow-up: based on the recent conversation \
   below, write exactly one follow-up question the user \
   would plausibly ask next to move the work forward. Ask \
   about the most useful next step, an unverified assumption, \
   or an edge case -- whichever matters most. Reply with the \
   question only, in the same language as the conversation, \
   one line, no preamble, no numbering, no quotes.\n\n\
   Recent conversation:\n" ^ context

(* Clean a generated reply into one question line: first
   non-empty line, label/quotes/numbering stripped. [None]
   when nothing usable remains (treated as failure). *)
let clean_question raw =
  let lines = String.split_on_char '\n' raw in
  let first =
    List.find_map
      (fun line ->
        let line = String.trim line in
        if line = "" then None else Some line)
      lines
  in
  match first with
  | None -> None
  | Some line ->
      let line =
        if is_auto_text line then
          String.trim
            (String.sub line (String.length label)
               (String.length line - String.length label))
        else line
      in
      let strip_prefix_numbering line =
        let n = String.length line in
        let rec digits i =
          if i < n && line.[i] >= '0' && line.[i] <= '9' then
            digits (i + 1)
          else i
        in
        let at = digits 0 in
        if
          at > 0 && at + 1 < n
          && (line.[at] = '.' || line.[at] = ')')
        then String.trim (String.sub line (at + 1) (n - at - 1))
        else line
      in
      let line = strip_prefix_numbering line in
      let unquote line =
        let n = String.length line in
        if
          n >= 2
          && ((line.[0] = '"' && line.[n - 1] = '"')
             || (line.[0] = '\'' && line.[n - 1] = '\''))
        then String.trim (String.sub line 1 (n - 2))
        else line
      in
      let line = unquote line in
      if line = "" then None
      else if String.length line > 500 then
        Some (String.sub line 0 500)
      else Some line

(* TUI message rendering mirroring opencode's session transcript.
   Evidence (original source read as plain text only):
   - routes/session/message-parts.tsx: ReasoningPart/TextPart/
     InlineToolRow (paddingLeft 3, INLINE_TOOL_ICON_WIDTH 2),
     reasoning header Thinking/Thought, [REDACTED] stripping.
   - routes/session/index.tsx: UserMessage (left SplitBorder "┃",
     background.raised.base, padding 1/2, skill/file chips),
     AssistantFooter (Titlecase agent, " · model", " · duration",
     " · interrupted", "Error: ..."), SessionSwitchMessageV2,
     SessionNoticeMessageV2, ToolPart dispatch and per-tool
     icon/pending/label wording, BlockTool, Shell/Write/Edit blocks.
   - component/spinner.tsx + spinner-frames.ts: braille frames,
     80ms interval, animations-off fallback "⋯".
   - component/patch-diff.tsx + Edit: unified/split (auto split
     when width > 120), hunk headers, diff theme tokens.
   - component/prompt/index.tsx: esc interrupt hint, armed state
     "again to interrupt" (second esc within 5s interrupts).
   - context/local.tsx: agent color = categorical scale step 400
     (new designs) by visible-agent index; context/thinking.ts
     reasoningSummary; util/duration.ts Locale.duration.
   Rendering is pure lines so it is testable without a terminal;
   [color:false] yields the plain visible text. *)

type thinking_mode = Show | Hide
type markdown_mode = Rendered | Source

(* config session.verbosity (grouping/session.ts Verbosity):
   low wraps every run of tools/thoughts in one activity summary,
   medium shows exploration/reasoning/instruction groups folded,
   high opens exploration/instruction groups by default.
   Default low (defaultVerbosity). *)
type verbosity = Low | Medium | High

(* config session.grouping: auto groups exploration tools
   (read/glob/grep/webfetch/websearch), none shows them
   individually. Default auto (grouping !== "none"). *)
type grouping_mode = Grouping_auto | Grouping_none

(* config debug.turn_tokens (rows.ts turnTokens +
   routes/session/index.tsx TurnTokenUsage): off by default,
   true shows the per-turn token row, "verbose" also lists
   each tool-call step's tools when expanded. *)
type turn_tokens_mode = Turn_tokens_off | Turn_tokens_on | Turn_tokens_verbose

let turn_tokens_of_string = function
  | "verbose" -> Turn_tokens_verbose
  | "on" | "true" -> Turn_tokens_on
  | _ -> Turn_tokens_off

let string_of_turn_tokens = function
  | Turn_tokens_off -> "off"
  | Turn_tokens_on -> "on"
  | Turn_tokens_verbose -> "verbose"

let verbosity_of_string = function
  | "medium" -> Medium
  | "high" -> High
  | _ -> Low

let string_of_verbosity = function
  | Low -> "low"
  | Medium -> "medium"
  | High -> "high"
type diff_view = Auto | Unified | Split
(* config diffs.wrap (config/index.tsx): "word" default, "none" truncates *)
type diff_wrap = Wrap_word | Wrap_none

(* component/spinner-frames.ts, verbatim; interval 80ms. *)
let spinner_frames =
  [ "⠋"; "⠙"; "⠹"; "⠸"; "⠼"; "⠴"; "⠦"; "⠧"; "⠇"; "⠏" ]

let spinner_interval_ms = 80

let spinner_frame frame =
  List.nth spinner_frames
    (((frame mod List.length spinner_frames) + List.length spinner_frames)
    mod List.length spinner_frames)

(* --- small helpers --- *)

(* Tail-recursive list ops for transcript-sized lists: a single
   2MB assistant text is ~34k rendered lines, and stdlib
   map_tail/concat_map/@ recurse per element -- on a 1MB stack
   (low-spec ulimit / thread stacks) that overflowed the TUI. *)
let map_tail = Tui_util.map_tail

let concat_map_tail f xs =
  let rec go acc = function
    | [] -> List.rev acc
    | x :: rest -> go (List.rev_append (f x) acc) rest
  in
  go [] xs

let concat_tail xss =
  let rec go acc = function
    | [] -> List.rev acc
    | xs :: rest -> go (List.rev_append xs acc) rest
  in
  go [] xss

let append_tail xs ys = List.rev_append (List.rev xs) ys

let filter_map_tail f xs =
  let rec go acc = function
    | [] -> List.rev acc
    | x :: rest -> (
        match f x with
        | Some y -> go (y :: acc) rest
        | None -> go acc rest)
  in
  go [] xs

let filteri_tail f xs =
  let rec go i acc = function
    | [] -> List.rev acc
    | x :: rest -> go (i + 1) (if f i x then x :: acc else acc) rest
  in
  go 0 [] xs

let mapi_tail f xs =
  let rec go i acc = function
    | [] -> List.rev acc
    | x :: rest -> go (i + 1) (f i x :: acc) rest
  in
  go 0 [] xs

let trim = String.trim

(* JS String.prototype.trim/trimEnd: the full Unicode whitespace
   set (tab..CR incl. VT/FF, space, NBSP, OGHAM, U+2000-200A,
   LS/PS, NNBSP, MMSP, ideographic space, BOM), not String.trim's
   ASCII subset. The transcript gates and strips through JS
   .trim() (TextPart, reasoningContent/Summary, UserMessage,
   stripAnsi(output.trim())), so a NBSP/VT-only part must vanish
   there even though markdown-internal blank checks keep the
   CommonMark space/tab notion above. *)
let is_js_space_cp cp =
  (cp >= 0x09 && cp <= 0x0d)
  || cp = 0x20 || cp = 0xa0 || cp = 0x1680
  || (cp >= 0x2000 && cp <= 0x200a)
  || cp = 0x2028 || cp = 0x2029 || cp = 0x202f || cp = 0x205f
  || cp = 0x3000 || cp = 0xfeff

(* decode one UTF-8 codepoint at [i] in [s]: (codepoint, length);
   malformed bytes decode as themselves, one byte at a time *)
let decode_cp s i =
  let n = String.length s in
  let b0 = Char.code s.[i] in
  let cont j = j < n && Char.code s.[j] land 0xc0 = 0x80 in
  if b0 < 0x80 then (b0, 1)
  else if b0 land 0xe0 = 0xc0 && cont (i + 1) then
    ((b0 land 0x1f) lsl 6 lor (Char.code s.[i + 1] land 0x3f), 2)
  else if b0 land 0xf0 = 0xe0 && cont (i + 1) && cont (i + 2) then
    ( (b0 land 0x0f) lsl 12
      lor ((Char.code s.[i + 1] land 0x3f) lsl 6)
      lor (Char.code s.[i + 2] land 0x3f),
      3 )
  else if
    b0 land 0xf8 = 0xf0 && cont (i + 1) && cont (i + 2) && cont (i + 3)
  then
    ( (b0 land 0x07) lsl 18
      lor ((Char.code s.[i + 1] land 0x3f) lsl 12)
      lor ((Char.code s.[i + 2] land 0x3f) lsl 6)
      lor (Char.code s.[i + 3] land 0x3f),
      4 )
  else (b0, 1)

let trim_bounds is_space s =
  let n = String.length s in
  let lo = ref 0 in
  let continue = ref true in
  while !continue && !lo < n do
    let cp, len = decode_cp s !lo in
    if is_space cp then lo := !lo + len else continue := false
  done;
  let hi = ref n in
  continue := true;
  while !continue && !hi > !lo do
    (* step back over continuation bytes to the codepoint start *)
    let start = ref (!hi - 1) in
    while
      !start > !lo && Char.code s.[!start] land 0xc0 = 0x80
    do
      decr start
    done;
    let cp, len = decode_cp s !start in
    if !start + len = !hi && is_space cp then hi := !start
    else continue := false
  done;
  (!lo, !hi)

let js_trim_bounds s = trim_bounds is_js_space_cp s

let js_trim s =
  let lo, hi = js_trim_bounds s in
  if lo = 0 && hi = String.length s then s
  else String.sub s lo (hi - lo)

let js_trim_end s =
  let _, hi = js_trim_bounds s in
  if hi = String.length s then s else String.sub s 0 hi

(* Allocation-free prefix/substring checks: these run per
   markdown line per frame, and the sub/closure forms churned. *)
let starts_with prefix s =
  let n = String.length prefix in
  if String.length s < n then false
  else begin
    let i = ref 0 in
    while !i < n && s.[!i] = prefix.[!i] do
      incr i
    done;
    !i >= n
  end

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  if n = 0 then true
  else begin
    let found = ref false in
    let i = ref 0 in
    while not !found && !i + n <= h do
      let j = ref 0 in
      while !j < n && haystack.[!i + !j] = needle.[!j] do
        incr j
      done;
      if !j >= n then found := true else incr i
    done;
    !found
  end

let replace_all ~pattern ~with_ s =
  let n = String.length pattern in
  if n = 0 then s
  else
    let buf = Buffer.create (String.length s) in
    let rec go i =
      if i >= String.length s then ()
      else if i + n <= String.length s && String.sub s i n = pattern then begin
        Buffer.add_string buf with_;
        go (i + n)
      end
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
    in
    go 0;
    Buffer.contents buf


(* util/tool-display.ts fitExecuteCallSummary (2.6.6): an execute
   inner-call summary that overflows its row sheds URL path first,
   then sibling args, then the URL host, keeping host + final
   segment where they fit. Non-HTTP summaries stay whole (the row
   truncates). *)
(* JS replace(/\s+/g," "): \s is the full Unicode whitespace set
   (tab..CR, space, NBSP, OGHAM, U+2000-200A, LS/PS, NNBSP,
   MMSP, ideographic space, BOM), and one leading/trailing space
   survives. Generic/execute summaries and the shell-completion
   description collapse through this, so a vertical tab or NBSP
   in an argument must not reach the terminal raw. *)
let collapse_whitespace s =
  let n = String.length s in
  let is_js_space = is_js_space_cp in
  let decode i = decode_cp s i in
  let buf = Buffer.create n in
  let pending = ref false in
  let lead = ref false in
  let trail = ref false in
  let rec go i =
    if i < n then begin
      let cp, len = decode i in
      if is_js_space cp then begin
        if i = 0 then lead := true;
        pending := true;
        trail := true
      end
      else begin
        if !pending && Buffer.length buf > 0 then Buffer.add_char buf ' ';
        pending := false;
        trail := false;
        Buffer.add_substring buf s i len
      end;
      go (i + len)
    end
  in
  go 0;
  (if !lead then " " else "") ^ Buffer.contents buf
  ^ if !trail && Buffer.length buf > 0 then " " else ""

(* util/tool-display.ts primitiveInputSummary, as the summary
   callers use it: the collapse runs over the bracketed text
   (primitiveInputSummary(...).replace(/\s+/g, " ")), so a
   first key that starts with whitespace keeps the single
   space the run collapses to inside the bracket, not that
   space plus one the bracket would add around a pre-collapsed
   argument list. *)
let primitive_summary args =
  match args with
  | [] -> ""
  | _ -> collapse_whitespace ("[" ^ String.concat ", " args ^ "]")

(* parse_http_url lives in Tui_util so the click-side urlRanges
   (tui_notty) gates on the same URL.canParse as the painted
   link here; this module cannot be referenced from tui_notty
   (tui_screens -> tui_pixel -> tui_notty closes the cycle). *)
type http_url = Tui_util.http_url

let parse_http_url = Tui_util.parse_http_url

let shorten_url (url : http_url) max_width =
  let base = url.url_head ^ url.url_rest in
  if Tui_util.string_width base <= max_width then base
  else if
    String.length url.url_rest = 0 || url.url_rest.[0] <> '/'
  then Tui_util.truncate_width base max_width
  else
    let cut =
      let rec go i =
        if i >= String.length url.url_rest then None
        else if url.url_rest.[i] = '?' || url.url_rest.[i] = '#' then
          Some i
        else go (i + 1)
      in
      go 0
    in
    let pathname =
      match cut with
      | Some i -> String.sub url.url_rest 0 i
      | None -> url.url_rest
    in
    let segments =
      String.split_on_char '/' pathname |> List.filter (fun x -> x <> "")
    in
    if List.length segments < 2 then
      Tui_util.truncate_width base max_width
    else
      let compact =
        url.url_head ^ "/\u{2026}/"
        ^ List.nth segments (List.length segments - 1)
        ^ (if pathname.[String.length pathname - 1] = '/' then "/"
           else "")
        ^
        match cut with
        | Some i ->
            String.sub url.url_rest i (String.length url.url_rest - i)
        | None -> ""
      in
      if Tui_util.string_width compact <= max_width then compact
      else Tui_util.truncate_width base max_width

let execute_call_summary tool entries =
  (* executeCallSummary/genericToolSummary: only the args collapse
     (primitiveInputSummary(...).replace(/\s+/g, " ")); the tool
     name is verbatim, whitespace runs included *)
  let args =
    primitive_summary
      (List.map (fun (key, value) -> key ^ "=" ^ value) entries)
  in
  tool ^ if args = "" then "" else " " ^ args

let fit_execute_call_summary tool entries max_width =
  let full = execute_call_summary tool entries in
  if max_width <= 0 then full
  else
    let overflow = ref (Tui_util.string_width full - max_width) in
    if !overflow <= 0 then full
    else
      let entries =
        List.map
          (fun (key, value) ->
            let raw = collapse_whitespace value in
            (collapse_whitespace key, raw, parse_http_url raw))
          entries
      in
      if not (List.exists (fun (_, _, url) -> url <> None) entries)
      then full
      else begin
        let values = Array.of_list (List.map (fun (_, raw, _) -> raw) entries) in
        let trim mode =
          List.iteri
            (fun index (_, _, url) ->
              if !overflow > 0 then
                let is_url = url <> None in
                if (mode = `Other) <> is_url then begin
                  let width = Tui_util.string_width values.(index) in
                  let min_width =
                    match mode with
                    | `Url_path ->
                        let url : http_url = Option.get url in
                        min width
                          (Tui_util.string_width url.url_head
                          +
                          if
                            String.length url.url_rest > 0
                            && url.url_rest.[0] = '/'
                          then 2
                          else if url.url_rest <> "" then 1
                          else 0)
                    | `Other -> if width <= 4 then width else 1
                    | `Url_host -> 1
                  in
                  let limit = max min_width (width - !overflow) in
                  if limit < width then begin
                    let next =
                      match url with
                      | Some url -> shorten_url url limit
                      | None -> Tui_util.truncate_width values.(index) limit
                    in
                    values.(index) <- next;
                    overflow :=
                      !overflow - (width - Tui_util.string_width next)
                  end
                end)
            entries
        in
        trim `Url_path;
        trim `Other;
        let url_width =
          List.fold_left
            (fun sum (index, (_, _, url)) ->
              sum
              +
              if url <> None then Tui_util.string_width values.(index)
              else 0)
            0
            (List.mapi (fun i e -> (i, e)) entries)
        in
        if !overflow > 0 && !overflow < url_width then trim `Url_host;
        tool ^ " ["
        ^ (entries
           |> List.mapi (fun index (label, _, _) ->
                  label ^ "=" ^ values.(index))
           |> String.concat ", ")
        ^ "]"
      end

(* util/locale.ts titlecase: /\b\w/g upper-cased. *)
let titlecase s =
  let buf = Bytes.of_string s in
  let word = ref false in
  for i = 0 to Bytes.length buf - 1 do
    let c = Bytes.get buf i in
    let is_word =
      (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
      || (c >= '0' && c <= '9') || c = '_'
    in
    if is_word && not !word then Bytes.set buf i (Char.uppercase_ascii c);
    word := is_word
  done;
  Bytes.to_string buf

(* locale.rs duration, verbatim thresholds/formats; the seconds
   form rounds an exact tie up (JS toFixed(1)), not to even *)
let duration_ms input =
  if input < 1000 then Printf.sprintf "%dms" input
  else if input < 60000 then
    if input mod 250 = 0 && input mod 500 <> 0 then
      Printf.sprintf "%d.%ds" ((input + 50) / 1000)
        (((input + 50) / 100) mod 10)
    else Printf.sprintf "%.1fs" (float_of_int input /. 1000.)
  else if input < 3600000 then
    Printf.sprintf "%dm %ds" (input / 60000) (input mod 60000 / 1000)
  else if input < 86400000 then
    Printf.sprintf "%dh %dm" (input / 3600000) (input mod 3600000 / 60000)
  else Printf.sprintf "%dd %dh" (input / 86400000) (input mod 86400000 / 3600000)

(* util/session-turn.ts: duration from the prompt that started the
   turn to completion; tokensPerSecond over streamed windows with
   the hidden-reasoning and decode-rate guards. *)
let turn_input_index messages end_index legacy =
  let rec go index input =
    if index < 0 then input
    else
      match List.nth messages index with
      | Message.Idle _ -> input
      | Message.User _ | Message.Synthetic _ ->
          if legacy then index else go (index - 1) index
      | _ -> go (index - 1) input
  in
  go (end_index - 1) (-1)

let turn_legacy messages =
  not (List.exists (function Message.Idle _ -> true | _ -> false) messages)

let turn_duration messages (message : Message.t) =
  match message with
  | Message.Assistant { time_completed = Some completed; base; _ } ->
      let index =
        let rec find i = function
          | [] -> List.length messages
          | item :: rest ->
              if Message.id item = base.id then i else find (i + 1) rest
        in
        find 0 messages
      in
      let input_index =
        turn_input_index messages index (turn_legacy messages)
      in
      let start =
        if input_index >= 0 then
          Message.time_created (List.nth messages input_index)
        else base.time_created
      in
      let duration = Int64.to_int (Int64.sub completed start) in
      if duration > 0 then Some duration else None
  | _ -> None

(* footer.rs hidden_reasoning: streamed reasoning measured in
   UTF-16 units, fewer than one per reported reasoning token
   means the provider reasoned out of view *)
let utf16_length text =
  let rec go i acc =
    if i >= String.length text then acc
    else
      let code = Char.code text.[i] in
      let step, units =
        if code < 0x80 then (1, 1)
        else if code < 0xE0 then (2, 1)
        else if code < 0xF0 then (3, 1)
        else (4, 2)
      in
      go (min (String.length text) (i + step)) (acc + units)
  in
  go 0 0

let turn_tokens_per_second messages (message : Message.t) =
  let index =
    let rec find i = function
      | [] -> List.length messages
      | item :: rest ->
          if Message.id item = Message.id message then i
          else find (i + 1) rest
    in
    find 0 messages
  in
  let end_index = if index >= List.length messages then List.length messages else index + 1 in
  let start = turn_input_index messages end_index (turn_legacy messages) in
  let steps =
    messages
    |> filteri_tail (fun i _ -> i > start && i < end_index)
    |> filter_map_tail (function
         | Message.Assistant _ as step -> Some step
         | _ -> None)
  in
  let step_tokens = function
    | Message.Assistant { tokens = Some tokens; _ } ->
        tokens.Message.output +. tokens.Message.reasoning
    | _ -> 0.
  in
  let hidden_reasoning = function
    | Message.Assistant { tokens = Some tokens; content; _ }
      when tokens.Message.reasoning > 0. ->
        let streamed =
          List.fold_left
            (fun total part ->
              match part with
              | Message.Reasoning { text; _ } ->
                  total + utf16_length text
              | _ -> total)
            0 content
        in
        float_of_int streamed < tokens.Message.reasoning
    | _ -> false
  in
  let durations =
    filter_map_tail
      (function
        | Message.Assistant
            { base; time_first_token; time_streamed = Some streamed; _ }
          as step ->
            let request =
              max 0 (Int64.to_int (Int64.sub streamed base.time_created))
            in
            Some
              (match time_first_token with
               | None -> request
               | Some _ when hidden_reasoning step -> request
               | Some first ->
                   let decode =
                     max 0 (Int64.to_int (Int64.sub streamed first))
                   in
                   if step_tokens step > float_of_int decode /. 1000. *. 3000.
                   then request
                   else decode)
        | _ -> None)
      steps
  in
  if steps = [] || List.length durations <> List.length steps then None
  else
    let output =
      List.fold_left (fun total step -> total +. step_tokens step) 0. steps
    in
    let total = List.fold_left ( + ) 0 durations in
    if output <= 0. || total <= 0 then None
    else Some (output /. (float_of_int total /. 1000.))

(* One pass over history: id -> (duration, tokensPerSecond) for
   every assistant message, same SessionTurn semantics with
   incremental per-turn aggregates (long-session frame cost). *)
(* Identity slots: split view renders two histories alternately
   every frame, so a single slot missed on every pane and paid
   the full shape fold below (utf16_length over every reasoning
   text) twice a frame -- measured split frame 200ms vs 3.6ms
   single on 300-turn panes (user 2026-12-31). A few slots keep
   both panes (and tab neighbours) resident; the shape cache
   below still covers reloaded equal histories. *)
let turn_metrics_identity_cap =
  Gc_policy.by_tier ~full:4 ~t128:4 ~t64:2 ~t32:2 ()

let turn_metrics_cache :
    (Message.t list * (string, int option * float option) Hashtbl.t) list
    ref =
  ref []

let turn_metrics_remember messages map =
  turn_metrics_cache :=
    (messages, map)
    :: (let rec take n = function
          | [] -> []
          | _ when n <= 0 -> []
          | (cached, _) :: rest when cached == messages -> take n rest
          | x :: rest -> x :: take (n - 1) rest
        in
        take (turn_metrics_identity_cap - 1) !turn_metrics_cache)

let turn_metrics_map_uncached messages =
  let map = Hashtbl.create 64 in
  let legacy = turn_legacy messages in
  let input_time = ref None in
  let output_sum = ref 0. in
  let duration_sum = ref 0 in
  let all_streamed = ref true in
  let step_count = ref 0 in
  let reset () =
    output_sum := 0.;
    duration_sum := 0;
    all_streamed := true;
    step_count := 0
  in
  List.iter
    (fun message ->
      match message with
      | Message.Idle _ ->
          (* session-turn.ts inputIndex: an idle marker with no
             input after it returns -1, so turnSteps slices from
             the start of history and tokensPerSecond aggregates
             every assistant step so far (an unstreamed earlier
             step still poisons it).  The aggregate therefore
             survives the marker; the next input resets it below,
             which is also what excludes steps between the marker
             and that input from the new turn.  Only the duration
             anchor clears, falling back to the step's creation. *)
          if not legacy then input_time := None
      | Message.User _ | Message.Synthetic _ ->
          (* session-turn.ts inputIndex: marker-era turns anchor
             on the first input after idle; a steer does not reset
             duration/tps aggregation. Legacy histories (no idle
             marker) anchor on the most recent input. *)
          if legacy || !input_time = None then begin
            input_time := Some (Message.time_created message);
            reset ()
          end
      | Message.Assistant
          {
            base;
            tokens;
            content;
            time_first_token;
            time_streamed;
            time_completed;
            _;
          } ->
          incr step_count;
          let step_tokens =
            match tokens with
            | Some tokens -> tokens.Message.output +. tokens.Message.reasoning
            | None -> 0.
          in
          output_sum := !output_sum +. step_tokens;
          (match time_streamed with
           | None -> all_streamed := false
           | Some streamed ->
               let request =
                 max 0 (Int64.to_int (Int64.sub streamed base.time_created))
               in
               let hidden =
                 match tokens with
                 | Some tokens when tokens.Message.reasoning > 0. ->
                     let streamed_chars =
                       List.fold_left
                         (fun total part ->
                           match part with
                           | Message.Reasoning { text; _ } ->
                               total + utf16_length text
                           | _ -> total)
                         0 content
                     in
                     float_of_int streamed_chars
                     < tokens.Message.reasoning
                 | _ -> false
               in
               let duration =
                 match time_first_token with
                 | None -> request
                 | Some _ when hidden -> request
                 | Some first ->
                     let decode =
                       max 0
                         (Int64.to_int (Int64.sub streamed first))
                     in
                     if
                       step_tokens
                       > float_of_int decode /. 1000. *. 3000.
                     then request
                     else decode
               in
               duration_sum := !duration_sum + duration);
          let duration =
            match time_completed with
            | Some completed ->
                let start =
                  Option.value !input_time ~default:base.time_created
                in
                let value = Int64.to_int (Int64.sub completed start) in
                if value > 0 then Some value else None
            | None -> None
          in
          let tps =
            if
              (not !all_streamed) || !output_sum <= 0.
              || !duration_sum <= 0
            then None
            else
              Some (!output_sum /. (float_of_int !duration_sum /. 1000.))
          in
          Hashtbl.replace map (Message.id message) (duration, tps)
      | _ -> ())
    messages;
  map

(* Small multi-entry cache: tab switches alternate between two
   histories, and a single-entry cache recomputed the whole
   metrics pass on every switch. Keyed by list identity plus a
   cheap shape (length, first/last id) so a reloaded equal
   history also hits. The shape digest folds every input the
   metrics read, in order -- message type/id/creation, and for
   assistant steps the first-token/streamed/completed stamps,
   output/reasoning token counts, and streamed reasoning
   length -- so a history reloaded after a step settles (same
   ids and creation times, new stamps/tokens) or with its
   idle/input markers reordered misses instead of serving the
   stale duration/tok/s. Bounded to 8 histories. *)
let turn_metrics_cache_multi :
    (string * (string, int option * float option) Hashtbl.t) list ref =
  ref []

let turn_metrics_map messages =
  match
    List.find_opt (fun (cached, _) -> cached == messages)
      !turn_metrics_cache
  with
  | Some (_, map) -> map
  | None -> (
      let shape =
        match messages with
        | [] -> "0"
        | first :: _ ->
            let _, digest =
              List.fold_left
                (fun (index, acc) message ->
                  let extra =
                    match message with
                    | Message.Assistant
                        {
                          content;
                          tokens;
                          time_first_token;
                          time_streamed;
                          time_completed;
                          _;
                        } ->
                        let reasoning_chars =
                          List.fold_left
                            (fun total part ->
                              match part with
                              | Message.Reasoning { text; _ } ->
                                  total + utf16_length text
                              | _ -> total)
                            0 content
                        in
                        Hashtbl.hash
                          ( time_first_token,
                            time_streamed,
                            time_completed,
                            (match tokens with
                             | Some tokens ->
                                 (true, tokens.Message.output, tokens.reasoning)
                             | None -> (false, 0., 0.)),
                            reasoning_chars )
                    | _ -> 0
                  in
                  ( index + 1,
                    (acc * 31)
                    lxor Hashtbl.hash
                           ( index,
                             Message.type_name message,
                             Message.id message,
                             Message.time_created message,
                             extra ) ))
                (0, 0) messages
            in
            Printf.sprintf "%d|%s|%s|%d" (List.length messages)
              (Message.id first)
              (Message.id (List.hd (List.rev messages)))
              digest
      in
      match List.assoc_opt shape !turn_metrics_cache_multi with
      | Some map ->
          turn_metrics_remember messages map;
          map
      | None ->
          let map = turn_metrics_map_uncached messages in
          turn_metrics_remember messages map;
          turn_metrics_cache_multi :=
            (shape, map)
            :: (let rec take n = function
                  | [] -> []
                  | _ when n <= 0 -> []
                  | x :: rest -> x :: take (n - 1) rest
                in
                take 7 !turn_metrics_cache_multi);
          map)

let styled ~color theme = Tui_theme.style ~enabled:color ~fg:theme

(* routes/session/thinking-syntax.ts generateThinkingSyntax:
   every registered syntax style keeps its attributes (bold,
   italic, underline) but its foreground becomes text.muted, so
   a reasoning body is muted throughout -- headings, inline
   code, links and fenced-code tokens included -- while the
   table grid keeps tableOptions.borderColor (border.base).
   Rewrite the SGR foreground of each rendered span to muted,
   sparing an exact border.base foreground and every
   background. *)
let thinking_recolor ~color ~theme line =
  if not color then line
  else
    let muted = theme.Tui_theme.text_muted in
    let border = theme.Tui_theme.border_base in
    let muted_params =
      [ "38"; "2"; string_of_int muted.Tui_theme.r;
        string_of_int muted.g; string_of_int muted.b ]
    in
    let rewrite params =
      let rec go acc = function
        | "38" :: "2" :: r :: g :: b :: rest ->
            if
              r = string_of_int border.Tui_theme.r
              && g = string_of_int border.g
              && b = string_of_int border.b
            then go (List.rev_append [ "38"; "2"; r; g; b ] acc) rest
            else go (List.rev_append muted_params acc) rest
        | "38" :: "5" :: _ :: rest ->
            go (List.rev_append muted_params acc) rest
        | p :: rest
          when (match int_of_string_opt p with
                | Some n -> (n >= 30 && n <= 37) || (n >= 90 && n <= 97)
                | None -> false) ->
            go (List.rev_append muted_params acc) rest
        | p :: rest -> go (p :: acc) rest
        | [] -> List.rev acc
      in
      go [] params
    in
    let buf = Buffer.create (String.length line + 16) in
    let len = String.length line in
    let rec scan i =
      if i >= len then ()
      else if line.[i] = '\027' && i + 1 < len && line.[i + 1] = '[' then
        let rec find_m j =
          if j >= len then None
          else if line.[j] = 'm' then Some j
          else if
            (line.[j] >= '0' && line.[j] <= '9') || line.[j] = ';'
          then find_m (j + 1)
          else None
        in
        match find_m (i + 2) with
        | Some j ->
            let params =
              String.split_on_char ';'
                (String.sub line (i + 2) (j - i - 2))
            in
            Buffer.add_string buf "\027[";
            Buffer.add_string buf (String.concat ";" (rewrite params));
            Buffer.add_char buf 'm';
            scan (j + 1)
        | None ->
            Buffer.add_char buf line.[i];
            scan (i + 1)
      else begin
        Buffer.add_char buf line.[i];
        scan (i + 1)
      end
    in
    scan 0;
    Buffer.contents buf

(* Plain transcript text (tool rows, shell/write/diff bodies, user
   prompts) reads line endings the way markdown does (par348) and
   the shell-output dialog does (shell_text): \r\n and a lone \r
   are line endings, not embedded carriage returns painted into
   the row.  Normalize once at each plain-text entry so wrapping,
   collapse line counts and line numbers all see the same lines. *)
let normalize_line_endings text =
  if not (contains text "\r") then text
  else
    let buf = Buffer.create (String.length text) in
    let len = String.length text in
    let rec go i =
      if i < len then
        if text.[i] = '\r' then (
          Buffer.add_char buf '\n';
          go (if i + 1 < len && text.[i + 1] = '\n' then i + 2 else i + 1))
        else (
          Buffer.add_char buf text.[i];
          go (i + 1))
    in
    go 0;
    Buffer.contents buf

(* Word-wrap plain text to [width] code points, preserving explicit
   newlines; over-long words are hard-split. *)
let wrap width text =
  let text = normalize_line_endings text in
  let width = max 1 width in
  let split_long word =
    let rec go s acc =
      if Tui.text_width s <= width then List.rev (s :: acc)
      else
        let head = Tui.truncate width s in
        go
          (String.sub s (String.length head)
             (String.length s - String.length head))
          (head :: acc)
    in
    if word = "" then [ "" ] else go word []
  in
  String.split_on_char '\n' text
  |> concat_map_tail (fun line ->
         if line = "" then [ "" ]
         else
           let words = String.split_on_char ' ' line in
           (* incremental candidate width: re-measuring the whole
              candidate per word is O(n^2) on a long streaming
              paragraph *)
           let rec build current current_w acc = function
             | [] -> List.rev (current :: acc)
             | word :: rest ->
                 let word_w = Tui.text_width word in
                 let candidate_w =
                   if current = "" then word_w
                   else current_w + 1 + word_w
                 in
                 if candidate_w <= width then
                   build
                     (if current = "" then word
                      else current ^ " " ^ word)
                     candidate_w acc rest
                 else if word_w > width then
                   let chunks = split_long word in
                   let head = List.rev (List.tl (List.rev chunks)) in
                   let last = List.nth chunks (List.length chunks - 1) in
                   build last (Tui.text_width last)
                     (List.rev_append head (current :: acc))
                     rest
                 else build word word_w (current :: acc) rest
           in
           build "" 0 [] words
           |> List.filter (fun l -> l <> "" || trim line = ""))

(* OpenTUI wrapMode "char": break at the column width regardless
   of word boundaries, explicit newlines kept. *)
let char_wrap width text =
  let width = max 1 width in
  String.split_on_char '\n' (normalize_line_endings text)
  |> concat_map_tail (fun line ->
         if line = "" then [ "" ]
         else
           let lines = ref [] in
           let cur = Buffer.create 64 in
           let cur_w = ref 0 in
           List.iter
             (fun segment ->
               let w = Tui_util.string_width segment in
               if !cur_w > 0 && !cur_w + w > width then begin
                 lines := Buffer.contents cur :: !lines;
                 Buffer.clear cur;
                 cur_w := 0
               end;
               Buffer.add_string cur segment;
               cur_w := !cur_w + w)
             (Tui_util.graphemes line);
           List.rev (Buffer.contents cur :: !lines))

let pad_to width visible rendered =
  rendered ^ String.make (max 0 (width - Tui.text_width visible)) ' '

(* context/local.tsx agent.color(id): the visible agent's config
   color override wins; else the categorical colors at step 400
   (new designs) or 200, deduplicated by value, by visible-agent
   index; an id outside the visible list (or the list not loaded
   yet) takes colors[0].  AssistantFooter colors by the message's
   own agent, UserMessage's border by the session's agent. *)
let agent_color_of theme ~new_designs ~agent_colors id =
  let step = if new_designs then 400 else 200 in
  let colors =
    List.fold_left
      (fun acc scale ->
        let color = Tui_theme.hue_get scale step in
        if List.mem color acc then acc else acc @ [ color ])
      [] theme.Tui_theme.categorical
  in
  let fallback index =
    match colors with
    | [] -> theme.Tui_theme.border_base
    | _ -> List.nth colors (index mod List.length colors)
  in
  let rec find index = function
    | [] -> fallback 0
    | (agent_id, override) :: _ when agent_id = id -> (
        match override with
        | Some hex -> (
            match Tui_theme.of_hex hex with
            | color -> color
            | exception Invalid_argument _ -> fallback index)
        | None -> fallback index)
    | _ :: rest -> find (index + 1) rest
  in
  find 0 agent_colors

(* --- spinner / interrupt hint --- *)

let spinner_line ?(color = true) ?(theme = Tui_theme.default)
    ?(animations = not (Gc_policy.minimal_ui ())) ?(frame = 0) ?fg label =
  let fg = Option.value fg ~default:theme.Tui_theme.text_muted in
  let glyph = if animations then spinner_frame frame else "⋯" in
  let text = if label = "" then glyph else glyph ^ " " ^ label in
  styled ~color fg text

(* component/prompt/index.tsx InterruptHint: "esc interrupt",
   armed (first esc, 5s window) "esc again to interrupt". *)
(* ui/spinner.ts Knight Rider "blocks": width 8, bidirectional,
   holdStart 30, holdEnd 9, interval 40ms, trail 6, inactive
   \u{2b1d} / active \u{25a0}, agent color (prompt/index.tsx
   spinnerDef, marginLeft 1, gap 1 before esc interrupt) *)
let knight_rider_width = 8
let knight_rider_total_frames = 8 + 9 + 7 + 30

(* ui/spinner.ts getScannerState + calculateColorIndex +
   deriveTrailColors/deriveInactiveColor, with prompt/index.tsx
   inactiveFactor 0.6 and minAlpha 0.3: hold shifts the trail
   index by holdProgress (trail fades out), trail alpha is 1,
   0.9 with 1.15 bloom, then 0.65^(i-1); inactive alpha is
   0.6 * fadeFactor (hold: linear to minAlpha, movement: linear
   from minAlpha). Alpha composites over background.base. *)
let knight_rider_state frame =
  let f =
    ((frame mod knight_rider_total_frames) + knight_rider_total_frames)
    mod knight_rider_total_frames
  in
  if f < 8 then (f, true, false, 0, 0, f, 8)
  else if f < 17 then (7, true, true, f - 8, 9, 0, 0)
  else if f < 24 then (6 - (f - 17), false, false, 0, 0, f - 17, 7)
  else (0, false, true, f - 24, 30, 0, 0)

let knight_rider_position frame =
  let pos, forward, _, _, _, _, _ = knight_rider_state frame in
  (pos, forward)

let knight_rider_line ?(color = true) ?(theme = Tui_theme.default)
    ?(animations = not (Gc_policy.minimal_ui ())) ?(frame = 0) ?fg () =
  if not animations then styled ~color theme.Tui_theme.text_muted "[\u{22ef}]"
  else
    let fg =
      Option.value fg
        ~default:
          (agent_color_of theme ~new_designs:true ~agent_colors:[] "build")
    in
    let pos, forward, holding, hold_progress, hold_total, move_progress,
        move_total =
      knight_rider_state frame
    in
    let fade =
      if holding && hold_total > 0 then
        max 0.3 (1. -. (float_of_int hold_progress /. float_of_int hold_total *. 0.7))
      else if (not holding) && move_total > 0 then
        0.3
        +. (float_of_int move_progress
            /. float_of_int (max 1 (move_total - 1))
            *. 0.7)
      else 1.
    in
    let composite alpha brightness =
      let bright channel =
        min 255 (int_of_float (Float.round (float_of_int channel *. brightness)))
      in
      Tui_theme.tint theme.Tui_theme.background_base
        (Tui_theme.rgb (bright fg.r) (bright fg.g) (bright fg.b))
        alpha
    in
    List.init knight_rider_width (fun i ->
        let dist = if forward then pos - i else i - pos in
        let index = if holding then dist + hold_progress else dist in
        if index >= 0 && index < 6 then
          let alpha, brightness =
            if index = 0 then (1., 1.)
            else if index = 1 then (0.9, 1.15)
            else (Float.pow 0.65 (float_of_int (index - 1)), 1.)
          in
          styled ~color (composite alpha brightness) "\u{25a0}"
        else styled ~color (composite (0.6 *. fade) 1.) "\u{2b1d}")
    |> String.concat ""

(* User-named stop button (2026-12-31): replaces the original
   "esc interrupt" English hint with a clickable button; esc
   itself keeps the original double-press semantics. Armed
   (first esc) turns the button warning-colored. *)
let interrupt_hint ?(color = true) ?(theme = Tui_theme.default)
    ?(label = "\u{505c}\u{6b62}") ~armed () =
  let fg =
    if armed then theme.Tui_theme.text_feedback_warning.base
    else theme.Tui_theme.text_base
  in
  styled ~color fg ("\u{25a0} " ^ label)
  ^ " " ^ styled ~color theme.Tui_theme.text_muted "esc"

(* The running footer's left status as plain text, for width
   accounting beside the styled form: marginLeft 1, the spinner
   (8 cells, or the 3-cell "[⋯]" fallback with animations off),
   gap 1, then the interrupt hint. *)
let interrupt_status_visible ?(label = "\u{505c}\u{6b62}") ~animations
    ~armed:_ () =
  String.make (1 + (if animations then knight_rider_width else 3) + 1) ' '
  ^ "\u{25a0} " ^ label ^ " esc"

(* --- markdown (markdown theme tokens, generateSyntax scopes) --- *)

(* visible width of a styled string (ANSI SGR sequences are
   zero-width) *)
let visible_width s =
  let n = String.length s in
  let buf = Buffer.create n in
  let rec go i =
    if i < n then
      if s.[i] = '\027' && i + 1 < n && s.[i + 1] = '[' then begin
        let rec stop j =
          if j >= n then n
          else if s.[j] >= '@' && s.[j] <= '~' then j + 1
          else stop (j + 1)
        in
        go (stop (i + 2))
      end
      else if s.[i] = '\002' || s.[i] = '\005' then begin
        (* session-link click marker \002<id>\003 .. \004 and
           file-link marker \005<path>\006 .. \004: zero
           visible width, like SGR *)
        match
          String.index_from_opt s (i + 1)
            (if s.[i] = '\002' then '\003' else '\006')
        with
        | Some stop -> go (stop + 1)
        | None -> go (i + 1)
      end
      else if s.[i] = '\004' then go (i + 1)
      else begin
        Buffer.add_char buf s.[i];
        go (i + 1)
      end
  in
  go 0;
  Tui.text_width (Buffer.contents buf)

(* ANSI-aware word wrap: [s] is already inline-rendered (styled
   spans are self-contained SGR..reset), so wrap by visible width
   -- the original wraps the concealed text, not the markdown
   source. A split inside a styled span closes it with reset and
   reopens the same SGR on the next line. Over-long words are
   hard-split. *)
let wrap_styled width s =
  let width = max 1 width in
  let n = String.length s in
  (* Segment representation: a word is a contiguous slice of [s]
     partitioned into SGR sequences and plain text runs, each
     referenced by (offset, length) into [s] -- no per-character
     atoms. The atom list this replaces allocated a tuple, a
     one-character string and a cons cell per character (~110
     bytes/char retained): wrapping a 2MB paragraph allocated
     885MB and peaked at 275MB RSS. Words are processed as they
     are scanned, so only the current word's segments and the
     output lines are live. Output is byte-identical to the
     atom version. *)
  (* width of one codepoint as [Tui.text_width] of the single
     character: ZWJ/keycap/regional-indicator take the grapheme
     path and measure 2 even alone *)
  let char_width cp =
    if cp = 0x200D || cp = 0x20E3 || (cp >= 0x1F1E6 && cp <= 0x1F1FF)
    then 2
    else Tui_util.cp_width cp
  in
  (* ASCII fast path: [Tui_util.decode] allocates a tuple and
     two closures per call, which dominated allocation once the
     atoms were gone. Width matches [cp_width] below 0x80
     (CR/LF measure 1, other controls 0). *)
  let ascii_width b =
    if b = 0 || (b < 0x20 && b <> 0x0D && b <> 0x0A) || b = 0x7F then 0
    else 1
  in
  let step_ref = ref 1 in
  let cw_ref = ref 1 in
  let decode_at i =
    let b = Char.code s.[i] in
    if b < 0x80 then begin
      step_ref := 1;
      cw_ref := ascii_width b
    end
    else begin
      let cp, step = Tui_util.decode s i in
      step_ref := max 1 step;
      cw_ref := char_width cp
    end
  in
  let lines = ref [] in
  let cur_buf = Buffer.create 128 in
  let cur_set = ref false in
  let cur_w = ref 0 in
  let push_line () =
    if !cur_set then lines := Buffer.contents cur_buf :: !lines;
    Buffer.clear cur_buf;
    cur_set := false;
    cur_w := 0
  in
  (* hard-split one word's segments into chunks of <= width
     visible columns, carrying the active SGR across chunks.
     Segments are (is_sgr, offset, length, visible width) in
     reverse order. *)
  let split_word ~first segs_rev =
    let chunks = ref [] in
    let buf = Buffer.create 128 in
    let buf_set = ref false in
    let chunk_w = ref 0 in
    let limit = ref first in
    let active = ref None in
    let close_chunk () =
      (match !active with
       | Some _ -> Buffer.add_string buf "\027[0m"
       | None -> ());
      chunks := Buffer.contents buf :: !chunks;
      Buffer.clear buf;
      buf_set := false;
      chunk_w := 0;
      match !active with
      | Some (off, len) ->
          Buffer.add_substring buf s off len;
          buf_set := true
      | None -> ()
    in
    List.iter
      (fun (is_sgr, off, len, w) ->
        if is_sgr then begin
          if len = 4 && String.sub s off len = "\027[0m" then
            active := None
          else active := Some (off, len);
          Buffer.add_substring buf s off len;
          buf_set := true
        end
        else if !chunk_w + w <= !limit then begin
          Buffer.add_substring buf s off len;
          buf_set := true;
          chunk_w := !chunk_w + w
        end
        else begin
          (* scan the run character by character, batching the
             bytes between chunk breaks into single substrings *)
          let stop = off + len in
          let slice = ref off in
          let i = ref off in
          while !i < stop do
            decode_at !i;
            let step = !step_ref in
            let cw = !cw_ref in
            if !chunk_w + cw > !limit && !chunk_w > 0 then begin
              if !i > !slice then
                Buffer.add_substring buf s !slice (!i - !slice);
              buf_set := true;
              close_chunk ();
              limit := width;
              slice := !i
            end;
            chunk_w := !chunk_w + cw;
            i := !i + step
          done;
          if stop > !slice then begin
            Buffer.add_substring buf s !slice (stop - !slice);
            buf_set := true
          end
        end)
      (List.rev segs_rev);
    if !buf_set then chunks := Buffer.contents buf :: !chunks;
    List.rev !chunks
  in
  let contains_url start len =
    let stop = start + len - 3 in
    let rec go i =
      i <= stop
      && ((s.[i] = ':' && s.[i + 1] = '/' && s.[i + 2] = '/') || go (i + 1))
    in
    go start
  in
  let saw_word = ref false in
  let process_word start len w segs_rev =
    saw_word := true;
    if
      w > width
      || (!cur_set && !cur_w + 1 + w > width && contains_url start len)
    then begin
      (* a long word (or URL) fills the rest of the current
         line before breaking, as the original wrap does *)
      let first =
        if not !cur_set then width else max 1 (width - !cur_w - 1)
      in
      let chunks = split_word ~first segs_rev in
      match chunks with
      | [] -> ()
      | head :: tail ->
          if not !cur_set then lines := head :: !lines
          else begin
            Buffer.add_char cur_buf ' ';
            Buffer.add_string cur_buf head;
            lines := Buffer.contents cur_buf :: !lines;
            Buffer.clear cur_buf;
            cur_set := false;
            cur_w := 0
          end;
          (match List.rev tail with
           | [] ->
               cur_set := false;
               cur_w := 0
           | last :: rest_rev ->
               List.iter (fun c -> lines := c :: !lines) (List.rev rest_rev);
               Buffer.clear cur_buf;
               Buffer.add_string cur_buf last;
               cur_set := true;
               cur_w := visible_width last)
    end
    else if not !cur_set then begin
      Buffer.add_substring cur_buf s start len;
      cur_set := true;
      cur_w := w
    end
    else if !cur_w + 1 + w <= width then begin
      Buffer.add_char cur_buf ' ';
      Buffer.add_substring cur_buf s start len;
      cur_w := !cur_w + 1 + w
    end
    else begin
      push_line ();
      Buffer.add_substring cur_buf s start len;
      cur_set := true;
      cur_w := w
    end
  in
  (* scan: split into words on visible spaces; a run of spaces
     is one separator, as in [wrap] *)
  let segs = ref [] in
  let word_start = ref 0 in
  let word_end = ref 0 in
  let word_w = ref 0 in
  let run_start = ref (-1) in
  let run_w = ref 0 in
  let flush_run upto =
    if !run_start >= 0 then begin
      if upto > !run_start then
        segs := (false, !run_start, upto - !run_start, !run_w) :: !segs;
      run_start := -1;
      run_w := 0
    end
  in
  let flush_word () =
    if !segs <> [] then begin
      process_word !word_start (!word_end - !word_start) !word_w !segs;
      segs := [];
      word_w := 0
    end
  in
  let rec scan i =
    if i < n then
      if
        (s.[i] = '\002' && String.index_from_opt s (i + 1) '\003' <> None)
        || (s.[i] = '\005' && String.index_from_opt s (i + 1) '\006' <> None)
      then begin
        (* session/file-link click marker: zero-width segment kept
           atomic with its word (split_word reopens it on the
           next chunk like an SGR, so a wrapped link still
           resolves on every row segment) *)
        let j =
          Option.get
            (String.index_from_opt s (i + 1)
               (if s.[i] = '\002' then '\003' else '\006'))
          + 1
        in
        flush_run i;
        if !segs = [] then word_start := i;
        segs := (true, i, j - i, 0) :: !segs;
        word_end := j;
        scan j
      end
      else if s.[i] = '\027' && i + 1 < n && s.[i + 1] = '[' then begin
        let rec stop j =
          if j >= n then n
          else if s.[j] >= '@' && s.[j] <= '~' then j + 1
          else stop (j + 1)
        in
        let j = stop (i + 2) in
        flush_run i;
        if !segs = [] then word_start := i;
        segs := (true, i, j - i, 0) :: !segs;
        word_end := j;
        scan j
      end
      else if s.[i] = ' ' then begin
        flush_run i;
        flush_word ();
        scan (i + 1)
      end
      else begin
        decode_at i;
        let step = !step_ref in
        if !run_start < 0 then begin
          run_start := i;
          if !segs = [] then word_start := i
        end;
        let cw = !cw_ref in
        run_w := !run_w + cw;
        word_w := !word_w + cw;
        word_end := min n (i + step);
        scan (i + step)
      end
  in
  scan 0;
  flush_run n;
  flush_word ();
  if not !saw_word then [ "" ]
  else begin
    push_line ();
    List.rev !lines
  end

(* Inline spans, mirroring the tree-sitter markdown captures the
   original <markdown conceal> renders (theme syntax.ts rules):
   markup.strong (strong color, bold), markup.italic (emphasis,
   italic), markup.raw.inline (code), markup.link.label (linkText,
   underline) + markup.link.url (link, underline) with the
   parentheses in plain text, markup.strikethrough (text.muted),
   image label/url (imageText/image). Rendered mode conceals the
   markers; source mode keeps them. Spans nest recursively.

   Emphasis is the CommonMark delimiter-stack algorithm, not a
   greedy search for the next closing marker: a run may open and
   close, ***a** b* is emphasis around strong, **a *b*** is strong
   around emphasis, and *a *b* c* nests.  Code spans, raw HTML
   and link labels are atoms, so a delimiter inside one of them
   never closes emphasis outside it.  Links may not contain
   links: when a label holds an inline/full-reference link (or an
   autolink), the inner link wins and the outer brackets are
   literal text; an image in a label is not a link and stays. *)
type inline_ctx = Tui_theme.color * bool * bool * bool * bool

type inline_node =
  | INAtom of string * (inline_ctx -> string)
  | INEm of string * inline_node list
  | INStrong of string * inline_node list
  | INDelim of char * int ref * bool * bool

type 'a inline_dll = {
  mutable dll_node : 'a;
  mutable dll_prev : 'a inline_dll option;
  mutable dll_next : 'a inline_dll option;
}

(* session-link.ts labelOf: [Some label] paints the mention as
   a link titled [@label] (raw source in source mode);
   [None] (current/archived/missing session) stays a plain ID.
   Only the markdown mounts the original attaches
   useSessionLinks to (assistant text part, compaction body)
   pass a resolver; every other caller renders IDs plain. *)
type session_label = string -> string option

(* File-path click preview (user addition): [Some path] paints
   the candidate as a link to the resolved absolute [path];
   [None] (missing file, URL) stays plain text. Only mounts
   that pass a resolver link paths. *)
type file_link = string -> string option

let dest_is_punct c =
  String.contains "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~" c

(* CommonMark link destination: backslash escapes of
   punctuation and entity references decode in the destination
   itself ([/url\\)x] and [/url?x=1&amp;y=2] show the decoded
   url); an unknown entity or a backslash before a
   non-punctuation stays literal.  Source mode keeps the raw
   inside text, so this only affects the rendered url. *)
let decode_link_dest dest =
  let len = String.length dest in
  let buf = Buffer.create len in
  let entity i =
    let alnum c =
      (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
      || (c >= '0' && c <= '9')
    in
    if i + 2 < len && dest.[i + 1] = '#' then
      let hex =
        i + 3 < len && (dest.[i + 2] = 'x' || dest.[i + 2] = 'X')
      in
      let start = if hex then i + 3 else i + 2 in
      let digit c =
        if c >= '0' && c <= '9' then Some (Char.code c - 48)
        else if hex && c >= 'a' && c <= 'f' then
          Some (Char.code c - 87)
        else if hex && c >= 'A' && c <= 'F' then
          Some (Char.code c - 55)
        else None
      in
      let rec go j acc count =
        if j < len then
          match digit dest.[j] with
          | Some d when count < (if hex then 6 else 7) ->
              go (j + 1) ((acc * if hex then 16 else 10) + d)
                (count + 1)
          | _ -> (j, acc, count)
        else (j, acc, count)
      in
      let j, cp, count = go start 0 0 in
      if count > 0 && j < len && dest.[j] = ';' then
        let cp =
          if cp = 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)
          then 0xFFFD
          else cp
        in
        let b = Buffer.create 4 in
        Buffer.add_utf_8_uchar b (Uchar.of_int cp);
        Some
          ( (if cp = 9 || cp = 10 || cp = 13 then " "
             else Buffer.contents b),
            j + 1 )
      else None
    else
      let rec scan j =
        if j < len && alnum dest.[j] then scan (j + 1) else j
      in
      let j = scan (i + 1) in
      if j > i + 1 && j < len && dest.[j] = ';' then
        Option.map
          (fun rep ->
            ( String.map
                (fun c ->
                  if c = '\t' || c = '\n' || c = '\r' then ' '
                  else c)
                rep,
              j + 1 ))
          (Html_entities.lookup (String.sub dest (i + 1) (j - i - 1)))
      else None
  in
  let rec go i =
    if i < len then
      if dest.[i] = '\\' && i + 1 < len && dest_is_punct dest.[i + 1] then (
        Buffer.add_char buf dest.[i + 1];
        go (i + 2))
      else if dest.[i] = '&' then
        match entity i with
        | Some (rep, after) ->
            Buffer.add_string buf rep;
            go after
        | None ->
            Buffer.add_char buf dest.[i];
            go (i + 1)
      else (
        Buffer.add_char buf dest.[i];
        go (i + 1))
  in
  go 0;
  Buffer.contents buf

(* Link reference definitions collected for one markdown
   document: normalized label -> decoded destination, first
   definition wins (CommonMark).  Normalization collapses
   internal whitespace (soft/hard break sentinels included) to
   one space, trims, and ASCII case-folds, so [The  Report],
   [the report] and a label spanning lines all match. *)
type link_refs = (string * string) list

let normalize_ref_label label =
  let buf = Buffer.create (String.length label) in
  let pending_space = ref false in
  String.iter
    (fun c ->
      if c = ' ' || c = '\t' || c = '\n' || c = '\r' || c = '\001' then
        pending_space := Buffer.length buf > 0
      else begin
        if !pending_space then Buffer.add_char buf ' ';
        pending_space := false;
        Buffer.add_char buf c
      end)
    label;
  String.lowercase_ascii (Buffer.contents buf)

let rec inline_markdown ?(bold_base = false) ?(underline_base = false)
    ?(italic_base = false) ?(strike_base = false) ?(refs = [])
    ?(in_link = false) ?(alt_link = false) ?session_label
    ?(session_link_targets = false) ?file_link
    ?(file_link_targets = false) ~color ~theme ~mode ~base_fg text =
  let md = theme.Tui_theme.markdown in
  let span_ctx (fg, bold, italic, underline, strike) s =
    (* a '\n' in the text is a hard-break sentinel: style each
       piece separately so no SGR sequence spans the break *)
    if contains s "\n" then
      String.concat "\n"
        (List.map
           (Tui_theme.style ~enabled:color ~fg ~bold ~italic
              ~underline ~strike)
           (String.split_on_char '\n' s))
    else
      Tui_theme.style ~enabled:color ~fg ~bold ~italic ~underline
        ~strike s
  in
  (* session-link.ts linkSpans paint: markup.link.url fg
     (md.link) plus UNDERLINE over the span's own attributes;
     conceal shows @label, raw mode the source text.
     [session_link_targets] wraps the shown text in
     \002<id>\003 .. \004 markers so a click can resolve the
     target from a marked re-render of the clicked chunk; the
     markers never reach a painted frame (that render is
     click-time only and its lines are scanned, not shown). *)
  let session_link_shown target shown =
    if session_link_targets then "\002" ^ target ^ "\003" ^ shown ^ "\004"
    else shown
  in
  let session_link_ctx ctx target shown =
    let _, bold, italic, _, strike = ctx in
    span_ctx (md.link, bold, italic, true, strike)
      (session_link_shown target shown)
  in
  (* file-link paint: same link fg + underline; the click-time
     marked render wraps \005<path>\006 .. \004 *)
  let file_link_shown target shown =
    if file_link_targets then "\005" ^ target ^ "\006" ^ shown ^ "\004"
    else shown
  in
  let file_link_ctx ctx target shown =
    let _, bold, italic, _, strike = ctx in
    span_ctx (md.link, bold, italic, true, strike)
      (file_link_shown target shown)
  in
  let file_resolve candidate =
    match file_link with
    | Some resolve when not in_link -> resolve candidate
    | _ -> None
  in
  let session_label_of id =
    match session_label with
    | Some label_of when not in_link -> label_of id
    | _ -> None
  in
  let has_labelled_mention s =
    session_label <> None && contains s "ses_"
    && List.exists
         (fun m -> session_label_of m.Session_mention.id <> None)
         (Session_mention.mentions s)
  in
  let n = String.length text in
  (* '\001' is the soft-break sentinel paragraph/list joining
     inserts for a soft line break: whitespace everywhere inline
     (flanking, title separation, bare-autolink boundary), but
     not a space an angle-bracket link destination may hold --
     CommonMark forbids a line ending there, while a typed space
     is fine.  Renderers turn it back into a space. *)
  let is_space c = c = ' ' || c = '\t' || c = '\001' in
  let is_punct c =
    String.contains "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~" c
  in
  (* CommonMark flanking: a delimiter run is left-flanking when
     not followed by whitespace and (not followed by punctuation
     or preceded by whitespace/punctuation), right-flanking the
     mirror.  '*' opens when left-flanking and closes when
     right-flanking; '_' additionally may not open when
     right-flanking unless preceded by punctuation, nor close
     when left-flanking unless followed by punctuation -- so
     _a_b_ emphasizes "a_b" (the middle '_' neither opens nor
     closes) and __a__b stays literal.  Start/end of the text
     count as whitespace.  Whitespace and punctuation are the
     CommonMark Unicode notions (Zs plus tab/LF/VT/FF/CR; the
     P/S categories), so a CJK full stop or a guillemet beside
     _a_ is punctuation and a NBSP beside it is whitespace --
     decoding the neighbouring codepoint, not its last byte. *)
  let class_of_cp cp =
    if
      cp = 0x01
      || (cp >= 0x09 && cp <= 0x0d)
      || cp = 0x20 || cp = 0xa0 || cp = 0x1680
      || (cp >= 0x2000 && cp <= 0x200a)
      || cp = 0x202f || cp = 0x205f || cp = 0x3000
    then `Space
    else if
      (cp < 0x80 && is_punct (Char.chr cp))
      || (cp >= 0xa1 && cp <= 0xa9)
      || cp = 0xab || cp = 0xac || cp = 0xae
      || (cp >= 0xb0 && cp <= 0xb1)
      || cp = 0xb4 || (cp >= 0xb6 && cp <= 0xb8)
      || cp = 0xbb || cp = 0xbf || cp = 0xd7 || cp = 0xf7
      || cp = 0x37e || cp = 0x387 || cp = 0x589
      || (cp >= 0x5be && cp <= 0x5c7)
      || (cp >= 0x60c && cp <= 0x61f)
      || (cp >= 0x66a && cp <= 0x66d)
      || (cp >= 0x2010 && cp <= 0x2027)
      || (cp >= 0x2030 && cp <= 0x205e)
      || (cp >= 0x207a && cp <= 0x207c)
      || (cp >= 0x208a && cp <= 0x208c)
      || (cp >= 0x20a0 && cp <= 0x20bf)
      || (cp >= 0x2100 && cp <= 0x214f)
      || (cp >= 0x2190 && cp <= 0x2bff)
      || (cp >= 0x3001 && cp <= 0x303f)
      || (cp >= 0xfe10 && cp <= 0xfe1f)
      || (cp >= 0xfe30 && cp <= 0xfe52)
      || (cp >= 0xfe54 && cp <= 0xfe61)
      || cp = 0xfe68 || (cp >= 0xfe6a && cp <= 0xfe6b)
      || (cp >= 0xff01 && cp <= 0xff0f)
      || (cp >= 0xff1a && cp <= 0xff20)
      || (cp >= 0xff3b && cp <= 0xff40)
      || (cp >= 0xff5b && cp <= 0xff65)
    then `Punct
    else `Other
  in
  (* class of the character starting at [i] *)
  let char_class i =
    if i < 0 || i >= n then `Space
    else class_of_cp (fst (decode_cp text i))
  in
  (* class of the character ending at [i] *)
  let prev_class i =
    if i <= 0 then `Space
    else
      let start = ref (i - 1) in
      while
        !start > 0 && Char.code text.[!start] land 0xc0 = 0x80
      do
        decr start
      done;
      class_of_cp (fst (decode_cp text !start))
  in
  let left_flanking i len =
    match char_class (i + len) with
    | `Space -> false
    | `Punct -> prev_class i <> `Other
    | `Other -> true
  in
  let right_flanking i len =
    match prev_class i with
    | `Space -> false
    | `Punct -> char_class (i + len) <> `Other
    | `Other -> true
  in
  let can_open c i len =
    left_flanking i len
    && (c = '*'
       || (not (right_flanking i len)) || prev_class i = `Punct)
  in
  let can_close c i len =
    right_flanking i len
    && (c = '*'
       || (not (left_flanking i len)) || char_class (i + len) = `Punct)
  in
  (* a code span: brackets/delimiters inside it are literal, so
     [a `]` b](/url) labels "a `]` b" and *a `*` b* emphasizes
     around the code span; an unmatched backtick run protects
     nothing *)
  let skip_code_span j =
    let rec ticks k =
      if k < n && text.[k] = '`' then ticks (k + 1) else k
    in
    let count = ticks j - j in
    let rec go k =
      if k >= n then None
      else if text.[k] = '`' then
        let e = ticks k in
        if e - k = count then Some e else go e
      else go (k + 1)
    in
    go (j + count)
  in
  let valid_autolink inner =
    (* CommonMark autolink: URI scheme 2-32 chars then any but
       space/control/<>, or an email address (local part, one @,
       dot-separated domain labels that do not start or end with
       a hyphen) *)
    if
      String.exists
        (fun c ->
          Char.code c <= 0x20 || Char.code c = 0x7f || c = '<'
          || c = '>')
        inner
    then false
    else
      match String.index_opt inner ':' with
      | Some k
        when not (contains inner "@")
             || (match String.index_opt inner '@' with
                 | Some at -> k < at
                 | None -> true) ->
          k >= 2 && k <= 32
          && (let c0 = inner.[0] in
              (c0 >= 'a' && c0 <= 'z') || (c0 >= 'A' && c0 <= 'Z'))
          && String.for_all
               (fun c ->
                 (c >= 'a' && c <= 'z')
                 || (c >= 'A' && c <= 'Z')
                 || (c >= '0' && c <= '9')
                 || c = '+' || c = '.' || c = '-')
               (String.sub inner 0 k)
      | _ ->
          let alnum c =
            (c >= 'a' && c <= 'z')
            || (c >= 'A' && c <= 'Z')
            || (c >= '0' && c <= '9')
          in
          (match String.split_on_char '@' inner with
           | [ local; domain ] ->
               local <> ""
               && String.for_all
                    (fun c ->
                      alnum c
                      || String.contains ".!#$%&'*+/=?^_`{|}~-" c)
                    local
               && domain <> ""
               && (let labels = String.split_on_char '.' domain in
                   (* the CommonMark email form needs at least
                      one dot in the domain: <foo@bar> is
                      literal text, not an autolink *)
                   List.length labels >= 2
                   && List.for_all
                        (fun label ->
                          let len = String.length label in
                          len >= 1 && len <= 63 && alnum label.[0]
                          && alnum label.[len - 1]
                          && String.for_all
                               (fun c -> alnum c || c = '-')
                               label)
                        labels)
           | _ -> false)
  in
  (* raw HTML token at [i] (CommonMark): comment / PI /
     declaration / CDATA / open or closing tag, each verbatim to
     its own terminator -- a '>' inside a PI, CDATA or quoted
     attribute value does not end it, so markdown (and a ']'
     ending a link label) inside stays verbatim.  Anything that
     does not match one of the forms (a lowercase declaration, a
     closing tag with attributes, an open tag with a malformed
     attribute, a comment whose text holds '--') is literal text
     and the markdown inside it parses.  Returns the index just
     past the token. *)
  let html_end_at i =
    let starts pre =
      let m = String.length pre in
      i + m <= n && String.sub text i m = pre
    in
    let find_from k term =
      let m = String.length term in
      let rec go k =
        if k + m > n then None
        else if String.sub text k m = term then Some (k + m)
        else go (k + 1)
      in
      go k
    in
    let is_alpha c =
      (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
    in
    if starts "<!-->" then Some (i + 5)
    else if starts "<!--->" then Some (i + 6)
    else if starts "<!--" then
      (* comment text may not contain '--' nor end with '-': the
         first '--' must be the closer *)
      (match find_from (i + 4) "--" with
       | Some after when after < n && text.[after] = '>' ->
           Some (after + 1)
       | _ -> None)
    else if starts "<?" then find_from (i + 2) "?>"
    else if starts "<![CDATA[" then find_from (i + 9) "]]>"
    else if
      i + 2 < n && text.[i + 1] = '!'
      && text.[i + 2] >= 'A' && text.[i + 2] <= 'Z'
    then find_from (i + 3) ">"
    else if i + 1 < n && is_alpha text.[i + 1] then
      (* open tag: name, whitespace-led attributes, optional
         '/', '>' *)
      let name_end =
        let rec go k =
          if
            k < n
            && (is_alpha text.[k]
               || (text.[k] >= '0' && text.[k] <= '9')
               || text.[k] = '-')
          then go (k + 1)
          else k
        in
        go (i + 2)
      in
      let skip_ws k =
        let rec go k =
          if k < n && is_space text.[k] then go (k + 1) else k
        in
        go k
      in
      let attr_end k =
        let is_name_start c = is_alpha c || c = '_' || c = ':' in
        if k >= n || not (is_name_start text.[k]) then None
        else
          let rec scan q =
            if
              q < n
              && (is_name_start text.[q]
                 || (text.[q] >= '0' && text.[q] <= '9')
                 || text.[q] = '.' || text.[q] = '-')
            then scan (q + 1)
            else q
          in
          let after_name = scan (k + 1) in
          let eq = skip_ws after_name in
          if eq < n && text.[eq] = '=' then
            let v = skip_ws (eq + 1) in
            if v >= n then None
            else if text.[v] = '"' || text.[v] = '\'' then
              match String.index_from_opt text (v + 1) text.[v] with
              | Some close -> Some (close + 1)
              | None -> None
            else
              let rec scan_value q =
                if
                  q < n
                  && not
                       (is_space text.[q]
                       || String.contains "\"'=<>`" text.[q])
                then scan_value (q + 1)
                else q
              in
              let vend = scan_value v in
              if vend = v then None else Some vend
          else Some after_name
      in
      let rec attrs k =
        if k < n && text.[k] = '>' then Some (k + 1)
        else if k + 1 < n && text.[k] = '/' && text.[k + 1] = '>' then
          Some (k + 2)
        else if k < n && is_space text.[k] then
          let q = skip_ws k in
          if q < n && text.[q] = '>' then Some (q + 1)
          else if q + 1 < n && text.[q] = '/' && text.[q + 1] = '>' then
            Some (q + 2)
          else (
            match attr_end q with
            | Some after -> attrs after
            | None -> None)
        else None
      in
      attrs name_end
    else if i + 2 < n && text.[i + 1] = '/' && is_alpha text.[i + 2]
    then
      (* closing tag: name, optional whitespace, '>' *)
      let rec go k =
        if
          k < n
          && (is_alpha text.[k]
             || (text.[k] >= '0' && text.[k] <= '9')
             || text.[k] = '-')
        then go (k + 1)
        else k
      in
      let rec skip_ws k =
        if k < n && is_space text.[k] then skip_ws (k + 1) else k
      in
      let q = skip_ws (go (i + 3)) in
      if q < n && text.[q] = '>' then Some (q + 1) else None
    else None
  in
  (* '<...>' autolink at [i]: index just past '>' *)
  let autolink_end_at i =
    match String.index_from_opt text i '>' with
    | Some j
      when j > i + 1
           && valid_autolink (String.sub text (i + 1) (j - i - 1)) ->
        Some (j + 1)
    | _ -> None
  in
  (* bracket span starting at the '[' index [i]: (label, after).
     Brackets inside a code span, raw HTML token or autolink are
     literal: [foo <bar attr="](baz)">](/uri) labels the whole
     tag, as [a `]` b](/url) labels the code span. *)
  let bracket i =
    let rec go j d =
      if j >= n then None
      else if text.[j] = '\\' && j + 1 < n then go (j + 2) d
      else if text.[j] = '`' then (
        match skip_code_span j with
        | Some after -> go after d
        | None -> go (j + 1) d)
      else if text.[j] = '<' then (
        match autolink_end_at j with
        | Some after -> go after d
        | None -> (
            match html_end_at j with
            | Some after -> go after d
            | None -> go (j + 1) d))
      else if text.[j] = '[' then go (j + 1) (d + 1)
      else if text.[j] = ']' then
        if d = 0 then Some j else go (j + 1) (d - 1)
      else go (j + 1) d
    in
    match go (i + 1) 0 with
    | Some j -> Some (String.sub text (i + 1) (j - i - 1), j + 1)
    | None -> None
  in
  let decode_dest = decode_link_dest in
  (* [label](url "title") starting at the '[' index [i]; returns
     (label, url, index past ')', raw destination+title text).
     CommonMark: after the destination only an optional title
     (".." / '..' / (..)), whitespace-separated, may follow --
     [a](/url foo) and [a](/url "t" extra) are not links at all,
     a title-only [a]( "t") links to the empty destination, and
     a ')' inside a quoted title or an angle destination does
     not end the link.  Source mode shows the raw inside
     verbatim (angle brackets and title kept). *)
  let parse_link i =
    match bracket i with
    | Some (label, after_label)
      when after_label < n && text.[after_label] = '(' ->
        let start = after_label + 1 in
        let skip_ws q =
          let rec go q =
            if q < n && (is_space text.[q] || text.[q] = '\n') then
              go (q + 1)
            else q
          in
          go q
        in
        let title_end q =
          if q >= n then None
          else
            let opener = text.[q] in
            if opener = '"' || opener = '\'' || opener = '(' then
              let closer = if opener = '(' then ')' else opener in
              let rec go k =
                if k >= n then None
                else if
                  text.[k] = '\\' && k + 1 < n && is_punct text.[k + 1]
                then go (k + 2)
                else if opener = '(' && text.[k] = '(' then None
                else if text.[k] = closer then Some (k + 1)
                else go (k + 1)
              in
              go (q + 1)
            else None
        in
        (* optional title, then the closing ')' *)
        let finish dest q =
          let q = skip_ws q in
          if q < n && text.[q] = ')' then
            Some
              (label, decode_dest dest, q + 1, String.sub text start (q - start))
          else None
        in
        let finish_with_title dest q =
          (* [q] is just past the destination; a title here must
             be whitespace-separated from it *)
          let after_ws = skip_ws q in
          if after_ws < n && text.[after_ws] = ')' then
            finish dest after_ws
          else if after_ws = q then None
          else
            match title_end after_ws with
            | Some title_after -> finish dest title_after
            | None -> None
        in
        let pos = skip_ws start in
        if pos < n && text.[pos] = ')' then finish "" pos
        else if pos < n && text.[pos] = '<' then
          (* angle destination: no unescaped < > inside *)
          let rec close q =
            if q >= n then None
            else if
              text.[q] = '\\' && q + 1 < n && is_punct text.[q + 1]
            then close (q + 2)
            else if
              text.[q] = '<' || text.[q] = '\n' || text.[q] = '\001'
            then None
            else if text.[q] = '>' then Some q
            else close (q + 1)
          in
          (match close (pos + 1) with
           | Some e ->
               finish_with_title (String.sub text (pos + 1) (e - pos - 1))
                 (e + 1)
           | None -> None)
        else if
          pos < n
          && (text.[pos] = '"' || text.[pos] = '\'')
          && pos > start
        then
          (* title only: empty destination *)
          match title_end pos with
          | Some title_after -> finish "" title_after
          | None -> None
        else
          (* bare destination: up to whitespace or the unmatched
             ')', balanced parentheses, no control characters
             or angle brackets *)
          let rec scan q depth =
            if q >= n then None
            else if is_space text.[q] || text.[q] = '\n' then
              if depth = 0 then Some q else None
            else if
              text.[q] = '\\' && q + 1 < n && is_punct text.[q + 1]
            then scan (q + 2) depth
            else if text.[q] = '(' then scan (q + 1) (depth + 1)
            else if text.[q] = ')' then
              if depth = 0 then Some q else scan (q + 1) (depth - 1)
            else if
              Char.code text.[q] < 0x20 || text.[q] = '<'
              || text.[q] = '>'
            then None
            else scan (q + 1) depth
          in
          (match scan pos 0 with
           | Some e when e > pos ->
               finish_with_title (String.sub text pos (e - pos)) e
           | _ -> None)
    | _ -> None
  in
  (* does the label spanning [lo, hi) hold a link of its own --
     an inline link, a full/collapsed reference, or an autolink,
     at any nesting depth but not inside a code span, raw HTML
     token or image?  Such a label cannot itself be a link: the
     inner link takes precedence and the outer brackets are
     literal.  A bare [bracket] in a label is literal text
     ([[a]](/url) still links), as is an image. *)
  let label_contains_link lo hi =
    let rec go j =
      if j >= hi then false
      else if text.[j] = '\\' && j + 1 < hi then go (j + 2)
      else if text.[j] = '`' then (
        match skip_code_span j with
        | Some after when after <= hi -> go after
        | _ -> go (j + 1))
      else if text.[j] = '<' then (
        match autolink_end_at j with
        | Some after when after <= hi -> true
        | _ -> (
            match html_end_at j with
            | Some after when after <= hi -> go after
            | _ -> go (j + 1)))
      else if text.[j] = '!' && j + 1 < hi && text.[j + 1] = '[' then (
        (* an image is not a link; skip it whole so a link-shaped
           alt text does not count either *)
        match parse_link (j + 1) with
        | Some (_, _, after, _) when after <= hi -> go after
        | _ -> (
            match bracket (j + 1) with
            | Some (_, after) when after <= hi ->
                if after < hi && text.[after] = '[' then
                  match bracket after with
                  | Some (_, after2) when after2 <= hi -> go after2
                  | _ -> go after
                else go after
            | _ -> go (j + 1)))
      else if text.[j] = '[' then (
        match parse_link j with
        | Some (_, _, after, _) when after <= hi -> true
        | _ -> (
            match bracket j with
            | Some (label, after)
              when after < hi && text.[after] = '['
                   && trim label <> "" -> (
                match bracket after with
                | Some (_, after2) when after2 <= hi -> true
                | _ -> go (j + 1))
            | _ -> go (j + 1)))
      else go (j + 1)
    in
    go lo
  in
  (* find a strikethrough closing [delim] at/after [start]:
     escaped delimiters do not close, and neither do delimiters
     inside a code span, raw HTML token or link/image label *)
  let find_strike_close delim start =
    let m = String.length delim in
    let rec matches i j =
      j >= m || (text.[i + j] = delim.[j] && matches i (j + 1))
    in
    let rec go i =
      if i + m > n then None
      else if text.[i] = '\\' && i + 1 < n && is_punct text.[i + 1] then
        go (i + 2)
      else if text.[i] = '`' then (
        match skip_code_span i with
        | Some after -> go after
        | None -> go (i + 1))
      else if text.[i] = '<' then (
        match autolink_end_at i with
        | Some after -> go after
        | None -> (
            match html_end_at i with
            | Some after -> go after
            | None -> go (i + 1)))
      else if text.[i] = '!' && i + 1 < n && text.[i + 1] = '[' then (
        match parse_link (i + 1) with
        | Some (_, _, after, _) -> go after
        | None -> go (i + 1))
      else if text.[i] = '[' then (
        match parse_link i with
        | Some (label, _, after, _)
          when not
                 (label_contains_link (i + 1)
                    (i + 1 + String.length label)) ->
            go after
        | _ -> go (i + 1))
      else if
        matches i 0 && i > start
        && not (is_space text.[i - 1] || text.[i - 1] = '\n')
      then Some i
      else go (i + 1)
    in
    go start
  in
  let entity_at i =
    (* CommonMark entity references: numeric (decimal/hex, with
       the spec's replacement rules) and named. &nbsp; is U+00A0,
       not empty; an unknown name stays literal. *)
    let utf8 cp =
      let buf = Buffer.create 4 in
      Buffer.add_utf_8_uchar buf (Uchar.of_int cp);
      Buffer.contents buf
    in
    (* Named references are the full HTML5 table (Html_entities),
       not a hand-picked subset: &AElig; &eacute; &Omega; &Tab;
       &colon; all decode, an unknown name stays literal, and the
       trailing semicolon is required. *)
    let named =
      let rec scan j =
        if
          j < n
          && ((text.[j] >= 'a' && text.[j] <= 'z')
             || (text.[j] >= 'A' && text.[j] <= 'Z')
             || (text.[j] >= '0' && text.[j] <= '9'))
        then scan (j + 1)
        else j
      in
      let j = scan (i + 1) in
      if j > i + 1 && j < n && text.[j] = ';' then
        Option.map
          (fun rep -> (rep, j + 1))
          (Html_entities.lookup (String.sub text (i + 1) (j - i - 1)))
      else None
    in
    let whitespace_to_space rep =
      (* &NewLine; / &#10; decode to a newline: a literal
         newline inside a rendered line would break the line
         geometry (each string is one row), so it shows as a
         space.  &Tab; stays a literal tab (par290). *)
      String.map
        (fun c -> if c = '\n' || c = '\r' then ' ' else c)
        rep
    in
    match
      Option.map
        (fun (rep, after) -> (whitespace_to_space rep, after))
        named
    with
    | Some _ as found -> found
    | None ->
        if i + 2 < n && text.[i + 1] = '#' then
          let hex = i + 3 < n && (text.[i + 2] = 'x' || text.[i + 2] = 'X') in
          let start = if hex then i + 3 else i + 2 in
          let digit c =
            if c >= '0' && c <= '9' then Some (Char.code c - 48)
            else if hex && c >= 'a' && c <= 'f' then
              Some (Char.code c - 87)
            else if hex && c >= 'A' && c <= 'F' then
              Some (Char.code c - 55)
            else None
          in
          let rec go j acc count =
            if j < n then
              match digit text.[j] with
              | Some d when count < (if hex then 6 else 7) ->
                  go (j + 1) ((acc * if hex then 16 else 10) + d)
                    (count + 1)
              | _ -> (j, acc, count)
            else (j, acc, count)
          in
          let j, cp, count = go start 0 0 in
          if count > 0 && j < n && text.[j] = ';' then
            (* 0, surrogates and out-of-range become U+FFFD *)
            let cp =
              if cp = 0 || cp > 0x10FFFF || (cp >= 0xD800 && cp <= 0xDFFF)
              then 0xFFFD
              else cp
            in
            Some
              ( (if cp = 10 || cp = 13 then " " else utf8 cp),
                j + 1 )
          else None
        else None
  in
  let bare_autolink i =
    let starts pre = let m=String.length pre in i+m<=n && String.sub text i m=pre in
    let is_url = starts "https://"||starts "http://"||starts "ftp://"||starts "www." in
    let is_alnum c = (c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9') in
    (* GFM extended email: local@domain with a dot in the domain;
       domain labels are alnum with internal hyphens, so sentence
       punctuation after the address ("mail a@b.com.") is not part
       of it and does not kill the autolink. Returns the end index
       of the address starting at [at]. *)
    let email_end at =
      let rec local j =
        if j<n && (is_alnum text.[j] || String.contains "._%+-!#$&'*+/=?^`{|}~" text.[j])
        then local (j+1) else j in
      let j = local at in
      if j=at || j>=n || text.[j]<>'@' then None
      else
        let label j =
          if j>=n || not (is_alnum text.[j]) then None
          else
            let rec go k last_alnum =
              if k<n && is_alnum text.[k] then go (k+1) (k+1)
              else if k<n && text.[k]='-' then go (k+1) last_alnum
              else last_alnum in
            Some (go (j+1) (j+1)) in
        let rec domain j dots =
          match label j with
          | None -> None
          | Some e ->
              if e<n && text.[e]='.' then
                (match label (e+1) with
                 | Some _ -> domain (e+1) (dots+1)
                 | None -> if dots>0 then Some e else None)
              else if dots>0 then Some e else None in
        domain (j+1) 0 in
    if starts "mailto:" then
      (match email_end (i+7) with Some _ as e -> e | None -> None)
    else if starts "xmpp:" then
      (match email_end (i+5) with
       | Some e ->
           (* optional /resource, itself possibly holding @ *)
           if e<n && text.[e]='/' then
             let rec res k =
               if k<n && (is_alnum text.[k] || String.contains "._%+-@" text.[k])
               then res (k+1) else k in
             let k = res (e+1) in
             if k>e+1 then Some k else Some e
           else Some e
       | None -> None)
    else if not is_url then email_end i
    else
    (* a matched code span is an atom with precedence over the
       autolink extension: "www.example.com/`code`end" links
       only up to the backtick and the span renders as code,
       instead of the whole run link-styling verbatim; an
       unmatched backtick stays in the URL *)
    let rec go j =
      if j < n && text.[j] = '`' && skip_code_span j <> None then j
      else if j<n && not (String.contains " \t\n\001<>\"" text.[j]) then go (j+1) else j in
    let j=ref (go i) in
    let count c = let r=ref 0 in for k=i to !j-1 do if text.[k]=c then incr r done; !r in
    let trimming = ref true in
    while !trimming && !j>i do
      let last = text.[!j-1] in
      if String.contains "?!.,:*_~'" last
         || (last=')' && count ')' > count '(')
         || (last=']' && count ']' > count '[')
         || (last='}' && count '}' > count '{')
      then decr j
      else if last=';' then begin
        (* an entity-like trailing "&hl;" is not part of the URL *)
        let amp = ref None in
        for k=i to !j-2 do if text.[k]='&' then amp := Some k done;
        match !amp with
        | Some a when a+1 < !j-1
                      && String.for_all is_alnum
                           (String.sub text (a+1) (!j-a-2)) ->
            j := a
        | _ -> trimming := false
      end
      else trimming := false
    done;
    (* GFM extended autolink: www./scheme:// must be followed by
       a valid domain -- segments of alphanumerics, underscores
       and hyphens separated by periods, at least one period, and
       no underscores in the last two segments (so http://x and
       www.ex_ample.com stay plain text, while a port or path
       after the domain rides along) *)
    let domain_start =
      if starts "www." then i
      else
        let rec find_colon k =
          if k >= !j then !j
          else if text.[k] = ':' then min !j (k + 3)
          else find_colon (k + 1)
        in
        find_colon i
    in
    let domain_end =
      let rec go k =
        if
          k < !j
          && (is_alnum text.[k]
             || text.[k] = '.' || text.[k] = '-' || text.[k] = '_')
        then go (k + 1)
        else k
      in
      go domain_start
    in
    let segments =
      String.split_on_char '.'
        (String.sub text domain_start (domain_end - domain_start))
    in
    let valid_domain =
      List.length segments >= 2
      && List.for_all (fun segment -> segment <> "") segments
      &&
      let rec last_two = function
        | [ a; b ] -> [ a; b ]
        | _ :: rest -> last_two rest
        | [] -> []
      in
      List.for_all
        (fun segment -> not (contains segment "_"))
        (last_two segments)
    in
    if valid_domain && !j > i + 4 then Some !j else None in
  (* --- tokenize into atoms and emphasis delimiter runs --- *)
  let plain_atom s =
    INAtom (s, fun ctx -> span_ctx ctx s)
  in
  let label_render label (fg, bold, italic, underline, strike) =
    inline_markdown ~bold_base:bold ~italic_base:italic
      ~underline_base:underline ~strike_base:strike ~refs ~in_link:true
      ~color ~theme ~mode ~base_fg:fg label
  in
  (* a footnote reference [^label] is its own inline element,
     not a link: it conceals inside a link label or image alt
     ("[x[^1]](/u)" shows "x^1 (/u)") even though a bare
     [bracket] there stays literal. Only the shortcut form:
     followed by ( [ or : it is a link/definition instead *)
  let footnote_shortcut i =
    match bracket i with
    | Some (label, after) ->
        String.length label > 1 && label.[0] = '^'
        && (after >= n || not (String.contains "([:" text.[after]))
    | None -> false
  in
  (* an image's alt text is inline content of its own: a link
     inside it conceals like a link anywhere else
     ("![a [b](/u) c](/img)" shows "a b (/u) c", not the
     literal "[b](/u)"), unless the image itself sits in a
     link label, where links may not nest *)
  let alt_render label (fg, bold, italic, underline, strike) =
    (* [alt_link]: inline/full/collapsed-reference links in
       alt text conceal, a bare [bracket] stays literal, as
       in a link label (par332) *)
    inline_markdown ~bold_base:bold ~italic_base:italic
      ~underline_base:underline ~strike_base:strike ~refs ~in_link:true
      ~alt_link:true ~color ~theme ~mode ~base_fg:fg label
  in
  let rec tokenize i acc =
    if i >= n then List.rev acc
    else
      let c = text.[i] in
      if c = '\\' && i + 1 < n && is_punct text.[i + 1] then
        (* backslash escape: rendered shows the punctuation *)
        let raw = String.sub text i 2 in
        let shown =
          match mode with
          | Rendered -> String.sub text (i + 1) 1
          | Source -> raw
        in
        tokenize (i + 2)
          (INAtom (raw, fun ctx -> span_ctx ctx shown) :: acc)
      else if c = '`' then
        let rec ticks j =
          if j < n && text.[j] = '`' then ticks (j + 1) else j
        in
        let open_end = ticks i in
        let count = open_end - i in
        (match skip_code_span i with
         | Some after ->
             let j = after - count in
             let inner_raw =
               (* line endings in a code span become spaces,
                  hard-break sentinel included *)
               replace_all ~pattern:"\001" ~with_:" "
                (replace_all ~pattern:"\n" ~with_:" "
                   (String.sub text open_end (j - open_end)))
             in
             let inner =
               (* one leading+trailing space stripped when both
                  present and the content is not all spaces *)
               let len = String.length inner_raw in
               if
                 len > 2 && inner_raw.[0] = ' '
                 && inner_raw.[len - 1] = ' ' && trim inner_raw <> ""
               then String.sub inner_raw 1 (len - 2)
               else inner_raw
             in
             let raw = String.sub text i (after - i) in
             let shown =
               match mode with Rendered -> inner | Source -> raw
             in
             (* session-link.ts: a code span links only when it
                is exactly a session ID (fence-stripped), so a
                command holding one stays copyable; the fences
                stay plain code segments around the link *)
             let code_mention =
               if session_label = None || in_link then None
               else
                 match
                   Session_mention.parse_mention
                     (Session_mention.strip_code_fence raw)
                 with
                 | Some id -> (
                     match session_label_of id with
                     | Some label -> Some (id, label)
                     | None -> None)
                 | None -> None
             in
             (* a code span holding exactly an existing file path
                links the same way (fences stay code segments) *)
             let code_file =
               if code_mention <> None then None
               else
                 match File_preview.candidate_at inner 0 with
                 | Some (stop, cand) when stop = String.length inner ->
                     file_resolve cand
                 | _ -> None
             in
             let render ctx =
               let _, bold, italic, underline, strike = ctx in
               match (code_mention, code_file) with
               | None, Some target ->
                   (match mode with
                    | Rendered -> file_link_ctx ctx target inner
                    | Source ->
                        span_ctx (md.code, bold, italic, underline, strike)
                          "`"
                        ^ file_link_ctx ctx target inner
                        ^ span_ctx (md.code, bold, italic, underline, strike)
                            "`")
               | None, None ->
                   span_ctx (md.code, bold, italic, underline, strike)
                     shown
               | Some (_id, label), _ ->
                   Session_mention.link_segments
                     ~conceal:(mode = Rendered) ~table_cell:false
                     ~is_link:false ~is_code:true
                     ~label_of:(fun _ -> Some label) raw
                   |> List.map (function
                        | Session_mention.Plain s ->
                            span_ctx
                              (md.code, bold, italic, underline, strike)
                              s
                        | Session_mention.Link { text; target } ->
                            span_ctx (md.link, bold, italic, true, strike)
                              (session_link_shown target text))
                   |> String.concat ""
             in
             tokenize after (INAtom (raw, render) :: acc)
         | None ->
             tokenize open_end
               (plain_atom (String.sub text i count) :: acc))
      else if c = '&' && entity_at i <> None then (
        match entity_at i with
        | Some (rep, after) ->
            let raw = String.sub text i (after - i) in
            let shown =
              match mode with Rendered -> rep | Source -> raw
            in
            tokenize after
              (INAtom
                 ( raw,
                   fun (_, bold, italic, underline, strike) ->
                     span_ctx
                       ( theme.Tui_theme.syntax.string_,
                         bold, italic, underline, strike )
                       shown )
               :: acc)
        | None -> plain_run i acc)
      else if
        (* reference / collapsed / shortcut link, image ref:
           conceal brackets + label (markdown_inline query).  A
           link label may hold an image ([![alt](/i)](/url) shows
           "alt (/url)") though not another link, so the image
           forms stay live under [in_link]; a label holding a
           link of its own is not a link at all (the inner link
           wins), so it falls through to literal text. *)
        ((not in_link) || alt_link || c = '!'
         || (c = '[' && footnote_shortcut i))
        && (c = '[' || (c = '!' && i + 1 < n && text.[i + 1] = '['))
        && parse_link (if c = '!' then i + 1 else i) = None
        && bracket (if c = '!' then i + 1 else i) <> None
        && not
             (c = '['
             &&
             match bracket i with
             | Some (label, _) ->
                 label_contains_link (i + 1)
                   (i + 1 + String.length label)
             | None -> false)
      then
        let img = c = '!' in
        let open_i = if img then i + 1 else i in
        (match bracket open_i with
         | Some (label, after) ->
             let full =
               if after < n && text.[after] = '[' then
                 match bracket after with
                 | Some (lab2, after2) ->
                     (* a link label must hold a non-whitespace
                        character: "[a][ ]" is a shortcut plus a
                        literal "[ ]", not a full reference (the
                        image form already shows it that way);
                        the collapsed "[a][]" stays a reference.
                        The link text itself may be empty or
                        whitespace when the reference label is
                        not: "[][foo]", "[ ][foo]" and the image
                        forms are full references, while the
                        collapsed "[][]" / "[ ][]" and a bare
                        "[]" stay literal, their label being
                        the empty/whitespace text *)
                     if lab2 <> "" && trim lab2 = "" then
                       if trim label = "" then None
                       else Some ("", after)
                     else if lab2 = "" && trim label = "" then None
                     else Some (lab2, after2)
                 | None -> None
               else if after < n && text.[after] = ':' then
                 (* definition line: [label]: shown verbatim --
                    only a well-formed definition (destination
                    plus optional title filling the line, or a
                    footnote label) at the line start; a
                    lookalike with junk after it is paragraph
                    text and the bracket conceals as a shortcut *)
                 let at_line_start =
                   let rec go q = q >= i || (text.[q] = ' ' && go (q + 1)) in
                   i <= 3 && go 0
                 in
                 let valid_def =
                   if String.length label > 0 && label.[0] = '^' then
                     true
                   else
                     let skip_ws q =
                       let rec go q =
                         if q < n && is_space text.[q] then go (q + 1)
                         else q
                       in
                       go q
                     in
                     let dest_end q =
                       if q >= n then None
                       else if text.[q] = '<' then
                         let rec go q =
                           if q >= n then None
                           else if text.[q] = '\\' && q + 1 < n then
                             go (q + 2)
                           else if text.[q] = '<' || text.[q] = '\001'
                           then None
                           else if text.[q] = '>' then Some (q + 1)
                           else go (q + 1)
                         in
                         go (q + 1)
                       else
                         let rec go q depth =
                           if q >= n || is_space text.[q] then
                             if depth = 0 then Some q else None
                           else if text.[q] = '\\' && q + 1 < n then
                             go (q + 2) depth
                           else if text.[q] = '(' then
                             go (q + 1) (depth + 1)
                           else if text.[q] = ')' then
                             if depth = 0 then None
                             else go (q + 1) (depth - 1)
                           else if
                             Char.code text.[q] < 0x20
                             || text.[q] = '<' || text.[q] = '>'
                           then None
                           else go (q + 1) depth
                         in
                         go q 0
                     in
                     let pos = skip_ws (after + 1) in
                     (* a bare "[label]:" with nothing after it
                        has no destination: not a definition,
                        the shortcut conceals (par428) *)
                     if pos >= n then false
                     else
                       match dest_end pos with
                       | None -> false
                       | Some dest_after ->
                           let q = skip_ws dest_after in
                           if q >= n then true
                           else if q = dest_after then false
                           else if
                             text.[q] = '"' || text.[q] = '\''
                             || text.[q] = '('
                           then
                             let closer =
                               if text.[q] = '(' then ')' else text.[q]
                             in
                             let rec go q =
                               if q >= n then None
                               else if text.[q] = '\\' && q + 1 < n then
                                 go (q + 2)
                               else if text.[q] = closer then
                                 Some (q + 1)
                               else go (q + 1)
                             in
                             (match go (q + 1) with
                              | Some title_after ->
                                  skip_ws title_after >= n
                              | None -> false)
                           else false
                 in
                 if at_line_start && valid_def then
                   Some ("\000def", after)
                 else if trim label = "" then None
                 else Some ("", after)
               else if trim label = "" then None
               else Some ("", after)
             in
             (match full with
              | Some (lab2, after2)
                when alt_link && not img && lab2 = ""
                     && after2 = after
                     && not (footnote_shortcut i) ->
                  plain_run i acc
              | Some (lab2, after2) ->
                  let raw = String.sub text i (after2 - i) in
                  (* a reference whose definition destination is
                     an existing file opens the preview on click,
                     through the same resolver (existence,
                     sensitive-file refusal on open) as an inline
                     link target; an undefined reference, a
                     footnote and the definition line itself
                     never link, and the shown text is unchanged *)
                  let file_target =
                    if lab2 = "\000def" then None
                    else
                      let ref_label =
                        if lab2 = "" then label else lab2
                      in
                      match
                        List.assoc_opt
                          (normalize_ref_label ref_label)
                          refs
                      with
                      | Some dest -> file_resolve dest
                      | None -> None
                  in
                  let render ctx =
                    let _, bold, italic, _, strike = ctx in
                    let link_ctx =
                      (md.link_text, bold, italic, true, strike)
                    in
                    let shown =
                      match mode with
                      | Rendered ->
                          if lab2 = "\000def" then
                            span_ctx link_ctx ("[" ^ label ^ "]")
                          else if img then
                          (* a full-reference image conceals its
                             label like the link form and the
                             collapsed/shortcut image forms:
                             "![alt][foo]" shows just the alt,
                             not "alt[foo]" (the whitespace-label
                             fallback above ends the token before
                             the second bracket, so "![a][ ]"
                             still shows "a[ ]") *)
                            span_ctx link_ctx (alt_render label ctx)
                          else
                            span_ctx link_ctx (label_render label ctx)
                      | Source -> span_ctx link_ctx raw
                    in
                    match file_target with
                    | Some target -> file_link_shown target shown
                    | None -> shown
                  in
                  tokenize after2 (INAtom (raw, render) :: acc)
              | None -> plain_run i acc)
         | None -> plain_run i acc)
      else if
        (* GFM bare autolink at a word boundary *)
        ((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
         || (c >= '0' && c <= '9'))
        && (i = 0 || String.contains " \t\n\001(*_~" text.[i - 1])
        && bare_autolink i <> None
      then (
        match bare_autolink i with
        | Some j ->
            let raw = String.sub text i (j - i) in
            tokenize j
              (INAtom
                 ( raw,
                   fun (_, bold, italic, _, strike) ->
                     span_ctx (md.link, bold, italic, true, strike) raw )
               :: acc)
        | None -> plain_run i acc)
      else if
        c = '!' && i + 1 < n && text.[i + 1] = '['
        && parse_link (i + 1) <> None
      then (
        match parse_link (i + 1) with
        | Some (label, url, after, raw_inside) ->
            let raw = String.sub text i (after - i) in
            let file_target = file_resolve url in
            let render ctx =
              let _, bold, italic, _, strike = ctx in
              let shown =
                match mode with
                | Rendered ->
                    span_ctx
                      (md.link_text, bold, italic, true, strike)
                      (alt_render label ctx)
                | Source ->
                    span_ctx
                      (md.link_text, bold, italic, true, strike)
                      ("![" ^ label ^ "]")
                    ^ span_ctx (md.link, bold, italic, true, strike)
                        ("(" ^ raw_inside ^ ")")
              in
              match file_target with
              | Some target -> file_link_shown target shown
              | None -> shown
            in
            tokenize after (INAtom (raw, render) :: acc)
        | None -> plain_run i acc)
      else if
        ((not in_link) || alt_link) && c = '[' && parse_link i <> None
        &&
        (match parse_link i with
         | Some (label, _, _, _) ->
             not
               (label_contains_link (i + 1)
                  (i + 1 + String.length label))
         | None -> false)
      then (
        match parse_link i with
        | Some (label, url, after, raw_inside) ->
            let raw = String.sub text i (after - i) in
            (* a markdown link whose target is an existing file
               opens the preview on click (label and shown url) *)
            let file_target = file_resolve url in
            let render ctx =
              let _, bold, italic, _, strike = ctx in
              let shown =
                match mode with
                | Rendered ->
                    span_ctx
                      (md.link_text, bold, italic, true, strike)
                      (label_render label ctx)
                    ^ span_ctx ctx " ("
                    ^ span_ctx (md.link, bold, italic, true, strike) url
                    ^ span_ctx ctx ")"
                | Source ->
                    span_ctx
                      (md.link_text, bold, italic, true, strike)
                      ("[" ^ label ^ "]")
                    ^ span_ctx (md.link, bold, italic, true, strike)
                        ("(" ^ raw_inside ^ ")")
              in
              match file_target with
              | Some target -> file_link_shown target shown
              | None -> shown
            in
            tokenize after (INAtom (raw, render) :: acc)
        | None -> plain_run i acc)
      else if c = '<' then
        (* uri/email autolink (CommonMark), else raw HTML token
           verbatim (no markdown parsing inside), else plain *)
        match autolink_end_at i with
        | Some after ->
            let url = String.sub text (i + 1) (after - i - 2) in
            let raw = String.sub text i (after - i) in
            let shown =
              match mode with Rendered -> url | Source -> raw
            in
            tokenize after
              (INAtom
                 ( raw,
                   fun (_, bold, italic, _, strike) ->
                     span_ctx (md.link, bold, italic, true, strike) shown )
               :: acc)
        | None -> (
            match html_end_at i with
            | Some after ->
                tokenize after
                  (plain_atom (String.sub text i (after - i)) :: acc)
            | None -> plain_run i acc)
      else if
        c = '~' && i + 1 < n && text.[i + 1] = '~' && i + 2 < n
        && not (is_space text.[i + 2] || text.[i + 2] = '\n')
        && find_strike_close "~~" (i + 2) <> None
      then (
        match find_strike_close "~~" (i + 2) with
        | Some j ->
            let inner = String.sub text (i + 2) (j - i - 2) in
            let raw = String.sub text i (j + 2 - i) in
            let render ctx =
              let _, bold, italic, underline, _ = ctx in
              let strike_ctx =
                (theme.Tui_theme.text_muted, bold, italic, underline, true)
              in
              match mode with
              | Rendered ->
                  inline_markdown ~bold_base:bold ~italic_base:italic
                    ~underline_base:underline ~strike_base:true ~refs
                    ~in_link ~alt_link ?session_label
                    ~session_link_targets ?file_link ~file_link_targets
                    ~color ~theme ~mode
                    ~base_fg:theme.Tui_theme.text_muted inner
              | Source when has_labelled_mention inner ->
                  (* source mode keeps the markers but the mention
                     inside still paints as a link *)
                  span_ctx strike_ctx "~~"
                  ^ inline_markdown ~bold_base:bold ~italic_base:italic
                      ~underline_base:underline ~strike_base:true ~refs
                      ~in_link ~alt_link ?session_label
                      ~session_link_targets ?file_link ~file_link_targets
                      ~color ~theme ~mode
                      ~base_fg:theme.Tui_theme.text_muted inner
                  ^ span_ctx strike_ctx "~~"
              | Source -> span_ctx strike_ctx raw
            in
            tokenize (j + 2) (INAtom (raw, render) :: acc)
        | None -> plain_run i acc)
      else if
        c = '~' && i + 1 < n && text.[i + 1] <> '~'
        && not (is_space text.[i + 1] || text.[i + 1] = '\n')
        && find_strike_close "~" (i + 1) <> None
      then (
        match find_strike_close "~" (i + 1) with
        | Some j ->
            let inner = String.sub text (i + 1) (j - i - 1) in
            let raw = String.sub text i (j + 1 - i) in
            let render ctx =
              let _, bold, italic, underline, _ = ctx in
              let strike_ctx =
                (theme.Tui_theme.text_muted, bold, italic, underline, true)
              in
              match mode with
              | Rendered ->
                  inline_markdown ~bold_base:bold ~italic_base:italic
                    ~underline_base:underline ~strike_base:true ~refs
                    ~in_link ~alt_link ?session_label
                    ~session_link_targets ?file_link ~file_link_targets
                    ~color ~theme ~mode
                    ~base_fg:theme.Tui_theme.text_muted inner
              | Source when has_labelled_mention inner ->
                  (* source mode keeps the markers but the mention
                     inside still paints as a link *)
                  span_ctx strike_ctx "~"
                  ^ inline_markdown ~bold_base:bold ~italic_base:italic
                      ~underline_base:underline ~strike_base:true ~refs
                      ~in_link ~alt_link ?session_label
                      ~session_link_targets ?file_link ~file_link_targets
                      ~color ~theme ~mode
                      ~base_fg:theme.Tui_theme.text_muted inner
                  ^ span_ctx strike_ctx "~"
              | Source -> span_ctx strike_ctx raw
            in
            tokenize (j + 1) (INAtom (raw, render) :: acc)
        | None -> plain_run i acc)
      else if c = '*' || c = '_' then
        let rec run j =
          if j < n && text.[j] = c then run (j + 1) else j
        in
        let after = run i in
        let len = after - i in
        tokenize after
          (INDelim (c, ref len, can_open c i len, can_close c i len)
           :: acc)
      else if
        (* session-link.ts inline hook: a complete ses_ mention
           in prose/heading text (link spans and table cells
           never reach here: labels render with [in_link], table
           cells get no resolver). An unlabelled mention stays
           one plain atom, byte-identical to the plain run it
           replaces. *)
        session_label <> None && not in_link
        && (c = 's' || c = '@')
        && Session_mention.mention_at text i <> None
      then (
        match Session_mention.mention_at text i with
        | Some mention ->
            let render ctx =
              match session_label_of mention.id with
              | None -> span_ctx ctx mention.text
              | Some label ->
                  session_link_ctx ctx mention.id
                    (if mode = Rendered then "@" ^ label
                     else mention.text)
            in
            tokenize mention.end_ (INAtom (mention.text, render) :: acc)
        | None -> plain_run i acc)
      else if
        (* bare file path in prose: paints only when the file
           exists (resolver), so path-shaped prose stays plain *)
        file_link <> None && not in_link
        && File_preview.boundary_before text i
        && (match File_preview.candidate_at text i with
            | Some (_, cand) -> file_resolve cand <> None
            | None -> false)
      then (
        match File_preview.candidate_at text i with
        | Some (stop, cand) -> (
            match file_resolve cand with
            | Some target ->
                tokenize stop
                  (INAtom
                     (cand, fun ctx -> file_link_ctx ctx target cand)
                   :: acc)
            | None -> plain_run i acc)
        | None -> plain_run i acc)
      else plain_run i acc
  and plain_run i acc =
    (* plain text up to the next special construct; the first
       character is always taken, so a special character that
       formed nothing stays literal and scanning continues after
       it *)
    let rec stop_at j =
      if j >= n then j
      else if
        j > i
        && ((text.[j] >= 'a' && text.[j] <= 'z')
           || (text.[j] >= 'A' && text.[j] <= 'Z')
           || (text.[j] >= '0' && text.[j] <= '9'))
        && String.contains " \t\n\001(*_~" text.[j - 1]
        && bare_autolink j <> None
      then j
      else if
        (* a session mention starts here: the plain run stops so
           tokenize can paint it as one link atom (its '_' would
           otherwise split it into a delimiter) *)
        j > i && session_label <> None && not in_link
        && (text.[j] = 's' || text.[j] = '@')
        && Session_mention.mention_at text j <> None
      then j
      else if
        (* an existing-file path starts here: stop so tokenize
           paints it as one link atom *)
        j > i && file_link <> None && not in_link
        && File_preview.boundary_before text j
        && (match File_preview.candidate_at text j with
            | Some (_, cand) -> file_resolve cand <> None
            | None -> false)
      then j
      else if j = i then stop_at (j + 1)
      else
        match text.[j] with
        | '*' | '_' | '`' | '[' | '<' | '~' | '\\' | '&' -> j
        | '!' when j + 1 < n && text.[j + 1] = '[' -> j
        | _ -> stop_at (j + 1)
    in
    let j = stop_at i in
    tokenize j (plain_atom (String.sub text i (j - i)) :: acc)
  in
  (* --- CommonMark emphasis: delimiter-stack matching --- *)
  let raw_of = function
    | INAtom (raw, _) -> raw
    | INEm (raw, _) -> raw
    | INStrong (raw, _) -> raw
    | INDelim (c, remaining, _, _) -> String.make !remaining c
  in
  let process_emphasis nodes =
    let slots =
      List.map
        (fun node -> { dll_node = node; dll_prev = None; dll_next = None })
        nodes
    in
    let rec link = function
      | a :: (b :: _ as rest) ->
          a.dll_next <- Some b;
          b.dll_prev <- Some a;
          link rest
      | _ -> ()
    in
    link slots;
    let head = ref (match slots with s :: _ -> Some s | [] -> None) in
    let unlink slot =
      (match slot.dll_prev with
       | Some prev -> prev.dll_next <- slot.dll_next
       | None -> head := slot.dll_next);
      (match slot.dll_next with
       | Some next -> next.dll_prev <- slot.dll_prev
       | None -> ())
    in
    (* openers before the current position, nearest first *)
    let openers = ref [] in
    let rec collect_between slot closer acc =
      match slot with
      | Some s when s != closer ->
          collect_between s.dll_next closer (s.dll_node :: acc)
      | _ -> List.rev acc
    in
    let try_match closer c remaining can_open_closer =
      (* nearest preceding opener of the same character that the
         rule of three allows *)
      let rec search = function
        | [] -> None
        | opener :: rest -> (
            match opener.dll_node with
            | INDelim (oc, oremaining, _, ocan_close)
              when oc = c && !oremaining > 0 ->
                if
                  (can_open_closer || ocan_close)
                  && (!oremaining + !remaining) mod 3 = 0
                  && not (!oremaining mod 3 = 0 && !remaining mod 3 = 0)
                then search rest
                else Some opener
            | _ -> search rest)
      in
      match search !openers with
      | None -> false
      | Some opener -> (
          match opener.dll_node with
          | INDelim (_, oremaining, _, _) ->
              let use = if !oremaining >= 2 && !remaining >= 2 then 2 else 1 in
              let children =
                collect_between opener.dll_next closer []
              in
              let raw =
                String.make use c
                ^ String.concat "" (List.map raw_of children)
                ^ String.make use c
              in
              let wrapped =
                if use = 2 then INStrong (raw, children)
                else INEm (raw, children)
              in
              let slot =
                { dll_node = wrapped; dll_prev = Some opener;
                  dll_next = Some closer }
              in
              opener.dll_next <- Some slot;
              closer.dll_prev <- Some slot;
              (* delimiters between the pair can no longer match
                 anything outside it: they are exactly the openers
                 above [opener] in the stack *)
              let rec drop_above = function
                | [] -> []
                | o :: rest when o == opener -> o :: rest
                | _ :: rest -> drop_above rest
              in
              openers := drop_above !openers;
              oremaining := !oremaining - use;
              remaining := !remaining - use;
              if !oremaining = 0 then begin
                unlink opener;
                openers := List.filter (fun o -> o != opener) !openers
              end;
              true
          | _ -> false)
    in
    let rec walk slot =
      match slot with
      | None -> ()
      | Some s -> (
          match s.dll_node with
          | INDelim (c, remaining, can_open_d, can_close_d) ->
              if can_close_d then
                while !remaining > 0 && try_match s c remaining can_open_d
                do
                  ()
                done;
              let next = s.dll_next in
              if !remaining = 0 then unlink s
              else if can_open_d then openers := s :: !openers;
              walk next
          | _ -> walk s.dll_next)
    in
    walk !head;
    let rec collect slot acc =
      match slot with
      | None -> List.rev acc
      | Some s -> collect s.dll_next (s.dll_node :: acc)
    in
    collect !head []
  in
  let rec render_node ctx node =
    let _fg, bold, italic, underline, strike = ctx in
    match node with
    | INAtom (_, render) -> render ctx
    | INDelim (c, remaining, _, _) ->
        span_ctx ctx (String.make !remaining c)
    | INEm (raw, children) -> (
        let em_ctx = (md.emphasis, bold, true, underline, strike) in
        match mode with
        | Rendered -> render_nodes em_ctx children
        | Source when has_labelled_mention raw ->
            (* markers stay, the mention inside paints as a link *)
            let marker = String.make 1 raw.[0] in
            span_ctx em_ctx marker
            ^ render_nodes em_ctx children
            ^ span_ctx em_ctx marker
        | Source -> span_ctx em_ctx raw)
    | INStrong (raw, children) -> (
        let strong_ctx = (md.strong, true, italic, underline, strike) in
        match mode with
        | Rendered -> render_nodes strong_ctx children
        | Source when has_labelled_mention raw ->
            let marker = String.make 2 raw.[0] in
            span_ctx strong_ctx marker
            ^ render_nodes strong_ctx children
            ^ span_ctx strong_ctx marker
        | Source -> span_ctx strong_ctx raw)
  and render_nodes ctx nodes =
    String.concat "" (List.map (render_node ctx) nodes)
  in
  render_nodes
    (base_fg, bold_base, italic_base, underline_base, strike_base)
    (process_emphasis (tokenize 0 []))


(* Syntax highlight for fenced code (theme.syntax tokens through
   the generateSyntax scope rules, theme/src/tui/syntax.ts):
   comment italic, keyword italic (import/export/from upright),
   variable/parameter/property/method-call in variable color,
   function definition in function color, type/module/class in
   type color, builtin types/variables in feedback.error,
   boolean/constant in number color, operators and delimiters in
   operator color, brackets in punctuation color. The original
   uses tree-sitter captures; this is a single-line tokenizer
   approximating the same scopes. *)
let syntax_keywords =
  [
    "let"; "in"; "fun"; "function"; "return"; "if"; "then"; "else";
    "match"; "with"; "module"; "type"; "const"; "var"; "class";
    "new"; "for"; "while"; "do"; "done"; "begin"; "end"; "try";
    "exception"; "raise"; "async"; "await"; "yield"; "switch";
    "case"; "break"; "continue"; "def"; "elif"; "pass"; "lambda";
    "fn"; "pub"; "struct"; "impl"; "enum"; "trait"; "package";
    "go"; "defer"; "select"; "interface"; "extends"; "public";
    "private"; "static"; "of"; "and"; "or"; "not"; "when"; "val";
    "rec"; "mutable"; "ref"; "open"; "include"; "typeof";
    "instanceof"; "void"; "delete"; "in"; "is"; "as"; "where";
    "guard"; "defer"; "fallthrough"; "goto"; "sizeof"; "using";
    "namespace"; "template"; "typename"; "virtual"; "override";
    "final"; "abstract"; "readonly"; "declare"; "keyof"; "infer";
    "satisfies"; "asserts"; "get"; "set"; "constructor";
  ]

(* keyword.import / keyword.export: keyword color, not italic *)
let syntax_import_keywords =
  [ "import"; "from"; "export"; "require"; "use"; "mod"; "extern" ]

(* type.builtin / variable.builtin: feedback.error *)
let syntax_builtins =
  [
    "string"; "number"; "boolean"; "any"; "unknown"; "never";
    "object"; "symbol"; "bigint"; "undefined"; "this"; "self";
    "super"; "console"; "Math"; "JSON"; "Promise"; "Array";
    "Object"; "String"; "Number"; "Boolean"; "Error"; "Map";
    "Set"; "Date"; "RegExp"; "globalThis"; "process"; "Buffer";
    "int"; "float"; "double"; "char"; "bool"; "long"; "short";
    "unsigned"; "size_t"; "i32"; "i64"; "u32"; "u64"; "f32";
    "f64"; "usize"; "isize"; "str"; "String"; "Vec"; "Option";
    "Result"; "Some"; "None"; "Ok"; "Err";
  ]

(* boolean / constant: number color *)
let syntax_constants =
  [
    "true"; "false"; "null"; "nil"; "True"; "False"; "None";
    "undefined"; "NaN"; "Infinity";
  ]

(* Fence info string -> canonical language (opentui <code
   filetype>: tree-sitter grammar chosen by the fence language;
   no/unknown language renders plain code-block text). *)
let normalize_syntax_lang = function
  | None -> None
  | Some raw ->
      let raw =
        let t = trim raw in
        let cut =
          let rec go i =
            if i >= String.length t then i
            else if t.[i] = ' ' || t.[i] = '\t' then i
            else go (i + 1)
          in
          go 0
        in
        String.lowercase_ascii (String.sub t 0 cut)
      in
      let raw =
        match String.split_on_char '{' raw with
        | first :: _ -> first
        | [] -> raw
      in
      (match raw with
       | "" | "text" | "txt" | "plain" | "plaintext" | "none" -> None
       | "ts" | "tsx" | "typescript" -> Some "typescript"
       | "js" | "jsx" | "javascript" | "mjs" | "cjs" -> Some "javascript"
       | "py" | "python" | "python3" -> Some "python"
       | "sh" | "bash" | "zsh" | "shell" | "console" | "fish" -> Some "bash"
       | "ps1" | "powershell" | "pwsh" -> Some "powershell"
       | "yml" | "yaml" -> Some "yaml"
       | "json" | "jsonc" | "json5" -> Some raw
       | "md" | "markdown" | "mdx" -> Some "markdown"
       | "diff" | "patch" -> Some "diff"
       | "rs" | "rust" -> Some "rust"
       | "ml" | "ocaml" -> Some "ocaml"
       | "rb" | "ruby" -> Some "ruby"
       | "golang" | "go" -> Some "go"
       | "c" | "h" -> Some "c"
       | "cpp" | "c++" | "cc" | "cxx" | "hpp" -> Some "cpp"
       | "cs" | "csharp" -> Some "csharp"
       | "kt" | "kotlin" -> Some "kotlin"
       | "html" | "xml" | "svg" | "vue" | "svelte" -> Some "html"
       | "css" | "scss" | "less" -> Some raw
       | "sql" | "mysql" | "postgres" | "postgresql" | "sqlite" -> Some "sql"
       | "toml" | "ini" | "conf" | "dockerfile" | "makefile" | "make"
       | "lua" | "haskell" | "hs" | "java" | "php" | "swift" | "scala"
       | "r" | "julia" | "elixir" | "erlang" | "perl" | "vim" | "graphql"
       | "proto" | "protobuf" | "zig" | "nim" | "dart" | "groovy"
       (* parsers-config.ts filetypes with no alias above *)
       | "hcl" | "clojure" | "nix" | "fsharp" | "agda" ->
           Some raw
       | _ -> None)

let syntax_lang_keywords = function
  | Some "python" ->
      [ "and"; "as"; "assert"; "async"; "await"; "break"; "class";
        "continue"; "def"; "del"; "elif"; "else"; "except"; "finally";
        "for"; "from"; "global"; "if"; "import"; "in"; "is"; "lambda";
        "nonlocal"; "not"; "or"; "pass"; "raise"; "return"; "try";
        "while"; "with"; "yield"; "match"; "case" ]
  | Some ("bash" | "powershell") ->
      [ "if"; "then"; "else"; "elif"; "fi"; "for"; "while"; "until";
        "do"; "done"; "case"; "esac"; "function"; "return"; "local";
        "export"; "in"; "select"; "time"; "coproc" ]
  | Some ("javascript" | "typescript") ->
      [ "async"; "await"; "break"; "case"; "catch"; "class"; "const";
        "continue"; "debugger"; "default"; "delete"; "do"; "else";
        "export"; "extends"; "finally"; "for"; "function"; "if";
        "import"; "in"; "instanceof"; "let"; "new"; "of"; "return";
        "static"; "super"; "switch"; "this"; "throw"; "try"; "typeof";
        "var"; "void"; "while"; "yield"; "interface"; "type"; "enum";
        "namespace"; "declare"; "readonly"; "abstract"; "implements";
        "keyof"; "infer"; "satisfies"; "as"; "is"; "get"; "set" ]
  | Some "go" ->
      [ "break"; "case"; "chan"; "const"; "continue"; "default"; "defer";
        "else"; "fallthrough"; "for"; "func"; "go"; "goto"; "if";
        "import"; "interface"; "map"; "package"; "range"; "return";
        "select"; "struct"; "switch"; "type"; "var" ]
  | Some "rust" ->
      [ "as"; "async"; "await"; "break"; "const"; "continue"; "crate";
        "dyn"; "else"; "enum"; "extern"; "fn"; "for"; "if"; "impl";
        "in"; "let"; "loop"; "match"; "mod"; "move"; "mut"; "pub";
        "ref"; "return"; "self"; "static"; "struct"; "super"; "trait";
        "type"; "unsafe"; "use"; "where"; "while" ]
  | Some "ocaml" ->
      [ "and"; "as"; "assert"; "begin"; "class"; "constraint"; "do";
        "done"; "downto"; "else"; "end"; "exception"; "external";
        "for"; "fun"; "function"; "functor"; "if"; "in"; "include";
        "inherit"; "initializer"; "lazy"; "let"; "match"; "method";
        "module"; "mutable"; "new"; "nonrec"; "object"; "of"; "open";
        "or"; "private"; "rec"; "sig"; "struct"; "then"; "to"; "try";
        "type"; "val"; "virtual"; "when"; "while"; "with" ]
  | Some "sql" ->
      [ "select"; "from"; "where"; "insert"; "into"; "update"; "delete";
        "create"; "table"; "drop"; "alter"; "join"; "left"; "right";
        "inner"; "outer"; "on"; "group"; "by"; "order"; "limit";
        "offset"; "having"; "union"; "all"; "distinct"; "as"; "and";
        "or"; "not"; "null"; "primary"; "key"; "values"; "set";
        "case"; "when"; "then"; "else"; "end"; "between"; "like";
        "in"; "is"; "exists"; "index"; "view"; "begin"; "commit";
        "rollback"; "transaction" ]
  | Some "ruby" ->
      [ "alias"; "and"; "begin"; "break"; "case"; "class"; "def";
        "defined"; "do"; "else"; "elsif"; "end"; "ensure"; "for"; "if";
        "in"; "module"; "next"; "not"; "or"; "redo"; "rescue"; "retry";
        "return"; "self"; "super"; "then"; "undef"; "unless"; "until";
        "when"; "while"; "yield"; "require"; "attr_accessor" ]
  | Some "lua" ->
      [ "and"; "break"; "do"; "else"; "elseif"; "end"; "for";
        "function"; "goto"; "if"; "in"; "local"; "not"; "or"; "repeat";
        "return"; "then"; "until"; "while" ]
  | Some "clojure" ->
      [ "def"; "defn"; "defmacro"; "let"; "if"; "when"; "cond"; "case";
        "fn"; "loop"; "recur"; "do"; "quote"; "var"; "try"; "catch";
        "finally"; "throw"; "ns"; "require"; "import"; "in-ns"; "refer" ]
  | Some "nix" ->
      [ "let"; "in"; "if"; "then"; "else"; "with"; "rec"; "inherit";
        "import"; "assert"; "or" ]
  | Some "hcl" ->
      [ "resource"; "data"; "variable"; "output"; "provider"; "module";
        "terraform"; "locals"; "true"; "false"; "null"; "for"; "in";
        "if"; "else"; "endif"; "endfor" ]
  | Some ("fsharp" | "agda") ->
      [ "let"; "in"; "fun"; "function"; "match"; "with"; "module";
        "type"; "open"; "namespace"; "member"; "abstract"; "new";
        "mutable"; "rec"; "and"; "or"; "not"; "if"; "then"; "else";
        "elif"; "for"; "while"; "do"; "done"; "begin"; "end"; "try";
        "finally"; "exception"; "raise"; "async"; "await"; "yield";
        "return"; "val"; "private"; "internal"; "public"; "static";
        "override"; "inherit"; "data"; "where"; "postulate"; "record";
        "Set"; "Prop" ]
  | Some ("c" | "cpp" | "java" | "csharp" | "kotlin" | "swift"
         | "scala" | "php" | "dart" | "groovy" | "zig") ->
      syntax_keywords
  | Some _ -> syntax_keywords
  | None -> []

let rec syntax_line ?lang ~color ~theme line =
  let lang = normalize_syntax_lang lang in
  let syn = theme.Tui_theme.syntax in
  let md = theme.Tui_theme.markdown in
  let error_fg = theme.Tui_theme.text_feedback_error.base in
  let buf = Buffer.create (String.length line * 2) in
  let emit ?(bold = false) ?(italic = false) ?bg fg text =
    if text <> "" then
      Buffer.add_string buf
        (Tui_theme.style ~enabled:color ~fg ?bg ~bold ~italic text)
  in
  let n = String.length line in
  let is_ident_start c =
    (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || c = '_' || c = '$'
    || Char.code c >= 0x80
  in
  let is_ident c = is_ident_start c || (c >= '0' && c <= '9') || c = '\''
  in
  (* previous significant word, for function-definition names *)
  let prev_word = ref "" in
  let prev_char = ref ' ' in
  let keywords = syntax_lang_keywords lang in
  let hash_comment =
    match lang with
    | Some
        ("python" | "bash" | "powershell" | "ruby" | "perl" | "yaml"
        | "toml" | "r" | "julia" | "elixir" | "makefile" | "make"
        | "dockerfile" | "ini" | "conf" | "vim" | "hcl" | "nix") ->
        true
    | _ -> false
  in
  let slash_comment =
    match lang with
    | Some
        ("javascript" | "typescript" | "java" | "c" | "cpp" | "go"
        | "rust" | "php" | "swift" | "kotlin" | "scala" | "csharp"
        | "scss" | "less" | "jsonc" | "json5" | "dart" | "groovy"
        | "zig" | "proto" | "protobuf" | "fsharp" | "hcl") ->
        true
    | _ -> false
  in
  let dash_comment =
    match lang with
    | Some ("sql" | "lua" | "haskell" | "hs" | "agda") -> true
    | _ -> false
  in
  let semicolon_comment = lang = Some "clojure" in
  let block_comment =
    match lang with
    | Some
        ("javascript" | "typescript" | "java" | "c" | "cpp" | "go"
        | "rust" | "php" | "swift" | "kotlin" | "scala" | "csharp"
        | "css" | "scss" | "less" | "sql" | "jsonc" | "json5" | "dart"
        | "groovy" | "zig" | "proto" | "protobuf") ->
        true
    | _ -> false
  in
  (* whole-line languages: diff hunks, markdown source, plain *)
  (* diff.plus/minus/delta (syntax.ts): diff text color on the
     matching diff background; context lines are delta. *)
  let whole_line =
    match lang with
    | None -> Some (md.code_block, false, None)
    | Some "diff" ->
        let d = theme.Tui_theme.diff in
        if starts_with "@@" line then
          Some (theme.Tui_theme.text_feedback_info.base, true, None)
        else if
          starts_with "diff " line || starts_with "index " line
          || starts_with "--- " line || starts_with "+++ " line
          || starts_with "Binary " line
        then Some (theme.Tui_theme.text_muted, true, None)
        else if starts_with "+" line then
          Some (d.text_added, false, Some d.background_added)
        else if starts_with "-" line then
          Some (d.text_removed, false, Some d.background_removed)
        else Some (d.text_context, false, Some d.background_context)
    | Some "markdown" ->
        let t = trim line in
        if starts_with "#" t then Some (md.heading, true, None)
        else if starts_with "```" t || starts_with "~~~" t then
          Some (theme.Tui_theme.text_muted, false, None)
        else if starts_with ">" t then Some (md.block_quote, false, None)
        else None
    | _ -> None
  in
  let rec go i =
    if i < n then
      let c = line.[i] in
      if
        (slash_comment && c = '/' && i + 1 < n && line.[i + 1] = '/')
        || (hash_comment && c = '#'
           && (i = 0 || line.[i - 1] = ' ' || line.[i - 1] = '\t'
              || lang = Some "bash"))
        || (dash_comment && c = '-' && i + 1 < n && line.[i + 1] = '-'
           && (i + 2 >= n || line.[i + 2] = ' ' || lang = Some "sql"))
        || (semicolon_comment && c = ';')
        || (lang = Some "html" && c = '<'
           && starts_with "<!--" (String.sub line i (min 4 (n - i))))
      then
        let text = String.sub line i (n - i) in
        (* comment.error/warning/todo/note (syntax.ts): only the
           tag word takes the feedback color (bold italic), the
           rest stays comment. TODO/NOTE are info, HACK/WARNING
           warning, FIXME/XXX error. *)
        let tags =
          [
            ("FIXME", theme.Tui_theme.text_feedback_error.base);
            ("XXX", theme.Tui_theme.text_feedback_error.base);
            ("HACK", theme.Tui_theme.text_feedback_warning.base);
            ("WARNING", theme.Tui_theme.text_feedback_warning.base);
            ("TODO", theme.Tui_theme.text_feedback_info.base);
            ("NOTE", theme.Tui_theme.text_feedback_info.base);
          ]
        in
        let rec emit_comment pos =
          if pos < String.length text then
            let hit =
              List.find_map
                (fun (tag, fg) ->
                  let lt = String.length tag in
                  if
                    pos + lt <= String.length text
                    && String.sub text pos lt = tag
                    && (pos = 0
                       || not
                            (is_ident text.[pos - 1]))
                    && (pos + lt = String.length text
                       || not (is_ident text.[pos + lt]))
                  then Some (tag, fg)
                  else None)
                tags
            in
            match hit with
            | Some (tag, fg) ->
                emit ~italic:true ~bold:true fg tag;
                emit_comment (pos + String.length tag)
            | None ->
                let rec run m =
                  if m < String.length text then
                    let at_tag =
                      List.exists
                        (fun (tag, _) ->
                          let lt = String.length tag in
                          m + lt <= String.length text
                          && String.sub text m lt = tag
                          && (m = 0 || not (is_ident text.[m - 1]))
                          && (m + lt = String.length text
                             || not (is_ident text.[m + lt])))
                        tags
                    in
                    if at_tag then m else run (m + 1)
                  else m
                in
                let m = run (pos + 1) in
                emit ~italic:true syn.comment
                  (String.sub text pos (m - pos));
                emit_comment m
        in
        emit_comment 0
      else if block_comment && c = '/' && i + 1 < n && line.[i + 1] = '*' then begin
        let rec stop j =
          if j + 1 >= n then n
          else if line.[j] = '*' && line.[j + 1] = '/' then j + 2
          else stop (j + 1)
        in
        let j = stop (i + 2) in
        emit ~italic:true syn.comment (String.sub line i (j - i));
        prev_char := '/';
        go j
      end
      else if
        (lang = Some "ocaml" || lang = Some "fsharp") && c = '('
        && i + 1 < n && line.[i + 1] = '*'
      then begin
        let rec stop j =
          if j + 1 >= n then n
          else if line.[j] = '*' && line.[j + 1] = ')' then j + 2
          else stop (j + 1)
        in
        let j = stop (i + 2) in
        emit ~italic:true syn.comment (String.sub line i (j - i));
        prev_char := ')';
        go j
      end
      else if c = '"' || c = '\'' then begin
        let rec stop j =
          if j >= n then n
          else if line.[j] = '\\' then stop (j + 2)
          else if line.[j] = c then j + 1
          else stop (j + 1)
        in
        let j = stop (i + 1) in
        (* json/yaml/toml key string: property color, not string *)
        let string_fg =
          let rec after k =
            if k < n && (line.[k] = ' ' || line.[k] = '\t') then after (k + 1)
            else k
          in
          let k = after j in
          if
            (match lang with
             | Some ("json" | "jsonc" | "json5" | "yaml" | "toml") -> true
             | _ -> false)
            && k < n && (line.[k] = ':' || line.[k] = '=')
          then syn.variable
          else syn.string_
        in
        (* string.escape: keyword color inside the string *)
        let rec esc k =
          if k < j then
            if line.[k] = '\\' && k + 1 < j then begin
              emit syn.keyword (String.sub line k 2);
              esc (k + 2)
            end else begin
              let rec run m =
                if m < j && line.[m] <> '\\' then run (m + 1) else m
              in
              let m = run k in
              emit string_fg (String.sub line k (m - k));
              esc m
            end
        in
        esc i;
        prev_word := "";
        prev_char := c;
        go j
      end
      else if c = '`' && (lang = Some "javascript" || lang = Some "typescript") then begin
        (* template literal: string color, ${...} interpolation
           delimiters in operator color, inner code highlighted *)
        let rec scan j =
          if j >= n then begin
            emit syn.string_ (String.sub line i (n - i));
            n
          end
          else if line.[j] = '\\' then scan (j + 2)
          else if line.[j] = '`' then begin
            emit syn.string_ (String.sub line i (j + 1 - i));
            j + 1
          end
          else if line.[j] = '$' && j + 1 < n && line.[j + 1] = '{' then begin
            emit syn.string_ (String.sub line i (j - i));
            emit syn.operator "${";
            let rec depth k d =
              if k >= n then n
              else if line.[k] = '{' then depth (k + 1) (d + 1)
              else if line.[k] = '}' then
                if d = 1 then k else depth (k + 1) (d - 1)
              else depth (k + 1) d
            in
            let k = depth (j + 2) 1 in
            Buffer.add_string buf
              (syntax_line ?lang ~color ~theme
                 (String.sub line (j + 2) (k - j - 2)));
            if k < n then emit syn.operator "}";
            (* resume the literal after the interpolation *)
            let rest_start = min n (k + 1) in
            let rec scan2 m =
              if m >= n then begin
                emit syn.string_ (String.sub line rest_start (n - rest_start));
                n
              end
              else if line.[m] = '\\' then scan2 (m + 2)
              else if line.[m] = '`' then begin
                emit syn.string_
                  (String.sub line rest_start (m + 1 - rest_start));
                m + 1
              end
              else if line.[m] = '$' && m + 1 < n && line.[m + 1] = '{'
              then begin
                emit syn.string_
                  (String.sub line rest_start (m - rest_start));
                emit syn.operator "${";
                let k2 = depth (m + 2) 1 in
                Buffer.add_string buf
                  (syntax_line ?lang ~color ~theme
                     (String.sub line (m + 2) (k2 - m - 2)));
                if k2 < n then emit syn.operator "}";
                let rs = min n (k2 + 1) in
                let rec scan3 p =
                  if p >= n then begin
                    emit syn.string_ (String.sub line rs (n - rs));
                    n
                  end
                  else if line.[p] = '\\' then scan3 (p + 2)
                  else if line.[p] = '`' then begin
                    emit syn.string_ (String.sub line rs (p + 1 - rs));
                    p + 1
                  end
                  else scan3 (p + 1)
                in
                scan3 rs
              end
              else scan2 (m + 1)
            in
            scan2 rest_start
          end
          else scan (j + 1)
        in
        let j = scan (i + 1) in
        prev_word := "";
        prev_char := '`';
        go j
      end
      else if
        c >= '0' && c <= '9'
        || (c = '.' && i + 1 < n && line.[i + 1] >= '0'
           && line.[i + 1] <= '9' && !prev_char <> '.')
      then begin
        let rec stop j =
          if
            j < n
            && ((line.[j] >= '0' && line.[j] <= '9')
               || line.[j] = '.' || line.[j] = 'x' || line.[j] = 'X'
               || line.[j] = 'b' || line.[j] = 'o'
               || (line.[j] >= 'a' && line.[j] <= 'f')
               || (line.[j] >= 'A' && line.[j] <= 'F')
               || line.[j] = '_'
               || ((line.[j] = 'e' || line.[j] = 'E')
                  && j + 1 < n
                  && ((line.[j + 1] >= '0' && line.[j + 1] <= '9')
                     || line.[j + 1] = '+' || line.[j + 1] = '-'))
               || ((line.[j] = '+' || line.[j] = '-')
                  && j > i && (line.[j - 1] = 'e' || line.[j - 1] = 'E')))
          then stop (j + 1)
          else j
        in
        let j = stop i in
        (* a trailing '.' is member access, not part of the number *)
        let j = if j > i && line.[j - 1] = '.' then j - 1 else j in
        emit syn.number (String.sub line i (j - i));
        prev_word := "";
        prev_char := '0';
        go j
      end
      else if is_ident_start c then begin
        let rec stop j =
          if j < n && is_ident line.[j] then stop (j + 1) else j
        in
        let j = stop i in
        let word = String.sub line i (j - i) in
        let next_nonspace =
          let rec f k =
            if k < n && (line.[k] = ' ' || line.[k] = '\t') then f (k + 1)
            else if k < n then Some line.[k]
            else None
          in
          f j
        in
        let word_key =
          if lang = Some "sql" then String.lowercase_ascii word else word
        in
        let fg, italic, bold =
          if
            List.mem word_key
              [ "import"; "from"; "export"; "require"; "use"; "mod";
                "extern"; "package"; "include"; "open" ]
            && List.mem word_key keywords
          then (syn.keyword, false, false)
          else if
            List.mem word
              (match lang with
               | Some "python" -> [ "True"; "False"; "None" ]
               | Some ("json" | "jsonc" | "json5" | "javascript"
                      | "typescript") ->
                   [ "true"; "false"; "null"; "undefined"; "NaN";
                     "Infinity" ]
               | Some "ocaml" -> [ "true"; "false" ]
               | Some "ruby" -> [ "true"; "false"; "nil" ]
               | Some "lua" -> [ "true"; "false"; "nil" ]
               | Some "sql" -> []
               | _ -> syntax_constants)
            || (lang = Some "sql"
               && List.mem word_key [ "true"; "false"; "null" ])
          then (syn.number, false, false)
          else if
            (match lang with
             | Some ("javascript" | "typescript" | "java" | "c" | "cpp"
                    | "csharp" | "kotlin" | "swift" | "scala" | "go"
                    | "rust") ->
                 List.mem word syntax_builtins
             | Some "python" ->
                 List.mem word
                   [ "print"; "len"; "range"; "str"; "int"; "float";
                     "bool"; "list"; "dict"; "set"; "tuple"; "type";
                     "isinstance"; "super"; "self" ]
             | Some "ocaml" ->
                 List.mem word
                   [ "int"; "float"; "bool"; "char"; "string"; "unit";
                     "list"; "array"; "option"; "Some"; "None"; "Ok";
                     "Error" ]
             | _ -> false)
          then (error_fg, false, false)
          else if
            List.mem word_key [ "function"; "fn"; "def"; "func" ]
            && List.mem word_key keywords
          then (syn.function_, false, false)
          else if
            List.mem word_key
              [ "class"; "struct"; "enum"; "interface"; "trait";
                "type"; "impl"; "module"; "namespace" ]
            && List.mem word_key keywords
          then (syn.type_, true, true)
          else if List.mem word_key keywords then
            (syn.keyword, true, false)
          else if
            List.mem !prev_word
              [ "function"; "fn"; "def"; "func"; "class"; "struct"; "enum";
                "interface"; "trait"; "module"; "namespace"; "type" ]
          then
            if List.mem !prev_word [ "function"; "fn"; "def"; "func" ] then
              (syn.function_, false, false)
            else (syn.type_, false, true)
          else if !prev_char = '.' then (syn.variable, false, false)
          else if c >= 'A' && c <= 'Z' then (syn.type_, false, false)
          else if next_nonspace = Some ':' && !prev_char <> '?' then
            (syn.variable, false, false)
          else (syn.variable, false, false)
        in
        emit ~italic ~bold fg word;
        prev_word := word;
        prev_char := 'a';
        go j
      end
      else if
        c = '@' && i + 1 < n && is_ident_start line.[i + 1]
        && (match lang with
            | Some ("python" | "java" | "javascript" | "typescript"
                   | "csharp" | "kotlin" | "swift" | "scala" | "php"
                   | "rust") ->
                true
            | _ -> false)
      then begin
        (* attribute/annotation: feedback.warning *)
        let rec stop j =
          if j < n && is_ident line.[j] then stop (j + 1) else j
        in
        let j = stop (i + 1) in
        emit theme.Tui_theme.text_feedback_warning.base
          (String.sub line i (j - i));
        prev_word := "";
        prev_char := '@';
        go j
      end
      else if
        c = '$' && i + 1 < n
        && (is_ident_start line.[i + 1] || line.[i + 1] = '{')
        && (match lang with
            | Some ("bash" | "powershell" | "php" | "perl"
                   | "javascript" | "typescript" | "yaml" | "toml"
                   | "makefile" | "make" | "dockerfile") ->
                true
            | _ -> false)
      then begin
        let j =
          if line.[i + 1] = '{' then
            match String.index_from_opt line i '}' with
            | Some k -> k + 1
            | None -> n
          else
            let rec stop j =
              if j < n && is_ident line.[j] then stop (j + 1) else j
            in
            stop (i + 1)
        in
        emit syn.variable (String.sub line i (j - i));
        prev_word := "";
        prev_char := '$';
        go j
      end
      else if
        c = '<' && i + 1 < n
        && (is_ident_start line.[i + 1] || line.[i + 1] = '/')
        && contains line ">"
        && (match lang with
            | Some ("html" | "javascript" | "typescript" | "markdown") ->
                true
            | _ -> false)
      then begin
        (* tag: feedback.error, tag.attribute keyword, delimiters
           operator, attribute values string *)
        let rec scan j =
          if j < n && line.[j] <> '>' then
            if line.[j] = '"' || line.[j] = '\'' then begin
              let q = line.[j] in
              let rec stop k =
                if k >= n then n
                else if line.[k] = q then k + 1
                else stop (k + 1)
              in
              let k = stop (j + 1) in
              emit syn.string_ (String.sub line j (k - j));
              scan k
            end else if is_ident_start line.[j] then begin
              let rec stop k =
                if k < n && (is_ident line.[k] || line.[k] = '-') then
                  stop (k + 1)
                else k
              in
              let k = stop j in
              let word = String.sub line j (k - j) in
              let after =
                let rec f m =
                  if m < n && line.[m] = ' ' then f (m + 1) else m
                in
                f k
              in
              if after < n && line.[after] = '=' then
                emit syn.keyword word
              else
                emit theme.Tui_theme.text_feedback_error.base word;
              scan k
            end else begin
              emit syn.operator (String.make 1 line.[j]);
              scan (j + 1)
            end
          else j
        in
        emit syn.operator "<";
        let j = scan (i + 1) in
        if j < n then emit syn.operator ">";
        prev_word := "";
        prev_char := '>';
        go (min n (j + 1))
      end
      else if
        c = '/'
        && (lang = Some "javascript" || lang = Some "typescript")
        && i + 1 < n && line.[i + 1] <> '/' && line.[i + 1] <> '*'
        && line.[i + 1] <> ' ' && line.[i + 1] <> '='
        && ((String.contains "=(:,[!&|?;{}+-*%<>^~:" !prev_char
           || (!prev_char = ' ' && !prev_word = ""))
           || List.mem !prev_word
                [ "return"; "typeof"; "case"; "in"; "of"; "new";
                  "delete"; "void"; "instanceof"; "yield"; "await";
                  "else"; "do" ])
      then begin
        (* string.regexp: keyword color (syntax.ts). A slash in
           operand position opens a regex literal; after a value
           it is division and falls through to operator. *)
        let rec scan j in_class =
          if j >= n then None
          else if line.[j] = '\\' then scan (j + 2) in_class
          else if line.[j] = '[' then scan (j + 1) true
          else if line.[j] = ']' then scan (j + 1) false
          else if line.[j] = '/' && not in_class then Some j
          else scan (j + 1) in_class
        in
        match scan (i + 1) false with
        | Some close when close > i + 1 ->
            let rec flags j =
              if j < n && line.[j] >= 'a' && line.[j] <= 'z' then
                flags (j + 1)
              else j
            in
            let j = flags (close + 1) in
            emit syn.keyword (String.sub line i (j - i));
            prev_word := "";
            prev_char := 'a';
            go j
        | _ ->
            emit syn.operator "/";
            prev_word := "";
            prev_char := '/';
            go (i + 1)
      end
      else if
        c = '#' && lang = Some "rust" && i + 1 < n
        && (line.[i + 1] = '['
           || (line.[i + 1] = '!' && i + 2 < n && line.[i + 2] = '['))
      then begin
        (* attribute: feedback.warning, whole #[...] group *)
        let rec scan j depth =
          if j >= n then n
          else if line.[j] = '[' then scan (j + 1) (depth + 1)
          else if line.[j] = ']' then
            if depth <= 1 then j + 1 else scan (j + 1) (depth - 1)
          else scan (j + 1) depth
        in
        let j = scan i 0 in
        emit theme.Tui_theme.text_feedback_warning.base
          (String.sub line i (j - i));
        prev_word := "";
        prev_char := ']';
        go j
      end
      else if
        c = '#'
        && (lang = Some "c" || lang = Some "cpp")
        && i + 1 < n && is_ident_start line.[i + 1]
        && (let rec only_space k =
              k >= i || ((line.[k] = ' ' || line.[k] = '\t') && only_space (k + 1))
            in
            only_space 0)
      then begin
        (* keyword.directive: keyword italic; the rest of the
           line (header string, macro body) tokenizes normally *)
        let rec stop j =
          if j < n && is_ident line.[j] then stop (j + 1) else j
        in
        let j = stop (i + 1) in
        let word = String.sub line (i + 1) (j - i - 1) in
        if
          List.mem word
            [ "include"; "define"; "undef"; "ifdef"; "ifndef"; "if";
              "elif"; "else"; "endif"; "pragma"; "error"; "warning";
              "line"; "import"; "embed" ]
        then begin
          emit ~italic:true syn.keyword (String.sub line i (j - i));
          prev_word := word;
          prev_char := '#';
          go j
        end
        else begin
          emit md.code_block "#";
          prev_word := "";
          prev_char := '#';
          go (i + 1)
        end
      end
      else if
        c = ':'
        && (lang = Some "ruby" || lang = Some "elixir")
        && i + 1 < n && is_ident_start line.[i + 1]
        && not (i > 0 && line.[i - 1] = ':')
        && ((String.contains "=(:,[!&|?;{}+-*%<>^~:" !prev_char
           || (!prev_char = ' ' && !prev_word = ""))
           || List.mem !prev_word
                [ "return"; "when"; "if"; "unless"; "while"; "until";
                  "and"; "or"; "not"; "case"; "then"; "do"; "yield";
                  "raise" ])
      then begin
        (* symbol: string color (syntax.ts) *)
        let rec stop j =
          if j < n && is_ident line.[j] then stop (j + 1) else j
        in
        let j = stop (i + 1) in
        let j =
          if j < n && (line.[j] = '?' || line.[j] = '!' || line.[j] = '=')
             && lang = Some "ruby"
          then j + 1
          else j
        in
        emit syn.string_ (String.sub line i (j - i));
        prev_word := "";
        prev_char := 'a';
        go j
      end
      else if String.contains "+-*/%=<>!&|?:~^@" c then begin
        (* operator run: =>, ==, &&, ->, ::, ... *)
        let rec stop j =
          if j < n && String.contains "+-*/%=<>!&|?:~^" line.[j] then
            stop (j + 1)
          else j
        in
        let j = if c = '@' then i + 1 else stop i in
        emit syn.operator (String.sub line i (j - i));
        prev_word := "";
        prev_char := c;
        go j
      end
      else if String.contains ",;." c then begin
        emit syn.operator (String.make 1 c);
        prev_word := "";
        prev_char := c;
        go (i + 1)
      end
      else if String.contains "()[]{}" c then begin
        emit syn.punctuation (String.make 1 c);
        prev_word := "";
        prev_char := c;
        go (i + 1)
      end
      else begin
        emit md.code_block (String.make 1 c);
        if c <> ' ' && c <> '\t' then begin
          prev_word := "";
          prev_char := c
        end;
        go (i + 1)
      end
  in
  (match whole_line with
   | Some (fg, bold, bg) -> emit ~bold ?bg fg line
   | None -> go 0);
  Buffer.contents buf

let heading_level line =
  let indent =
    let rec go i =
      if i < String.length line && line.[i] = ' ' && i < 3 then go (i + 1)
      else i
    in
    go 0
  in
  let rec count i =
    if i < String.length line && line.[i] = '#' then count (i + 1) else i
  in
  let level = count indent - indent in
  if
    level >= 1 && level <= 6
    && (String.length line = indent + level
       || line.[indent + level] = ' '
       || line.[indent + level] = '\t')
  then
    let raw =
      trim
        (String.sub line (indent + level)
           (String.length line - indent - level))
    in
    (* closing sequence of #'s is concealed *)
    let raw =
      let len = String.length raw in
      let rec hashes i =
        if i >= 0 && raw.[i] = '#' then hashes (i - 1) else i
      in
      let e = hashes (len - 1) in
      if len > 0 && e < 0 then "" (* "# #" / "## ##": closing sequence only *)
      else if e < len - 1 && e >= 0 && (raw.[e] = ' ' || raw.[e] = '\t')
      then
        trim (String.sub raw 0 e)
      else raw
    in
    Some (level, raw)
  else None

(* thematic break: ---, ***, ___, - - -, * * * (3+ of the same
   marker, spaces allowed between) *)
let leading_spaces line =
  let rec go i =
    if i < String.length line && line.[i] = ' ' then go (i + 1) else i
  in
  go 0

let is_hr line =
  if leading_spaces line > 3 then false
  else
  let t = trim line in
  let n = String.length t in
  if n < 3 then false
  else
    let marker = t.[0] in
    if marker <> '-' && marker <> '*' && marker <> '_' then false
    else
      let rec go i count =
        if i >= n then count >= 3
        else if t.[i] = marker then go (i + 1) (count + 1)
        else if t.[i] = ' ' || t.[i] = '\t' then go (i + 1) count
        else false
      in
      go 0 0

(* setext heading underline: === (h1) / --- (h2) under a paragraph *)
let setext_level line =
  if leading_spaces line > 3 then None
  else
  let t = trim line in
  let n = String.length t in
  if n = 0 then None
  else if t.[0] = '=' && String.for_all (fun c -> c = '=') t then Some 1
  else if t.[0] = '-' && String.for_all (fun c -> c = '-') t then Some 2
  else None

(* A list item with its content indent (CommonMark): the
   column where the item's content starts is the marker end
   plus the spaces/tabs after it (a tab advances to the next
   multiple-of-4 column), so "-  foo" continues at indent 3
   and "-\tfoo" at indent 4, not at the marker width 2 -- a
   blank-separated line indented less than that is outside
   the item.  Five or more spaces after the marker make the
   content an indented code block instead: the content
   indent falls back to marker+1 and the inner line keeps
   the remaining >= 4 indent ("-     **foo**" is code,
   verbatim, not a paragraph; likewise a heading/quote/list
   after five spaces).  An empty item's content indent is
   marker+1.  Returns (indent, kind, item text, content
   indent, inner first line). *)
let list_item_full line =
  let indent = leading_spaces line in
  let rest = String.sub line indent (String.length line - indent) in
  let after_marker marker_len =
    (* marker at [0..marker_len): EOL (empty item) or
       spaces/tabs then content *)
    let n = String.length rest in
    if marker_len >= n then Some ("", indent + marker_len + 1, "")
    else if rest.[marker_len] = ' ' || rest.[marker_len] = '\t' then
      let rec skip j col =
        if j < n && rest.[j] = ' ' then skip (j + 1) (col + 1)
        else if j < n && rest.[j] = '\t' then
          skip (j + 1) (col + (4 - (col mod 4)))
        else (j, col)
      in
      let j, content_col = skip marker_len (indent + marker_len) in
      let item = String.sub rest j (n - j) in
      if item = "" then Some (item, indent + marker_len + 1, item)
      else if content_col - (indent + marker_len) >= 5 then
        let content_indent = indent + marker_len + 1 in
        Some
          ( item,
            content_indent,
            String.make (content_col - content_indent) ' ' ^ item )
      else Some (item, content_col, item)
    else None
  in
  if
    String.length rest >= 1
    && (rest.[0] = '-' || rest.[0] = '*' || rest.[0] = '+')
  then
    match after_marker 1 with
    | Some (item, content_indent, inner) ->
        Some (indent, `Bullet rest.[0], item, content_indent, inner)
    | None -> None
  else
    let rec digits i =
      if i < String.length rest && rest.[i] >= '0' && rest.[i] <= '9' then
        digits (i + 1)
      else i
    in
    let d = digits 0 in
    if
      d > 0 && d <= 9 && d < String.length rest
      && (rest.[d] = '.' || rest.[d] = ')')
    then
      match after_marker (d + 1) with
      | Some (item, content_indent, inner) ->
          Some
            ( indent,
              `Number (String.sub rest 0 (d + 1)),
              item,
              content_indent,
              inner )
      | None -> None
    else None

let list_item line =
  match list_item_full line with
  | Some (indent, kind, item, _, _) -> Some (indent, kind, item)
  | None -> None

(* --- GFM table (tableOptions style:"grid", cellPaddingX:1,
   borderColor: theme.border.base) --- *)

type table_align = Align_left | Align_center | Align_right

(* split a table row into cells on unescaped pipes outside code
   spans; leading/trailing pipe optional.  A code span protects
   its pipes only when a closing run of the opening run's length
   exists later in the row (a double-backtick span holding a pipe
   is one cell, an unmatched backtick protects nothing), and
   "\\|" is an escaped backslash followed by a separator, not an
   escaped pipe. *)
let split_table_row line =
  let t = trim line in
  let n = String.length t in
  let cells = ref [] in
  let buf = Buffer.create 32 in
  let ended_sep = ref false in
  let tick_run i =
    let rec go j = if j < n && t.[j] = '`' then go (j + 1) else j in
    go i - i
  in
  let has_close i count =
    let rec go j =
      if j >= n then false
      else if t.[j] = '`' then
        let run = tick_run j in
        run = count || go (j + run)
      else go (j + 1)
    in
    go i
  in
  let rec go i code =
    if i >= n then cells := Buffer.contents buf :: !cells
    else if code = 0 && t.[i] = '\\' && i + 1 < n
            && (t.[i + 1] = '|' || t.[i + 1] = '\\' || t.[i + 1] = '`')
    then begin
      Buffer.add_substring buf t i 2;
      go (i + 2) code
    end
    else if t.[i] = '`' then begin
      let run = tick_run i in
      Buffer.add_substring buf t i run;
      if code = 0 then
        go (i + run) (if has_close (i + run) run then run else 0)
      else go (i + run) (if run = code then 0 else code)
    end
    else if t.[i] = '|' && code = 0 then begin
      cells := Buffer.contents buf :: !cells;
      Buffer.clear buf;
      ended_sep := i = n - 1;
      go (i + 1) code
    end
    else begin
      Buffer.add_char buf t.[i];
      go (i + 1) code
    end
  in
  go 0 0;
  let cells = List.rev !cells in
  let cells =
    match cells with
    | first :: rest when trim first = "" && starts_with "|" t -> rest
    | _ -> cells
  in
  let cells =
    match List.rev cells with
    | _last :: rest when !ended_sep -> List.rev rest
    | _ -> cells
  in
  map_tail trim cells

(* delimiter row | --- | :---: | ---: | -> alignments *)
let table_delimiter line =
  if not (contains line "-") then None
  else
    let cells = split_table_row line in
    let parse cell =
      let c = trim cell in
      let len = String.length c in
      if len = 0 then None
      else
        let left = c.[0] = ':' in
        let right = len > 1 && c.[len - 1] = ':' in
        let core =
          String.sub c (if left then 1 else 0)
            (len - (if left then 1 else 0) - if right then 1 else 0)
        in
        if core <> "" && String.for_all (fun ch -> ch = '-') core then
          Some
            (if left && right then Align_center
             else if right then Align_right
             else Align_left)
        else None
    in
    let rec go acc = function
      | [] -> Some (List.rev acc)
      | cell :: rest -> (
          match parse cell with
          | Some a -> go (a :: acc) rest
          | None -> None)
    in
    match cells with [] -> None | _ -> go [] cells

(* A link marker opened in one wrapped cell line and closed in
   a later one would otherwise stay open across the other
   cells sharing the visual row, so clicks there would resolve
   to this cell's file: close it at each line end and reopen
   it on the next line of the same cell. *)
let balance_link_markers lines =
  let open_marker = ref None in
  map_tail
    (fun line ->
      let prefix =
        match !open_marker with Some marker -> marker | None -> ""
      in
      let n = String.length line in
      let rec scan i =
        if i < n then
          if line.[i] = '\002' || line.[i] = '\005' then
            match
              String.index_from_opt line (i + 1)
                (if line.[i] = '\002' then '\003' else '\006')
            with
            | Some stop ->
                open_marker := Some (String.sub line i (stop + 1 - i));
                scan (stop + 1)
            | None -> scan (i + 1)
          else if line.[i] = '\004' then begin
            open_marker := None;
            scan (i + 1)
          end
          else scan (i + 1)
      in
      scan 0;
      prefix ^ line
      ^ (match !open_marker with Some _ -> "\004" | None -> ""))
    lines

let render_table ?file_link ?(file_link_targets = false) ?(refs = [])
    ~color ~theme ~mode ~base_fg ~width header aligns rows =
  let md = theme.Tui_theme.markdown in
  let cols = List.length aligns in
  let normalize cells =
    let rec go i acc = function
      | [] -> if i >= cols then List.rev acc else go (i + 1) ("" :: acc) []
      | cell :: rest ->
          if i >= cols then List.rev acc else go (i + 1) (cell :: acc) rest
    in
    go 0 [] cells
  in
  let header = normalize header in
  let rows = map_tail normalize rows in
  let plain cell =
    inline_markdown ~color:false ~theme ~mode ~base_fg cell
  in
  let natural =
    Array.init cols (fun i ->
        List.fold_left
          (fun acc row -> max acc (Tui.text_width (plain (List.nth row i))))
          (Tui.text_width (plain (List.nth header i)))
          rows)
  in
  (* inner column width includes cellPaddingX 1 on both sides;
     the grid fills the available width: extra space is shared
     equally (first columns take the remainder), a too-wide table
     shrinks columns proportionally to their natural width *)
  let borders = cols + 1 in
  let available = max (cols * 3 + borders) width in
  let inner_total = available - borders in
  let natural_inner =
    Array.map (fun w -> w + 2) natural
  in
  let natural_total = Array.fold_left ( + ) 0 natural_inner in
  let inner =
    if natural_total <= inner_total then begin
      let extra = inner_total - natural_total in
      let share = extra / cols and rem = extra mod cols in
      Array.mapi
        (fun i w -> w + share + if i < rem then 1 else 0)
        natural_inner
    end
    else begin
      let scaled =
        Array.map
          (fun w -> max 3 (w * inner_total / natural_total))
          natural_inner
      in
      (* fix rounding drift on the widest columns *)
      let total = ref (Array.fold_left ( + ) 0 scaled) in
      let guard = ref 0 in
      while !total > inner_total && !guard < 10000 do
        incr guard;
        let widest = ref 0 in
        Array.iteri
          (fun i w -> if w > scaled.(!widest) then widest := i)
          scaled;
        if scaled.(!widest) > 3 then begin
          scaled.(!widest) <- scaled.(!widest) - 1;
          decr total
        end
        else total := inner_total
      done;
      let guard = ref 0 in
      while !total < inner_total && !guard < 10000 do
        incr guard;
        let widest = ref 0 in
        Array.iteri
          (fun i w -> if w > scaled.(!widest) then widest := i)
          scaled;
        scaled.(!widest) <- scaled.(!widest) + 1;
        incr total
      done;
      scaled
    end
  in
  let border_fg = theme.Tui_theme.border_base in
  let border_line left mid right =
    styled ~color border_fg
      (left
      ^ String.concat mid
          (Array.to_list
             (Array.map
                (fun w -> String.concat "" (List.init w (fun _ -> "─")))
                inner))
      ^ right)
  in
  let render_row ~header_row cells =
    let wrapped_cells =
      mapi_tail
        (fun i cell ->
          let content_w = max 1 (inner.(i) - 2) in
          let rendered =
            if header_row then
              inline_markdown ~bold_base:true ~refs ?file_link
                ~file_link_targets ~color ~theme ~mode
                ~base_fg:md.heading cell
            else
              inline_markdown ~refs ?file_link ~file_link_targets
                ~color ~theme ~mode ~base_fg cell
          in
          balance_link_markers (wrap_styled content_w rendered))
        cells
    in
    let height =
      List.fold_left (fun acc l -> max acc (List.length l)) 1 wrapped_cells
    in
    List.init height (fun r ->
        let parts =
          mapi_tail
            (fun i lines ->
              let content_w = max 1 (inner.(i) - 2) in
              let text =
                if r < List.length lines then List.nth lines r else ""
              in
              let visible = visible_width text in
              let pad = max 0 (content_w - visible) in
              let left_pad, right_pad =
                match List.nth aligns i with
                | Align_left -> (0, pad)
                | Align_right -> (pad, 0)
                | Align_center -> (pad / 2, pad - pad / 2)
              in
              " " ^ String.make left_pad ' ' ^ text
              ^ String.make right_pad ' ' ^ " ")
            wrapped_cells
        in
        styled ~color border_fg "│"
        ^ String.concat (styled ~color border_fg "│") parts
        ^ styled ~color border_fg "│")
  in
  let separator = border_line "├" "┼" "┤" in
  [ border_line "┌" "┬" "┐" ]
  @ render_row ~header_row:true header
  (* the grid separator under the header shows even with no body
     rows; with rows it is the separator before the first row *)
  @ (match rows with [] -> [ separator ] | _ -> [])
  @ concat_map_tail
      (fun row -> separator :: render_row ~header_row:false row)
      rows
  @ [ border_line "└" "┴" "┘" ]

(* Block markdown: headings, blockquote, hr, lists, fenced code,
   paragraphs. [fg] overrides the base text color (reasoning body
   renders in text.muted). *)
(* Per-source-line render cache: block rendering is line-local
   apart from fence state, so a streaming reply reuses every
   completed line and only re-renders the growing tail line.
   Bounded: LRU eviction past 16384 entries / 8MB. *)
type markdown_line_entry = {
  ml_theme : Tui_theme.t;
  ml_lines : string list;
  ml_fence : bool;
}

(* Bounded caches evict least-recently-used first.
   Clearing the whole table past a bound (the old behavior)
   cliffs long sessions: once history exceeds the bound every
   frame misses everywhere and re-renders all markdown.
   Bounds are in BYTES as well as entries: entry-count caps
   alone let a few huge tool results pin hundreds of MB of
   rendered lines (memory red line: RSS must stay far under
   1G on low-spec machines). *)
type 'a cache_node = {
  cn_key : string;
  mutable cn_value : 'a;
  mutable cn_size : int;
  mutable cn_prev : 'a cache_node option;
  mutable cn_next : 'a cache_node option;
  mutable cn_ref : bool;
}

type 'a bounded_cache = {
  bc_table : (string, 'a cache_node) Hashtbl.t;
  mutable bc_head : 'a cache_node option; (* most recent *)
  mutable bc_tail : 'a cache_node option; (* eviction end *)
  bc_entry_cap : int;
  bc_byte_cap : int;
  bc_size_of : 'a -> int;
  mutable bc_bytes : int;
}

let lines_bytes lines =
  List.fold_left (fun acc line -> acc + String.length line + 32) 64 lines

let bounded_cache ~entry_cap ~byte_cap ~size_of =
  {
    bc_table = Hashtbl.create 256;
    bc_head = None;
    bc_tail = None;
    bc_entry_cap = entry_cap;
    bc_byte_cap = byte_cap;
    bc_size_of = size_of;
    bc_bytes = 0;
  }

let cache_unlink cache node =
  (match node.cn_prev with
   | Some prev -> prev.cn_next <- node.cn_next
   | None -> cache.bc_head <- node.cn_next);
  (match node.cn_next with
   | Some next -> next.cn_prev <- node.cn_prev
   | None -> cache.bc_tail <- node.cn_prev);
  node.cn_prev <- None;
  node.cn_next <- None

let cache_push_head cache node =
  node.cn_prev <- None;
  node.cn_next <- cache.bc_head;
  (match cache.bc_head with
   | Some head -> head.cn_prev <- Some node
   | None -> cache.bc_tail <- Some node);
  cache.bc_head <- Some node

(* Clock/second-chance LRU: a hit only sets the referenced
   flag (no relink, no allocation -- promoting on every hit
   relinked the whole history list every frame and allocated
   option blocks per message). Eviction gives referenced nodes
   a second chance by moving them to the head and clearing the
   flag, so the visible/recent transcript window survives and
   only cold history re-renders. *)
let cache_find cache key =
  match Hashtbl.find_opt cache.bc_table key with
  | None -> None
  | Some node ->
      node.cn_ref <- true;
      Some node.cn_value

let cache_put cache key value =
  let size = cache.bc_size_of value + String.length key + 64 in
  (* A single huge entry (2MB assistant text renders to many MB
     of ANSI lines) must not flush the whole cache and then pin
     itself: skip caching past a quarter of the byte cap. It
     re-renders on demand; everything else stays cached. *)
  if size > cache.bc_byte_cap / 4 then begin
    match Hashtbl.find_opt cache.bc_table key with
    | Some node ->
        cache_unlink cache node;
        Hashtbl.remove cache.bc_table key;
        cache.bc_bytes <- cache.bc_bytes - node.cn_size
    | None -> ()
  end
  else begin
    (match Hashtbl.find_opt cache.bc_table key with
     | Some node ->
         cache.bc_bytes <- cache.bc_bytes - node.cn_size + size;
         node.cn_value <- value;
         node.cn_size <- size;
         node.cn_ref <- true
     | None ->
         let node =
           {
             cn_key = key;
             cn_value = value;
             cn_size = size;
             cn_prev = None;
             cn_next = None;
             cn_ref = true;
           }
         in
         Hashtbl.replace cache.bc_table key node;
         cache_push_head cache node;
         cache.bc_bytes <- cache.bc_bytes + size);
    while
      (Hashtbl.length cache.bc_table > cache.bc_entry_cap
      || cache.bc_bytes > cache.bc_byte_cap)
      && cache.bc_tail <> None
    do
      match cache.bc_tail with
      | Some node when node.cn_ref && cache.bc_head != Some node ->
          (* second chance: referenced since last sweep *)
          node.cn_ref <- false;
          cache_unlink cache node;
          cache_push_head cache node
      | Some node ->
          cache_unlink cache node;
          Hashtbl.remove cache.bc_table node.cn_key;
          cache.bc_bytes <- cache.bc_bytes - node.cn_size
      | None -> ()
    done
  end

let cache_stats cache =
  (Hashtbl.length cache.bc_table, cache.bc_bytes, cache.bc_byte_cap)

let markdown_line_cache =
  bounded_cache ~entry_cap:16384
    ~byte_cap:
      (Gc_policy.by_tier ~full:8192 ~t128:3072 ~t64:1024 ~t32:384 ()
      * 1024)
    ~size_of:(fun entry -> lines_bytes entry.ml_lines)

let rec markdown_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(mode = Rendered) ?fg ?(italic = false) ?(at_eof = true)
    ?session_label ?(session_link_targets = false) ?file_link
    ?(file_link_targets = false) ?(refs : link_refs option) ~width text =
  let md = theme.Tui_theme.markdown in
  let base_fg = Option.value fg ~default:md.text in
  let width = max 1 width in
  let key_prefix =
    Printf.sprintf "%d|%b|%b|%s|%s|%b|" width color italic
      (match mode with Rendered -> "r" | Source -> "s")
      (match fg with
       | Some c -> Printf.sprintf "%d,%d,%d" c.Tui_theme.r c.g c.b
       | None -> "-")
      session_link_targets
    ^ (if file_link_targets then "|ft" else "")
    ^ (if file_link = None then "" else "|fl")
  in
  (* file-link fingerprint for one cache unit: resolved targets
     of its candidates, so a file appearing/disappearing
     re-renders exactly the blocks mentioning it *)
  let file_link_key s =
    match file_link with
    | None -> ""
    | Some resolve ->
        if not (contains s ".") then ""
        else
          File_preview.candidates s
          |> List.map (fun (_, _, cand) ->
                 cand ^ "="
                 ^ Option.value (resolve cand) ~default:"-")
          |> String.concat "\000"
          |> fun joined -> if joined = "" then "" else "|file:" ^ joined
  in
  (* session-link label fingerprint for one cache unit (a
     paragraph or a source line): only units holding "ses_"
     carry it, so a label landing/changing re-renders exactly
     the blocks mentioning that session (rerunInlineHook),
     never the whole transcript. Resolving here also triggers
     the caller's deduped sync for unknown ids. *)
  let session_label_key s =
    match session_label with
    | None -> ""
    | Some label_of ->
        if not (contains s "ses_") then ""
        else
          Session_mention.mentions s
          |> List.map (fun m ->
                 m.Session_mention.id ^ "="
                 ^ Option.value (label_of m.id) ~default:"-")
          |> String.concat "\000"
          |> fun joined -> if joined = "" then "" else "|ses:" ^ joined
  in
  (* OpenTUI <code>/<text> wrap, never truncate: a code line
     longer than the column char-wraps (continuation rows keep
     no extra indent), verbatim text (HTML block, reference /
     footnote definition, source-mode fence markers) word-wraps
     preserving leading indentation.  Truncating here dropped
     the tail of long code lines from the transcript. *)
  let code_wrap_lines ?lang line =
    char_wrap width line
    |> map_tail (fun segment -> syntax_line ?lang ~color ~theme segment)
  in
  let verbatim_wrap_lines ?(fg = base_fg) line =
    Tui_util.wrap_rows width line
    |> map_tail (fun (start, stop) ->
           let segment = String.sub line start (stop - start) in
           let len = ref (String.length segment) in
           while !len > 0 && segment.[!len - 1] = ' ' do
             decr len
           done;
           styled ~color fg (String.sub segment 0 !len))
  in
  (* Line endings are \n, \r\n or a lone \r (CommonMark): a
     CR-only document is lines, not one line with embedded CRs.
     [at_eof] is false for a container chunk followed by more
     source, so a trailing backslash there is a hard break, not
     the literal backslash it is at the very end of the text.
     A tab in
     the leading whitespace run advances to the next
     multiple-of-4 column (CommonMark tab stops), so "\tcode",
     " \t# head" and "\t- item" are indented code blocks, not a
     paragraph/heading/list, and a tab-indented ``` neither
     opens nor closes a fence; expand that run to spaces once
     here so every block check below reads plain indent. *)
  let expand_leading_tabs line =
    let len = String.length line in
    let rec scan i col =
      if i < len && line.[i] = ' ' then scan (i + 1) (col + 1)
      else if i < len && line.[i] = '\t' then
        scan (i + 1) (col + (4 - (col mod 4)))
      else (i, col)
    in
    let stop, col = scan 0 0 in
    if stop = col then line
    else String.make col ' ' ^ String.sub line stop (len - stop)
  in
  let text =
    if not (contains text "\r") && not (contains text "\000") then text
    else
      let buf = Buffer.create (String.length text) in
      let len = String.length text in
      let rec go i =
        if i < len then
          if text.[i] = '\r' then (
            Buffer.add_char buf '\n';
            go (if i + 1 < len && text.[i + 1] = '\n' then i + 2 else i + 1))
          else if text.[i] = '\000' then (
            (* CommonMark insecure characters: a literal NUL is
               U+FFFD, as the &#0; entity already decodes *)
            Buffer.add_string buf "\239\191\189";
            go (i + 1))
          else (
            Buffer.add_char buf text.[i];
            go (i + 1))
      in
      go 0;
      Buffer.contents buf
  in
  let lines =
    map_tail expand_leading_tabs (String.split_on_char '\n' text)
  in
  (* fence state: (marker char, opening run length, info-string
     language); the language selects the syntax grammar, as
     opentui markdown passes it to <code filetype> *)
  let fence_open line =
    let indent = leading_spaces line in
    let t = trim line in
    let n = String.length t in
    if indent <= 3 && n >= 3 && (t.[0] = '`' || t.[0] = '~') then
      let rec run i =
        if i < n && t.[i] = t.[0] then run (i + 1) else i
      in
      let count = run 0 in
      (* a backtick fence's info string may not contain backticks *)
      if count >= 3 && not (t.[0] = '`' && contains (String.sub t count (n - count)) "`")
      then
        let info = trim (String.sub t count (n - count)) in
        Some (t.[0], count, (if info = "" then None else Some info), indent)
      else None
    else None
  in
  let fence_close (marker, count, _lang, _indent) line =
    let t = trim line in
    let n = String.length t in
    leading_spaces line <= 3 && n >= count
    && String.for_all (fun c -> c = marker) t
  in
  let heading_lines ?source_line ~refs level heading =
    let shown =
      match mode with
      | Rendered ->
          inline_markdown ~bold_base:true ~italic_base:italic
            ~underline_base:(level = 1) ~refs ?session_label
            ~session_link_targets ?file_link ~file_link_targets ~color
            ~theme ~mode
            ~base_fg:md.heading heading
      | Source ->
          (* conceal=false: the ATX line as typed -- indent,
             spacing and closing sequence kept, not reconstructed
             as "# " ^ trimmed heading. A labelled session
             mention in it still paints as a link (the hook runs
             on heading blocks in raw mode too). *)
          let line =
            Option.value source_line
              ~default:(String.make level '#' ^ " " ^ heading)
          in
          (match session_label with
           | Some label_of when contains line "ses_" ->
               Session_mention.link_segments ~conceal:false
                 ~table_cell:false ~is_link:false ~is_code:false
                 ~label_of line
               |> List.map (function
                    | Session_mention.Plain s ->
                        Tui_theme.style ~enabled:color ~fg:md.heading
                          ~bold:true ~underline:(level = 1) s
                    | Session_mention.Link { text; target } ->
                        Tui_theme.style ~enabled:color ~fg:md.link
                          ~bold:true ~underline:true
                          (if session_link_targets then
                             "\002" ^ target ^ "\003" ^ text ^ "\004"
                           else text))
               |> String.concat ""
           | _ ->
               Tui_theme.style ~enabled:color ~fg:md.heading ~bold:true
                 ~underline:(level = 1) line)
    in
    let shown = replace_all ~pattern:"\001" ~with_:" " shown in
    if mode = Source && visible_width shown <= width then [ shown ]
    else wrap_styled width shown
  in
  (* state: fence, previous line blank (indented code / setext),
     last paragraph (source, rendered line count) for setext *)
  (* HTML block (CommonMark types 1/2/6): verbatim source until
     blank line (type 6) or closing marker (pre/script/style/
     textarea/comment); markdown inside is not parsed *)
  let html_block_tags =
    [ "address"; "article"; "aside"; "base"; "basefont"; "blockquote";
      "body"; "caption"; "center"; "col"; "colgroup"; "dd"; "details";
      "dialog"; "dir"; "div"; "dl"; "dt"; "fieldset"; "figcaption";
      "figure"; "footer"; "form"; "frame"; "frameset"; "h1"; "h2"; "h3";
      "h4"; "h5"; "h6"; "head"; "header"; "hr"; "html"; "iframe";
      "legend"; "li"; "link"; "main"; "menu"; "menuitem"; "nav";
      "noframes"; "ol"; "optgroup"; "option"; "p"; "param"; "search"; "section";
      "source"; "summary"; "table"; "tbody"; "td"; "tfoot"; "th";
      "thead"; "title"; "tr"; "track"; "ul" ]
  in
  let html_block_start line =
    let t = trim line in
    (* every HTML block opener starts with '<'; skip the
       lowercase copy + tag-table scan for plain lines. Like the
       other block openers an HTML block allows at most 3 spaces
       of indent: 4+ is indented code (after a blank line) or a
       lazy paragraph continuation, never an HTML block. *)
    if leading_spaces line > 3 || t = "" || t.[0] <> '<' then None
    else
    let lower = String.lowercase_ascii t in
    (* CommonMark HTML block types 1-6 here, type 7 in
       html_block_type7 below: a block that opens and closes on
       one line is still a block, so the next line is not folded
       into it as paragraph text *)
    if starts_with "<!--" t then Some "-->"
    else if starts_with "<?" t then Some "?>"
    else if starts_with "<![CDATA[" t then Some "]]>"
    else if
      String.length t >= 3 && t.[1] = '!'
      && t.[2] >= 'A' && t.[2] <= 'Z'
    then Some ">"
    else if
      (* CommonMark type 1: the tag name must be followed by
         whitespace, '>' or end of line, so <prefix>/<scriptx>
         (and </prex>) are not HTML blocks at all -- without the
         boundary they would swallow everything up to a closing
         tag that never comes *)
      List.exists
        (fun tag ->
          let boundary prefix =
            starts_with prefix lower
            && (String.length lower = String.length prefix
               || String.contains " \t>" lower.[String.length prefix])
          in
          boundary ("<" ^ tag) || boundary ("</" ^ tag))
        [ "pre"; "script"; "style"; "textarea" ]
    then
      (* type 1 end condition: a line containing an end tag
         </pre>, </script>, </style> or </textarea>, which need
         not match the opener (see html_block_ends) *)
      Some "\000type1"
    else if
      (* CommonMark type 6: an opening tag is followed by
         whitespace, '>', "/>" or end of line, a closing tag by
         whitespace, '>' or end of line -- <div/foo> and </div/>
         are paragraph text, not blocks *)
      List.exists
        (fun tag ->
          let open_ = "<" ^ tag and close = "</" ^ tag in
          let boundary prefix self_closing =
            starts_with prefix lower
            && (String.length lower = String.length prefix
               || String.contains " \t>" lower.[String.length prefix]
               || (self_closing
                  && String.length lower > String.length prefix + 1
                  && lower.[String.length prefix] = '/'
                  && lower.[String.length prefix + 1] = '>'))
          in
          boundary open_ true || boundary close false)
        html_block_tags
    then Some ""
    else None
  in
  (* CommonMark HTML block type 7: a line holding only a complete
     open tag (attributes and all) or closing tag, for a tag that
     is not script/pre/style/textarea, runs verbatim to the next
     blank line.  Unlike types 1-6 it cannot interrupt a
     paragraph, so is_para_line deliberately does not consult it:
     paragraph/quote/list collection swallows such a line as
     continuation text, and only the block dispatch in [go]
     opens the block. *)
  let html_block_type7 line =
    let t = trim line in
    let n = String.length t in
    if leading_spaces line > 3 || n < 3 || t.[0] <> '<' then false
    else
      let closing = t.[1] = '/' in
      let name_start = if closing then 2 else 1 in
      let is_alpha c =
        (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z')
      in
      let rec name_end j =
        if
          j < n
          && (is_alpha t.[j]
             || (t.[j] >= '0' && t.[j] <= '9')
             || t.[j] = '-')
        then name_end (j + 1)
        else j
      in
      if name_start >= n || not (is_alpha t.[name_start]) then false
      else
        let e = name_end (name_start + 1) in
        let name =
          String.lowercase_ascii (String.sub t name_start (e - name_start))
        in
        if List.mem name [ "pre"; "script"; "style"; "textarea" ] then
          false
        else
          let is_ws c = c = ' ' || c = '\t' in
          let rec skip_ws j =
            if j < n && is_ws t.[j] then skip_ws (j + 1) else j
          in
          if closing then
            let j = skip_ws e in
            j = n - 1 && t.[j] = '>'
          else
            (* attribute name with an optional = value: quoted,
               or unquoted without whitespace or quote/equals/
               angle/backtick characters *)
            let attr_end j =
              let is_name_start c = is_alpha c || c = '_' || c = ':' in
              let is_name c =
                is_name_start c
                || (c >= '0' && c <= '9')
                || c = '.' || c = '-'
              in
              if j >= n || not (is_name_start t.[j]) then None
              else
                let rec scan k =
                  if k < n && is_name t.[k] then scan (k + 1) else k
                in
                let k = scan (j + 1) in
                let eq = skip_ws k in
                if eq < n && t.[eq] = '=' then
                  let v = skip_ws (eq + 1) in
                  if v >= n then None
                  else if t.[v] = '"' || t.[v] = '\'' then
                    match String.index_from_opt t (v + 1) t.[v] with
                    | Some close -> Some (close + 1)
                    | None -> None
                  else
                    let rec scan_value k =
                      if
                        k < n
                        && not
                             (is_ws t.[k]
                             || String.contains "\"'=<>`" t.[k])
                      then scan_value (k + 1)
                      else k
                    in
                    let vend = scan_value v in
                    if vend = v then None else Some vend
                else Some k
            in
            let rec attrs j =
              if j < n && t.[j] = '>' then j = n - 1
              else if j + 1 < n && t.[j] = '/' && t.[j + 1] = '>' then
                j + 1 = n - 1
              else if j < n && is_ws t.[j] then
                let q = skip_ws j in
                if q < n && t.[q] = '>' then q = n - 1
                else if q + 1 < n && t.[q] = '/' && t.[q + 1] = '>' then
                  q + 1 = n - 1
                else (
                  match attr_end q with
                  | Some after -> attrs after
                  | None -> false)
              else false
            in
            attrs e
  in
  let html_block_ends terminator line =
    if terminator = "\000type1" then
      let lower = String.lowercase_ascii line in
      List.exists
        (fun tag -> contains lower ("</" ^ tag ^ ">"))
        [ "pre"; "script"; "style"; "textarea" ]
    else terminator <> "" && contains (String.lowercase_ascii line) terminator
  in
  (* Paragraph soft-wrap reflow (CommonMark/opentui markdown):
     consecutive paragraph lines are one paragraph -- soft line
     breaks become spaces and the whole paragraph wraps at the
     width, instead of each source line wrapping on its own.
     Hard breaks (trailing backslash / two spaces) keep their
     line boundary. Source mode stays verbatim per line. *)
  (* Link reference definition (CommonMark): <=3 indent,
     [label]:, optional whitespace, a destination, and an
     optional title -- the destination or the title may sit on
     the next line.  The definition renders verbatim (par54),
     title line included, so markdown inside a title is not
     parsed.  A line that only looks like one ([foo]: /url
     junk) is paragraph text instead.  A footnote definition
     [^label]: ... is verbatim whole-line as established
     (par54), and its indented (>= 4) continuation lines --
     further paragraphs, lists, code -- belong to the footnote
     and stay verbatim with it, instead of the first such line
     being reflowed as a paragraph (markdown parsed, indent
     dropped) or a later one stripped as indented code. *)
  let ref_title_end s pos =
    (* title at [pos] in [s]; index just past it, if well-formed *)
    let len = String.length s in
    if pos >= len then None
    else
      let opener = s.[pos] in
      if opener = '"' || opener = '\'' || opener = '(' then
        let closer = if opener = '(' then ')' else opener in
        let rec go q =
          if q >= len then None
          else if s.[q] = '\\' && q + 1 < len then go (q + 2)
          else if opener = '(' && s.[q] = '(' then None
          else if s.[q] = closer then Some (q + 1)
          else go (q + 1)
        in
        go (pos + 1)
      else None
  in
  let ref_dest_end s pos =
    (* destination at [pos] in [s]; index just past it *)
    let len = String.length s in
    if pos >= len then None
    else if s.[pos] = '<' then
      let rec go q =
        if q >= len then None
        else if s.[q] = '\\' && q + 1 < len then go (q + 2)
        else if s.[q] = '<' then None
        else if s.[q] = '>' then Some (q + 1)
        else go (q + 1)
      in
      go (pos + 1)
    else
      let rec go q depth =
        if q >= len || s.[q] = ' ' || s.[q] = '\t' then
          if q > pos && depth = 0 then Some q else None
        else if s.[q] = '\\' && q + 1 < len then go (q + 2) depth
        else if s.[q] = '(' then go (q + 1) (depth + 1)
        else if s.[q] = ')' then
          if depth = 0 then None else go (q + 1) (depth - 1)
        else if Char.code s.[q] < 0x20 || s.[q] = '<' || s.[q] = '>'
        then None
        else go (q + 1) depth
      in
      go pos 0
  in
  let ref_skip_ws s pos =
    let len = String.length s in
    let rec go q =
      if q < len && (s.[q] = ' ' || s.[q] = '\t') then go (q + 1) else q
    in
    go pos
  in
  (* destination [+ title] filling [s] from [pos]: [`Complete]
     when a title is present or none can follow, [`Title_next]
     when only the destination is there *)
  let ref_dest_title s pos =
    match ref_dest_end s pos with
    | None -> `Invalid
    | Some after ->
        let q = ref_skip_ws s after in
        if q >= String.length s then `Title_next
        else if q = after then `Invalid
        else (
          match ref_title_end s q with
          | Some title_after
            when ref_skip_ws s title_after >= String.length s ->
              `Complete
          | _ -> `Invalid)
  in
  let ref_def_state line =
    let indent = leading_spaces line in
    let len = String.length line in
    if indent > 3 || indent >= len || line.[indent] <> '[' then `Invalid
    else
      let rec label_end q =
        if q >= len then None
        else if line.[q] = '\\' && q + 1 < len then label_end (q + 2)
        else if line.[q] = '[' then None
        else if line.[q] = ']' then Some q
        else label_end (q + 1)
      in
      match label_end (indent + 1) with
      | Some close
        when close + 1 < len && line.[close + 1] = ':'
             && trim (String.sub line (indent + 1) (close - indent - 1))
                <> "" ->
          let label =
            String.sub line (indent + 1) (close - indent - 1)
          in
          if String.length label > 0 && label.[0] = '^' then `Footnote
          else
            let pos = ref_skip_ws line (close + 2) in
            if pos >= len then `Dest_next
            else ref_dest_title line pos
      | _ -> `Invalid
  in
  let is_ref_def line = ref_def_state line <> `Invalid in
  (* the line after a definition, when it completes it: a
     title alone after a destination, or the destination
     (with optional title) after a bare [label]: *)
  let ref_def_continuation state line =
    if leading_spaces line > 3 then false
    else
      let pos = ref_skip_ws line 0 in
      match state with
      | `Title_next -> (
          match ref_title_end line pos with
          | Some after -> ref_skip_ws line after >= String.length line
          | None -> false)
      | `Dest_next -> ref_dest_title line pos <> `Invalid
      | _ -> false
  in
  (* A definition whose label or title itself spans lines
     ("[a\nb]: /u", "[a]: /u \"title\nmore\""): CommonMark
     allows both (no blank line inside), and the definition
     renders verbatim line by line like the destination/title
     on the next line already does.  Without this the lines
     reflowed as one paragraph -- joined with spaces, escapes
     in the title processed, and a following paragraph line
     or a preceding one swallowed the definition whole.
     Returns the number of lines consumed, only when the
     definition is complete and well-formed (destination,
     optional title, nothing after it on its line); an
     unclosed title, a blank line inside, or junk after the
     title is paragraph text as before.  Definitions that fit
     the single/next-line forms above return None here. *)
  let ref_def_span lines =
    match lines with
    | [] -> None
    | first :: _ ->
        let indent = leading_spaces first in
        if
          indent > 3 || indent >= String.length first
          || first.[indent] <> '['
          (* cheap bail before joining the chunk: a spanning
             label has no ']' on the first line, every other
             form has "]:" there, and a definition already
             complete on the first line cannot span *)
          || (contains first "]" && not (contains first "]:"))
          || ref_def_state first = `Complete
          || ref_def_state first = `Footnote
        then None
        else
          let rec take acc = function
            | [] -> List.rev acc
            | l :: _ when trim l = "" -> List.rev acc
            | l :: tl -> take (l :: acc) tl
          in
          let s = String.concat "\n" (take [] lines) in
          let len = String.length s in
          let rec label_end q =
            if q >= len then None
            else if s.[q] = '\\' && q + 1 < len then label_end (q + 2)
            else if s.[q] = '[' then None
            else if s.[q] = ']' then Some q
            else label_end (q + 1)
          in
          (* destination in the joined text: a line ending
             terminates a bare destination and may not sit
             inside an angle destination *)
          let dest_end pos =
            if pos >= len then None
            else if s.[pos] = '<' then
              let rec go q =
                if q >= len then None
                else if s.[q] = '\\' && q + 1 < len then go (q + 2)
                else if s.[q] = '<' || s.[q] = '\n' then None
                else if s.[q] = '>' then Some (q + 1)
                else go (q + 1)
              in
              go (pos + 1)
            else
              let rec go q depth =
                if
                  q >= len || s.[q] = ' ' || s.[q] = '\t'
                  || s.[q] = '\n'
                then if q > pos && depth = 0 then Some q else None
                else if s.[q] = '\\' && q + 1 < len then go (q + 2) depth
                else if s.[q] = '(' then go (q + 1) (depth + 1)
                else if s.[q] = ')' then
                  if depth = 0 then None else go (q + 1) (depth - 1)
                else if Char.code s.[q] < 0x20 || s.[q] = '<'
                        || s.[q] = '>'
                then None
                else go (q + 1) depth
              in
              go pos 0
          in
          (* whitespace holding at most one line ending *)
          let skip_ws1 pos =
            let q = ref_skip_ws s pos in
            if q < len && s.[q] = '\n' then ref_skip_ws s (q + 1)
            else q
          in
          let line_clean after =
            let q = ref_skip_ws s after in
            q >= len || s.[q] = '\n'
          in
          let consumed after =
            let rec count q acc =
              if q >= after then acc
              else count (q + 1) (if s.[q] = '\n' then acc + 1 else acc)
            in
            count 0 1
          in
          (match label_end (indent + 1) with
           | Some close when close + 1 < len && s.[close + 1] = ':' ->
               let label =
                 String.sub s (indent + 1) (close - indent - 1)
               in
               if
                 trim label = ""
                 || (String.length label > 0 && label.[0] = '^')
               then None
               else
                 let label_multiline = contains label "\n" in
                 let pos = skip_ws1 (close + 2) in
                 (match dest_end pos with
                  | None -> None
                  | Some after ->
                      let q = skip_ws1 after in
                      if q < len && q > after
                         && (s.[q] = '"' || s.[q] = '\''
                            || s.[q] = '(')
                      then
                        (match ref_title_end s q with
                         | Some title_after
                           when line_clean title_after
                                && (label_multiline
                                   || contains
                                        (String.sub s q
                                           (title_after - q))
                                        "\n") ->
                             Some (consumed title_after)
                         | _ -> None)
                      else if label_multiline && line_clean after then
                        Some (consumed after)
                      else None)
           | _ -> None)
  in
  let is_para_line line =
    let t = trim line in
    t <> "" && fence_open line = None && heading_level line = None
    && not (is_hr line) && list_item line = None
    && setext_level line = None && not (starts_with ">" t)
    && not (is_ref_def line) && html_block_start line = None
  in
  (* a line that continues a paragraph instead of interrupting
     it: paragraph text, plus a list item that does not start an
     ordered list at 1, or an empty list item of either kind
     (CommonMark list interruption rules; a lone "-" is a setext
     underline first, not an empty bullet).  A line indented 4+
     is paragraph text too, whatever block it looks like: block
     openers allow at most 3 spaces of indent and an indented
     code block cannot interrupt a paragraph, so "para" then
     "    - a" / "    > q" is one paragraph, not a list/quote
     (the same lines after a blank line are indented code, as
     par420 established, and a <=3-indent opener still
     interrupts) *)
  let is_para_continuation line =
    (leading_spaces line >= 4 && trim line <> "")
    || is_para_line line
    ||
    match list_item line with
    | Some (_, `Number label, item) ->
        (* the start number is the marker's numeric value, so
           "01."/"001)" start at 1 and interrupt like "1." *)
        let digits = String.sub label 0 (String.length label - 1) in
        int_of_string digits <> 1 || trim item = ""
    | Some (_, `Bullet _, item) ->
        trim item = "" && setext_level line = None
    | None -> false
  in
  (* A bare "[label]:" is only a definition when the next line
     supplies its destination (with an optional title): at the
     end of the text, before a blank line, or before a line
     that is not a destination, it is paragraph text and the
     shortcut conceals ("[a]:" shows "a:", "[a]:\njunk junk"
     joins as one paragraph), not a verbatim definition. *)
  let dest_next_incomplete line rest =
    ref_def_state line = `Dest_next
    &&
    match rest with
    | next :: _ -> not (ref_def_continuation `Dest_next next)
    | [] -> true
  in
  let is_para_line_ctx line rest =
    (is_para_line line && ref_def_span (line :: rest) = None)
    || dest_next_incomplete line rest
  in
  let is_para_continuation_ctx line rest =
    (is_para_continuation line && ref_def_span (line :: rest) = None)
    || dest_next_incomplete line rest
  in
  (* a GFM table header/delimiter row allows at most 3 spaces of
     indent like the other block openers: a 4+-indented header
     after a paragraph is paragraph text, and a 4+-indented
     delimiter row does not make the line above it a table *)
  let is_table_start line rest =
    leading_spaces line <= 3 && contains line "|"
    &&
    match rest with
    | delim :: _ when leading_spaces delim <= 3 -> (
        match table_delimiter delim with
        | Some aligns ->
            List.length (split_table_row line) = List.length aligns
        | None -> false)
    | _ -> false
  in
  (* Link reference definitions for this document: normalized
     label -> destination, first definition wins (CommonMark).
     Collected once over the whole text -- a usage may precede
     its definition, and a usage inside a quote, list, heading
     or table cell resolves against a definition anywhere in
     the document -- skipping fenced code, HTML blocks,
     indented code, table rows and footnote bodies, where a
     definition-looking line is not a definition.  Container
     markers are stripped first, so a definition inside a quote
     or list item counts.  Recursive container renders receive
     the collected set unchanged instead of rescanning their
     chunk. *)
  let refs =
    match refs with
    | Some refs -> refs
    | None ->
        let quote_strip_local line =
          let indent = leading_spaces line in
          if
            indent > 3 || indent >= String.length line
            || line.[indent] <> '>'
          then None
          else
            let rest =
              String.sub line (indent + 1)
                (String.length line - indent - 1)
            in
            Some
              (if
                 String.length rest > 0
                 && (rest.[0] = ' ' || rest.[0] = '\t')
               then String.sub rest 1 (String.length rest - 1)
               else rest)
        in
        let strip_containers line =
          let rec go l =
            match quote_strip_local l with
            | Some inner -> go inner
            | None -> (
                match list_item_full l with
                | Some (_, _, _, _, inner) -> go inner
                | None -> l)
          in
          go line
        in
        (* label of a definition line, index just past ':' *)
        let def_label line =
          let indent = leading_spaces line in
          let len = String.length line in
          if indent > 3 || indent >= len || line.[indent] <> '['
          then None
          else
            let rec label_end q =
              if q >= len then None
              else if line.[q] = '\\' && q + 1 < len then
                label_end (q + 2)
              else if line.[q] = '[' then None
              else if line.[q] = ']' then Some q
              else label_end (q + 1)
            in
            match label_end (indent + 1) with
            | Some close
              when close + 1 < len && line.[close + 1] = ':' ->
                Some
                  ( String.sub line (indent + 1) (close - indent - 1),
                    close + 2 )
            | _ -> None
        in
        (* destination at [pos] in [s], angle brackets stripped
           and escapes/entities decoded like an inline target *)
        let dest_at s pos =
          match ref_dest_end s pos with
          | None -> None
          | Some after ->
              let raw = String.sub s pos (after - pos) in
              let raw =
                if String.length raw >= 2 && raw.[0] = '<' then
                  String.sub raw 1 (String.length raw - 2)
                else raw
              in
              Some (decode_link_dest raw)
        in
        (* a definition whose label or title spans lines: parse
           label and destination out of the joined chunk
           [ref_def_span] already validated *)
        let parse_span lines count =
          let rec take k acc = function
            | l :: tl when k > 0 -> take (k - 1) (l :: acc) tl
            | _ -> List.rev acc
          in
          let s = String.concat "\n" (take count [] lines) in
          let len = String.length s in
          let indent = leading_spaces s in
          let rec label_end q =
            if q >= len then None
            else if s.[q] = '\\' && q + 1 < len then label_end (q + 2)
            else if s.[q] = '[' then None
            else if s.[q] = ']' then Some q
            else label_end (q + 1)
          in
          match label_end (indent + 1) with
          | Some close when close + 1 < len && s.[close + 1] = ':' ->
              let label =
                String.sub s (indent + 1) (close - indent - 1)
              in
              let pos = ref_skip_ws s (close + 2) in
              let pos =
                if pos < len && s.[pos] = '\n' then
                  ref_skip_ws s (pos + 1)
                else pos
              in
              (* bare destination may end at the line ending,
                 which [ref_dest_end] rejects *)
              let dest_end =
                if pos >= len then None
                else if s.[pos] = '<' then ref_dest_end s pos
                else
                  let rec go q depth =
                    if
                      q >= len || s.[q] = ' ' || s.[q] = '\t'
                      || s.[q] = '\n'
                    then if q > pos && depth = 0 then Some q else None
                    else if s.[q] = '\\' && q + 1 < len then
                      go (q + 2) depth
                    else if s.[q] = '(' then go (q + 1) (depth + 1)
                    else if s.[q] = ')' then
                      if depth = 0 then None else go (q + 1) (depth - 1)
                    else if
                      Char.code s.[q] < 0x20 || s.[q] = '<'
                      || s.[q] = '>'
                    then None
                    else go (q + 1) depth
                  in
                  go pos 0
              in
              Option.map
                (fun after ->
                  let raw = String.sub s pos (after - pos) in
                  let raw =
                    if String.length raw >= 2 && raw.[0] = '<' then
                      String.sub raw 1 (String.length raw - 2)
                    else raw
                  in
                  (label, decode_link_dest raw))
                dest_end
          | _ -> None
        in
        (* (label, destination, lines consumed) for a
           well-formed definition at [line]; [rest] is the
           following container-stripped lines *)
        let parse_def line rest =
          match ref_def_span (line :: rest) with
          | Some count ->
              Option.map
                (fun (label, dest) -> (label, dest, count))
                (parse_span (line :: rest) count)
          | None -> (
              match (ref_def_state line, def_label line) with
              | (`Complete | `Title_next), Some (label, after_colon) ->
                  let state = ref_def_state line in
                  let pos = ref_skip_ws line after_colon in
                  Option.map
                    (fun dest ->
                      let consumed =
                        match rest with
                        | next :: _
                          when state = `Title_next
                               && ref_def_continuation `Title_next
                                    next ->
                            2
                        | _ -> 1
                      in
                      (label, dest, consumed))
                    (dest_at line pos)
              | `Dest_next, Some (label, _) -> (
                  match rest with
                  | next :: tl
                    when ref_def_continuation `Dest_next next ->
                      let pos = ref_skip_ws next 0 in
                      Option.map
                        (fun dest ->
                          let consumed =
                            match tl with
                            | title :: _
                              when ref_dest_title next pos
                                   = `Title_next
                                   && ref_def_continuation
                                        `Title_next title ->
                                3
                            | _ -> 2
                          in
                          (label, dest, consumed))
                        (dest_at next pos)
                  | _ -> None)
              | _ -> None)
        in
        let collected = ref [] in
        let add label dest =
          let key = normalize_ref_label label in
          if key <> "" && not (List.mem_assoc key !collected) then
            collected := (key, dest) :: !collected
        in
        let rec drop k = function
          | _ :: tl when k > 0 -> drop (k - 1) tl
          | l -> l
        in
        (* (raw, container-stripped) per line, computed once;
           fence/HTML state opened at the top level reads raw
           lines, state opened inside a container reads
           stripped lines, mirroring the recursive render *)
        let pairs =
          map_tail (fun line -> (line, strip_containers line)) lines
        in
        let rec scan fence html prev_blank = function
          | [] -> ()
          | (raw, stripped) :: rest ->
              let in_container = stripped <> raw in
              (match fence with
               | Some (f, fence_in_container) ->
                   let line =
                     if fence_in_container then stripped else raw
                   in
                   scan
                     (if fence_close f line then None else fence)
                     html false rest
               | None -> (
                   match html with
                   | Some (terminator, html_in_container) ->
                       let line =
                         if html_in_container then stripped else raw
                       in
                       if
                         (terminator = "" && trim line = "")
                         || html_block_ends terminator line
                       then scan None None (trim line = "") rest
                       else scan None html false rest
                   | None ->
                       if trim stripped = "" then
                         scan None None true rest
                       else if fence_open stripped <> None then
                         scan
                           (Option.map
                              (fun f -> (f, in_container))
                              (fence_open stripped))
                           None false rest
                       else if
                         html_block_start stripped <> None
                         || html_block_type7 stripped
                       then
                         let html =
                           match html_block_start stripped with
                           | Some terminator ->
                               if html_block_ends terminator stripped
                               then None
                               else Some (terminator, in_container)
                           | None -> Some ("", in_container)
                         in
                         scan None html false rest
                       else if
                         prev_blank && leading_spaces stripped >= 4
                       then
                         (* indented code block; [prev_blank]
                            stays set so consecutive indented
                            lines stay code *)
                         scan None None true rest
                       else if ref_def_state stripped = `Footnote
                       then
                         (* footnote body: indented lines (and
                            blank lines an indented line follows)
                            are verbatim, not definitions *)
                         let indented (_, s) =
                           trim s <> "" && leading_spaces s >= 4
                         in
                         let rec consume = function
                           | pair :: tl when indented pair ->
                               consume tl
                           | ((_, s) :: tl) as remaining
                             when trim s = "" ->
                               let rec peek = function
                                 | [] -> false
                                 | pair :: _ when indented pair -> true
                                 | (_, s) :: rest when trim s = "" ->
                                     peek rest
                                 | _ -> false
                               in
                               if peek tl then consume tl
                               else remaining
                           | remaining -> remaining
                         in
                         scan None None false (consume rest)
                       else
                         let stripped_rest =
                           lazy (map_tail snd rest)
                         in
                         if
                           contains stripped "|"
                           && is_table_start stripped
                                (Lazy.force stripped_rest)
                         then
                           (* table rows are cells, never
                              definitions *)
                           let rec consume_rows = function
                             | (row_raw, row) :: tl
                               when trim row <> ""
                                    && fence_open row = None
                                    && heading_level row = None
                                    && not (is_hr row)
                                    && list_item row = None
                                    && html_block_start row = None
                                    && (not in_container
                                       || row_raw <> row) ->
                                 consume_rows tl
                             | remaining -> remaining
                           in
                           scan None None false
                             (consume_rows (drop 1 rest))
                         else
                           match
                             if
                               let indent = leading_spaces stripped in
                               indent <= 3
                               && indent < String.length stripped
                               && stripped.[indent] = '['
                             then
                               parse_def stripped
                                 (Lazy.force stripped_rest)
                             else None
                           with
                           | Some (label, dest, consumed) ->
                               add label dest;
                               scan None None false
                                 (drop (consumed - 1) rest)
                           | None -> scan None None false rest))
        in
        scan None None true pairs;
        List.rev !collected
  in
  (* cache fingerprint for the definition set: a definition
     arriving/changing, or its file appearing/disappearing,
     re-renders exactly the units holding a '[' *)
  let refs_key =
    match file_link with
    | None -> ""
    | Some resolve ->
        if refs = [] then ""
        else
          "|refs:"
          ^ String.concat "\000"
              (map_tail
                 (fun (label, dest) ->
                   label ^ "=" ^ dest ^ "="
                   ^ Option.value (resolve dest) ~default:"-")
                 refs)
  in
  let refs_key_for s = if contains s "[" then refs_key else "" in
  (* a trailing backslash run is a hard break only when odd:
     the last backslash is unescaped, the pairs before it stay
     literal; an even run is escaped backslashes and soft-wraps *)
  let trailing_backslash_odd line =
    let len = String.length line in
    let rec count i acc =
      if i >= 0 && line.[i] = '\\' then count (i - 1) (acc + 1) else acc
    in
    count (len - 1) 0 mod 2 = 1
  in
  let hard_break line =
    let len = String.length line in
    (len >= 2 && line.[len - 1] = ' ' && line.[len - 2] = ' ')
    || trailing_backslash_odd line
  in
  (* Is [pos] in [text] inside a code span?  A backslash at
     the end of a line inside a code span is code content,
     not a hard-break marker ("`foo\\\nbar`" shows
     "foo\ bar"), so paragraph/list joining must not strip
     it.  An unmatched backtick run opens nothing, and an
     escaped backtick outside a span is literal. *)
  let in_code_span_at text pos =
    let n = String.length text in
    let is_punct c =
      String.contains "!\"#$%&'()*+,-./:;<=>?@[\\]^_`{|}~" c
    in
    let tick_run i =
      let rec go j =
        if j < n && text.[j] = '`' then go (j + 1) else j
      in
      go i - i
    in
    let rec go i =
      if i >= n || i > pos then false
      else if text.[i] = '\\' && i + 1 < n && is_punct text.[i + 1]
      then go (i + 2)
      else if text.[i] = '`' then
        let count = tick_run i in
        let rec find_close j =
          if j >= n then None
          else if text.[j] = '`' then
            let run = tick_run j in
            if run = count then Some (j + run) else find_close (j + run)
          else find_close (j + 1)
        in
        (match find_close (i + count) with
         | Some after ->
             if pos > i && pos < after then true else go after
         | None -> go (i + count))
      else go (i + 1)
    in
    go 0
  in
  let render_paragraph ~para_at_eof lines =
    (* Join the paragraph into one inline text: soft breaks
       become spaces, hard breaks the '\n' sentinel.  The
       whole paragraph goes through inline_markdown once, so
       an emphasis/code/link/strikethrough span crossing a
       hard break still parses as one span ("*foo\\\nbar*",
       "[foo  \nbar](/url)"); splitting into per-segment
       inline runs first left every such span literal.  The
       rendered text is then split back at the sentinel and
       each piece wrapped.  Rendered paragraphs go through
       the same bounded line cache as single lines: a
       completed paragraph is immutable, and re-running
       inline_markdown + wrap_styled over the merged paragraph
       on every frame was the dominant allocation source in
       long transcripts (tens of MB per frame, GC pressure
       spikes on send/stream).  Returns lines plus the joined
       text (setext source) so callers do not recompute it. *)
    let last_index = List.length lines - 1 in
    let raw_joined =
      String.concat "\n" (map_tail trim lines)
    in
    let text =
      let buf = Buffer.create 128 in
      let offset = ref 0 in
      List.iteri
        (fun i line ->
          let t = trim line in
          let len = String.length t in
          (* only a backslash immediately before a newline is
             the hard-break marker: one before trailing spaces
             (the two-space break) stays literal, and so does
             one at the very end of the text, where no newline
             follows it, and one inside a code span *)
          let t =
            if
              trailing_backslash_odd line
              && not (para_at_eof && i = last_index)
              && not
                   (in_code_span_at raw_joined (!offset + len - 1))
            then trim (String.sub t 0 (len - 1))
            else t
          in
          offset := !offset + len + 1;
          if i > 0 then
            Buffer.add_char buf
              (if hard_break (List.nth lines (i - 1)) then '\n'
               else '\001');
          Buffer.add_string buf t)
        lines;
      Buffer.contents buf
    in
    let source =
      replace_all ~pattern:"\001" ~with_:" "
        (replace_all ~pattern:"\n" ~with_:" " text)
    in
    if trim text = "" then ([], source)
    else
      let cache_key =
        key_prefix ^ "para|" ^ session_label_key text ^ file_link_key text
        ^ refs_key_for text ^ "|" ^ text
      in
      match cache_find markdown_line_cache cache_key with
      | Some entry when entry.ml_theme == theme ->
          (entry.ml_lines, source)
      | _ ->
          let rendered =
            inline_markdown ~italic_base:italic ~refs ?session_label
              ~session_link_targets ?file_link ~file_link_targets ~color
              ~theme ~mode ~base_fg text
            |> String.split_on_char '\n'
            |> concat_map_tail (fun piece ->
                   let piece =
                     replace_all ~pattern:"\001" ~with_:" " piece
                   in
                   if trim piece = "" then [ "" ]
                   else wrap_styled width piece)
          in
          (* a hard break at the very start/end of the
             paragraph makes no empty line *)
          let rec drop_blank = function
            | l :: tl when trim l = "" -> drop_blank tl
            | l -> l
          in
          let rendered =
            drop_blank rendered |> List.rev |> drop_blank |> List.rev
          in
          if String.length text <= 262144 then
            cache_put markdown_line_cache cache_key
              { ml_theme = theme; ml_lines = rendered; ml_fence = false };
          (rendered, source)
  in
  (* blockquote marker: <=3 indent, '>', one optional space;
     returns the inner line *)
  let quote_strip line =
    let indent = leading_spaces line in
    if indent > 3 || indent >= String.length line || line.[indent] <> '>'
    then None
    else
      let rest =
        String.sub line (indent + 1) (String.length line - indent - 1)
      in
      Some
        (if
           String.length rest > 0 && (rest.[0] = ' ' || rest.[0] = '\t')
         then String.sub rest 1 (String.length rest - 1)
         else rest)
  in
  (* Whether collected container lines end inside an open
     paragraph -- the only block a lazy (unmarked) continuation
     line may join (CommonMark).  After a heading, fence, rule,
     indented code, HTML block, table, reference/footnote
     definition or setext heading inside a quote or list item,
     an unmarked line is outside the container, not a new
     paragraph inside it; inside a nested quote/list it joins
     only that container's open paragraph. *)
  let inner_open_para lines =
    let strip_containers line =
      let rec go l =
        match quote_strip l with
        | Some inner -> go inner
        | None -> (
            match list_item_full l with
            | Some (_, _, _, _, inner) -> go inner
            | None -> l)
      in
      go line
    in
    (* scan state: fence, html terminator, table open, previous
       block kind, reference-definition state awaiting its
       continuation, footnote verbatim continuation *)
    let rec scan fence html table prev_kind prev_stripped ref_state footnote =
      function
      | [] ->
          (* an unclosed multiline definition is still the
             paragraph it will be extracted from, so its next
             line may join lazily; a completed one may not *)
          (prev_kind = `Para
          || (match ref_state with Some (`Span _) -> true | _ -> false))
          && fence = None && html = None && not table
      | line :: rest ->
          let stripped = strip_containers line in
          if fence <> None then
            let fence =
              match fence with
              | Some f when fence_close f stripped -> None
              | other -> other
            in
            scan fence html table `Other stripped None false rest
          else if html <> None then
            let html =
              match html with
              | Some terminator
                when (terminator = "" && trim line = "")
                     || html_block_ends terminator stripped ->
                  None
              | other -> other
            in
            scan fence html table
              (if trim line = "" then `Blank else `Other)
              stripped None false rest
          else if trim line = "" then
            scan fence html false `Blank stripped ref_state footnote rest
          else if
            (match ref_state with
             | Some (`Span _) -> true
             | Some state -> ref_def_continuation state stripped
             | None -> false)
            || (footnote && leading_spaces line >= 4)
          then
            scan fence html false `Other stripped
              (match ref_state with
               | Some (`Span remaining) when remaining > 1 ->
                   Some (`Span (remaining - 1))
               | _ -> None)
              footnote rest
          else
            let is_delimiter =
              prev_kind = `Para && contains prev_stripped "|"
              &&
              match table_delimiter stripped with
              | Some aligns ->
                  List.length (split_table_row prev_stripped)
                  = List.length aligns
              | None -> false
            in
            let table_row =
              table && fence_open stripped = None
              && heading_level stripped = None && not (is_hr stripped)
              && list_item stripped = None
              && quote_strip stripped = None
              && html_block_start stripped = None
            in
            let span =
              ref_def_span (stripped :: map_tail strip_containers rest)
            in
            let kind =
              if is_delimiter || table_row then `Table
              else if span <> None then `Other
              else if fence_open stripped <> None then `Other
              else if
                html_block_start stripped <> None
                || html_block_type7 stripped
              then `Other
              else if heading_level stripped <> None || is_hr stripped
              then `Other
              else if setext_level stripped <> None && prev_kind = `Para
              then `Other
              else if
                is_ref_def stripped
                && not
                     (dest_next_incomplete stripped
                        (map_tail strip_containers rest))
              then `Other
              else if trim stripped = "" then `Other
              else if
                leading_spaces stripped >= 4
                && (prev_kind = `Blank || prev_kind = `Code
                   || prev_kind = `Start)
              then `Code
              else if
                is_para_line_ctx stripped (map_tail strip_containers rest)
                || is_para_continuation stripped
                || is_para_continuation line
              then `Para
              else `Other
            in
            let fence =
              match kind with
              | `Other -> fence_open stripped
              | _ -> None
            in
            let html =
              match html_block_start stripped with
              | Some terminator
                when not (html_block_ends terminator stripped) ->
                  Some terminator
              | Some _ -> None
              | None ->
                  if html_block_type7 stripped then Some "" else None
            in
            scan fence html (kind = `Table) kind stripped
              (match span with
               | Some count when count > 1 -> Some (`Span (count - 1))
               | _ -> (
                   match ref_def_state stripped with
                   | `Invalid -> None
                   | `Dest_next
                     when dest_next_incomplete stripped
                            (map_tail strip_containers rest) ->
                       None
                   | state -> Some state))
              (ref_def_state stripped = `Footnote
              || (footnote && leading_spaces line >= 4))
              rest
    in
    scan None None false `Start "" None false lines
  in
  let render_list_item indent kind item =
    let marker =
      match kind with
      | `Bullet c -> String.make 1 c ^ " "
      | `Number label -> label ^ " "
    in
    (* task list: - [ ] / - [x]; unchecked in text.muted,
       checked in feedback.success (markup.list.unchecked/checked) *)
    let task, item =
      (* GFM task list item, bullet or ordered; the checkbox may
         end the item ("- [ ]" alone is still a task) *)
      if
        String.length item >= 3 && item.[0] = '[' && item.[2] = ']'
        && (item.[1] = ' ' || item.[1] = 'x' || item.[1] = 'X')
        && (String.length item = 3 || item.[3] = ' ' || item.[3] = '\t'
            || item.[3] = '\001')
      then
        ( Some item.[1],
          if String.length item = 3 then ""
          else String.sub item 4 (String.length item - 4) )
      else (None, item)
    in
    let prefix = String.make indent ' ' in
    let task_text, task_w =
      match task with
      | Some ' ' -> (styled ~color theme.Tui_theme.text_muted "[ ] ", 4)
      | Some _ ->
          ( styled ~color theme.Tui_theme.text_feedback_success.base
              "[x] ",
            4 )
      | None -> ("", 0)
    in
    let avail =
      max 1 (width - indent - Tui.text_width marker - task_w)
    in
    let wrapped =
      if trim item = "" then [ "" ]
      else
        (* a '\n' in the item is a hard break joining
           continuation lines: inline spans may cross it, the
           rendered lines may not *)
        inline_markdown ~italic_base:italic ~refs ?session_label
          ~session_link_targets ?file_link ~file_link_targets ~color ~theme
          ~mode ~base_fg item
        |> String.split_on_char '\n'
        |> concat_map_tail (fun piece ->
               let piece =
                 replace_all ~pattern:"\001" ~with_:" " piece
               in
               if trim piece = "" then [ "" ]
               else wrap_styled avail piece)
    in
    mapi_tail
      (fun i l ->
        if i = 0 then
          prefix ^ styled ~color md.list_item marker ^ task_text ^ l
        else
          prefix
          ^ String.make (Tui.text_width marker + task_w) ' '
          ^ l)
      wrapped
  in
  (* Container dedent: a line explicitly marked for this
     container (a '>' line inside a quote, an indented line
     inside a list item) that follows a nested container block
     (a nested quote, or in a list item a nested list/quote) is
     a new block at this level, not a lazy continuation of the
     nested paragraph -- "> > nested" then "> outer" puts
     "outer" in the outer quote, and "- > quoted" then an
     indented "para" puts it in the item after the quote.
     Stripping the container marker loses that distinction, so
     collected inner lines carry an explicit flag and rendering
     splits into chunks at such a dedent (a truly lazy line,
     with no marker at this level, still joins).  Lines inside
     a fence or HTML block never split.  A plain list inside a
     quote keeps its lazy item continuation ("> - a" then
     "> para" joins the item); only a list whose item itself
     opens a container dedents. *)
  let dedent_chunks ~in_list lines =
    let nested_threshold prev_line prev =
      match quote_strip prev with
      | Some inner ->
          if trim inner = "" then None
          else Some (if in_list then 2 else max_int)
      | None -> (
          match list_item prev with
          | Some (indent, kind, item)
            when (in_list || quote_strip item <> None
                 || list_item item <> None)
                 (* an ordered item not starting at 1 (or an empty
                    item) after a paragraph line never opened a
                    nested list: it is paragraph text, and the
                    following base-level line continues that
                    paragraph instead of dedenting out of a list
                    that does not exist ("- a" / "  3. b" /
                    "  4. c" is one item paragraph) *)
                 && not
                      (is_para_continuation prev
                      && list_item prev <> None
                      &&
                      match prev_line with
                      | Some before ->
                          is_para_line before
                          || is_para_continuation before
                      | None -> false) ->
              let marker_w =
                match kind with
                | `Bullet _ -> 2
                | `Number label -> String.length label + 1
              in
              Some (indent + marker_w)
          | _ -> None)
    in
    (* [active] is the dedent threshold of the nested container
       block the previous lines are inside: it stays active over
       its indented continuation lines ("- inner" then an
       indented "cont"), so a following base-level line still
       dedents; a blank line suspends it (the blank already
       separates, and splitting there would drop it) until an
       indented continuation resumes the nested block. *)
    let rec go chunks cur active saw_blank fence html prev_line = function
      | [] -> List.rev (List.rev cur :: chunks)
      | (line, explicit) :: tl ->
          let split =
            fence = None && html = None && explicit && not saw_blank
            && trim line <> "" && is_para_continuation line
            &&
            match active with
            | Some threshold -> leading_spaces line < threshold
            | None -> false
          in
          let active, saw_blank =
            if trim line = "" then (active, true)
            else
              match nested_threshold prev_line line with
              | Some _ as threshold -> (threshold, false)
              | None -> (
                  match active with
                  | Some threshold
                    when leading_spaces line >= threshold ->
                      (active, false)
                  | _ -> (None, false))
          in
          let fence, html =
            match fence with
            | Some f ->
                ((if fence_close f line then None else fence), html)
            | None -> (
                match html with
                | Some terminator ->
                    if
                      (terminator = "" && trim line = "")
                      || html_block_ends terminator line
                    then (None, None)
                    else (None, html)
                | None -> (
                    match fence_open line with
                    | Some _ as f -> (f, None)
                    | None -> (
                        match html_block_start line with
                        | Some terminator ->
                            if html_block_ends terminator line then
                              (None, None)
                            else (None, Some terminator)
                        | None ->
                            if html_block_type7 line then
                              (None, Some "")
                            else (None, None))))
          in
          let prev_line =
            if trim line = "" then None else Some line
          in
          if split then
            go (List.rev cur :: chunks) [ line ] active saw_blank fence
              html prev_line tl
          else
            go chunks (line :: cur) active saw_blank fence html
              prev_line tl
    in
    go [] [] None false None None None lines
    |> List.filter (fun chunk -> chunk <> [])
  in
  (* A list item holding block content: a loose item's second
     paragraph, an indented quote/fence/table/heading/code block
     under the item, or an item whose own text opens a block
     ("- # head", "- > quote").  Collect the item's lines
     (indented lines stripped of the content indent, blank lines
     only when an indented line follows, lazy paragraph lines,
     fence contents whatever their indent) so the caller can
     render them as markdown in the column right of the marker,
     instead of dropping the item indent and rendering the block
     at the transcript margin.  Task items keep the flat
     rendering (their checkbox is not markdown).  Returns
     (indent, kind, content_indent, inner lines, remaining). *)
  let list_block_content line rest =
    (* a thematic break wins over a list reading of the same
       line ("- - -" is a rule, not a nested item) *)
    if is_hr line then None
    else
    match list_item_full line with
    | None -> None
    | Some (indent, kind, item, content_indent, inner) ->
        let marker_w =
          match kind with
          | `Bullet _ -> 2
          | `Number label -> String.length label + 1
        in
        (* membership/stripping use the true content indent
           ("-  foo" continues at 3, "-\tfoo" at 4); rendering
           normalizes to the marker column, as before *)
        let display_indent = indent + marker_w in
        let code_first = inner <> item in
        let is_task =
          (not code_first)
          && String.length item >= 3 && item.[0] = '[' && item.[2] = ']'
          && (item.[1] = ' ' || item.[1] = 'x' || item.[1] = 'X')
          && (String.length item = 3 || item.[3] = ' ' || item.[3] = '\t')
        in
        if is_task then None
        else
          let item_opener =
            code_first || heading_level item <> None
            || quote_strip item <> None || fence_open item <> None
            || list_item item <> None
            (* a thematic break opening the item ("- ***",
               "- ___") is block content like a heading/quote,
               not literal marker text; "- ---" never reaches
               here, the whole line is already a rule *)
            || is_hr item
          in
          let strip_indent l =
            let n = min content_indent (leading_spaces l) in
            String.sub l n (String.length l - n)
          in
          (* an HTML block with a terminator (script/pre/comment
             and kin) owns its blank lines like a fence does;
             type 6/7 blocks end at the first blank, so they
             never shield the two-blank rule below *)
          let html_open line =
            match html_block_start line with
            | Some terminator
              when terminator <> ""
                   && not (html_block_ends terminator line) ->
                Some terminator
            | _ -> None
          in
          let rec collect fence html acc saw_indented = function
            | [] -> (List.rev acc, saw_indented, [])
            | next :: tl -> (
                match fence with
                | Some f ->
                    let stripped = strip_indent next in
                    if
                      trim next <> ""
                      && leading_spaces next < content_indent
                      && not (fence_close f stripped)
                    then
                      (* an unindented line is not fence content of
                         the item: the container (and its fence)
                         ends before it *)
                      (List.rev acc, saw_indented, next :: tl)
                    else
                      let fence =
                        if fence_close f stripped then None else Some f
                      in
                      collect fence None ((stripped, true) :: acc) true
                        tl
                | None ->
                    if trim next = "" then
                      let rec peek = function
                        | [] -> false
                        | l :: _ when trim l <> "" ->
                            leading_spaces l >= content_indent
                        | _ :: rest -> peek rest
                      in
                      (* two blank lines end all containing lists:
                         an indented line after them is outside the
                         item (a top-level paragraph or indented
                         code), not a loose item continuation --
                         unless a fence/HTML block inside the item
                         owns the blanks *)
                      if
                        html = None
                        && (match tl with
                            | following :: _ -> trim following = ""
                            | [] -> false)
                      then (List.rev acc, saw_indented, next :: tl)
                      else if peek tl then
                        collect None html (("", true) :: acc)
                          saw_indented tl
                      else (List.rev acc, saw_indented, next :: tl)
                    else if leading_spaces next >= content_indent then
                      let stripped = strip_indent next in
                      let fence = fence_open stripped in
                      let html =
                        match html with
                        | Some terminator ->
                            if html_block_ends terminator stripped then
                              None
                            else html
                        | None ->
                            if fence = None then html_open stripped
                            else None
                      in
                      collect fence html ((stripped, true) :: acc) true
                        tl
                    else if list_item next <> None then
                      (List.rev acc, saw_indented, next :: tl)
                    else if
                      is_para_continuation_ctx next tl
                      && inner_open_para
                           (inner
                           :: map_tail fst (List.rev acc))
                    then
                      collect None None ((next, false) :: acc)
                        saw_indented tl
                    else (List.rev acc, saw_indented, next :: tl))
          in
          let collected, saw_indented, remaining =
            collect (fence_open inner)
              (if fence_open inner = None then html_open inner else None)
              [] false rest
          in
          if item_opener || saw_indented then
            Some
              ( indent,
                kind,
                display_indent,
                (inner, true) :: collected,
                remaining )
          else None
  in
  (* Replace a paragraph's rendered lines in [acc] (reversed)
     with its setext heading.  Link reference definitions may
     sit between the paragraph and its underline ("Foo" /
     "[bar]: /url" / "===" is a heading plus the definition,
     not a paragraph, a definition and a literal "==="; with
     "---" the underline is not a thematic break either):
     [refs_after] rendered definition lines on top of [acc]
     are kept, after the heading. *)
  let setext_replace level para_source para_count refs_after acc =
    let rec take k acc = function
      | l :: tl when k > 0 -> take (k - 1) (l :: acc) tl
      | rest -> (acc, rest)
    in
    (* taking from the reversed accumulator and consing
       restores the definitions' original order *)
    let def_lines, rest = take refs_after [] acc in
    let rec drop k = function
      | _ :: tl when k > 0 -> drop (k - 1) tl
      | l -> l
    in
    let acc = drop para_count rest in
    List.rev_append
      (heading_lines ~refs level para_source @ def_lines)
      acc
  in
  let rec go_html terminator acc = function
    | [] -> List.rev acc
    | line :: rest ->
        if terminator = "" && trim line = "" then
          go None true None ("" :: acc) rest
        else
          let rendered = verbatim_wrap_lines line in
          if html_block_ends terminator line
          then go None false None (List.rev_append rendered acc) rest
          else go_html terminator (List.rev_append rendered acc) rest
  and go fence prev_blank last_para acc = function
    | [] -> List.rev acc
    | line :: rest -> (
        match fence with
        | Some f ->
            if fence_close f line then
              go None false None
                (List.rev_append
                   (match mode with
                    | Rendered -> []
                    | Source -> verbatim_wrap_lines ~fg:md.code line)
                   acc)
                rest
            else
              let _, _, lang, findent = f in
              (* content strips up to the opening fence's indent *)
              let strip = min findent (leading_spaces line) in
              let line =
                String.sub line strip (String.length line - strip)
              in
              go fence false None
                (List.rev_append (code_wrap_lines ?lang line) acc)
                rest
        | None
          when html_block_start line <> None || html_block_type7 line -> (
            let rendered = verbatim_wrap_lines line in
            match html_block_start line with
            | Some terminator ->
                if html_block_ends terminator line
                then go None false None (List.rev_append rendered acc) rest
                else go_html terminator (List.rev_append rendered acc) rest
            | None ->
                (* type 7: verbatim until the next blank line *)
                go_html "" (List.rev_append rendered acc) rest)
        | None
          when (prev_blank || last_para = None)
               && leading_spaces line >= 4 && trim line <> "" ->
            (* indented code block: consecutive >=4-indent lines,
               verbatim (a 4-indent fence or list marker is code,
               not a fence/list; a nested list under an item is
               collected by list_block_content before this).  It
               cannot interrupt a paragraph (last_para set, so an
               indented line there is paragraph continuation),
               but a closed block before it -- heading, thematic
               break, fence, table, quote, definition -- needs no
               blank line: "# head" then an indented line is code,
               not a paragraph joining the next indented line *)
            let rec collect acc = function
              | next :: tl
                when leading_spaces next >= 4 && trim next <> "" ->
                  collect (next :: acc) tl
              | remaining -> (List.rev acc, remaining)
            in
            let block, remaining = collect [ line ] rest in
            let rendered =
              concat_map_tail
                (fun l ->
                  code_wrap_lines
                    (String.sub l 4 (String.length l - 4)))
                block
            in
            go None false None (List.rev_append rendered acc) remaining
        | None
          when (ref_def_state line <> `Invalid
                && not (dest_next_incomplete line rest))
               || ref_def_span (line :: rest) <> None ->
            (* reference/footnote definition: verbatim, with a
               destination/title continuation line consumed
               verbatim too, and every line of a definition
               whose label or title spans lines.  A footnote
               definition also owns
               its indented continuation: lines indented >= 4,
               and blank lines that an indented line follows
               (further paragraphs of the footnote), all
               verbatim; an unindented line ends it. *)
            let state = ref_def_state line in
            let rendered = verbatim_wrap_lines line in
            if state = `Footnote then
              let indented l =
                trim l <> "" && leading_spaces l >= 4
              in
              let rec collect acc = function
                | next :: tl when indented next ->
                    collect (next :: acc) tl
                | (next :: tl) as lines when trim next = "" ->
                    let rec peek = function
                      | [] -> false
                      | l :: _ when trim l <> "" -> indented l
                      | _ :: rest -> peek rest
                    in
                    if peek tl then collect (next :: acc) tl
                    else (List.rev acc, lines)
                | lines -> (List.rev acc, lines)
              in
              let continuation, remaining = collect [] rest in
              let rendered_continuation =
                concat_map_tail
                  (fun l ->
                    if trim l = "" then [ "" ]
                    else verbatim_wrap_lines l)
                  continuation
              in
              go None false None
                (List.rev_append rendered_continuation
                   (List.rev_append rendered acc))
                remaining
            else
              (* a definition inside a paragraph chunk does not
                 close the paragraph for setext purposes: keep
                 it, counting the definition lines rendered
                 after it *)
              let keep_para added =
                match last_para with
                | Some (source, count, refs_after) ->
                    Some (source, count, refs_after + added)
                | None -> None
              in
              (match ref_def_span (line :: rest) with
               | Some count ->
                   let rec take k acc = function
                     | l :: tl when k > 0 -> take (k - 1) (l :: acc) tl
                     | remaining -> (List.rev acc, remaining)
                   in
                   let span_lines, remaining = take count [] (line :: rest) in
                   let rendered_span =
                     concat_map_tail verbatim_wrap_lines span_lines
                   in
                   go None false
                     (keep_para (List.length rendered_span))
                     (List.rev_append rendered_span acc)
                     remaining
               | None -> (
                   match rest with
                   | next :: tl when ref_def_continuation state next ->
                       let continuation = verbatim_wrap_lines next in
                       go None false
                         (keep_para
                            (List.length rendered
                            + List.length continuation))
                         (List.rev_append continuation
                            (List.rev_append rendered acc))
                         tl
                   | _ ->
                       go None false
                         (keep_para (List.length rendered))
                         (List.rev_append rendered acc) rest))
        | None when mode = Rendered && quote_strip line <> None ->
            (* blockquote: inner blocks parse as markdown (heading,
               list, fence, nested quote), soft lines reflow, a
               lazy paragraph line continues the quote *)
            let rec collect inner = function
              | next :: tl -> (
                  match quote_strip next with
                  | Some stripped ->
                      collect ((stripped, true) :: inner) tl
                  | None
                    when is_para_continuation_ctx next tl
                         && inner_open_para
                              (map_tail fst (List.rev inner)) ->
                      collect ((next, false) :: inner) tl
                  | None -> (List.rev inner, next :: tl))
              | [] -> (List.rev inner, [])
            in
            let first =
              match quote_strip line with Some v -> v | None -> line
            in
            let inner, remaining = collect [ (first, true) ] rest in
            let rec drop_blank = function
              | (l, _) :: tl when trim l = "" -> drop_blank tl
              | l -> l
            in
            let inner =
              drop_blank inner |> List.rev |> drop_blank |> List.rev
            in
            let rendered =
              if inner = [] then [ styled ~color md.block_quote "│ " ]
              else
                let chunks = dedent_chunks ~in_list:false inner in
                let last_chunk = List.length chunks - 1 in
                chunks
                |> concat_map_tail (fun chunk ->
                       markdown_lines ~color ~theme ~mode
                         ?session_label ~session_link_targets ?file_link
                         ~file_link_targets ~refs
                         ~fg:md.block_quote ~italic:true
                         ~at_eof:
                           (at_eof && remaining = []
                           && chunk == List.nth chunks last_chunk)
                         ~width:(max 1 (width - 2))
                         (String.concat "\n" chunk))
                |> map_tail (fun l ->
                       styled ~color md.block_quote "│ " ^ l)
            in
            go None false None (List.rev_append rendered acc) remaining
        | None
          when mode = Rendered && setext_level line <> None
               && last_para <> None && not prev_blank -> (
            (* a lone "-" under a paragraph is its setext
               underline, not an empty bullet item interrupting
               it (empty items cannot interrupt a paragraph) *)
            match (setext_level line, last_para) with
            | Some level, Some (para_source, para_count, refs_after) ->
                go None false None
                  (setext_replace level para_source para_count
                     refs_after acc)
                  rest
            | _ -> go None false None acc rest)
        | None
          when list_block_content line rest <> None ->
            let indent, kind, content_indent, inner, remaining =
              match list_block_content line rest with
              | Some v -> v
              | None -> (0, `Bullet '-', 2, [ (line, true) ], rest)
            in
            let marker =
              match kind with
              | `Bullet c -> String.make 1 c ^ " "
              | `Number label -> label ^ " "
            in
            let rendered =
              let chunks = dedent_chunks ~in_list:true inner in
              let last_chunk = List.length chunks - 1 in
              chunks
              |> concat_map_tail (fun chunk ->
                     markdown_lines ~color ~theme ~mode ?session_label
                       ~session_link_targets ?file_link ~file_link_targets
                       ~refs
                       ~fg:base_fg ~italic
                       ~at_eof:
                         (at_eof && remaining = []
                         && chunk == List.nth chunks last_chunk)
                       ~width:(max 1 (width - content_indent))
                       (String.concat "\n" chunk))
              |> mapi_tail (fun i l ->
                     if i = 0 then
                       String.make indent ' '
                       ^ styled ~color md.list_item marker
                       ^ l
                     else if l = "" then ""
                     else String.make content_indent ' ' ^ l)
            in
            go None false None (List.rev_append rendered acc) remaining
        | None
          when mode = Rendered && list_item line <> None
               (* a spaced thematic break ("- - -" / "* * *") is a
                  rule, not a list item swallowing the next line;
                  list_block_content already guards this, the
                  continuation branch must too *)
               && not (is_hr line)
               && (match rest with
                   | next :: next_rest ->
                       trim next <> "" && list_item next = None
                       && heading_level next = None && not (is_hr next)
                       && fence_open next = None
                       && quote_strip next = None
                       && (leading_spaces next
                           >= (match list_item_full line with
                               | Some (_, _, _, content_indent, _) ->
                                   content_indent
                               | None -> 2)
                          || is_para_line_ctx next next_rest)
                   | [] -> false) ->
            (* list item continuation: indented or lazy lines join
               the item paragraph and wrap under the marker *)
            let indent, kind, item, content_indent =
              match list_item_full line with
              | Some (indent, kind, item, content_indent, _) ->
                  (indent, kind, item, content_indent)
              | None -> (0, `Bullet '-', line, 2)
            in
            let rec collect parts = function
              | next :: tl
                when trim next <> "" && list_item next = None
                     && heading_level next = None && not (is_hr next)
                     && fence_open next = None
                     && quote_strip next = None
                     && setext_level next = None
                     && (leading_spaces next >= content_indent
                        || is_para_line_ctx next tl) ->
                  collect
                    ((trim next, hard_break next,
                      trailing_backslash_odd next)
                     :: parts)
                    tl
              | remaining -> (List.rev parts, remaining)
            in
            let parts, remaining =
              collect
                [ (item, hard_break line, trailing_backslash_odd line) ]
                rest
            in
            (* soft breaks join with a space, hard breaks with
               the '\n' sentinel render_list_item splits on, so
               an emphasis/code/link span crossing the break
               still parses as one span *)
            let joined =
              let buf = Buffer.create 64 in
              let last = List.length parts - 1 in
              let raw_joined =
                String.concat "\n"
                  (map_tail (fun (text, _, _) -> trim text) parts)
              in
              let offset = ref 0 in
              List.iteri
                (fun i (text, hard, backslash) ->
                  let text = trim text in
                  let len = String.length text in
                  let text =
                    if
                      hard && backslash && i < last
                      && not
                           (in_code_span_at raw_joined
                              (!offset + len - 1))
                    then
                      trim (String.sub text 0 (len - 1))
                    else text
                  in
                  offset := !offset + len + 1;
                  if text <> "" then begin
                    if Buffer.length buf > 0 then
                      Buffer.add_char buf
                        (match List.nth parts (i - 1) with
                         | _, prev_hard, _ when prev_hard -> '\n'
                         | _ -> '\001');
                    Buffer.add_string buf text
                  end)
                parts;
              Buffer.contents buf
            in
            go None false None
              (List.rev_append (render_list_item indent kind joined) acc)
              remaining
        | None
          when mode = Rendered && is_para_line_ctx line rest
               && not (prev_blank && starts_with "    " line)
               && not (is_table_start line rest)
               &&
               (match rest with
                | next :: next_rest ->
                    is_para_continuation_ctx next next_rest
                    && not (is_table_start next next_rest)
                | [] -> false) ->
            let rec collect acc = function
              | next :: next_rest
                when is_para_continuation_ctx next next_rest
                     && not (is_table_start next next_rest) ->
                  collect (next :: acc) next_rest
              | remaining -> (List.rev acc, remaining)
            in
            let para_lines, remaining = collect [ line ] rest in
            let rendered, para_text =
              render_paragraph
                ~para_at_eof:(at_eof && remaining = [])
                para_lines
            in
            go None false
              (Some (para_text, List.length rendered, 0))
              (List.rev_append rendered acc) remaining
        | None -> (
            (* GFM table: header row + delimiter row, each at
               most 3 spaces indented (see is_table_start) *)
            let table =
              if leading_spaces line <= 3 && contains line "|" then
                match rest with
                | delim :: _ when leading_spaces delim <= 3 -> (
                    match table_delimiter delim with
                    | Some aligns
                      when List.length (split_table_row line)
                           = List.length aligns ->
                        Some aligns
                    | _ -> None)
                | _ -> None
              else None
            in
            match table with
            | Some aligns ->
                let rec collect rows = function
                  | row :: tl
                    when trim row <> "" && fence_open row = None
                         && heading_level row = None && not (is_hr row)
                         && list_item row = None
                         && quote_strip row = None
                         && html_block_start row = None ->
                      collect (split_table_row row :: rows) tl
                  | remaining -> (List.rev rows, remaining)
                in
                let rows, remaining =
                  match rest with
                  | _delim :: tl -> collect [] tl
                  | [] -> ([], [])
                in
                let rendered =
                  render_table ?file_link ~file_link_targets ~refs
                    ~color ~theme ~mode ~base_fg ~width
                    (split_table_row line) aligns rows
                in
                go None false None (List.rev_append rendered acc) remaining
            | None -> (
                match (setext_level line, last_para) with
                | Some level, Some (para_source, para_count, refs_after)
                  when mode = Rendered && not prev_blank ->
                    (* replace the paragraph rendering with a heading *)
                    go None false None
                      (setext_replace level para_source para_count
                         refs_after acc)
                      rest
                | Some _, Some _ when mode = Source && not prev_blank ->
                    (* conceal=false keeps the underline verbatim:
                       a "---" setext underline is not a thematic
                       break and a lone "-" is not a list item, just
                       as "===" already showed as typed *)
                    go None false None
                      (List.rev_append (verbatim_wrap_lines line) acc)
                      rest
                | _ ->
                    go_line prev_blank acc line rest)))
  and go_line prev_blank acc line rest =
    let cache_key =
      key_prefix
      ^ (if prev_blank then "b|" else "0|")
      ^ (if at_eof && rest = [] then "e|" else "m|")
      ^ session_label_key line ^ file_link_key line ^ refs_key_for line
      ^ "|" ^ line
    in
    match cache_find markdown_line_cache cache_key with
    | Some entry when entry.ml_theme == theme ->
        (* cached entry's fence flag: a fence opener line renders
           to [] / source line and flips state; reconstruct it *)
        let fence = fence_open line in
        let blank = trim line = "" in
        let para =
          if
            fence = None && not blank && heading_level line = None
            && not (is_hr line) && list_item line = None
            && not (starts_with ">" (trim line))
          then Some (trim line, List.length entry.ml_lines, 0)
          else None
        in
        go fence blank para (List.rev_append entry.ml_lines acc) rest
    | _ ->
        let finish fence blank para rendered =
          if String.length line <= 1024 && fence = None then
            cache_put markdown_line_cache cache_key
              { ml_theme = theme; ml_lines = rendered; ml_fence = false };
          go fence blank para (List.rev_append rendered acc) rest
        in
        let t = trim line in
        match fence_open line with
        | Some f ->
            finish (Some f) false None
              (match mode with
               | Rendered -> []
               | Source -> verbatim_wrap_lines ~fg:md.code line)
        | None ->
            if t = "" then finish None true None [ "" ]
            else
              match heading_level line with
              | Some (level, heading) ->
                  finish None false None
                    (heading_lines ~source_line:line ~refs level heading)
              | None ->
                  if is_hr line then
                    (* thematic break spans the full width in the
                       base text color (fixture U.4c) *)
                    finish None false None
                      [
                        styled ~color base_fg
                          (String.concat ""
                             (List.init width (fun _ -> "─")));
                      ]
                  else if starts_with ">" t then
                    let rec levels s =
                      if starts_with ">" s then
                        let inner =
                          trim (String.sub s 1 (String.length s - 1))
                        in
                        let depth, text = levels inner in
                        (depth + 1, text)
                      else (0, s)
                    in
                    let depth, inner = levels t in
                    let prefix =
                      String.concat ""
                        (List.init depth (fun _ -> "│ "))
                    in
                    let shown =
                      match mode with
                      | Rendered ->
                          inline_markdown ~italic_base:true ~refs
                            ?session_label ~session_link_targets
                            ?file_link ~file_link_targets ~color ~theme
                            ~mode ~base_fg:md.block_quote inner
                      | Source ->
                          inline_markdown ~italic_base:true ~refs
                            ?session_label ~session_link_targets
                            ?file_link ~file_link_targets ~color ~theme
                            ~mode ~base_fg:md.block_quote t
                    in
                    let avail = max 1 (width - Tui.text_width prefix) in
                    let wrapped = wrap_styled avail shown in
                    finish None false None
                      (map_tail
                         (fun l ->
                           styled ~color md.block_quote prefix ^ l)
                         wrapped)
                  else
                    match list_item line with
                    | Some (indent, kind, item) ->
                        finish None false None
                          (render_list_item indent kind item)
                    | None ->
                        if
                          prev_blank && starts_with "    " line
                          && t <> ""
                        then
                          (* indented code block *)
                          finish None false None
                            (code_wrap_lines
                               (String.sub line 4
                                  (String.length line - 4)))
                        else
                          let line =
                            (* hard break: the unescaped trailing
                               backslash of an odd run before a
                               newline is concealed, escaped pairs
                               stay literal, and so does a lone
                               backslash at the end of the text *)
                            let len = String.length line in
                            if
                              mode = Rendered
                              && trailing_backslash_odd line
                              && not (at_eof && rest = [])
                            then String.sub line 0 (len - 1)
                            else line
                          in
                          let rendered =
                            wrap_styled width
                              (inline_markdown ~italic_base:italic ~refs
                                 ?session_label ~session_link_targets
                                 ?file_link ~file_link_targets ~color ~theme
                                 ~mode ~base_fg line)
                          in
                          finish None false
                            (Some (t, List.length rendered, 0))
                            rendered
  in
  go None true None [] lines

(* --- diff (component/patch-diff.tsx, Edit view rules) --- *)

type diff_row =
  | Hunk of string
  | Added of int * string
  | Removed of int * string
  | Context of int * int * string
  | Meta of string

let parse_diff patch =
  let patch = normalize_line_endings patch in
  let old_no = ref 0 and new_no = ref 0 in
  (* remaining old/new rows in the current hunk: a bare empty
     line inside a hunk is a blank context line (opentui counts
     it, util/diff splitRows), while the empty tail after the
     final newline is not a row. The remaining counts also tell
     a "+++ b/file" header apart from an added line whose content
     starts with "++ " (and "--- " likewise): inside a hunk those
     are content rows, not headers. *)
  let old_left = ref 0 and new_left = ref 0 in
  String.split_on_char '\n' patch
  |> filter_map_tail (fun line ->
         match Tui_util.parse_hunk_header line with
         | Some (old_start, old_count, new_start, new_count) ->
             old_no := old_start;
             new_no := new_start;
             old_left := old_count;
             new_left := new_count;
             Some (Hunk line)
         | None ->
             let in_hunk = !old_left > 0 || !new_left > 0 in
             if
               (* file headers are not diff rows: DiffRenderable
                  renders hunks only *)
               (not in_hunk)
               && (starts_with "+++ " line || starts_with "--- " line
                  || starts_with "diff --git " line
                  || starts_with "index " line
                  || starts_with "new file" line
                  || starts_with "deleted file" line
                  || starts_with "old mode" line
                  || starts_with "new mode" line
                  || starts_with "similarity " line
                  || starts_with "rename " line || starts_with "copy " line
                  || starts_with "Binary files" line
                  || starts_with "\\ " line)
             then None
             else if starts_with "+" line then begin
               let row =
                 Added (!new_no, String.sub line 1 (String.length line - 1))
               in
               incr new_no;
               decr new_left;
               Some row
             end
             else if starts_with "-" line then begin
               let row =
                 Removed (!old_no, String.sub line 1 (String.length line - 1))
               in
               incr old_no;
               decr old_left;
               Some row
             end
             else if line = "" && not in_hunk then None
             else if starts_with "\\ " line then None
             else begin
               let text =
                 if starts_with " " line then
                   String.sub line 1 (String.length line - 1)
                 else line
               in
               let row = Context (!old_no, !new_no, text) in
               incr old_no;
               incr new_no;
               decr old_left;
               decr new_left;
               Some row
             end)

let diff_lines ?(color = true) ?(theme = Tui_theme.default) ?(view = Auto)
    ?(wrap = Wrap_word) ~width patch =
  let patch = normalize_line_endings patch in
  let d = theme.Tui_theme.diff in
  let view =
    match view with
    | Auto -> if width > 120 then Split else Unified
    | v -> v
  in
  let rows =
    (* patch-diff.tsx: only hunks after the first get a header
       row; DiffRenderable does not render @@ itself *)
    let seen_hunk = ref false in
    parse_diff patch
    |> List.filter (function
         | Hunk _ ->
             if !seen_hunk then true
             else begin
               seen_hunk := true;
               false
             end
         | _ -> true)
  in
  (* patch-diff.tsx gutter minDigits: widest line number any hunk
     header reaches (start + count - 1 on both sides, at least
     1), so every hunk/split side shares one gutter width even
     when the last rows of the widest hunk are on the other
     side. Body rows past a header's declared counts do not
     widen it: the gutter reads the headers only. *)
  let digits = Tui_util.diff_gutter_digits patch in
  let gutter no bg =
    let label =
      if no <= 0 then String.make digits ' '
      else Printf.sprintf "%*d" digits no
    in
    Tui_theme.style ~enabled:color ~fg:d.line_number_text ~bg
      (" " ^ label ^ " ")
  in
  (* wrapMode="word": break at spaces, hard-break over-long words,
     preserve leading indentation (wrap_rows ranges); "none" is
     the old single truncated row *)
  let segments avail text =
    if avail <= 0 then [ "" ]
    else
      match wrap with
      | Wrap_none -> [ Tui.truncate avail text ]
      | Wrap_word ->
          Tui_util.wrap_rows avail text
          |> map_tail (fun (start, stop) ->
                 let seg = String.sub text start (stop - start) in
                 (* break space stays at row end in wrap_rows; the
                    rendered row is padded anyway *)
                 let len = ref (String.length seg) in
                 while !len > 0 && seg.[!len - 1] = ' ' do
                   decr len
                 done;
                 if !len = String.length seg then seg
                 else String.sub seg 0 !len)
  in
  (* one logical row -> visual rows; wrapped continuations keep
     the row background with a blank gutter and blank sign *)
  let unified_rows row =
    let body no text fg bg sign sign_fg line_bg =
      let avail = max 0 (width - digits - 3) in
      segments avail text
      |> List.mapi (fun i visible ->
             let first = i = 0 in
             gutter (if first then no else 0) line_bg
             ^ Tui_theme.style ~enabled:color ~fg:sign_fg ~bg
                 (if first then sign else " ")
             ^ pad_to avail visible
                 (Tui_theme.style ~enabled:color ~fg ~bg visible))
    in
    match row with
    | Hunk header ->
        (* patch-diff: hunk header row on lineNumberBg, " " prefix;
           the first hunk header is part of the diff body. *)
        let visible = Tui.truncate width (" " ^ header) in
        [
          pad_to width visible
            (Tui_theme.style ~enabled:color ~fg:d.text_hunk_header
               ~bg:d.background_context visible);
        ]
    | Meta line -> [ styled ~color d.text_context (Tui.truncate width line) ]
    | Added (no, text) ->
        body no text d.text_added d.background_added "+"
          d.highlight_added d.line_number_background_added
    | Removed (no, text) ->
        body no text d.text_removed d.background_removed "-"
          d.highlight_removed d.line_number_background_removed
    | Context (_, no, text) ->
        body no text d.text_context d.background_context " "
          d.text_context d.background_context
  in
  match view with
  | Unified | Auto -> concat_map_tail unified_rows rows
  | Split ->
      (* Pair consecutive removed/added runs side by side. Each
         cell wraps independently; the pair is as tall as the
         taller cell, the shorter side blank below. *)
      let half = max 10 (width / 2) in
      let cell_rows sign text fg bg sign_fg no line_bg =
        let avail = max 0 (half - digits - 3) in
        segments avail text
        |> List.mapi (fun i visible ->
               let first = i = 0 in
               let shown_sign = if first then sign else " " in
               (* gutter (digits+2) + sign + avail = half exactly;
                  an outer pad_to half double-padded short cells *)
               gutter (if first then no else 0) line_bg
               ^ Tui_theme.style ~enabled:color ~fg:sign_fg ~bg
                   shown_sign
               ^ pad_to avail visible
                   (Tui_theme.style ~enabled:color ~fg ~bg visible))
      in
      let empty_cell =
        pad_to half (String.make half ' ')
          (Tui_theme.style ~enabled:color ~bg:d.background_context
             (String.make half ' '))
      in
      let join_cells left right =
        let count = max (List.length left) (List.length right) in
        List.init count (fun i ->
            Option.value (List.nth_opt left i) ~default:empty_cell
            ^ Option.value (List.nth_opt right i) ~default:empty_cell)
      in
      let context_cell no text =
        cell_rows " " text d.text_context d.background_context
          d.text_context no d.background_context
      in
      let rec go acc = function
        | [] -> List.rev acc
        | (Removed _ | Added _) :: _ as rows ->
            let rec take removed added = function
              | Removed (no, text) :: rest ->
                  take ((no, text) :: removed) added rest
              | Added (no, text) :: rest ->
                  take removed ((no, text) :: added) rest
              | rest -> (List.rev removed, List.rev added, rest)
            in
            let removed, added, rest = take [] [] rows in
            let count = max (List.length removed) (List.length added) in
            let paired =
              List.init count (fun i ->
                  let left =
                    match List.nth_opt removed i with
                    | Some (no, text) ->
                        cell_rows "-" text d.text_removed
                          d.background_removed d.highlight_removed no
                          d.line_number_background_removed
                    | None -> [ empty_cell ]
                  in
                  let right =
                    match List.nth_opt added i with
                    | Some (no, text) ->
                        cell_rows "+" text d.text_added d.background_added
                          d.highlight_added no
                          d.line_number_background_added
                    | None -> [ empty_cell ]
                  in
                  join_cells left right)
              |> concat_tail
            in
            go (List.rev_append paired acc) rest
        | Context (old_no, new_no, text) :: rest ->
            (* context appears in both columns, each with its
               own line number *)
            go
              (List.rev_append
                 (join_cells (context_cell old_no text)
                    (context_cell new_no text))
                 acc)
              rest
        | row :: rest -> go (List.rev_append (unified_rows row) acc) rest
      in
      go [] rows

(* --- message parts --- *)

let indent3 lines = map_tail (fun l -> "   " ^ l) lines

(* routes/session find (find.ts + find-view.tsx + render-context
   find): the app layer owns the query/selection; rendering only
   needs the query to paint, the current match (message, part,
   occurrence) to paint stronger, the message Find currently
   holds open ([fv_found]: groupExpanded returns true for a
   compaction with the current match, until the reader toggles
   it), and per-message match totals for the folded-compaction
   badge. *)
type find_view = {
  fv_query : string;
  fv_current : (string * string * int) option;
  fv_found : string option;
  fv_counts : (string * int) list;
}

let no_find =
  { fv_query = ""; fv_current = None; fv_found = None; fv_counts = [] }

(* find-view.tsx paintMatch/paintCurrent over already-rendered
   lines: occurrences in the line's joined plain text get the
   find background (the current one also its foreground), then
   the segment's active SGR codes are restored. Occurrence
   counting follows the rendered text -- the same shown count
   find_shown_count reports to Tui_find. *)
let paint_find_lines ~color ~theme ~find ~message_id ~part_id lines =
  match Tui_find.pattern find.fv_query with
  | None -> lines
  | Some _ as needle ->
      if not color then lines
      else
        let current_occurrence =
          match find.fv_current with
          | Some (mid, pid, occurrence)
            when mid = message_id && pid = part_id ->
              Some occurrence
          | _ -> None
        in
        let occurrence = ref 0 in
        (* find-view.tsx paintChunks: ranges are found in the
           line's joined plain text, so a match markdown styling
           split across segments (the **nee**dle case) paints as
           one occurrence -- the same occurrence the shown count
           reports. Pieces keep their segment style around the
           find background. *)
        let paint_line line =
          let n = String.length line in
          (* tokens: SGR/other escape codes and plain text runs,
             in order; [active] is the SGR stack at each run *)
          let tokens = ref [] in
          let active = ref [] in
          let rec lex i =
            if i < n then
              if line.[i] = '\027' && i + 1 < n && line.[i + 1] = '[' then
                let rec scan j =
                  if j >= n then n
                  else if line.[j] >= '@' && line.[j] <= '~' then j + 1
                  else scan (j + 1)
                in
                let stop = scan (i + 2) in
                let code = String.sub line i (stop - i) in
                tokens := `Code code :: !tokens;
                if code = "\027[0m" || code = "\027[m" then active := []
                else if stop > i + 2 && line.[stop - 1] = 'm' then
                  active := !active @ [ code ];
                lex stop
              else
                let rec scan j =
                  if j >= n || line.[j] = '\027' then j else scan (j + 1)
                in
                let stop = scan i in
                tokens :=
                  `Text (!active, String.sub line i (stop - i)) :: !tokens;
                lex stop
          in
          lex 0;
          let tokens = List.rev !tokens in
          let plain =
            String.concat ""
              (List.filter_map
                 (function `Text (_, text) -> Some text | `Code _ -> None)
                 tokens)
          in
          match Tui_find.ranges plain needle with
          | [] -> line
          | ranges ->
              let buf = Buffer.create (n + 64) in
              let offset = ref 0 in
              let range_index = ref 0 in
              List.iter
                (function
                  | `Code code -> Buffer.add_string buf code
                  | `Text (active, text) ->
                      let start = !offset in
                      let stop = start + String.length text in
                      offset := stop;
                      (* split this run at every range boundary
                         inside it; pieces inside a range paint *)
                      let cuts =
                        ranges
                        |> List.concat_map (fun (a, b) -> [ a; b ])
                        |> List.filter (fun cut -> cut > start && cut < stop)
                        |> List.sort_uniq compare
                      in
                      let points = start :: cuts @ [ stop ] in
                      let rec pieces = function
                        | a :: (b :: _ as rest) ->
                            if b > a then begin
                              let piece =
                                String.sub text (a - start) (b - a)
                              in
                              let inside =
                                List.find_opt
                                  (fun (x, y) -> a >= x && b <= y)
                                  ranges
                              in
                              match inside with
                              | None -> Buffer.add_string buf piece
                              | Some (x, _) ->
                                  (* occurrence advances once per
                                     range, at its first piece *)
                                  if a = x then begin
                                    incr occurrence;
                                    range_index := !occurrence - 1
                                  end;
                                  Buffer.add_string buf
                                    (if
                                       current_occurrence
                                       = Some !range_index
                                     then
                                       Tui_theme.style ~enabled:true
                                         ~fg:
                                           theme.Tui_theme
                                             .find_text_current
                                         ~bg:
                                           theme.Tui_theme
                                             .find_background_current piece
                                     else
                                       Tui_theme.style ~enabled:true
                                         ~bg:
                                           theme.Tui_theme
                                             .find_background_match piece);
                                  (* restore the segment style the
                                     reset cleared *)
                                  Buffer.add_string buf
                                    (String.concat "" active)
                            end;
                            pieces rest
                        | _ -> ()
                      in
                      pieces points)
                tokens;
              Buffer.contents buf
        in
        map_tail paint_line lines

(* Harness <background-result ...> XML is model-facing input
   (session/background-result.ts); the synthetic notice itself
   renders only its heading (SessionNoticeMessageV2). When the
   model reproduces the XML in its own text despite the system
   prompt forbidding it, the bare tag lines must not show in
   the waterfall (user screenshot 2027-01-02): strip opening
   tags carrying attributes and closing tags at render, keep
   the body so its markdown renders. A bare mention without
   attributes (prose/code) stays. Render-only: history and
   prompt shape untouched. *)
let strip_background_result_tags text =
  let n = String.length text in
  let open_prefix = "<background-result " in
  let close_tag = "</background-result>" in
  let buf = Buffer.create n in
  let rec go i =
    if i >= n then ()
    else if
      i + String.length open_prefix <= n
      && String.sub text i (String.length open_prefix) = open_prefix
    then (
      match String.index_from_opt text i '>' with
      | Some j -> go (j + 1)
      | None -> Buffer.add_substring buf text i (n - i))
    else if
      i + String.length close_tag <= n
      && String.sub text i (String.length close_tag) = close_tag
    then go (i + String.length close_tag)
    else (
      Buffer.add_char buf text.[i];
      go (i + 1))
  in
  go 0;
  Buffer.contents buf

let text_part_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(mode = Rendered) ?find ?message_id ?part_id ?session_label
    ?(session_link_targets = false) ?file_link
    ?(file_link_targets = false) ~width text =
  let text =
    js_trim
      (match mode with
       | Rendered -> strip_background_result_tags text
       | Source -> text)
  in
  if text = "" then []
  else
    let lines =
      markdown_lines ~color ~theme ~mode ?session_label
        ~session_link_targets ?file_link ~file_link_targets
        ~width:(max 1 (width - 3)) text
    in
    let lines =
      match (find, message_id, part_id) with
      | Some find, Some message_id, Some part_id ->
          paint_find_lines ~color ~theme ~find ~message_id ~part_id lines
      | _ -> lines
    in
    indent3 lines

(* find-view.tsx shown count: how many matches the rendered
   markdown shows. Rendered at a width past the text length so
   wrapping never splits a match the chunk text holds whole
   (decorations -- table borders, quote bars -- can widen a
   line past its source, hence the factor); concealed markup
   (fence info, markers) is absent from the render and does
   not count, joined text does, and decorations the reader
   sees -- list bullets, the visible link target in
   "label (url)" -- are shown text and count, in the same
   occurrence order paint_find_lines paints them. Source mode
   shows the source verbatim: no shown count, Tui_find counts
   the source. *)
let find_shown_count ?(theme = Tui_theme.default) ?(mode = Rendered)
    ?session_label text needle =
  match mode with
  | Source -> None
  | Rendered ->
      let text = js_trim text in
      if text = "" then Some 0
      else
        let lines =
          markdown_lines ~color:false ~theme ~mode ?session_label
            ~width:((2 * String.length text) + 64) text
        in
        Some (Tui_find.count_in (String.concat "\n" lines) needle)

(* message-parts.tsx reasoningContent *)
(* Identity cache: the live reasoning text is one string per
   frame (Turn slot cache), and this runs several times per
   frame (group header, part lines, emptiness checks) over
   the whole accumulated xhigh text. Same physical string,
   same answer, O(1). *)
let reasoning_content_cache : (string * string) option ref = ref None

let reasoning_content text =
  match !reasoning_content_cache with
  | Some (cached, result) when cached == text -> result
  | _ ->
      (* message-parts.tsx: only the first [REDACTED] is stripped *)
      let pattern = "[REDACTED]" in
      let plen = String.length pattern and tlen = String.length text in
      let rec find i =
        if i + plen > tlen then None
        else if text.[i] = '[' then
          let rec matches j =
            j = plen || (text.[i + j] = pattern.[j] && matches (j + 1))
          in
          if matches 1 then Some i else find (i + 1)
        else find (i + 1)
      in
      let result =
        js_trim
          (match find 0 with
           | None -> text
           | Some i ->
               String.sub text 0 i
               ^ String.sub text (i + plen) (tlen - i - plen))
      in
      reasoning_content_cache := Some (text, result);
      result

(* messages/reasoning.rs summary(): a leading **title** closed by
   a blank line (any \n/\r\n mix); the title may not itself hold
   a '*' or newline -- the first such byte must start the closing
   **. Returns (title, body-after-the-blank-line). *)
let reasoning_summary text =
  let content = js_trim text in
  if not (starts_with "**" content) then (None, content)
  else
    let rest = String.sub content 2 (String.length content - 2) in
    let rec find i =
      if i >= String.length rest then None
      else if rest.[i] = '*' || rest.[i] = '\n' then Some i
      else find (i + 1)
    in
    match find 0 with
    | Some end_ when end_ > 0
                     && starts_with "**"
                          (String.sub rest end_
                             (String.length rest - end_)) ->
        let after =
          String.sub rest (end_ + 2) (String.length rest - end_ - 2)
        in
        let closed_prefix =
          List.find_opt
            (fun prefix -> starts_with prefix after)
            [ "\n\n"; "\r\n\r\n"; "\n\r\n"; "\r\n\n" ]
        in
        if after = "" || closed_prefix <> None then
          let body =
            match closed_prefix with
            | Some prefix ->
                String.sub after (String.length prefix)
                  (String.length after - String.length prefix)
            | None -> after
          in
          (* body is JS trimEnd only: leading indentation is
             markdown, trailing NBSP/VT/unicode spaces go too *)
          (* a whitespace-only title trims to "" in the original,
             which every header check treats as no title; the
             body still drops the title block *)
          ( (match js_trim (String.sub rest 0 end_) with
             | "" -> None
             | title -> Some title),
            js_trim_end body )
        else (None, content)
    | _ -> (None, content)

let reasoning_part_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(thinking = Show) ?(expanded = false) ?(markdown = Rendered)
    ?(animations = not (Gc_policy.minimal_ui ())) ?(frame = 0) ?message_completed ?message_created
    ~width (part : Message.assistant_content) =
  match part with
  | Message.Reasoning { text; time_created; time_completed; _ } ->
      let content =
        reasoning_content
          (match markdown with
           | Rendered -> strip_background_result_tags text
           | Source -> text)
      in
      if content = "" then []
      else
        let done_ = time_completed <> None || message_completed <> None in
        (* done always carries a duration: end falls back to the
           message completion, start to the message creation *)
        let duration =
          if not done_ then None
          else
            let end_ =
              match time_completed with
              | Some e -> e
              | None -> Option.value message_completed ~default:0L
            in
            let start =
              match time_created with
              | Some s -> s
              | None -> Option.value message_created ~default:0L
            in
            Some (max 0 (Int64.to_int (Int64.sub end_ start)))
        in
        let title, _body = reasoning_summary content in
        let minimal = thinking = Hide in
        let open_ = (not minimal) || expanded in
        let warning = theme.Tui_theme.text_feedback_warning.base in
        (* warning at 0.6 alpha over the background *)
        let dim =
          Tui_theme.tint theme.Tui_theme.background_base warning 0.6
        in
        (* message-parts.tsx ReasoningHeader fg: open (shown or
           expanded) is warning at 0.6 alpha, collapsed hide-mode
           is full warning, streaming included *)
        let header_fg = if open_ then dim else warning in
        let header =
          if not done_ then
            spinner_line ~color ~theme ~animations ~frame ~fg:header_fg
              (match (minimal && not expanded, title) with
               | true, Some t -> "Thinking: " ^ t
               | _ -> (I18n.tr "Thinking"))
          else
            let toggle = if minimal then if open_ then "- " else "+ " else "" in
            let shown_title = if minimal && not expanded then title else None in
            let suffix =
              match (shown_title, duration) with
              | None, None -> ""
              | Some t, None -> ": " ^ t
              | None, Some d -> ": " ^ duration_ms d
              | Some t, Some d -> ": " ^ t ^ " · " ^ duration_ms d
            in
            styled ~color header_fg (toggle ^ "Thought" ^ suffix)
        in
        let border_fg =
          Tui_theme.decrease theme theme.Tui_theme.background_base 1
        in
        let header_line =
          if open_ then
            "   " ^ styled ~color border_fg "┃" ^ " " ^ header
          else "   " ^ header
        in
        if not open_ then [ header_line ]
        else
          let body_pad = if minimal then 3 else 1 in
          let body_width = max 1 (width - 3 - 1 - body_pad) in
          let body =
            markdown_lines ~color ~theme ~mode:markdown
              ~fg:theme.Tui_theme.text_muted ~width:body_width content
            |> map_tail (fun l ->
                   "   " ^ styled ~color border_fg "┃"
                   ^ String.make body_pad ' '
                   ^ thinking_recolor ~color ~theme l)
          in
          header_line :: "" :: body
  | _ -> []

(* routes/session/group-view.tsx reasoning group (thinkingMode hide,
   the config default): consecutive reasoning parts collapse to one
   InlineToolRow "+ Thought[: latest title][ · N steps][ · duration]";
   while streaming a spinner "Thinking[: title]". Click expands
   (expanded_reasoning). Empty-content parts are dropped, as
   reasoningContent-gated thoughts are. *)
let reasoning_group_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(animations = not (Gc_policy.minimal_ui ())) ?(frame = 0) ?message_completed ?message_created
    ?(expanded = false) ?(hovered = false) ~width parts =
  ignore width;
  let thoughts =
    filter_map_tail
      (function
        | Message.Reasoning { text; time_created; time_completed; _ } ->
            let content = reasoning_content text in
            if content = "" then None
            else Some (content, time_created, time_completed)
        | _ -> None)
      parts
  in
  match thoughts with
  | [] -> []
  | _ ->
      let completed =
        message_completed <> None
        || List.for_all (fun (_, _, tc) -> tc <> None) thoughts
      in
      let latest_title =
        List.fold_left
          (fun acc (content, _, tc) ->
            match fst (reasoning_summary content) with
            | Some _ as title -> title
            | None ->
                if tc <> None || message_completed <> None then None
                else acc)
          None thoughts
      in
      let duration =
        List.fold_left
          (fun total (_, created, completed_at) ->
            match (created, completed_at) with
            | Some s, Some e ->
                total + max 0 (Int64.to_int (Int64.sub e s))
            | _ -> total)
          0 thoughts
      in
      ignore message_created;
      let warning = theme.Tui_theme.text_feedback_warning.base in
      if not completed then
        [
          "   "
          ^ spinner_line ~color ~theme ~animations ~frame
              ~fg:theme.Tui_theme.text_base
              (match latest_title with
               | Some title -> "Thinking: " ^ title
               | None -> (I18n.tr "Thinking"));
        ]
      else
        (* group-view.tsx: expanded drops the title and takes the
           full warning color; collapsed completed is warning 0.6,
           full warning while hovered (hover || expanded) *)
        let fg =
          if expanded || hovered then warning
          else Tui_theme.tint theme.Tui_theme.background_base warning 0.6
        in
        let label =
          "Thought"
          ^ (match latest_title with
             | Some title when not expanded -> ": " ^ title
             | _ -> "")
          ^ (if List.length thoughts > 1 then
               Printf.sprintf " · %d steps" (List.length thoughts)
             else "")
          ^ (if duration > 0 then " · " ^ duration_ms duration else "")
        in
        (* group-view.tsx icon: expanded ? "-" : "+" *)
        [
          "   "
          ^ styled ~color fg ((if expanded then "- " else "+ ") ^ label);
        ]

(* --- tool parts --- *)

let json_string fields key =
  match List.assoc_opt key fields with
  | Some (Message.String s) -> Some s
  | _ -> None

(* util/tool-display.ts finiteNumber *)
let json_number fields key =
  match List.assoc_opt key fields with
  | Some (Message.Int i) -> Some (float_of_int i)
  | Some (Message.Float f) when Float.is_finite f -> Some f
  | _ -> None

(* util/tool-display.ts webSearchProviderName/Label *)
let web_search_provider_name = function
  | None | Some "" -> ""
  | Some "opencode" -> "OpenCode"
  | Some provider ->
      (* JS provider[0].toUpperCase(): Unicode uppercase of the
         first character (\u{00fc}ber -> \u{00dc}ber, \u{00df} -> SS),
         not ASCII-only on the first byte *)
      let cp, len = decode_cp provider 0 in
      (* JS provider[0] is one UTF-16 unit, so an astral first
         character stays as typed; BMP letters uppercase by the
         Unicode default mapping (Latin Extended, Greek,
         Cyrillic, Armenian, Georgian, Cherokee, fullwidth,
         ligatures) *)
      let upper =
        if cp >= 0x61 && cp <= 0x7a then [ cp - 0x20 ]
        else if (cp >= 0xe0 && cp <= 0xf6) || (cp >= 0xf8 && cp <= 0xfe)
        then [ cp - 0x20 ]
        else if cp = 0xdf then [ 0x53; 0x53 ]
        else if cp = 0xff then [ 0x178 ]
        else if cp = 0xb5 then [ 0x39c ]
        else if cp = 0x131 then [ 0x49 ]
        else if cp = 0x17f then [ 0x53 ]
        else if cp >= 0x101 && cp <= 0x12f && cp mod 2 = 1 then [ cp - 1 ]
        else if cp >= 0x133 && cp <= 0x137 && cp mod 2 = 1 then [ cp - 1 ]
        else if cp >= 0x13a && cp <= 0x148 && cp mod 2 = 0 then [ cp - 1 ]
        else if cp >= 0x14b && cp <= 0x177 && cp mod 2 = 1 then [ cp - 1 ]
        else if cp >= 0x17a && cp <= 0x17e && cp mod 2 = 0 then [ cp - 1 ]
        else if cp >= 0x3b1 && cp <= 0x3c1 then [ cp - 0x20 ]
        else if cp = 0x3c2 then [ 0x3a3 ]
        else if cp >= 0x3c3 && cp <= 0x3cb then [ cp - 0x20 ]
        else if cp >= 0x430 && cp <= 0x44f then [ cp - 0x20 ]
        else if cp >= 0x450 && cp <= 0x45f then [ cp - 0x50 ]
        else if cp >= 0x561 && cp <= 0x586 then [ cp - 0x30 ]
        else if cp >= 0x10d0 && cp <= 0x10f0 then
          [ 0x1c90 + (cp - 0x10d0) ]
        else if cp >= 0xab70 && cp <= 0xabbf then
          [ 0x13a0 + (cp - 0xab70) ]
        else if cp >= 0xff41 && cp <= 0xff5a then [ cp - 0x20 ]
        else if cp = 0xfb00 then [ 0x46; 0x46 ]
        else if cp = 0xfb01 then [ 0x46; 0x49 ]
        else if cp = 0xfb02 then [ 0x46; 0x4c ]
        else if cp = 0xfb03 then [ 0x46; 0x46; 0x49 ]
        else if cp = 0xfb04 then [ 0x46; 0x46; 0x4c ]
        else if cp = 0xfb05 || cp = 0xfb06 then [ 0x53; 0x54 ]
        (* digraphs, incl. their titlecase forms *)
        else if cp = 0x1c5 || cp = 0x1c6 then [ 0x1c4 ]
        else if cp = 0x1c8 || cp = 0x1c9 then [ 0x1c7 ]
        else if cp = 0x1cb || cp = 0x1cc then [ 0x1ca ]
        else if cp = 0x1f2 || cp = 0x1f3 then [ 0x1f1 ]
        (* Greek tonos and symbol letters *)
        else if cp = 0x3ac then [ 0x386 ]
        else if cp = 0x3ad then [ 0x388 ]
        else if cp = 0x3ae then [ 0x389 ]
        else if cp = 0x3af then [ 0x38a ]
        else if cp = 0x3cc then [ 0x38c ]
        else if cp = 0x3cd then [ 0x38e ]
        else if cp = 0x3ce then [ 0x38f ]
        else if cp = 0x390 then [ 0x399; 0x308; 0x301 ]
        else if cp = 0x3b0 then [ 0x3a5; 0x308; 0x301 ]
        else if cp = 0x3d0 then [ 0x392 ]
        else if cp = 0x3d1 then [ 0x398 ]
        else if cp = 0x3d5 then [ 0x3a6 ]
        else if cp = 0x3d6 then [ 0x3a0 ]
        else if cp = 0x3f0 then [ 0x39a ]
        else if cp = 0x3f1 then [ 0x3a1 ]
        else if cp = 0x3f5 then [ 0x395 ]
        else if cp = 0x3f8 then [ 0x3f7 ]
        else if cp = 0x3fb then [ 0x3fa ]
        else if cp = 0x345 || cp = 0x1fbe then [ 0x399 ]
        (* Greek ypogegrammeni: the iota subscript becomes a
           full capital iota after the capital vowel *)
        else if cp >= 0x1f80 && cp <= 0x1f87 then [ cp - 0x78; 0x399 ]
        else if cp >= 0x1f88 && cp <= 0x1f8f then [ cp - 0x80; 0x399 ]
        else if cp >= 0x1f90 && cp <= 0x1f97 then [ cp - 0x68; 0x399 ]
        else if cp >= 0x1f98 && cp <= 0x1f9f then [ cp - 0x70; 0x399 ]
        else if cp >= 0x1fa0 && cp <= 0x1fa7 then [ cp - 0x38; 0x399 ]
        else if cp >= 0x1fa8 && cp <= 0x1faf then [ cp - 0x40; 0x399 ]
        else if cp = 0x1fb2 then [ 0x1fba; 0x399 ]
        else if cp = 0x1fb3 then [ 0x391; 0x399 ]
        else if cp = 0x1fc2 then [ 0x1fca; 0x399 ]
        else if cp = 0x1fc3 then [ 0x397; 0x399 ]
        else if cp = 0x1ff2 then [ 0x1ffa; 0x399 ]
        else if cp = 0x1ff3 then [ 0x3a9; 0x399 ]
        else if cp = 0x1fd2 then [ 0x399; 0x308; 0x300 ]
        else if cp = 0x1fd3 then [ 0x399; 0x308; 0x301 ]
        else if cp = 0x1fd6 then [ 0x399; 0x342 ]
        else if cp = 0x1fd7 then [ 0x399; 0x308; 0x342 ]
        else if cp = 0x1fe2 then [ 0x3a5; 0x308; 0x300 ]
        else if cp = 0x1fe3 then [ 0x3a5; 0x308; 0x301 ]
        else if cp = 0x1fe6 then [ 0x3a5; 0x342 ]
        else if cp = 0x1fe7 then [ 0x3a5; 0x308; 0x342 ]
        (* Latin Extended Additional pairs *)
        else if cp >= 0x1e01 && cp <= 0x1e95 && cp mod 2 = 1 then
          [ cp - 1 ]
        else if cp >= 0x1ea1 && cp <= 0x1ef9 && cp mod 2 = 1 then
          [ cp - 1 ]
        else if cp = 0x1e9b then [ 0x1e60 ]
        else if cp = 0x2c65 then [ 0x23a ]
        (* Armenian ligatures *)
        else if cp = 0x587 then [ 0x535; 0x552 ]
        else if cp = 0xfb13 then [ 0x544; 0x546 ]
        else if cp = 0xfb14 then [ 0x544; 0x535 ]
        else if cp = 0xfb15 then [ 0x544; 0x53b ]
        else if cp = 0xfb16 then [ 0x54e; 0x546 ]
        else if cp = 0xfb17 then [ 0x544; 0x53d ]
        (* Cherokee small ye..yi, Glagolitic, Coptic pairs *)
        else if cp >= 0x13f8 && cp <= 0x13fd then [ cp - 8 ]
        else if cp >= 0x2c30 && cp <= 0x2c5e then [ cp - 0x30 ]
        else if cp >= 0x2c81 && cp <= 0x2ce3 && cp mod 2 = 1 then
          [ cp - 1 ]
        else if cp = 0x2cec then [ 0x2ceb ]
        else if cp = 0x2cee then [ 0x2ced ]
        (* Georgian supplement small letters *)
        else if cp >= 0x2d00 && cp <= 0x2d25 then
          [ 0x10a0 + (cp - 0x2d00) ]
        else if cp = 0x2d27 then [ 0x10c7 ]
        else if cp = 0x2d2d then [ 0x10cd ]
        (* Cyrillic Extended-B pairs (the combining marks at
           a66f-a67f and a69d/a69f have no uppercase) *)
        else if
          cp >= 0xa641 && cp <= 0xa69b && cp mod 2 = 1
          && not
               (List.mem cp
                  [
                    0xa66f; 0xa671; 0xa673; 0xa675; 0xa677; 0xa679;
                    0xa67b; 0xa67d; 0xa67f;
                  ])
        then [ cp - 1 ]
        else if cp = 0x1c80 then [ 0x412 ]
        else if cp = 0x1c81 then [ 0x414 ]
        else if cp = 0x1c82 then [ 0x41e ]
        else if cp = 0x1c83 then [ 0x421 ]
        else if cp = 0x1c84 || cp = 0x1c85 then [ 0x422 ]
        else if cp = 0x1c86 then [ 0x42a ]
        else if cp = 0x1c87 then [ 0x462 ]
        else if cp = 0x1c88 then [ 0xa64a ]
        (* full mappings with no single-code-point uppercase and
           no lowercase counterpart to invert: Latin Extended
           Additional line-below/diaeresis/ring letters, Greek
           psili and perispomeni/ypogegrammeni vowels *)
        else if cp = 0x1e96 then [ 0x48; 0x331 ]
        else if cp = 0x1e97 then [ 0x54; 0x308 ]
        else if cp = 0x1e98 then [ 0x57; 0x30a ]
        else if cp = 0x1e99 then [ 0x59; 0x30a ]
        else if cp = 0x1e9a then [ 0x41; 0x2be ]
        else if cp = 0x1f50 then [ 0x3a5; 0x313 ]
        else if cp = 0x1f52 then [ 0x3a5; 0x313; 0x300 ]
        else if cp = 0x1f54 then [ 0x3a5; 0x313; 0x301 ]
        else if cp = 0x1f56 then [ 0x3a5; 0x313; 0x342 ]
        else if cp = 0x1fb4 then [ 0x386; 0x399 ]
        else if cp = 0x1fb6 then [ 0x391; 0x342 ]
        else if cp = 0x1fb7 then [ 0x391; 0x342; 0x399 ]
        else if cp = 0x1fbc then [ 0x391; 0x399 ]
        else if cp = 0x1fc4 then [ 0x389; 0x399 ]
        else if cp = 0x1fc6 then [ 0x397; 0x342 ]
        else if cp = 0x1fc7 then [ 0x397; 0x342; 0x399 ]
        else if cp = 0x1fcc then [ 0x397; 0x399 ]
        else if cp = 0x1fe4 then [ 0x3a1; 0x313 ]
        else if cp = 0x1ff4 then [ 0x38f; 0x399 ]
        else if cp = 0x1ff6 then [ 0x3a9; 0x342 ]
        else if cp = 0x1ff7 then [ 0x3a9; 0x342; 0x399 ]
        else if cp = 0x1ffc then [ 0x3a9; 0x399 ]
        (* every remaining BMP letter whose uppercase is a single
           code point is the inverse of a simple lowercase
           mapping (Greek Extended, Latin Extended-B/D, IPA,
           archaic Greek, Roman numerals, circled letters, ...);
           Fuzzy.uppercase_cp inverts that table and also carries
           the ǰ/ŉ full mappings.  An astral first character stays
           as typed: provider[0] is one UTF-16 unit. *)
        else if cp < 0x10000 then Fuzzy.uppercase_cp cp
        else [ cp ]
      in
      let buf = Buffer.create 8 in
      List.iter
        (fun cp -> Buffer.add_utf_8_uchar buf (Uchar.of_int cp))
        upper;
      Buffer.contents buf
      ^ String.sub provider len (String.length provider - len)

let tool_input = function
  | Message.Streaming _ -> []
  | Message.Running { input; _ } -> input
  | Message.Completed { input; _ } -> input
  | Message.Error { input; _ } -> input

let tool_metadata = function
  | Message.Streaming _ -> []
  | Message.Running { metadata; _ } -> metadata
  | Message.Completed { metadata; _ } -> Option.value metadata ~default:[]
  | Message.Error { metadata; _ } -> Option.value metadata ~default:[]

let tool_output = function
  | Message.Streaming _ -> None
  | Message.Running _ -> Some ""
  | Message.Completed { content; _ } ->
      Some
        (content
        |> map_tail (function
             | Message.ToolText { text } -> text
             | Message.ToolFile { uri; name; _ } ->
                 Option.value name ~default:uri)
        |> String.concat "\n")
  | Message.Error { content; _ } ->
      Some
        (Option.value content ~default:[]
        |> map_tail (function
             | Message.ToolText { text } -> text
             | Message.ToolFile { uri; name; _ } ->
                 Option.value name ~default:uri)
        |> String.concat "\n")

(* util/tool-display.ts canonicalToolName + toolDisplay set *)
let canonical_tool_name = function
  | "bash" -> "shell"
  | "task" -> "subagent"
  | "apply_patch" -> "patch"
  | name -> name

let tool_display name =
  match canonical_tool_name name with
  | ("shell" | "glob" | "read" | "grep" | "webfetch" | "websearch" | "write"
    | "edit" | "subagent" | "execute" | "patch" | "todowrite" | "question"
    | "skill") as display ->
      display
  | _ -> "generic"

let denied_error message =
  contains message "QuestionRejectedError"
  || contains message "rejected permission"
  || contains message "specified a rule"
  || contains message "user dismissed"

let strikethrough ~color text =
  if color then "\027[9m" ^ text ^ Tui_theme.reset else text

(* InlineToolRow: paddingLeft 3, icon in a 2-cell column, pending
   spinner until complete/failed, expanded error indented by the
   icon width. *)
let inline_tool_row ?(color = true) ?(theme = Tui_theme.default)
    ?(animations = not (Gc_policy.minimal_ui ())) ?(frame = 0) ?(spinner = false) ?(failed = false)
    ?(denied = false) ?error ?(error_expanded = false) ?(width = 0) ?row_fg
    ~icon ~pending ~complete label =
  let muted = theme.Tui_theme.text_muted in
  let error_fg = theme.Tui_theme.text_feedback_error.base in
  (* InlineTool fg: an explicit color prop wins over the
     failed/muted choice (Execute passes error.base whenever
     hasRuntimeError, metadata error included) *)
  let fg =
    match row_fg with
    | Some fg -> fg
    | None -> if failed then error_fg else muted
  in
  let decorate text =
    let text = styled ~color fg text in
    if denied then strikethrough ~color text else text
  in
  (* InlineToolRow label is a flexGrow text: it word-wraps in the
     column right of the 2-cell icon (paddingLeft 3 + icon), and
     the expanded error wraps in the same column. *)
  let wrap_label text =
    if width <= 5 then [ text ] else wrap (width - 5) text
  in
  let rows =
    if spinner || not (complete || failed) then
      let text = if spinner then label else pending in
      wrap_label text
      |> mapi_tail (fun i l ->
             if i = 0 then
               "   "
               ^ spinner_line ~color ~theme ~animations ~frame ~fg l
             else "     " ^ decorate l)
    else
      wrap_label label
      |> mapi_tail (fun i l ->
             if i = 0 then "   " ^ decorate icon ^ " " ^ decorate l
             else "     " ^ decorate l)
  in
  match (failed, error_expanded, error) with
  | true, true, Some message ->
      append_tail rows
        (wrap_label (Tui_util.strip_ansi message)
        |> map_tail (fun l -> "     " ^ styled ~color error_fg l))
  | _ -> rows

(* BlockTool: left border, raised background, padding 1 vertical /
   2 horizontal, optional "# Title" or "label path" header. *)
let block_tool_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(animations = not (Gc_policy.minimal_ui ())) ?(frame = 0) ~width
    ?header ?header_path ?(header_spinner = false) ?(header_fg)
    ?(hovered = false) body =
  (* BlockTool: backgroundColor hover() ? decrease(raised) :
     raised, hover only armed when onClick is passed (the shell
     display's expandable toggle); other block tools never pass
     onClick, so their callers leave [hovered] false *)
  let bg =
    if hovered then
      Tui_theme.decrease theme theme.Tui_theme.background_raised_base 1
    else theme.Tui_theme.background_raised_base
  in
  let inner = max 1 (width - 1 - 4) in
  let line visible rendered =
    styled ~color theme.Tui_theme.background_base "┃"
    ^ Tui_theme.style ~enabled:color ~bg
        ("  " ^ rendered
        ^ String.make (max 0 (inner - Tui.text_width visible)) ' ' ^ "  ")
  in
  let blank = line "" "" in
  (* BlockTool is a column with gap 1: header, each child and the
     error sit a blank row apart (children add their own gaps
     where the original nests boxes). A path header is
     label + FilePath truncated to width - 6 - label width
     (minus the spinner column while spinning); a spinning
     header drops the "# " title marker. *)
  let header_lines =
    let fg = Option.value header_fg ~default:theme.Tui_theme.text_muted in
    let render visible =
      let visible = Tui.truncate inner visible in
      if header_spinner then
        let label =
          if starts_with "# " visible then
            String.sub visible 2 (String.length visible - 2)
          else visible
        in
        line ("  " ^ label)
          (Tui_theme.style ~enabled:color ~bg
             (spinner_line ~color ~theme ~animations ~frame ~fg label))
      else
        line visible
          (Tui_theme.style ~enabled:color ~fg ~bg visible)
    in
    match (header, header_path) with
    | _, Some (label, path) ->
        let max_path =
          max 2
            (width - 6 - Tui.text_width label
            - if header_spinner then 2 else 0)
        in
        [ render (label ^ " " ^ Tui_util.truncate_file_path path max_path) ]
    | Some text, None -> [ render text ]
    | None, None -> []
  in
  let body_lines =
    map_tail
      (fun (visible, rendered) -> line visible rendered)
      body
  in
  let gap = if header_lines <> [] && body_lines <> [] then [ blank ] else [] in
  blank
  :: append_tail header_lines
       (append_tail gap (append_tail body_lines [ blank ]))

(* A plain <text> in a block column word-wraps at the column
   width, preserving leading indentation (wrap_rows ranges);
   explicit newlines stay row boundaries. *)
let wrap_plain width text =
  String.split_on_char '\n' (normalize_line_endings text)
  |> concat_map_tail (fun line ->
         Tui_util.wrap_rows (max 1 width) line
         |> map_tail (fun (start, stop) ->
                let seg = String.sub line start (stop - start) in
                let len = ref (String.length seg) in
                while !len > 0 && seg.[!len - 1] = ' ' do
                  decr len
                done;
                if !len = String.length seg then seg
                else String.sub seg 0 !len))

let plain_body ~color ~theme ?fg lines =
  let fg = Option.value fg ~default:theme.Tui_theme.text_base in
  map_tail (fun l -> (l, styled ~color fg l)) lines

(* routes/session parseApplyPatchFiles: a file needs a type (or a
   status naming one), relativePath/file, filePath, patch and both
   counts, or it is dropped. Returns
   (type, relativePath, patch, additions, deletions). *)
let metadata_files metadata =
  match List.assoc_opt "files" metadata with
  | Some (Message.Array items) ->
      items
      |> filter_map_tail (function
           | Message.Object fields ->
               let status = json_string fields "status" in
               let type_ =
                 match json_string fields "type" with
                 | Some _ as v -> v
                 | None -> (
                     match status with
                     | Some "added" -> Some "add"
                     | Some "deleted" -> Some "delete"
                     | Some "modified" -> Some "update"
                     | _ -> None)
               in
               let relative_path =
                 match json_string fields "file" with
                 | Some _ as v -> v
                 | None -> json_string fields "relativePath"
               in
               let file_path =
                 match json_string fields "filePath" with
                 | Some _ as v -> v
                 | None -> relative_path
               in
               (match
                  ( type_,
                    relative_path,
                    file_path,
                    json_string fields "patch",
                    json_number fields "additions",
                    json_number fields "deletions" )
                with
                | Some type_, Some path, Some file_path, Some patch,
                  Some additions, Some deletions
                  when type_ <> "" && path <> "" && file_path <> "" ->
                    (* parseApplyPatchFiles: !type || !relativePath
                       || !filePath drops the file, so an empty
                       string (kept by the ?? fallbacks above, e.g.
                       type="" beside status="added", or file=""
                       beside a relativePath) is dropped just like a
                       missing field; only patch/additions/deletions
                       are undefined-checked, so ""/0 there render *)
                    Some (type_, path, patch, additions, deletions)
                | _ -> None)
           | _ -> None)
  | _ -> []

(* util/path.ts normalizePath: identity off win32; on win32
   win32.normalize(win32.resolve(input with / -> \)) then
   realpathSync.native when it succeeds. The diagnostics map is
   keyed by the server's absolute path, so a relative or
   forward-slash input path must resolve the same way or the
   lookup misses. *)
let normalize_win32_path ~cwd input =
  let slash_to_back s =
    String.map (fun c -> if c = '/' then '\\' else c) s
  in
  let input = slash_to_back input in
  let cwd = slash_to_back cwd in
  let is_drive s =
    String.length s >= 2
    && ((s.[0] >= 'a' && s.[0] <= 'z') || (s.[0] >= 'A' && s.[0] <= 'Z'))
    && s.[1] = ':'
  in
  let drive_of s = if is_drive s then String.sub s 0 2 else "" in
  (* split into (root, rest): root is "C:\\", "\\\\server\\share\\"
     or "" for a still-relative path *)
  let rec split_root s =
    if String.length s >= 2 && s.[0] = '\\' && s.[1] = '\\' then
      let parts =
        String.split_on_char '\\' s |> List.filter (( <> ) "")
      in
      match parts with
      | server :: share :: rest ->
          ("\\\\" ^ server ^ "\\" ^ share ^ "\\", rest)
      | _ -> ("\\\\", parts)
    else if is_drive s && String.length s >= 3 && s.[2] = '\\' then
      (drive_of s ^ "\\", String.split_on_char '\\' (String.sub s 3 (String.length s - 3)))
    else if String.length s >= 1 && s.[0] = '\\' then
      (* root-relative: current drive *)
      (drive_of cwd ^ "\\", String.split_on_char '\\' s)
    else if is_drive s then
      (* drive-relative C:foo: cwd on that drive, else drive root *)
      let rest = String.sub s 2 (String.length s - 2) in
      if drive_of cwd = drive_of s then
        split_root (cwd ^ "\\" ^ rest)
      else (drive_of s ^ "\\", String.split_on_char '\\' rest)
    else if cwd <> "" then split_root (cwd ^ "\\" ^ s)
    else ("", String.split_on_char '\\' s)
  in
  let root, parts = split_root input in
  let parts =
    List.fold_left
      (fun acc part ->
        match part with
        | "" | "." -> acc
        | ".." -> ( match acc with [] -> [] | _ :: rest -> rest)
        | _ -> part :: acc)
      [] parts
    |> List.rev
  in
  match parts with
  | [] -> if root = "" then "." else root
  | _ -> root ^ String.concat "\\" parts

let normalize_diagnostics_path ?(windows = Platform.is_windows)
    ?(cwd = Sys.getcwd ()) file_path =
  if not windows then file_path
  else
    let resolved = normalize_win32_path ~cwd file_path in
    (* realpathSync.native: canonical case/8.3 expansion when the
       file exists; the resolved path otherwise *)
    match Unix.realpath resolved with
    | real -> String.map (fun c -> if c = '/' then '\\' else c) real
    | exception _ -> resolved

(* routes/session Diagnostics + parseDiagnostics: severity-1 only,
   at most 3, "Error [line+1:character+1] message" in error fg.
   line/character are finiteNumber (any finite float, printed as
   a JS number, not truncated). The lookup key is
   normalizePath(input.path). *)
let diagnostics_lines ?windows ?cwd ~color ~theme ?(width = 0) metadata file_path =
  let file_path = normalize_diagnostics_path ?windows ?cwd file_path in
  let items =
    match List.assoc_opt "diagnostics" metadata with
    | Some (Message.Object fields) -> (
        match List.assoc_opt file_path fields with
        | Some (Message.Array items) -> items
        | _ -> [])
    | _ -> []
  in
  let errors =
    items
    |> filter_map_tail (function
         | Message.Object fields -> (
             let start =
               match List.assoc_opt "range" fields with
               | Some (Message.Object range) -> (
                   match List.assoc_opt "start" range with
                   | Some (Message.Object start) -> start
                   | _ -> [])
               | _ -> []
             in
             match
               ( List.assoc_opt "severity" fields,
                 json_number start "line",
                 json_number start "character",
                 json_string fields "message" )
             with
             | ( Some (Message.Int 1 | Message.Float 1.),
                 Some line,
                 Some character,
                 Some message )
               when message <> "" ->
                 Some
                   (Printf.sprintf "Error [%s:%s] %s"
                      (Json.js_number_text (line +. 1.))
                      (Json.js_number_text (character +. 1.))
                      message)
             | _ -> None)
         | _ -> None)
  in
  let errors = List.filteri (fun i _ -> i < 3) errors in
  (* Diagnostics text wraps in the block column (width - 5);
     callers pass the session width via [width] *)
  plain_body ~color ~theme
    ~fg:theme.Tui_theme.text_feedback_error.base
    (if width <= 5 then errors
     else concat_map_tail (fun e -> wrap (width - 5) e) errors)

(* routes/session changeCounts: "+2 lines" / "-40 lines" /
   "+5 -1 lines"; nothing when both counts are zero.  The
   separating space is counts().additions && counts().deletions
   over the count *strings* changeCounts returns ("" when the
   count is not positive), so a negative count (finiteNumber
   admits one) shows no separator: (-1, 2) shows "-2 line",
   (2, -1) "+2 line", (-1, -1) " lines". *)
let change_counts additions deletions =
  if additions = 0. && deletions = 0. then None
  else
    Some
      ((if additions > 0. then "+" ^ Json.js_number_text additions else "")
      ^ (if additions > 0. && deletions > 0. then " " else "")
      ^ (if deletions > 0. then "-" ^ Json.js_number_text deletions else "")
      ^ if additions +. deletions = 1. then " line" else " lines")

(* PatchedFiles renders the counts as spans: "+N" in
   diff.text.added, "-N" in diff.text.removed, and the separating
   space and unit in the plain <text>, which carries no fg --
   OpenTUI's default, white, in every theme.  The visible text is
   exactly [change_counts]. *)
let change_counts_body ~color ~theme additions deletions =
  match change_counts additions deletions with
  | None -> []
  | Some visible ->
      let span fg text = Tui_theme.style ~enabled:color ~fg text in
      let rendered =
        (if additions > 0. then
           span theme.Tui_theme.diff.text_added
             ("+" ^ Json.js_number_text additions)
         else "")
        ^ (if additions > 0. && deletions > 0. then
             span (Tui_theme.rgb 255 255 255) " "
           else "")
        ^ (if deletions > 0. then
             span theme.Tui_theme.diff.text_removed
               ("-" ^ Json.js_number_text deletions)
           else "")
        ^ span (Tui_theme.rgb 255 255 255)
            (if additions +. deletions = 1. then " line" else " lines")
      in
      [ (visible, rendered) ]

(* routes/session subagentModelLabel: "provider/model#variant"
   resolves to the catalog name when the model is known, else
   the reference as typed; the variant rides in parentheses. *)
let subagent_model_label value model_names =
  match value with
  | None | Some "" -> None
  | Some value ->
      let reference, variant =
        match String.index_opt value '#' with
        | None -> (value, None)
        | Some i ->
            let rest =
              String.sub value (i + 1) (String.length value - i - 1)
            in
            let variant =
              match String.index_opt rest '#' with
              | None -> rest
              | Some j -> String.sub rest 0 j
            in
            ( String.sub value 0 i,
              if variant = "" then None else Some variant )
      in
      let provider_id, model_id =
        match String.index_opt reference '/' with
        | None -> ("", reference)
        | Some i ->
            ( String.sub reference 0 i,
              String.sub reference (i + 1)
                (String.length reference - i - 1) )
      in
      let name =
        List.find_map
          (fun (provider, model, name) ->
            if provider = provider_id && model = model_id then Some name
            else None)
          model_names
      in
      (* model() is a template string: an empty label (model
         "#") is falsy upstream and appends no separator *)
      match
        Option.value name ~default:reference
        ^ (match variant with
           | Some variant -> " (" ^ variant ^ ")"
           | None -> "")
      with
      | "" -> None
      | label -> Some label

(* JSON.stringify(value, null, 2) for tool detail values: JS
   own-property order, JS number text, non-finite as null *)
let rec message_json_to_json = function
  | Message.Null -> Json.Null
  | Message.Bool b -> Json.Bool b
  | Message.Int i -> Json.Number (string_of_int i)
  | Message.Float f ->
      if Float.is_finite f then Json.Number (Json.js_number_text f)
      else Json.Null
  | Message.String s -> Json.String s
  | Message.Array items -> Json.Array (map_tail message_json_to_json items)
  | Message.Object fields ->
      Json.Object
        (map_tail
           (fun (k, v) -> (k, message_json_to_json v))
           (Json.js_entries fields))

(* routes/session/dialog-execute.tsx DialogExecute view of a
   part: code from input.code, output text (error message, or
   completed text content joined and trimmed, ANSI stripped),
   status with duration from ran/created to completed, failed
   on error status or metadata.error (streaming never failed).
   The dialog follows the live part, so the app rebuilds this
   from the current history on every frame it shows. *)
let execute_view_of_part (part : Message.assistant_content) =
  match part with
  | Message.Tool { state; time_created; time_ran; time_completed; _ } ->
      let input = tool_input state in
      let metadata = tool_metadata state in
      let status = Message.tool_state_status state in
      let failed =
        status = "error"
        || (status <> "streaming"
           && List.assoc_opt "error" metadata = Some (Message.Bool true))
      in
      let output =
        match state with
        | Message.Error { error; _ } -> (
            match Tui_util.strip_ansi error.message with
            | "" -> None
            | text -> Some text)
        | Message.Completed { content; _ } -> (
            (* dialogs/execute.rs Shown::new: ANSI stripped first,
               then Rust trim -- whitespace the codes wrapped
               ("\x1b[31m  hi  \x1b[0m") goes too, U+0085 trims
               and U+FEFF stays; the TS dialog trimmed first *)
            let text =
              content
              |> filter_map_tail (function
                   | Message.ToolText { text } -> Some text
                   | Message.ToolFile _ -> None)
              |> String.concat "\n" |> Tui_util.strip_ansi
              |> Fuzzy.trim_rust
            in
            match text with "" -> None | text -> Some text)
        | _ -> None
      in
      let status_text =
        if status = "streaming" then "Receiving code\u{2026}"
        else if status = "running" then "Running"
        else
          let duration =
            (* dialog-execute.tsx: [time.completed ? ... : ""]
               -- a completed stamp of 0 is falsy and shows no
               duration, not a negative one *)
            match time_completed with
            | Some completed when completed <> 0L ->
                " \u{00b7} "
                ^ duration_ms
                    (Int64.to_int
                       (Int64.sub completed
                          (Option.value time_ran ~default:time_created)))
            | _ -> ""
          in
          (if failed then "Failed" else "Completed") ^ duration
      in
      Some
        {
          Tui_screens.execute_code =
            (match json_string input "code" with
             | Some code when code <> "" -> Some code
             | _ -> None);
          execute_output = output;
          execute_status = status_text;
          execute_failed = failed;
          execute_completed = status = "completed";
        }
  | _ -> None

(* A tool call's disclosure keys (dispatch.rs Switch keys): the
   reader's toggles ride in expanded_groups under these names. *)
let tool_error_key id = "error " ^ id
let tool_details_key id = "details " ^ id
let tool_shell_key id = "shell " ^ id
let tool_execute_key id index =
  "execute " ^ id ^ " " ^ string_of_int index

(* GenericTool/ExecuteCallView detail value: a <text> in the
   column right of "key: ", word-wrapping there.  Explicit
   newlines (pretty JSON, a multiline string) are row boundaries
   in that column too -- wrap_styled alone treats '\n' as a word
   character, so later lines lost the column indent. *)
let detail_value_lines ~color ~theme ~width value =
  String.split_on_char '\n' (normalize_line_endings value)
  |> concat_map_tail (fun piece ->
         (* the value text keeps its leading indent (pretty-JSON
            nesting); only the first wrapped row carries it *)
         let indent = min (leading_spaces piece) (max 0 (width - 1)) in
         let rest =
           String.sub piece indent (String.length piece - indent)
         in
         wrap_styled (max 1 (width - indent))
           (styled ~color theme.Tui_theme.text_base rest)
         |> mapi_tail (fun i line ->
                if i = 0 then String.make indent ' ' ^ line else line))

(* ShellDisplay live output (routes/session/index.tsx): while a
   shell is in the running store, shell.output is polled every
   1s with an incremental cursor and the accumulated text is
   tail-capped at SHELL_DISPLAY_LIMIT (1MiB), prefixing
   "[earlier output omitted]" once capped.  A background call
   (completed part, metadata status still running) does not
   poll while collapsed; expanding polls immediately and then
   every 1s.  When the shell leaves the running store the
   output drains once so the final lines land.  Here the job
   registry is in-process and the output streams to job.path,
   so the poll is an incremental file read at the cursor.

   The cache is keyed by shell ID (the original component state
   is per part; two parts sharing an ID share the output).
   [lines] counts newlines in the retained text so a collapsed
   preview can slice only the tail bytes yet still label the
   true "(N earlier lines)" count. *)
let shell_display_limit = 1024 * 1024

type shell_live = {
  mutable live_path : string;
  mutable live_cursor : int;
  mutable live_text : string;
  mutable live_lines : int;
  mutable live_truncated : bool;
  mutable live_last_poll : float;
  mutable live_was_running : bool;
  mutable live_polled : bool;
  mutable live_expanded : bool;
}

let shell_live_cache : (string, shell_live) Hashtbl.t = Hashtbl.create 16

let count_newlines s =
  let n = ref 0 in
  String.iter (fun c -> if c = '\n' then incr n) s;
  !n

(* Lines in the JS-trimmed text, which is what the collapse
   counts: trailing/leading blank lines do not add lines. *)
let trimmed_line_count s =
  let len = String.length s in
  let lo = ref 0 in
  while !lo < len && (s.[!lo] = ' ' || s.[!lo] = '\t' || s.[!lo] = '\r' || s.[!lo] = '\n') do
    incr lo
  done;
  let hi = ref len in
  while
    !hi > !lo
    && (s.[!hi - 1] = ' ' || s.[!hi - 1] = '\t' || s.[!hi - 1] = '\r'
        || s.[!hi - 1] = '\n')
  do
    decr hi
  done;
  if !hi <= !lo then 0
  else count_newlines (String.sub s !lo (!hi - !lo)) + 1

(* Drop a partial UTF-8 sequence at the cut, like TextBoundary.tail *)
let utf8_tail s limit =
  let len = String.length s in
  if len <= limit then s
  else
    let start = ref (len - limit) in
    while
      !start < len
      && Char.code s.[!start] >= 0x80
      && Char.code s.[!start] < 0xc0
    do
      incr start
    done;
    String.sub s !start (len - !start)

let shell_live_poll entry path =
  entry.live_last_poll <- Unix.gettimeofday ();
  entry.live_polled <- true;
  try
    let fd = Unix.openfile path [ Unix.O_RDONLY; Unix.O_CLOEXEC ] 0 in
    Fun.protect
      ~finally:(fun () -> Unix.close fd)
      (fun () ->
        let size = (Unix.fstat fd).Unix.st_size in
        if entry.live_path <> path || size < entry.live_cursor then begin
          (* a reused ID / replaced file starts over *)
          entry.live_path <- path;
          entry.live_cursor <- 0;
          entry.live_text <- "";
          entry.live_lines <- 0;
          entry.live_truncated <- false
        end;
        if size > entry.live_cursor then begin
          (* first read of an already-huge output (or a burst
             bigger than the cap) seeks to the tail instead of
             replaying megabytes the cap would drop anyway *)
          let start =
            if size - entry.live_cursor > shell_display_limit then begin
              entry.live_truncated <- true;
              size - shell_display_limit
            end
            else entry.live_cursor
          in
          let want = size - start in
          ignore (Unix.lseek fd start Unix.SEEK_SET);
          let buffer = Bytes.create want in
          let rec fill offset =
            if offset < want then
              let read = Unix.read fd buffer offset (want - offset) in
              if read > 0 then fill (offset + read) else offset
            else offset
          in
          let length = fill 0 in
          if length > 0 then begin
            let chunk = Bytes.sub_string buffer 0 length in
            let next = entry.live_text ^ chunk in
            let kept = utf8_tail next shell_display_limit in
            if String.length kept < String.length next then
              entry.live_truncated <- true;
            entry.live_text <- kept;
            entry.live_lines <- trimmed_line_count kept;
            entry.live_cursor <- start + length
          end
        end)
  with Unix.Unix_error _ -> ()

(* Returns (job_running, output, earlier_lines): [output] is
   [None] when the caller should fall back to the part's stored
   output (no live job, or a collapsed background call, which
   the original does not poll and paints empty).  A collapsed
   preview returns only the tail slice; [earlier_lines] is how
   many retained lines precede the slice, for the label. *)
let shell_live_output ~shell_id ~background ~expanded =
  match Background_jobs.find_any shell_id with
  | Some job
    when job.Background_jobs.kind = Background_jobs.Shell
         && not job.Background_jobs.quiet_cancelled -> (
      let running = job.Background_jobs.status = Background_jobs.Running in
      match job.Background_jobs.path with
      | None -> (running, None, 0)
      | Some path ->
          let entry =
            match Hashtbl.find_opt shell_live_cache shell_id with
            | Some entry -> entry
            | None ->
                let entry =
                  {
                    live_path = path;
                    live_cursor = 0;
                    live_text = "";
                    live_lines = 0;
                    live_truncated = false;
                    live_last_poll = 0.;
                    live_was_running = false;
                    live_polled = false;
                    live_expanded = false;
                  }
                in
                (* bounded: finished shells' entries are only a
                   drain cache; a long session must not grow it
                   without limit *)
                if Hashtbl.length shell_live_cache >= 64 then
                  Hashtbl.clear shell_live_cache;
                Hashtbl.replace shell_live_cache shell_id entry;
                entry
          in
          let just_expanded = expanded && not entry.live_expanded in
          entry.live_expanded <- expanded;
          if background && not expanded then begin
            entry.live_was_running <- running;
            (running, None, 0)
          end
          else begin
            let now = Unix.gettimeofday () in
            let drain = entry.live_was_running && not running in
            if
              (not entry.live_polled) || just_expanded || drain
              || (running && now -. entry.live_last_poll >= 1.0)
            then shell_live_poll entry path;
            entry.live_was_running <- running;
            let text =
              if entry.live_truncated then
                "[earlier output omitted]\n" ^ entry.live_text
              else entry.live_text
            in
            if expanded then (running, Some text, 0)
            else
              (* collapsed: slice the last ~16 lines / 16KiB;
                 collapse_shell_output only keeps the tail, and
                 [earlier] restores the label count *)
              let len = String.length text in
              let start = ref len in
              let newlines = ref 0 in
              while
                !start > 0 && len - !start < 16384 && !newlines < 16
              do
                decr start;
                if text.[!start] = '\n' then incr newlines
              done;
              if !start = 0 then (running, Some text, 0)
              else
                let slice = String.sub text !start (len - !start) in
                let total_lines =
                  entry.live_lines
                  + if entry.live_truncated then 1 else 0
                in
                let earlier =
                  max 0 (total_lines - trimmed_line_count slice)
                in
                (running, Some slice, earlier)
          end)
  | _ -> (false, None, 0)

(* Restore the true earlier-line count in a collapsed live
   preview's "(N earlier lines)" label (the preview sliced the
   tail before collapsing). *)
let fix_earlier_label earlier collapsed =
  if earlier <= 0 then collapsed
  else
    match
      ( String.length collapsed > 2 && collapsed.[0] = '(',
        String.index_opt collapsed ' ' )
    with
    | true, Some space -> (
        match int_of_string_opt (String.sub collapsed 1 (space - 1)) with
        | Some count ->
            Printf.sprintf "(%d%s" (count + earlier)
              (String.sub collapsed space
                 (String.length collapsed - space))
        | None -> collapsed)
    | _ -> collapsed

let shell_job_running shell_id =
  match Background_jobs.find_any shell_id with
  | Some job ->
      job.Background_jobs.kind = Background_jobs.Shell
      && job.Background_jobs.status = Background_jobs.Running
      && not job.Background_jobs.quiet_cancelled
  | None -> false

let tool_part_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(animations = not (Gc_policy.minimal_ui ())) ?(frame = 0) ?(error_expanded = false)
    ?(permission = false)
    ?(diff_view = Auto) ?(diff_wrap = Wrap_word)
    ?(subagent_costs = []) ?(model_names = []) ?(subagent_running = [])
    ?directory ?(expanded_keys = []) ?hovered_key
    ~width
    (part : Message.assistant_content) =
  (* Edit view: config diffs.view, auto = split when the full
     session width > 120 (routes/session/index.tsx), not the
     diff pane width *)
  let diff_view =
    match diff_view with
    | Auto -> if width > 120 then Split else Unified
    | view -> view
  in
  match part with
  | Message.Tool { id = part_id; name; state; _ } ->
      let input = tool_input state in
      let metadata = tool_metadata state in
      let status = Message.tool_state_status state in
      let error_message =
        match state with
        | Message.Error { error; _ } -> Some error.message
        | _ -> None
      in
      (* InlineTool: error = stripAnsi(message) before the
         denied/failed checks, so ANSI codes splitting a denied
         phrase still read as denied and an ANSI-only error is
         not a failure. Block tools strip their own copy. *)
      let inline_error = Option.map Tui_util.strip_ansi error_message in
      let denied =
        match inline_error with Some m -> denied_error m | None -> false
      in
      (* Inline::failed: a non-empty error that was not denied *)
      let failed =
        (match inline_error with Some m -> m <> "" | None -> false)
        && not denied
      in
      let error_expanded =
        error_expanded || List.mem (tool_error_key part_id) expanded_keys
      in
      (* dispatch::format_path: relative to the session directory
         (else cwd), ~ for home *)
      let format_path path =
        let base =
          match directory with
          | Some dir when dir <> "" -> dir
          | _ -> Sys.getcwd ()
        in
        (* context/path-format.tsx: home is paths.home
           (Global.Path.home: OPENCODE_TEST_HOME, else
           os.homedir()), not $HOME/USERPROFILE alone *)
        let home = (Platform.Paths.current ()).Platform.Paths.home in
        Tui_util.format_path ~home ~base path
      in
      (* BlockTool error row: ANSI-stripped, only when non-empty,
         a gap row before it *)
      let block_error ?fg () =
        match error_message with
        | Some message ->
            let message = Tui_util.strip_ansi message in
            if message = "" then []
            else
              ("", "")
              :: plain_body ~color ~theme
                   ~fg:
                     (Option.value fg
                        ~default:theme.Tui_theme.text_feedback_error.base)
                   (wrap_plain (width - 5) message)
        | None -> []
      in
      let output = Option.value (tool_output state) ~default:"" in
      let warning_fg = theme.Tui_theme.text_feedback_warning.base in
      let row ~icon ~pending ~complete ?(spinner = false)
          ?(suppress_error = false) ?row_fg label =
        (* tools/subagent.rs: while the child still works the
           call's error is hidden, not painted or expandable.
           InlineTool fg: an explicit color prop wins, then the
           permission warning (useToolPermission), then failed. *)
        let row_fg =
          match row_fg with
          | Some _ -> row_fg
          | None -> if permission then Some warning_fg else None
        in
        inline_tool_row ~color ~theme ~animations ~frame ~spinner ~width
          ~failed:(failed && not suppress_error)
          ~denied:(denied && not suppress_error)
          ?error:(if suppress_error then None else inline_error)
          ~error_expanded ?row_fg ~icon ~pending ~complete label
      in
      let str key = json_string input key in
      let opt = Option.value ~default:"" in
      (match tool_display name with
       | "shell" ->
           (* routes/session Shell + ShellDisplay: collapseShellOutput
              over a 10-line budget, stripAnsi+trim output, a stopped
              call splits its output from the notice, a background
              call badges, an empty/absent command is still being
              written. *)
           let command = str "command" in
           let workdir =
             match str "workdir" with
             | Some _ as v -> Some (format_path v)
             | None -> Some (format_path None)
           in
           let shell_expanded =
             List.mem (tool_shell_key part_id) expanded_keys
           in
           (* ShellDisplay: background = completed part whose
              metadata status is still running; isRunning =
              part running or the shell still in the running
              store (backgroundRunning), so a backgrounded call
              keeps its spinner (and no "$" prefix) after the
              turn ends, until the shell itself exits. *)
           let background =
             status = "completed"
             && json_string metadata "status" = Some "running"
           in
           let shell_id =
             match json_string metadata "shellID" with
             | Some shell_id when shell_id <> "" -> Some shell_id
             | _ -> None
           in
           let live_running, live_output, live_earlier =
             match shell_id with
             | Some shell_id when status = "running" || background ->
                 shell_live_output ~shell_id ~background
                   ~expanded:shell_expanded
             | _ -> (false, None, 0)
           in
           let running = status = "running" || live_running in
           let stopped =
             match error_message with
             | Some message
               when status = "error"
                    && List.assoc_opt "interrupted" metadata
                       = Some (Message.Bool true) -> (
                 match json_string metadata "notice" with
                 | Some notice when notice <> ""
                     && String.length message >= String.length notice
                     && String.sub message
                          (String.length message - String.length notice)
                          (String.length notice)
                        = notice ->
                     let out =
                       String.sub message 0
                         (String.length message - String.length notice)
                     in
                     let len = ref (String.length out) in
                     while !len > 0 && out.[!len - 1] = '\n' do
                       decr len
                     done;
                     Some (String.sub out 0 !len, notice)
                 | _ -> None)
             | _ -> None
           in
           let shown_output, shown_error =
             match stopped with
             | Some (out, notice) -> (out, Some notice)
             | None ->
                 (* BlockTool shows the part error as-is, denied
                    included *)
                 (output, error_message)
           in
           (* tools/shell.rs output_text: a background call (a
              completed call whose metadata status is still
              running) with a shell ID hides its output while
              collapsed; expanding reads it.  Without a shell ID
              (an empty one is falsy in the original) the
              printed output shows as usual. *)
           let shown_output =
             match live_output with
             | Some live -> live
             | None ->
                 if background && shell_id <> None && not shell_expanded
                 then ""
                 else shown_output
           in
           let body =
             match command with
             | None | Some "" ->
                 [
                   ( "Writing command\u{2026}",
                     if running || status = "streaming" then
                       spinner_line ~color ~theme ~animations ~frame
                         ~fg:
                           (if permission then warning_fg
                            else theme.Tui_theme.text_base)
                         "Writing command\u{2026}"
                     else
                       styled ~color theme.Tui_theme.text_muted
                         "Writing command\u{2026}" );
                 ]
             | Some command ->
                 let prefix =
                   match workdir with
                   | Some dir when dir <> "" && dir <> "." ->
                       "cd " ^ dir ^ " && "
                   | _ -> ""
                 in
                 let shown =
                   normalize_line_endings
                     ((if running then "" else "$ ") ^ prefix ^ command)
                 in
                 let out =
                   if status = "streaming" then ""
                   else
                     normalize_line_endings
                       (Tui_util.strip_ansi (js_trim shown_output))
                 in
                 let max_chars =
                   10 * max 20 (width - 8 - if running then 2 else 0)
                 in
                 let collapsed_input, collapsed_output, _overflow =
                   if shell_expanded then (shown, out, false)
                   else
                     Tui_util.collapse_shell_output shown out 10 max_chars
                 in
                 let collapsed_output =
                   if shell_expanded then collapsed_output
                   else fix_earlier_label live_earlier collapsed_output
                 in
                 let command_lines =
                   (if shell_expanded then
                      wrap (max 1 (width - if running then 7 else 5))
                        collapsed_input
                    else
                      char_wrap
                        (max 1 (width - if running then 7 else 5))
                        collapsed_input)
                   |> filteri_tail (fun i _ -> shell_expanded || i < 2)
                   |> mapi_tail (fun i l ->
                          ( l,
                            if running && i = 0 then
                              spinner_line ~color ~theme ~animations ~frame
                                ~fg:
                                  (if permission then warning_fg
                                   else theme.Tui_theme.text_base)
                                l
                            else
                              styled ~color
                                (if permission then warning_fg
                                 else theme.Tui_theme.text_base)
                                l ))
                 in
                 let output_lines =
                   if collapsed_output = "" then []
                   else
                     (* ShellDisplay box gap=1 *)
                     ("", "")
                     :: (wrap_plain (width - 5) collapsed_output
                         |> plain_body ~color ~theme
                              ~fg:theme.Tui_theme.text_muted)
                 in
                 append_tail command_lines output_lines
           in
           let body =
             if background then
               (* StatusBadge raised: " Background " *)
               append_tail body
                 [
                   ("", "");
                   ( " Background ",
                     Tui_theme.style ~enabled:color
                       ~fg:theme.Tui_theme.text_muted
                       ~bg:
                         (Tui_theme.decrease theme
                            theme.Tui_theme.background_raised_base 1)
                       " Background " );
                 ]
             else body
           in
           let body =
             match shown_error with
             | Some message when Tui_util.strip_ansi message <> "" ->
                 (* BlockTool gap=1 before the error text *)
                 append_tail body
                   (("", "")
                    :: plain_body ~color ~theme
                         ~fg:theme.Tui_theme.text_feedback_error.base
                         (wrap_plain (width - 5) (Tui_util.strip_ansi message)))
             | _ -> body
           in
           block_tool_lines ~color ~theme ~width
             ~hovered:(hovered_key = Some (tool_shell_key part_id))
             body
       | "read" ->
           let path = str "path" in
           (* Read: the range shows when offset or limit is present
              at all; finiteNumber(...) || 1 / || 0 fill the rest *)
           let range =
             if
               List.assoc_opt "offset" input = None
               && List.assoc_opt "limit" input = None
             then ""
             else
               (* finite(offset) || 1 in dispatch::finite terms:
                  0 and non-numbers fall back, fractions print as
                  JS numbers *)
               let start =
                 match json_number input "offset" with
                 | Some o when o <> 0. -> o
                 | _ -> 1.
               in
               let limit_present =
                 (* JS truthiness of input.limit: 0, -0 and NaN are
                    all falsy, so no end line is printed *)
                 match List.assoc_opt "limit" input with
                 | Some (Message.Int 0) -> false
                 | Some (Message.Float f) when f = 0. || Float.is_nan f ->
                     false
                 | Some (Message.Bool false) | Some Message.Null | None ->
                     false
                 | Some (Message.String "") -> false
                 | Some _ -> true
               in
               ":"
               ^ Json.js_number_text start
               ^ "-"
               ^ (if limit_present then
                    let limit =
                      Option.value (json_number input "limit") ~default:0.
                    in
                    Json.js_number_text (start +. limit -. 1.)
                  else "")
           in
           let rows =
             row ~icon:"→" ~pending:"Reading file…"
               ~complete:(match path with Some p -> p <> "" | None -> false)
               ~spinner:(status = "running")
               ("Read " ^ format_path path ^ range)
           in
           (* Read: instruction files loaded by a completed read *)
           let loaded =
             if status <> "completed" then []
             else
               match List.assoc_opt "loaded" metadata with
               | Some (Message.Array items) ->
                   filter_map_tail
                     (function Message.String p -> Some p | _ -> None)
                     items
               | _ -> []
           in
           append_tail rows
             (concat_map_tail
                (fun filepath ->
                  (* Read loaded rows: box paddingLeft 3, the
                     <text> word-wraps in that column *)
                  wrap_plain (width - 3)
                    ("↳ Loaded " ^ format_path (Some filepath))
                  |> map_tail (fun line ->
                         "   "
                         ^ styled ~color theme.Tui_theme.text_muted line))
                loaded)
       | "glob" ->
           let pattern = str "pattern" in
           let count = json_number metadata "count" in
           row ~icon:"✱" ~pending:"Finding files…"
             ~complete:
               (match pattern with Some p -> p <> "" | None -> false)
             (Printf.sprintf "Glob \"%s\" %s%s" (opt pattern)
                (match str "path" with
                 | Some p when p <> "" ->
                     "in " ^ format_path (Some p) ^ " "
                 | _ -> "")
                (* Show when={finiteNumber(count)}: 0 is falsy *)
                (match count with
                 | Some c when c <> 0. ->
                     "(" ^ Json.js_number_text c ^ " "
                     ^ (if c = 1. then "match" else "matches") ^ ")"
                 | _ -> ""))
       | "grep" ->
           let pattern = str "pattern" in
           let matches = json_number metadata "matches" in
           row ~icon:"✱" ~pending:"Searching content…"
             ~complete:
               (match pattern with Some p -> p <> "" | None -> false)
             (Printf.sprintf "Grep \"%s\" %s%s" (opt pattern)
                (match str "path" with
                 | Some p when p <> "" ->
                     "in " ^ format_path (Some p) ^ " "
                 | _ -> "")
                (match matches with
                 | Some c when c <> 0. ->
                     "(" ^ Json.js_number_text c ^ " "
                     ^ (if c = 1. then "match" else "matches") ^ ")"
                 | _ -> ""))
       | "webfetch" ->
           row ~icon:"%" ~pending:"Fetching from the web…"
             ~complete:
               (match str "url" with Some u -> u <> "" | None -> false)
             ("WebFetch " ^ opt (str "url"))
       | "websearch" ->
           let provider = web_search_provider_name (json_string metadata "provider") in
           row ~icon:"◈" ~pending:"Searching web…"
             ~complete:
               (match str "query" with Some q -> q <> "" | None -> false)
             (Printf.sprintf "%s \"%s\""
                (if provider = "" then "Web Search"
                 else "Web Search via " ^ provider)
                (opt (str "query")))
       | "write" ->
           if status = "completed" then
             let code = opt (str "content") in
             (* Write: <line_number minWidth=3 paddingRight=1>
                around <code filetype={filetype(path)}>: the
                gutter widens with the largest line number, code
                is syntax-highlighted by the path's filetype and
                wraps in the column right of the gutter (blank
                gutter on continuation rows); an unknown filetype
                keeps the plain text.base fg *)
             let lang =
               match normalize_syntax_lang (Tui_util.filetype (str "path")) with
               | Some _ as lang -> lang
               | None -> None
             in
             let source_lines =
               String.split_on_char '\n' (normalize_line_endings code)
             in
             let gutter_w =
               max 3
                 (String.length (string_of_int (List.length source_lines)))
             in
             let avail = max 1 (width - 5 - gutter_w - 1) in
             let code_lines =
               source_lines
               |> mapi_tail (fun i l ->
                      let no =
                        Printf.sprintf "%*d " gutter_w (i + 1)
                      in
                      char_wrap avail l
                      |> mapi_tail (fun j segment ->
                             let gutter =
                               if j = 0 then no
                               else String.make (gutter_w + 1) ' '
                             in
                             ( gutter ^ segment,
                               styled ~color theme.Tui_theme.text_muted
                                 gutter
                               ^
                               match lang with
                               | Some _ ->
                                   syntax_line ?lang ~color ~theme segment
                               | None ->
                                   styled ~color theme.Tui_theme.text_base
                                     segment )))
               |> concat_tail
             in
             let diagnostics =
               diagnostics_lines ~color ~theme ~width metadata
                 (opt (str "path"))
             in
             let body =
               if diagnostics = [] then code_lines
               else append_tail code_lines (("", "") :: diagnostics)
             in
             block_tool_lines ~color ~theme ~width
               ~header_fg:
                 (if permission then warning_fg
                  else theme.Tui_theme.text_muted)
               ~header_path:("# Wrote", format_path (str "path"))
               body
           else
             row ~icon:"←" ~pending:"Preparing write…"
               ~complete:
                 (match str "path" with Some p -> p <> "" | None -> false)
               ("Write " ^ format_path (str "path"))
       | "edit" -> (
           match metadata_files metadata with
           | (_type, path, patch, _additions, _deletions) :: _ ->
               let diff =
                 diff_lines ~color ~theme ~view:diff_view ~wrap:diff_wrap
                   ~width:(max 1 (width - 7)) patch
                 |> map_tail (fun l -> ("", l))
               in
               (* visible width already accounted inside diff_lines *)
               let diff =
                 map_tail
                   (fun (_, l) ->
                     ( String.make (min (width - 5) (width - 5)) ' ', l ))
                   diff
               in
               let diagnostics =
                 diagnostics_lines ~color ~theme ~width metadata
                   (opt (str "path"))
               in
               let body =
                 if diagnostics = [] then diff
                 else append_tail diff (("", "") :: diagnostics)
               in
               block_tool_lines ~color ~theme ~width
                 ~header_fg:
                   (if permission then warning_fg
                    else theme.Tui_theme.text_muted)
                 ~header_path:("← Edit", format_path (Some path))
                 (append_tail body (block_error ()))
           | [] ->
               let spinner = status = "streaming" in
               let body =
                 match block_error () with
                 | ("", "") :: rest -> rest
                 | lines -> lines
               in
               (match str "path" with
                | Some p when p <> "" ->
                    block_tool_lines ~color ~theme ~animations ~frame
                      ~width ~header_spinner:spinner
                      ~header_fg:
                        (if permission then warning_fg
                         else theme.Tui_theme.text_muted)
                      ~header_path:("← Edit", format_path (Some p)) body
                | _ ->
                    block_tool_lines ~color ~theme ~animations ~frame
                      ~width ~header_spinner:spinner
                      ~header_fg:
                        (if permission then warning_fg
                         else theme.Tui_theme.text_muted)
                      ~header:"# Preparing edit…" body))
       | "patch" -> (
           (* ApplyPatch: changed files, else applied resources, else
              the single target named in the patch text *)
           let applied =
             match List.assoc_opt "applied" metadata with
             | Some (Message.Array items) ->
                 filter_map_tail
                   (function
                     | Message.Object fields -> (
                         match
                           ( json_string fields "type",
                             json_string fields "resource" )
                         with
                         | Some type_, Some resource
                           when type_ <> "" && resource <> "" ->
                             Some (type_, resource)
                         | _ -> None)
                     | _ -> None)
                   items
             | _ -> []
           in
           let targets =
             (* /\*\*\* (?:Add|Update|Delete) File: ([^\r\n]+)/g,
                trimmed: the marker may sit anywhere in a line *)
             match str "patchText" with
             | None -> []
             | Some patch ->
                 let prefixes =
                   [
                     "*** Add File: ";
                     "*** Update File: ";
                     "*** Delete File: ";
                   ]
                 in
                 let len = String.length patch in
                 let rec scan i acc =
                   if i >= len then List.rev acc
                   else
                     match
                       List.find_map
                         (fun prefix ->
                           let plen = String.length prefix in
                           if
                             i + plen <= len
                             && String.sub patch i plen = prefix
                           then Some (i + plen)
                           else None)
                         prefixes
                     with
                     | Some start when start < len
                                       && patch.[start] <> '\n'
                                       && patch.[start] <> '\r' ->
                         let stop = ref start in
                         while
                           !stop < len && patch.[!stop] <> '\n'
                           && patch.[!stop] <> '\r'
                         do
                           incr stop
                         done;
                         scan !stop
                           (js_trim
                              (String.sub patch start (!stop - start))
                           :: acc)
                     | _ -> scan (i + 1) acc
                 in
                 scan 0 []
           in
           match metadata_files metadata with
           | [] when applied <> [] ->
               applied
               |> concat_map_tail (fun (type_, resource) ->
                      let label =
                        if type_ = "add" then "# Created"
                        else if type_ = "delete" then "# Deleted"
                        else "← Patched"
                      in
                      let fg =
                        if type_ = "delete" then
                          theme.Tui_theme.diff.text_removed
                        else theme.Tui_theme.text_muted
                      in
                      (* ApplyPatch applied: the header path is
                         formatted, the body FilePath shows the
                         resource verbatim (truncated to
                         width - 5); BlockTool carries the part,
                         so a failed patch repeats its error in
                         every applied block *)
                      "" :: block_tool_lines ~color ~theme ~width
                              ~header_fg:
                                (if permission then warning_fg
                                 else theme.Tui_theme.text_muted)
                              ~header_path:
                                (label, format_path (Some resource))
                              (append_tail
                                 (plain_body ~color ~theme ~fg
                                    [ Tui_util.truncate_file_path
                                        resource
                                        (max 2 (width - 5)) ])
                                 (block_error ())))
               |> (function "" :: rest -> rest | lines -> lines)
           | [] ->
               let label =
                 if status = "error" then "# Patch failed" else "Patching"
               in
               let spinner =
                 status = "streaming" || status = "running"
               in
               let header_fg =
                 if permission then warning_fg
                 else if status = "error" then
                   theme.Tui_theme.text_feedback_error.base
                 else theme.Tui_theme.text_muted
               in
               let body =
                 match
                   block_error
                     ~fg:
                       (if status = "error" then
                          theme.Tui_theme.text_muted
                        else theme.Tui_theme.text_feedback_error.base)
                     ()
                 with
                 | ("", "") :: rest -> rest
                 | lines -> lines
               in
               (match targets with
                | [ target ] ->
                    block_tool_lines ~color ~theme ~animations ~frame
                      ~width ~header_spinner:spinner ~header_fg
                      ~header_path:(label, format_path (Some target))
                      body
                | _ ->
                    block_tool_lines ~color ~theme ~animations ~frame
                      ~width ~header_spinner:spinner ~header_fg
                      ~header:label body)
           | files ->
               files
               |> concat_map_tail
                    (fun (type_, path, patch, additions, deletions) ->
                      let label =
                        if type_ = "add" then "# Created"
                        else if type_ = "delete" then "# Deleted"
                        else "← Patched"
                      in
                      let body =
                        if type_ <> "delete" && contains patch "@@" then
                          diff_lines ~color ~theme ~view:diff_view
                            ~wrap:diff_wrap ~width:(max 1 (width - 7)) patch
                          |> map_tail (fun l ->
                                 (String.make (max 0 (width - 5)) ' ', l))
                        else
                          change_counts_body ~color ~theme additions
                            deletions
                      in
                      (* PatchedFiles passes the part to every
                         BlockTool, so a failed patch repeats its
                         error row in each file block (the execute
                         script changes above pass no part and
                         stay error-free) *)
                      "" :: block_tool_lines ~color ~theme ~width
                              ~header_fg:
                                (if permission then warning_fg
                                 else theme.Tui_theme.text_muted)
                              ~header_path:
                                (label, format_path (Some path))
                              (append_tail body (block_error ())))
               |> (function "" :: rest -> rest | lines -> lines))
       | "subagent" ->
           (* routes/session Subagent: child session from metadata
              (sessionID/sessionId), else the continuation input
              unless the call failed (a failed continuation may
              name an unrelated session, such as the parent);
              running while the call runs or the child session
              does; the row appends the requested model label and
              the child session's cost (client data.ts
              session.cost: a child reports its own cost) once it
              has spent anything. *)
           let description = str "description" in
           (* Boolean(stringValue(input.sessionID)): an empty
              sessionID is not a continuation *)
           let continuation =
             match str "sessionID" with Some id -> id <> "" | None -> false
           in
           let child_id =
             match json_string metadata "sessionID" with
             | Some _ as v -> v
             | None -> (
                 match json_string metadata "sessionId" with
                 | Some _ as v -> v
                 | None ->
                     if status = "error" then None else str "sessionID")
           in
           let running =
             status = "running"
             ||
             match child_id with
             | Some id -> List.mem id subagent_running
             | None -> false
           in
           let icon =
             if running then "│"
             else if continuation then "↳"
             else if status = "completed" then "✓"
             else "│"
           in
           let agent =
             match str "agent" with
             | Some _ as v -> v
             | None -> str "subagent_type"
           in
           let model = subagent_model_label (str "model") model_names in
           let cost =
             match child_id with
             | Some id -> (
                 match List.assoc_opt id subagent_costs with
                 | Some cost when Float.is_finite cost && cost > 0. ->
                     Some (Tui_util.money cost)
                 | _ -> None)
             | None -> None
           in
           row ~icon ~pending:"Delegating…"
             ~complete:
               (match description with Some d -> d <> "" | None -> false)
             ~spinner:running ~suppress_error:running
             (* InlineTool fg: Subagent always passes onClick, so
                the row takes text.base under the pointer; the
                permission warning and a shown failure outrank
                it, a running child's hidden error does not.  The
                span naming the child is the hover gate. *)
             ?row_fg:
               (if
                  (not permission)
                  && not (failed && not running)
                  &&
                  match child_id with
                  | Some child when child <> "" ->
                      hovered_key = Some ("subagent:" ^ child)
                  | _ -> false
                then Some theme.Tui_theme.text_base
                else None)
             (Printf.sprintf "%s — %s%s%s"
                (if continuation then "Continue subagent"
                 else titlecase (Option.value agent ~default:"General")
                      ^ " Subagent")
                (Option.value description ~default:"Subagent")
                (match model with
                 | Some model -> " \u{00b7} " ^ model
                 | None -> "")
                (match cost with
                 | Some cost -> " \u{00b7} " ^ cost
                 | None -> ""))
       | "execute" ->
           (* Execute: the row, one summary row per inner call from
              metadata.toolCalls, then one block per change in
              metadata.files (live from progress while running,
              final from the settled metadata). *)
           let has_error =
             status = "error"
             || List.assoc_opt "error" metadata = Some (Message.Bool true)
           in
           let icon =
             if has_error then "✗"
             else if status = "completed" then "✓"
             else "│"
           in
           let calls =
             match List.assoc_opt "toolCalls" metadata with
             | Some (Message.Array items) ->
                 filter_map_tail
                   (function
                     | Message.Object fields -> (
                         match
                           ( json_string fields "tool",
                             json_string fields "status" )
                         with
                         | Some tool,
                           Some
                             (("running" | "completed" | "error"
                              | "interrupted") as call_status) ->
                             let call_input =
                               match List.assoc_opt "input" fields with
                               | Some (Message.Object input) -> input
                               | _ -> []
                             in
                             let args =
                               (* Object.entries order *)
                               Json.js_entries call_input
                               |> filter_map_tail
                                    (fun (key, value) ->
                                      match value with
                                      | Message.String v -> Some (key, v)
                                      | Message.Int i ->
                                          Some (key, string_of_int i)
                                      | Message.Float f ->
                                          Some (key, Json.js_number_text f)
                                      | Message.Bool b ->
                                          Some (key, string_of_bool b)
                                      | _ -> None)
                             in
                             Some
                               ( tool,
                                 fit_execute_call_summary tool args
                                   (max 1 (width - 5)),
                                 call_status,
                                 call_input )
                         | _ -> None)
                     | _ -> None)
                   items
             | _ -> []
           in
           let call_rows =
             calls
             |> mapi_tail (fun index (tool, summary, call_status, call_input) ->
                    let expanded =
                      List.mem (tool_execute_key part_id index)
                        expanded_keys
                    in
                    (* ExecuteCallView color(): error, then hover
                       (text.base; the signal only sets on an
                       expandable call, input non-empty), then
                       expanded/interrupted decrease(muted) *)
                    let fg =
                      if call_status = "error" then
                        theme.Tui_theme.text_feedback_error.base
                      else if
                        call_input <> []
                        && hovered_key
                           = Some (tool_execute_key part_id index)
                      then theme.Tui_theme.text_base
                      else if expanded || call_status = "interrupted" then
                        Tui_theme.decrease theme
                          theme.Tui_theme.text_muted 1
                      else theme.Tui_theme.text_muted
                    in
                    let row_line =
                      "   "
                      ^ styled ~color fg
                          ((if call_status = "error" then "✗" else "›")
                          ^ " "
                          ^ Tui.truncate (max 1 (width - 5))
                              (if expanded then tool else summary))
                    in
                    if not expanded then [ row_line ]
                    else
                      (* details: left rule, "key: value" rows,
                         non-string values pretty JSON *)
                      let border_fg =
                        Tui_theme.decrease theme
                          theme.Tui_theme.text_muted 1
                      in
                      row_line
                      :: concat_map_tail
                           (fun (key, value) ->
                             let value =
                               match value with
                               | Message.String text -> text
                               | other ->
                                   Json.to_string_pretty
                                     (message_json_to_json other)
                             in
                             let head = key ^ ": " in
                             detail_value_lines ~color ~theme
                               ~width:
                                 (max 1
                                    (width - 5 - Tui.text_width head))
                               value
                             |> mapi_tail (fun i line ->
                                    "   "
                                    ^ styled ~color border_fg "┃"
                                    ^ " "
                                    ^ (if i = 0 then
                                         styled ~color
                                           theme.Tui_theme.text_muted head
                                       else
                                         String.make
                                           (Tui.text_width head) ' ')
                                    ^ line))
                           (Json.js_entries call_input))
             |> concat_tail
           in
           let changes =
             match List.assoc_opt "files" metadata with
             | Some (Message.Array items) ->
                 filter_map_tail
                   (function
                     | Message.Object fields -> (
                         match
                           ( json_string fields "file",
                             json_string fields "status" )
                         with
                         | Some file,
                           Some (("added" | "deleted" | "modified") as st)
                           when file <> "" ->
                             Some
                               ( file,
                                 st,
                                 Option.value
                                   (json_string fields "patch")
                                   ~default:"",
                                 json_number fields "additions",
                                 json_number fields "deletions" )
                         | _ -> None)
                     | _ -> None)
                   items
             | _ -> []
           in
           let file_blocks =
             changes
             |> concat_map_tail (fun (file, st, patch, additions, deletions) ->
                    let label =
                      match st with
                      | "added" -> "# Created"
                      | "deleted" -> "# Deleted"
                      | _ -> "← Patched"
                    in
                    let body =
                      if st <> "deleted" && contains patch "@@" then
                        diff_lines ~color ~theme ~view:diff_view ~wrap:diff_wrap
                          ~width:(max 1 (width - 7)) patch
                        |> map_tail (fun l ->
                               (String.make (max 0 (width - 5)) ' ', l))
                      else
                        change_counts_body ~color ~theme
                          (Option.value additions ~default:0.)
                          (Option.value deletions ~default:0.)
                    in
                    "" :: block_tool_lines ~color ~theme ~width
                            ~header_path:
                              (label, format_path (Some file))
                            body)
           in
           (* Execute: a runtime error previews its output, collapsed
              to 4 lines, under a ↳ marker *)
           let output_preview =
             let out =
               normalize_line_endings (Tui_util.strip_ansi (js_trim output))
             in
             if out = "" || not has_error then []
             else
               let preview, _overflow =
                 Tui_util.collapse_tool_output out 4
                   (4 * max 20 (width - 6))
               in
               (* the preview box is paddingLeft 3 and each
                  <text> is the ↳/two-space prefix plus the line,
                  word-wrapping at width - 3 with continuation
                  rows flush at the padding, no hanging indent *)
               String.split_on_char '\n' preview
               |> mapi_tail (fun i line -> (i, line))
               |> concat_map_tail (fun (i, line) ->
                      wrap_plain (width - 3)
                        ((if i = 0 then "↳ " else "  ") ^ line)
                      |> map_tail (fun segment ->
                             "   "
                             ^ styled ~color
                                 theme.Tui_theme.text_feedback_error.base
                                 segment))
           in
           row ~icon ~pending:"execute" ~complete:true
             ~spinner:(status = "streaming" || status = "running")
             ?row_fg:
               (if has_error then
                  (* InlineTool fg: Execute's explicit color prop
                     (error.base on a runtime error) wins over
                     permission and hover alike *)
                  Some theme.Tui_theme.text_feedback_error.base
                else if
                  (not permission)
                  && hovered_key = Some ("execute-dialog:" ^ part_id)
                then
                  (* Execute always passes onClick (openDetails):
                     text.base under the pointer *)
                  Some theme.Tui_theme.text_base
                else None)
             "execute"
           |> fun rows ->
           append_tail rows
             (append_tail call_rows
                (append_tail output_preview file_blocks))
       | "todowrite" -> (
           let todos =
             match List.assoc_opt "todos" input with
             | Some (Message.Array items) ->
                 items
                 |> filter_map_tail (function
                      | Message.Object fields ->
                          (match json_string fields "content" with
                           | Some content when content <> "" ->
                               let status =
                                 match json_string fields "status" with
                                 | Some
                                     (("pending" | "in_progress"
                                      | "completed" | "cancelled") as st) ->
                                     st
                                 | _ -> "pending"
                               in
                               Some (content, status)
                           | _ -> None)
                      | _ -> None)
             | _ -> []
           in
           if status = "completed" && todos <> [] then
             (* util/todo.ts todoMarker *)
             let marker = function
               | "completed" -> "[✓]"
               | "in_progress" -> "[•]"
               | "cancelled" -> "[-]"
               | _ -> "[ ]"
             in
             (* component/todo-item.tsx: marker column flexShrink 0,
                content flexGrow wrapMode word; cancelled strikes
                the content only, not the marker *)
             block_tool_lines ~color ~theme ~width
              ~header_fg:
                (if permission then warning_fg
                 else theme.Tui_theme.text_muted)
              ~header:"# Todos"
               (todos
               |> concat_map_tail (fun (content, todo_status) ->
                      let fg =
                        match todo_status with
                        | "in_progress" ->
                            theme.Tui_theme.text_feedback_warning.base
                        | "cancelled" -> theme.Tui_theme.text_faint
                        | _ -> theme.Tui_theme.text_muted
                      in
                      let inner = max 1 (width - 1 - 4 - 4) in
                      wrap_plain inner content
                      |> mapi_tail (fun i line ->
                             let head =
                               if i = 0 then marker todo_status ^ " "
                               else "    "
                             in
                             ( head ^ line,
                               styled ~color fg head
                               ^ (let rendered = styled ~color fg line in
                                  if todo_status = "cancelled" then
                                    strikethrough ~color rendered
                                  else rendered) ))))
           else
             row ~icon:"⚙" ~pending:"Updating todos…"
               ~complete:(status = "completed" || status = "error")
               (if status = "error" then "Todo update failed"
                else "Cleared todos"))
       | "question" -> (
           (* Question: with metadata.answers, a "# Questions"
              block of muted question + base answer per item *)
           let questions =
             match List.assoc_opt "questions" input with
             | Some (Message.Array items) ->
                 filter_map_tail
                   (function
                     | Message.Object fields -> (
                         match json_string fields "question" with
                         | Some q when q <> "" -> Some q
                         | _ -> None)
                     | _ -> None)
                   items
             | _ -> []
           in
           let answers =
             match List.assoc_opt "answers" metadata with
             | Some (Message.Array items) ->
                 Some
                   (List.map
                      (function
                        | Message.Array values ->
                            List.filter_map
                              (function
                                | Message.String value -> Some value
                                | _ -> None)
                              values
                        | _ -> [])
                      items)
             | _ -> None
           in
           match answers with
           | Some answers ->
               let body =
                 questions
                 |> List.mapi (fun index question ->
                        let answer =
                          match List.nth_opt answers index with
                          | Some (_ :: _ as values) ->
                              String.concat ", " values
                          | _ -> "(no answer)"
                        in
                        (if index = 0 then [] else [ ("", "") ])
                        @ (wrap_plain (max 1 (width - 5)) question
                           |> map_tail (fun l ->
                                  ( l,
                                    styled ~color
                                      theme.Tui_theme.text_muted l )))
                        @ (wrap_plain (max 1 (width - 5)) answer
                           |> map_tail (fun l ->
                                  ( l,
                                    styled ~color
                                      theme.Tui_theme.text_base l ))))
                 |> concat_tail
               in
               block_tool_lines ~color ~theme ~width
                 ~header_fg:
                   (if permission then warning_fg
                    else theme.Tui_theme.text_muted)
                 ~header:"# Questions"
                 (append_tail body (block_error ()))
           | None ->
               let count = List.length questions in
               row ~icon:"→" ~pending:"Asking questions…"
                 ~complete:(count > 0)
                 (Printf.sprintf "Asked %d question%s" count
                    (if count <> 1 then "s" else "")))
       | "skill" ->
           let name =
             match json_string metadata "name" with
             | Some _ as v -> v
             | None -> str "id"
           in
           row ~icon:"→" ~pending:"Loading skill…"
             ~complete:(match name with Some n -> n <> "" | None -> false)
             (Printf.sprintf "Skill \"%s\"" (opt name))
       | _ ->
           (* GenericTool: summary tool [k=v, ...], pending is the
              tool name, spinner while streaming/running. *)
           let args =
             (* primitiveInputSummary: Object.entries order *)
             Json.js_entries input
             |> filter_map_tail (fun (key, value) ->
                    match value with
                    | Message.String s -> Some (key ^ "=" ^ s)
                    | Message.Int i -> Some (key ^ "=" ^ string_of_int i)
                    | Message.Float f ->
                        Some (key ^ "=" ^ Json.js_number_text f)
                    | Message.Bool b -> Some (key ^ "=" ^ string_of_bool b)
                    | _ -> None)
           in
           (* genericToolSummary: args collapse, tool name verbatim *)
           let summary =
             name
             ^ (match primitive_summary args with
                | "" -> ""
                | summary -> " " ^ summary)
           in
           (* GenericTool expandable (input entries or the
              JS-trimmed, ANSI-stripped output) is when it passes
              onClick; InlineTool fg then takes text.base under
              the pointer, below permission and a shown failure
              (a denied call still hovers, struck through) *)
           let expandable =
             input <> []
             || Tui_util.strip_ansi (js_trim output) <> ""
           in
           let rows =
             row
               ~icon:(if status = "error" then "✗" else "✓")
               ~pending:name ~complete:(status = "completed")
               ~spinner:(status = "streaming" || status = "running")
               ?row_fg:
                 (if
                    expandable && (not permission) && (not failed)
                    && hovered_key = Some (tool_details_key part_id)
                  then Some theme.Tui_theme.text_base
                  else None)
               summary
           in
           if not (List.mem (tool_details_key part_id) expanded_keys)
           then rows
           else
             (* GenericTool details: inputs then output, padding
                3 + icon width, key muted / value base; the output
                is stripAnsi(output.trim()) -- JS trim, so U+FEFF
                edges trim and U+0085 edges stay (cli-rs
                generic.rs Rust-trims, the reverse; TS is the
                shipped surface, par444) *)
             let shown_output =
               Tui_util.strip_ansi (js_trim output)
             in
             let detail_rows =
               (map_tail
                  (fun (key, value) ->
                    ( key,
                      match value with
                      | Message.String text -> text
                      | other ->
                          Json.to_string_pretty
                            (message_json_to_json other) ))
                  (Json.js_entries input)
               @
               if shown_output = "" then []
               else [ ("output", shown_output) ])
               |> concat_map_tail (fun (key, value) ->
                      let head = key ^ ": " in
                      detail_value_lines ~color ~theme
                        ~width:(max 1 (width - 5 - Tui.text_width head))
                        value
                      |> mapi_tail (fun i line ->
                             "     "
                             ^ (if i = 0 then
                                  styled ~color
                                    theme.Tui_theme.text_muted head
                                else
                                  String.make (Tui.text_width head) ' ')
                             ^ line))
             in
             append_tail rows detail_rows)
  | _ -> []

(* --- whole messages --- *)

let chip ~color ~theme ~label ~value =
  let accent =
    Tui_theme.hue_get theme.Tui_theme.hue.accent
      (match theme.Tui_theme.mode with Tui_theme.Light -> 300 | Dark -> 200)
  in
  Tui_theme.style ~enabled:color ~fg:theme.Tui_theme.background_raised_base
    ~bg:accent ~bold:true (" " ^ label ^ " ")
  ^ Tui_theme.style ~enabled:color ~fg:theme.Tui_theme.text_muted
      ~bg:
        (Tui_theme.decrease theme theme.Tui_theme.background_raised_base 1)
      (" " ^ value ^ " ")

(* find-view.tsx FindText over ui/link.tsx urlRanges: the user
   prompt's http(s) URLs render in markdown.link, underlined.
   The regex matches a lowercase http(s) scheme plus a run of
   non-JS-whitespace excluding angle brackets, quotes and
   backtick; trailing sentence punctuation/brackets strip (the
   JS class [),.;:!?\\]] escapes the ], so a trailing backslash
   itself stays in the href), and a match URL.canParse
   rejects is dropped whole -- scanning resumes
   after it, never inside it.  Applied per wrapped segment, so
   a URL split by the wrap only styles the part that still
   parses on its row. *)
let user_text_rendered ~color ~theme ~bg segment =
  let n = String.length segment in
  let plain text =
    Tui_theme.style ~enabled:color ~fg:theme.Tui_theme.text_base ~bg text
  in
  let link text =
    Tui_theme.style ~enabled:color ~fg:theme.Tui_theme.markdown.link ~bg
      ~underline:true text
  in
  let scheme_len_at i =
    if segment.[i] <> 'h' then 0
    else if i + 8 <= n && String.sub segment i 8 = "https://" then 8
    else if i + 7 <= n && String.sub segment i 7 = "http://" then 7
    else 0
  in
  let buf = Buffer.create (n + 64) in
  let pos = ref 0 in
  let i = ref 0 in
  while !i < n do
    let scheme = scheme_len_at !i in
    if scheme = 0 then incr i
    else begin
      let stop = ref (!i + scheme) in
      let scanning = ref true in
      while !scanning && !stop < n do
        let cp, len = decode_cp segment !stop in
        if
          is_js_space_cp cp || cp = Char.code '<' || cp = Char.code '>'
          || cp = Char.code '"' || cp = Char.code '\'' || cp = Char.code '`'
        then scanning := false
        else stop := !stop + len
      done;
      if !stop = !i + scheme then i := !stop
      else begin
        let href_end = ref !stop in
        while
          !href_end > !i
          && String.contains "),.;:!?]" segment.[!href_end - 1]
        do
          decr href_end
        done;
        let href = String.sub segment !i (!href_end - !i) in
        if parse_http_url href <> None then begin
          if !i > !pos then
            Buffer.add_string buf
              (plain (String.sub segment !pos (!i - !pos)));
          Buffer.add_string buf (link href);
          pos := !href_end
        end;
        i := !stop
      end
    end
  done;
  if !pos < n then
    Buffer.add_string buf (plain (String.sub segment !pos (n - !pos)));
  Buffer.contents buf

let user_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(agent_colors = []) ?(session_agent = "build") ?(new_designs = true)
    ?(pending = false) ?(hovered = false) ?find ~width (message : Message.t) =
  match message with
  | Message.User { base; text; files; skills; _ } ->
      (* UserMessage: files = deduplicateVisibleImages(files) --
         an inline image repeated with the same mime/name/
         description/mention text and payload chips once *)
      let files =
        let seen = ref [] in
        Option.value files ~default:[]
        |> List.filter (function
             | Message.Object fields ->
                 let mime =
                   Option.value (json_string fields "mime") ~default:""
                 in
                 let source_type =
                   match List.assoc_opt "source" fields with
                   | Some (Message.Object source) ->
                       json_string source "type"
                   | _ -> None
                 in
                 let mention =
                   match List.assoc_opt "mention" fields with
                   | Some (Message.Object mention) ->
                       json_string mention "text"
                   | _ -> None
                 in
                 if
                   starts_with "image/" mime
                   && source_type = Some "inline"
                   && (match mention with
                       | Some text -> text <> ""
                       | None -> false)
                 then
                   let key =
                     ( mime,
                       json_string fields "name",
                       json_string fields "description",
                       mention,
                       (match json_string fields "uri" with
                        | Some _ as uri -> uri
                        | None -> json_string fields "data") )
                   in
                   if List.mem key !seen then false
                   else begin
                     seen := key :: !seen;
                     true
                   end
                 else true
             | _ -> true)
      in
      let skills = Option.value skills ~default:[] in
      if js_trim text = "" && files = [] && skills = [] then []
      else
        (* UserMessage: the inner padded box deepens on hover
           (theme.decrease(background.raised)); the outer box and
           its left border keep the raised surface *)
        let bg =
          if hovered then
            Tui_theme.decrease theme
              theme.Tui_theme.background_raised_base 1
          else theme.Tui_theme.background_raised_base
        in
        let border_fg =
          if pending then theme.Tui_theme.border_base
          else
            agent_color_of theme ~new_designs ~agent_colors session_agent
        in
        let inner = max 1 (width - 1 - 4) in
        let line visible rendered =
          styled ~color border_fg "┃"
          ^ Tui_theme.style ~enabled:color ~bg
              ("  " ^ rendered
              ^ String.make (max 0 (inner - Tui.text_width visible)) ' '
              ^ "  ")
        in
        let text_lines =
          (* FindText renders the text as typed: a whitespace-only
             prompt beside chips still takes its rows *)
          if text = "" then []
          else
            (* FindText is a plain <text> column: leading
               indentation of the prompt as typed is kept
               (wrap_plain), not collapsed by word wrap *)
            wrap_plain inner text
            |> map_tail (fun l ->
                   line l (user_text_rendered ~color ~theme ~bg l))
            |> fun lines ->
            (* find-view.tsx FindText: prompt matches paint in
               place (part "message") *)
            match find with
            | Some find ->
                paint_find_lines ~color ~theme ~find
                  ~message_id:base.id ~part_id:"message" lines
            | None -> lines
        in
        (* UserMessage chips: a flexWrap row (gap 1) per group,
           paddingTop 1 above each group; chips pack side by side
           and wrap at the inner width *)
        let chip_rows chips =
          let rec pack rows cur cur_w = function
            | [] ->
                List.rev
                  (match cur with
                   | [] -> rows
                   | _ -> List.rev cur :: rows)
            | (visible, rendered) :: rest ->
                let w = Tui.text_width visible in
                if cur <> [] && cur_w + 1 + w > inner then
                  pack (List.rev cur :: rows) [ (visible, rendered) ] w rest
                else
                  pack rows ((visible, rendered) :: cur)
                    (if cur = [] then w else cur_w + 1 + w)
                    rest
          in
          pack [] [] 0 chips
          |> map_tail (fun row ->
                 line
                   (String.concat " " (map_tail fst row))
                   (String.concat " " (map_tail snd row)))
        in
        let skill_chips =
          (* UserMessage chips every skill entry; a missing name
             renders as an empty chip value, not no chip *)
          skills
          |> filter_map_tail (function
               | Message.Object fields ->
                   Some (Option.value (json_string fields "name") ~default:"")
               | _ -> None)
          |> map_tail (fun name ->
                 ( " skill  " ^ name ^ " ",
                   chip ~color ~theme ~label:"skill" ~value:name ))
          |> chip_rows
        in
        let file_chips =
          files
          |> filter_map_tail (function
               | Message.Object fields ->
                   let mime = Option.value (json_string fields "mime") ~default:"" in
                   let label =
                     if mime = "application/x-directory" then "dir" else "file"
                   in
                   let name =
                     match json_string fields "name" with
                     | Some _ as v -> v
                     | None -> (
                         (* file.name ?? (source.type === "uri"
                            ? source.uri : "attachment") *)
                         match List.assoc_opt "source" fields with
                         | Some (Message.Object source)
                           when json_string source "type" = Some "uri" ->
                             json_string source "uri"
                         | _ -> Some "attachment")
                   in
                   (* a uri source without a uri still chips, with
                      an empty value *)
                   Some (label, Option.value name ~default:"")
               | _ -> None)
          |> map_tail (fun (label, name) ->
                 ( " " ^ label ^ "  " ^ name ^ " ",
                   chip ~color ~theme ~label ~value:name ))
          |> chip_rows
        in
        let blank = line "" "" in
        let group rows = if rows = [] then [] else blank :: rows in
        blank
        :: append_tail text_lines
             (append_tail (group skill_chips)
                (append_tail (group file_chips) [ blank ]))
  | _ -> []

(* Copy affordance at the end of an assistant answer (user
   request, not in the original): a muted copy glyph that
   flips to a check after a click copies the message text. *)
type copy_icon = [ `Copy | `Check ]

(* messages/errors.rs message(): the message, or the whole
   structured error as pretty JSON when it is empty *)
let error_message_text (e : Message.error) =
  if e.message <> "" then e.message
  else
    let opt key value fields =
      match value with Some v -> (key, v) :: fields | None -> fields
    in
    Json.to_string_pretty
      (Json.Object
         (("type", Json.String e.type_)
          :: ("message", Json.String e.message)
          :: opt "status"
               (Option.map
                  (fun v -> Json.Number (string_of_int v))
                  e.status)
               (opt "response"
                  (Option.map
                     (fun body ->
                       Json.Object [ ("body", Json.String body) ])
                     e.response_body)
                  (opt "retryAfterMs"
                     (Option.map
                        (fun v -> Json.Number (string_of_int v))
                        e.retryAfterMs)
                     []))))

let assistant_footer_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(agent_colors = []) ?session_agent:_ ?(new_designs = true)
    ?model_name:_ ?(model_names = []) ?duration
    ?tokens_per_second ?copy_icon ?terminal_width ~width
    (message : Message.t) =
  (* AssistantFooter (routes/session/index.tsx): the model and
     duration segments gate on ctx.terminal.width, not the
     content width (ctx.width) the row wraps at -- with the
     sidebar open the content column can sit in [28, 36) on a
     wide terminal, where the original still shows both. *)
  let terminal_width = Option.value terminal_width ~default:width in
  match message with
  | Message.Assistant
      { base = msg_base; agent; model; error; retry; time_completed; _ } ->
      (* Footer::update + Context::model_name
         (routes/session/messages/footer.rs, list.rs) and
         limit_notice (messages/errors.rs) resolve the name from
         the message's own model in the catalog, never the
         currently selected model: switching models must not
         relabel earlier footers.  No catalog loaded yet (the
         original's models default to empty) still falls back to
         the message's own provider/id (footer) or bare id
         (limit notice) -- the caller's selected-model label,
         which may even read "<id> (unavailable)", never leaks
         into another message's footer. *)
      let catalog_name =
        List.find_map
          (fun (provider, id, name) ->
            if provider = model.providerID && id = model.id then
              Some name
            else None)
          model_names
      in
      let notice_model_name =
        Option.value catalog_name ~default:model.id
      in
      let interrupted =
        match error with
        | Some e -> e.message = "Step interrupted"
        | None -> false
      in
      let error_lines =
        match error with
        | Some e
          when not interrupted && retry = None
               && e.type_ = "provider.free-limit" ->
            (* FreeLimitNotice (routes/session/index.tsx): the
               retry-after is jittered on purpose, so no reset
               time is shown *)
            let muted = styled ~color theme.Tui_theme.text_muted in
            let base = styled ~color theme.Tui_theme.text_base in
            (* FreeLimitNotice is a paddingLeft 3 column; its
               plain <text> rows word-wrap at width - 3 *)
            let row text =
              wrap_styled (max 1 (width - 3)) text
              |> map_tail (fun segment -> "   " ^ segment)
            in
            append_tail
              (row (muted "You've used today's free messages."))
              (append_tail
                 (row
                    (muted "Upgrade to OpenCode Go \u{2192} "
                    ^ base "/connect"
                    ^ muted " \u{00b7} Switch model \u{2192} "
                    ^ base "/models"))
                 [ "" ])
        | Some e when not interrupted && retry = None -> (
            (* component/usage.tsx UsageLimitNotice: marginLeft 2,
               left SplitBorder, paddingLeft 1, paddingTop/Bottom
               1; title base, body muted word-wrapped with the
               model.list key in base, then each offered step's
               label and link. Console serves the opencode and
               opencode-go providers here (fromConsole); served
               excludes Go itself. *)
            match
              Tui_screens.limit_notice
                ~from_console:
                  (model.providerID = "opencode"
                  || model.providerID = "opencode-go")
                ~served:(model.providerID = "opencode")
                ~model_name:notice_model_name
                ~base_ms:
                  (Int64.to_float
                     (Option.value time_completed
                        ~default:msg_base.Message.time_created))
                e
            with
            | Some notice ->
                let muted = styled ~color theme.Tui_theme.text_muted in
                let base = styled ~color theme.Tui_theme.text_base in
                let border =
                  "  " ^ styled ~color theme.Tui_theme.border_base "┃"
                in
                let inner = max 1 (width - 4) in
                let rows text =
                  wrap_styled inner text
                  |> List.map (fun line -> border ^ " " ^ line)
                in
                let body =
                  muted notice.Tui_screens.notice_body
                  ^
                  match notice.notice_key with
                  | Some key -> " " ^ base key ^ muted " to continue."
                  | None -> ""
                in
                (border :: rows (base notice.notice_title))
                @ rows body
                @ List.concat_map
                    (fun (label, href) ->
                      (border :: rows (muted label)) @ rows (base href))
                    notice.notice_links
                @ [ border; "" ]
            | None ->
                (wrap (max 1 (width - 3))
                   ("Error: " ^ error_message_text e)
                |> map_tail (fun l ->
                       "   "
                       ^ styled ~color
                           theme.Tui_theme.text_feedback_error.base l))
                @ [ "" ])
        | _ -> []
      in
      let retry_lines =
        match retry with
        | Some retry ->
            let seconds =
              (* AssistantRetry: ceil((at - now) / 1000), floored
                 at 0 *)
              let remaining =
                Int64.sub retry.at (Message.now_ms ())
              in
              if remaining <= 0L then 0
              else
                Int64.to_int
                  (Int64.div (Int64.add remaining 999L) 1000L)
            in
            (wrap (max 1 (width - 3))
               (Printf.sprintf
                  "\u{26a0} %s \u{00b7} attempt %d \u{00b7} %s"
                  (if seconds > 0 then
                     Printf.sprintf "Retrying in %ds" seconds
                   else "Retry due")
                  retry.attempt retry.error.message)
            |> map_tail (fun l ->
                   "   "
                   ^ styled ~color
                       theme.Tui_theme.text_feedback_warning.base l))
            @ [ "" ]
        | None -> []
      in
      let agent_fg =
        if error <> None then theme.Tui_theme.text_muted
        else agent_color_of theme ~new_designs ~agent_colors agent
      in
      let model_label =
        Option.value catalog_name
          ~default:(model.providerID ^ "/" ^ model.id)
      in
      let muted = styled ~color theme.Tui_theme.text_muted in
      let footer =
        "   " ^ styled ~color agent_fg (titlecase agent)
        ^ (if terminal_width >= 28 then muted (" · " ^ model_label)
           else "")
        ^ (match duration with
           | Some d
             when d > 0 && (terminal_width < 28 || terminal_width >= 36) ->
               muted (" · " ^ duration_ms d)
           | _ -> "")
        ^ (match tokens_per_second with
           | Some value ->
               muted (" · " ^ Tui_util.js_to_fixed_1 value ^ " tok/s")
           | None -> "")
        ^ (if interrupted then muted " · interrupted" else "")
        ^ (match copy_icon with
           | Some `Copy -> muted " \u{29c9} \u{21a9}"
           | Some `Check ->
               styled ~color theme.Tui_theme.text_feedback_success.base
                 " \u{2713}"
               ^ muted " \u{21a9}"
           | None -> "")
      in
      append_tail (append_tail error_lines retry_lines)
        (wrap_styled (max 1 (width - 3))
           (String.sub footer 3 (String.length footer - 3))
        |> map_tail (fun l -> "   " ^ l))
  | _ -> []

(* util/locale.ts truncateWidth: ellipsis takes the last cell *)
let truncate_width width s =
  if width <= 0 then ""
  else if Tui.text_width s <= width then s
  else if width = 1 then "…"
  else Tui_util.take_width s (width - 1) ^ "…"

(* config session.thinking defaults to "hide"
   (routes/session/index.tsx thinkingMode) *)
let reasoning_group_key message_id index =
  message_id ^ ":" ^ string_of_int index

let message_lines_flat ?(color = true) ?(theme = Tui_theme.default)
    ?(thinking = Hide) ?(tps = true) ?(expanded_reasoning = false)
    ?(expanded_groups = []) ?(markdown = Rendered)
    ?(permission_tools = [])
    ?(compaction_fold = false) ?(compaction_expanded = true)
    ?(compaction_hovered = false) ?(notice_hovered = false)
    ?hovered_key
    ?(animations = not (Gc_policy.minimal_ui ())) ?(frame = 0)
    ?(agent_colors = []) ?(session_agent = "build") ?(new_designs = true)
    ?model_name
    ?duration ?tokens_per_second ?copy_icon ?diff_view ?diff_wrap
    ?(pending = false) ?find ?(subagent_costs = []) ?(model_names = [])
    ?(subagent_running = []) ?directory ?terminal_width ?session_label
    ?(session_link_targets = false) ?file_link
    ?(file_link_targets = false) ~width (message : Message.t) =
  match message with
  | Message.User { base; _ } ->
      user_lines ~color ~theme ~agent_colors ~session_agent ~new_designs
        ~pending ~hovered:(hovered_key = Some ("user:" ^ base.id)) ?find
        ~width message
  | Message.Assistant
      { content; base; time_completed; finish; error; retry; _ } ->
      let text_ordinal = ref 0 in
      let rec render index acc = function
        | [] -> concat_tail (List.rev acc)
        | Message.Reasoning _ :: _ as rest
          when thinking = Hide && not expanded_reasoning ->
            let rec take group = function
              | (Message.Reasoning _ as part) :: tail ->
                  take (part :: group) tail
              | tail -> (List.rev group, tail)
            in
            let group, tail = take [] rest in
            let expanded =
              List.mem (reasoning_group_key base.id index) expanded_groups
            in
            let lines =
              if expanded then
                concat_map_tail
                  (fun part ->
                    reasoning_part_lines ~color ~theme ~thinking
                      ~expanded:true ~markdown ~animations ~frame
                      ?message_completed:time_completed
                      ~message_created:base.time_created ~width part)
                  group
              else
                reasoning_group_lines ~color ~theme ~animations ~frame
                  ?message_completed:time_completed
                  ~message_created:base.time_created ~width group
            in
            render (index + List.length group) (lines :: acc) tail
        | Message.Text { text; _ } :: tail ->
            let part_id = "text:" ^ string_of_int !text_ordinal in
            incr text_ordinal;
            render (index + 1)
              (text_part_lines ~color ~theme ~mode:markdown ?find
                 ~message_id:base.id ~part_id ?session_label
                 ~session_link_targets ?file_link ~file_link_targets ~width
                 text
              :: acc)
              tail
        | (Message.Reasoning _ as part) :: tail ->
            render (index + 1)
              (reasoning_part_lines ~color ~theme ~thinking
                 ~expanded:expanded_reasoning ~markdown ~animations ~frame
                 ?message_completed:time_completed
                 ~message_created:base.time_created ~width part
              :: acc)
              tail
        | (Message.Tool { id; _ } as part) :: tail ->
            render (index + 1)
              (tool_part_lines ~color ~theme ~animations ~frame
                 ~permission:(List.mem id permission_tools) ?diff_view
                 ?diff_wrap ~subagent_costs ~model_names ~subagent_running
                 ?directory ~expanded_keys:expanded_groups ?hovered_key
                 ~width part
              :: acc)
              tail
        | Message.Compaction_part _ :: tail -> render (index + 1) acc tail
      in
      let parts = render 0 [] content in
      let duration =
        match (duration, time_completed) with
        | Some _ as d, _ -> d
        | None, Some completed ->
            Some
              (max 0
                 (Int64.to_int
                    (Int64.sub completed base.time_created)))
        | None, None -> None
      in
      (* rows.ts: footer row only for terminal steps
         (finish truthy and not tool-calls/unknown, or error)
         or retry; an empty finish is falsy, not terminal *)
      let terminal =
        error <> None
        || match finish with
           | Some ("tool-calls" | "unknown" | "") -> false
           | Some _ -> true
           | None -> false
      in
      if terminal || retry <> None then
        append_tail parts
          (append_tail
             (if parts = [] then [] else [ "" ])
             (assistant_footer_lines ~color ~theme ~agent_colors ~session_agent ~new_designs
                ?model_name ~model_names
                ?tokens_per_second:
                  (if tps then tokens_per_second else None)
                ?duration ?copy_icon ?terminal_width ~width message))
      else parts
  | Message.AgentSelected { agent; previous; _ } ->
      let text =
        match previous with
        (* SessionSwitchMessageV2: previous must be truthy, so an
           empty previous reads as no previous agent *)
        | Some prev when prev <> "" && prev <> agent ->
            Printf.sprintf "Switched agent from %s to %s" (titlecase prev)
              (titlecase agent)
        | _ -> "Switched agent to " ^ titlecase agent
      in
      (* SessionSwitchMessageV2: paddingLeft 3, the text word-wraps
         in that column *)
      wrap (max 1 (width - 3)) text
      |> map_tail (fun l ->
             "   " ^ styled ~color theme.Tui_theme.text_muted l)
  | Message.ModelSelected { model; previous; _ } ->
      (* util/model.ts switchLabel: the catalog display name when
         the model is known (variant in parentheses, "default"
         suppressed), else the provider/id/variant reference *)
      let to_ref (m : Message.model_ref) : Tui_util.model_ref =
        {
          provider_id = m.providerID;
          model_id = m.id;
          variant = m.variant;
        }
      in
      let text =
        Tui_util.switch_label ~models:model_names
          ?previous:(Option.map to_ref previous) (to_ref model)
      in
      wrap (max 1 (width - 3)) text
      |> map_tail (fun l ->
             "   " ^ styled ~color theme.Tui_theme.text_muted l)
  | Message.System { description; _ } ->
      let text = Option.value description ~default:"Instructions updated" in
      inline_tool_row ~color ~theme ~width ~icon:"◈" ~pending:"Notice"
        ~complete:true text
  | Message.Synthetic { base; description; _ } ->
      (* SessionNoticeMessageV2: background completions render
         "↳ Shell finished · <command>" (info; error red,
         cancelled warning), other synthetics the Notice row. *)
      let metadata = Option.value base.Message.metadata ~default:[] in
      let meta key =
        match List.assoc_opt key metadata with
        | Some (Message.String value) -> Some value
        | _ -> None
      in
      let text = Option.value description ~default:"" in
      (match meta "source" with
       | Some (("subagent" | "shell" | "codemode") as source) ->
           let state = meta "state" in
           let actor =
             match source with
             | "shell" -> "Shell"
             | "codemode" -> "Script"
             | _ -> titlecase (Option.value (meta "agent") ~default:"Subagent")
           in
           let status =
             match state with
             | Some "completed" -> "finished"
             | Some "error" -> "failed"
             | Some other -> other
             | None -> "finished"
           in
           (* SessionNoticeMessageV2 heading for every completion
              source: "↳ Actor finished" when completed, else
              "! Actor <status>" (a missing state reads finished
              but still takes "!") *)
           let heading =
             (if state = Some "completed" then "↳ " else "! ")
             ^ actor ^ " " ^ status
           in
           let description =
             match source with
             | "codemode" -> Option.value (meta "jobID") ~default:""
             | "shell" -> js_trim (collapse_whitespace text)
             | _ -> text
           in
           (* suffix is unconditional: Locale.truncateWidth of
              separator ^ description, even when empty *)
           let suffix =
             truncate_width
               (max 0 (width - 3 - Tui.text_width heading))
               (" · " ^ description)
           in
           (* SessionNoticeMessageV2 color(): error and cancelled
              outrank the hover; the heading takes text.base
              under the pointer only with a childID to navigate
              to (onMouseOver sets hover only then, so a shell /
              codemode notice never hovers), else info.  The
              muted suffix never hovers. *)
           let fg =
             match state with
             | Some "error" -> theme.Tui_theme.text_feedback_error.base
             | Some "cancelled" -> theme.Tui_theme.text_feedback_warning.base
             | _
               when notice_hovered && source = "subagent"
                    && (match meta "childID" with
                        | Some child -> child <> ""
                        | None -> false) ->
                 theme.Tui_theme.text_base
             | _ -> theme.Tui_theme.text_feedback_info.base
           in
           [
             "   " ^ styled ~color fg heading
             ^ styled ~color theme.Tui_theme.text_muted suffix;
           ]
       | _ ->
           (* SessionNoticeMessageV2 fallback row renders even
              with empty text *)
           inline_tool_row ~color ~theme ~width
             ~icon:(if meta "source" = Some "goal" then "◎" else "◈")
             ~pending:"Notice" ~complete:true text)
  | Message.Idle { error; _ } -> (
      match error with
      | Some e ->
          wrap (max 1 (width - 3)) ("Error: " ^ error_message_text e)
          |> map_tail (fun l ->
                 "   "
                 ^ styled ~color theme.Tui_theme.text_feedback_error.base
                     l)
      | None -> [])
  | Message.LocationSwitched { location; _ } ->
      (* SessionSwitchMessageV2 location branch: paddingLeft 3,
         muted arrow label, info-colored directory, word-wrapped
         in the padded column *)
      wrap_styled (max 1 (width - 3))
        (styled ~color theme.Tui_theme.text_muted
           "\xe2\x86\xb3 Moved to "
        ^ styled ~color theme.Tui_theme.text_feedback_info.base
            location.directory)
      |> map_tail (fun l -> "   " ^ l)
  | Message.Skill { name; _ } ->
      (* SessionSkillMessage: InlineToolRow icon ->, muted *)
      inline_tool_row ~color ~theme ~width ~icon:"\xe2\x86\x92" ~pending:"Skill"
        ~complete:true ("Skill " ^ name)
  | Message.Shell { base; command; status; exit; output; shellID; _ } ->
      (* ShellMessage -> ShellDisplay: command block, output
         collapsed, status error line; while running the output
         polls live by shell ID like the tool part *)
      let shell_expanded =
        List.mem ("shellmsg " ^ base.id) expanded_groups
      in
      let live_running, live_output, live_earlier =
        if status = "running" && shellID <> "" then
          shell_live_output ~shell_id:shellID ~background:false
            ~expanded:shell_expanded
        else (false, None, 0)
      in
      let running = status = "running" || live_running in
      let error =
        if status = "killed" then Some (I18n.tr "Command cancelled")
        else if status = "timeout" then Some "Command timed out"
        else
          match exit with
          | Some code when code <> 0. ->
              Some
                (Printf.sprintf "Command exited with code %s"
                   (Json.js_number_text code))
          | _ -> None
      in
      let shown =
        normalize_line_endings ((if running then "" else "$ ") ^ command)
      in
      let writing = command = "" in
      let out =
        normalize_line_endings
          (Tui_util.strip_ansi
             (js_trim
                (match live_output with
                 | Some live -> live
                 | None -> (
                     match output with Some o -> o.output | None -> ""))))
      in
      (* ShellMessage -> ShellDisplay: always expandable (it
         carries a shell ID); clicking toggles the full
         command/output, word-wrapped, like the shell tool *)
      let collapsed_input, collapsed_output, _overflow =
        if shell_expanded then (shown, out, false)
        else
          Tui_util.collapse_shell_output shown out 10
            (10 * max 20 (width - 8 - if running then 2 else 0))
      in
      let collapsed_output =
        if shell_expanded then collapsed_output
        else fix_earlier_label live_earlier collapsed_output
      in
      let command_lines =
        if writing then
          [
            ( "Writing command\u{2026}",
              if running then
                spinner_line ~color ~theme ~animations ~frame
                  ~fg:theme.Tui_theme.text_base "Writing command\u{2026}"
              else
                styled ~color theme.Tui_theme.text_muted
                  "Writing command\u{2026}" );
          ]
        else
          (if shell_expanded then
             wrap (max 1 (width - if running then 7 else 5))
               collapsed_input
           else
             char_wrap (max 1 (width - if running then 7 else 5))
               collapsed_input)
          |> filteri_tail (fun i _ -> shell_expanded || i < 2)
          |> mapi_tail (fun i l ->
                 ( l,
                   if running && i = 0 then
                     spinner_line ~color ~theme ~animations ~frame
                       ~fg:theme.Tui_theme.text_base l
                   else styled ~color theme.Tui_theme.text_base l ))
      in
      let output_lines =
        if writing || collapsed_output = "" then []
        else
          ("", "")
          :: (wrap_plain (width - 5) collapsed_output
              |> plain_body ~color ~theme ~fg:theme.Tui_theme.text_muted)
      in
      let error_lines =
        match error with
        | None -> []
        | Some message ->
            ("", "")
            :: plain_body ~color ~theme
                 ~fg:theme.Tui_theme.text_feedback_error.base
                 (wrap (max 1 (width - 5)) message)
      in
      block_tool_lines ~color ~theme ~width
        ~hovered:(hovered_key = Some ("shellmsg " ^ base.id))
        (append_tail (append_tail command_lines output_lines) error_lines)
  | Message.Compaction { base; status; _ } ->
      (* CompactionMessage: centered divider with label, usage,
         then the summary markdown (paddingLeft 3) *)
      let cancelled, failed, label, summary, tokens =
        match status with
        | Message.Compaction_running { summary } ->
            (false, false, "Compaction", summary, None)
        | Message.Compaction_completed
            { summary; tokens; native_messages; _ } ->
            ( false,
              false,
              (if native_messages <> None then "Provider compaction"
               else "Compaction"),
              summary,
              tokens )
        | Message.Compaction_failed { error; tokens; _ } ->
            let cancelled = error.type_ = "aborted" in
            ( cancelled,
              not cancelled,
              "Compaction",
              (if cancelled then "" else error.message),
              tokens )
      in
      (* cxu save mode: the divider names the cheap model that
         actually summarized; non-save compactions render
         exactly as the original. *)
      let save_model =
        match status with
        | Message.Compaction_completed _ -> (
            match
              Option.bind base.metadata (List.assoc_opt "saveModel")
            with
            | Some (Message.String model) when model <> "" ->
                " \u{00b7} $ " ^ model
            | _ -> "")
        | _ -> ""
      in
      let usage =
        match (status, tokens) with
        | Message.Compaction_running _, _ | _, None -> ""
        | _, Some tokens ->
            let input =
              tokens.Message.input +. tokens.cache_read
              +. tokens.cache_write
            in
            let output = tokens.output +. tokens.reasoning in
            if input +. output <= 0. then ""
            else
              Printf.sprintf " \u{00b7} %s in \u{00b7} %s out"
                (Tui_util.locale_number input)
                (Tui_util.locale_number output)
      in
      (* compaction_fold experiment (routes/session
         CompactionMessage): only a finished summary folds;
         +/- marks the disclosure, a running one streams and a
         failure shows its error. *)
      let foldable =
        compaction_fold
        &&
        match status with
        | Message.Compaction_completed { summary; _ } ->
            js_trim summary <> ""
        | _ -> false
      in
      let icon =
        if foldable then if compaction_expanded then "− " else "+ "
        else
          match status with
          | Message.Compaction_running _ ->
              (* spinner frames unless animations are off (⋯) *)
              (if animations then spinner_frame frame else "⋯") ^ " "
          | Message.Compaction_failed _ when failed -> "✗ "
          | _ -> ""
      in
      (* CompactionMessage matches(): a folded summary holding
         Find matches badges them on the divider ("· N match"
         on the find-match background); expanded shows none. *)
      let find_matches =
        if foldable && not compaction_expanded then
          match find with
          | Some find ->
              Option.value (List.assoc_opt base.id find.fv_counts)
                ~default:0
          | None -> 0
        else 0
      in
      let badge =
        if find_matches = 0 then ""
        else
          Printf.sprintf "%d %s" find_matches
            (if find_matches = 1 then "match" else "matches")
      in
      let center =
        " " ^ icon ^ label
        ^ (if cancelled then " \u{00b7} cancelled" else "")
        ^ save_model ^ usage
        ^ (if badge = "" then "" else " \u{00b7} " ^ badge)
        ^ " "
      in
      let fg =
        if failed then theme.Tui_theme.text_feedback_error.base
        else theme.Tui_theme.text_muted
      in
      (* CompactionMessage labelColor: a foldable divider under
         the pointer takes text.base for its +/-, label, usage
         and match badge; the rules and the cancelled segment
         keep color(), and a non-foldable divider never hovers *)
      let label_fg =
        if foldable && compaction_hovered then theme.Tui_theme.text_base
        else fg
      in
      let side = max 0 ((width - Tui.text_width center) / 2) in
      let rule n = String.concat "" (List.init n (fun _ -> "─")) in
      let divider =
        if label_fg = fg then
          (* resting paint is one run, as before *)
          if badge = "" then
            styled ~color fg
              (rule side ^ center
              ^ rule (max 0 (width - side - Tui.text_width center)))
          else
            let prefix =
              " " ^ icon ^ label
              ^ (if cancelled then " \u{00b7} cancelled" else "")
              ^ save_model ^ usage ^ " \u{00b7} "
            in
            styled ~color fg (rule side ^ prefix)
            ^ Tui_theme.style ~enabled:color ~fg
                ~bg:theme.Tui_theme.find_background_match badge
            ^ styled ~color fg
                (" "
                ^ rule (max 0 (width - side - Tui.text_width center)))
        else
          styled ~color fg (rule side)
          ^ styled ~color label_fg (" " ^ icon ^ label)
          ^ styled ~color fg
              (if cancelled then " \u{00b7} cancelled" else "")
          ^ styled ~color label_fg (save_model ^ usage)
          ^ (if badge = "" then ""
             else
               styled ~color label_fg " \u{00b7} "
               ^ Tui_theme.style ~enabled:color ~fg:label_fg
                   ~bg:theme.Tui_theme.find_background_match badge)
          ^ styled ~color fg
              (" "
              ^ rule (max 0 (width - side - Tui.text_width center)))
      in
      let summary = js_trim summary in
      if summary = "" || (foldable && not compaction_expanded) then
        [ divider ]
      else
        let body =
          divider :: ""
          :: indent3
               (* CompactionBody conceal follows markdownMode *)
               (markdown_lines ~color ~theme ~mode:markdown ?session_label
                  ~session_link_targets ?file_link ~file_link_targets
                  ~width:(max 1 (width - 3)) summary
               |> fun lines ->
               match find with
               | Some find ->
                   paint_find_lines ~color ~theme ~find
                     ~message_id:base.id ~part_id:"message" lines
               | None -> lines)
        in
        (* Copy affordance at the summary's end, same glyph row
           as an assistant answer's footer (user request
           2026-12-31: the compaction summary lacked it). Only a
           finished summary carries it -- a running one is still
           streaming, a folded one shows no body to end, and a
           failure's error text is not a summary. *)
        match (status, copy_icon) with
        | Message.Compaction_completed _, Some icon ->
            let muted = styled ~color theme.Tui_theme.text_muted in
            let row =
              "   "
              ^
              match icon with
              | `Copy -> muted "\u{29c9} \u{21a9}"
              | `Check ->
                  styled ~color
                    theme.Tui_theme.text_feedback_success.base
                    "\u{2713}"
                  ^ muted " \u{21a9}"
            in
            append_tail body [ ""; row ]
        | _ -> body

(* routes/session/index.tsx RevertMessage: staged-revert block
   after the visible rows -- marginTop 1, left SplitBorder in
   background.raised, raised panel padded 1/2, reverted user
   count, changed files (statusLabel A/M/D, FilePath, +add/-del),
   redo hint. [files] is (file, status, additions, deletions). *)
let revert_message_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(redo_key = "ctrl+x r") ?(hovered = false) ~width ~count ~files () =
  (* RevertMessage: the padded panel deepens on hover
     (theme.decrease(background.raised)); the left border keeps
     background.raised *)
  let raised = theme.Tui_theme.background_raised_base in
  let bg =
    if hovered then Tui_theme.decrease theme raised 1 else raised
  in
  let muted = theme.Tui_theme.text_muted in
  let inner = max 1 (width - 1 - 4) in
  let line visible rendered =
    styled ~color raised "┃"
    ^ Tui_theme.style ~enabled:color ~bg
        ("  " ^ rendered
        ^ String.make (max 0 (inner - Tui.text_width visible)) ' ' ^ "  ")
  in
  let blank = line "" "" in
  let count_text =
    Printf.sprintf "%d message%s reverted" count
      (if count = 1 then "" else "s")
  in
  let file_lines =
    match files with
    | [] -> []
    | _ ->
        blank
        :: (files
           |> map_tail (fun (file, status, additions, deletions) ->
                  let label =
                    match status with
                    | "added" -> "A"
                    | "deleted" -> "D"
                    | _ -> "M"
                  in
                  let add_text =
                    if additions > 0 then
                      Printf.sprintf "+%d" additions
                    else ""
                  in
                  let del_text =
                    if deletions > 0 then
                      Printf.sprintf "-%d" deletions
                    else ""
                  in
                  let max_path =
                    max 2
                      (width - 7
                      - (if additions > 0 then
                           String.length add_text + 1
                         else 0)
                      - if deletions > 0 then String.length del_text + 1
                        else 0)
                  in
                  let path =
                    Tui_util.truncate_file_path file max_path
                  in
                  let visible =
                    label ^ " " ^ path
                    ^ (if add_text = "" then "" else " " ^ add_text)
                    ^ if del_text = "" then "" else " " ^ del_text
                  in
                  let rendered =
                    styled ~color muted label ^ " "
                    ^ styled ~color theme.Tui_theme.text_base path
                    ^ (if add_text = "" then ""
                       else
                         " "
                         ^ styled ~color
                             theme.Tui_theme.diff.text_added add_text)
                    ^ if del_text = "" then ""
                      else
                        " "
                        ^ styled ~color
                            theme.Tui_theme.diff.text_removed del_text
                  in
                  line visible rendered))
        @ [ blank ]
  in
  let redo_visible = redo_key ^ " or /redo to restore" in
  "" :: blank
  :: line count_text (styled ~color muted count_text)
  :: append_tail file_lines
       [
         line redo_visible
           (styled ~color theme.Tui_theme.text_base redo_key
           ^ styled ~color muted " or /redo to restore");
         blank;
       ]

(* Reasoning group keys in transcript order (group-view.tsx
   disclosure ids): one per consecutive reasoning run, merging
   runs that continue across an assistant-message boundary with
   nothing between them (grouping/session.ts adjacent thoughts). *)
let reasoning_group_keys messages =
  let keys = ref [] in
  let prev_open = ref false in
  List.iter
    (fun message ->
      match message with
      | Message.Assistant { content; base; _ } ->
          List.iteri
            (fun index part ->
              match part with
              | Message.Reasoning { text; _ } ->
                  if reasoning_content text = "" then ()
                  else if not !prev_open then begin
                    keys := reasoning_group_key base.id index :: !keys;
                    prev_open := true
                  end
              | _ -> prev_open := false)
            content
      | _ -> prev_open := false)
    messages;
  List.rev !keys

(* --- transcript grouping / verbosity projection
   (routes/session/grouping/session.ts + group-view.tsx +
   activity-summary.ts + rows.ts reduceSessionRows) ---
   Entries flatten across messages: adjacent reasoning groups,
   exploration tools (read/glob/grep/webfetch/websearch) group,
   instruction loads group, and low verbosity wraps every run of
   tools/thoughts/instructions in one activity summary. Text and
   question tools always stand alone and close the run. *)

type group_kind = GActivity | GReasoning | GExploration | GInstructions

type transcript_entry = {
  te_message : Message.t;
  te_part_index : int;
  te_part : Message.assistant_content option;
  te_footer : bool;
  (* rows.ts turn-usage row: the turn's assistant steps plus
     the previous turn's last cache usage (read, model) *)
  te_turn_usage :
    (Message.t list * (float * Message.model_ref) option) option;
}

type transcript_node =
  | TEntry of transcript_entry
  | TGroup of {
      kind : group_kind;
      children : transcript_node list;
      completed : bool;
      key : string;
    }

let exploration_tool name =
  match String.lowercase_ascii name with
  | "read" | "glob" | "grep" | "webfetch" | "websearch" -> true
  | _ -> false

(* grouping/session.ts instructionPaths: synthetic message
   metadata.instruction.paths *)
let instruction_paths_of_message = function
  | Message.Synthetic { base; _ } -> (
      match base.Message.metadata with
      | Some metadata -> (
          match List.assoc_opt "instruction" metadata with
          | Some (Message.Object fields) -> (
              match List.assoc_opt "paths" fields with
              | Some (Message.Array items) ->
                  filter_map_tail
                    (function Message.String path -> Some path | _ -> None)
                    items
              | _ -> [])
          | _ -> [])
      | None -> [])
  | _ -> []

let part_group_path ~verbosity (part : Message.assistant_content) =
  match part with
  | Message.Text _ | Message.Compaction_part _ -> []
  | Message.Tool { name; _ }
    when String.lowercase_ascii name = "question" ->
      []
  | Message.Reasoning _ ->
      if verbosity = Low then [ GActivity; GReasoning ] else [ GReasoning ]
  | Message.Tool { name; _ } when exploration_tool name ->
      if verbosity = Low then [ GActivity; GExploration ]
      else [ GExploration ]
  | Message.Tool _ -> if verbosity = Low then [ GActivity ] else []


(* routes/session/rows.ts cacheReuseDrop: fewer cached tokens
   than the previous step of the same model (provider/id/variant)
   is a likely cache bust; OpenAI reads moving between one and
   two 1,024-token buckets are not a material loss. *)
let cache_reuse_drop previous current =
  match previous with
  | None -> None
  | Some (previous_read, (previous_model : Message.model_ref)) ->
      let current_read, (current_model : Message.model_ref) = current in
      if
        previous_model.providerID <> current_model.providerID
        || previous_model.id <> current_model.id
        || previous_model.variant <> current_model.variant
      then None
      else
        let drop = previous_read -. current_read in
        if
          current_model.providerID = "openai" && drop >= 1024.
          && drop <= 2048.
        then None
        else if drop > 0. then Some drop
        else None

(* Number.toLocaleString (en-US) for token counts: thousands
   separators, up to 3 fraction digits (half-expand, trailing
   zeros dropped), NaN/Infinity glyphs, -0 keeps its sign.
   Intl rounds the exact binary value: pre-scaling by 1000 in
   double flipped near-tie values (2.6755 is below the tie and
   prints 2.675, not 2.676; the double under 0.0005 prints 0),
   corrupted the fraction once the scaled value passed 2^53
   (1e15 + 0.5 printed .512), and overflowed to "inf" past
   ~1.8e305.  Below 2^52 the scaled rounding is exact integer
   arithmetic on the mantissa (m * 1000 fits Int64, shifted by
   the exponent with a half-expand remainder); at and above
   2^52 the value is already an integer and %.0f prints its
   exact digits. *)
let locale_int value =
  if Float.is_nan value then "NaN"
  else if value = Float.infinity then "\u{221e}"
  else if value = Float.neg_infinity then "-\u{221e}"
  else
    let sign =
      if value < 0. || (value = 0. && Float.sign_bit value) then "-"
      else ""
    in
    let magnitude = abs_float value in
    let digits, fraction =
      if magnitude >= 4503599627370496. (* 2^52 *) then
        (Printf.sprintf "%.0f" magnitude, 0)
      else if magnitude = 0. then ("0", 0)
      else
        let mantissa, exponent = Float.frexp magnitude in
        let scaled_mantissa =
          Int64.mul
            (Int64.of_float (mantissa *. 9007199254740992.))
            1000L
        in
        let shift = 53 - exponent in
        let scaled =
          if shift >= 64 then 0L
          else
            let quotient =
              Int64.shift_right_logical scaled_mantissa shift
            in
            let remainder =
              Int64.sub scaled_mantissa
                (Int64.shift_left quotient shift)
            in
            let half = Int64.shift_left 1L (shift - 1) in
            if remainder >= half then Int64.succ quotient else quotient
        in
        ( Int64.to_string (Int64.div scaled 1000L),
          Int64.to_int (Int64.rem scaled 1000L) )
    in
    let length = String.length digits in
    let buf = Buffer.create (length + (length / 3) + 5) in
    Buffer.add_string buf sign;
    String.iteri
      (fun index char ->
        if index > 0 && (length - index) mod 3 = 0 then
          Buffer.add_char buf ',';
        Buffer.add_char buf char)
      digits;
    if fraction > 0 then begin
      let text = Printf.sprintf "%03d" fraction in
      let rec trim_end i =
        if i > 0 && text.[i - 1] = '0' then trim_end (i - 1) else i
      in
      Buffer.add_char buf '.';
      Buffer.add_substring buf text 0 (trim_end 3)
    end;
    Buffer.contents buf

let turn_usage_key first_message_id = "turn-usage:" ^ first_message_id

(* The disclosure key of a turn-usage entry: keyed by the turn's
   first step, while the entry itself rides the chunk of the
   message that flushed the turn (the idle marker, or the
   terminal step in legacy history) -- the render cache must
   therefore find the hovered row by entry, not by key owner. *)
let turn_usage_entry_key entry =
  match entry.te_turn_usage with
  | Some (steps, _) ->
      Some
        (turn_usage_key
           (match steps with
            | first :: _ -> Message.id first
            | [] -> Message.id entry.te_message))
  | None -> None

(* routes/session/index.tsx turnTokenToolSummary *)
let turn_token_tool_summary (part : Message.assistant_content) =
  match part with
  | Message.Tool { state; _ } -> (
      match state with
      | Message.Streaming { input } -> input
      | _ ->
          let input = tool_input state in
          let primitive = function
            | Message.String value -> Some value
            | Message.Int value -> Some (string_of_int value)
            | Message.Float value -> Some (Json.js_number_text value)
            | Message.Bool value -> Some (string_of_bool value)
            | _ -> None
          in
          let entries =
            (* Object.entries(data) order *)
            List.filter_map
              (fun (key, value) ->
                Option.map (fun text -> (key, text)) (primitive value))
              (Json.js_entries input)
          in
          let primary_key =
            List.find_opt
              (fun key -> List.mem_assoc key input)
              [
                "command";
                "id";
                "pattern";
                "url";
                "query";
                "path";
                "description";
                "code";
              ]
          in
          let primary =
            match primary_key with
            | Some key -> List.assoc_opt key entries
            | None -> None
          in
          let details =
            entries
            |> List.filter (fun (key, _) -> Some key <> primary_key)
            |> List.map (fun (key, value) -> key ^ ": " ^ value)
          in
          (match primary with Some value -> [ value ] | None -> [])
          @ details
          |> List.filter (fun text -> text <> "")
          |> String.concat "  ")
  | _ -> ""

(* routes/session/index.tsx TurnTokenUsage: collapsed one-line
   summary (paddingLeft 3, "+/- Tokens: N steps - latest: X new
   - Y cached (Z%) - T total", cache-bust warning), expanded
   per-step table; verbose lists a tool-call step's tools.
   [steps] are the turn's assistant messages, [previous_cache]
   the previous turn's last (cache.read, model). *)
let turn_usage_lines ?(color = true) ?(theme = Tui_theme.default)
    ?(expanded = false) ?(verbose = false) ?(hovered = false) ~width ~steps
    ~previous_cache () =
  let muted = theme.Tui_theme.text_muted in
  (* TurnTokenUsage summary row: fg is text.base while the
     pointer is over it, text.muted at rest; the cache-bust
     segment keeps its warning fg (a nested span), and the
     expanded table below the row never hovers *)
  let header_fg = if hovered then theme.Tui_theme.text_base else muted in
  let warning = theme.Tui_theme.text_feedback_warning.base in
  let previous = ref previous_cache in
  let rows =
    List.filter_map
      (fun message ->
        match message with
        | Message.Assistant { tokens = Some tokens; finish; model; content; _ }
          ->
            let total =
              tokens.Message.input +. tokens.output +. tokens.reasoning
              +. tokens.cache_read +. tokens.cache_write
            in
            if total = 0. then None
            else
              let current = (tokens.cache_read, model) in
              let reuse_drop = cache_reuse_drop !previous current in
              previous := Some current;
              Some
                ( (match finish with
                   | Some "tool-calls" -> "tool-call"
                   | Some finish -> finish
                   | None -> "unknown"),
                  total -. tokens.cache_read,
                  tokens.cache_read,
                  (match
                     Tui_util.cache_hit_percent ~input:tokens.input
                       ~cache_read:tokens.cache_read
                       ~cache_write:tokens.cache_write
                   with
                   | Some percent -> percent ^ "%"
                   | None -> "\u{2014}"),
                  total,
                  reuse_drop,
                  (* TurnTokenUsage: verbose lists every step's
                     tools, whatever its finish; only the
                     tool-call row itself takes the base fg *)
                  if verbose then
                    List.filter
                      (function Message.Tool _ -> true | _ -> false)
                      content
                  else [] )
        | _ -> None)
      steps
  in
  match rows with
  | [] -> []
  | _ ->
      let count = List.length rows in
      let _, latest_new, latest_cached, latest_hit, latest_total, _, _ =
        List.nth rows (count - 1)
      in
      let busts =
        List.fold_left
          (fun acc (_, _, _, _, _, drop, _) ->
            if drop <> None then acc + 1 else acc)
          0 rows
      in
      let header =
        "   "
        ^ styled ~color header_fg (if expanded then "- " else "+ ")
        ^ Tui_theme.style ~enabled:color ~fg:header_fg ~bold:true "Tokens"
        ^ styled ~color header_fg
            (Printf.sprintf
               ": %d %s \u{00b7} latest: %s new \u{00b7} %s cached%s \
                \u{00b7} %s total"
               count
               (if count = 1 then "step" else "steps")
               (locale_int latest_new) (locale_int latest_cached)
               (if latest_hit = "\u{2014}" then ""
                else " (" ^ latest_hit ^ ")")
               (locale_int latest_total))
        ^ (if busts = 0 then ""
           else
             styled ~color warning
               (Printf.sprintf " \u{00b7} ! %d likely cache %s" busts
                  (if busts = 1 then "bust" else "busts")))
      in
      if not expanded then [ header ]
      else
        (* column widths are cells, not bytes: the "—" hit cell
           is 3 bytes but 1 cell, and JS padStart/padEnd count it
           as one unit against the "Hit" column width *)
        let column label values =
          List.fold_left
            (fun acc value -> max acc (Tui.text_width value))
            (Tui.text_width label) values
        in
        let step_w =
          column "Step" (List.map (fun (finish, _, _, _, _, _, _) -> finish) rows)
        in
        let new_w =
          column "New"
            (List.map (fun (_, value, _, _, _, _, _) -> locale_int value) rows)
        in
        let cached_w =
          column "Cached"
            (List.map (fun (_, _, value, _, _, _, _) -> locale_int value) rows)
        in
        let hit_w =
          column "Hit" (List.map (fun (_, _, _, hit, _, _, _) -> hit) rows)
        in
        let total_w =
          column "Total"
            (List.map (fun (_, _, _, _, value, _, _) -> locale_int value) rows)
        in
        let pad_end width text =
          text ^ String.make (max 0 (width - Tui.text_width text)) ' '
        in
        let pad_start width text =
          String.make (max 0 (width - Tui.text_width text)) ' ' ^ text
        in
        let table_header =
          "     "
          ^ Tui_theme.style ~enabled:color ~fg:muted ~italic:true
              (pad_end (step_w + 2) "Step"
              ^ pad_start new_w "New" ^ "  " ^ pad_start cached_w "Cached"
              ^ "  " ^ pad_start hit_w "Hit" ^ "  "
              ^ pad_start total_w "Total")
        in
        let step_lines =
          List.concat_map
            (fun (finish, new_tokens, cached, hit, total, drop, tools) ->
              let row_fg =
                if verbose && finish = "tool-call" then
                  theme.Tui_theme.text_base
                else muted
              in
              let row =
                "     " ^ styled ~color row_fg (pad_end (step_w + 2) finish)
                ^ Tui_theme.style ~enabled:color ~fg:row_fg ~bold:true
                    (pad_start new_w (locale_int new_tokens))
                ^ styled ~color row_fg
                    ("  "
                    ^ pad_start cached_w (locale_int cached)
                    ^ "  " ^ pad_start hit_w hit ^ "  "
                    ^ pad_start total_w (locale_int total))
              in
              let tool_lines =
                match tools with
                | [] -> []
                | _ ->
                    let name_width =
                      List.fold_left
                        (fun acc part ->
                          match part with
                          | Message.Tool { name; _ } ->
                              max acc (Tui.text_width name)
                          | _ -> acc)
                        0 tools
                      + 2
                    in
                    List.concat_map
                      (fun part ->
                        match part with
                        | Message.Tool { name; _ } ->
                            let summary = turn_token_tool_summary part in
                            let indent = String.make (7 + name_width) ' ' in
                            let wrapped =
                              wrap
                                (max 1 (width - 7 - name_width))
                                summary
                            in
                            (* TurnTokenToolCalls: the summary text
                               is muted + DIM, name muted + BOLD *)
                            let summary_line line =
                              Tui_theme.style ~enabled:color ~fg:muted
                                ~dim:true line
                            in
                            List.mapi
                              (fun index line ->
                                if index = 0 then
                                  "       "
                                  ^ Tui_theme.style ~enabled:color ~fg:muted
                                      ~bold:true (pad_end name_width name)
                                  ^ summary_line line
                                else indent ^ summary_line line)
                              wrapped
                        | _ -> [])
                      tools
              in
              let bust_line =
                match drop with
                | None -> []
                | Some drop ->
                    [
                      "     "
                      ^ styled ~color warning
                          (Printf.sprintf
                             "! Likely cache bust: %s fewer cached tokens \
                              than the previous step"
                             (locale_int drop));
                    ]
              in
              row :: (tool_lines @ bust_line))
            rows
        in
        header :: table_header :: step_lines

(* rows.ts reduceSessionRows: a running compaction is pending,
   so its row moves after every non-pending message (before
   pending inputs, which ococ keeps out of history until
   delivery), however early in history it was admitted.  A
   steer, shell or notice landing while compaction runs thus
   renders above the divider, and grouping/shownError/turn
   flushing all see the reordered sequence.  Already-ordered
   histories (the common case) pass through unallocated. *)
let running_compaction_message = function
  | Message.Compaction { status = Message.Compaction_running _; _ } -> true
  | _ -> false

let pending_compactions_last messages =
  let rec ordered seen = function
    | [] -> true
    | message :: rest ->
        if running_compaction_message message then ordered true rest
        else (not seen) && ordered seen rest
  in
  if ordered false messages then messages
  else
    let rest, pending =
      List.fold_left
        (fun (rest, pending) message ->
          if running_compaction_message message then
            (rest, message :: pending)
          else (message :: rest, pending))
        ([], []) messages
    in
    List.rev_append rest (List.rev pending)

let entries_of_messages ~verbosity ?(turn_tokens = Turn_tokens_off) messages =
  let messages = pending_compactions_last messages in
  let entries = ref [] in
  let push entry path = entries := (entry, path) :: !entries in
  let plain message =
    {
      te_message = message;
      te_part_index = -1;
      te_part = None;
      te_footer = false;
      te_turn_usage = None;
    }
  in
  (* rows.ts reduceSessionRows: turn-usage accumulation (only
     with debug.turn_tokens) and shownError, the error already on
     screen from the turn's last step or compaction, which an
     idle marker repeating it must not show again. Without any
     idle marker, history predates markers and a turn ends with
     its terminal step; with markers, steers keep the turn open
     until the marker closes it. *)
  let legacy =
    not
      (List.exists (function Message.Idle _ -> true | _ -> false) messages)
  in
  let usage_steps = ref [] in
  let previous_turn_cache = ref None in
  let shown_error = ref None in
  let flush_turn owner =
    if turn_tokens <> Turn_tokens_off then begin
      let steps =
        List.rev !usage_steps
        |> List.filter (fun message ->
               match message with
               | Message.Assistant { tokens = Some tokens; _ } ->
                   tokens.Message.input +. tokens.output +. tokens.reasoning
                   +. tokens.cache_read +. tokens.cache_write
                   > 0.
               | _ -> false)
      in
      usage_steps := [];
      match List.rev steps with
      | [] -> ()
      | last :: _ ->
          push
            {
              (plain owner) with
              te_turn_usage = Some (steps, !previous_turn_cache);
            }
            [];
          (match last with
           | Message.Assistant { tokens = Some tokens; model; _ } ->
               previous_turn_cache := Some (tokens.cache_read, model)
           | _ -> ())
    end
  in
  List.iter
    (fun message ->
      match message with
      | Message.Assistant { content; finish; error; retry; _ } ->
          usage_steps := message :: !usage_steps;
          shown_error := error;
          List.iteri
            (fun index part ->
              let skip =
                match part with
                | Message.Text { text; _ } -> js_trim text = ""
                | Message.Reasoning { text; _ } -> js_trim text = ""
                | Message.Compaction_part _ -> true
                | Message.Tool _ -> false
              in
              if not skip then
                push
                  {
                    te_message = message;
                    te_part_index = index;
                    te_part = Some part;
                    te_footer = false;
                    te_turn_usage = None;
                  }
                  (part_group_path ~verbosity part))
            content;
          let terminal =
            error <> None
            || match finish with
               | Some ("tool-calls" | "unknown" | "") -> false
               | Some _ -> true
               | None -> false
          in
          if terminal || retry <> None then
            push { (plain message) with te_footer = true } [];
          if terminal && legacy then flush_turn message
      | Message.Idle { error; _ } ->
          let repeats_shown =
            match (error, !shown_error) with
            | Some error, Some shown ->
                error.Message.type_ = shown.Message.type_
                && error.message = shown.message
            | _ -> false
          in
          if error <> None && not repeats_shown then push (plain message) [];
          shown_error := None;
          flush_turn message
      | Message.Synthetic { description; _ } ->
          (* rows.ts: synthetic without a description is dropped *)
          let described =
            match description with
            | Some text -> js_trim text <> ""
            | None -> false
          in
          if described then
            let path =
              if instruction_paths_of_message message = [] then []
              else if verbosity = Low then [ GActivity; GInstructions ]
              else [ GInstructions ]
            in
            push (plain message) path
      | Message.Compaction { status; _ } ->
          (match status with
           | Message.Compaction_running _ -> ()
           | Message.Compaction_failed { error; _ } ->
               shown_error := Some error
           | Message.Compaction_completed _ ->
               shown_error := None;
               (* a completed compaction breaks cache continuity *)
               previous_turn_cache := None);
          push (plain message) []
      | _ -> push (plain message) [])
    messages;
  List.rev !entries

(* anchors.ts groupID: [first ref, kind, level] -- disclosure
   state does not carry across verbosity levels *)
let group_key_of ~level kind entry =
  let base =
    Message.id entry.te_message ^ ":" ^ string_of_int entry.te_part_index
  in
  match kind with
  | GReasoning -> if level = 0 then base else "reasoning:" ^ base
  | GActivity -> "activity:" ^ base
  | GExploration -> "exploration:" ^ base
  | GInstructions -> "instructions:" ^ Message.id entry.te_message

(* group-view.tsx headers are the hoverable disclosure rows:
   activity/exploration/instructions/reasoning keys, the last
   bare at level 0 ("<message>:<part index>").  Tool,
   shell-message and subagent spans share the summary span list
   but take no group-header hover color; the compaction divider,
   the turn-usage summary row and the subagent completion
   notice are not group headers either, but their own labels
   hover (see is_transcript_hover_key). *)
let is_group_hover_key key =
  let prefixed prefix =
    String.length key > String.length prefix
    && String.sub key 0 (String.length prefix) = prefix
  in
  if
    prefixed "activity:" || prefixed "exploration:"
    || prefixed "instructions:" || prefixed "reasoning:"
  then true
  else if
    prefixed "compaction:" || prefixed "turn-usage:"
    || prefixed "notice:" || prefixed "subagent:"
    || prefixed "execute-dialog:"
    || String.contains key ' '
  then false
  else
    match String.rindex_opt key ':' with
    | Some i when i > 0 && i + 1 < String.length key ->
        let rec digits j =
          j >= String.length key
          || (key.[j] >= '0' && key.[j] <= '9' && digits (j + 1))
        in
        digits (i + 1)
    | _ -> false

(* Every summary-span row whose paint changes under the pointer:
   the group headers above plus a foldable compaction divider
   (index.tsx CompactionMessage labelColor; its span exists only
   when foldable, so the key alone is the gate), the turn-usage
   summary row (index.tsx TurnTokenUsage: the summary text takes
   text.base under the pointer) and the subagent completion
   notice (index.tsx SessionNoticeMessageV2: the heading takes
   text.base under the pointer, but only with a childID to
   navigate to -- its span exists only then, so the key alone
   is the gate; the key names the notice message, not the
   child, so the subagent tool row for the same child does not
   light the notice, nor the notice it), the expandable
   execute call row, and the InlineTool rows that pass onClick
   (index.tsx InlineTool fg: text.base under the pointer when
   props.onClick -- GenericTool only when expandable, Subagent
   and Execute always; their spans exist only then / with a
   child to navigate to, so the key alone is the gate, and a
   failed row's error span never hovers because failed
   outranks hover in fg).  The app's mouse-move hit test rides
   this predicate. *)
(* ExecuteCallView disclosure key "execute <part id> <index>"
   (tool_execute_key): the part it names, when the index is a
   plain number.  The other space keys (error/shell/shellmsg
   toggles) never hover. *)
let execute_call_hover_part key =
  let prefix = "execute " in
  if
    String.length key <= String.length prefix
    || String.sub key 0 (String.length prefix) <> prefix
  then None
  else
    let rest =
      String.sub key (String.length prefix)
        (String.length key - String.length prefix)
    in
    match String.rindex_opt rest ' ' with
    | Some i when i > 0 && i + 1 < String.length rest ->
        let rec digits j =
          j >= String.length rest
          || (rest.[j] >= '0' && rest.[j] <= '9' && digits (j + 1))
        in
        if digits (i + 1) then Some (String.sub rest 0 i) else None
    | _ -> None

(* InlineTool onClick rows keyed by the tool part they paint:
   GenericTool's "details <part id>" disclosure and Execute's
   "execute-dialog:<part id>" row.  Subagent's row is keyed by
   the child session instead ("subagent:<child>"). *)
let inline_tool_hover_part key =
  let strip prefix =
    if
      String.length key > String.length prefix
      && String.sub key 0 (String.length prefix) = prefix
    then
      Some
        (String.sub key (String.length prefix)
           (String.length key - String.length prefix))
    else None
  in
  match strip "details " with
  | Some _ as part -> part
  | None -> strip "execute-dialog:"

let subagent_hover_child key =
  let prefix = "subagent:" in
  if
    String.length key > String.length prefix
    && String.sub key 0 (String.length prefix) = prefix
  then
    Some
      (String.sub key (String.length prefix)
         (String.length key - String.length prefix))
  else None

(* Raised-panel rows whose whole box deepens under the pointer:
   UserMessage's inner box (key names the message), ShellDisplay's
   BlockTool (the shell tool's disclosure key, present only while
   expandable, and the shell message's), and RevertMessage's
   panel (not a chunk: the app carries it as the bare "revert"
   hover key, which no chunk's external digest claims) *)
let user_hover_message key =
  let prefix = "user:" in
  if
    String.length key > String.length prefix
    && String.sub key 0 (String.length prefix) = prefix
  then
    Some
      (String.sub key (String.length prefix)
         (String.length key - String.length prefix))
  else None

let shell_hover_part key =
  let prefix = "shell " in
  if
    String.length key > String.length prefix
    && String.sub key 0 (String.length prefix) = prefix
  then
    Some
      (String.sub key (String.length prefix)
         (String.length key - String.length prefix))
  else None

let shellmsg_hover_message key =
  let prefix = "shellmsg " in
  if
    String.length key > String.length prefix
    && String.sub key 0 (String.length prefix) = prefix
  then
    Some
      (String.sub key (String.length prefix)
         (String.length key - String.length prefix))
  else None

let is_transcript_hover_key key =
  is_group_hover_key key
  || user_hover_message key <> None
  || shell_hover_part key <> None
  || shellmsg_hover_message key <> None
  || (String.length key > 11 && String.sub key 0 11 = "compaction:")
  || (String.length key > 11 && String.sub key 0 11 = "turn-usage:")
  || (String.length key > 7 && String.sub key 0 7 = "notice:")
  (* ExecuteCallView: the summary row takes text.base under
     the pointer, but only on an expandable call -- its span
     exists only then, so the key alone is the gate *)
  || execute_call_hover_part key <> None
  || inline_tool_hover_part key <> None
  || subagent_hover_child key <> None

(* Rows whose hover box is the whole span, not just its first
   line: a wrapped InlineTool label, a subagent row, and an
   execute call with its expanded input details (the
   onMouseOver sits on the row's box in each case).  Group
   headers, the compaction divider, turn-usage and the notice
   hover on their header line only. *)
let is_transcript_hover_range_key key =
  execute_call_hover_part key <> None
  || inline_tool_hover_part key <> None
  || subagent_hover_child key <> None
  || user_hover_message key <> None
  || shell_hover_part key <> None
  || shellmsg_hover_message key <> None

(* The message a hover key's row belongs to: the chunk that
   paints it (a nested group's owner reaches it through the
   grouped-neighbour digest, like the other external inputs).
   A turn-usage key names the turn's first step, not the chunk
   that paints the row (the flushing idle/terminal message), so
   it has no owner here: the chunk loop carries its hover by
   entry instead (see turn_usage_entry_key). *)
let hover_owner_message key =
  let strip_prefix prefix =
    if
      String.length key > String.length prefix
      && String.sub key 0 (String.length prefix) = prefix
    then
      Some
        (String.sub key (String.length prefix)
           (String.length key - String.length prefix))
    else None
  in
  match strip_prefix "instructions:" with
  | Some message_id -> Some message_id
  | None -> (
      match user_hover_message key with
      | Some message_id -> Some message_id
      | None -> (
      match shellmsg_hover_message key with
      | Some message_id -> Some message_id
      | None -> (
      match strip_prefix "compaction:" with
      | Some message_id -> Some message_id
      | None -> (
          match strip_prefix "notice:" with
          | Some message_id -> Some message_id
          | None when strip_prefix "turn-usage:" <> None -> None
          (* an execute-call key names a tool part, not its
             message: the chunk loop carries its hover by
             entry, like turn-usage *)
          | None when execute_call_hover_part key <> None -> None
          (* InlineTool hover keys name a tool part (details /
             execute-dialog) or a child session (subagent), not
             the painting message: by entry, like execute-call *)
          | None when inline_tool_hover_part key <> None -> None
          | None when subagent_hover_child key <> None -> None
          (* a shell tool key names its part, not the painting
             message: by entry, like execute-call *)
          | None when shell_hover_part key <> None -> None
          | None ->
      let rest =
        match strip_prefix "activity:" with
        | Some _ as rest -> rest
        | None -> (
            match strip_prefix "exploration:" with
            | Some _ as rest -> rest
            | None -> (
                match strip_prefix "reasoning:" with
                | Some _ as rest -> rest
                | None -> Some key))
      in
      Option.bind rest (fun rest ->
          match String.rindex_opt rest ':' with
          | Some i when i > 0 -> Some (String.sub rest 0 i)
          | _ -> None)))))

(* Tail-recursive: recursion depth must not scale with history
   length. The previous non-tail form overflowed the stack on
   very long transcripts (200k entries -> Stack overflow; on a
   thread with a smaller stack that can surface as a segfault at
   the C boundary). Group nesting depth is bounded by the path
   length (<= 2), so only the sibling walk needed the loop. *)
(* group-view.tsx Children: a nested group is completed when
   its parent is, when a later sibling group follows it or a
   later sibling entry is not permission-pending, or (reasoning)
   when every thought carries a completion stamp.  A blocked
   tool alone after the subgroup does not close it.  At the top
   level grouping/session.ts projectEntries completes a group
   only when the next row closes it: rows.ts reduceSessionRows
   marks pending rows closesPrevious: false and moves them after
   every closing row, so a running compaction alone does not
   close the group before it, but a closing row after it does;
   permission-pending does not exempt a top-level row. *)
let entry_closes_previous ~pending_tools ~level (entry, path) =
  path <> []
  ||
  (level = 0
  ||
  match entry.te_part with
  | Some (Message.Tool { id; _ }) -> not (List.mem id pending_tools)
  | _ -> true)
  &&
  (match entry.te_message with
   | Message.Compaction { status = Message.Compaction_running _; _ }
     when entry.te_part = None && not entry.te_footer
          && entry.te_turn_usage = None ->
       false
   | _ -> true)

let rec build_nodes ?(pending_tools = []) ?(level = 0)
    ?(parent_completed = false) entries =
  let rec loop acc = function
    | [] -> List.rev acc
    | (entry, []) :: rest -> loop (TEntry entry :: acc) rest
    | (entry, kind :: _) :: _ as entries ->
        let rec take acc = function
          | (e, k :: path) :: rest when k = kind ->
              take ((e, path) :: acc) rest
          | rest -> (List.rev acc, rest)
        in
        let group, rest = take [] entries in
        let completed =
          parent_completed
          || List.exists (entry_closes_previous ~pending_tools ~level) rest
          ||
          kind = GReasoning
          && List.for_all
               (fun (e, _) ->
                 match e.te_part with
                 | Some (Message.Reasoning { time_completed; _ }) ->
                     time_completed <> None
                 | _ -> false)
               group
        in
        let children =
          build_nodes ~pending_tools ~level:(level + 1)
            ~parent_completed:completed group
        in
        loop
          (TGroup
             { kind; children; completed; key = group_key_of ~level kind entry }
           :: acc)
          rest
  in
  loop [] entries

let rec node_entries = function
  | TEntry entry -> [ entry ]
  | TGroup { children; _ } -> concat_map_tail node_entries children

type render_ctx = {
  rc_color : bool;
  rc_theme : Tui_theme.t;
  rc_thinking : thinking_mode;
  rc_tps : bool;
  rc_turn_tokens : turn_tokens_mode;
  rc_expanded_reasoning : bool;
  rc_expanded_groups : string list;
  rc_markdown : markdown_mode;
  rc_animations : bool;
  rc_frame : int;
  rc_agent_colors : (string * string option) list;
  rc_session_agent : string;
  rc_new_designs : bool;
  rc_model_name : string option;
  rc_duration : int option;
  rc_copy_icons : bool;
  rc_copied_id : string option;
  rc_diff_view : diff_view option;
  rc_diff_wrap : diff_wrap option;
  rc_pending : bool;
  rc_width : int;
  rc_terminal_width : int;
  rc_verbosity : verbosity;
  rc_grouping : grouping_mode;
  rc_compaction_fold : bool;
  (* group-view.tsx header hover: the disclosure key under the
     pointer, whose header takes text.base (reasoning: full
     warning) instead of its resting color *)
  rc_hovered_key : string option;
  rc_find : find_view option;
  rc_subagent_costs : (string * float) list;
  rc_model_names : (string * string * string) list;
  rc_subagent_running : string list;
  (* grouping/session.ts partitionPending: tool part ids blocked
     on a permission ask stay outside their collapsed group;
     rc_permission_tools is the subset painted in the warning
     color (useToolPermission: autoaccept suppresses it unless
     the ask is required) *)
  rc_pending_tools : string list;
  rc_permission_tools : string list;
  rc_directory : string option;
  rc_metrics : (string, int option * float option) Hashtbl.t;
  (* session-link.ts labelOf for text parts / compaction body;
     [rc_session_link_targets] is the click-time marked render *)
  rc_session_label : session_label option;
  rc_session_link_targets : bool;
  rc_file_link : file_link option;
  rc_file_link_targets : bool;
}

(* routes/session compaction fold: disclosure key is the
   compaction message id (groupExpanded(session, messageID,
   "compaction")); high verbosity opens by default, a toggle in
   expanded_groups flips it. *)
let compaction_key message_id = "compaction:" ^ message_id

(* SessionNoticeMessageV2 completion row: its span/hover key
   names the notice message (the click resolves the childID
   from its metadata), distinct from the subagent tool row's
   "subagent:<child>" navigation span for the same child *)
let notice_key message_id = "notice:" ^ message_id

let compaction_can_fold = function
  | Message.Compaction
      { status = Message.Compaction_completed { summary; _ }; _ } ->
      js_trim summary <> ""
  | _ -> false

let compaction_foldable ctx message =
  ctx.rc_compaction_fold && compaction_can_fold message

(* groupExpanded(session, id, "compaction"): the message with
   Find's current match shows its summary (foundMessage), over
   the stored toggle and the high-verbosity default; the reader
   toggling it clears foundMessage app-side, so their choice
   wins until Find moves to another match. *)
let compaction_expanded ctx message =
  (match ctx.rc_find with
   | Some find -> find.fv_found = Some (Message.id message)
   | None -> false)
  || (ctx.rc_verbosity = High)
     <> List.mem (compaction_key (Message.id message))
          ctx.rc_expanded_groups

let group_expanded ctx kind key =
  let default =
    ctx.rc_verbosity = High
    && (kind = GExploration || kind = GInstructions)
  in
  default <> List.mem key ctx.rc_expanded_groups

let message_completed_of = function
  | Message.Assistant { time_completed; _ } -> time_completed
  | _ -> None

let render_entry ctx entry =
  let color = ctx.rc_color and theme = ctx.rc_theme and width = ctx.rc_width in
  match entry.te_turn_usage with
  | Some (steps, previous_cache) ->
      let key = Option.get (turn_usage_entry_key entry) in
      turn_usage_lines ~color ~theme
        ~expanded:(List.mem key ctx.rc_expanded_groups)
        ~verbose:(ctx.rc_turn_tokens = Turn_tokens_verbose)
        ~hovered:(ctx.rc_hovered_key = Some key)
        ~width ~steps ~previous_cache ()
  | None ->
  if entry.te_footer then
    let message = entry.te_message in
    let metric = Hashtbl.find_opt ctx.rc_metrics (Message.id message) in
    let tokens_per_second =
      match metric with Some (_, tps) -> tps | None -> None
    in
    let duration =
      match ctx.rc_duration with
      | Some _ as d -> d
      | None -> (
          match metric with
          (* A metrics entry with no duration is SessionTurn's
             0 (unfinished, or an input anchor at/after
             completion): the footer hides the segment. Only a
             message outside the metrics map falls back to its
             own created->completed span. *)
          | Some (duration, _) -> duration
          | None -> (
              match message with
              | Message.Assistant { base; time_completed = Some done_; _ } ->
                  Some
                    (max 0
                       (Int64.to_int (Int64.sub done_ base.Message.time_created)))
              | _ -> None))
    in
    let copy_icon =
      if not ctx.rc_copy_icons then None
      else
        Some
          (if ctx.rc_copied_id = Some (Message.id message) then `Check
           else `Copy)
    in
    assistant_footer_lines ~color ~theme ~agent_colors:ctx.rc_agent_colors ~session_agent:ctx.rc_session_agent ~new_designs:ctx.rc_new_designs
      ?model_name:ctx.rc_model_name ~model_names:ctx.rc_model_names
      ?duration
      ?tokens_per_second:(if ctx.rc_tps then tokens_per_second else None)
      ?copy_icon ~terminal_width:ctx.rc_terminal_width ~width message
  else
    match entry.te_part with
    | Some (Message.Text { text; _ }) ->
        (* rows.ts partID "text:<ordinal among text parts>" *)
        let ordinal =
          match entry.te_message with
          | Message.Assistant { content; _ } ->
              content
              |> List.filteri (fun i _ -> i < entry.te_part_index)
              |> List.fold_left
                   (fun acc part ->
                     match part with Message.Text _ -> acc + 1 | _ -> acc)
                   0
          | _ -> 0
        in
        text_part_lines ~color ~theme ~mode:ctx.rc_markdown
          ?find:ctx.rc_find
          ~message_id:(Message.id entry.te_message)
          ~part_id:("text:" ^ string_of_int ordinal)
          ?session_label:ctx.rc_session_label
          ~session_link_targets:ctx.rc_session_link_targets
          ?file_link:ctx.rc_file_link
          ~file_link_targets:ctx.rc_file_link_targets ~width text
    | Some (Message.Reasoning _ as part) ->
        reasoning_part_lines ~color ~theme ~thinking:ctx.rc_thinking
          ~expanded:ctx.rc_expanded_reasoning ~markdown:ctx.rc_markdown
          ~animations:ctx.rc_animations ~frame:ctx.rc_frame
          ?message_completed:(message_completed_of entry.te_message)
          ~message_created:(Message.time_created entry.te_message)
          ~width part
    | Some (Message.Tool { id; _ } as part) ->
        tool_part_lines ~color ~theme ~animations:ctx.rc_animations
          ~permission:(List.mem id ctx.rc_permission_tools)
          ~frame:ctx.rc_frame ?diff_view:ctx.rc_diff_view
          ?diff_wrap:ctx.rc_diff_wrap
          ~subagent_costs:ctx.rc_subagent_costs
          ~model_names:ctx.rc_model_names
          ~subagent_running:ctx.rc_subagent_running
          ?directory:ctx.rc_directory
          ~expanded_keys:ctx.rc_expanded_groups
          ?hovered_key:ctx.rc_hovered_key ~width part
    | _ ->
        message_lines_flat ~color ~theme ~thinking:ctx.rc_thinking
          ~tps:ctx.rc_tps ~expanded_reasoning:ctx.rc_expanded_reasoning
          ~expanded_groups:ctx.rc_expanded_groups ~markdown:ctx.rc_markdown
          ~permission_tools:ctx.rc_permission_tools
          ~compaction_fold:ctx.rc_compaction_fold
          ~compaction_expanded:
            (compaction_expanded ctx entry.te_message)
          ~compaction_hovered:
            (ctx.rc_hovered_key
             = Some (compaction_key (Message.id entry.te_message)))
          ~notice_hovered:
            (ctx.rc_hovered_key
             = Some (notice_key (Message.id entry.te_message)))
          ?hovered_key:ctx.rc_hovered_key
          ~animations:ctx.rc_animations ~frame:ctx.rc_frame
          ~agent_colors:ctx.rc_agent_colors ~session_agent:ctx.rc_session_agent ~new_designs:ctx.rc_new_designs ?model_name:ctx.rc_model_name
          ?duration:ctx.rc_duration
          (* the compaction summary's copy glyph reads the same
             copied state as an assistant footer; other flat
             messages keep no icon here (assistant footers are
             their own entry) *)
          ?copy_icon:
            (match entry.te_message with
             | Message.Compaction _ when ctx.rc_copy_icons ->
                 Some
                   (if
                      ctx.rc_copied_id
                      = Some (Message.id entry.te_message)
                    then `Check
                    else `Copy)
             | _ -> None)
          ?diff_view:ctx.rc_diff_view
          ?diff_wrap:ctx.rc_diff_wrap ~pending:ctx.rc_pending
          ?find:ctx.rc_find ~subagent_costs:ctx.rc_subagent_costs
          ~model_names:ctx.rc_model_names
          ~subagent_running:ctx.rc_subagent_running
          ?directory:ctx.rc_directory
          ~terminal_width:ctx.rc_terminal_width
          ?session_label:ctx.rc_session_label
          ~session_link_targets:ctx.rc_session_link_targets
          ?file_link:ctx.rc_file_link
          ~file_link_targets:ctx.rc_file_link_targets ~width
          entry.te_message

(* activity-summary.ts activitySummary + busyLabel *)
let tool_is_active (part : Message.assistant_content) =
  match part with
  | Message.Tool { state; _ } -> (
      match state with
      | Message.Streaming _ | Message.Running _ -> true
      | Message.Completed _ | Message.Error _ -> false)
  | _ -> false

let busy_label (part : Message.assistant_content) =
  match part with
  | Message.Reasoning _ -> "Thinking\u{2026}"
  | Message.Tool { name; state; _ } ->
      let canonical = canonical_tool_name name in
      let noun =
        if canonical = "shell" then "command"
        else if canonical = "execute" then "code"
        else canonical
      in
      (match state with
       | Message.Streaming _ -> "Preparing "
       | _ -> "Running ")
      ^ noun ^ "\u{2026}"
  | _ -> ""

let activity_summary entries closed =
  let command = ref 0 and edit = ref 0 and thought = ref 0 in
  let read = ref 0 and tool = ref 0 in
  let files = ref [] in
  let active = ref false in
  let first_active = ref None in
  List.iter
    (fun entry ->
      List.iter
        (fun path ->
          if not (List.mem path !files) then files := path :: !files)
        (instruction_paths_of_message entry.te_message);
      match entry.te_part with
      | Some (Message.Reasoning { text; time_completed; _ }) ->
          let is_active =
            (not closed) && time_completed = None
            && message_completed_of entry.te_message = None
          in
          if is_active then begin
            active := true;
            if !first_active = None then first_active := entry.te_part
          end
          else if reasoning_content text <> "" then incr thought
      | Some (Message.Tool { name; state; _ } as part) ->
          let is_active = tool_is_active part in
          if is_active then begin
            active := true;
            if !first_active = None then first_active := entry.te_part
          end;
          let canonical = canonical_tool_name name in
          if canonical = "execute" then begin
            let metadata =
              match state with
              | Message.Streaming _ -> []
              | Message.Running { metadata; _ } -> metadata
              | Message.Completed { metadata; _ } ->
                  Option.value metadata ~default:[]
              | Message.Error { metadata; _ } ->
                  Option.value metadata ~default:[]
            in
            let calls =
              match List.assoc_opt "toolCalls" metadata with
              | Some (Message.Array items) ->
                  filter_map_tail
                    (function
                      | Message.Object fields -> (
                          match
                            ( json_string fields "tool",
                              json_string fields "status" )
                          with
                          | Some tool_name, Some status
                            when status = "completed" || status = "error"
                                 || status = "interrupted" ->
                              Some tool_name
                          | _ -> None)
                      | _ -> None)
                    items
              | _ -> []
            in
            List.iter
              (fun tool_name ->
                if canonical_tool_name tool_name = "read" then incr read
                else incr tool)
              calls;
            if calls = [] && not is_active then incr tool
          end
          else if not is_active then
            if canonical = "shell" then incr command
            else if canonical = "read" then incr read
            else if
              canonical = "edit" || canonical = "write"
              || canonical = "patch"
            then incr edit
            else incr tool
      | _ -> ())
    entries;
  let counts =
    [
      ("command", !command);
      ("edit", !edit);
      ("thought", !thought);
      ("read", !read);
      ("tool", !tool);
      ("instruction", List.length !files);
    ]
  in
  let label =
    counts
    |> List.filter (fun (_, count) -> count > 0)
    |> List.map (fun (name, count) ->
           Printf.sprintf "%d %s%s" count name
             (if count = 1 then "" else "s"))
    |> String.concat ", "
  in
  let label =
    if label <> "" then label
    else
      match !first_active with
      | Some part -> busy_label part
      | None -> ""
  in
  (label, !active)

(* group-view.tsx exploration label: Explored/Exploring counts by
   display name, insertion order *)
let exploration_label entries completed =
  let counts = ref [] in
  List.iter
    (fun entry ->
      match entry.te_part with
      | Some (Message.Tool { name; _ }) ->
          let display = tool_display name in
          let label =
            match display with
            | "grep" | "glob" | "websearch" -> "search"
            | "webfetch" -> "fetch"
            | other -> other
          in
          let rec bump = function
            | [] -> [ (label, 1) ]
            | (name, count) :: rest when name = label ->
                (name, count + 1) :: rest
            | item :: rest -> item :: bump rest
          in
          counts := bump !counts
      | _ -> ())
    entries;
  let names =
    List.map
      (fun (name, count) ->
        Printf.sprintf "%d %s" count
          (if count = 1 then name
           else if name = "search" || name = "fetch" then name ^ "es"
           else name ^ "s"))
      !counts
  in
  (if completed then "Explored: " else "Exploring: ")
  ^ String.concat ", " names

(* routes/session/anchors.ts: only mounted parts and actual
   group headers register. A part target names the exact part
   (rows.ts partID: tool id, text:<ordinal>, reasoning:<ordinal>,
   ordinals counting empty parts too); whole non-assistant
   messages have the canonical body part "message"; derived
   footer rows register nothing. A group target is anchors.ts
   groupID: JSON [first ref messageID, partID, kind, level]. *)
type anchor_target =
  | Anchor_part of { message_id : string; part_id : string }
  | Anchor_group of string

type timeline_anchor = {
  anchor_target : anchor_target;
  anchor_row : int; (* history-body row of the node top *)
  anchor_height : int;
  anchor_message_id : string; (* first ref's message *)
  anchor_assistant : bool;
}

let anchor_key = function
  | Anchor_part { message_id; part_id } ->
      Printf.sprintf "[\"part\",%S,%S]" message_id part_id
  | Anchor_group group_id -> Printf.sprintf "[\"group\",%S]" group_id

let part_id_of_entry entry =
  match entry.te_part with
  | Some (Message.Tool { id; _ }) -> Some id
  | Some (Message.Text _) | Some (Message.Reasoning _) -> (
      let kind =
        match entry.te_part with
        | Some (Message.Text _) -> "text"
        | _ -> "reasoning"
      in
      match entry.te_message with
      | Message.Assistant { content; _ } ->
          let ordinal =
            content
            |> List.filteri (fun i _ -> i < entry.te_part_index)
            |> List.fold_left
                 (fun acc part ->
                   match (kind, part) with
                   | "text", Message.Text _ -> acc + 1
                   | "reasoning", Message.Reasoning _ -> acc + 1
                   | _ -> acc)
                 0
          in
          Some (kind ^ ":" ^ string_of_int ordinal)
      | _ -> None)
  | Some (Message.Compaction_part _) -> None
  | None ->
      if entry.te_footer || entry.te_turn_usage <> None then None
      else Some "message"

(* anchors.ts entryRef *)
let entry_anchor_target entry =
  Option.map
    (fun part_id ->
      Anchor_part { message_id = Message.id entry.te_message; part_id })
    (part_id_of_entry entry)

let group_kind_name = function
  | GActivity -> "activity"
  | GReasoning -> "reasoning"
  | GExploration -> "exploration"
  | GInstructions -> "instructions"

(* anchors.ts groupID + firstRef *)
let group_anchor_id ~level kind entries =
  let rec first = function
    | [] -> None
    | entry :: rest -> (
        match part_id_of_entry entry with
        | Some part_id -> Some (Message.id entry.te_message, part_id)
        | None -> first rest)
  in
  Option.map
    (fun (message_id, part_id) ->
      Printf.sprintf "[%S,%S,%S,%d]" message_id part_id
        (group_kind_name kind) level)
    (first entries)


(* A disclosure header's span in the rendered projection: its
   key, header row offset, total height (header + body), whether
   the body shows, and its nesting level. The sticky group
   header (grouping.rs Stuck) reads the top-level open spans. *)
type summary_span = {
  span_key : string;
  span_offset : int;
  span_height : int;
  span_expanded : bool;
  span_level : int;
}

let shift_spans offset spans =
  List.map
    (fun span -> { span with span_offset = span.span_offset + offset })
    spans

(* Click targets for a tool row's disclosure (dispatch.rs
   on_click): a failed inline row flips its error, a generic row
   its details, a shell block its full output (only with a shell
   ID or collapsed overflow), an execute call row its input.
   Level is bumped so these never become the sticky group header. *)
let tool_toggle_spans ctx level entry lines =
  match entry.te_part with
  | Some (Message.Tool { id; name; state; _ }) when lines <> [] ->
      let input = tool_input state in
      let metadata = tool_metadata state in
      let status = Message.tool_state_status state in
      let error_message =
        match state with
        | Message.Error { error; _ } -> Some error.message
        | _ -> None
      in
      (* InlineTool: the error is ANSI-stripped before the
         denied/failed checks, as in the paint, so an ANSI-only
         error has no error span and a denied phrase split by
         ANSI codes is still denied *)
      let inline_error = Option.map Tui_util.strip_ansi error_message in
      let failed =
        (match inline_error with Some m -> m <> "" | None -> false)
        && not
             (match inline_error with
              | Some m -> denied_error m
              | None -> false)
      in
      let span key offset height =
        {
          span_key = key;
          span_offset = offset;
          span_height = height;
          span_expanded = List.mem key ctx.rc_expanded_groups;
          span_level = level + 1;
        }
      in
      let whole key = [ span key 0 (List.length lines) ] in
      (match tool_display name with
       | "shell" ->
           let command = json_string input "command" in
           let overflow =
             let running = status = "running" in
             (* the painted prefix formats the workdir
                (relative to the session directory, ~ for
                home), so overflow is measured over that
                text, not the raw input path *)
             let format_path path =
               let base =
                 match ctx.rc_directory with
                 | Some dir when dir <> "" -> dir
                 | _ -> Sys.getcwd ()
               in
               (* paths.home, as in the paint above *)
               let home =
                 (Platform.Paths.current ()).Platform.Paths.home
               in
               Tui_util.format_path ~home ~base path
             in
             let workdir =
               match format_path (json_string input "workdir") with
               | dir when dir <> "" && dir <> "." ->
                   "cd " ^ dir ^ " && "
               | _ -> ""
             in
             (* an empty/absent command still collapses its
                output (ShellDisplay input is "" then), so a
                long output alone makes the row expandable *)
             let shown =
               match command with
               | Some command when command <> "" ->
                   (if running then "" else "$ ") ^ workdir
                   ^ command
               | _ -> ""
             in
             (* the output the row collapses (tools/shell.rs
                output_text): a stopped call's output comes
                from its error message ahead of the notice,
                not from its content, and a collapsed
                background call with a shell ID shows none *)
             let stopped_output =
               match error_message with
               | Some message
                 when status = "error"
                      && List.assoc_opt "interrupted" metadata
                         = Some (Message.Bool true) -> (
                   match json_string metadata "notice" with
                   | Some notice
                     when notice <> ""
                          && String.length message
                             >= String.length notice
                          && String.sub message
                               (String.length message
                              - String.length notice)
                               (String.length notice)
                             = notice ->
                       let out =
                         String.sub message 0
                           (String.length message
                          - String.length notice)
                       in
                       let len = ref (String.length out) in
                       while !len > 0 && out.[!len - 1] = '\n' do
                         decr len
                       done;
                       Some (String.sub out 0 !len)
                   | _ -> None)
               | _ -> None
             in
             let background_hidden =
               status = "completed"
               && json_string metadata "status" = Some "running"
               && (match json_string metadata "shellID" with
                   | Some shell_id -> shell_id <> ""
                   | None -> false)
               && not
                    (List.mem (tool_shell_key id)
                       ctx.rc_expanded_groups)
             in
             let out =
               if status = "streaming" || background_hidden then ""
               else
                 Tui_util.strip_ansi
                   (js_trim
                      (match stopped_output with
                       | Some out -> out
                       | None ->
                           Option.value (tool_output state)
                             ~default:""))
             in
             let max_chars =
               10 * max 20 (ctx.rc_width - 8 - if running then 2 else 0)
             in
             let _, _, overflow =
               Tui_util.collapse_shell_output shown out 10 max_chars
             in
             overflow
           in
           (* ShellDisplay expandable: Boolean(shellID) -- an
              empty shell ID is falsy -- or the collapsed
              output overflows *)
           if
             (match json_string metadata "shellID" with
              | Some shell_id -> shell_id <> ""
              | None -> false)
             || overflow
           then
             whole (tool_shell_key id)
           else []
       | "execute" ->
           let calls =
             match List.assoc_opt "toolCalls" metadata with
             | Some (Message.Array items) ->
                 filter_map_tail
                   (function
                     | Message.Object fields -> (
                         match
                           ( json_string fields "tool",
                             json_string fields "status" )
                         with
                         | Some _,
                           Some
                             ("running" | "completed" | "error"
                             | "interrupted") ->
                             Some
                               (match List.assoc_opt "input" fields with
                                | Some (Message.Object call_input) ->
                                    call_input
                                | _ -> [])
                         | _ -> None)
                     | _ -> None)
                   items
             | _ -> []
           in
           let call_height index call_input =
             if
               not
                 (List.mem (tool_execute_key id index)
                    ctx.rc_expanded_groups)
             then 1
             else
               1
               + List.fold_left
                   (fun acc (key, value) ->
                     let value =
                       match value with
                       | Message.String text -> text
                       | other ->
                           Json.to_string_pretty
                             (message_json_to_json other)
                     in
                     acc
                     + List.length
                         (* the painted detail value splits on
                            explicit newlines (detail_value_lines);
                            wrap_styled alone counted a multiline
                            value as one row, so the click span
                            ended above the painted details *)
                         (detail_value_lines ~color:ctx.rc_color
                            ~theme:ctx.rc_theme
                            ~width:
                              (max 1
                                 (ctx.rc_width - 5
                                 - Tui.text_width (key ^ ": ")))
                            value))
                   0 call_input
           in
           let _, spans =
             List.fold_left
               (fun (offset, spans) (index, call_input) ->
                 let height = call_height index call_input in
                 ( offset + height,
                   if call_input = [] then spans
                   else span (tool_execute_key id index) offset height
                        :: spans ))
               (1,
                (* Execute row onClick/onErrorClick opens
                   DialogExecute (routes/session/index.tsx) *)
                [ span ("execute-dialog:" ^ id) 0 1 ])
               (mapi_tail (fun i input -> (i, input)) calls)
           in
           List.rev spans
       | "subagent" ->
           (* while the child still works the call's error is
              hidden (paint suppresses it), so there is no error
              span to expand; the click navigates instead *)
           let child_id =
             match json_string metadata "sessionID" with
             | Some _ as v -> v
             | None -> (
                 match json_string metadata "sessionId" with
                 | Some _ as v -> v
                 | None ->
                     if status = "error" then None
                     else json_string input "sessionID")
           in
           let running =
             status = "running"
             ||
             match child_id with
             | Some id -> List.mem id ctx.rc_subagent_running
             | None -> false
           in
           if failed && not running then whole (tool_error_key id)
           else
             (* Subagent onClick navigates to the child session;
                a failed row's click expands its error instead
                (InlineTool onMouseUp), handled above *)
             (match child_id with
              | Some child when child <> "" ->
                  whole ("subagent:" ^ child)
              | _ -> [])
       | "generic" ->
           (* Only the InlineTool row itself is clickable
              (GenericTool's onClick); the expanded details box
              below it is not, so the span covers the summary
              row -- plus the expanded error, which sits inside
              the row component -- and not the whole entry. *)
           let args =
             Json.js_entries input
             |> filter_map_tail (fun (key, value) ->
                    match value with
                    | Message.String s -> Some (key ^ "=" ^ s)
                    | Message.Int i -> Some (key ^ "=" ^ string_of_int i)
                    | Message.Float f ->
                        Some (key ^ "=" ^ Json.js_number_text f)
                    | Message.Bool b -> Some (key ^ "=" ^ string_of_bool b)
                    | _ -> None)
           in
           let summary =
             name
             ^ (match primitive_summary args with
                | "" -> ""
                | summary -> " " ^ summary)
           in
           let row_height text =
             if ctx.rc_width <= 5 then 1
             else List.length (wrap (ctx.rc_width - 5) text)
           in
           let height =
             row_height summary
             +
             if
               failed
               && List.mem (tool_error_key id) ctx.rc_expanded_groups
             then
               row_height
                 (Tui_util.strip_ansi
                    (Option.value inline_error ~default:""))
             else 0
           in
           let height = max 1 (min height (List.length lines)) in
           if failed then [ span (tool_error_key id) 0 height ]
           else
             (* GenericTool expandable: input entries or the same
                JS-trimmed, ANSI-stripped output the details
                paint, so a U+0085-only output is clickable and
                a U+FEFF-only one is not *)
             let shown_output =
               Tui_util.strip_ansi
                 (js_trim (Option.value (tool_output state) ~default:""))
             in
             if input <> [] || shown_output <> "" then
               [ span (tool_details_key id) 0 height ]
             else []
       | "write" -> if status <> "completed" && failed then whole (tool_error_key id) else []
       | "todowrite" ->
           let listed =
             status = "completed"
             &&
             match List.assoc_opt "todos" input with
             | Some (Message.Array (_ :: _)) -> true
             | _ -> false
           in
           if (not listed) && failed then whole (tool_error_key id) else []
       | "question" ->
           let answered =
             match List.assoc_opt "answers" metadata with
             | Some (Message.Array _) -> true
             | _ -> false
           in
           if (not answered) && failed then whole (tool_error_key id)
           else []
       | "edit" | "patch" -> []
       | _ -> if failed then whole (tool_error_key id) else [])
  | _ -> []

let rec render_node ?(level = 0) ctx node =
  match node with
  | TEntry entry ->
      let lines = render_entry ctx entry in
      ( lines,
        (tool_toggle_spans ctx level entry lines
        @ (match entry.te_turn_usage with
           | Some _ when lines <> [] ->
               let key = Option.get (turn_usage_entry_key entry) in
               [
                 {
                   span_key = key;
                   span_offset = 0;
                   span_height = 1;
                   span_expanded = List.mem key ctx.rc_expanded_groups;
                   (* header click only; never the sticky header *)
                   span_level = level + 1;
                 };
               ]
           | _ -> [])
        @
        (match entry.te_message with
         | Message.User { base; _ } when lines <> [] ->
             (* UserMessage's inner box hovers as a whole; the
                span is hover-only (group_summary_rows leaves it
                out, so a click still opens DialogMessage) *)
             [
               {
                 span_key = "user:" ^ base.id;
                 span_offset = 0;
                 span_height = List.length lines;
                 span_expanded = false;
                 span_level = level + 1;
               };
             ]
         | Message.Shell { base; _ } when lines <> [] ->
             let key = "shellmsg " ^ base.id in
             [
               {
                 span_key = key;
                 span_offset = 0;
                 span_height = List.length lines;
                 span_expanded = List.mem key ctx.rc_expanded_groups;
                 span_level = level + 1;
               };
             ]
         | Message.Synthetic { base; _ } when lines <> [] -> (
             (* SessionNoticeMessageV2 completion row: click
                navigates to the subagent child session, and
                the heading hovers (notice_key names this
                message, not the child: the subagent tool row
                for the same child keeps its own span) *)
             let metadata = Option.value base.Message.metadata ~default:[] in
             let meta key =
               match List.assoc_opt key metadata with
               | Some (Message.String value) -> Some value
               | _ -> None
             in
             match (meta "source", meta "childID") with
             | Some "subagent", Some child when child <> "" ->
                 [
                   {
                     span_key = notice_key base.id;
                     span_offset = 0;
                     span_height = List.length lines;
                     span_expanded = false;
                     span_level = level + 1;
                   };
                 ]
             | _ -> [])
         | _ -> [])
        @
        if compaction_foldable ctx entry.te_message then
           [
             {
               span_key = compaction_key (Message.id entry.te_message);
               span_offset = 0;
               span_height = List.length lines;
               span_expanded = compaction_expanded ctx entry.te_message;
               span_level = 0;
             };
           ]
         else []),
        (match entry_anchor_target entry with
         | Some target when lines <> [] ->
             [
               {
                 anchor_target = target;
                 anchor_row = 0;
                 anchor_height = List.length lines;
                 anchor_message_id = Message.id entry.te_message;
                 anchor_assistant =
                   (match entry.te_message with
                    | Message.Assistant _ -> true
                    | _ -> false);
               };
             ]
         | _ -> []) )
  | TGroup { kind; children; completed; key } -> (
      let entries = concat_map_tail node_entries children in
      (* grouping/session.ts partitionPending + group-view.tsx
         PendingEntries: a tool blocked on a permission ask is
         left out of the group's summary/label and renders below
         the root group, even while it is collapsed; nested
         groups only exclude it (pendingOutside). *)
      let is_pending entry =
        match entry.te_part with
        | Some (Message.Tool { id; _ }) ->
            List.mem id ctx.rc_pending_tools
        | _ -> false
      in
      let pending_entries, kept_entries =
        if ctx.rc_pending_tools = [] then ([], entries)
        else List.partition is_pending entries
      in
      let pending_lines, pending_summaries, pending_anchors =
        if level <> 0 then ([], [], [])
        else
          List.fold_left
            (fun (lines, summaries, anchors) entry ->
              let entry_lines = render_entry ctx entry in
              let offset = List.length lines in
              let anchors =
                match entry_anchor_target entry with
                | Some target when entry_lines <> [] ->
                    anchors
                    @ [
                        {
                          anchor_target = target;
                          anchor_row = offset;
                          anchor_height = List.length entry_lines;
                          anchor_message_id =
                            Message.id entry.te_message;
                          anchor_assistant = true;
                        };
                      ]
                | _ -> anchors
              in
              ( append_tail lines entry_lines,
                append_tail summaries
                  (shift_spans offset
                     (tool_toggle_spans ctx level entry entry_lines)),
                anchors ))
            ([], [], []) pending_entries
      in
      let with_pending (lines, summaries, anchors) =
        if pending_lines = [] then (lines, summaries, anchors)
        else
          let offset = List.length lines in
          ( append_tail lines pending_lines,
            append_tail summaries
              (shift_spans offset pending_summaries),
            append_tail anchors
              (List.map
                 (fun anchor ->
                   { anchor with anchor_row = anchor.anchor_row + offset })
                 pending_anchors) )
      in
      let expanded = group_expanded ctx kind key in
      let hovered = ctx.rc_hovered_key = Some key in
      let own_span height shown =
        {
          span_key = key;
          span_offset = 0;
          span_height = height;
          span_expanded = shown;
          span_level = level;
        }
      in
      (* GroupAnchor: the whole group box registers under its
         groupID while the header actually shows *)
      let group_anchor height =
        match group_anchor_id ~level kind entries with
        | Some group_id when height > 0 ->
            [
              {
                anchor_target = Anchor_group group_id;
                anchor_row = 0;
                anchor_height = height + List.length pending_lines;
                anchor_message_id =
                  (match entries with
                   | entry :: _ -> Message.id entry.te_message
                   | [] -> "");
                anchor_assistant = false;
              };
            ]
        | _ -> []
      in
      let shift_anchors offset anchors =
        List.map
          (fun anchor ->
            { anchor with anchor_row = anchor.anchor_row + offset })
          anchors
      in
      let render_children () =
        List.fold_left
          (fun (lines, summaries, anchors) child ->
            let child_lines, child_summaries, child_anchors =
              render_node ~level:(level + 1) ctx child
            in
            let offset = List.length lines in
            ( append_tail lines child_lines,
              append_tail summaries (shift_spans offset child_summaries),
              append_tail anchors (shift_anchors offset child_anchors) ))
          ([], [], [])
          (List.filter
             (function
               | TEntry entry -> not (is_pending entry) | TGroup _ -> true)
             children)
      in
      let body =
        match kind with
      | GReasoning ->
          if ctx.rc_thinking = Show then render_children ()
          else
            let parts =
              filter_map_tail (fun entry -> entry.te_part) entries
            in
            let thoughts =
              List.filter
                (function
                  | Message.Reasoning { text; _ } ->
                      reasoning_content text <> ""
                  | _ -> false)
                parts
            in
            if thoughts = [] then ([], [], [])
            else if not expanded && not ctx.rc_expanded_reasoning then
              let message_completed =
                if completed then Some 0L else None
              in
              let lines =
                reasoning_group_lines ~color:ctx.rc_color
                  ~theme:ctx.rc_theme ~animations:ctx.rc_animations
                  ~frame:ctx.rc_frame ?message_completed ~hovered
                  ~width:ctx.rc_width parts
              in
              ( lines,
                [ own_span (List.length lines) false ],
                group_anchor (List.length lines) )
            else
              (* expanded: "- Thought..." row, bodies in a
                 paddingLeft-3 box (group-view.tsx); each mounted
                 thought registers its part anchor (ThoughtEntry) *)
              let message_completed =
                if completed then Some 0L else None
              in
              let header =
                reasoning_group_lines ~color:ctx.rc_color
                  ~theme:ctx.rc_theme ~animations:ctx.rc_animations
                  ~frame:ctx.rc_frame ?message_completed ~expanded:true
                  ~hovered ~width:ctx.rc_width parts
              in
              let bodies, body_anchors =
                List.fold_left
                  (fun (lines, anchors) entry ->
                    match entry.te_part with
                    | Some (Message.Reasoning { text; time_completed; _ }) ->
                        let content = reasoning_content text in
                        if content = "" then (lines, anchors)
                        else
                          (* ThoughtEntry: paddingLeft-3 box, left
                             border in decrease(background.raised),
                             paddingLeft 1 *)
                          let border_fg =
                            Tui_theme.decrease ctx.rc_theme
                              ctx.rc_theme.Tui_theme.background_raised_base
                              1
                          in
                          let block =
                            ""
                            :: (markdown_lines ~color:ctx.rc_color
                                  ~theme:ctx.rc_theme ~mode:ctx.rc_markdown
                                  ~fg:ctx.rc_theme.Tui_theme.text_muted
                                  ~width:(max 1 (ctx.rc_width - 5)) content
                                |> map_tail (fun line ->
                                       "   "
                                       ^ styled ~color:ctx.rc_color border_fg
                                           "\u{2503}"
                                       ^ " "
                                       ^ thinking_recolor
                                           ~color:ctx.rc_color
                                           ~theme:ctx.rc_theme line))
                          in
                          ignore time_completed;
                          let anchors =
                            match entry_anchor_target entry with
                            | Some target ->
                                anchors
                                @ [
                                    {
                                      anchor_target = target;
                                      (* marginTop 1: the blank row
                                         above the thought box *)
                                      anchor_row =
                                        List.length header
                                        + List.length lines + 1;
                                      anchor_height =
                                        List.length block - 1;
                                      anchor_message_id =
                                        Message.id entry.te_message;
                                      anchor_assistant = true;
                                    };
                                  ]
                            | None -> anchors
                          in
                          (append_tail lines block, anchors)
                    | _ -> (lines, anchors))
                  ([], []) entries
              in
              let lines = append_tail header bodies in
              ( lines,
                [ own_span (List.length lines) true ],
                group_anchor (List.length lines) @ body_anchors )
      | GExploration ->
          let tools =
            List.filter
              (fun entry ->
                match entry.te_part with
                | Some (Message.Tool _) -> true
                | _ -> false)
              kept_entries
          in
          if tools = [] then ([], [], [])
          else if ctx.rc_grouping = Grouping_none then render_children ()
          else
            let all_done =
              List.for_all
                (fun entry ->
                  match entry.te_part with
                  | Some (Message.Tool { time_completed; _ }) ->
                      time_completed <> None
                  | _ -> true)
                tools
            in
            let done_ = completed || all_done in
            let label = exploration_label kept_entries done_ in
            let row =
              inline_tool_row ~color:ctx.rc_color ~theme:ctx.rc_theme
                ~width:ctx.rc_width
                ~animations:ctx.rc_animations ~frame:ctx.rc_frame
                ?row_fg:
                  (if hovered then Some ctx.rc_theme.Tui_theme.text_base
                   else None)
                ~spinner:(not done_)
                ~icon:(if done_ then "\u{2192}" else "\u{2731}")
                ~pending:label ~complete:done_ label
            in
            if expanded then
              let child_lines, child_summaries, child_anchors =
                render_children ()
              in
              let lines = append_tail row child_lines in
              ( lines,
                own_span (List.length lines) true
                :: shift_spans (List.length row) child_summaries,
                group_anchor (List.length lines)
                @ shift_anchors (List.length row) child_anchors )
            else
              ( row,
                [ own_span (List.length row) false ],
                group_anchor (List.length row) )
      | GInstructions ->
          let files =
            List.fold_left
              (fun acc entry ->
                List.fold_left
                  (fun acc path ->
                    if List.mem path acc then acc else path :: acc)
                  acc
                  (instruction_paths_of_message entry.te_message))
              [] entries
          in
          let count = List.length files in
          (* group-view.tsx InstructionsGroup: the header row
             always mounts (even at 0 files, no Show guard on
             the count) and expanded mounts Children mode
             "normal" directly under it, no gap/margin *)
          let label =
            Printf.sprintf "Instructions: %d %s" count
              (if count = 1 then "file" else "files")
          in
          let row =
            inline_tool_row ~color:ctx.rc_color ~theme:ctx.rc_theme
              ~width:ctx.rc_width ~icon:"\u{25c8}" ~pending:""
              ?row_fg:
                (if hovered then Some ctx.rc_theme.Tui_theme.text_base
                 else None)
              ~complete:true label
          in
          if expanded then
            let child_lines, child_summaries, child_anchors =
              render_children ()
            in
            let lines = append_tail row child_lines in
            ( lines,
              own_span (List.length lines) true
              :: shift_spans (List.length row) child_summaries,
              group_anchor (List.length lines)
              @ shift_anchors (List.length row) child_anchors )
          else
            ( row,
              [ own_span (List.length row) false ],
              group_anchor (List.length row) )
      | GActivity ->
          let label, active = activity_summary kept_entries completed in
          if label = "" then ([], [], [])
          else
            let row =
              inline_tool_row ~color:ctx.rc_color ~theme:ctx.rc_theme
                ~width:ctx.rc_width
                ~animations:ctx.rc_animations ~frame:ctx.rc_frame
                ?row_fg:
                  (if hovered then Some ctx.rc_theme.Tui_theme.text_base
                   else None)
                ~spinner:((not expanded) && active)
                ~icon:(if expanded then "\u{2212}" else "+")
                ~pending:label ~complete:true label
            in
            if expanded then
              (* box gap 1 marginTop 1 between summary and each
                 child group/entry *)
              let child_blocks =
                children
                |> List.filter (function
                     | TEntry entry -> not (is_pending entry)
                     | TGroup _ -> true)
                |> List.map (render_node ~level:(level + 1) ctx)
                |> List.filter (fun (lines, _, _) -> lines <> [])
              in
              let lines, summaries, anchors =
                List.fold_left
                  (fun (lines, summaries, anchors)
                       (child_lines, child_summaries, child_anchors) ->
                    let offset = List.length lines + 1 in
                    ( append_tail lines ("" :: child_lines),
                      append_tail summaries
                        (shift_spans offset child_summaries),
                      append_tail anchors
                        (shift_anchors offset child_anchors) ))
                  (row, [ own_span 0 true ], []) child_blocks
              in
              let summaries =
                match summaries with
                | own :: rest ->
                    { own with span_height = List.length lines } :: rest
                | [] -> summaries
              in
              ( lines,
                summaries,
                group_anchor (List.length lines) @ anchors )
            else
              ( row,
                [ own_span (List.length row) false ],
                group_anchor (List.length row) )
      in
      with_pending body)

(* Render the projection into per-message chunks (summary lines
   land in the chunk of the group's first entry; a footer keeps
   its blank separator when its chunk already has lines).
   Returns chunks in message order plus summary rows as
   (key, chunk_index, offset_in_chunk). *)
let render_projection ctx messages =
  let entries =
    entries_of_messages ~verbosity:ctx.rc_verbosity
      ~turn_tokens:ctx.rc_turn_tokens messages
  in
  let nodes = build_nodes ~pending_tools:ctx.rc_pending_tools entries in
  let chunk_of_message =
    let table = Hashtbl.create 64 in
    List.iteri
      (fun index message -> Hashtbl.replace table (Message.id message) index)
      messages;
    fun message ->
      Option.value (Hashtbl.find_opt table (Message.id message)) ~default:0
  in
  let chunks = Array.make (List.length messages) [] in
  let summaries = ref [] in
  let anchors = ref [] in
  List.iter
    (fun node ->
      let lines, node_summaries, node_anchors = render_node ctx node in
      if lines <> [] then begin
        let first_entry =
          match node_entries node with
          | entry :: _ -> entry
          | [] -> assert false
        in
        let chunk_index = chunk_of_message first_entry.te_message in
        (* SessionRowView marginTop 1: footer and turn-usage
           rows keep a blank row above them inside a chunk *)
        let separated =
          (first_entry.te_footer || first_entry.te_turn_usage <> None)
          && chunks.(chunk_index) <> []
        in
        let lines = if separated then "" :: lines else lines in
        let offset =
          List.length chunks.(chunk_index) + if separated then 1 else 0
        in
        chunks.(chunk_index) <- append_tail chunks.(chunk_index) lines;
        List.iter
          (fun span ->
            summaries :=
              ( { span with span_offset = offset + span.span_offset },
                chunk_index )
              :: !summaries)
          node_summaries;
        List.iter
          (fun anchor ->
            anchors :=
              ( { anchor with anchor_row = anchor.anchor_row + offset },
                chunk_index )
              :: !anchors)
          node_anchors
      end)
    nodes;
  (* Chunks are built per history index; the display order is
     the rows.ts projection order, so a running compaction's
     chunk (and its span/anchor chunk indices) moves after the
     non-pending chunks it was admitted before. *)
  if pending_compactions_last messages == messages then
    (Array.to_list chunks, List.rev !summaries, List.rev !anchors)
  else
    let rest, pending =
      List.fold_left
        (fun (rest, pending) (index, message) ->
          if running_compaction_message message then
            (rest, index :: pending)
          else (index :: rest, pending))
        ([], [])
        (List.mapi (fun index message -> (index, message)) messages)
    in
    let order = List.rev_append rest (List.rev pending) in
    let display_position = Array.make (List.length messages) 0 in
    List.iteri (fun pos index -> display_position.(index) <- pos) order;
    ( List.map (fun index -> chunks.(index)) order,
      List.rev_map
        (fun (span, chunk_index) -> (span, display_position.(chunk_index)))
        !summaries,
      List.rev_map
        (fun (anchor, chunk_index) ->
          (anchor, display_position.(chunk_index)))
        !anchors )

(* Permission-blocked tool parts: (part id, warning-colored).
   The id partitions the tool out of its group; the flag is
   useToolPermission's color gate (autoaccept suppresses it
   unless the ask is required). *)
let pending_tools_digest pending_tools =
  String.concat ","
    (List.map
       (fun (id, warning) -> id ^ if warning then ":w" else ":")
       pending_tools)

let make_render_ctx ?(color = true) ?(theme = Tui_theme.default)
    ?(thinking = Hide) ?(tps = true) ?(turn_tokens = Turn_tokens_off)
    ?(expanded_reasoning = false)
    ?(expanded_groups = []) ?(markdown = Rendered) ?(animations = not (Gc_policy.minimal_ui ()))
    ?(frame = 0) ?(agent_colors = []) ?(session_agent = "build")
    ?(new_designs = true) ?model_name ?duration
    ?(copy_icons = false) ?copied_id ?diff_view ?diff_wrap ?(pending = false)
    ?(verbosity = Low) ?(grouping = Grouping_auto)
    ?(compaction_fold = false) ?hovered_key ?find ?(subagent_costs = [])
    ?(model_names = []) ?(subagent_running = []) ?(pending_tools = [])
    ?directory ?terminal_width ?session_label
    ?(session_link_targets = false) ?file_link
    ?(file_link_targets = false) ~width messages =
  {
    rc_color = color;
    rc_theme = theme;
    rc_thinking = thinking;
    rc_tps = tps;
    rc_turn_tokens = turn_tokens;
    rc_expanded_reasoning = expanded_reasoning;
    rc_expanded_groups = expanded_groups;
    rc_markdown = markdown;
    rc_animations = animations;
    rc_frame = frame;
    rc_agent_colors = agent_colors;
    rc_session_agent = session_agent;
    rc_new_designs = new_designs;
    rc_model_name = model_name;
    rc_duration = duration;
    rc_copy_icons = copy_icons;
    rc_copied_id = copied_id;
    rc_diff_view = diff_view;
    rc_diff_wrap = diff_wrap;
    rc_pending = pending;
    rc_width = width;
    rc_terminal_width = Option.value terminal_width ~default:width;
    rc_verbosity = verbosity;
    rc_grouping = grouping;
    rc_compaction_fold = compaction_fold;
    rc_hovered_key = hovered_key;
    rc_find = find;
    rc_subagent_costs = subagent_costs;
    rc_model_names = model_names;
    rc_subagent_running = subagent_running;
    rc_pending_tools = List.map fst pending_tools;
    rc_permission_tools =
      List.filter_map
        (fun (id, warning) -> if warning then Some id else None)
        pending_tools;
    rc_directory = directory;
    rc_metrics = turn_metrics_map messages;
    rc_session_label = session_label;
    rc_session_link_targets = session_link_targets;
    (* file paths link by default against the session
       directory; an explicit resolver overrides *)
    rc_file_link =
      (match file_link with
       | Some _ as given -> given
       | None ->
           Option.map
             (fun directory -> File_preview.resolver ~directory)
             directory);
    rc_file_link_targets = file_link_targets;
  }

let message_lines ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs ?model_name
    ?duration ?tokens_per_second ?copy_icon ?diff_view ?diff_wrap ?pending
    ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width (message : Message.t) =
  let ctx =
    make_render_ctx ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
      ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs ?model_name
      ?duration ~copy_icons:(copy_icon <> None)
      ?copied_id:
        (match copy_icon with
         | Some `Check -> Some (Message.id message)
         | _ -> None)
      ?diff_view ?diff_wrap ?pending ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width [ message ]
  in
  let ctx =
    match tokens_per_second with
    | None -> ctx
    | Some value ->
        let metrics = Hashtbl.copy ctx.rc_metrics in
        let duration, _ =
          Option.value
            (Hashtbl.find_opt metrics (Message.id message))
            ~default:(None, None)
        in
        Hashtbl.replace metrics (Message.id message) (duration, Some value);
        { ctx with rc_metrics = metrics }
  in
  match render_projection ctx [ message ] with
  | [ lines ], _, _ -> lines
  | _ -> []

(* History-body height of one message chunk: its lines plus one
   blank separator. An empty chunk (every part folded into a
   group owned by an earlier message) contributes nothing --
   the original renders one row per group/entry with a single
   marginTop gap (SessionRowView), so grouped messages must not
   each leave a blank line behind or the next row (e.g. a
   Running command summary) floats far below its group. *)
let chunk_height lines =
  match lines with [] -> 0 | _ -> List.length lines + 1

(* Session-link mention ids per message, memoized by id + text
   lengths (a streaming text part grows under one id): the
   per-frame external digest must not rescan history text for
   "ses_", only resolve the labels of messages that mention a
   session. Bounded; a clear just rescans on demand. *)
let session_mention_ids_cache : (string, string list) Hashtbl.t =
  Hashtbl.create 256

let session_mention_ids_of message =
  let texts =
    match message with
    | Message.Assistant { content; _ } ->
        List.filter_map
          (function Message.Text { text; _ } -> Some text | _ -> None)
          content
    | Message.Compaction { status; _ } -> (
        match status with
        | Message.Compaction_running { summary }
        | Message.Compaction_completed { summary; _ } ->
            [ summary ]
        | Message.Compaction_failed _ -> [])
    | _ -> []
  in
  match texts with
  | [] -> []
  | _ ->
      let key =
        Message.id message ^ "|"
        ^ String.concat ","
            (List.map (fun t -> string_of_int (String.length t)) texts)
      in
      (match Hashtbl.find_opt session_mention_ids_cache key with
       | Some ids -> ids
       | None ->
           let ids =
             List.concat_map
               (fun text ->
                 if contains text "ses_" then
                   List.map
                     (fun m -> m.Session_mention.id)
                     (Session_mention.mentions text)
                 else [])
               texts
             |> List.fold_left
                  (fun acc id ->
                    if List.mem id acc then acc else acc @ [ id ])
                  []
           in
           if Hashtbl.length session_mention_ids_cache > 16384 then
             Hashtbl.clear session_mention_ids_cache;
           Hashtbl.replace session_mention_ids_cache key ids;
           ids)


(* Label fingerprint over every mentioned session seen so far,
   for the span/anchor caches whose heights wrap on @label
   lengths; empty until a mention renders. *)
let session_label_fingerprint = function
  | None -> ""
  | Some label_of ->
      let parts =
        Hashtbl.fold
          (fun _ ids acc ->
            List.fold_left
              (fun acc id ->
                if List.mem_assoc id acc then acc
                else
                  (id, Option.value (label_of id) ~default:"-") :: acc)
              acc ids)
          session_mention_ids_cache []
      in
      (match parts with
       | [] -> ""
       | _ ->
           "|ses:"
           ^ String.concat "\000"
               (List.map (fun (id, label) -> id ^ "=" ^ label)
                  (List.sort compare parts)))

(* Summary rows in history-body coordinates (each non-empty chunk
   followed by one blank separator): (group key, row). The app
   maps a click on a summary row back to its disclosure key. *)
let group_summary_rows ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs ?model_name
    ?duration ?copy_icons ?diff_view ?diff_wrap ?verbosity ?grouping ?compaction_fold ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages =
  let ctx =
    make_render_ctx ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
      ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs ?model_name
      ?duration ?copy_icons ?diff_view ?diff_wrap ?verbosity ?grouping ?compaction_fold ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages
  in
  let chunks, summaries, _anchors = render_projection ctx messages in
  let starts =
    let _, starts =
      List.fold_left
        (fun (offset, acc) lines ->
          (offset + chunk_height lines, offset :: acc))
        (0, []) chunks
    in
    Array.of_list (List.rev starts)
  in
  summaries
  |> List.filter (fun (span, _) -> user_hover_message span.span_key = None)
  |> concat_map_tail (fun (span, chunk_index) ->
         let first = starts.(chunk_index) + span.span_offset in
         let tool_key =
           List.exists
             (fun prefix -> starts_with prefix span.span_key)
             [
               "error ";
               "details ";
               "shell ";
               "execute ";
               "shellmsg ";
               "subagent:";
               "notice:";
             ]
         in
         if tool_key && span.span_height > 1 then
           List.init span.span_height (fun i -> (span.span_key, first + i))
         else [ (span.span_key, first) ])

(* Summary spans in history-body coordinates: span_offset is the
   header row. Few-entry cache like timeline_anchors (split view
   alternates two histories per frame): the
   sticky header asks every frame while scrolled up, and heights
   depend only on the key below plus the catalog names and
   subagent costs beside it (color/theme/frame never change a
   row count; the footer and subagent row wrap on the rest). *)
let group_summary_spans_cache :
    (Message.t list * string * (string * string * string) list
     * (string * float) list * summary_span list)
    list
    ref =
  ref []

let group_summary_spans ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs ?model_name
    ?duration ?copy_icons ?diff_view ?diff_wrap ?verbosity ?grouping ?compaction_fold ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages =
  let cache_key =
    Printf.sprintf "%d|%s|%s|%s|%s|%s|%b|%b|%s|%s|%s|%s" width
      (match verbosity with
       | Some Low -> "low"
       | Some Medium -> "medium"
       | Some High -> "high"
       | None -> "low")
      (match grouping with
       | Some Grouping_none -> "none"
       | _ -> "auto")
      (match thinking with Some Show -> "show" | _ -> "hide")
      (match markdown with Some Source -> "source" | _ -> "rendered")
      (String.concat "," (Option.value expanded_groups ~default:[]))
      (Option.value expanded_reasoning ~default:false)
      (Option.value compaction_fold ~default:false)
      (match diff_view with
       | Some Unified -> "unified"
       | Some Split -> "split"
       | _ -> "auto")
      (match diff_wrap with Some Wrap_none -> "nowrap" | _ -> "wrap")
      (match find with
       | Some find -> Option.value find.fv_found ~default:""
       | None -> "")
      (Option.value directory ~default:"")
    ^ "|"
    ^ string_of_turn_tokens
        (Option.value turn_tokens ~default:Turn_tokens_off)
    (* a running child suppresses the subagent error span, so
       the running set is part of what the spans depend on *)
    ^ "|"
    ^ String.concat "," (Option.value subagent_running ~default:[])
    ^ "|pend:"
    ^ pending_tools_digest (Option.value pending_tools ~default:[])
    ^ "|term:"
    ^ string_of_int (Option.value terminal_width ~default:width)
    (* height inputs the footer / subagent row wrap on: the
       tps segment, a duration override, and the copy icon;
       the catalog names and subagent costs ride beside the
       key below (physical compare first, so a stable catalog
       costs O(1) a frame) *)
    ^ Printf.sprintf "|tps:%b|dur:%s|copy:%b"
        (Option.value tps ~default:true)
        (match duration with Some d -> string_of_int d | None -> "")
        (Option.value copy_icons ~default:false)
    ^ session_label_fingerprint session_label
  in
  let model_names = Option.value model_names ~default:[] in
  let subagent_costs = Option.value subagent_costs ~default:[] in
  match
    List.find_opt
      (fun (cached_messages, cached_key, cached_names, cached_costs, _) ->
        cached_messages == messages && cached_key = cache_key
        && (cached_names == model_names || cached_names = model_names)
        && cached_costs = subagent_costs)
      !group_summary_spans_cache
  with
  | Some (_, _, _, _, spans) -> spans
  | None ->
      let ctx =
        make_render_ctx ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
          ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs ?model_name
          ?duration ?copy_icons ?diff_view ?diff_wrap ?verbosity ?grouping ?compaction_fold ?find ~subagent_costs ~model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages
      in
      let chunks, summaries, _anchors = render_projection ctx messages in
      let starts =
        let _, starts =
          List.fold_left
            (fun (offset, acc) lines ->
              (offset + chunk_height lines, offset :: acc))
            (0, []) chunks
        in
        Array.of_list (List.rev starts)
      in
      let spans =
        List.map
          (fun (span, chunk_index) ->
            {
              span with
              span_offset = starts.(chunk_index) + span.span_offset;
            })
          summaries
      in
      group_summary_spans_cache :=
        (messages, cache_key, model_names, subagent_costs, spans)
        :: (let rec take n = function
              | [] -> []
              | _ when n <= 0 -> []
              | x :: rest -> x :: take (n - 1) rest
            in
            take 3 !group_summary_spans_cache);
      spans

(* anchors.ts createTimelineAnchors().list(): mounted part/group
   anchors in history-body coordinates, sorted by row, height > 0
   only. The app saves/restores tab scroll by these targets. *)
(* Few-entry anchor cache: save/restore/jump ask in bursts
   over one history; heights depend only on the key below plus
   the catalog names and subagent costs beside it
   (color/theme/frame never change a row count).
   The history list is physically stable across frames
   (Session.history cache), so identity is a sound key. *)
let timeline_anchors_cache :
    (Message.t list * string * (string * string * string) list
     * (string * float) list * timeline_anchor list)
    list
    ref =
  ref []

let timeline_anchors ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs ?model_name
    ?duration ?copy_icons ?diff_view ?diff_wrap ?verbosity ?grouping ?compaction_fold ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages =
  let cache_key =
    Printf.sprintf "%d|%s|%s|%s|%s|%s|%b|%b|%s|%s|%s|%s" width
      (match verbosity with
       | Some Low -> "low"
       | Some Medium -> "medium"
       | Some High -> "high"
       | None -> "low")
      (match grouping with
       | Some Grouping_none -> "none"
       | _ -> "auto")
      (match thinking with Some Show -> "show" | _ -> "hide")
      (match markdown with Some Source -> "source" | _ -> "rendered")
      (String.concat "," (Option.value expanded_groups ~default:[]))
      (Option.value expanded_reasoning ~default:false)
      (Option.value compaction_fold ~default:false)
      (match diff_view with
       | Some Unified -> "unified"
       | Some Split -> "split"
       | _ -> "auto")
      (match diff_wrap with Some Wrap_none -> "nowrap" | _ -> "wrap")
      (match find with
       | Some find -> Option.value find.fv_found ~default:""
       | None -> "")
      (Option.value directory ~default:"")
    ^ "|"
    ^ string_of_turn_tokens
        (Option.value turn_tokens ~default:Turn_tokens_off)
    (* a running child suppresses the subagent row's expanded
       error (InlineTool: error only while not running), so the
       running set is part of what the anchor heights depend on,
       as in group_summary_spans above *)
    ^ "|"
    ^ String.concat "," (Option.value subagent_running ~default:[])
    ^ "|pend:"
    ^ pending_tools_digest (Option.value pending_tools ~default:[])
    ^ "|term:"
    ^ string_of_int (Option.value terminal_width ~default:width)
    (* height inputs the footer / subagent row wrap on: the
       tps segment, a duration override, and the copy icon;
       the catalog names and subagent costs ride beside the
       key below (physical compare first, so a stable catalog
       costs O(1) a frame) *)
    ^ Printf.sprintf "|tps:%b|dur:%s|copy:%b"
        (Option.value tps ~default:true)
        (match duration with Some d -> string_of_int d | None -> "")
        (Option.value copy_icons ~default:false)
    ^ session_label_fingerprint session_label
  in
  let model_names = Option.value model_names ~default:[] in
  let subagent_costs = Option.value subagent_costs ~default:[] in
  match
    List.find_opt
      (fun (cached_messages, cached_key, cached_names, cached_costs, _) ->
        cached_messages == messages && cached_key = cache_key
        && (cached_names == model_names || cached_names = model_names)
        && cached_costs = subagent_costs)
      !timeline_anchors_cache
  with
  | Some (_, _, _, _, anchors) -> anchors
  | None ->
  let ctx =
    make_render_ctx ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
      ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs ?model_name
      ?duration ?copy_icons ?diff_view ?diff_wrap ?verbosity ?grouping ?compaction_fold ?find ~subagent_costs ~model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages
  in
  let chunks, _summaries, anchors = render_projection ctx messages in
  let starts =
    let _, starts =
      List.fold_left
        (fun (offset, acc) lines ->
          (offset + chunk_height lines, offset :: acc))
        (0, []) chunks
    in
    Array.of_list (List.rev starts)
  in
  let anchors =
    anchors
    |> List.map (fun (anchor, chunk_index) ->
           {
             anchor with
             anchor_row = starts.(chunk_index) + anchor.anchor_row;
           })
    |> List.filter (fun anchor -> anchor.anchor_height > 0)
    |> List.sort (fun a b -> compare a.anchor_row b.anchor_row)
  in
  timeline_anchors_cache :=
    (messages, cache_key, model_names, subagent_costs, anchors)
    :: (let rec take n = function
          | [] -> []
          | _ when n <= 0 -> []
          | x :: rest -> x :: take (n - 1) rest
        in
        take 3 !timeline_anchors_cache);
  anchors

(* Completed-message render cache: history messages are immutable
   and physically identical across frames, so their laid-out
   lines (markdown parse + wrap + syntax highlight) are computed
   once per (message, width, display params, theme). Messages
   with frame-dependent content (running/streaming tools,
   unfinished reasoning, running shell/compaction) bypass it so
   spinners keep animating. Bounded: LRU eviction past 65536
   entries / 48MB (clear-all cliffed long sessions; the caps
   must stay above realistic history length or every frame
   re-renders the evicted tail -- measured 862MB of allocation
   per frame at 60k messages when the caps thrashed, which is
   exactly the send/stream GC spike that kills the process
   under a tight memory limit). *)
type message_cache_entry = {
  (* Content fingerprint, not physical identity: switching tabs
     reloads sessions from the store, so equal messages arrive as
     fresh objects and a physical check missed every entry,
     re-rendering the whole history (markdown included) on every
     tab switch back. Completed messages are immutable, so a
     digest of the marshaled value is a sound equality check. *)
  mutable cached_message : Message.t;
  cached_fingerprint : string;
  cached_theme : Tui_theme.t;
  cached_params : string;
  cached_context : string;
  cached_metric : int option * float option;
  cached_lines : string list;
}

let message_cache =
  (* low-memory mode: 16 MB; past it LRU eviction re-renders
     only the evicted (least recently drawn) messages *)
  bounded_cache ~entry_cap:65536
    ~byte_cap:
      (* 32 tier: 1 MB -- with height_cache only the visible
         messages' lines are asked for each frame *)
      (Gc_policy.by_tier ~full:(48 * 1024) ~t128:(16 * 1024) ~t64:(6 * 1024)
         ~t32:1024 ()
      * 1024)
    ~size_of:(fun entry -> lines_bytes entry.cached_lines)

let dbg_miss = ref 0
let dbg_dynamic = ref 0
let dbg_miss_bytes = ref 0

(* Per-message row count, kept apart from the rendered lines: the
   windowed body (render_messages_window) needs every chunk's
   height for the scroll total but the lines of the visible ones
   only. With a transcript larger than the line cache (2 MB at
   --mem 32) the line cache thrashed and every frame, the 1 s idle
   tick included, re-rendered the whole history (~100 ms a frame,
   7-11 % idle CPU, first key after idle ~100-140 ms). Heights are
   a few words per message; validated like the line cache. *)
type height_entry = {
  mutable h_message : Message.t;
  h_fingerprint : string;
  h_theme : Tui_theme.t;
  h_params : string;
  h_context : string;
  h_metric : int option * float option;
  h_height : int;
}

(* --mem 64 and below only, where the line cache is small enough
   to thrash on a long transcript. Larger tiers keep the eager path:
   their line cache holds realistic histories, and the lazy chunks
   cost a few words per message per frame (60k-message history:
   22 -> 53 MB allocated per frame, test_memfix). *)
let windowed_heights = lazy (Gc_policy.tight ())

let height_cache =
  (* params/context strings are shared with the frame, not owned:
     ~ record + node + key + digest per entry *)
  bounded_cache ~entry_cap:65536
    ~byte_cap:(Gc_policy.by_tier ~full:4096 ~t128:4096 ~t64:2048 ~t32:1024 () * 1024)
    ~size_of:(fun _ -> 120)

let message_static = function
  | Message.Assistant { content; time_completed; retry; _ } ->
      (* AssistantRetry's countdown is a function of wall time
         (ceil((at - now) / 1000) on a 1s interval), so a
         retrying assistant bypasses the cache even when its
         content has settled; caching froze "Retrying in Ns". *)
      retry = None
      && List.for_all
        (function
          | Message.Tool { state; _ } -> (
              match state with
              | Message.Completed { metadata; _ } -> (
                  (* a background shell call keeps spinning and
                     streaming output after its part completed;
                     caching its lines froze both at turn end *)
                  let metadata = Option.value metadata ~default:[] in
                  if json_string metadata "status" = Some "running" then
                    match json_string metadata "shellID" with
                    | Some shell_id when shell_id <> "" ->
                        not (shell_job_running shell_id)
                    | _ -> true
                  else true)
              | Message.Error _ -> true
              | Message.Streaming _ | Message.Running _ -> false)
          | Message.Reasoning { time_completed = tc; _ } ->
              tc <> None || time_completed <> None
          | Message.Text _ | Message.Compaction_part _ -> true)
        content
  | Message.Shell { status; _ } -> status <> "running"
  | Message.Compaction { status; _ } -> (
      match status with Message.Compaction_running _ -> false | _ -> true)
  | _ -> true

let message_cache_id = Message.id

(* Per-message rendered chunks (separator blank line not
   included); windowed rendering slices these so a frame only
   concatenates visible lines, not the whole history. *)
(* Projection structure cache: history lists are physically
   stable across frames (Session.history cache), so nodes/chunk
   assignment/signatures are built once per (messages, verbosity).
   Disclosure state rides in the per-chunk cache params.
   A few slots, not one: split view alternates two histories
   every frame (2-3 chunk passes per pane), and a single slot
   rebuilt entries/nodes/signatures for BOTH histories on every
   pass -- 200ms split frames vs 3.6ms single on 300-turn panes
   (user 2026-12-31). Slots hold node/signature arrays only;
   the messages they reference are the sessions' own. *)
let projection_cache_cap =
  Gc_policy.by_tier ~full:4 ~t128:4 ~t64:2 ~t32:2 ()

let projection_cache :
    (Message.t list * verbosity * turn_tokens_mode * string list
     * transcript_node list array * string array * bool array
     * Message.t list array)
    list
    ref =
  ref []

let message_chunks_lazy ?color ?theme ?thinking ?(tps = true)
    ?(turn_tokens = Turn_tokens_off) ?expanded_reasoning
    ?(expanded_groups = []) ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?(copy_icons = false) ?copied_id ?diff_view ?diff_wrap
    ?(verbosity = Low) ?(grouping = Grouping_auto)
    ?(compaction_fold = false) ?hovered_key ?find ?(subagent_costs = [])
    ?(model_names = []) ?(subagent_running = []) ?(pending_tools = [])
    ?directory ?terminal_width ?session_label ~width messages =
  let thinking_mode = Option.value thinking ~default:Hide in
  let theme_value = Option.value theme ~default:Tui_theme.default in
  let ctx =
    make_render_ctx ?color ?theme ?thinking ~tps ~turn_tokens
      ?expanded_reasoning
      ~expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs ?model_name
      ?duration ~copy_icons ?copied_id ?diff_view ?diff_wrap ~verbosity
      ~grouping ~compaction_fold ?hovered_key ?find ~subagent_costs ~model_names
      ~subagent_running ~pending_tools ?directory ?terminal_width ?session_label ~width messages
  in
  let params =
    Printf.sprintf "%d|%b|%s|%b|%b|%s|%s|%b|%s|%s|%s|%s" width
      (Option.value color ~default:true)
      (match thinking_mode with Show -> "show" | Hide -> "hide")
      tps
      (Option.value expanded_reasoning ~default:false)
      (String.concat "," expanded_groups)
      (match markdown with Some Source -> "source" | _ -> "rendered")
      (Option.value animations ~default:true)
      (Option.value model_name ~default:"")
      (match duration with Some d -> string_of_int d | None -> "")
      (string_of_verbosity verbosity)
      (match grouping with Grouping_auto -> "auto" | Grouping_none -> "none")
    ^ "|fold:"
    ^ (if compaction_fold then "1" else "0")
    ^ "|"
    ^ (match diff_view with
       | Some Split -> "split"
       | Some Unified -> "unified"
       | _ -> "auto")
    ^ "|"
    ^ (match diff_wrap with Some Wrap_none -> "nowrap" | _ -> "wrap")
    ^ "|dir:" ^ Option.value directory ~default:""
    ^ "|turn_tokens:" ^ string_of_turn_tokens turn_tokens
    ^ "|term:"
    ^ string_of_int (Option.value terminal_width ~default:width)
  in
  let metric_of message =
    Option.value
      (Hashtbl.find_opt ctx.rc_metrics (Message.id message))
      ~default:(None, None)
  in
  let copy_state_of message =
    if not copy_icons then ""
    else
      let carries_glyph =
        match message with
        | Message.Assistant _ -> true
        | Message.Compaction
            { status = Message.Compaction_completed { summary; _ }; _ } ->
            js_trim summary <> ""
        | _ -> false
      in
      if not carries_glyph then ""
      else if copied_id = Some (Message.id message) then "|check"
      else "|copy"
  in
  (* Params variants are frame constants: concatenating params
     per message per frame allocated a fresh string for every
     history entry. The cache key carries width + copy-state
     only -- the rest of params/context/metric/theme are
     validated against the stored entry. Width must be in the
     key: with a bare-id key, switching width overwrote the
     entry, so returning to a seen width (resize, sidebar
     toggle) re-rendered the whole history (stutter R3). The
     cache is in-memory only and stays under its existing
     65536-entry / 48MB caps, now split across widths. *)
  let params_copy = params ^ "|copy" in
  let params_check = params ^ "|check" in
  (* The params digest rides in the cache key, not only in
     entry validation: two call paths in one frame whose
     params differ (e.g. one passing ~directory, one not --
     the 0.1.191 regression) otherwise evict each other's
     entry for every message, re-rendering the whole history
     per frame. Distinct params now keep distinct entries
     under the same bounded caps; validation below still
     checks the full params/context/metric/theme. *)
  let params_key = "|" ^ Digest.to_hex (Digest.string params) in
  (* Find paint/badge/force-open and the subagent row's cost,
     model name and running state are external inputs: only the
     chunks they touch carry them in params, so a cost tick or a
     Find move never re-renders the whole history. The message
     fingerprint already covers the row's own input (model
     reference, description, child id). *)
  let find_counts =
    match find with
    | None -> None
    | Some find ->
        let table = Hashtbl.create 64 in
        List.iter
          (fun (id, count) -> Hashtbl.replace table id count)
          find.fv_counts;
        Some (find, table)
  in
  (* The footer / limit notice / model-switched row resolve the
     message's own model in the catalog (AssistantFooter's
     ctx.models() lookup, switchLabel), so the resolved name is
     an external input of those chunks: without it in params a
     history first rendered before the catalog landed kept the
     "provider/id" label forever.  Memoized per distinct model
     so a long history does not rescan the catalog per frame. *)
  let catalog_names = Hashtbl.create 16 in
  let catalog_name (model : Message.model_ref) =
    let key = (model.providerID, model.id) in
    match Hashtbl.find_opt catalog_names key with
    | Some name -> name
    | None ->
        let name =
          List.find_map
            (fun (provider, id, name) ->
              if provider = model.providerID && id = model.id then
                Some name
              else None)
            model_names
        in
        Hashtbl.replace catalog_names key name;
        name
  in
  (* The footer's limit notice reads its reset instant against
     the local calendar day (usage-limits.ts formatReset: "3:00 PM
     today" vs "Dec 24, 3:00 PM"), so an errored assistant chunk
     is a function of the current local date as well as of the
     message: without the day in its params a session left open
     across midnight kept yesterday's "Resets ... today" until
     some unrelated param changed.  Computed once per frame;
     only errored assistants carry it, so the rest of the
     history still cache-hits across the rollover. *)
  let local_day =
    let tm = Unix.localtime (Unix.gettimeofday ()) in
    Printf.sprintf "|day:%04d-%02d-%02d" (tm.Unix.tm_year + 1900)
      (tm.Unix.tm_mon + 1) tm.Unix.tm_mday
  in
  let external_digest message =
    (* AssistantFooter colors by the message's own agent and
       UserMessage's border by the session's agent
       (context/local.tsx agent.color over the visible-agent
       list): the resolved color is an external input of those
       chunks, or a history first rendered before the agent list
       landed (or before an agent switch) keeps colors[0]. *)
    let agent_part =
      let resolved id =
        "|agent:"
        ^ Tui_theme.to_hex
            (agent_color_of theme_value ~new_designs:ctx.rc_new_designs
               ~agent_colors:ctx.rc_agent_colors id)
      in
      match message with
      | Message.Assistant { agent; error = None; _ } -> resolved agent
      | Message.User _ -> resolved ctx.rc_session_agent
      | _ -> ""
    in
    let day_part =
      match message with
      | Message.Assistant { error = Some _; retry = None; _ } -> local_day
      | _ -> ""
    in
    let catalog_part =
      if model_names = [] then ""
      else
        match message with
        | Message.Assistant { model; _ }
        | Message.ModelSelected { model; _ } -> (
            match catalog_name model with
            | Some name -> "|model:" ^ name
            | None -> "")
        | _ -> ""
    in
    let find_part =
      match find_counts with
      | None -> ""
      | Some (find, table) ->
          let id = Message.id message in
          let count =
            Option.value (Hashtbl.find_opt table id) ~default:0
          in
          let found = find.fv_found = Some id in
          if count = 0 && not found then ""
          else
            let current =
              match find.fv_current with
              | Some (mid, part_id, occurrence) when mid = id ->
                  part_id ^ ":" ^ string_of_int occurrence
              | _ -> "-"
            in
            Printf.sprintf "|find:%s:%d:%s:%b" find.fv_query count
              current found
    in
    let subagent_part =
      if
        subagent_costs = [] && model_names = []
        && subagent_running = []
      then ""
      else
        match message with
        | Message.Assistant { content; _ } ->
            content
            |> List.filter_map (function
                 | Message.Tool { name; state; _ }
                   when canonical_tool_name name = "subagent" ->
                     let input = tool_input state in
                     let metadata = tool_metadata state in
                     let child_id =
                       match json_string metadata "sessionID" with
                       | Some _ as v -> v
                       | None -> (
                           match json_string metadata "sessionId" with
                           | Some _ as v -> v
                           | None ->
                               if Message.tool_state_status state = "error"
                               then None
                               else json_string input "sessionID")
                     in
                     let cost =
                       match child_id with
                       | Some id ->
                           Option.value
                             (List.assoc_opt id subagent_costs)
                             ~default:0.
                       | None -> 0.
                     in
                     let running =
                       match child_id with
                       | Some id -> List.mem id subagent_running
                       | None -> false
                     in
                     Some
                       (Printf.sprintf "%s:%.4f:%b:%s%s"
                          (Option.value child_id ~default:"-") cost
                          running
                          (Option.value
                             (subagent_model_label
                                (json_string input "model") model_names)
                             ~default:"")
                          (* a completed subagent tool whose child
                             still runs renders a spinner: the frame
                             is an external input of the chunk, or
                             the cached lines freeze the glyph *)
                          (if running && ctx.rc_animations then
                             ":" ^ string_of_int ctx.rc_frame
                           else ""))
                 | _ -> None)
            |> String.concat ","
            |> fun joined ->
            if joined = "" then "" else "|sub:" ^ joined
        | _ -> ""
    in
    let pending_part =
      if pending_tools = [] then ""
      else
        match message with
        | Message.Assistant { content; _ } ->
            let hits =
              List.filter
                (fun (id, _) ->
                  List.exists
                    (function
                      | Message.Tool { id = tool_id; _ } -> tool_id = id
                      | _ -> false)
                    content)
                pending_tools
            in
            if hits = [] then ""
            else "|pend:" ^ pending_tools_digest hits
        | _ -> ""
    in
    (* A settled tool can still spin: InlineToolRow shows the
       pending spinner while neither complete nor failed holds
       (a permission-denied generic tool, a completed row whose
       headline input is empty), and an exploration group spins
       while not completed (some tool part has no
       time.completed).  A reasoning group (thinking hidden)
       spins the same way while not completed: build_nodes
       completes it only when a later row closes it or every
       thought carries time.completed, so a settled assistant
       (message time.completed set, no closing row after the
       group) whose reasoning part has no time.completed keeps
       the Thinking spinner.  message_static treats both chunks
       as settled, so without the frame in params the cache
       froze the glyph at its first frame.  Only chunks carrying
       such a part pay the per-frame re-render; a reasoning
       group already closed by a later row does not spin, but
       conservatively carrying the frame there only re-renders
       that one chunk. *)
    let spin_part =
      if not ctx.rc_animations then ""
      else
        match message with
        | Message.Assistant { content; _ }
          when List.exists
                 (function
                   | Message.Tool { name; state; time_completed; _ } -> (
                       match state with
                       | Message.Streaming _ | Message.Running _ ->
                           false
                       | Message.Completed _ | Message.Error _ ->
                           let input = tool_input state in
                           let metadata = tool_metadata state in
                           let failed =
                             match state with
                             | Message.Error { error; _ } ->
                                 let message =
                                   Tui_util.strip_ansi error.message
                                 in
                                 message <> ""
                                 && not (denied_error message)
                             | _ -> false
                           in
                           let nonempty key =
                             match json_string input key with
                             | Some value -> value <> ""
                             | None -> false
                           in
                           (exploration_tool name
                            && time_completed = None)
                           || (not failed
                               &&
                               match tool_display name with
                               | "read" -> not (nonempty "path")
                               | "write" ->
                                   Message.tool_state_status state
                                   <> "completed"
                                   && not (nonempty "path")
                               | "glob" | "grep" ->
                                   not (nonempty "pattern")
                               | "webfetch" -> not (nonempty "url")
                               | "websearch" -> not (nonempty "query")
                               | "subagent" ->
                                   not (nonempty "description")
                               | "skill" -> (
                                   match json_string metadata "name" with
                                   | Some value -> value = ""
                                   | None -> not (nonempty "id"))
                               | "question" ->
                                   List.assoc_opt "answers" metadata
                                   = None
                                   &&
                                   (match
                                      List.assoc_opt "questions" input
                                    with
                                   | Some (Message.Array items) ->
                                       not
                                         (List.exists
                                            (function
                                              | Message.Object fields -> (
                                                  match
                                                    json_string fields
                                                      "question"
                                                  with
                                                  | Some q -> q <> ""
                                                  | None -> false)
                                              | _ -> false)
                                            items)
                                   | _ -> true)
                               | "generic" ->
                                   Message.tool_state_status state
                                   <> "completed"
                               | _ -> false))
                   | Message.Reasoning { text; time_completed; _ } ->
                       ctx.rc_thinking = Hide
                       && time_completed = None
                       && reasoning_content text <> ""
                   | _ -> false)
                 content ->
            "|spin:" ^ string_of_int ctx.rc_frame
        | _ -> ""
    in
    (* The hovered row's color is an external input of the
       chunk painting it: without it the cached chunk kept
       the resting color under the pointer (and kept the hover
       color after the pointer left).  Only that chunk carries
       it, so a pointer move never re-renders the history. *)
    let hover_part =
      match ctx.rc_hovered_key with
      | Some key when hover_owner_message key = Some (Message.id message) ->
          "|hover:" ^ key
      | _ -> ""
    in
    (* session-link labels are an external input of exactly the
       chunks mentioning a session: a label landing/changing
       re-renders those chunks only (rerunInlineHook), and
       resolving here triggers the deduped sync for unknown ids
       even while the chunk itself is cache-hot *)
    let session_link_part =
      match ctx.rc_session_label with
      | None -> ""
      | Some label_of -> (
          match session_mention_ids_of message with
          | [] -> ""
          | ids ->
              "|ses:"
              ^ String.concat "\000"
                  (List.map
                     (fun id ->
                       id ^ "="
                       ^ Option.value (label_of id) ~default:"-")
                     ids))
    in
    agent_part ^ day_part ^ catalog_part ^ find_part ^ subagent_part
    ^ session_link_part
    ^ pending_part ^ spin_part ^ hover_part
  in
  (* Grouping flattens entries across messages
     (grouping/session.ts projectEntries), so a group renders in
     its first entry's chunk while its header/children read
     external inputs of the later messages in the group (the
     exploration spinner, a subagent row's cost, a pending row's
     warning color): the chunk params carry the external digest
     of those grouped neighbours too, or the owner chunk freezes
     them at its first render. *)
  let params_of message grouped_neighbours =
    let base =
      match copy_state_of message with
      | "|copy" -> params_copy
      | "|check" -> params_check
      | _ -> params
    in
    let digest =
      external_digest message
      ^ String.concat "" (List.map external_digest grouped_neighbours)
    in
    match digest with "" -> base | digest -> base ^ digest
  in
  (* Projection nodes assigned to the chunk of their first entry;
     a chunk's lines also depend on grouped neighbours, so the
     cache signature covers every node touching the chunk. *)
  (* Only the projection-cache miss path needs the id->index
     table; building it (with Hashtbl resizes) on every frame
     was a top allocator on long histories. *)
  let chunk_index_of =
    let table = lazy (
      let table = Hashtbl.create (max 64 (List.length messages)) in
      List.iteri
        (fun index message ->
          Hashtbl.replace table (Message.id message) index)
        messages;
      table)
    in
    fun message ->
      Option.value
        (Hashtbl.find_opt (Lazy.force table) (Message.id message))
        ~default:0
  in
  let entry_signature entry =
    let part_sig =
      match entry.te_part with
      | Some (Message.Tool { id; name; state; time_completed; _ }) ->
          Printf.sprintf "tool:%s:%s:%s:%b" id name
            (Message.tool_state_status state)
            (time_completed <> None)
      | Some (Message.Reasoning { text; time_completed; _ }) ->
          Printf.sprintf "reasoning:%b:%s" (time_completed <> None)
            (Option.value (fst (reasoning_summary (reasoning_content text)))
               ~default:"")
      | Some (Message.Text _) -> "text"
      | _ -> "message"
    in
    let usage_sig =
      match entry.te_turn_usage with
      | None -> ""
      | Some (steps, previous) ->
          let step_sig message =
            match message with
            | Message.Assistant { tokens; model; finish; _ } ->
                Printf.sprintf "%s:%s/%s/%s:%s:%s" (Message.id message)
                  model.Message.providerID model.id
                  (Option.value model.variant ~default:"")
                  (Option.value finish ~default:"")
                  (match tokens with
                   | Some tokens ->
                       Printf.sprintf "%.0f,%.0f,%.0f,%.0f,%.0f"
                         tokens.Message.input tokens.output tokens.reasoning
                         tokens.cache_read tokens.cache_write
                   | None -> "-")
            | _ -> Message.id message
          in
          "|usage:"
          ^ String.concat ";" (List.map step_sig steps)
          ^ ":"
          ^ (match previous with
             | Some (read, model) ->
                 Printf.sprintf "%.0f:%s/%s/%s" read model.Message.providerID
                   model.id
                   (Option.value model.variant ~default:"")
             | None -> "-")
    in
    Printf.sprintf "%s:%d:%b:%s:%s%s" (Message.id entry.te_message)
      entry.te_part_index entry.te_footer part_sig
      (String.concat "," (instruction_paths_of_message entry.te_message))
      usage_sig
  in
  let node_signature node =
    match node with
    | TEntry entry -> "entry:" ^ entry_signature entry
    | TGroup { kind; children; completed; key } ->
        let kind_name =
          match kind with
          | GActivity -> "activity"
          | GReasoning -> "reasoning"
          | GExploration -> "exploration"
          | GInstructions -> "instructions"
        in
        Printf.sprintf "group:%s:%s:%b:%s" kind_name key completed
          (concat_map_tail node_entries children
           |> map_tail entry_signature |> String.concat ";")
  in
  let chunk_nodes, chunk_signatures, chunk_static, chunk_neighbours =
    match
      List.find_opt
        (fun ( cached_messages,
               cached_verbosity,
               cached_turn_tokens,
               cached_pending_tools,
               nodes,
               _,
               _,
               _ ) ->
          cached_messages == messages && cached_verbosity = verbosity
          && cached_turn_tokens = turn_tokens
          && cached_pending_tools = ctx.rc_pending_tools
          && Array.length nodes = List.length messages)
        !projection_cache
    with
    | Some (_, _, _, _, nodes, signatures, static, neighbours) ->
        (nodes, signatures, static, neighbours)
    | None ->
        let entries =
          entries_of_messages ~verbosity ~turn_tokens messages
        in
        let nodes =
          build_nodes ~pending_tools:ctx.rc_pending_tools entries
        in
        let chunk_nodes = Array.make (List.length messages) [] in
        let chunk_signatures = Array.make (List.length messages) [] in
        let chunk_static = Array.make (List.length messages) true in
        (* distinct non-owner messages whose entries render in
           each chunk (grouped neighbours), for params_of *)
        let chunk_neighbours = Array.make (List.length messages) [] in
        List.iter
          (fun node ->
            match node with
            | TEntry entry ->
                let owner = chunk_index_of entry.te_message in
                chunk_nodes.(owner) <- node :: chunk_nodes.(owner);
                if not (message_static entry.te_message) then
                  chunk_static.(owner) <- false
            | TGroup _ ->
                let node_entries_list = node_entries node in
                (match node_entries_list with
                 | [] -> ()
                 | first :: _ ->
                     let owner = chunk_index_of first.te_message in
                     chunk_nodes.(owner) <- node :: chunk_nodes.(owner);
                     let signature = node_signature node in
                     let static =
                       List.for_all
                         (fun entry -> message_static entry.te_message)
                         node_entries_list
                     in
                     let touched =
                       List.fold_left
                         (fun acc entry ->
                           let index = chunk_index_of entry.te_message in
                           if List.mem index acc then acc else index :: acc)
                         [] node_entries_list
                     in
                     List.iter
                       (fun index ->
                         chunk_signatures.(index) <-
                           signature :: chunk_signatures.(index);
                         if not static then chunk_static.(index) <- false)
                       touched;
                     List.iter
                       (fun entry ->
                         if
                           chunk_index_of entry.te_message <> owner
                           && not
                                (List.exists
                                   (fun neighbour ->
                                     Message.id neighbour
                                     = Message.id entry.te_message)
                                   chunk_neighbours.(owner))
                         then
                           chunk_neighbours.(owner) <-
                             entry.te_message
                             :: chunk_neighbours.(owner))
                       node_entries_list))
          nodes;
        Array.iteri
          (fun index nodes -> chunk_nodes.(index) <- List.rev nodes)
          chunk_nodes;
        Array.iteri
          (fun index neighbours ->
            chunk_neighbours.(index) <- List.rev neighbours)
          chunk_neighbours;
        (* Join contexts once at build time: re-concatenating the
           signature list for every message on every frame was
           pure allocation churn proportional to history length. *)
        let chunk_contexts =
          Array.map
            (fun signatures -> String.concat "|" (List.rev signatures))
            chunk_signatures
        in
        projection_cache :=
          ( messages,
            verbosity,
            turn_tokens,
            ctx.rc_pending_tools,
            chunk_nodes,
            chunk_contexts,
            chunk_static,
            chunk_neighbours )
          :: (let rec take n = function
                | [] -> []
                | _ when n <= 0 -> []
                | (cached, _, _, _, _, _, _, _) :: rest
                  when cached == messages ->
                    take n rest
                | x :: rest -> x :: take (n - 1) rest
              in
              take (projection_cache_cap - 1) !projection_cache);
        (chunk_nodes, chunk_contexts, chunk_static, chunk_neighbours)
  in
  (* Hoisted out of the per-message loop: a render_chunk /
     fingerprint closure per history message per frame was a
     top frame allocator even when every chunk cache-hit. *)
  let render_chunk index =
    let lines = ref [] in
    List.iter
      (fun node ->
        let node_lines, _, _ = render_node ctx node in
        if node_lines <> [] then begin
          let first_entry =
            match node_entries node with
            | entry :: _ -> entry
            | [] -> assert false
          in
          let node_lines =
            if
              (first_entry.te_footer || first_entry.te_turn_usage <> None)
              && !lines <> []
            then "" :: node_lines
            else node_lines
          in
          lines := append_tail !lines node_lines
        end)
      chunk_nodes.(index);
    !lines
  in
  let width_key = "|" ^ string_of_int width in
  let fingerprint = ref None in
  let fingerprint_of message =
    match !fingerprint with
    | Some value -> value
    | None ->
        let value = Digest.string (Marshal.to_string message []) in
        fingerprint := Some value;
        value
  in
  let rec chunks_loop index acc = function
    | [] -> List.rev acc
    | message :: rest ->
      let metric = metric_of message in
      (* The turn-usage summary row hovers like a group header,
         but its key names the turn's first step while the row
         paints in the flushing message's chunk, so the hover
         rides that chunk's params by entry (hover_owner_message
         cannot name it).  Only scanned while such a row is
         hovered, and only the painting chunk carries it. *)
      let params =
        let base = params_of message chunk_neighbours.(index) in
        match ctx.rc_hovered_key with
        | Some key
          when (String.length key > 11
                && String.sub key 0 11 = "turn-usage:"
                && List.exists
                     (function
                       | TEntry entry ->
                           turn_usage_entry_key entry = Some key
                       | TGroup _ -> false)
                     chunk_nodes.(index))
               ||
               (* ExecuteCallView / InlineTool hover likewise:
                  the key names the tool part (execute call,
                  generic details, execute dialog row), which may
                  paint in a grouped neighbour's chunk; a
                  subagent row's key names its child session, so
                  match the entry whose call resolves to it *)
               (let part_id =
                  match execute_call_hover_part key with
                  | Some _ as part -> part
                  | None -> (
                      match inline_tool_hover_part key with
                      | Some _ as part -> part
                      | None -> shell_hover_part key)
                in
                match part_id with
                | Some part_id ->
                    List.exists
                      (fun node ->
                        List.exists
                          (fun entry ->
                            match entry.te_part with
                            | Some (Message.Tool { id; _ }) ->
                                id = part_id
                            | _ -> false)
                          (node_entries node))
                      chunk_nodes.(index)
                | None -> (
                    match subagent_hover_child key with
                    | Some child ->
                        List.exists
                          (fun node ->
                            List.exists
                              (fun entry ->
                                match entry.te_part with
                                | Some
                                    (Message.Tool { name; state; _ })
                                  when tool_display name = "subagent" ->
                                    let metadata =
                                      tool_metadata state
                                    in
                                    let child_id =
                                      match
                                        json_string metadata
                                          "sessionID"
                                      with
                                      | Some _ as v -> v
                                      | None -> (
                                          match
                                            json_string metadata
                                              "sessionId"
                                          with
                                          | Some _ as v -> v
                                          | None ->
                                              if
                                                Message
                                                .tool_state_status
                                                  state
                                                = "error"
                                              then None
                                              else
                                                json_string
                                                  (tool_input state)
                                                  "sessionID")
                                    in
                                    child_id = Some child
                                | _ -> false)
                              (node_entries node))
                          chunk_nodes.(index)
                    | None -> false)) ->
            base ^ "|hover:" ^ key
        | _ -> base
      in
      let context = chunk_signatures.(index) in
      let entry =
        if not chunk_static.(index) then begin
          incr dbg_dynamic;
          let lines = render_chunk index in
          (message, chunk_height lines, Lazy.from_val lines)
        end
        else begin
          let key =
            message_cache_id message ^ width_key ^ copy_state_of message
            ^ params_key
          in
          fingerprint := None;
          if not (Lazy.force windowed_heights) then begin
            let lines =
              match cache_find message_cache key with
              | Some entry
                when (entry.cached_message == message
                     || entry.cached_fingerprint = fingerprint_of message)
                     && entry.cached_theme == theme_value
                     && entry.cached_params = params
                     && entry.cached_context = context
                     && entry.cached_metric = metric ->
                  entry.cached_message <- message;
                  entry.cached_lines
              | _ ->
                  incr dbg_miss;
                  let lines = render_chunk index in
                  cache_put message_cache key
                    {
                      cached_message = message;
                      cached_fingerprint = fingerprint_of message;
                      cached_theme = theme_value;
                      cached_params = params;
                      cached_context = context;
                      cached_metric = metric;
                      cached_lines = lines;
                    };
                  lines
            in
            (message, chunk_height lines, Lazy.from_val lines)
          end
          else begin
            (* own fingerprint cell: the lazy lines may be forced
               after chunks_loop has moved to another message, so
               the shared per-iteration cell cannot be used here *)
            let fp = ref None in
            let fingerprint_of () =
              match !fp with
              | Some value -> value
              | None ->
                  let value = Digest.string (Marshal.to_string message []) in
                  fp := Some value;
                  value
            in
            let render_and_cache () =
              incr dbg_miss;
              let lines = render_chunk index in
              dbg_miss_bytes := !dbg_miss_bytes + lines_bytes lines;
              let fingerprint = fingerprint_of () in
              cache_put message_cache key
                {
                  cached_message = message;
                  cached_fingerprint = fingerprint;
                  cached_theme = theme_value;
                  cached_params = params;
                  cached_context = context;
                  cached_metric = metric;
                  cached_lines = lines;
                };
              (lines, fingerprint)
            in
            let line_entry () =
              match cache_find message_cache key with
              | Some entry
                when (entry.cached_message == message
                     || entry.cached_fingerprint = fingerprint_of ())
                     && entry.cached_theme == theme_value
                     && entry.cached_params = params
                     && entry.cached_context = context
                     && entry.cached_metric = metric ->
                  entry.cached_message <- message;
                  Some entry
              | _ -> None
            in
            (* lines from the line cache (or rendered and cached),
               with the fingerprint they were validated/stored under *)
            let lines_now () =
              match line_entry () with
              | Some entry -> (entry.cached_lines, entry.cached_fingerprint)
              | None -> render_and_cache ()
            in
            match cache_find height_cache key with
            | Some entry
              when (entry.h_message == message
                   || entry.h_fingerprint = fingerprint_of ())
                   && entry.h_theme == theme_value
                   && entry.h_params = params
                   && entry.h_context = context
                   && entry.h_metric = metric ->
                entry.h_message <- message;
                (message, entry.h_height, lazy (fst (lines_now ())))
            | _ ->
                let lines, fingerprint = lines_now () in
                let height = chunk_height lines in
                cache_put height_cache key
                  {
                    h_message = message;
                    h_fingerprint = fingerprint;
                    h_theme = theme_value;
                    h_params = params;
                    h_context = context;
                    h_metric = metric;
                    h_height = height;
                  };
                (message, height, Lazy.from_val lines)
          end
        end
      in
      chunks_loop (index + 1) (entry :: acc) rest
  in
  (* Display order is the rows.ts projection order (see
     pending_compactions_last): per-message chunks are cached by
     message, only their sequence moves. *)
  let chunks = chunks_loop 0 [] messages in
  if pending_compactions_last messages == messages then chunks
  else
    let rest, pending =
      List.fold_left
        (fun (rest, pending) ((message, _, _) as chunk) ->
          if running_compaction_message message then
            (rest, chunk :: pending)
          else (chunk :: rest, pending))
        ([], []) chunks
    in
    List.rev_append rest (List.rev pending)

let message_chunks_tagged ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
    ?verbosity ?grouping ?compaction_fold ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages =
  message_chunks_lazy ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
    ?verbosity ?grouping ?compaction_fold ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages
  |> map_tail (fun (message, _, lines) -> (message, Lazy.force lines))

let message_chunks ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
    ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages =
  message_chunks_lazy ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
    ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages
  |> map_tail (fun (_, _, lines) -> Lazy.force lines)

(* (message id, copy-glyph row) for every assistant chunk and
   every finished compaction summary chunk, rows 0-based within
   the history body (each non-empty chunk followed by one blank
   separator). The glyph row is the chunk's last line in both
   cases (assistant footer / summary-end copy row); a folded
   compaction's last line is its divider, which carries no
   glyph, so the app layer's glyph check rejects it. The app
   layer maps a click on the copy glyph back to its message
   with this. *)
let assistant_footer_rows ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?copied_id ?diff_view ?diff_wrap ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width
    messages =
  let chunks =
    message_chunks_lazy ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
      ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
      ?model_name ?duration ~copy_icons:true ?copied_id ?diff_view ?diff_wrap ?verbosity
      ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages
  in
  (* chunk_height = lines + 1 separator, so the last line of a
     non-empty chunk is at start + height - 2; no lines needed *)
  let _, rows =
    List.fold_left
      (fun (start, acc) (message, height, _) ->
        let acc =
          match message with
          | Message.Assistant _ when height > 0 ->
              (Message.id message, start + height - 2) :: acc
          | Message.Compaction
              {
                status = Message.Compaction_completed { summary; _ };
                _;
              }
            when height > 0 && js_trim summary <> "" ->
              (Message.id message, start + height - 2) :: acc
          | _ -> acc
        in
        (start + height, acc))
      (0, []) chunks
  in
  List.rev rows

(* (message id, start row, chunk height) in history-body
   coordinates: the app layer anchors scroll position across
   disclosure toggles / verbosity changes / auto-folds with
   these (routes/session setGroupExpanded + the fold effect keep
   the header, or the reader's place, on its viewport row). *)
let message_row_starts ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
    ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs
    ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages =
  let chunks =
    message_chunks_lazy ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
      ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
      ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
      ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs
      ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages
  in
  let _, rows =
    List.fold_left
      (fun (start, acc) (message, height, _) ->
        (start + height, (Message.id message, start, height) :: acc))
      (0, []) chunks
  in
  List.rev rows

let render_messages ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
    ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages =
  message_chunks ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
    ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages
  |> concat_map_tail (function
       | [] -> []
       | lines -> append_tail lines [ "" ])


(* Window over the chunk stream (each non-empty chunk followed
   by one blank separator line): returns (total_lines, offset_used,
   visible_lines). [offset] None sticks to the bottom. Only
   visible lines are concatenated; off-screen chunks cost one
   cache lookup + length each. *)
let render_messages_window ?color ?theme ?thinking ?tps ?turn_tokens
    ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
    ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
    ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width ~height ~offset messages =
  (* heights for all, lines only for the chunks the window shows *)
  let chunks =
    message_chunks_lazy ?color ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
      ?expanded_groups ?markdown ?animations ?frame ?agent_colors ?session_agent ?new_designs
      ?model_name ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap
      ?verbosity ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?pending_tools ?directory ?terminal_width ?session_label ~width messages
  in
  let total =
    List.fold_left (fun acc (_, height, _) -> acc + height) 0 chunks
  in
  let height = max 0 height in
  let max_offset = max 0 (total - height) in
  let offset =
    match offset with
    | None -> max_offset
    | Some offset -> max 0 (min offset max_offset)
  in
  let rec slice pos remaining acc = function
    | [] -> List.rev acc
    | (_, chunk_len, lines) :: rest ->
        if remaining <= 0 then List.rev acc
        else if pos + chunk_len <= offset then
          slice (pos + chunk_len) remaining acc rest
        else begin
          let lines = Lazy.force lines in
          let skip = max 0 (offset - pos) in
          let take = min remaining (chunk_len - skip) in
          let visible =
            (* drop/take stop early: filtering a 34k-line chunk
               per frame to keep 40 rows is pure churn *)
            let rec drop n = function
              | [] -> []
              | _ :: rest when n > 0 -> drop (n - 1) rest
              | xs -> xs
            in
            let from_lines =
              Tui_util.take_tail take (drop skip lines)
            in
            if skip + take > List.length lines
               && List.length from_lines < take
            then append_tail from_lines [ "" ]
            else from_lines
          in
          slice (pos + chunk_len) (remaining - take)
            (List.rev_append visible acc) rest
        end
  in
  (total, offset, slice 0 height [] chunks)

(* Scan marked lines (\002<id>\003 shown \004) for the link
   target covering ([row], [col]): rows in order, carrying an
   open link across wraps so every row segment of a wrapped
   label resolves. Click-time only; the marked lines are
   scanned, never painted. *)
let link_at_marked_lines ~row ~col lines =
  if row < 0 || col < 0 then None
  else begin
    (* scan rows in order, carrying an open link across wraps *)
    let open_target = ref None in
    let found = ref None in
    List.iteri
      (fun r line ->
        if !found = None && r <= row then begin
          let n = String.length line in
          let i = ref 0 in
          let cell = ref 0 in
          while !i < n do
            let c = line.[!i] in
            if c = '\002' || c = '\005' then begin
              match
                String.index_from_opt line (!i + 1)
                  (if c = '\002' then '\003' else '\006')
              with
              | Some stop ->
                  let target =
                    String.sub line (!i + 1) (stop - !i - 1)
                  in
                  open_target :=
                    Some
                      (if c = '\002' then `Session target
                       else `File target);
                  i := stop + 1
              | None -> i := n
            end
            else if c = '\004' then begin
              open_target := None;
              incr i
            end
            else if c = '\027' && !i + 1 < n && line.[!i + 1] = '[' then begin
              let j = ref (!i + 2) in
              while !j < n && not (line.[!j] >= '@' && line.[!j] <= '~') do
                incr j
              done;
              i := min n (!j + 1)
            end
            else begin
              let _, step = decode_cp line !i in
              let step = max 1 step in
              let w =
                Tui.text_width (String.sub line !i step)
              in
              if
                r = row && col >= !cell && col < !cell + max 1 w
              then found := !open_target;
              cell := !cell + w;
              i := !i + step
            end
          done
        end)
      lines;
    !found
  end

let chunk_lines_of ctx ~message_id messages =
  let entries =
    entries_of_messages ~verbosity:ctx.rc_verbosity
      ~turn_tokens:ctx.rc_turn_tokens messages
  in
  let nodes = build_nodes ~pending_tools:ctx.rc_pending_tools entries in
  let lines = ref [] in
  List.iter
    (fun node ->
      match node_entries node with
      | [] -> ()
      | first :: _ ->
          if Message.id first.te_message = message_id then begin
            let node_lines, _, _ = render_node ctx node in
            if node_lines <> [] then begin
              let node_lines =
                if
                  (first.te_footer || first.te_turn_usage <> None)
                  && !lines <> []
                then "" :: node_lines
                else node_lines
              in
              lines := append_tail !lines node_lines
            end
          end)
    nodes;
  !lines

(* session-link.ts targetAt: the session id whose link covers
   ([row], [col]) inside the chunk of [message_id] (row 0-based
   in the chunk, col in terminal cells from the chunk's left
   edge), or None. Re-renders only that chunk with link targets
   marked (\002<id>\003 shown \004); a wrapped link resolves on
   every row segment because the open target carries across
   rows until its end marker. Click-time only: the marked lines
   are scanned, never painted, and the marker flag rides the
   markdown cache key so they cannot leak into a frame. *)
let session_link_at ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors
    ?session_agent ?new_designs ?model_name ?duration ?copy_icons
    ?copied_id ?diff_view ?diff_wrap ?verbosity ?grouping
    ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names
    ?subagent_running ?pending_tools ?directory ?terminal_width
    ?session_label ~width ~message_id ~row ~col messages =
  if session_label = None || row < 0 || col < 0 then None
  else
    let ctx =
      make_render_ctx ~color:false ?theme ?thinking ?tps ?turn_tokens
        ?expanded_reasoning ?expanded_groups ?markdown ?animations
        ?frame ?agent_colors ?session_agent ?new_designs ?model_name
        ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap ?verbosity
        ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs
        ?model_names ?subagent_running ?pending_tools ?directory
        ?terminal_width ?session_label ~session_link_targets:true ~width
        messages
    in
    match
      link_at_marked_lines ~row ~col
        (chunk_lines_of ctx ~message_id messages)
    with
    | Some (`Session id) -> Some id
    | _ -> None

(* session-link.ts targetAt for a bare markdown document (the
   /btw Answer dialog: <markdown conceal ref={useSessionLinks()}>):
   re-render concealed with link targets marked and resolve the
   target covering ([row], [col]) in the rendered rows. Same
   click-time-only marker discipline as [session_link_at]. *)
let markdown_session_link_at ?theme ?session_label ~width ~row ~col text =
  if session_label = None || row < 0 || col < 0 then None
  else
    match
      markdown_lines ~color:false ?theme ~mode:Rendered ?session_label
        ~session_link_targets:true ~width text
      |> link_at_marked_lines ~row ~col
    with
    | Some (`Session id) -> Some id
    | _ -> None

(* File-path targetAt, parallel to [session_link_at]: the
   resolved absolute path whose file link covers ([row], [col])
   inside the chunk of [message_id]. Re-renders only that chunk
   with file targets marked (\005<path>\006 shown \004). *)
let file_link_at ?theme ?thinking ?tps ?turn_tokens ?expanded_reasoning
    ?expanded_groups ?markdown ?animations ?frame ?agent_colors
    ?session_agent ?new_designs ?model_name ?duration ?copy_icons
    ?copied_id ?diff_view ?diff_wrap ?verbosity ?grouping
    ?compaction_fold ?hovered_key ?find ?subagent_costs ?model_names
    ?subagent_running ?pending_tools ?directory ?terminal_width
    ?session_label ?file_link ~width ~message_id ~row ~col messages =
  if row < 0 || col < 0 then None
  else
    let ctx =
      make_render_ctx ~color:false ?theme ?thinking ?tps ?turn_tokens
        ?expanded_reasoning ?expanded_groups ?markdown ?animations
        ?frame ?agent_colors ?session_agent ?new_designs ?model_name
        ?duration ?copy_icons ?copied_id ?diff_view ?diff_wrap ?verbosity
        ?grouping ?compaction_fold ?hovered_key ?find ?subagent_costs
        ?model_names ?subagent_running ?pending_tools ?directory
        ?terminal_width ?session_label ?file_link
        ~file_link_targets:true ~width messages
    in
    if ctx.rc_file_link = None then None
    else
      match
        link_at_marked_lines ~row ~col
          (chunk_lines_of ctx ~message_id messages)
      with
      | Some (`File path) -> Some path
      | _ -> None

let markdown_file_link_at ?theme ?file_link ~width ~row ~col text =
  if file_link = None || row < 0 || col < 0 then None
  else
    match
      markdown_lines ~color:false ?theme ~mode:Rendered ?file_link
        ~file_link_targets:true ~width text
      |> link_at_marked_lines ~row ~col
    with
    | Some (`File path) -> Some path
    | _ -> None

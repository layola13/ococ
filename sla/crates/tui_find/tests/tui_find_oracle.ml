(* Differential oracle for the tui_find crate. Runs the
   original lib/tui_find.ml (extracted verbatim from git
   e5af7620 by the runner) against the s14pre Message type
   stub (real type shapes copied from lib/message.ml
   @e5af7620; tui_find reads only variant/base.id/text/
   status/content, so no stub behaviour is depended on)
   and mirrors the SLA harness rows line for line.

   The shown callback is a list-backed script consumed in
   call order with a call log, the same injection the SLA
   TfindShownHost models; a script that runs out answers
   None. *)

let line label value = Printf.printf "%s=%s\n" label value
let b v = if v then "1" else "0"

let esc s =
  let buf = Buffer.create (String.length s) in
  String.iter
    (fun c ->
      match c with
      | '\\' -> Buffer.add_string buf "\\\\"
      | '\n' -> Buffer.add_string buf "\\n"
      | '\r' -> Buffer.add_string buf "\\r"
      | '\t' -> Buffer.add_string buf "\\t"
      | c when Char.code c < 32 || Char.code c >= 127 ->
          Buffer.add_string buf (Printf.sprintf "\\x%02x" (Char.code c))
      | c -> Buffer.add_char buf c)
    s;
  Buffer.contents buf

let base id : Message.base = { id; metadata = None; time_created = 0L }

let user id text : Message.t =
  Message.User { base = base id; text; files = None; agents = None;
                 skills = None }

let compaction id status : Message.t =
  Message.Compaction { base = base id; reason = "auto"; status }

let running summary = Message.Compaction_running { summary }

let completed summary =
  Message.Compaction_completed
    { model = None; credentialID = None; native_messages = None;
      native_extra = []; summary; cost = None; tokens = None }

let failed type_ message =
  Message.Compaction_failed
    { error = { Message.type_; message; status = None;
                retryAfterMs = None; response_body = None };
      cost = None; tokens = None }

let text_part text : Message.assistant_content =
  Message.Text { text; native = None }

let reasoning_part : Message.assistant_content =
  Message.Reasoning
    { text = "needle reasoning"; native = None; time_created = None;
      time_completed = None }

let compaction_part : Message.assistant_content =
  Message.Compaction_part
    { provider = "p"; id = None; encrypted = None;
      text = Some "needle checkpoint" }

let tool_part : Message.assistant_content =
  Message.Tool
    { id = "call1"; name = "grep"; executed = None; native = None;
      state = Message.Streaming { input = "needle tool" };
      time_created = 0L; time_ran = None; time_completed = None }

let assistant id content : Message.t =
  Message.Assistant
    { base = base id; agent = "build";
      model = { Message.id = "m"; providerID = "p"; variant = None };
      credentialID = None; content; snapshot = None; finish = None;
      rawFinish = None; native = None; cost = None; tokens = None;
      error = None; retry = None; time_first_token = None;
      time_streamed = None; time_completed = None }

let system id text : Message.t =
  Message.System { base = base id; text; description = None }

let synthetic id text : Message.t =
  Message.Synthetic { base = base id; text; description = None }

let idle id : Message.t =
  Message.Idle { base = base id; outcome = "needle"; error = None }

let shell id : Message.t =
  Message.Shell
    { base = base id; shellID = "sh1"; command = "needle";
      status = "exited"; exit = None; output = None;
      time_completed = None }

let skill id : Message.t =
  Message.Skill { base = base id; skill = "s"; name = "n";
                  text = "needle skill" }

let agent_selected id : Message.t =
  Message.AgentSelected { base = base id; agent = "needle";
                          previous = None }

let model_selected id : Message.t =
  Message.ModelSelected
    { base = base id;
      model = { Message.id = "needle"; providerID = "p";
                variant = None };
      previous = None }

let location_switched id : Message.t =
  Message.LocationSwitched
    { base = base id;
      location = { Message.directory = "/needle"; workspaceID = None };
      projectID = None; subpath = None; previous = None }

let part_str (p : Tui_find.part) =
  Printf.sprintf "%s/%s/%s/%s" (esc p.message_id) (esc p.part_id)
    (b p.markdown) (esc p.text)

let parts_str parts = String.concat ";" (List.map part_str parts)

let match_str (m : Tui_find.match_) =
  Printf.sprintf "%s/%s/%d" (esc m.message_id) (esc m.part_id)
    m.occurrence

let matches_str ms = String.concat ";" (List.map match_str ms)

let ranges_str rs =
  String.concat ";"
    (List.map (fun (a, z) -> Printf.sprintf "%d-%d" a z) rs)

let opt_str = function None -> "none" | Some s -> "some:" ^ esc s

(* scripted shown callback + call log *)
let shown_script script =
  let rest = ref script in
  let calls = ref [] in
  let shown (part : Tui_find.part) =
    calls := (part.message_id ^ "/" ^ part.part_id) :: !calls;
    match !rest with
    | [] -> None
    | x :: xs -> rest := xs; x
  in
  (shown, fun () -> String.concat ";" (List.rev !calls))

let () =
  (* ---- parts_of_messages ---- *)
  let parts label messages =
    line label (parts_str (Tui_find.parts_of_messages messages))
  in
  parts "parts_empty" [];
  parts "parts_user" [ user "u1" "  Hello Needle  " ];
  parts "parts_user_empty" [ user "u1" ""; user "u2" "x" ];
  parts "parts_user_spaces" [ user "u1" "   " ];
  parts "parts_comp_running" [ compaction "c1" (running "  sum needle\n") ];
  parts "parts_comp_completed" [ compaction "c1" (completed "\tsum\t") ];
  parts "parts_comp_empty" [ compaction "c1" (completed "  \n ") ];
  parts "parts_comp_failed" [ compaction "c1" (failed "provider.x" "  boom needle ") ];
  parts "parts_comp_aborted" [ compaction "c1" (failed "aborted" "cancelled needle") ];
  parts "parts_comp_aborted_case" [ compaction "c1" (failed "Aborted" "not cancelled") ];
  parts "parts_comp_aborted_space" [ compaction "c1" (failed " aborted" "not cancelled") ];
  parts "parts_assistant"
    [ assistant "a1"
        [ text_part "  first needle "; reasoning_part;
          text_part "second"; tool_part; compaction_part;
          text_part "   "; text_part "third needle" ] ];
  parts "parts_assistant_none"
    [ assistant "a1" [ reasoning_part; tool_part ] ];
  parts "parts_assistant_empty" [ assistant "a1" [] ];
  parts "parts_others"
    [ system "s1" "needle"; synthetic "s2" "needle"; idle "i1";
      shell "sh1"; skill "sk1"; agent_selected "ag1";
      model_selected "mo1"; location_switched "lo1" ];
  parts "parts_mixed"
    [ user "u1" "needle user"; assistant "a1" [ text_part "needle a" ];
      compaction "c1" (completed "needle c"); user "u2" "" ];

  (* ---- pattern ---- *)
  let pattern label query = line label (opt_str (Tui_find.pattern query)) in
  pattern "pattern_empty" "";
  pattern "pattern_spaces" "  \t\n\r\x0c ";
  pattern "pattern_trim_lower" "  NeEdLe  ";
  pattern "pattern_inner" "\tA B\tC\n";
  pattern "pattern_non_ascii" "  \xc3\x89A\xc3\xa9Z  ";
  pattern "pattern_backslash" " A\\B ";

  (* ---- ranges / count_in ---- *)
  let ranges label text needle =
    line label
      (ranges_str (Tui_find.ranges text needle)
       ^ "|" ^ string_of_int (Tui_find.count_in text needle))
  in
  ranges "ranges_none" "needle needle" None;
  ranges "ranges_empty_needle" "needle" (Some "");
  ranges "ranges_longer" "ab" (Some "abc");
  ranges "ranges_empty_text" "" (Some "a");
  ranges "ranges_overlap_aaa" "aaa" (Some "aa");
  ranges "ranges_overlap_aaaa" "aaaa" (Some "aa");
  ranges "ranges_overlap_abab" "ababab" (Some "abab");
  ranges "ranges_case" "NeEdLe nEeDlE NEEDLE" (Some "needle");
  ranges "ranges_upper_needle" "needle NEEDLE" (Some "NEEDLE");
  ranges "ranges_mixed_needle" "needle" (Some "Needle");
  ranges "ranges_at_end" "xxneedle" (Some "needle");
  ranges "ranges_whole" "needle" (Some "needle");
  ranges "ranges_non_ascii" "\xc3\x89 \xc3\xa9 \xc3\x89" (Some "\xc3\x89");
  ranges "ranges_adjacent" "aXaXa" (Some "ax");
  ranges "ranges_newline" "a\nb\na\nb" (Some "a\nb");

  (* ---- matches_of_parts with scripted shown ---- *)
  let mk_part message_id part_id text markdown : Tui_find.part =
    { message_id; part_id; text; markdown }
  in
  let mop label script parts needle =
    let shown, calls = shown_script script in
    let ms = Tui_find.matches_of_parts ~shown parts needle in
    line label (matches_str ms ^ "|calls=" ^ calls ())
  in
  let sample_parts =
    [ mk_part "u1" "message" "needle needle" false;
      mk_part "a1" "text:0" "one needle" true;
      mk_part "a1" "text:1" "no hit" true ]
  in
  mop "mop_default_source" [] sample_parts (Some "needle");
  mop "mop_shown_counts" [ Some 1; Some 3; Some 0 ] sample_parts
    (Some "needle");
  mop "mop_shown_negative" [ Some (-2); Some (-1); Some 2 ]
    sample_parts (Some "needle");
  mop "mop_shown_mixed" [ None; Some 5 ] sample_parts (Some "needle");
  mop "mop_needle_none" [ Some 9; Some 9 ] sample_parts None;
  mop "mop_no_parts" [ Some 9 ] [] (Some "needle");
  mop "mop_shown_over_source" [ Some 4 ] [ mk_part "u1" "message" "x" false ]
    (Some "needle");

  (* ---- matches over messages ---- *)
  let matches label script messages query =
    let shown, calls = shown_script script in
    let ms = Tui_find.matches ~shown messages query in
    line label (matches_str ms ^ "|calls=" ^ calls ())
  in
  let transcript =
    [ user "u1" "Needle user needle";
      assistant "a1" [ text_part "needle a"; reasoning_part;
                       text_part "NEEDLE b needle" ];
      compaction "c1" (completed "needle summary");
      system "s1" "needle system" ]
  in
  matches "matches_basic" [] transcript " needle ";
  matches "matches_case_query" [] transcript "NEEDLE";
  matches "matches_empty_query" [ Some 3 ] transcript "   ";
  matches "matches_shown" [ Some 1; None; Some 0; Some 2 ] transcript
    "needle";
  matches "matches_no_hit" [] transcript "absent";

  (* ---- same_match ---- *)
  let mk_match message_id part_id occurrence : Tui_find.match_ =
    { message_id; part_id; occurrence }
  in
  let same label x y = line label (b (Tui_find.same_match x y)) in
  same "same_both_none" None None;
  same "same_left_none" None (Some (mk_match "a" "text:0" 0));
  same "same_right_none" (Some (mk_match "a" "text:0" 0)) None;
  same "same_equal" (Some (mk_match "a" "text:0" 1))
    (Some (mk_match "a" "text:0" 1));
  same "same_diff_id" (Some (mk_match "a" "text:0" 1))
    (Some (mk_match "b" "text:0" 1));
  same "same_diff_part" (Some (mk_match "a" "text:0" 1))
    (Some (mk_match "a" "text:1" 1));
  same "same_diff_occ" (Some (mk_match "a" "text:0" 1))
    (Some (mk_match "a" "text:0" 2));

  (* ---- counts ---- *)
  let counts label ms =
    line label
      (String.concat ";"
         (List.map
            (fun (id, n) -> esc id ^ "=" ^ string_of_int n)
            (Tui_find.counts ms)))
  in
  counts "counts_empty" [];
  counts "counts_single" [ mk_match "a" "text:0" 0 ];
  counts "counts_interleaved"
    [ mk_match "a" "text:0" 0; mk_match "b" "message" 0;
      mk_match "a" "text:1" 0; mk_match "c" "message" 0;
      mk_match "b" "message" 1; mk_match "a" "text:0" 1 ]

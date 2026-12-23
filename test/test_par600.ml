(* par600: transcript disclosure choices vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/index.tsx groupExpanded, context/session-tabs.tsx
   setGroupExpanded).

   Gap fixed: the original stores the reader's disclosure choice
   as an absolute boolean per group (sessionTabs.setGroupExpanded
   writes [groupID]: expanded); groupExpanded reads
   stored ?? (verbosity high && kind in exploration/instructions/
   compaction).  The replica stored only a flip relative to the
   high-verbosity default, so a choice made at one verbosity
   inverted at another: an exploration group expanded at medium
   collapsed on cycling to high, and one collapsed at high
   reopened at medium; same for a folded compaction summary.
   The app layer now records the absolute choice and re-derives
   the flip the renderer reads when verbosity changes. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par600: " ^ name)

let model : Message.model_ref = { providerID = "p"; id = "m"; variant = None }

let read_tool id path =
  Message.Tool
    {
      id;
      name = "read";
      executed = None;
      native = None;
      state =
        Message.Completed
          { input = [ ("path", Message.String path) ]; content = []; metadata = None };
      time_created = 0L;
      time_ran = None;
      time_completed = None;
    }

let compaction_message =
  Message.Compaction
    {
      base = Message.base ~id:"msg_compact_par600" ();
      reason = "auto";
      status =
        Message.Compaction_completed
          {
            summary = "summary body";
            model = None;
            credentialID = None;
            native_messages = None;
            native_extra = [];
            cost = None;
            tokens = None;
          };
    }

let make_state ~verbosity messages =
  let session = Session.create_new ~title:"par600" () in
  Session.add_user session "go";
  List.iter (fun m -> ignore (Session.add_message session m)) messages;
  let tui =
    Tui.create ~agent:"build" ~model:"m" ~provider:"p" ~directory:"/tmp"
      ~color_enabled:false ~compaction_fold:true ~session_verbosity:verbosity
      session
  in
  Tui_app.set_screens
    (Tui_app.create ~width:80 ~height:30 tui)
    {
      Tui_screens.default_data with
      session_verbosity = verbosity;
      experiments_config = [ ("compaction_fold", true) ];
    }

let cycle state = fst (Tui_app.dispatch_command state "session.verbosity.cycle")

let span_expanded state prefix =
  Tui_app.group_summary_spans_of state
  |> List.find_opt (fun (span : Tui_message.summary_span) ->
         String.length span.span_key >= String.length prefix
         && String.sub span.span_key 0 (String.length prefix) = prefix)
  |> Option.map (fun (span : Tui_message.summary_span) -> span.span_expanded)

let exploration_messages =
  [
    Message.assistant ~id:"msg_par600" ~agent:"build" ~model ~time_created:0L
      ~finish:"stop"
      [ read_tool "tool-a" "a.txt"; read_tool "tool-b" "b.txt" ];
  ]

let exploration_key state =
  Tui_app.group_summary_spans_of state
  |> List.find (fun (span : Tui_message.summary_span) ->
         String.length span.span_key > 12
         && String.sub span.span_key 0 12 = "exploration:")
  |> fun span -> span.Tui_message.span_key

(* expanded at medium stays expanded at high *)
let () =
  let state = make_state ~verbosity:"medium" exploration_messages in
  check "exploration collapsed by default at medium"
    (span_expanded state "exploration:" = Some false);
  let state = Tui_app.toggle_group state (exploration_key state) in
  check "exploration expanded by reader at medium"
    (span_expanded state "exploration:" = Some true);
  let state = cycle state in
  check "verbosity high" (state.screens.session_verbosity = "high");
  check "reader-expanded exploration stays expanded at high"
    (span_expanded state "exploration:" = Some true)

(* collapsed at high stays collapsed at medium *)
let () =
  let state = make_state ~verbosity:"high" exploration_messages in
  check "exploration expanded by default at high"
    (span_expanded state "exploration:" = Some true);
  let state = Tui_app.toggle_group state (exploration_key state) in
  check "exploration collapsed by reader at high"
    (span_expanded state "exploration:" = Some false);
  let state = cycle (cycle state) in
  check "verbosity medium again" (state.screens.session_verbosity = "medium");
  check "reader-collapsed exploration stays collapsed at medium"
    (span_expanded state "exploration:" = Some false)

(* no choice: the high default still applies and drops with verbosity *)
let () =
  let state = make_state ~verbosity:"high" exploration_messages in
  check "untouched exploration expanded at high"
    (span_expanded state "exploration:" = Some true);
  let state = cycle (cycle state) in
  check "untouched exploration folds at medium"
    (span_expanded state "exploration:" = Some false)

(* compaction: collapsed at high stays folded at medium, and an
   expansion at medium stays open at high *)
let () =
  let state = make_state ~verbosity:"high" [ compaction_message ] in
  check "compaction expanded by default at high"
    (span_expanded state "compaction:" = Some true);
  let state = Tui_app.toggle_compaction state "msg_compact_par600" in
  check "compaction collapsed by reader at high"
    (span_expanded state "compaction:" = Some false);
  let state = cycle (cycle state) in
  check "reader-collapsed compaction stays folded at medium"
    (span_expanded state "compaction:" = Some false);
  let state = Tui_app.toggle_compaction state "msg_compact_par600" in
  check "compaction expanded by reader at medium"
    (span_expanded state "compaction:" = Some true);
  let state = cycle state in
  check "reader-expanded compaction stays open at high"
    (span_expanded state "compaction:" = Some true)

let () = print_endline "test_par600 ok"

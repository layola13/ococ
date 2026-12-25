(* par362: composer/home/session parity vs opencode v2.6.6
   (plugins/prompt_footer.rs view, routes/session/index.tsx
   messages.copy, prompt/history.tsx removePrompt +
   component/prompt/draft-stash.ts; read as text only).

   - the footer room budget subtracts only the live pill, never
     the goal status beside it
   - messages.copy JS-trims: an NBSP/U+3000-only assistant reply
     is empty, a blank compaction summary is skipped for the
     earlier assistant
   - redo takes back restored segments only where the append
     recorded putting them (an identical hand-typed segment
     stays), every recorded segment newest first, and a composer
     reset forgets the record *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par362: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let entry text : Tui_input.history_entry =
  { text; mode = Tui_input.Normal; pasted = []; mentions = []; files = []; raw = None }

let () =
  (* --- footer budget: goal does not shrink the hint room --- *)
  let session = Session.create_new ~title:"Par362" () in
  Session.add_user session "hi";
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  (* width 60: room 26, "ctrl+p commands" is 15; the goal label
     alone would leave 11 if it were subtracted *)
  let goal = [ ("\u{25ce} goal paused", "\u{25ce} goal paused") ] in
  let line =
    Tui.footer_line ~color:false ~prefix:goal ~live_width:0 ~width:60 tui
  in
  check "goal keeps commands hint" (contains line "ctrl+p commands");
  check "goal shown" (contains line "goal paused");
  (* the pill does subtract: 26 - (11 + 2) = 13 < 15 *)
  let pill = [ ("\u{280b} 3 working", "\u{280b} 3 working") ] in
  let line =
    Tui.footer_line ~color:false ~prefix:pill ~live_width:11 ~width:60 tui
  in
  check "pill sheds commands hint" (not (contains line "ctrl+p commands"));
  check "pill shown" (contains line "3 working");

  (* --- messages.copy JS trim --- *)
  let model : Message.model_ref =
    { providerID = "p0"; id = "m0"; variant = None }
  in
  let copy_state session =
    let tui =
      Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
        ~color_enabled:false session
    in
    Tui_app.create tui
  in
  let session = Session.create_new () in
  Session.add_user session "hi";
  ignore
    (Session.add_message session
       (Message.assistant_text ~agent:"build" ~model
          "\u{00a0}\u{3000}\u{feff}"));
  let state, action =
    Tui_app.dispatch_command (copy_state session) "messages.copy"
  in
  check "blank reply copies nothing" (action = Tui_app.Continue);
  check "blank reply toast"
    (match state.Tui_app.toast_queue.Tui_screens.current with
     | Some toast ->
         toast.Tui_screens.message
         = "No text content found in last assistant message"
     | None -> false);
  (* a blank completed compaction summary is skipped, the earlier
     assistant (JS-trimmed) is copied *)
  let session = Session.create_new () in
  Session.add_user session "hi";
  ignore
    (Session.add_message session
       (Message.assistant_text ~agent:"build" ~model
          "\u{00a0}real reply\u{3000}"));
  ignore
    (Session.add_message session
       (Message.Compaction
          {
            base = Message.base ();
            reason = "auto";
            status =
              Message.Compaction_completed
                {
                  model = None;
                  credentialID = None;
                  native_messages = None;
                  native_extra = [];
                  summary = "\u{00a0}\u{3000}";
                  cost = None;
                  tokens = None;
                };
          }));
  let _state, action =
    Tui_app.dispatch_command (copy_state session) "messages.copy"
  in
  check "blank summary skipped"
    (action
     = Tui_app.Copy_with_toast
         ( "real reply",
           "Message copied to clipboard!",
           "Failed to copy to clipboard" ));

  (* --- restored segments: recorded position only --- *)
  (* hand-typed identical segment first, restored one appended;
     editing the restored one away must not take the typed one *)
  let draft = Tui_input.of_text "undo" in
  let appended = Tui_input.append_entry draft (entry "undo") in
  check "appended after draft" (appended.text = "undo\n\nundo");
  let edited = { appended with text = "undo\n\nchanged" } in
  check "edited restored leaves typed segment"
    ((Tui_input.remove_restored edited (entry "undo")).text
     = "undo\n\nchanged");
  let removed = Tui_input.remove_restored appended (entry "undo") in
  check "recorded segment leaves" (removed.text = "undo");
  check "removal cursor at end" (removed.cursor = String.length removed.text);
  (* no record: nothing leaves *)
  let unrecorded = Tui_input.of_text "undo" in
  check "unrecorded segment stays"
    ((Tui_input.remove_restored unrecorded (entry "undo")).text = "undo");
  (* a fork's restored prompt is not redoable *)
  let forked =
    Tui_input.append_entry ~redoable:false (Tui_input.create ()) (entry "undo")
  in
  check "fork segment stays"
    ((Tui_input.clear_restored forked).text = "undo");
  (* two undos: clear takes both, newest first, typed text stays *)
  let draft = Tui_input.of_text "draft" in
  let appended = Tui_input.append_entry draft (entry "first") in
  let appended = Tui_input.append_entry appended (entry "second") in
  let typed = { appended with text = appended.text ^ " tail" } in
  check "clear takes every recorded segment"
    ((Tui_input.clear_restored typed).text = "draft\n\n tail");
  (* resetComposer forgets the record *)
  let appended = Tui_input.append_entry draft (entry "undo") in
  let reset = Tui_input.reset_composer appended in
  let retyped = { reset with text = "draft\n\nundo" } in
  check "reset forgets restored record"
    ((Tui_input.clear_restored retyped).text = "draft\n\nundo");

  print_endline "test_par362 ok"

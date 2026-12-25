(* par723: tui.* external event channel vs opencode v2.6.6
   (source read as text only: schema/src/tui-event.ts,
   tui/src/context/event.ts, tui/src/app.tsx handlers,
   tui/src/component/prompt/index.tsx prompt.append +
   prompt.clear/submit/session.interrupt commands,
   protocol/src/groups/event.ts, server/src/event-feed.ts).

   Original contract: four ephemeral bus events --
   tui.prompt.append {text}, tui.command.execute {command}
   (16 named literals or any string, keymap.dispatch),
   tui.toast.show {title?, message, variant, duration=5000},
   tui.session.select {sessionID} -- delivered on the
   /api/event feed; every TUI handler drops events whose
   location directory is not the current location's (no
   location drops too). No HTTP /tui/* route exists in
   v2.6.6; publishers are in-process (bus), consumers are the
   TUI and SSE subscribers.

   Gap found: ococ listed the four types in Protocol (SSE
   passthrough if published) but nothing could publish them
   and the TUI had no handlers (known gap noted in
   par710/par714). Fixed: Tui_app mailbox + decode +
   apply_tui_events drained by the wiring idle loop and the
   drive poller, plugin reverse RPC event.publish as the
   publisher surface, Server_events.publish_tui_event fanning
   out to serve SSE with the location stamped. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par723: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    if i + n > h then false
    else if String.sub haystack i n = needle then true
    else go (i + 1)
  in
  n = 0 || go 0

let make_state () =
  let session = Session.create_new ~title:"par723" () in
  let tui =
    Tui.create ~model:"test-model" ~provider:"test"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  Tui_app.create ~width:120 ~height:30 tui

let render state =
  Tui_app.render_lines ~color:false ~width:120 ~height:30 state
  |> String.concat "\n"

let json text =
  match Json.parse text with Ok value -> value | Error _ -> assert false

let notify ?directory event =
  Tui_app.notify_tui_event ?directory event

let () =
  (* --- decode against schema/tui-event.ts --- *)
  (match
     Tui_app.decode_tui_event
       (json
          {|{"type":"tui.prompt.append","data":{"text":"hi"},"location":{"directory":"/tmp/proj"}}|})
   with
  | Some (Some "/tmp/proj", Tui_app.Tui_prompt_append "hi") -> ()
  | _ -> check "decode append" false);
  (match
     Tui_app.decode_tui_event
       (json
          {|{"type":"tui.toast.show","data":{"message":"m","variant":"success"}}|})
   with
  | Some
      ( None,
        Tui_app.Tui_toast_show
          { title = None; message = "m"; duration_ms = 5000; _ } ) ->
      ()
  | _ -> check "decode toast default duration" false);
  check "decode toast bad variant"
    (Tui_app.decode_tui_event
       (json
          {|{"type":"tui.toast.show","data":{"message":"m","variant":"loud"}}|})
     = None);
  check "decode append missing text"
    (Tui_app.decode_tui_event
       (json {|{"type":"tui.prompt.append","data":{}}|})
     = None);
  check "decode non-tui"
    (Tui_app.decode_tui_event
       (json {|{"type":"session.created","data":{}}|})
     = None);
  (* --- prompt.append: insert at cursor, cursor to end;
         other-location and location-less events drop --- *)
  let state = make_state () in
  let state, _ =
    Tui_app.step_term_event state (`Key (`ASCII 'a', []))
  in
  notify ~directory:"/tmp/proj" (Tui_app.Tui_prompt_append "XYZ");
  notify ~directory:"/elsewhere" (Tui_app.Tui_prompt_append "NO");
  notify (Tui_app.Tui_prompt_append "NOPE");
  let state, actions = Tui_app.apply_tui_events state in
  check "append text" (state.Tui_app.input.Tui_input.text = "aXYZ");
  check "append cursor end"
    (state.Tui_app.input.Tui_input.cursor = 4);
  check "append no actions" (actions = []);
  (* --- toast.show lands in the toast queue --- *)
  notify ~directory:"/tmp/proj"
    (Tui_app.Tui_toast_show
       {
         title = Some "Deploy";
         message = "Deployed to staging";
         variant = Tui_screens.Toast_success;
         duration_ms = 5000;
       });
  let state, _ = Tui_app.apply_tui_events state in
  check "toast active" (Tui_app.toast_active state);
  check "toast rendered" (contains (render state) "Deployed to staging");
  (* --- command.execute session.list opens the dialog;
         prompt.clear clears the composer and the dialog --- *)
  notify ~directory:"/tmp/proj"
    (Tui_app.Tui_command_execute "session.list");
  let state, actions = Tui_app.apply_tui_events state in
  check "session.list dialog" (state.Tui_app.dialog <> None);
  check "session.list no actions" (actions = []);
  notify ~directory:"/tmp/proj"
    (Tui_app.Tui_command_execute "prompt.clear");
  let state, _ = Tui_app.apply_tui_events state in
  check "prompt.clear text" (state.Tui_app.input.Tui_input.text = "");
  check "prompt.clear dialog" (state.Tui_app.dialog = None);
  (* --- prompt.submit submits the composer; behind a dialog
         it is dropped (prompt not focused) --- *)
  notify ~directory:"/tmp/proj" (Tui_app.Tui_prompt_append "hello");
  notify ~directory:"/tmp/proj"
    (Tui_app.Tui_command_execute "prompt.submit");
  let state, actions = Tui_app.apply_tui_events state in
  check "prompt.submit action" (actions = [ Tui_app.Submit "hello" ]);
  notify ~directory:"/tmp/proj"
    (Tui_app.Tui_command_execute "session.list");
  let state, _ = Tui_app.apply_tui_events state in
  notify ~directory:"/tmp/proj" (Tui_app.Tui_prompt_append "again");
  notify ~directory:"/tmp/proj"
    (Tui_app.Tui_command_execute "prompt.submit");
  let state, actions = Tui_app.apply_tui_events state in
  check "prompt.submit behind dialog dropped" (actions = []);
  check "append behind dialog lands"
    (state.Tui_app.input.Tui_input.text = "again");
  (* --- session.interrupt while idle is a no-op (enabled only
         while running) --- *)
  notify ~directory:"/tmp/proj"
    (Tui_app.Tui_command_execute "prompt.clear");
  notify ~directory:"/tmp/proj"
    (Tui_app.Tui_command_execute "session.interrupt");
  let state, actions = Tui_app.apply_tui_events state in
  check "interrupt idle no-op" (actions = []);
  (* --- session.select navigates; same session is a no-op --- *)
  notify ~directory:"/tmp/proj"
    (Tui_app.Tui_session_select "ses_target");
  let state, actions = Tui_app.apply_tui_events state in
  check "session.select action"
    (actions = [ Tui_app.Activate_session "ses_target" ]);
  let current = Session.id (Tui_app.tui state).Tui.session in
  notify ~directory:"/tmp/proj" (Tui_app.Tui_session_select current);
  let _state, actions = Tui_app.apply_tui_events state in
  check "session.select same no-op" (actions = []);
  (* --- plugin reverse RPC is the publisher surface --- *)
  (match
     Plugin_wiring.on_reverse "event.publish"
       (json
          {|{"type":"tui.prompt.append","data":{"text":"from-plugin"},"location":{"directory":"/tmp/proj"}}|})
   with
  | Ok Json.Null -> ()
  | _ -> check "event.publish ok" false);
  check "event.publish queued" (Tui_app.tui_events_pending ());
  let state = make_state () in
  let state, _ = Tui_app.apply_tui_events state in
  check "event.publish applied"
    (state.Tui_app.input.Tui_input.text = "from-plugin");
  (match
     Plugin_wiring.on_reverse "event.publish"
       (json {|{"type":"session.created","data":{}}|})
   with
  | Error _ -> ()
  | Ok _ -> check "event.publish rejects non-tui" false);
  (* --- serve SSE fan-out stamps type/data/location --- *)
  let bus = Server_sse.create_bus () in
  let producer = Server_events.create ~directory:"/tmp/proj" bus in
  let sub =
    Server_sse.subscribe bus ~types:[ "tui.prompt.append" ] ()
  in
  Server_events.publish_tui_event producer
    (json
       {|{"type":"tui.prompt.append","data":{"text":"sse"},"location":{"directory":"/tmp/proj"}}|});
  (match Server_sse.poll sub with
  | Some (Ok frame) ->
      check "sse frame type" (contains frame "tui.prompt.append");
      check "sse frame text" (contains frame "\"sse\"");
      check "sse frame location" (contains frame "/tmp/proj")
  | _ -> check "sse frame delivered" false);
  print_endline "par723 ok"

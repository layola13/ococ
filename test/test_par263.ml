(* par263: plugin TUI slots/dialogs/API host surface vs
   v2.6.6 packages/plugin/src/tui/context.ts +
   packages/tui/src/plugin/{api,render,structure}.tsx/ts and
   ui/toast.tsx:
   - ui.toast.show options survive the host: title, variant,
     duration, sessionID (plugin/api.tsx toastApi); setup
     toasts are kept for the TUI to drain, not dropped.
   - <Slot path="app" /> has no host children and mounts below
     the route box: every placement renders claim rows there
     and the route shrinks; replace never takes over the frame.
   - plugin enable order is registration order, not Hashtbl
     iteration order (slot claims / commands / dispatch).
   - ui.panel.open/focus during setup is recorded, not dropped
     or fatal to activation.
   - ui.dialog.show is fire-and-forget: a mid-command show is
     queued for presentation and does not block the command. *)

open Ocaml_opencode_lib

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let compile_tui_plugin dir source =
  let rec find_repo path depth =
    if Sys.file_exists (Filename.concat path "lib/json.ml") then path
    else if depth = 0 then failwith "repo root not found"
    else find_repo (Filename.dirname path) (depth - 1)
  in
  let repo = find_repo (Sys.getcwd ()) 6 in
  let oc = open_out (Filename.concat dir "fixture.ml") in
  output_string oc source;
  close_out oc;
  let command =
    Printf.sprintf
      "cp %s %s && cd %s && ocamlopt -thread -o tui unix.cmxa threads.cmxa json.ml fixture.ml"
      (Filename.quote (Filename.concat repo "lib/json.ml"))
      (Filename.quote dir) (Filename.quote dir)
  in
  if Sys.command command <> 0 then failwith "compile tui plugin fixture"

let () =
  (* --- toast options parse (ToastOptions) --- *)
  let toasts =
    Tui_plugin_js.toasts_of_json
      (match
         Json.parse
           {|[{"title":"T","message":"m","variant":"warning","duration":1234,"sessionID":"ses_1"},{"message":"plain"}]|}
       with
       | Ok value -> value
       | Error _ -> Json.Null)
  in
  (match toasts with
   | [ first; second ] ->
       assert (first.title = Some "T");
       assert (first.variant = Some "warning");
       assert (first.duration_ms = Some 1234);
       assert (first.session_id = Some "ses_1");
       assert (second.title = None);
       assert (second.variant = None);
       assert (second.duration_ms = None);
       assert (second.session_id = None)
   | _ -> assert false);
  (* toast queue carries the Open action session; activate
     dismisses first, then reports label + session *)
  let queue =
    Tui_screens.toast_show ~now_ms:0.0 Tui_screens.toast_empty
      (Tui_screens.toast_make ~title:"Other" ~action_label:"Open"
         ~action_session:"ses_9" ~variant:Tui_screens.Toast_success
         ~duration_ms:1234 "done")
  in
  (match queue.current with
   | Some toast ->
       assert (toast.toast_title = Some "Other");
       assert (toast.variant = Tui_screens.Toast_success);
       assert (toast.duration_ms = 1234)
   | None -> assert false);
  let queue, label, session =
    Tui_screens.toast_activate ~now_ms:10.0 queue
  in
  assert (queue.current = None);
  assert (label = Some "Open");
  assert (session = Some "ses_9");

  (* --- enable order --- *)
  let ordered =
    Tui_plugin_js.in_enable_order [ "b"; "a"; "c" ] fst
      [ ("a", 1); ("x", 2); ("c", 3); ("b", 4); ("y", 5) ]
  in
  assert (ordered = [ ("b", 4); ("a", 1); ("c", 3); ("x", 2); ("y", 5) ]);

  (* --- app slot: empty children, claims below the route --- *)
  let session = Session.create_new ~title:"AppSlot" () in
  ignore
    (Session.add_message session
       (Message.User
          {
            base =
              { id = "msg_u"; metadata = None; time_created = 1_000L; extra = [] };
            text = "hi";
            files = None;
            agents = None;
            skills = None;
          }));
  let tui =
    Tui.create ~model:"mock-1" ~provider:"mock" ~model_label:"Mock"
      ~provider_label:"MockProv" ~directory:"/tmp/proj"
      ~color_enabled:false session
  in
  let state_with texts =
    Tui_app.create ~width:100 ~height:30
      ~screens:
        { Tui_screens.default_data with plugin_slot_texts = texts }
      tui
  in
  let plain = state_with [] in
  let plain_lines =
    Tui_app.render_lines ~color:false ~width:100 ~height:30 plain
  in
  assert (List.length plain_lines = 30);
  (* replace app: claim row at the bottom, host frame intact *)
  let replaced = state_with [ ("replace", "app", "APP-REPLACE") ] in
  let lines =
    Tui_app.render_lines ~color:false ~width:100 ~height:30 replaced
  in
  assert (List.length lines = 30);
  assert (contains (List.nth lines 29) "APP-REPLACE");
  assert (
    List.exists (fun line -> contains line "hi") lines);
  (* prepend app renders at the slot position (below route),
     not above the frame *)
  let prepended = state_with [ ("prepend", "app", "APP-PREPEND") ] in
  let lines =
    Tui_app.render_lines ~color:false ~width:100 ~height:30 prepended
  in
  assert (contains (List.nth lines 29) "APP-PREPEND");
  assert (not (contains (List.hd lines) "APP-PREPEND"));
  (* session cursor moves up by the app claim rows *)
  (match
     ( Tui_app.cursor_of_state plain,
       Tui_app.cursor_of_state prepended )
   with
   | Some (_, plain_row), Some (_, claim_row) ->
       assert (claim_row = plain_row - 1)
   | _ -> assert false);

  (* --- plugin fixture: setup panel/toast, dialog.show --- *)
  let dir = Filename.temp_file "par263" "" in
  Sys.remove dir;
  Unix.mkdir dir 0o755;
  compile_tui_plugin dir
    {|
let emit json =
  print_string (Json.to_string json ^ "\n");
  flush stdout

let () =
  emit
    (Json.Object
       [
         ("type", Json.String "panel_open");
         ("name", Json.String "mypanel");
         ("presentation", Json.String "fullscreen");
       ]);
  emit (Json.Object [ ("type", Json.String "panel_focus") ]);
  emit
    (Json.Object
       [
         ("type", Json.String "ready");
         ("id", Json.String "fixture");
         ( "commands",
           Json.Array
             [
               Json.Object
                 [
                   ("key", Json.String "fixture.go");
                   ("id", Json.String "fixture.go");
                 ];
             ] );
         ("bindings", Json.Array []);
         ("modes", Json.Array []);
         ( "toasts",
           Json.Array
             [
               Json.Object
                 [
                   ("title", Json.String "Setup");
                   ("message", Json.String "ready toast");
                   ("variant", Json.String "success");
                   ("duration", Json.Number "2222");
                   ("sessionID", Json.String "ses_other");
                 ];
             ] );
         ("slots", Json.Array []);
         ("slotTexts", Json.Array []);
         ("pages", Json.Array []);
       ]);
  let rec loop () =
    match input_line stdin with
    | exception End_of_file -> ()
    | line -> (
        match Json.parse line with
        | Ok (Json.Object fields) -> (
            match List.assoc_opt "type" fields with
            | Some (Json.String "dispatch") ->
                emit
                  (Json.Object
                     [
                       ("type", Json.String "dialog");
                       ("seq", Json.Number "7");
                       ("kind", Json.String "show");
                       ("title", Json.String "Shown");
                       ("message", Json.String "fire and forget");
                     ]);
                emit
                  (Json.Object
                     [
                       ("type", Json.String "dispatch_result");
                       ( "toasts",
                         Json.Array
                           [
                             Json.Object
                               [
                                 ("message", Json.String "ran");
                                 ("variant", Json.String "error");
                               ];
                           ] );
                       ("slotTexts", Json.Array []);
                     ]);
                loop ()
            | Some (Json.String "cleanup") ->
                emit
                  (Json.Object
                     [ ("type", Json.String "cleanup_result") ])
            | _ -> loop ())
        | _ -> loop ())
  in
  loop ()
|};
  let loaded =
    match Tui_plugin_js.load dir with
    | Ok loaded -> loaded
    | Error message -> failwith ("load fixture: " ^ message)
  in
  (* setup panel_open recorded, focus event queued *)
  assert (loaded.panel_state = Some ("mypanel", "fullscreen"));
  assert (loaded.panel_events = [ Tui_plugin_js.Panel_focus ]);
  (* setup toast kept with full options *)
  (match loaded.toasts with
   | [ toast ] ->
       assert (toast.title = Some "Setup");
       assert (toast.variant = Some "success");
       assert (toast.duration_ms = Some 2222);
       assert (toast.session_id = Some "ses_other")
   | _ -> assert false);
  (* dialog.show during dispatch does not present/block *)
  let presented = ref false in
  (match
     Tui_plugin_js.dispatch
       ~on_dialog:(fun _ ->
         presented := true;
         Json.Null)
       loaded ~id:"fixture.go" ()
   with
   | Ok [ toast ] ->
       assert (toast.message = "ran");
       assert (toast.variant = Some "error")
   | Ok _ -> assert false
   | Error message -> failwith ("dispatch: " ^ message));
  assert (not !presented);
  (match loaded.pending_dialogs with
   | [ (7, request) ] ->
       assert (request.kind = "show");
       assert (request.title = "Shown")
   | _ -> assert false);
  Tui_plugin_js.deactivate loaded;
  print_endline "par263 ok"

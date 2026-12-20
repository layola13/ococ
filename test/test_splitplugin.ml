(* split-view plugin: independent package loads through the TUI
   plugin host, registers /splitview + /opencode + context-menu entries, answers
   with generic layout requests; the host split layout renders
   two sessions and swaps focus. *)

open Ocaml_opencode_lib

let check name condition =
  if not condition then failwith ("check failed: " ^ name)

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let make_state () =
  let session = Session.create_new ~title:"First session" () in
  ignore (Session.add_message session (Message.user "hello from first"));
  let tui =
    Tui.create ~model:"test-model" ~provider:"test"
      ~directory:"/tmp/proj" ~color_enabled:false session
  in
  Tui_app.create ~width:120 ~height:30 tui

let () =
  (* --- host split layout --- *)
  let state = make_state () in
  let first_id = Session.id (Tui_app.tui state).Tui.session in
  let state, action =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "right") ])
  in
  check "split continue" (action = Tui_app.Continue);
  check "split open" (state.Tui_app.split <> None);
  let second_id = Session.id (Tui_app.tui state).Tui.session in
  check "fresh live session" (second_id <> first_id);
  (match state.Tui_app.split with
   | Some pane ->
       check "snapshot is first" (pane.Tui_app.other_id = first_id);
       check "snapshot lines"
         (List.exists
            (fun line -> contains line "hello from first")
            pane.Tui_app.other_lines)
   | None -> failwith "split missing");
  let lines =
    Tui_app.render_lines ~color:false ~width:120 ~height:30 state
  in
  let frame = String.concat "\n" lines in
  check "frame shows snapshot" (contains frame "hello from first");
  check "frame shows focus hint" (contains frame "click to focus");
  check "frame has separator" (contains frame "\u{2502}");
  (* focus swap activates the snapshot session *)
  let state, action =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "focus") ])
  in
  check "focus activates first"
    (action = Tui_app.Activate_session first_id);
  (match state.Tui_app.split with
   | Some pane ->
       check "snapshot now second" (pane.Tui_app.other_id = second_id)
   | None -> failwith "split missing after focus");
  (* direction change keeps the snapshot *)
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "down") ])
  in
  (match state.Tui_app.split with
   | Some pane ->
       check "direction down" (pane.Tui_app.split_dir = Tui_app.Split_down);
       check "snapshot kept" (pane.Tui_app.other_id = second_id)
   | None -> failwith "split missing after direction");
  let lines =
    Tui_app.render_lines ~color:false ~width:120 ~height:30 state
  in
  check "horizontal frame height" (List.length lines = 30);
  (* close *)
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "close") ])
  in
  check "split closed" (state.Tui_app.split = None);
  (* toggle opens then closes *)
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "toggle") ])
  in
  check "toggle opens" (state.Tui_app.split <> None);
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "toggle") ])
  in
  check "toggle closes" (state.Tui_app.split = None);
  (* --- plugin context-menu entries in the tab menu --- *)
  let state =
    Tui_app.set_plugin_menu_items (make_state ())
      [ ("Split right", "split-view.right") ]
  in
  let session_id = Session.id (Tui_app.tui state).Tui.session in
  let state =
    {
      state with
      Tui_app.tab_menu = Some (0, 0, Some session_id, Some "First", None);
    }
  in
  let actions = Tui_app.tab_menu_actions state in
  check "menu has split entry"
    (List.exists
       (fun (a : Tui_app.tab_menu_action) -> a.menu_title = "Split right")
       actions);
  let index = List.length actions - 1 in
  let _, action = Tui_app.run_tab_menu_action state index in
  check "menu dispatches plugin command"
    (action
     = Tui_app.Command ("plugin.command:split-view.right\n" ^ session_id));
  (* --- independent plugin package --- *)
  let root = Filename.temp_file "splitplugin" "" in
  Sys.remove root;
  Unix.mkdir root 0o755;
  let repo =
    let rec go dir depth =
      if
        Sys.file_exists (Filename.concat dir "lib/plugin_sdk.ml")
        && Sys.file_exists (Filename.concat dir "dune-project")
      then dir
      else if depth = 0 then failwith "repo root not found"
      else go (Filename.dirname dir) (depth - 1)
    in
    go (Sys.getcwd ()) 8
  in
  let plugin_src = Filename.concat repo "plugins/split-view" in
  let plugin_dir = Filename.concat root "split-view" in
  Unix.mkdir plugin_dir 0o755;
  let compile part =
    let command =
      Printf.sprintf
        "cp %s %s %s %s && cd %s && ocamlopt -thread -o %s unix.cmxa \
         threads.cmxa json.ml plugin_sdk.ml %s"
        (Filename.quote (Filename.concat repo "lib/json.ml"))
        (Filename.quote (Filename.concat repo "lib/plugin_sdk.ml"))
        (Filename.quote (Filename.concat plugin_src (part ^ ".ml")))
        (Filename.quote plugin_dir)
        (Filename.quote plugin_dir)
        (Filename.quote (Filename.concat plugin_dir part))
        (Filename.quote (part ^ ".ml"))
    in
    check ("compile " ^ part) (Sys.command command = 0)
  in
  compile "server";
  compile "tui";
  (match Tui_plugin_js.load plugin_dir with
   | Error message -> failwith ("tui load: " ^ message)
   | Ok loaded ->
       check "tui id" (loaded.plugin_id = "split-view.tui");
       check "slash splitview + opencode, no bare split"
         (List.exists
            (fun (c : Tui_plugin_js.command) ->
              c.slash_name = Some "splitview")
            loaded.commands
         && List.exists
              (fun (c : Tui_plugin_js.command) ->
                c.slash_name = Some "opencode")
              loaded.commands
         && not
              (List.exists
                 (fun (c : Tui_plugin_js.command) ->
                   c.slash_name = Some "split")
                 loaded.commands));
       check "context menu entries"
         (List.exists
            (fun (c : Tui_plugin_js.command) ->
              c.context_menu = Some "Split right")
            loaded.commands
         && List.exists
              (fun (c : Tui_plugin_js.command) ->
                c.context_menu = Some "Split down")
              loaded.commands);
       (match
          Tui_plugin_js.dispatch loaded ~id:"split-view.right"
            ~input:"ses_example" ()
        with
        | Ok _ -> (
            match loaded.pending_layout with
            | Some (Json.Object fields) ->
                check "layout split right"
                  (List.assoc_opt "split" fields
                   = Some (Json.String "right"))
            | _ -> failwith "pending_layout missing")
        | Error message -> failwith ("dispatch right: " ^ message));
       (match
          Tui_plugin_js.dispatch loaded ~id:"splitview" ~input:"down" ()
        with
        | Ok _ -> (
            match loaded.pending_layout with
            | Some (Json.Object fields) ->
                check "layout split down"
                  (List.assoc_opt "split" fields
                   = Some (Json.String "down"))
            | _ -> failwith "pending_layout missing (down)")
        | Error message -> failwith ("dispatch splitview: " ^ message));
       (match Tui_plugin_js.dispatch loaded ~id:"opencode" () with
        | Ok _ -> (
            match loaded.pending_layout with
            | Some (Json.Object fields) ->
                check "opencode layout close"
                  (List.assoc_opt "split" fields
                   = Some (Json.String "close"))
            | _ -> failwith "pending_layout missing (opencode)")
        | Error message -> failwith ("dispatch opencode: " ^ message));
       Tui_plugin_js.deactivate loaded);
  print_endline "test_splitplugin ok"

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
  (* --- live other pane: tail + running status refresh --- *)
  let pane_of state =
    match state.Tui_app.split with
    | Some pane -> pane
    | None -> failwith "split missing (live)"
  in
  let frame_of state =
    Tui_app.render_lines ~color:false ~width:120 ~height:30 state
    |> String.concat "\n"
  in
  let lines_contain pane needle =
    List.exists (fun line -> contains line needle) pane.Tui_app.other_lines
  in
  let session_a = Session.create_new ~title:"Alpha" () in
  ignore (Session.add_message session_a (Message.user "alpha question"));
  let alpha_id = Session.id session_a in
  let tui =
    Tui.create ~model:"test-model" ~provider:"test"
      ~directory:"/tmp/proj" ~color_enabled:false session_a
  in
  let state = Tui_app.create ~width:120 ~height:30 tui in
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "right") ])
  in
  let session_b = (Tui_app.tui state).Tui.session in
  let beta_id = Session.id session_b in
  check "live pane is beta" (beta_id <> alpha_id);
  check "other pane is alpha" ((pane_of state).other_id = alpha_id);
  (* alpha starts working in the background: a follow-up lands
     in its history and its stashed live fold streams *)
  ignore (Session.add_message session_a (Message.user "alpha followup"));
  let now = Unix.gettimeofday () +. 2. in
  let live_a =
    Tui_live.begin_turn ~now:(now -. 12.)
      (List.assoc alpha_id state.Tui_app.live_by_session)
      "alpha followup"
  in
  let live_a =
    Tui_live.on_turn_event live_a
      (Turn.Text_delta
         { id = "t1"; text = "streaming alpha output"; native = None })
  in
  let live_a =
    Tui_live.on_turn_event live_a
      (Turn.Tool_call
         {
           id = "c1";
           name = "shell";
           namespace = None;
           input = Message.Object [];
           providerExecuted = None;
           native = None;
         })
  in
  let state =
    {
      state with
      Tui_app.live_by_session =
        (alpha_id, live_a)
        :: List.filter
             (fun (id, _) -> id <> alpha_id)
             state.Tui_app.live_by_session;
      (* a prompt queued for alpha shows in its pane *)
      queued =
        [
          {
            Tui_app.pending_session_id = alpha_id;
            pending_id = "msg_queued_alpha";
            pending_text = "queued alpha prompt";
            pending_files = [];
            pending_mentions = [];
            pending_delivery = Tui_app.Queue;
            pending_admitted_at = 0L;
          };
        ];
      input =
        { state.Tui_app.input with Tui_input.text = "draft in beta" };
    }
  in
  (* periodic refresh on the tick *)
  let state = Tui_app.tick ~now state in
  let pane = pane_of state in
  check "other running" pane.other_running;
  check "other status working"
    (match pane.other_status with
     | Some status -> contains status "Working" && contains status "12s"
     | None -> false);
  check "tail has followup" (lines_contain pane "alpha followup");
  check "tail has streaming output"
    (lines_contain pane "streaming alpha output");
  check "tail has tool activity" (lines_contain pane "tool: shell");
  check "tail has queued prompt"
    (lines_contain pane "queued alpha prompt");
  check "animation active while other works"
    (Tui_app.animation_active state);
  let frame = frame_of state in
  check "frame shows Working" (contains frame "Working");
  check "frame shows streaming tail"
    (contains frame "streaming alpha output");
  check "frame shows spinner"
    (List.exists (contains frame)
       [ "\u{280b}"; "\u{2819}"; "\u{2839}"; "\u{2838}"; "\u{283c}";
         "\u{2834}"; "\u{2826}"; "\u{2827}"; "\u{2807}"; "\u{280f}" ]);
  (* event refresh (the merge_live path forces this per stream
     render of the other session) *)
  let live_a =
    Tui_live.on_turn_event live_a
      (Turn.Text_delta { id = "t1"; text = " more alpha"; native = None })
  in
  let state =
    Tui_app.split_refresh ~force:true ~now:(now +. 0.01) state
  in
  check "event refresh tail"
    (lines_contain (pane_of state) "more alpha");
  (* focus swap while alpha is busy: alpha activates still
     running, beta becomes the other pane, draft survives *)
  let state, action =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "focus") ])
  in
  check "focus activates alpha" (action = Tui_app.Activate_session alpha_id);
  check "other pane now beta" ((pane_of state).other_id = beta_id);
  let state = Tui_app.switch_session state session_a in
  check "alpha live and running" (Tui_app.is_running state);
  check "frame shows alpha streaming"
    (contains (frame_of state) "streaming alpha output");
  (* swap back: alpha returns to the pane still working, with
     its in-flight output; beta draft restored *)
  let state, action =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "focus") ])
  in
  check "focus back to beta" (action = Tui_app.Activate_session beta_id);
  let pane = pane_of state in
  check "other pane alpha again" (pane.other_id = alpha_id);
  check "alpha still running in pane" pane.other_running;
  check "pane keeps in-flight output"
    (lines_contain pane "streaming alpha output");
  check "pane status still working"
    (match pane.other_status with
     | Some status -> contains status "Working"
     | None -> false);
  let state = Tui_app.switch_session state session_b in
  check "beta draft restored"
    (state.Tui_app.input.Tui_input.text = "draft in beta");
  (* tab switch onto the other session swaps the pane instead
     of showing the live session twice *)
  let state = Tui_app.switch_session state session_a in
  check "tab switch pane is beta" ((pane_of state).other_id = beta_id);
  let state = Tui_app.switch_session state session_b in
  check "tab switch back pane is alpha"
    ((pane_of state).other_id = alpha_id);
  (* settle: status clears, final text stays in the tail *)
  let live_a =
    Tui_live.on_turn_event live_a
      (Turn.Finish
         {
           finish =
             { Turn.reason = Turn.Stop; detail = None; raw = None };
           usage = None;
           native = None;
         })
  in
  let live_a, error = Tui_live.finish_turn live_a in
  check "alpha settled clean" (error = None);
  let state =
    {
      state with
      Tui_app.live_by_session =
        (alpha_id, live_a)
        :: List.filter
             (fun (id, _) -> id <> alpha_id)
             state.Tui_app.live_by_session;
      queued = [];
    }
  in
  let state = Tui_app.tick ~now:(now +. 1.) state in
  let pane = pane_of state in
  check "other idle after settle" (not pane.other_running);
  check "status cleared after settle" (pane.other_status = None);
  check "final text in tail"
    (lines_contain pane "streaming alpha output more alpha");
  check "frame no longer Working"
    (not (contains (frame_of state) "Working"));
  (* external append (another terminal) lands via store reload *)
  let external_session =
    Session.create ~title:"Alpha renamed" alpha_id
  in
  ignore
    (Session.add_message external_session
       (Message.user "alpha question"));
  ignore
    (Session.add_message external_session
       (Message.user "alpha followup"));
  ignore
    (Session.add_message external_session
       (Message.assistant_text ~agent:"build"
          ~model:
            {
              Message.id = "test-model";
              providerID = "test";
              variant = None;
            }
          "streaming alpha output more alpha"));
  ignore
    (Session.add_message external_session
       (Message.user "external alpha turn"));
  Tui_app.set_claim_hooks ~started:(fun _ -> ()) ~settled:(fun _ -> ())
    ~reload:(fun id ->
      if id = alpha_id then Some external_session else None);
  let state = Tui_app.tick ~now:(now +. 12.) state in
  Tui_app.set_claim_hooks ~started:(fun _ -> ()) ~settled:(fun _ -> ())
    ~reload:(fun _ -> None);
  let pane = pane_of state in
  check "external turn in tail"
    (lines_contain pane "external alpha turn");
  check "external title in pane" (pane.other_title = "Alpha renamed");
  (* failed activation restores the pane (focus swap not lost) *)
  let state, action =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "focus") ])
  in
  check "focus toward alpha" (action = Tui_app.Activate_session alpha_id);
  let state = Tui_app.activation_failed state alpha_id in
  check "activation failed pane restored"
    ((pane_of state).other_id = alpha_id);
  check "activation failed tail restored"
    (lines_contain (pane_of state) "alpha followup");
  (* a long streaming line wraps in the pane: its tail (the
     latest output) is visible, not truncated at the edge *)
  let session_wrap = Session.create_new ~title:"Wrap" () in
  ignore
    (Session.add_message session_wrap
       (Message.assistant_text ~agent:"build"
          ~model:
            {
              Message.id = "test-model";
              providerID = "test";
              variant = None;
            }
          (String.concat " "
             (List.init 60 (fun i -> Printf.sprintf "word%02d" i))
          ^ " ENDMARKER")));
  let tui =
    Tui.create ~model:"test-model" ~provider:"test"
      ~directory:"/tmp/proj" ~color_enabled:false session_wrap
  in
  let state = Tui_app.create ~width:120 ~height:30 tui in
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "right") ])
  in
  check "wrapped tail visible in frame"
    (contains (frame_of state) "ENDMARKER");
  (* tail stays bounded on a long history *)
  let session_long = Session.create_new ~title:"Long" () in
  for i = 1 to 300 do
    ignore
      (Session.add_message session_long
         (Message.user (Printf.sprintf "long message %d" i)))
  done;
  let tui =
    Tui.create ~model:"test-model" ~provider:"test"
      ~directory:"/tmp/proj" ~color_enabled:false session_long
  in
  let state = Tui_app.create ~width:120 ~height:30 tui in
  let state, _ =
    Tui_app.apply_layout_request state
      (Json.Object [ ("split", Json.String "right") ])
  in
  let pane = pane_of state in
  check "tail bounded"
    (List.length pane.other_lines <= Tui_app.split_tail_line_cap);
  check "tail has newest" (lines_contain pane "long message 300");
  check "tail drops oldest"
    (not (lines_contain pane "long message 1\n")
     && not (List.exists (fun line -> line = "> long message 1")
               pane.other_lines));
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

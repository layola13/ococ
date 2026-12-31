(* par461: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (read as text only: cli-rs tui routes/session/sidebar.rs
   float/close_float/wanted/layout + overlay on_mouse,
   plugins/prompt_footer.rs indicator Click, frame/slide.rs;
   diffs/{keys,help,sources,file_menu,base_branch,tree,view,
   viewer}.rs, mini footers/{menu,panel,permission,form,
   subagent,scroll}.rs, tui routes/session/form.rs rescanned
   without a further change. Layout persistence par453 and
   external-config follow par457 not repeated).

   Gap fixed:
   - sidebar float: the footer context indicator had no click
     at all. prompt_footer.rs dispatches session.sidebar.toggle
     with input "float": a hidden sidebar floats over the
     transcript as an overlay at any width with no layout
     state recorded, a docked one closes as the key would
     (layout hide persisted). The scrim click and escape/ctrl+c
     close a floated sidebar with no layout write, while the
     toggle-opened overlay still persists hide. A plugin panel
     (diff included) or a terminal opening clears the float;
     the float overlays a terminal pane, and the indicator
     keeps only its ring while it shows. The 96ms slide-in is
     not reproduced (the original also appears at once without
     atomic frames/motion).

   Still open: the form "1 of N" waiting count needs the
   pending-form list, mini submitting needs the async reply
   plumbing to clear on failure, indicator hover brightening. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par461: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let model : Message.model_ref =
  { id = "m1"; providerID = "prov"; variant = None }

let make_state ?(width = 200) ?(config_sidebar = None) () =
  let session = Session.create_new ~title:"Fix the parser" () in
  Session.add_user session "hello";
  ignore
    (Session.add_message session
       (Message.assistant ~id:"msg_1" ~agent:"build" ~model
          ~tokens:
            {
              Message.input = 100000.;
              output = 1000.;
              reasoning = 0.;
              cache_read = 0.;
              cache_write = 0.;
            }
          []));
  let tui =
    Tui.create ~model:"m1" ~provider:"prov" ~directory:"/tmp/proj"
      ~color_enabled:false ~context_limits:[ ("prov/m1", 200000) ]
      session
  in
  let tabs =
    Tui_sidebar.create_tabs ~color_enabled:false
      [ Tui_sidebar.make_tab ~title:"Fix the parser" (Session.id session) ]
      (Session.id session)
  in
  Tui_app.create ~width ~height:40 ~tabs tui
  |> fun state ->
  Tui_app.set_settings_stored state (fun setting ->
      match setting.Tui_dialogs.path with
      | [ "session"; "sidebar" ] ->
          Option.map (fun value -> Tui_dialogs.SString value) config_sidebar
      | _ -> None)

let render state =
  Tui_app.render_lines ~color:false ~width:(Tui_app.width state)
    ~height:(Tui_app.height state) state

(* the indicator lives in the prompt footer (bottom rows) *)
let find_bottom state label =
  let lines = render state in
  let h = List.length lines in
  let rec go y = function
    | [] -> failwith ("par461: label not in footer: " ^ label)
    | line :: rest ->
        if y >= h - 3 && contains line label then
          let rec byte i =
            if String.sub line i (String.length label) = label then i
            else byte (i + 1)
          in
          (Tui.text_width (String.sub line 0 (byte 0)), y)
        else go (y + 1) rest
  in
  go 0 lines

let click state (x, y) =
  let state, _ =
    Tui_app.step_term_event state (`Mouse (`Press `Left, (x, y), []))
  in
  Tui_app.step_term_event state (`Mouse (`Release, (x, y), []))

let click_indicator state =
  click state (find_bottom state "101k")

let sidebar_title state =
  Tui_app.palette_dialog_of state ()
  |> Tui_dialog.visible_options
  |> List.find_opt (fun (item : Tui_dialog.item) ->
         item.value = "session.sidebar.toggle")
  |> Option.map (fun (item : Tui_dialog.item) -> item.title)

(* --- wide + config hide: indicator floats, scrim/esc close --- *)

let () =
  let state = make_state ~config_sidebar:(Some "hide") () in
  check "config hide wide hidden"
    ((Tui_app.layout state).sidebar_width = 0
    && not (Tui_app.layout state).sidebar_overlay);
  check "palette says show" (sidebar_title state = Some "Show sidebar");
  let state, action = click_indicator state in
  check "float action continues" (action = Tui_app.Continue);
  check "floated overlay at wide width"
    (state.Tui_app.sidebar_floating
    && (Tui_app.layout state).sidebar_overlay
    && (Tui_app.layout state).sidebar_width = 0);
  check "float records no layout" (state.Tui_app.layout_sidebar = None);
  check "palette says hide while floating"
    (sidebar_title state = Some "Hide sidebar");
  let lines = render state in
  check "floating title in right column"
    (List.exists
       (fun line ->
         String.length line >= 200
         && contains (String.sub line 158 42) "Fix the parser")
       lines);
  (* the indicator keeps only its ring while the sidebar shows *)
  let bottom =
    List.filteri (fun i _ -> i >= List.length lines - 3) lines
  in
  check "indicator ring only while floating"
    (not (List.exists (fun line -> contains line "101k") bottom));
  (* scrim click closes with no layout write *)
  let state, action = click state (10, 5) in
  check "scrim closes float"
    ((not state.Tui_app.sidebar_floating)
    && not (Tui_app.layout state).sidebar_overlay
    && state.Tui_app.layout_sidebar = None
    && action = Tui_app.Continue);
  (* escape closes a float the same way *)
  let state, _ = click_indicator state in
  check "refloated" (Tui_app.layout state).sidebar_overlay;
  let state, action =
    Tui_app.step_term_event state (`Key (`Escape, []))
  in
  check "esc closes float without layout write"
    ((not state.Tui_app.sidebar_floating)
    && not (Tui_app.layout state).sidebar_overlay
    && state.Tui_app.layout_sidebar = None
    && action = Tui_app.Continue);
  (* an external config change closes the toggle's open, not
     the float (sidebar.rs settings subscribe) *)
  let state, _ = click_indicator state in
  let followed, _ =
    Tui_app.follow_sidebar_setting state (fun setting ->
        match setting.Tui_dialogs.path with
        | [ "session"; "sidebar" ] -> Some (Tui_dialogs.SString "auto")
        | _ -> None)
  in
  check "config change keeps float"
    (followed.Tui_app.sidebar_floating
    && (Tui_app.layout followed).sidebar_overlay)

(* --- docked: indicator click closes as the key would --- *)

let () =
  let state = make_state () in
  check "wide docked" ((Tui_app.layout state).sidebar_width = 42);
  (* ring only beside the docked sidebar *)
  let state, action = click state (find_bottom state "◑") in
  check "docked indicator click hides"
    ((Tui_app.layout state).sidebar_width = 0
    && not state.Tui_app.sidebar_floating);
  check "docked indicator click persists hide"
    (action
    = Tui_app.Layout_changed [ ("sidebar", Json.String "hide") ])

(* --- narrow: float overlays, ctrl+c closes, no layout --- *)

let () =
  let state = make_state ~width:100 () in
  check "narrow hidden"
    ((Tui_app.layout state).sidebar_width = 0
    && not (Tui_app.layout state).sidebar_overlay);
  let state, action = click_indicator state in
  check "narrow float overlays"
    (state.Tui_app.sidebar_floating
    && (Tui_app.layout state).sidebar_overlay
    && state.Tui_app.layout_sidebar = None
    && action = Tui_app.Continue);
  let state, action =
    Tui_app.step_term_event state (`Key (`ASCII 'C', [ `Ctrl ]))
  in
  check "ctrl+c closes float without layout write"
    ((not state.Tui_app.sidebar_floating)
    && not (Tui_app.layout state).sidebar_overlay
    && state.Tui_app.layout_sidebar = None
    && action = Tui_app.Continue);
  (* the toggle-opened overlay still persists hide on scrim *)
  let state, _ =
    Tui_app.dispatch_command state "session.sidebar.toggle"
  in
  check "toggle overlay" (Tui_app.layout state).sidebar_overlay;
  let state, action = click state (10, 5) in
  check "scrim closes toggle overlay with layout hide"
    ((not (Tui_app.layout state).sidebar_overlay)
    && not state.Tui_app.sidebar.Tui_sidebar.open_
    && action
       = Tui_app.Layout_changed [ ("sidebar", Json.String "hide") ])

(* --- terminal: opening clears the float, float overlays it --- *)

let () =
  let state = make_state ~config_sidebar:(Some "hide") () in
  let state, _ = click_indicator state in
  check "floated before terminal" state.Tui_app.sidebar_floating;
  let state =
    Tui_app.open_terminal_pane state ~title:"Terminal" ~cols:80 ~rows:20
  in
  check "terminal opening clears float"
    (state.Tui_app.terminal_active
    && not state.Tui_app.sidebar_floating
    && not (Tui_app.layout state).sidebar_overlay);
  let state, _ = click_indicator state in
  check "float overlays terminal pane"
    (state.Tui_app.sidebar_floating && state.Tui_app.terminal_active
    && (Tui_app.layout state).sidebar_overlay
    && (Tui_app.layout state).sidebar_width > 0);
  let state, action =
    Tui_app.step_term_event state (`Key (`Escape, []))
  in
  check "esc closes float, terminal stays"
    ((not state.Tui_app.sidebar_floating)
    && state.Tui_app.terminal_active
    && action = Tui_app.Continue)

(* --- plugin panel / diff: appearance clears, click is inert --- *)

let () =
  let state = make_state ~config_sidebar:(Some "hide") () in
  let state, _ = click_indicator state in
  let state =
    Tui_app.set_screens state
      {
        state.Tui_app.screens with
        Tui_screens.plugin_panel = Some ("plug", "panel", "panel");
      }
  in
  check "plugin panel appearance clears float"
    ((not state.Tui_app.sidebar_floating)
    && not (Tui_app.layout state).sidebar_overlay);
  let state, _ = click_indicator state in
  check "indicator click inert under plugin panel"
    (not state.Tui_app.sidebar_floating);
  let state =
    Tui_app.set_screens state
      { state.Tui_app.screens with Tui_screens.plugin_panel = None }
  in
  check "panel close does not refloat"
    (not (Tui_app.layout state).sidebar_overlay);
  let state, _ = click_indicator state in
  check "refloated after panel" state.Tui_app.sidebar_floating;
  let state = Tui_app.open_panel state Tui_app.Diff in
  check "diff opening clears float"
    ((not state.Tui_app.sidebar_floating)
    && not (Tui_app.layout state).sidebar_overlay)


(* --- lock from float: docks and reflows (user 2026-12-31:
   locked sidebar stayed a floating overlay over the full-width
   transcript, lines clipped at the sidebar edge) --- *)

let () =
  let session = Session.create_new ~title:"Reflow" () in
  Session.add_user session "hello";
  let long =
    String.concat " "
      (List.init 40 (fun i -> Printf.sprintf "word%02d" i))
    ^ " TAILWORD"
  in
  ignore
    (Session.add_message session
       (Message.assistant_text ~agent:"build" ~model
          ~tokens:
            {
              Message.input = 100000.;
              output = 1000.;
              reasoning = 0.;
              cache_read = 0.;
              cache_write = 0.;
            }
          long));
  let tui =
    Tui.create ~model:"m1" ~provider:"prov" ~directory:"/tmp/proj"
      ~color_enabled:false ~context_limits:[ ("prov/m1", 200000) ]
      session
  in
  let tabs =
    Tui_sidebar.create_tabs ~color_enabled:false
      [ Tui_sidebar.make_tab ~title:"Reflow" (Session.id session) ]
      (Session.id session)
  in
  let state =
    Tui_app.create ~width:200 ~height:40 ~tabs tui
    |> fun state ->
    Tui_app.set_settings_stored state (fun setting ->
        match setting.Tui_dialogs.path with
        | [ "session"; "sidebar" ] -> Some (Tui_dialogs.SString "hide")
        | _ -> None)
  in
  let state, _ = click_indicator state in
  check "floated overlay before lock"
    (state.Tui_app.sidebar_floating
    && (Tui_app.layout state).sidebar_overlay
    && (Tui_app.layout state).sidebar_width = 0);
  let lines = render state in
  let lock_y =
    let rec go y = function
      | [] -> failwith "par461: lock row not rendered"
      | line :: rest ->
          if contains line "Lock sidebar" then y else go (y + 1) rest
    in
    go 0 lines
  in
  let state, _ = click state (200 - 42 + 5, lock_y) in
  check "lock clears float" (not state.Tui_app.sidebar_floating);
  check "locked sidebar docked, transcript reflows"
    ((Tui_app.layout state).sidebar_width = 42
    && not (Tui_app.layout state).sidebar_overlay
    && (Tui_app.layout state).content_width = 200 - 42);
  let lines = render state in
  check "tail word visible after reflow"
    (List.exists (fun line -> contains line "TAILWORD") lines);
  check "no rendered line exceeds terminal width"
    (List.for_all (fun line -> Tui.text_width line <= 200) lines);
  (* unlock: stays docked while wide, no overlay return *)
  let lock_y = 3 in
  let state, _ = click state (200 - 42 + 5, lock_y) in
  check "unlock keeps docked wide sidebar"
    ((not state.Tui_app.sidebar.Tui_sidebar.locked)
    && (Tui_app.layout state).sidebar_width = 42
    && not (Tui_app.layout state).sidebar_overlay)

let () = print_endline "par461 ok"

(* par649: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   component/session-tabs.tsx MouseCloseHold / holdCloseCell /
   heldSessionTabLayout / HorizontalSessionTabs, plus the
   sidebar/diff/mini/form surfaces the par601-645 rescans
   already locked).

   Gap fixed: closing a horizontal tab from its close glyph
   reflowed the strip immediately, so the neighbour's close
   glyph jumped away from the pointer. Upstream holds the
   strip layout for MOUSE_CLOSE_HOLD_MS (5000ms): the visible
   window and widths stay, the target neighbour (next tab,
   else previous, joining the window when it was hidden) is
   resized so its close glyph lands on the clicked column,
   and repeated clicks at that column close successive tabs.
   The hold releases on the timer, a terminal resize, leaving
   the strip, a press on a tab/add slot (middle/right too),
   or any other membership change. ococ had no hold at all;
   it now snapshots on the close-glyph release, chains on a
   second close, hands the hover to the neighbour under the
   pointer, and paints/hit-tests against the held layout. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par649: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let tabs_of ids =
  Tui_sidebar.create_tabs
    (List.map (fun id -> Tui_sidebar.make_tab ~title:id id) ids)
    (List.hd ids)

let ids_of state =
  List.map (fun tab -> tab.Tui_sidebar.session_id) state.Tui_sidebar.tabs

(* --- pure held layout --- *)

let () =
  let state = tabs_of [ "a"; "b"; "c"; "d" ] in
  let layout = Tui_sidebar.horizontal_layout ~width:80 state in
  check "adaptive widths" (layout.hl_widths = [ 23; 18; 18; 18 ]);
  (* close b at its glyph column 23 + 18 - 2 = 39 *)
  let hold =
    match
      Tui_sidebar.make_mouse_close_hold ~width:80 state "b" 39
    with
    | Some hold -> hold
    | None -> failwith "par649: hold snapshot"
  in
  check "target is next" (hold.hold_target = "c");
  (* unchanged membership: the snapshot layout as-is *)
  (match Tui_sidebar.held_tab_layout hold state.tabs with
   | Some held ->
       check "unchanged widths" (held.hl_widths = [ 23; 18; 18; 18 ]);
       check "unchanged count" (held.hl_count = 4 && held.hl_after = 0)
   | None -> failwith "par649: unchanged held layout");
  (* removed: c keeps its glyph at column 39 *)
  let after = tabs_of [ "a"; "c"; "d" ] in
  (match Tui_sidebar.held_tab_layout hold after.tabs with
   | Some held ->
       check "removed widths" (held.hl_widths = [ 23; 18; 18 ]);
       check "removed total" (held.hl_total = 59 && held.hl_markers = 0)
   | None -> failwith "par649: removed held layout");
  let hit =
    Tui_sidebar.tab_at_horizontal ~hold ~width:80 after 39
  in
  check "glyph column hits target"
    (match hit with
     | Some (_, tab, close_x) ->
         tab.session_id = "c" && close_x = 39
     | None -> false);
  (* without the hold the strip reflows and the glyph moves *)
  let hit = Tui_sidebar.tab_at_horizontal ~width:80 after 39 in
  check "adaptive glyph moved"
    (match hit with
     | Some (_, tab, close_x) ->
         tab.session_id = "c" && close_x = 50
     | None -> false);
  (* chained close: snapshot from the held layout *)
  let hold2 =
    match
      Tui_sidebar.make_mouse_close_hold ~hold ~width:80 after "c" 39
    with
    | Some hold -> hold
    | None -> failwith "par649: chained hold"
  in
  check "chained target" (hold2.hold_target = "d");
  check "chained widths" (hold2.hold_widths = [ 23; 18; 18 ]);
  (match
     Tui_sidebar.held_tab_layout hold2 (tabs_of [ "a"; "d" ]).tabs
   with
   | Some held -> check "chained held" (held.hl_widths = [ 23; 18 ])
   | None -> failwith "par649: chained held layout");
  (* closing the last tab targets the previous, widened to the
     clicked column: d glyph at 75, c grows 18 -> 36 *)
  let hold =
    match Tui_sidebar.make_mouse_close_hold ~width:80 state "d" 75 with
    | Some hold -> hold
    | None -> failwith "par649: last hold"
  in
  check "last target is previous" (hold.hold_target = "c");
  (match
     Tui_sidebar.held_tab_layout hold (tabs_of [ "a"; "b"; "c" ]).tabs
   with
   | Some held ->
       check "previous widened" (held.hl_widths = [ 23; 18; 36 ])
   | None -> failwith "par649: previous held layout");
  (* closing the first tab: b widens to the clicked column *)
  let hold =
    match Tui_sidebar.make_mouse_close_hold ~width:80 state "a" 21 with
    | Some hold -> hold
    | None -> failwith "par649: first hold"
  in
  (match
     Tui_sidebar.held_tab_layout hold (tabs_of [ "b"; "c"; "d" ]).tabs
   with
   | Some held -> check "first held" (held.hl_widths = [ 23; 18; 18 ])
   | None -> failwith "par649: first held layout");
  (* a lone tab holds nothing *)
  check "lone tab no hold"
    (Tui_sidebar.make_mouse_close_hold ~width:80 (tabs_of [ "a" ]) "a" 21
     = None);
  (* a hidden target joins the window at the clicked column *)
  let hold : Tui_sidebar.mouse_close_hold =
    {
      hold_items = [ "a"; "b"; "c"; "d"; "e" ];
      hold_ids = [ "a"; "b" ];
      hold_widths = [ 20; 17 ];
      hold_closed = "b";
      hold_target = "c";
      hold_x = 35;
    }
  in
  (match
     Tui_sidebar.held_tab_layout hold
       (tabs_of [ "a"; "c"; "d"; "e" ]).tabs
   with
   | Some held ->
       check "hidden target joins"
         (held.hl_start = 0 && held.hl_count = 2
          && held.hl_widths = [ 20; 17 ] && held.hl_after = 2
          && held.hl_markers = 3)
   | None -> failwith "par649: hidden target layout");
  (* any other membership change releases *)
  check "membership change releases"
    (Tui_sidebar.held_tab_layout hold (tabs_of [ "a"; "c"; "x" ]).tabs
     = None);
  check "reorder releases"
    (Tui_sidebar.held_tab_layout hold
       (tabs_of [ "b"; "a"; "c"; "d"; "e" ]).tabs
     = None);
  (* a target squeezed below one cell releases *)
  let squeezed = { hold with hold_x = 10 } in
  check "squeezed target releases"
    (Tui_sidebar.held_tab_layout squeezed
       (tabs_of [ "a"; "c"; "d"; "e" ]).tabs
     = None)

(* --- app mouse flow --- *)

let make_app () =
  let session = Session.create_new ~title:"Alpha" () in
  Session.add_user session "hi";
  let tui =
    Tui.create ~model:"m" ~provider:"test" ~directory:"/tmp/proj"
      ~color_enabled:false session
  in
  let app = Tui_app.create ~width:80 ~height:40 tui in
  let sid = Session.id session in
  ( {
      app with
      Tui_app.tabs =
        Tui_sidebar.create_tabs ~color_enabled:false
          [
            Tui_sidebar.make_tab ~title:"Alpha" sid;
            Tui_sidebar.make_tab ~title:"Beta" "ses_beta";
            Tui_sidebar.make_tab ~title:"Gamma" "ses_gamma";
            Tui_sidebar.make_tab ~title:"Delta" "ses_delta";
          ]
          sid;
    },
    sid )

let mouse kind x y = `Mouse (kind, (x, y), [])

let close_at app x =
  let app, _ = Tui_app.step_term_event app (mouse (`Press `Left) x 0) in
  Tui_app.step_term_event app (mouse `Release x 0)

let () =
  let app, sid = make_app () in
  (* hover Beta, close it at its glyph column 39 *)
  let app, _ = Tui_app.step_term_event app (mouse `Drag 30 0) in
  check "hover beta" (app.tab_hovered = Some "ses_beta");
  let app, _ = close_at app 39 in
  check "beta closed"
    (ids_of app.tabs = [ sid; "ses_gamma"; "ses_delta" ]);
  check "hold taken" (app.tab_close_hold <> None);
  check "hover handed to gamma" (app.tab_hovered = Some "ses_gamma");
  let line =
    List.hd (Tui_app.render_lines ~color:false ~width:80 ~height:40 app)
  in
  check "glyph rendered" (contains line "\u{2715}");
  (* the same column closes Gamma, then Delta takes the hover *)
  let app, _ = close_at app 39 in
  check "gamma closed by same column"
    (ids_of app.tabs = [ sid; "ses_delta" ]);
  check "hover handed to delta" (app.tab_hovered = Some "ses_delta");
  check "hold chained" (app.tab_close_hold <> None);
  (* leaving the strip releases *)
  let app, _ = Tui_app.step_term_event app (mouse `Drag 39 20) in
  check "leave releases"
    (app.tab_close_hold = None && app.tab_hovered = None);
  (* a press on another tab releases *)
  let app, _sid = make_app () in
  let app, _ = Tui_app.step_term_event app (mouse `Drag 30 0) in
  let app, _ = close_at app 39 in
  check "hold retaken" (app.tab_close_hold <> None);
  let app, _ = Tui_app.step_term_event app (mouse (`Press `Left) 5 0) in
  check "tab press releases" (app.tab_close_hold = None);
  (* the 5s timer releases *)
  let app, _sid = make_app () in
  let app, _ = Tui_app.step_term_event app (mouse `Drag 30 0) in
  let app, _ = close_at app 39 in
  let expiry =
    match app.tab_close_hold with
    | Some (_, expiry, _) -> expiry
    | None -> failwith "par649: expiry"
  in
  let app = Tui_app.tick ~now:(expiry -. 0.1) app in
  check "hold survives before expiry" (app.tab_close_hold <> None);
  let app = Tui_app.tick ~now:(expiry +. 0.1) app in
  check "timer releases" (app.tab_close_hold = None);
  (* a terminal resize releases *)
  let app, _sid = make_app () in
  let app, _ = Tui_app.step_term_event app (mouse `Drag 30 0) in
  let app, _ = close_at app 39 in
  let app, _ = Tui_app.step_term_event app (`Resize (100, 40)) in
  check "resize releases" (app.tab_close_hold = None);
  print_endline "par649 ok"

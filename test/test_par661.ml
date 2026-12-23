(* par661: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   packages/tui/src/component/session-tabs-rail.tsx
   SessionTabsRailControls / SessionTabHalfRow,
   component/session-tabs.tsx belowHighlighted and the compact
   item paint, and the cli-rs twin
   packages/cli-rs/crates/tui/src/tabs/rail.rs compact paint).

   Gap fixed: the compact rail's half rows.  The half row
   above the search control painted ▄ in raised.high
   unconditionally, where the original paints it in the
   hover tint only while the control is hovered and in
   raised.base on raised.base (invisible) otherwise.  The
   row below the control and the separator between two
   highlighted neighbours were half rows over the rail
   background, where the original paints them solid
   highlight (fg and bg both the blended hover tint: the
   lower item's ▄ over a highlighted neighbour, the search
   row's ▀ over a highlighted tab below).  belowHighlighted
   also read the first tab whatever the scroll, where the
   original reads the tab at floor(scrollTop / stride), or
   the add slot past the last tab. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par661: " ^ name)

let tabs active =
  Tui_sidebar.create_tabs
    [
      Tui_sidebar.make_tab ~title:"Alpha" "ses_a";
      Tui_sidebar.make_tab ~title:"Beta" "ses_b";
    ]
    active

let row lines index = List.nth lines index

let () =
  (* head rows: 0 half row, 1 search, 2 half row; content
     from row 3: tab, separator, tab, separator, add *)
  let plain =
    Tui_sidebar.render_tabs ~color:false ~width:5 ~height:12 (tabs "ses_a")
  in
  check "top half row invisible at rest" (row plain 0 = "     ");
  check "below row over highlighted tab"
    (row plain 2 = "\u{2584}\u{2584}\u{2584}\u{2584}\u{2584}");
  check "separator under highlighted tab"
    (row plain 4 = "\u{2580}\u{2580}\u{2580}\u{2580}\u{2580}");
  let search =
    Tui_sidebar.render_tabs ~color:false ~width:5 ~height:12
      ~search_hovered:true (tabs "ses_a")
  in
  check "top half row while search hovered"
    (row search 0 = "\u{2584}\u{2584}\u{2584}\u{2584}\u{2584}");
  check "below row while search hovered"
    (row search 2 = "\u{2580}\u{2580}\u{2580}\u{2580}\u{2580}");
  (* solid highlight: same glyph, different paint, when the
     tab below the search control is highlighted too *)
  let solid =
    Tui_sidebar.render_tabs ~color:true ~width:5 ~height:12
      ~search_hovered:true (tabs "ses_a")
  in
  let half =
    Tui_sidebar.render_tabs ~color:true ~width:5 ~height:12
      ~search_hovered:true (tabs "ses_other")
  in
  check "search below row solid over highlighted tab"
    (row solid 2 <> row half 2);
  (* separator between two highlighted neighbours (active
     above, hovered below) is solid, not a half row *)
  let both =
    Tui_sidebar.render_tabs ~color:true ~width:5 ~height:12 ~hovered:"ses_b"
      (tabs "ses_a")
  in
  let below_only =
    Tui_sidebar.render_tabs ~color:true ~width:5 ~height:12 ~hovered:"ses_b"
      (tabs "ses_other")
  in
  check "separator glyph is the lower item's half row"
    (row
       (Tui_sidebar.render_tabs ~color:false ~width:5 ~height:12
          ~hovered:"ses_b" (tabs "ses_a"))
       4
    = "\u{2584}\u{2584}\u{2584}\u{2584}\u{2584}");
  check "separator solid between highlighted neighbours"
    (row both 4 <> row below_only 4);
  (* belowHighlighted follows the scroll: with the active tab
     scrolled to the bottom the tab under the search control
     is a middle one, so a highlighted first tab (scrolled
     away) no longer paints the row below the control *)
  let many =
    Tui_sidebar.create_tabs
      (List.init 10 (fun i ->
           Tui_sidebar.make_tab
             ~title:("Session " ^ string_of_int i)
             ("ses_" ^ string_of_int i)))
      "ses_9"
  in
  let scrolled =
    Tui_sidebar.render_tabs ~color:false ~width:5 ~height:9 ~hovered:"ses_0"
      many
  in
  check "below row reads the scrolled-to tab" (row scrolled 2 = "     ");
  print_endline "par661 ok"

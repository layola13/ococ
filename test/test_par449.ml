(* par449: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (read as text only: cli-rs ui/form.rs date_time +
   util/time.rs parse/parse_rfc3339/fields, tui
   routes/session/sidebar.tsx scrollbar, feature-plugins/
   sidebar/*, util/diff.ts + cli-rs ui/diff.rs + diffs/tree.rs,
   mini form.shared/footer.width/verbosity/prompt.shared).

   Gaps fixed:
   - form date-time: the shared Auth_login helper was a hybrid
     matching neither client -- it took a zone after HH:MM, a
     space-separated HH:MM and a colon-less offset, and refused
     a leap second and single-digit fields. It now follows
     ui/form.rs date_time() exactly: strict-width RFC 3339 is
     the only zoned shape (Z/z, +-HH:MM, U+2212 minus, offset
     hours below 24, second 60 counts), else the chrono-style
     fields() shapes "%Y-%m-%dT%H:%M:%S%.f", "%Y-%m-%dT%H:%M",
     "%Y-%m-%d %H:%M:%S" (the space literal trims any amount,
     none included) and a bare date, with Pattern_White_Space
     trimmed before every number, 1-2 digit fields, a signed
     year of any length inside the chrono year range.
   - sidebar scrollbar: drop_last_cell mistook the '[' of a
     CSI for its final byte, counted the SGR parameters as
     visible and dropped only the closing 'm', so a colored
     thumb row painted one cell wider than the sidebar (the
     permission scrollbox in tui_live shares the helper). It
     now skips ANSI escapes and drops the last visible cell.
   - test_par361 carried three checks the par425 email
     arbitration and this date-time alignment supersede
     (FEFF email, leap second, colon-less offset); par361 was
     red on the FEFF check at 8c7c62f1 and is green again.

   Rescanned, already matching: sidebar context/limit/mcp/
   todo/footer sections and the onboarding gate; diff
   split_added/split_hunks/gutter last_line, file-tree
   build/flatten/collapse-chain/move/truncate chain, image
   suffix and preview gates; mini form pick/commit/ack/
   unsupported order, statusline stage policy, verbosity
   presets/cycle/nearest; form initial/selected/rows/custom/
   toggle/set-custom, email dot/whitespace, uri host rules. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par449: " ^ name)

let () =
  let dt = Auth_login.form_valid_date_time in
  (* shapes both arms accept *)
  check "bare date" (dt "2026-01-01");
  check "t hh:mm" (dt "2026-01-01T12:00");
  check "t seconds" (dt "2026-01-01T12:00:30");
  check "t fraction" (dt "2026-01-01T12:00:30.25");
  check "t fraction long" (dt "2026-01-01T12:00:30.123456789012345");
  check "rfc3339 z" (dt "2026-01-01T12:00:30Z");
  check "rfc3339 lower" (dt "2026-01-01t12:00:30z");
  check "rfc3339 space sep" (dt "2026-01-01 12:00:30Z");
  check "rfc3339 offset" (dt "2026-01-01T12:00:30+02:00");
  check "rfc3339 offset max" (dt "2026-01-01T12:00:30-23:59");
  check "rfc3339 u2212 offset" (dt "2026-01-01T12:00:30\u{2212}05:00");
  check "space seconds" (dt "2026-01-01 12:00:30");
  (* fields() flexibility the hybrid refused *)
  check "single digit date" (dt "2026-1-1");
  check "single digit time" (dt "2026-01-01T1:2");
  check "single digit seconds" (dt "2026-01-01T1:2:3");
  check "leap second" (dt "2026-01-01T23:59:60");
  check "leap second zoned" (dt "2026-01-01T23:59:60Z");
  check "signed year" (dt "+2026-01-01");
  check "negative year" (dt "-0001-01-01T12:00");
  check "long signed year" (dt "+20261-01-01");
  check "space before numbers" (dt "2026- 1- 1T 1: 2");
  check "leading space" (dt " 2026-01-01");
  check "tab separator" (dt "2026-01-01\t12:00:30");
  check "no separator space shape" (dt "2026-01-0112:00:30");
  check "year zero leap" (dt "0000-02-29");
  (* shapes the hybrid took and ui/form.rs refuses *)
  check "zone after hh:mm" (not (dt "2026-01-01T12:00Z"));
  check "offset after hh:mm" (not (dt "2026-01-01T12:00+02:00"));
  check "space hh:mm" (not (dt "2026-01-01 12:00"));
  check "offset no colon" (not (dt "2026-01-01T12:00:30-0530"));
  check "offset hour 24" (not (dt "2026-01-01T12:00:30+24:00"));
  check "offset minute 60" (not (dt "2026-01-01T12:00:30+02:60"));
  check "second 61" (not (dt "2026-01-01T12:00:61"));
  check "hour 24" (not (dt "2026-01-01T24:00"));
  check "minute 60" (not (dt "2026-01-01T12:60"));
  check "month 00" (not (dt "2026-00-01"));
  check "day 00" (not (dt "2026-01-00"));
  check "bad date" (not (dt "2026-02-30T12:00"));
  check "fraction needs digit" (not (dt "2026-01-01T12:00:30."));
  check "fraction zoned needs digit"
    (not (dt "2026-01-01T12:00:30.Z"));
  check "bare separator" (not (dt "2026-01-01T"));
  check "trailing garbage" (not (dt "2026-01-01T12:00:00xyz"));
  check "trailing space" (not (dt "2026-01-01 "));
  check "five digit unsigned year" (not (dt "20261-01-01"));
  check "year past chrono range" (not (dt "+262143-01-01"));
  check "year before chrono range" (not (dt "-262144-01-01"));
  check "garbage" (not (dt "soon"));
  check "empty" (not (dt ""));
  (* the same gate behind the mini/session/connect validators *)
  let field =
    Mini_service.form_field ~key:"t" ~format:"date-time"
      Mini_service.F_string
  in
  let v value =
    Mini_service.form_validate_value field (Some (Mini_service.Str value))
  in
  check "mini leap second ok" (v "2026-01-01T23:59:60Z" = None);
  check "mini zone after hh:mm bad"
    (v "2026-01-01T12:00Z" = Some "Expected a date and time");
  (* sidebar scrollbar thumb replaces the last cell, colored *)
  check "drop plain" (Tui_sidebar.drop_last_cell "abc" = "ab");
  check "drop styled"
    (Tui_sidebar.drop_last_cell "\027[38;2;1;2;3mab \027[0m"
     = "\027[38;2;1;2;3mab");
  check "drop styled no pad"
    (Tui_sidebar.drop_last_cell "\027[48;2;4;5;6m  \027[0m"
     = "\027[48;2;4;5;6m ");
  check "drop empty" (Tui_sidebar.drop_last_cell "" = "");
  check "drop escape only"
    (Tui_sidebar.drop_last_cell "\027[0m" = "\027[0m");
  let todos =
    List.init 20 (fun i ->
        {
          Tui_sidebar.content = Printf.sprintf "todo %d" i;
          status = Tui_sidebar.Pending;
        })
  in
  let sidebar =
    Tui_sidebar.create_sidebar ~title:"Session" ~todos
      ~color_enabled:true ()
  in
  let lines =
    Tui_sidebar.render_sidebar ~color:true ~width:42 ~height:12 sidebar
  in
  check "sidebar rows" (List.length lines = 12);
  check "thumb present"
    (List.exists
       (fun line -> Tui_util.string_width line = 42
                    && String.length line > 0)
       lines);
  check "every row exactly sidebar width"
    (List.for_all
       (fun line -> Tui_util.string_width line = 42)
       lines);
  check "thumb glyph painted"
    (List.exists
       (fun line ->
         let rec find i =
           i + 3 <= String.length line
           && (String.sub line i 3 = "\u{2590}" || find (i + 1))
         in
         find 0)
       lines);
  print_endline "par449 ok"

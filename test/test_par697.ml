(* par697: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run, reference tree untouched: TS
   feature-plugins/sidebar/{todo,mcp,context,limit,footer}.tsx,
   component/todo-item.tsx, util/{todo,diff,form,session,
   connected-provider,usage-limits}.ts,
   feature-plugins/system/diff-viewer{,-image,-file-menu}.tsx +
   diff-viewer-file-tree{,-utils}.ts[x], routes/session/
   {sidebar,form}.tsx, mini/{form.shared,footer.form,
   footer.width,footer.command,verbosity,variant.shared,mono,
   splash}.ts[x]; cli-rs tui/src/plugins/{sidebar_*,
   diffs/{tree,view,viewer,help,sources,base_branch,
   file_menu}.rs}, tui/src/routes/session/{sidebar,form}.rs,
   ui/src/{form,diff}.rs, mini/src/{settings,variants,
   splash}.rs + footers/{form,mod}.rs).

   No provable new 1:1 gap found in this pass.  The divergences
   met are the already-settled TS/cli-rs choices (mini form
   unsupported ordering unknown-before-conditional, session
   form empty-placeholder and empty-multiselect-drop readings,
   verbosity nearest-preset tie to the earlier preset, unknown
   work-spinner cycling from index 0, splash title whitespace
   set, context cold-start gating).  These probes pin edges no
   earlier par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par697: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

module S = Mini_service
module F = Tui_feature
module P = Form_present

let () =
  (* --- sidebar Todo (todo.tsx + todo-item.tsx): a newline in
     the content keeps the marker on the first row only, the
     continuation aligns under the content (four cells in),
     and a trailing empty line still takes its row --- *)
  let sidebar =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~todos:
        [
          {
            Tui_sidebar.content = "first\nsecond";
            status = Tui_sidebar.In_progress;
          };
        ]
      ()
  in
  let lines = Tui_sidebar.todo_section ~width:42 sidebar in
  check "todo newline rows"
    (List.length lines = 3
    && contains (List.nth lines 1) "[•] first"
    && contains (List.nth lines 2) "    second"
    && not (contains (List.nth lines 2) "[•]"));
  let sidebar =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~todos:
        [ { Tui_sidebar.content = "done\n"; status = Tui_sidebar.Completed } ]
      ()
  in
  check "todo trailing newline row"
    (List.length (Tui_sidebar.todo_section ~width:42 sidebar) = 3)

let () =
  (* --- sidebar MCP (mcp.tsx): the name truncates so the
     status label keeps its cells at the right edge, even
     when the label is an unknown raw status longer than the
     known ones --- *)
  let sidebar =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~mcp:
        [
          {
            Tui_sidebar.name = String.make 40 'x';
            status = Tui_sidebar.Other_mcp "warming-up";
          };
        ]
      ()
  in
  let lines = Tui_sidebar.mcp_section ~width:42 sidebar in
  check "mcp long name keeps label"
    (List.length lines = 2
    && contains (List.nth lines 1) "warming-up"
    && String.length (List.nth lines 1) <= 42 + 8)

let () =
  (* --- diff split view (patch-diff split / split_diff_lines):
     interleaved deletions and additions in one run pair in
     order, the shorter side blanks, headers span whole, and
     a context line repeats in both columns --- *)
  let lines =
    F.split_diff_lines ~width:23
      [
        "@@ -1,3 +1,3 @@";
        "-old one";
        "+new one";
        "-old two";
        " context";
        "+added";
      ]
  in
  check "split interleaved pairing"
    (lines
     = [
         "@@ -1,3 +1,3 @@";
         "-old one   │ +new one  ";
         "-old two   │           ";
         "context    │ context   ";
         "           │ +added    ";
       ])

let () =
  (* --- diff hunk jump (diff-viewer.tsx jumpRelativeHunk):
     a selected hunk whose recorded scroll no longer matches
     falls back to the first hunk below / last above the
     viewport top (scrollTop + header height 2), strict on
     both sides; a matching selection steps from itself and
     past either end is a no-op --- *)
  let anchors = [ (0, 0, 2); (0, 1, 10); (1, 0, 20) ] in
  check "jump stale selection forward"
    (F.jump_hunk ~anchors ~selected:(Some (0, 0, 0)) ~scroll_top:8 1
     = Some (1, 0, 20));
  check "jump stale selection backward strict"
    (F.jump_hunk ~anchors ~selected:(Some (1, 0, 0)) ~scroll_top:8 (-1)
     = Some (0, 0, 2));
  check "jump matching selection steps"
    (F.jump_hunk ~anchors ~selected:(Some (0, 1, 8)) ~scroll_top:8 1
     = Some (1, 0, 20));
  check "jump past last is no-op"
    (F.jump_hunk ~anchors ~selected:(Some (1, 0, 8)) ~scroll_top:8 1
     = None);
  check "jump before first is no-op"
    (F.jump_hunk ~anchors ~selected:(Some (0, 0, 8)) ~scroll_top:8 (-1)
     = None)

let () =
  (* --- mini statusline identity (footer.width.ts identity):
     a name exactly cells+ellipsis wide stays whole at the
     8-cell stage, one cell wider truncates with trimEnd
     before the ellipsis, and an empty variant adds no
     brackets --- *)
  let text_of name variant =
    (* width 9 admits the 8-cell identity stage but not the
       24-cell/full stages for a 10-cell name, so the stage
       under test is the one that paints *)
    Mini.footer_statusline_policy ~width:9 ~mono:false
      ~model:(name, variant) ()
    |> Mini.statusline_text ~mono:false
  in
  check "identity exact fit whole"
    (text_of "123456789" None = "123456789");
  check "identity one wider truncates"
    (text_of "12345678 9" None = "12345678…");
  let wide name variant =
    Mini.footer_statusline_policy ~width:80 ~mono:false
      ~model:(name, variant) ()
    |> Mini.statusline_text ~mono:false
  in
  check "identity empty variant no brackets"
    (wide "model" (Some "") = "model");
  check "identity variant brackets"
    (wide "model" (Some "high") = "model [high]")

let () =
  (* --- mini form rows/selection (util/form.ts formRows /
     formSelected): a multiselect without options has no
     rows, a boolean answers Yes/No, an unmatched string on
     a custom string field selects the custom row past the
     options, and an array answer always selects row 0 --- *)
  let multi = S.form_field ~key:"m" S.F_multiselect in
  check "form rows multiselect no options" (S.form_rows (Some multi) = []);
  let boolean = S.form_field ~key:"b" S.F_boolean in
  check "form selected boolean no"
    (S.form_selected (Some boolean) (Some (S.Bool false)) = 1);
  check "form selected boolean unmatched"
    (S.form_selected (Some boolean) (Some (S.Str "yes")) = 0);
  let custom =
    S.form_field ~key:"s" ~custom:true
      ~options:
        [
          { S.value = "a"; label = "A"; description = None };
          { S.value = "b"; label = "B"; description = None };
        ]
      S.F_string
  in
  check "form selected custom row"
    (S.form_selected (Some custom) (Some (S.Str "mine")) = 2);
  check "form selected array row zero"
    (S.form_selected (Some custom) (Some (S.Str_list [ "b" ])) = 0)

let () =
  (* --- mini form validation (util/form.ts formValidateValue):
     an empty required multiselect reads select-at-least-one
     before minItems, an empty optional one still fails a
     positive minItems, and a non-array multiselect answer
     is expected-selections --- *)
  let required =
    S.form_field ~key:"m" ~required:true ~min_items:2 S.F_multiselect
  in
  check "form validate required empty multi"
    (S.form_validate_value required (Some (S.Str_list []))
     = Some "Select at least one option");
  let optional = S.form_field ~key:"m" ~min_items:1 S.F_multiselect in
  check "form validate optional empty multi min"
    (S.form_validate_value optional (Some (S.Str_list []))
     = Some "Select at least 1");
  check "form validate multi non-array"
    (S.form_validate_value optional (Some (S.Str "a"))
     = Some "Expected selections")

let () =
  (* --- session form review display (form.tsx review row):
     an answered empty string shows blank, not (not
     answered); a false boolean shows its No label; an
     unanswered optional field is (not answered) --- *)
  let field = P.make_field ~key:"s" "string" in
  let view = P.create_view ~title:"T" ~fields:[ field ] in
  let answered =
    { view with P.answers = [ ("s", Json.String "") ] }
  in
  check "review empty string blank" (P.display_value answered field = "");
  check "review unanswered optional"
    (P.display_value view field = "(not answered)");
  let boolean = P.make_field ~key:"b" "boolean" in
  let view = P.create_view ~title:"T" ~fields:[ boolean ] in
  let answered =
    { view with P.answers = [ ("b", Json.Bool false) ] }
  in
  check "review boolean false label" (P.display_value answered boolean = "No")

let () = print_endline "par697 ok"

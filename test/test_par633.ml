(* par633: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/{context,footer,limit,mcp,todo}.tsx,
   routes/session/{sidebar,form}.tsx, component/patch-diff.tsx,
   feature-plugins/system/diff-viewer{,-file-menu,-file-tree,
   -file-tree-utils,-image}.tsx, util/{diff,form,permission,
   todo,usage-limits}.ts, and mini/{catalog,form,permission,
   prompt,session,variant}.shared.ts, mini/{footer.command,
   footer.form,footer.menu,footer.width,mono,splash,
   verbosity}.ts(x), plus the cli-rs twins the earlier rescans
   aligned to where TS and cli-rs diverge: sidebar_*.rs,
   ui/{form,diff,permission}.rs, mini footers/{form,permission,
   menu,panel}.rs and settings.rs).

   No provable gap found this pass beyond the divergences the
   earlier rescans already aligned to the cli-rs twins (Rust
   trim in the mini panel match and permission reply, the
   settings spinner cycle's unwrap_or(0) for an unknown id,
   form placeholder/answer/truncate rulings); the probes below
   pin behaviour those rescans had not locked:
   - sidebar mcp/todo closed at two rows (the mcp suffix shows
     whenever closed, the todo suffix only past two, rows show
     either way), the content gap blank between sections, the
     onboarding terminal-height gate, limit NaN/infinity/-0/
     sub-cent wording, context zero tokens with a NaN cost, and
     the scroll clamp at both ends;
   - diff parse_patch binary/rename/quoted-tab/bare/new/deleted/
     mode-only headers and in-hunk ---/+++ content counts, the
     collapsed-chain flatten expanded-head rule, parent
     directories, tree row status fallbacks, heading geometry
     for a reviewed image, duplicate visible files in the body
     anchors, a whitespace patch not taking the no-patch
     fallback, and jump_hunk past either end from a selection;
   - mini permission shift with Always unavailable or selected
     outside the options, form move wrap from an out-of-range
     selection, variant menu current on a literal "default",
     queued entry CR kept, settings spinner label/cycle for an
     unknown id, panel match Rust-trim query (NEL empty, FEFF
     searched), model panel footer override gates, and the
     footer prompt layout padding/menu floors;
   - session form digit on the custom row starting the edit,
     digit past the rows inert, space on a picked/unpicked
     multiselect custom row, empty commits (required
     multiselect and optional min-length string), pick
     validation keeping the answer unset, duplicate extra
     multiselect rows, selected_for_value fallbacks, paste
     folding/inert surfaces, select_tab commit-failure
     direction, action labels, number placeholders, review
     line estimate over a truncated label, and ctrl-c/ctrl-d/
     escape in textual vs custom edits. *)

open Ocaml_opencode_lib
module S = Mini_service
module F = Tui_feature
module P = Form_present

let check name cond = if not cond then failwith ("par633: " ^ name)

let contains haystack needle =
  let len = String.length haystack and nlen = String.length needle in
  let rec go i =
    i + nlen <= len && (String.sub haystack i nlen = needle || go (i + 1))
  in
  go 0

let sidebar_text sidebar =
  Tui_sidebar.render_sidebar ~color:false ~height:30 sidebar
  |> String.concat "\n"

let any_line sidebar needle = contains (sidebar_text sidebar) needle

(* --- sidebar: closed-at-two asymmetry, gaps, gates, clamp --- *)

let () =
  (* mcp.tsx: the "(N active)" suffix gates on !open alone, the
     rows on length <= 2 || open; todo.tsx gates its suffix on
     length > 2 && !open, so at two closed rows mcp shows
     suffix + rows while todo shows rows only *)
  let mcp =
    Tui_sidebar.create_sidebar ~color_enabled:false ~mcp_open:false
      ~mcp:
        [
          { Tui_sidebar.name = "alpha"; status = Tui_sidebar.Connected };
          { Tui_sidebar.name = "beta"; status = Tui_sidebar.Failed };
        ]
      ()
  in
  check "mcp two closed suffix and rows"
    (any_line mcp "MCP (1 active, 1 error)"
    && any_line mcp "alpha" && any_line mcp "Connected"
    && any_line mcp "beta" && any_line mcp "Error");
  let todo =
    Tui_sidebar.create_sidebar ~color_enabled:false ~todo_open:false
      ~todos:
        [
          { Tui_sidebar.content = "first"; status = Tui_sidebar.Pending };
          { Tui_sidebar.content = "second"; status = Tui_sidebar.Completed };
        ]
      ()
  in
  check "todo two closed rows no suffix"
    (any_line todo "[ ] first" && any_line todo "[\u{2713}] second"
    && not (any_line todo "remaining"));
  (* sidebar.tsx content box gap 1: exactly one blank row
     between sections, none before the first or after the last *)
  let both =
    Tui_sidebar.create_sidebar ~color_enabled:false ~tokens:10
      ~todos:[ { Tui_sidebar.content = "x"; status = Tui_sidebar.Pending } ]
      ()
  in
  let rows = Tui_sidebar.content_rows ~color:false ~width:42 both in
  check "content gap blank between sections"
    (List.length rows = 5
    && contains (List.nth rows 0) "Context"
    && P.rust_trim (List.nth rows 2) = ""
    && contains (List.nth rows 3) "Todo");
  (* scroll clamp: past the end stops at total - body, a
     negative offset floors at zero *)
  check "scroll clamp both ends"
    (Tui_sidebar.clamp_sidebar_scroll ~body_height:2
       { both with Tui_sidebar.scroll = 100 }
     = 3
    && Tui_sidebar.clamp_sidebar_scroll ~body_height:2
         { both with Tui_sidebar.scroll = -5 }
       = 0);
  (* footer.tsx onboarding gate reads the terminal height:
     21 rows hides the card even in a taller body *)
  let onboarding =
    Tui_sidebar.create_sidebar ~onboarding:true ~color_enabled:false ()
  in
  check "onboarding terminal height gate"
    (Tui_sidebar.onboarding_lines ~terminal_height:21 ~width:42 ~height:30
       onboarding
     = []
    && Tui_sidebar.onboarding_lines ~terminal_height:22 ~width:42 ~height:30
         onboarding
       <> []);
  (* limit.tsx formatDollars: NaN/infinity glyphs, -0 is $0, a
     positive sub-cent amount is <$0.01 *)
  let limit left =
    Tui_sidebar.create_sidebar ~color_enabled:false ~limit_left:left ()
  in
  check "limit dollar wording"
    (any_line (limit Float.nan) "$NaN remaining"
    && any_line (limit Float.infinity) "$inf remaining"
    && any_line (limit (-0.)) "$0 remaining"
    && any_line (limit 0.004) "<$0.01 remaining");
  (* context.tsx: zero tokens still opens the state block with
     its percent row; a NaN cost alone (no tokens) hides the
     section and never prints a spent row *)
  let zero =
    Tui_sidebar.create_sidebar ~color_enabled:false ~tokens:0 ~percent:0
      ~cost:Float.nan ()
  in
  check "context zero tokens nan cost"
    (any_line zero "0 tokens" && any_line zero "0% used"
    && not (any_line zero "spent"));
  let nan_only =
    Tui_sidebar.create_sidebar ~color_enabled:false ~cost:Float.nan ()
  in
  check "context nan cost alone hidden" (not (any_line nan_only "Context"));
  (* footer location truncates at 38 cells inside the 42-wide
     sidebar; every painted row stays 42 cells *)
  let located =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~directory:(String.make 50 'a' ^ "/file.txt")
      ()
  in
  let lines =
    Tui_sidebar.render_sidebar ~color:false ~height:30 located
  in
  check "directory row truncated to sidebar"
    (List.for_all (fun line -> Tui.text_width line = 42) lines
    && contains (String.concat "\n" lines) "\u{2026}")

(* --- diff: parse_patch headers, tree chain, heading, anchors --- *)

let diff_file file patch : F.diff_file =
  { F.file; patch; additions = 0; deletions = 0; status = "modified" }

let () =
  let only patch =
    match F.parse_patch patch with
    | [ file ] -> file
    | files -> failwith (Printf.sprintf "par633: parse %d files" (List.length files))
  in
  let binary =
    only
      "diff --git a/img.png b/img.png\n\
       Binary files a/img.png and b/img.png differ\n"
  in
  check "parse binary header"
    (binary.file = "img.png" && binary.additions = 0
    && binary.deletions = 0 && binary.status = "modified");
  let renamed =
    only
      "diff --git a/old.txt b/new.txt\n\
       similarity index 90%\n\
       rename from old.txt\n\
       rename to new.txt\n"
  in
  check "parse rename target" (renamed.file = "new.txt");
  (* git quotes a header path carrying a tab; the \t escape
     decodes back to the tab in the file name *)
  let quoted =
    only
      "diff --git \"a/weird\\tname.txt\" \"b/weird\\tname.txt\"\n\
       --- \"a/weird\\tname.txt\"\n\
       +++ \"b/weird\\tname.txt\"\n\
       @@ -1 +1 @@\n\
       -x\n\
       +y\n"
  in
  check "parse quoted tab path"
    (quoted.file = "weird\tname.txt" && quoted.additions = 1
    && quoted.deletions = 1);
  (* inside a hunk, ---/+++ lines are content (a removed line
     starting "-- ", an added line starting "++ "), counted by
     the remaining hunk counts, not file headers *)
  let content =
    only
      "diff --git a/f b/f\n\
       --- a/f\n\
       +++ b/f\n\
       @@ -1,2 +1,2 @@\n\
       --- old\n\
       +++ new\n"
  in
  check "parse in-hunk header-shaped content"
    (content.file = "f" && content.additions = 1
    && content.deletions = 1);
  let bare = only "--- a/x.txt\n+++ b/x.txt\n@@ -1 +1 @@\n-a\n+b\n" in
  check "parse bare patch named by +++" (bare.file = "x.txt");
  let added =
    only
      "diff --git a/n b/n\n\
       new file mode 100644\n\
       --- /dev/null\n\
       +++ b/n\n\
       @@ -0,0 +1 @@\n\
       +hi\n"
  in
  check "parse new file status"
    (added.file = "n" && added.status = "added" && added.additions = 1);
  let deleted =
    only
      "diff --git a/d b/d\n\
       deleted file mode 100644\n\
       --- a/d\n\
       +++ /dev/null\n\
       @@ -1 +0,0 @@\n\
       -hi\n"
  in
  check "parse deleted file status"
    (deleted.file = "d" && deleted.status = "deleted"
    && deleted.deletions = 1);
  let mode_only =
    only "diff --git a/f b/f\nold mode 100644\nnew mode 100755\n"
  in
  check "parse mode-only change"
    (mode_only.file = "f" && mode_only.additions = 0
    && mode_only.deletions = 0);
  (* flattenFileTree: a collapsed a/b/c chain row expands on
     the chain head's id alone; expanding a middle node does
     not reveal the children *)
  let tree =
    F.build_file_tree
      [
        diff_file "a/b/c/f.txt" "";
        diff_file "a/b/c/g.txt" "";
        diff_file "top.txt" "";
      ]
  in
  let id_of name =
    (List.find
       (fun (node : F.tree_node) -> node.name = name)
       (Array.to_list tree.nodes))
      .id
  in
  let names rows = List.map (fun (row : F.tree_row) -> row.row_name) rows in
  check "tree chain expanded by head"
    (names (F.flatten_file_tree ~expanded:[ id_of "a" ] tree)
     = [ "a/b/c"; "f.txt"; "g.txt"; "top.txt" ]);
  check "tree chain middle expansion inert"
    (names (F.flatten_file_tree ~expanded:[ id_of "b" ] tree)
     = [ "a/b/c"; "top.txt" ]);
  check "tree chain depths"
    (List.map
       (fun (row : F.tree_row) -> row.row_depth)
       (F.flatten_file_tree tree)
     = [ 0; 1; 1; 0 ]);
  (* fileTreeParentDirectories: ancestors root-first, a root
     file and an unknown index have none *)
  check "tree parent directories"
    (F.file_parent_directories tree 0 = [ id_of "a"; id_of "b"; id_of "c" ]
    && F.file_parent_directories tree 2 = []
    && F.file_parent_directories tree 99 = []);
  (* movePatchFileIndex: a current index outside the list
     restarts at the first file even moving backwards *)
  check "move patch index unknown current"
    (F.move_patch_file_index [ 2; 5; 9 ] (Some 7) (-1) = Some 2
    && F.move_patch_file_index [ 2; 5; 9 ] None 1 = Some 2
    && F.move_patch_file_index [ 2; 5; 9 ] (Some 9) 1 = Some 9
    && F.move_patch_file_index [] (Some 1) 1 = None);
  (* tree row status: the reviewed check replaces a real
     file's letter only; directory and out-of-range rows are
     blank, an unknown status is ? *)
  let row file_index : F.tree_row =
    {
      row_id = 0;
      row_depth = 0;
      row_kind = `File;
      row_name = "f";
      row_file_index = file_index;
    }
  in
  let files = [ { (diff_file "f" "") with status = "renamed" } ] in
  check "tree row status fallbacks"
    (F.tree_row_status files (row (Some 0)) ~reviewed:false = "?"
    && F.tree_row_status files (row (Some 0)) ~reviewed:true = "\u{2713}"
    && F.tree_row_status files (row (Some 4)) ~reviewed:true = ""
    && F.tree_row_status files (row None) ~reviewed:true = "");
  (* heading geometry: a reviewed image counts "✓ Image" at
     the right edge, full inset 2 vs compact flush *)
  let image = { (diff_file "a/b.png" "") with additions = 3; deletions = 2 } in
  check "heading reviewed image full"
    (F.diff_heading_line ~width:42 ~compact:false ~reviewed:true image
     = "   a/b.png" ^ String.make 22 ' ' ^ "\u{2713} Image   ");
  check "heading reviewed image compact"
    (F.diff_heading_line ~width:42 ~compact:true ~reviewed:true image
     = "  a/b.png" ^ String.make 25 ' ' ^ "\u{2713} Image ");
  (* body anchors: a file visible twice anchors twice and its
     hunks renumber across both showings; a whitespace-only
     patch is a diff, not the no-patch fallback *)
  let files =
    [
      diff_file "f" "@@ -1 +1 @@\n-a\n+b";
      diff_file "g" "   ";
    ]
  in
  let lines, file_anchors, hunk_anchors =
    F.diff_body_lines ~files ~visible:[ 0; 0; 1 ] ~reviewed:[]
  in
  check "body duplicate visible anchors"
    (List.length lines = 13
    && file_anchors = [ (0, 0); (0, 5); (1, 10) ]
    && hunk_anchors = [ (0, 0, 1); (0, 1, 6) ]
    && List.nth lines 11 = "   ");
  let lines, _, hunk_anchors =
    F.diff_body_lines ~files ~visible:[ 0 ] ~reviewed:[ "f" ]
  in
  check "body reviewed collapses"
    (List.length lines = 2 && hunk_anchors = []);
  (* jumpRelativeHunk from a live selection: past either end
     is a no-op, never a wrap or a rescan *)
  let anchors = [ (0, 0, 10); (0, 1, 20) ] in
  check "jump hunk past ends"
    (F.jump_hunk ~anchors ~selected:(Some (0, 1, 5)) ~scroll_top:5 1 = None
    && F.jump_hunk ~anchors ~selected:(Some (0, 0, 5)) ~scroll_top:5 (-1)
       = None)

(* --- mini: permission shift, form move, menus, panels --- *)

let () =
  let permission selected can_always : S.permission_state =
    {
      request_id = "r";
      session_id = "s";
      stage = S.Permission;
      selected;
      message = "";
      submitting = false;
      can_always;
    }
  in
  (* permissionShift over the shown options: without Always
     the pair wraps Once<->Reject; a selection outside the
     options indexes from 0 (Math.max(0, indexOf)) *)
  check "permission shift without always"
    ((S.permission_shift (permission S.Once false) (-1)).selected
     = S.Reject_option
    && (S.permission_shift (permission S.Reject_option false) 1).selected
       = S.Once
    && (S.permission_shift (permission S.Always_option false) 1).selected
       = S.Reject_option
    && (S.permission_shift (permission S.Always_option false) (-1)).selected
       = S.Reject_option);
  (* formMove wraps modulo the row total even from a stale
     out-of-range selection *)
  let form : S.form =
    {
      id = "f";
      session_id = "s";
      fields = [ S.form_field ~key:"b" S.F_boolean ];
    }
  in
  let state = S.form_create form in
  check "mini form move stale selection"
    ((S.form_move { state with selected = 5 } form 1).selected = 0
    && (S.form_move { state with selected = 4 } form (-1)).selected = 1
    && (S.form_move { state with selected = -1 } form (-1)).selected = 0);
  (* RunVariantSelectBody: Default is current only for no
     variant; a literal "default" variant row is its own row *)
  let menu = S.variant_menu ~current:(Some "default") [ "default"; "high" ] in
  check "variant menu literal default"
    (List.map (fun (item : S.menu_item) -> (item.display, item.current)) menu
     = [ ("Default", false); ("default", true); ("high", false) ]);
  let menu = S.variant_menu ~current:None [ "high" ] in
  check "variant menu default current"
    ((List.hd menu).current && (List.hd menu).footer = Some "current");
  (* RunQueuedPromptSelectBody: only \n folds to a space in
     the display; the keywords keep the raw text *)
  let queued =
    S.queued_panel_entries
      [
        {
          S.message_id = "q1";
          text = "a\r\nb";
          delivery = S.Steer;
          admitted_at = 0L;
          files = [];
          mentions = [];
        };
      ]
  in
  check "queued entry cr kept"
    (match queued with
     | [ entry ] ->
         entry.item.display = "a\r b"
         && entry.item.footer = Some "steering"
         && entry.item.keywords = "a\r\nb"
     | _ -> false);
  (* settings spinner footer drops the block- prefix and
     dashes; an unknown spinner id cycles from index 0
     (cli-rs settings.rs unwrap_or(0)) *)
  let spinner_footer options =
    S.settings_panel_entries options
    |> List.find (fun (entry : S.panel_entry) ->
           entry.item.display = "Work spinner")
    |> fun entry -> entry.item.footer
  in
  check "settings spinner label"
    (spinner_footer Mini.default_options = Some "soft slide"
    && spinner_footer
         { Mini.default_options with Mini.work_spinner = "seed" }
       = Some "seed");
  let unknown = { Mini.default_options with Mini.work_spinner = "nope" } in
  check "settings spinner unknown cycles from zero"
    ((S.apply_setting unknown "work_spinner" 1).Mini.work_spinner
     = "block-soft-sweep"
    && (S.apply_setting unknown "work_spinner" (-1)).Mini.work_spinner
       = "seed");
  (* panel match trims with Rust str::trim (cli-rs
     footers/panel.rs find): a NEL-only query is empty and
     keeps the entries, a FEFF query is searched *)
  let entries =
    [
      S.panel_entry ~display:"Alpha" ~value:"a" ~action:"a" ();
      S.panel_entry ~display:"Beta" ~value:"b" ~action:"b" ();
    ]
  in
  check "panel match rust trim query"
    (S.match_panel "\u{85}" entries = entries
    && S.match_panel "\u{feff}" entries = []);
  (* RunModelSelectBody footer override: searching (JS trim,
     so FEFF alone is no search) or a compact multi-provider
     panel; compact single-provider keeps the row footer *)
  let model_entry provider =
    S.panel_entry ~category:"Prov" ~display:"Model"
      ~value:(provider ^ "/model") ~footer:"Free" ~action:"model" ()
  in
  let footers entries =
    List.map (fun (entry : S.panel_entry) -> entry.item.footer) entries
  in
  check "model panel footer gates"
    (footers
       (S.model_panel_footer_entries ~query:"\u{feff}" ~compact:false
          [ model_entry "prov" ])
     = [ Some "Free" ]
    && footers
         (S.model_panel_footer_entries ~query:"x" ~compact:false
            [ model_entry "prov" ])
       = [ Some "Prov" ]
    && footers
         (S.model_panel_footer_entries ~query:"" ~compact:true
            [ model_entry "prov" ])
       = [ Some "Free" ]
    && footers
         (S.model_panel_footer_entries ~query:"" ~compact:true
            [ model_entry "prov"; model_entry "other" ])
       = [ Some "Prov"; Some "Prov" ]);
  (* footer prompt layout: padding from 18 rows, the menu
     floor of one row in a tiny terminal, no menu without
     options *)
  check "footer prompt layout floors"
    (S.footer_prompt_layout ~height:18 ~lines:10 ~options:8 ~status_rows:0
     = (1, 6, 8)
    && S.footer_prompt_layout ~height:17 ~lines:1 ~options:5 ~status_rows:1
       = (0, 6, 5)
    && S.footer_prompt_layout ~height:3 ~lines:5 ~options:5 ~status_rows:2
       = (0, 1, 1)
    && S.footer_prompt_layout ~height:24 ~lines:1 ~options:0 ~status_rows:1
       = (1, 6, 0))

(* --- session form: digits, space, commits, paste, labels --- *)

let () =
  let field ?title ?required ?custom ?default ?options ?min_length ?format
      ?minimum ?maximum ?url key type_ =
    P.make_field ?title ?required ?custom ?default ?options ?min_length
      ?format ?minimum ?maximum ?url ~key type_
  in
  let view fields = P.create_view ~title:"Q" ~fields in
  let choice =
    field ~custom:true
      ~options:[ ("x", "X", None); ("y", "Y", None) ]
      "a" "string"
  in
  let two = view [ choice; field "b" "boolean" ] in
  (* form.tsx keymap interceptor: on the custom row a digit
     starts the custom edit instead of digit-picking; off the
     row a digit past the row count is inert, a digit on a
     row picks it and advances *)
  let on_custom = { two with selected = 2 } in
  let typed, outcome = P.step_view on_custom (P.Char_key "7") in
  check "digit on custom row edits"
    (typed.editing && typed.text = "7"
    && P.answer_of typed "a" = Some (Json.String "7") && outcome = None);
  let inert, outcome = P.step_view two (P.Char_key "9") in
  check "digit past rows inert"
    (inert.selected = 0 && not inert.editing && outcome = None);
  let picked, outcome = P.step_view two (P.Char_key "2") in
  check "digit picks row"
    (picked.tab = 1
    && P.answer_of picked "a" = Some (Json.String "y") && outcome = None);
  (* selectOption on the multiselect custom row: space toggles
     a picked custom value off, opens the edit otherwise *)
  let multi =
    field ~custom:true
      ~options:[ ("a", "A", None); ("b", "B", None) ]
      "k" "multiselect"
  in
  let multi_view answers custom =
    {
      (view [ multi; field "z" "boolean" ]) with
      answers;
      custom;
      selected = 2;
    }
  in
  let toggled, _ =
    P.step_view
      (multi_view
         [ ("k", Json.Array [ Json.String "a"; Json.String "mine" ]) ]
         [ ("k", "mine") ])
      P.Space_key
  in
  check "space toggles picked custom off"
    (P.answer_of toggled "k" = Some (Json.Array [ Json.String "a" ])
    && not toggled.editing);
  let editing, _ =
    P.step_view
      (multi_view [ ("k", Json.Array [ Json.String "a" ]) ] [ ("k", "other") ])
      P.Space_key
  in
  check "space opens unpicked custom edit"
    (editing.editing && editing.text = "other");
  (* commitInput empty: a required multiselect commits the
     custom removal without validation (submit validates); an
     optional min-length string clears without the length
     check, which only reads a present value *)
  let required_multi =
    field ~required:true ~custom:true
      ~options:[ ("a", "A", None) ]
      "k" "multiselect"
  in
  let committing =
    {
      (view [ required_multi; field "z" "boolean" ]) with
      answers =
        [ ("k", Json.Array [ Json.String "a"; Json.String "mine" ]) ];
      custom = [ ("k", "mine") ];
      text = "";
    }
  in
  let committed, ok = P.commit_input committing in
  check "empty commit required multiselect"
    (ok
    && P.answer_of committed "k" = Some (Json.Array [ Json.String "a" ])
    && P.custom_input committed required_multi = "");
  let min_string = field ~min_length:5 "t" "string" in
  let committing =
    {
      (view [ min_string; field "z" "boolean" ]) with
      answers = [ ("t", Json.String "long enough") ];
      text = "  ";
    }
  in
  let committed, ok = P.commit_input committing in
  check "empty commit optional min-length clears"
    (ok && P.answer_of committed "t" = None);
  (* pick validates before answering: an option shorter than
     minLength errors in place and leaves no answer *)
  let short =
    field ~min_length:3 ~options:[ ("x", "X", None) ] "a" "string"
  in
  let failed, outcome =
    P.step_view (view [ short; field "b" "boolean" ]) P.Enter_key
  in
  check "pick validation keeps answer unset"
    (failed.tab = 0 && failed.error = "Must be at least 3 characters"
    && P.answer_of failed "a" = None && outcome = None);
  (* rows memo: duplicate extra multiselect values each grow
     a row; the custom input hides every copy of its value *)
  let labels view =
    List.map (fun (_, label, _) -> label) (P.rows_of view multi)
  in
  check "multiselect duplicate extra rows"
    (labels
       (multi_view
          [
            ( "k",
              Json.Array
                [ Json.String "x"; Json.String "x"; Json.String "a" ] );
          ]
          [])
     = [ "A"; "B"; "x"; "x" ]
    && labels
         (multi_view
            [ ("k", Json.Array [ Json.String "x"; Json.String "x" ]) ]
            [ ("k", "x") ])
       = [ "A"; "B" ]);
  (* formSelected fallbacks: boolean false is row 1, an
     unmatched non-string answer never lands on the custom
     row, an unmatched string does *)
  check "selected for value fallbacks"
    (P.selected_for_value (field "b" "boolean")
       (P.rows (field "b" "boolean"))
       (Some (Json.Bool false))
     = 1
    && P.selected_for_value choice (P.rows choice)
         (Some (Json.Number "3"))
       = 0
    && P.selected_for_value choice (P.rows choice)
         (Some (Json.String "zzz"))
       = 2);
  (* paste: CRLF/CR fold and ANSI strips into a textual
     field; a choice field without custom and the review tab
     take nothing *)
  let textual = view [ field "t" "string"; field "b" "boolean" ] in
  let pasted, _ = P.paste_view textual "a\r\nb\rc" in
  check "paste folds newlines" (pasted.text = "a\nb\nc");
  let pasted, _ = P.paste_view textual "\027[31mred\027[0m" in
  check "paste strips ansi" (pasted.text = "red");
  let plain_choice =
    view
      [
        field ~options:[ ("x", "X", None) ] "a" "string";
        field "b" "boolean";
      ]
  in
  let pasted, _ = P.paste_view plain_choice "x" in
  check "paste choice without custom inert"
    (pasted.text = "" && P.answer_of pasted "a" = None);
  let review = { textual with tab = 2 } in
  let pasted, _ = P.paste_view review "late" in
  check "paste review inert" (pasted.text = "" && pasted.tab = 2);
  (* selectTabFromMouse: a failed commit blocks forward
     motion only, backwards still moves *)
  let gated =
    {
      (view [ field "b" "boolean"; field ~required:true "t" "string" ])
      with
      tab = 1;
      text = "";
    }
  in
  check "select tab commit failure direction"
    ((P.select_tab gated 2).tab = 1 && (P.select_tab gated 0).tab = 0);
  (* actionLabel: multiselect custom row states and the
     external open/finished/continue progression *)
  let multi_state selected editing custom =
    {
      (view [ multi; field "z" "boolean" ]) with
      selected;
      editing;
      custom;
    }
  in
  check "action label multiselect custom"
    (P.action_label (multi_state 2 true []) = "done"
    && P.action_label (multi_state 2 false []) = "edit"
    && P.action_label (multi_state 2 false [ ("k", "mine") ]) = "toggle"
    && P.action_label (multi_state 0 false []) = "toggle");
  let external_field =
    field ~url:"https://example.com" "e" "external"
  in
  let external_view = view [ external_field; field "b" "boolean" ] in
  check "action label external progression"
    (P.action_label external_view = "open link"
    && P.action_label { external_view with external_ready = [ "e" ] }
       = "I finished"
    && P.action_label
         { external_view with answers = [ ("e", Json.Bool true) ] }
       = "continue");
  (* placeholder memo: number bounds print as JS numbers *)
  check "placeholder number bounds"
    (P.placeholder (field ~minimum:1e21 "n" "number") = "at least 1e+21"
    && P.placeholder (field ~maximum:(-0.5) "n" "number") = "at most -0.5"
    && P.placeholder (field ~minimum:2.5 ~maximum:10. "n" "integer")
       = "2.5-10"
    && P.placeholder (field ~format:"uri" "t" "string")
       = "https://example.com");
  (* review estimate: the label truncates to 40 chars before
     the char count; a validation error replaces the value *)
  let titled =
    field ~title:(String.make 50 'a') "t" "string"
  in
  let review_view =
    {
      (view [ titled ]) with
      answers = [ ("t", Json.String (String.make 10 'b')) ];
    }
  in
  check "review lines truncated label"
    (P.review_lines ~app_width:22 review_view = 6);
  let invalid =
    {
      (view [ min_string ]) with
      answers = [ ("t", Json.String "xy") ];
    }
  in
  check "display value validation error"
    (P.display_value invalid min_string = "Must be at least 5 characters");
  (* keymap layers: ctrl-c clears a textual buffer, cancels
     on an empty one, and closes an empty custom edit; ctrl-d
     is inert while textual; escape closes the custom edit
     but cancels a textual field *)
  let textual_state text = { textual with text } in
  let cleared, outcome = P.step_view (textual_state "abc") P.Ctrl_c_key in
  check "ctrl-c clears textual"
    (cleared.text = "" && outcome = None);
  let _, outcome = P.step_view (textual_state "") P.Ctrl_c_key in
  check "ctrl-c empty textual cancels" (outcome = Some P.Cancelled);
  let _, outcome = P.step_view (textual_state "abc") P.Ctrl_d_key in
  check "ctrl-d textual inert" (outcome = None);
  let _, outcome = P.step_view (textual_state "abc") P.Escape_key in
  check "escape textual cancels" (outcome = Some P.Cancelled);
  let custom_edit = { two with selected = 2; editing = true; text = "" } in
  let closed, outcome = P.step_view custom_edit P.Ctrl_c_key in
  check "ctrl-c empty custom closes edit"
    (not closed.editing && outcome = None);
  let closed, outcome =
    P.step_view { custom_edit with text = "draft" } P.Escape_key
  in
  check "escape custom closes edit"
    (not closed.editing && outcome = None)

let () = print_endline "par633 ok"

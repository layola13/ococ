(* par637: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   cli-rs tui plugins/sidebar_{context,footer,limit,mcp,todo}.rs,
   routes/session/{sidebar,form,permission}.rs,
   plugins/diffs/{viewer,tree,view,help,keys,sources,
   base_branch,file_menu}.rs, frame/layout.rs, ui/{form,
   permission}.rs, api-types tool.rs, mini variants.rs,
   settings.rs, splash.rs, prompt/{menu,status}.rs and
   footers/{form,permission,menu,panel,scroll,subagent}.rs,
   plus the TS twins feature-plugins/sidebar/*.tsx,
   routes/session/form.tsx and mini/variant.shared.ts where the
   earlier rescans aligned to them).

   No provable gap found this pass: the fold defaults and
   storage read (unfolded: as_bool().unwrap_or(true)), the
   connected-provider gate, diff source/detail/body wording,
   tree build/flatten/move, permission presentation aliases and
   wildcard directory, mini variant resolve/cycle, verbosity
   nearest-preset tie, statusline stages, splash entry stages,
   menu selection margin/reveal, and the session/mini form
   commit/pick/validate orderings all matched. The probes below
   pin behaviour the par601-633 rescans had not locked:
   - sidebar fold toggles at two vs three rows, the stored
     open flag's non-boolean/missing/array readings, stored
     field merge keeping sibling keys, has_connected_provider,
     thousands grouping and title char wrap;
   - diff source table/label fallback/needs-base, menu
     width/label, image-file gate and previewed matrix,
     copy-to parse, hunk starts, tree parents/ordered/move
     clamps, single fallback chain, base short/detail
     round-trip and body-state text;
   - mini variant cycle/normalize/label fallbacks, menu
     reconcile/move/rows/visible, footer menu text widths,
     mention trigger, permission create can-always and cancel
     while submitting, mini form placeholder/single/set-field
     clamps, commit/pick/validate edges;
   - session form textual/rows/custom matrix, labels, scalar
     and array text, focus wrap, duplicate entries, UTF-16
     length, label truncate, review height floor, external
     ready/failure, answered/reply/advance, grapheme drop,
     custom picked, rust trim, commit validation, submit/pick/
     select/paste/step edges. *)

open Ocaml_opencode_lib
module S = Mini_service
module F = Tui_feature
module P = Form_present

let check name cond = if not cond then failwith ("par637: " ^ name)

(* --- sidebar: fold toggle, stored open, connected, grouping --- *)

let () =
  let server name : Tui_sidebar.mcp_server =
    { name; status = Tui_sidebar.Connected }
  in
  let todo content : Tui_sidebar.todo =
    { content; status = Tui_sidebar.Pending }
  in
  (* sidebar_mcp.rs/sidebar_todo.rs section(): the fold command
     is only wired when foldable (more than two rows) *)
  let two_mcp =
    Tui_sidebar.create_sidebar ~mcp_open:true
      ~mcp:[ server "a"; server "b" ] ()
  in
  let three_mcp =
    Tui_sidebar.create_sidebar ~mcp_open:true
      ~mcp:[ server "a"; server "b"; server "c" ] ()
  in
  check "toggle mcp two inert three flips"
    ((Tui_sidebar.toggle_mcp two_mcp).mcp_open
    && not (Tui_sidebar.toggle_mcp three_mcp).mcp_open
    && (Tui_sidebar.toggle_mcp (Tui_sidebar.toggle_mcp three_mcp)).mcp_open);
  let two_todo =
    Tui_sidebar.create_sidebar ~todo_open:false
      ~todos:[ todo "a"; todo "b" ] ()
  in
  let three_todo =
    Tui_sidebar.create_sidebar ~todo_open:false
      ~todos:[ todo "a"; todo "b"; todo "c" ] ()
  in
  check "toggle todo two inert three flips"
    (not (Tui_sidebar.toggle_todo two_todo).todo_open
    && (Tui_sidebar.toggle_todo three_todo).todo_open);
  (* sidebar_mcp.rs unfolded(): storage "view".open as_bool,
     defaulting open for anything that is not a boolean false *)
  let with_file contents f =
    let path = Filename.temp_file "par637" ".json" in
    let channel = open_out_bin path in
    output_string channel contents;
    close_out channel;
    let result = f path in
    Sys.remove path;
    result
  in
  check "stored open readings"
    (with_file "{\"open\":false}" (fun path ->
         not (Tui_sidebar.load_sidebar_open ~path "opencode.sidebar.mcp"))
    && with_file "{\"open\":\"false\"}" (fun path ->
           Tui_sidebar.load_sidebar_open ~path "opencode.sidebar.mcp")
    && with_file "{}" (fun path ->
           Tui_sidebar.load_sidebar_open ~path "opencode.sidebar.mcp")
    && with_file "[1]" (fun path ->
           Tui_sidebar.load_sidebar_open ~path "opencode.sidebar.mcp")
    && Tui_sidebar.load_sidebar_open ~path:"/nonexistent/par637.json"
         "opencode.sidebar.mcp");
  (* storage_merge: sibling keys survive, a non-object stored
     value is replaced by the one-field object *)
  check "stored field merge keeps siblings"
    (with_file "{\"a\":1,\"open\":true}" (fun path ->
         Tui_sidebar.merge_stored_field path "open" (Json.Bool false)
         = Json.Object [ ("a", Json.Number "1"); ("open", Json.Bool false) ])
    && with_file "[1]" (fun path ->
           Tui_sidebar.merge_stored_field path "open" (Json.Bool true)
           = Json.Object [ ("open", Json.Bool true) ]));
  (* local.rs has_connected_provider: any integration
     connection, else a listed non-opencode non-deprecated model *)
  check "has connected provider matrix"
    (Tui_sidebar.has_connected_provider ~connections:[ 0; 2 ] []
    && not
         (Tui_sidebar.has_connected_provider ~connections:[ 0 ]
            [ ("opencode", false) ])
    && not
         (Tui_sidebar.has_connected_provider ~connections:[]
            [ ("other", true) ])
    && Tui_sidebar.has_connected_provider ~connections:[]
         [ ("opencode", false); ("other", false) ]);
  check "group thousands"
    (Tui_sidebar.group_thousands 0 = "0"
    && Tui_sidebar.group_thousands 999 = "999"
    && Tui_sidebar.group_thousands 1000 = "1,000"
    && Tui_sidebar.group_thousands (-1234567) = "-1,234,567");
  (* title_shimmer char wrap: empty stays one blank row, a long
     word breaks mid-word at the cell budget *)
  check "wrap chars title"
    (Tui_sidebar.wrap_chars 5 "" = [ "" ]
    && Tui_sidebar.wrap_chars 2 "abcdef" = [ "ab"; "cd"; "ef" ]
    && Tui_sidebar.wrap_chars 0 "abc" = [])

(* --- diff: sources, menu, image, parse, tree, detail --- *)

let diff_file ?(status = "modified") file : F.diff_file =
  { F.file; patch = ""; additions = 0; deletions = 0; status }

let () =
  (* viewer.rs Mode label/description/key table, sources order *)
  check "diff sources table"
    (F.diff_sources
     = [
         ("branch", "All", "Branch + local changes");
         ("committed", "Committed", "Branch commits only");
         ("working", "Uncommitted", "Local changes only");
         ("turn", "Last turn", "Latest session turn");
       ]
    && F.diff_source_label "working" = "Uncommitted"
    && F.diff_source_label "mystery" = "mystery");
  check "diff needs base matrix"
    (F.diff_needs_base "branch" && F.diff_needs_base "committed"
    && not (F.diff_needs_base "working")
    && not (F.diff_needs_base "turn")
    && not (F.diff_needs_base ""));
  check "diff show file tree gate"
    (F.show_file_tree true 1 && not (F.show_file_tree true 0)
    && not (F.show_file_tree false 3));
  (* file_menu.rs: width 19, the one row's label *)
  check "diff menu width and label"
    (F.diff_menu_width ~terminal_width:80 = 19
    && F.diff_menu_width ~terminal_width:10 = 10
    && F.diff_menu_label ~reviewed:true = "Mark incomplete"
    && F.diff_menu_label ~reviewed:false = "Mark complete");
  (* diff-viewer-image isDiffImageFile + viewer.rs previewed:
     committed and deleted images never preview *)
  check "diff image gate and previewed"
    (F.is_diff_image_file "A.PNG" && F.is_diff_image_file "a.jpeg"
    && F.is_diff_image_file ".png"
    && not (F.is_diff_image_file "a.png\n")
    && not (F.is_diff_image_file "png")
    && F.diff_previewed ~mode:"working" (diff_file "a.png")
    && F.diff_previewed ~mode:"turn" (diff_file "a.png")
    && not (F.diff_previewed ~mode:"committed" (diff_file "a.png"))
    && not
         (F.diff_previewed ~mode:"working"
            (diff_file ~status:"deleted" "a.png"))
    && not (F.diff_previewed ~mode:"working" (diff_file "a.txt")));
  (* copy headers name the copy target like rename does *)
  check "parse copy target"
    (match
       F.parse_patch
         "diff --git a/old.txt b/new.txt\n\
          similarity index 100%\n\
          copy from old.txt\n\
          copy to new.txt\n"
     with
     | [ file ] -> file.file = "new.txt"
     | _ -> false);
  check "hunk starts indexes"
    (F.hunk_starts "--- a/f\n+++ b/f\n@@ -1 +1 @@\n-a\n+b\n@@ -5,2 +5 @@ x\n c\n"
     = [ 2; 5 ]
    && F.hunk_starts "no hunks\n" = []);
  (* tree.rs parents_of / ordered_files / move_file clamps *)
  let files =
    [ diff_file "src/a.ml"; diff_file "src/b.ml"; diff_file "top.ml" ]
  in
  let tree = F.build_file_tree files in
  check "tree parents ordered move"
    (List.length (F.file_parent_directories tree 0) = 1
    && F.file_parent_directories tree 2 = []
    && F.file_parent_directories tree 99 = []
    && F.ordered_patch_file_indexes (F.flatten_file_tree tree)
       = [ 0; 1; 2 ]
    && F.move_patch_file_index [ 0; 1; 2 ] (Some 0) 99 = Some 2
    && F.move_patch_file_index [ 0; 1; 2 ] (Some 2) (-99) = Some 0
    && F.move_patch_file_index [] (Some 0) 1 = None);
  (* viewer.rs visible single fallback: selected, current, first *)
  check "single patch fallback chain"
    (F.single_patch_file_index (Some 3) (Some 2) (Some 1) = Some 3
    && F.single_patch_file_index None (Some 2) (Some 1) = Some 2
    && F.single_patch_file_index None None (Some 1) = Some 1
    && F.single_patch_file_index None None None = None);
  (* base_branch.rs short(): one prefix strip, never both *)
  check "diff base short strips one prefix"
    (F.diff_base_short "refs/heads/main" = "main"
    && F.diff_base_short "refs/remotes/origin/main" = "origin/main"
    && F.diff_base_short "refs/heads/refs/remotes/main" = "refs/remotes/main"
    && F.diff_base_short "refs/heads/" = ""
    && F.diff_base_short "refs/heads" = "refs/heads"
    && F.diff_base_short "main" = "main");
  (* the reported base rides in the error detail and back out *)
  check "diff detail reported round trip"
    (F.diff_detail_error () = "Base or diff unavailable"
    && F.diff_detail_reported (F.diff_detail_error ()) = None
    && F.diff_detail_reported
         (F.diff_detail_error ~reported:("main", "refs/heads/main") ())
       = Some ("main", "refs/heads/main")
    && F.diff_detail_display
         (F.diff_detail_error ~reported:("main", "refs/heads/main") ())
       = "Base or diff unavailable"
    && F.diff_detail_display "vs main" = "vs main");
  (* view.rs body message wording per state *)
  check "diff body state text"
    (F.diff_body_state_text F.Diff_loading = Some "Loading diff\u{2026}"
    && F.diff_body_state_text F.Diff_empty = Some "No changes to show"
    && F.diff_body_state_text F.Diff_files = None
    && F.diff_body_state_text (F.Diff_error "boom") = Some "boom")

(* --- mini: variant, menu, mention, permission, form --- *)

let () =
  (* model_pref.rs cycle_variant: named only, none after last,
     an unknown current cycles to none, duplicates step by
     first position *)
  check "cycle variant edges"
    (S.cycle_variant None [] = None
    && S.cycle_variant None [ "default" ] = None
    && S.cycle_variant (Some "default") [ "high"; "max" ] = Some "high"
    && S.cycle_variant (Some "gone") [ "high" ] = None
    && S.cycle_variant (Some "max") [ "high"; "max" ] = None
    && S.cycle_variant (Some "a") [ "a"; "a"; "b" ] = Some "a");
  check "normalize variant"
    (S.normalize_variant (Some "default") = None
    && S.normalize_variant (Some "") = Some ""
    && S.normalize_variant None = None);
  (* variant.shared.ts formatModelLabel: names fall back to ids *)
  let providers : S.catalog_provider list =
    [
      {
        id = "prov";
        name = "Provider";
        models =
          [
            {
              id = "m1";
              name = "Model One";
              cost_input = None;
              status = "active";
              variants = [];
            };
          ];
      };
    ]
  in
  let ref provider_id model_id = Model_ref.make ~provider_id ~model_id () in
  check "format model label fallbacks"
    (S.format_model_label ~providers (ref "prov" "m1") (Some "high")
     = "Model One \u{b7} Provider \u{b7} high"
    && S.format_model_label ~providers (ref "prov" "gone") None
       = "gone \u{b7} Provider"
    && S.format_model_label ~providers (ref "gone" "m1") (Some "")
       = "m1 \u{b7} gone");
  (* prompt/menu.rs Selection reconcile/step/rows *)
  let menu selected offset : S.menu_state = { selected; offset; limit = 8 } in
  check "menu reconcile reveal"
    ((S.menu_reconcile (menu 19 0) 20).offset = 12
    && (S.menu_reconcile (menu (-3) 5) 20).selected = 0
    && (S.menu_reconcile (menu (-3) 5) 20).offset = 0
    && (S.menu_reconcile (menu 3 0) 0).selected = 0);
  check "menu move margin"
    ((S.menu_move (menu 7 0) 20 1).selected = 8
    && (S.menu_move (menu 7 0) 20 1).offset = 3
    && (S.menu_move (menu 3 3) 20 (-1)).selected = 2
    && (S.menu_move (menu 3 3) 20 (-1)).offset = 0
    && (S.menu_move (menu 19 12) 20 1).selected = 19);
  check "menu rows and visible"
    (S.menu_rows (menu 0 0) 0 = 1
    && S.menu_rows (menu 0 0) 3 = 3
    && S.menu_rows (menu 0 0) 30 = 8
    && S.menu_visible (menu 0 2) [ "a"; "b"; "c"; "d" ] = [ "c"; "d" ]);
  (* prompt/menu.rs fit: mono dots take the whole narrow width *)
  check "footer menu text widths"
    (S.footer_menu_text ~mono:true "abcdef" 0 = ""
    && S.footer_menu_text ~mono:true "abcdef" 1 = "."
    && S.footer_menu_text ~mono:true "abcdef" 2 = ".."
    && S.footer_menu_text ~mono:true "abcdef" 3 = "..."
    && S.footer_menu_text ~mono:true "abcdef" 4 = "a..."
    && S.footer_menu_text ~mono:true "abc" 3 = "abc"
    && S.footer_menu_text ~mono:false "abcdef" 1 = "\u{2026}"
    && S.footer_menu_text ~mono:false "abcdef" 4 = "abc\u{2026}");
  (* prompt/display.ts mentionTriggerIndex *)
  check "mention query trigger"
    (S.mention_query "hi @fi" 6 = Some (3, "fi")
    && S.mention_query "@" 1 = Some (0, "")
    && S.mention_query "a@fi" 4 = None
    && S.mention_query "hi @fi le" 9 = None
    && S.mention_query "hi @file" 5 = Some (3, "f"));
  (* footers/permission.rs choices: Always only with saves;
     cancel() moves stage even while submitting *)
  let request save : Permission.request =
    {
      id = "r";
      session_id = "s";
      action = "edit";
      resources = [];
      save;
      source = None;
      message = None;
      required = false;
      metadata = [];
      metadata_json = None;
      tool_name = None;
      tool_input = None;
      scope = None;
      files = None;
    }
  in
  check "permission create can always"
    (not (S.permission_create (request None)).can_always
    && not (S.permission_create (request (Some []))).can_always
    && (S.permission_create (request (Some [ "*" ]))).can_always
    && (S.permission_create (request None)).selected = S.Once);
  let submitting : S.permission_state =
    {
      request_id = "r";
      session_id = "s";
      stage = S.Always;
      selected = S.Confirm;
      message = "keep";
      submitting = true;
      can_always = true;
    }
  in
  check "permission cancel while submitting"
    (let cancelled = S.permission_cancel submitting in
     cancelled.stage = S.Permission
     && cancelled.selected = S.Reject_option
     && cancelled.message = "keep" && cancelled.submitting);
  check "permission options reject stage empty"
    (S.permission_options_of_state { submitting with stage = S.Reject_stage }
     = []
    && S.permission_label S.View_option = "View")

let mini_form fields : S.form = { id = "f"; session_id = "s"; fields }

let () =
  (* footers/form.rs placeholder: string placeholder as-is
     (empty stays empty), everything else "Enter a number" *)
  check "mini form placeholder"
    (S.form_placeholder
       (Some (S.form_field ~key:"a" ~placeholder:"" S.F_string))
     = ""
    && S.form_placeholder (Some (S.form_field ~key:"a" S.F_string))
       = "Type your answer"
    && S.form_placeholder (Some (S.form_field ~key:"a" S.F_boolean))
       = "Enter a number"
    && S.form_placeholder None = "Enter a number");
  (* footers/form.rs single: lone multiselect/unknown review *)
  check "mini form single matrix"
    (S.form_single (mini_form [ S.form_field ~key:"a" S.F_external ])
    && S.form_single (mini_form [ S.form_field ~key:"a" S.F_number ])
    && not (S.form_single (mini_form [ S.form_field ~key:"a" S.F_multiselect ]))
    && not
         (S.form_single (mini_form [ S.form_field ~key:"a" (S.F_unknown "x") ]))
    && not
         (S.form_single
            (mini_form
               [
                 S.form_field ~key:"a" S.F_boolean;
                 S.form_field ~key:"b" S.F_boolean;
               ])));
  (* footers/form.rs set_field bounds the index into the review *)
  let form =
    mini_form
      [ S.form_field ~key:"a" S.F_string; S.form_field ~key:"b" S.F_boolean ]
  in
  let state = S.form_create form in
  check "mini form set field clamps"
    ((S.form_set_field state form (-5)).field = 0
    && (S.form_set_field state form 99).field = 2
    && (S.form_set_field state form 1).editing = false
    && (S.form_set_field state form 0).editing);
  (* footers/form.rs step with no rows returns, error kept *)
  let empty_form = mini_form [ S.form_field ~key:"a" S.F_number ] in
  let empty_state = { (S.form_create empty_form) with error = "x" } in
  check "mini form move no rows keeps error"
    ((S.form_move empty_state empty_form 1).error = "x");
  (* footers/form.rs commit: boolean/external inert, a
     multiselect commit validates min items, numbers keep the
     raw draft, empty optional clears *)
  let bool_form = mini_form [ S.form_field ~key:"a" S.F_boolean ] in
  check "mini form commit boolean inert"
    (S.form_commit_input (S.form_create bool_form) bool_form "yes"
     = S.form_create bool_form);
  let multi_form =
    mini_form
      [
        S.form_field ~key:"a" ~custom:true ~min_items:2
          ~options:
            [ { S.value = "x"; label = "X"; description = None } ]
          S.F_multiselect;
      ]
  in
  let committed =
    S.form_commit_input (S.form_create multi_form) multi_form "mine"
  in
  check "mini form commit multi validates"
    (committed.error = "Select at least 2"
    && List.assoc_opt "a" committed.answers = None);
  let number_form = mini_form [ S.form_field ~key:"a" S.F_number ] in
  let committed =
    S.form_commit_input (S.form_create number_form) number_form " 1e2 "
  in
  check "mini form commit number draft"
    (List.assoc_opt "a" committed.answers = Some (S.Num 100.)
    && List.assoc_opt "a" committed.custom_text = Some "1e2"
    && not committed.editing);
  let string_form =
    mini_form
      [
        S.form_field ~key:"a" ~default:(S.Str "old") S.F_string;
        S.form_field ~key:"b" S.F_boolean;
      ]
  in
  let committed =
    S.form_commit_input (S.form_create string_form) string_form "  "
  in
  check "mini form commit empty optional clears"
    (List.assoc_opt "a" committed.answers = None
    && List.assoc_opt "a" committed.custom_text = Some "");
  (* footers/form.rs pick: custom row opens the edit, a boolean
     pick advances, a single pick stays *)
  let choice_form =
    mini_form
      [
        S.form_field ~key:"a" ~custom:true
          ~options:[ { S.value = "x"; label = "X"; description = None } ]
          S.F_string;
        S.form_field ~key:"b" S.F_boolean;
      ]
  in
  let picked =
    S.form_pick
      { (S.form_create choice_form) with selected = 1 }
      choice_form
  in
  check "mini form pick custom opens edit"
    (picked.editing && picked.field = 0);
  let bool_two =
    mini_form
      [ S.form_field ~key:"a" S.F_boolean; S.form_field ~key:"b" S.F_boolean ]
  in
  check "mini form pick advances and single stays"
    ((S.form_pick (S.form_create bool_two) bool_two).field = 1
    && (S.form_pick (S.form_create bool_form) bool_form).field = 0);
  (* footers/form.rs invalid: unsupported outranks external ack *)
  let external_form =
    mini_form [ S.form_field ~key:"a" ~url:"https://x" S.F_external ]
  in
  check "mini form validate external wording"
    (S.form_validate external_form (S.form_create external_form)
     = Some "Acknowledge https://x");
  let unsupported_form =
    mini_form
      [
        S.form_field ~key:"a" ~url:"https://x" S.F_external;
        S.form_field ~key:"b" (S.F_unknown "weird");
      ]
  in
  check "mini form validate unsupported first"
    (S.form_validate unsupported_form (S.form_create unsupported_form)
     = Some "Field type weird is not supported in Mini yet.");
  (* ui/form.rs label/rows/selected fallbacks *)
  check "mini form label rows selected"
    (S.form_label (S.form_field ~key:"a" S.F_external) = "a"
    && S.form_label (S.form_field ~key:"a" ~title:"T" S.F_external) = "T"
    && S.form_rows
         (Some
            (S.form_field ~key:"a"
               ~options:[ { S.value = "x"; label = "X"; description = None } ]
               (S.F_unknown "weird")))
       = []
    && S.form_selected
         (Some (S.form_field ~key:"a" S.F_boolean))
         (Some (S.Bool false))
       = 1)

(* --- session form: matrix, labels, focus, commit, step --- *)

let field ?title ?required ?custom ?default ?options ?has_options ?min_length
    ?minimum ?maximum ?url key type_ =
  P.make_field ?title ?required ?custom ?default ?options ?has_options
    ?min_length ?minimum ?maximum ?url ~key type_

let view fields = P.create_view ~title:"Q" ~fields

let () =
  (* ui/form.rs textual/rows/custom: only boolean, multiselect
     and string-with-options carry rows or a custom row *)
  check "session form textual rows custom matrix"
    (P.textual (field "a" "number") && P.textual (field "a" "integer")
    && P.textual (field "a" "string")
    && not
         (P.textual
            (field ~options:[ ("x", "X", None) ] "a" "string"))
    && P.rows (field ~options:[ ("x", "X", None) ] "a" "number") = []
    && List.length (P.rows (field "a" "boolean")) = 2
    && not (P.has_custom (field ~custom:true "a" "boolean"))
    && not (P.has_custom (field ~custom:true "a" "string"))
    && P.has_custom (field ~custom:true "a" "multiselect"));
  check "session form known types"
    (P.known_type "external" && P.known_type "multiselect"
    && not (P.known_type "weird") && not (P.known_type ""));
  (* util/form.ts formLabel *)
  check "session form field label"
    (P.field_label (field ~url:"https://x" "a" "external") = "https://x"
    && P.field_label (field "a" "external") = "a"
    && P.field_label (field ~title:"T" ~url:"https://x" "a" "external")
       = "T");
  (* formDisplayValue scalar fallback prints JS numbers *)
  check "session form scalar text"
    (P.scalar_text (Json.Number "1e2") = "100"
    && P.scalar_text (Json.Number "1.50") = "1.5"
    && P.scalar_text (Json.Bool true) = "true"
    && P.scalar_text Json.Null = "");
  (* textarea initial text for an array answer on a textual
     field reads the joined labels, empty as (none) *)
  let textual = field "a" "string" in
  let with_answer value =
    { (view [ textual; field "b" "boolean" ]) with answers = [ ("a", value) ] }
  in
  check "session form text for array answer"
    (P.text_for (with_answer (Json.Array [])) textual = "(none)"
    && P.text_for
         (with_answer (Json.Array [ Json.String "x"; Json.Number "2" ]))
         textual
       = "x, 2");
  (* form.tsx tabs wrap through the review tab; a single field
     never leaves its tab *)
  let two = view [ field "a" "boolean"; field "b" "boolean" ] in
  check "session form focus wrap"
    ((P.focus_tab two (-1)).tab = 2
    && (P.focus_tab two 3).tab = 0
    && (P.focus_tab (view [ field "a" "boolean" ]) 5).tab = 0
    && not (P.focus_tab { two with editing = true; error = "x" } 1).editing
    && (P.focus_tab { two with error = "x" } 1).error = "");
  (* Object.fromEntries: duplicate key keeps first position,
     takes the last value *)
  check "session form entries duplicate"
    (P.from_entries [ ("b", Json.Number "1"); ("a", Json.Number "2"); ("b", Json.Number "3") ]
     = [ ("b", Json.Number "3"); ("a", Json.Number "2") ]);
  check "session form utf16 and truncate label"
    (P.utf16_length "a\u{1f600}b" = 4
    && P.utf16_length "e\u{301}" = 2
    && P.truncate_label 5 "abcde" = "abcde"
    && P.truncate_label 5 "abcd  x" = "abcd\u{2026}"
    && P.truncate_label 1 "abc" = "\u{2026}");
  check "session form review height floor"
    (P.review_max_height 0 = 3 && P.review_max_height 20 = 6
    && P.review_max_height 100 = 86);
  (* external ready is a set; failure wording verbatim *)
  let external_field = field ~url:"https://x" "a" "external" in
  let external_view = view [ external_field; field "b" "boolean" ] in
  check "session form external ready and failure"
    ((P.external_opened (P.external_opened external_view "a") "a").external_ready
     = [ "a" ]
    && (P.external_failed external_view).error
       = "Could not open the browser. Copy the URL and continue manually.");
  (* answered counts acked external and validating answers *)
  let counted =
    {
      (view
         [
           external_field;
           field ~required:true "b" "string";
           field "c" "boolean";
         ])
      with
      answers = [ ("a", Json.Bool true); ("c", Json.Bool false) ];
    }
  in
  check "session form answered count" (P.answered_count counted = 2);
  (* reply drops when-inactive fields, duplicate keys last wins *)
  let conditional =
    {
      (field "b" "string") with
      P.when_ =
        [ { P.when_key = "a"; when_op = "eq"; when_value = Json.String "x" } ];
    }
  in
  let replying =
    {
      (view [ field "a" "string"; conditional ]) with
      answers = [ ("a", Json.String "y"); ("b", Json.String "kept?") ];
    }
  in
  check "session form reply drops inactive"
    (P.reply_answers replying = [ ("a", Json.String "y") ]);
  (* advance on a single field validates before answering *)
  let single_required =
    view [ field ~required:true ~options:[ ("x", "X", None) ] "a" "string" ]
  in
  let advanced, outcome = P.advance single_required in
  check "session form advance single invalid"
    (outcome = None && advanced.error = "Answer required");
  let single_ok =
    {
      single_required with
      answers = [ ("a", Json.String "x") ];
    }
  in
  check "session form advance single answered"
    (match P.advance single_ok with
     | _, Some (P.Answered [ ("a", Json.String "x") ]) -> true
     | _ -> false);
  check "session form drop last grapheme"
    (P.drop_last "e\u{301}x" = "e\u{301}" && P.drop_last "" = ""
    && P.drop_last "ab" = "a");
  (* custom picked reads the live answer, empty never picks *)
  let multi =
    field ~custom:true ~options:[ ("a", "A", None) ] "k" "multiselect"
  in
  let multi_view answers custom =
    { (view [ multi; field "z" "boolean" ]) with answers; custom }
  in
  check "session form custom picked"
    (P.custom_picked
       (multi_view
          [ ("k", Json.Array [ Json.String "mine" ]) ]
          [ ("k", "mine") ])
       multi
    && not
         (P.custom_picked
            (multi_view [ ("k", Json.Array []) ] [ ("k", "") ])
            multi));
  (* Rust trim: NEL trims, FEFF stays *)
  check "session form rust trim"
    (P.rust_trim "\u{85}x\u{85}" = "x"
    && P.rust_trim "\u{feff}x\u{feff}" = "\u{feff}x\u{feff}")

let () =
  (* commitInput validates the parsed number: integer shape,
     then minimum/maximum, wording with JS number text *)
  let integer = field ~minimum:2. ~maximum:5. "n" "integer" in
  let committing text =
    { (view [ integer; field "z" "boolean" ]) with text; editing = true }
  in
  check "session form commit number validation"
    ((match P.commit_input (committing "2.5") with
      | view, false -> view.error = "Expected an integer"
      | _ -> false)
    && (match P.commit_input (committing "1") with
        | view, false -> view.error = "Must be at least 2"
        | _ -> false)
    && (match P.commit_input (committing "9") with
        | view, false -> view.error = "Must be at most 5"
        | _ -> false)
    && (match P.commit_input (committing "3") with
        | view, true ->
            P.answer_of view "n" = Some (Json.Number "3") && not view.editing
        | _ -> false));
  (* a committed configured option is not a custom answer; an
     unconfigured one stays in the custom input *)
  let choice =
    field ~custom:true ~options:[ ("x", "X", None) ] "a" "string"
  in
  let committing text =
    {
      (view [ choice; field "z" "boolean" ]) with
      text;
      editing = true;
      selected = 1;
    }
  in
  check "session form commit configured clears custom"
    ((match P.commit_input (committing "x") with
      | view, true -> P.custom_input view choice = ""
      | _ -> false)
    && (match P.commit_input (committing "mine") with
        | view, true -> P.custom_input view choice = "mine"
        | _ -> false));
  (* empty commit on a required textual field errors in place *)
  let required_string = field ~required:true "a" "string" in
  check "session form commit empty required"
    (match
       P.commit_input
         { (view [ required_string; field "z" "boolean" ]) with text = " " }
     with
     | view, false -> view.error = "Answer required"
     | _ -> false);
  (* submitInput: a lone textual field is not single (only a
     lone boolean or string-with-options is), so it moves to
     the review tab; a failed forward commit stays *)
  let single_text = view [ field "a" "string" ] in
  check "session form submit lone textual reviews"
    ((P.submit_input { single_text with text = "hi" } 1).tab = 1);
  let two_text = view [ required_string; field "z" "boolean" ] in
  check "session form submit forward failure stays"
    ((P.submit_input { two_text with text = "" } 1).tab = 0
    && (P.submit_input { two_text with text = "hi" } 1).tab = 1);
  (* pick on a single boolean replies at once *)
  check "session form pick single replies"
    (match P.pick (view [ field "a" "boolean" ]) (field "a" "boolean") (Json.Bool true) with
     | _, Some (P.Answered [ ("a", Json.Bool true) ]) -> true
     | _ -> false);
  (* selectOption on the string custom row opens the edit with
     the stored custom text; past the rows it is inert *)
  let choice_view selected =
    {
      (view [ choice; field "z" "boolean" ]) with
      selected;
      custom = [ ("a", "draft") ];
    }
  in
  check "session form select custom and past rows"
    ((match P.select_option_at (choice_view 1) choice with
      | view, None -> view.editing && view.text = "draft"
      | _ -> false)
    && (match P.select_option_at (choice_view 9) choice with
        | view, None -> not view.editing && view.selected = 9
        | _ -> false));
  (* paste into a textual field appends verbatim *)
  let pasted, outcome =
    P.paste_view { two_text with text = "a" } "b\nc"
  in
  check "session form paste textual appends"
    (pasted.text = "ab\nc" && outcome = None)

let () =
  let choice =
    field ~custom:true
      ~options:[ ("x", "X", None); ("y", "Y", None) ]
      "a" "string"
  in
  let two = view [ choice; field "b" "boolean" ] in
  (* review tab: down scrolls, up floors at zero *)
  let review = { two with tab = 2 } in
  let down, _ = P.step_view review P.Down_key in
  let up, _ = P.step_view review P.Up_key in
  check "session form review scroll floor"
    (down.review_scroll = 1 && up.review_scroll = 0);
  (* external c copies the link through the effect seam *)
  let external_field = field ~url:"https://x" "a" "external" in
  let copied, _ =
    P.step_view (view [ external_field; field "b" "boolean" ]) (P.Char_key "c")
  in
  check "session form external copy effect"
    (copied.effect = Some (`Copy_external "https://x"));
  (* on the custom row h/l type instead of tabbing *)
  let on_custom = { two with selected = 2 } in
  let typed_h, _ = P.step_view on_custom (P.Char_key "h") in
  let typed_l, _ = P.step_view on_custom (P.Char_key "l") in
  check "session form h l type on custom"
    (typed_h.editing && typed_h.text = "h" && typed_h.tab = 0
    && typed_l.editing && typed_l.text = "l" && typed_l.tab = 0);
  (* leaving the custom edit upwards; down inside it is inert;
     ctrl+d inside it is inert *)
  let editing selected =
    { two with selected; editing = true; text = "draft" }
  in
  let left, _ = P.step_view (editing 2) P.Up_key in
  let stuck, _ = P.step_view (editing 0) P.Up_key in
  let down, _ = P.step_view (editing 2) P.Down_key in
  let ctrl_d, outcome = P.step_view (editing 2) P.Ctrl_d_key in
  check "session form edit leave and inert keys"
    (not left.editing && left.selected = 1
    && stuck.editing && stuck.selected = 0
    && down.editing && down.selected = 2
    && ctrl_d.editing && outcome = None);
  (* textual space/backspace edit the buffer by grapheme *)
  let textual = view [ field "a" "string"; field "b" "boolean" ] in
  let spaced, _ = P.step_view { textual with text = "a" } P.Space_key in
  let erased, _ =
    P.step_view { textual with text = "e\u{301}" } P.Backspace_key
  in
  check "session form textual space backspace"
    (spaced.text = "a " && erased.text = "");
  (* the interceptor takes one printable character only:
     control and private-use characters do not start the edit,
     a multi-grapheme chunk jumps to the custom row *)
  let control, _ = P.step_view on_custom (P.Char_key "\u{7f}") in
  let private_use, _ = P.step_view on_custom (P.Char_key "\u{e000}") in
  let chunk, _ = P.step_view two (P.Char_key "ab") in
  check "session form interceptor character gate"
    (not control.editing && not private_use.editing
    && chunk.editing && chunk.selected = 2 && chunk.text = "ab");
  (* digit 9 picks the ninth row *)
  let nine_options =
    List.init 9 (fun i ->
        (string_of_int i, "O" ^ string_of_int i, None))
  in
  let nine =
    view
      [
        field ~options:nine_options "a" "string";
        field "b" "boolean";
      ]
  in
  let picked, _ = P.step_view nine (P.Char_key "9") in
  check "session form digit nine picks"
    (picked.tab = 1 && P.answer_of picked "a" = Some (Json.String "8"))

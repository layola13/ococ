(* par593: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/{sidebar,form}.tsx, feature-plugins/sidebar/*,
   feature-plugins/system/diff-viewer{,-file-menu,-image}.tsx +
   diff-viewer-file-tree-utils.ts, component/patch-diff.tsx,
   util/{diff,form,connected-provider}.ts,
   mini/{form,prompt,session,variant,catalog}.shared.ts,
   mini/{footer.form,footer.menu,footer.width,mono,verbosity,
   runtime.queue}.ts(x), core session/diff.ts +
   tool/plugin/question.ts).

   No provable 1:1 gap found in this lane: the areas above were
   rechecked item by item and matched (TS/cli-rs divergences
   settled by earlier lanes -- sidebar cost sanitizing, mono
   ballot-box, form trim/number parsing, empty form placeholder
   in the session form vs mini -- left as they stand).  This
   test pins edge semantics probed in this lane that earlier
   lines did not pin; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par593: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let any_line needle lines = List.exists (fun line -> contains line needle) lines

(* --- sidebar: fold toggles, onboarding gate, context/limit --- *)

let () =
  let mcp name status : Tui_sidebar.mcp_server = { name; status } in
  let two =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~mcp:[ mcp "a" Tui_sidebar.Connected; mcp "b" Tui_sidebar.Failed ]
      ~mcp_open:false ()
  in
  (* header click is a no-op at two rows, for both sections *)
  check "mcp toggle at two" ((Tui_sidebar.toggle_mcp two).mcp_open = false);
  let todo content : Tui_sidebar.todo =
    { content; status = Tui_sidebar.Pending }
  in
  let two_todo =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~todos:[ todo "x"; todo "y" ] ~todo_open:false ()
  in
  check "todo toggle at two"
    ((Tui_sidebar.toggle_todo two_todo).todo_open = false);
  let three =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~mcp:
        [
          mcp "a" Tui_sidebar.Connected;
          mcp "b" Tui_sidebar.Failed;
          mcp "c" Tui_sidebar.Needs_auth;
        ]
      ~mcp_open:false ()
  in
  check "mcp toggle at three" ((Tui_sidebar.toggle_mcp three).mcp_open = true);
  (* closed at two: the MCP summary still shows (its Show reads
     !open alone) while the rows stay listed; the todo summary
     needs many && !open, so it stays off *)
  let mcp_lines = Tui_sidebar.mcp_section ~width:42 two in
  check "mcp closed-at-two summary"
    (any_line "(1 active, 1 error)" mcp_lines);
  check "mcp closed-at-two rows" (List.length mcp_lines = 3);
  let todo_lines = Tui_sidebar.todo_section ~width:42 two_todo in
  check "todo closed-at-two no summary"
    (not (any_line "remaining" todo_lines));
  check "todo closed-at-two rows" (List.length todo_lines = 3);
  (* hasConnectedProvider: a connection, or a non-deprecated
     model beyond the keyless opencode catalog *)
  check "connected none"
    (not
       (Tui_sidebar.has_connected_provider ~connections:[ 0; 0 ]
          [ ("opencode", false); ("anthropic", true) ]));
  check "connected connection"
    (Tui_sidebar.has_connected_provider ~connections:[ 0; 1 ] []);
  check "connected model"
    (Tui_sidebar.has_connected_provider ~connections:[]
       [ ("opencode", false); ("anthropic", false) ]);
  (* context section: cost alone shows it, subagents only ride
     a positive spent row *)
  let bare = Tui_sidebar.create_sidebar ~color_enabled:false () in
  check "context hidden" (Tui_sidebar.context_section ~width:42 bare = []);
  let spent =
    Tui_sidebar.create_sidebar ~color_enabled:false ~cost:1.5
      ~subagent_cost:0.5 ()
  in
  let lines = Tui_sidebar.context_section ~width:42 spent in
  check "context cost only" (List.length lines = 3);
  check "context spent row" (any_line "spent" lines);
  check "context subagents row" (any_line "subagents" lines);
  let tokens_only =
    Tui_sidebar.create_sidebar ~color_enabled:false ~tokens:1200
      ~subagent_cost:0.5 ()
  in
  let lines = Tui_sidebar.context_section ~width:42 tokens_only in
  check "context tokens row" (any_line "1,200 tokens" lines);
  check "context no subagents without spent"
    (not (any_line "subagents" lines));
  (* limit section shows whenever a limit applies *)
  check "limit hidden" (Tui_sidebar.limit_section ~width:42 bare = []);
  let limited =
    Tui_sidebar.create_sidebar ~color_enabled:false ~limit_left:0. ()
  in
  check "limit zero remaining"
    (any_line "$0 remaining" (Tui_sidebar.limit_section ~width:42 limited))

(* --- diff: file tree, patch navigation, hunks, added chunks --- *)

let diff_file file : Tui_feature.diff_file =
  { file; patch = ""; additions = 0; deletions = 0; status = "modified" }

let () =
  let files =
    List.map diff_file
      [ ""; "/"; "a//b.txt"; "a/b.txt"; "z.txt"; "a.txt" ]
  in
  let tree = Tui_feature.build_file_tree files in
  let rows = Tui_feature.flatten_file_tree tree in
  (* empty-segment paths are skipped; directories sort before
     files; duplicate files keep both rows and indexes *)
  check "tree row names"
    (List.map (fun (row : Tui_feature.tree_row) -> row.row_name) rows
     = [ "a"; "b.txt"; "b.txt"; "a.txt"; "z.txt" ]);
  check "tree ordered indexes"
    (Tui_feature.ordered_patch_file_indexes rows = [ 2; 3; 5; 4 ]);
  check "tree parent directories"
    (Tui_feature.file_parent_directories tree 3 = [ 0 ]);
  check "tree parent missing"
    (Tui_feature.file_parent_directories tree 99 = []);
  (* toggle only acts on a selected directory *)
  check "toggle file row"
    (Tui_feature.toggle_directory tree [ 0 ] (Some 1) = [ 0 ]);
  check "toggle out of range"
    (Tui_feature.toggle_directory tree [ 0 ] (Some 99) = [ 0 ]);
  check "toggle none" (Tui_feature.toggle_directory tree [ 0 ] None = [ 0 ]);
  check "toggle directory" (Tui_feature.toggle_directory tree [ 0 ] (Some 0) = []);
  check "toggle directory on"
    (Tui_feature.toggle_directory tree [] (Some 0) = [ 0 ]);
  (* movePatchFileIndex: unknown current lands on the first
     index whatever the offset; known current clamps *)
  let indexes = [ 2; 3; 5; 4 ] in
  check "move no current"
    (Tui_feature.move_patch_file_index indexes None (-1) = Some 2);
  check "move unknown current"
    (Tui_feature.move_patch_file_index indexes (Some 99) 1 = Some 2);
  check "move clamp end"
    (Tui_feature.move_patch_file_index indexes (Some 5) 10 = Some 4);
  check "move clamp start"
    (Tui_feature.move_patch_file_index indexes (Some 2) (-10) = Some 2);
  check "move empty" (Tui_feature.move_patch_file_index [] (Some 1) 1 = None);
  (* singlePatchFileIndex is nullish, so index 0 wins *)
  check "single zero wins"
    (Tui_feature.single_patch_file_index (Some 0) (Some 3) (Some 9) = Some 0);
  check "single falls through"
    (Tui_feature.single_patch_file_index None None (Some 9) = Some 9);
  check "single none"
    (Tui_feature.single_patch_file_index None None None = None);
  check "show tree gate"
    (Tui_feature.show_file_tree true 1
     && not (Tui_feature.show_file_tree true 0)
     && not (Tui_feature.show_file_tree false 3))

let () =
  let patch =
    "diff --git a/f b/f\n@@ -1,2 +1,2 @@ first\n ctx\n-old\n+new\n\
     \\ No newline at end of file\n@@ -5 +5,2 @@\n+one\n+two\n"
  in
  let hunks = Tui_util.split_patch_hunks patch in
  check "hunks count" (List.length hunks = 2);
  (match hunks with
   | [ first; second ] ->
       check "hunk header"
         (first.Tui_util.hunk_header = Some "@@ -1,2 +1,2 @@ first");
       (* context row + max(additions, deletions); the
          no-newline marker takes no row *)
       check "hunk rows" (first.Tui_util.hunk_rows = Some 2);
       check "hunk prefix kept"
         (contains first.Tui_util.hunk_patch "diff --git"
          && contains second.Tui_util.hunk_patch "diff --git");
       check "hunk second rows" (second.Tui_util.hunk_rows = Some 2)
   | _ -> check "hunks shape" false);
  (* a lone hunk carries no header/rows *)
  (match Tui_util.split_patch_hunks "@@ -1 +1 @@\n+x\n" with
   | [ only ] ->
       check "single hunk bare"
         (only.Tui_util.hunk_header = None && only.Tui_util.hunk_rows = None)
   | _ -> check "single hunk shape" false);
  (* splitAddedPatch: chunks re-header, the marker rides only
     the last chunk *)
  let added =
    "--- /dev/null\n+++ b/f\n@@ -0,0 +1,3 @@\n+a\n+b\n+c\n\
     \\ No newline at end of file"
  in
  (match Tui_util.split_added_patch added 2 with
   | Some [ first; second ] ->
       check "added first header"
         (contains first.Tui_util.patch "@@ -0,0 +1,2 @@");
       check "added first no marker"
         (not (contains first.Tui_util.patch "No newline"));
       check "added second header"
         (contains second.Tui_util.patch "@@ -0,0 +3,1 @@");
       check "added second marker"
         (contains second.Tui_util.patch "\\ No newline at end of file");
       check "added rows" (first.Tui_util.rows = 2 && second.Tui_util.rows = 1)
   | _ -> check "added shape" false);
  check "added count mismatch"
    (Tui_util.split_added_patch "@@ -0,0 +1,2 @@\n+a\n" 2 = None);
  check "added context line rejected"
    (Tui_util.split_added_patch "@@ -0,0 +1,2 @@\n+a\n b\n" 2 = None)

(* --- mini: verbosity cycle, mono tool text, statusline --- *)

let options_with knobs =
  let thinking, tools, shell, summary, footer =
    match knobs with
    | [ a; b; c; d; e ] -> (a, b, c, d, e)
    | _ -> assert false
  in
  {
    Mini.default_options with
    Mini.thinking_show = thinking;
    tools_show = tools;
    shell_output_show = shell;
    turn_summary_show = summary;
    footer_show = footer;
  }

let () =
  let module S = Mini_service in
  let quiet = options_with [ false; false; false; false; false ] in
  check "verbosity quiet clamp"
    (S.cycle_verbosity quiet (-1) = S.Quiet
     && S.verbosity_change quiet (-1) = None);
  check "verbosity quiet up"
    (S.cycle_verbosity quiet 1 = S.Default_verbosity);
  let default = options_with [ true; false; false; true; true ] in
  check "verbosity default both ways"
    (S.cycle_verbosity default (-1) = S.Quiet
     && S.cycle_verbosity default 1 = S.Everything);
  (* custom nearest: [show,show,hide,hide,hide] is 2 from
     quiet, 3 from default/everything, so cycling up lands on
     default; a tie keeps the earlier level *)
  let custom = options_with [ true; true; false; false; false ] in
  check "verbosity custom match" (S.match_verbosity custom = S.Custom_verbosity);
  check "verbosity custom nearest quiet"
    (S.cycle_verbosity custom 1 = S.Default_verbosity);
  let custom_high = options_with [ true; true; true; false; false ] in
  check "verbosity custom nearest everything clamps"
    (S.cycle_verbosity custom_high 1 = S.Everything
     && S.verbosity_change custom_high 1 = Some S.Everything);
  (* monoToolText only rewrites the last separator, and only
     for a completed/patch/N-questions head *)
  check "mono patch head"
    (Mini.mono_tool_text "patch \xc2\xb7 a.ts" true = "patch - a.ts");
  check "mono questions head"
    (Mini.mono_tool_text "12 questions \xc2\xb7 done" true
     = "12 questions - done");
  check "mono one question stays"
    (Mini.mono_tool_text "1 question \xc2\xb7 done" true
     = "1 question \xc2\xb7 done");
  check "mono completed last separator"
    (Mini.mono_tool_text "bash completed \xc2\xb7 x \xc2\xb7 y" true
     = "bash completed \xc2\xb7 x - y");
  check "mono plain head stays"
    (Mini.mono_tool_text "patch \xc2\xb7 a \xc2\xb7 b" true
     = "patch \xc2\xb7 a \xc2\xb7 b");
  check "mono off identity"
    (Mini.mono_tool_text "patch \xc2\xb7 a.ts" false = "patch \xc2\xb7 a.ts")

let () =
  let action key label : Mini.statusline_action =
    { action_key = key; action_label = label; action_expanded = None }
  in
  (* stages stop at the first non-fitting one: the agent group
     would fit in the room the truncated model identity cannot,
     but it is never backfilled *)
  let groups =
    Mini.footer_statusline_policy ~width:23 ~mono:false
      ~escape:(action "esc" "stop")
      ~work:[ (Mini.Group_queued, action "q" "queued") ]
      ~model:("abcdefghij", None) ~agent:"a" ()
  in
  check "statusline no backfill"
    (Mini.statusline_text ~mono:false groups
     = "esc stop \xc2\xb7 q queued");
  (* identity truncates only past cells + ellipsis: a 9-cell
     name fits the 8-cell stage whole *)
  let groups =
    Mini.footer_statusline_policy ~width:40 ~mono:false
      ~model:("abcdefghi", Some "") ()
  in
  check "statusline identity boundary, empty variant bare"
    (Mini.statusline_text ~mono:false groups = "abcdefghi");
  let groups =
    Mini.footer_statusline_policy ~width:40 ~mono:false
      ~model:("abcdefghi", Some "high") ()
  in
  check "statusline variant brackets"
    (Mini.statusline_text ~mono:false groups = "abcdefghi [high]");
  (* mono separator is " - ", but the spinner still joins with
     a plain space *)
  let groups =
    Mini.footer_statusline_policy ~width:40 ~mono:true ~spinner:"spin"
      ~status:("working", None) ~escape:(action "esc" "stop") ()
  in
  check "statusline mono separators"
    (Mini.statusline_text ~mono:true groups = "spin working - esc stop")

(* --- mini form + question --- *)

let () =
  let module S = Mini_service in
  let field key type_ = S.form_field ~key type_ in
  let form_of fields : S.form = { id = "f"; session_id = "s"; fields } in
  check "mini form single kinds"
    (S.form_single (form_of [ field "a" S.F_boolean ])
     && S.form_single (form_of [ field "a" S.F_external ])
     && S.form_single (form_of [ field "a" S.F_string ])
     && not (S.form_single (form_of [ field "a" S.F_multiselect ]))
     && not
          (S.form_single
             (form_of [ field "a" S.F_boolean; field "b" S.F_boolean ])));
  (* mini placeholder: the field's own (even empty) wins for
     strings; everything else reads "Enter a number" *)
  check "mini placeholder empty string field"
    (S.form_placeholder
       (Some (S.form_field ~key:"a" ~placeholder:"" S.F_string))
     = "");
  check "mini placeholder boolean"
    (S.form_placeholder (Some (field "a" S.F_boolean)) = "Enter a number");
  check "mini placeholder none" (S.form_placeholder None = "Enter a number");
  (* formSelected: boolean false is row 1, an unmatched custom
     string lands on the custom row, arrays and type-mismatched
     values land on row 0 *)
  check "mini selected boolean false"
    (S.form_selected (Some (field "a" S.F_boolean)) (Some (S.Bool false)) = 1);
  let choice =
    S.form_field ~key:"a" ~custom:true
      ~options:
        [
          { S.value = "x"; label = "X"; description = None };
          { S.value = "y"; label = "Y"; description = None };
        ]
      S.F_string
  in
  check "mini selected custom row"
    (S.form_selected (Some choice) (Some (S.Str "other")) = 2);
  check "mini selected array row zero"
    (S.form_selected (Some choice) (Some (S.Str_list [ "y" ])) = 0);
  check "mini selected number row zero"
    (S.form_selected (Some choice) (Some (S.Num 1.)) = 0);
  (* question toModelContent: an empty-string answer is quoted
     empty, a missing/empty answer list is Unanswered, extra
     answers are ignored *)
  let prompt question : Tool_task.Question.prompt =
    { question; header = "H"; options = []; multiple = None }
  in
  check "question content empty string answer"
    (Tool_task.Question.to_model_content [ prompt "Q1"; prompt "Q2" ]
       [ [ "" ]; [] ]
     = "User has answered your questions: \"Q1\"=\"\", \
        \"Q2\"=\"Unanswered\". You can now continue with the user's \
        answers in mind.");
  check "question content extra answers ignored"
    (contains
       (Tool_task.Question.to_model_content [ prompt "Q1" ]
          [ [ "a"; "b" ]; [ "extra" ] ])
       "\"Q1\"=\"a, b\"")

(* --- session form: when cascade, extra rows, answer drop --- *)

let () =
  let field = Form_present.make_field in
  let when_ key op value : Form_present.when_condition =
    { when_key = key; when_op = op; when_value = value }
  in
  let fields =
    [
      field ~key:"a" ~default:(Json.String "x") "string";
      field ~key:"b" ~when_:[ when_ "a" "eq" (Json.String "x") ] "string";
      (* b is active but unanswered: the condition is false
         for both ops, so c hides *)
      field ~key:"c" ~when_:[ when_ "b" "neq" (Json.String "y") ] "string";
      field ~key:"d" ~url:"https://example.com" "external";
      (* external answers never enter the when map *)
      field ~key:"e" ~when_:[ when_ "d" "eq" (Json.Bool true) ] "string";
      field ~key:"f" ~when_:[ when_ "a" "neq" (Json.String "z") ] "string";
      (* a scalar answer never equals an array when-value *)
      field ~key:"g"
        ~when_:[ when_ "a" "eq" (Json.Array [ Json.String "x" ]) ]
        "string";
    ]
  in
  let view = Form_present.create_view ~title:"T" ~fields in
  check "form when cascade"
    (List.map
       (fun (f : Form_present.field) -> f.key)
       (Form_present.active_fields view)
     = [ "a"; "b"; "d"; "f" ]);
  (* multiselect extra rows: unknown answer values grow rows,
     duplicates included, until the custom input holds that
     value -- then every copy is represented by the custom row *)
  let multi =
    field ~key:"m" ~custom:true
      ~options:[ ("a", "A", None); ("b", "B", None) ]
      "multiselect"
  in
  let view = Form_present.create_view ~title:"T" ~fields:[ multi ] in
  let view =
    {
      view with
      Form_present.answers =
        [
          ( "m",
            Json.Array
              [
                Json.String "a";
                Json.String "u1";
                Json.String "u1";
                Json.String "";
              ] );
        ];
    }
  in
  let labels view =
    List.map (fun (_, label, _) -> label) (Form_present.rows_of view multi)
  in
  check "form extra rows duplicates" (labels view = [ "A"; "B"; "u1"; "u1"; "" ]);
  let view = Form_present.set_custom view "m" "u1" in
  check "form extra rows custom absorbs" (labels view = [ "A"; "B"; "" ]);
  (* an empty multiselect answer drops to undefined when any
     visible twin is an optional multiselect, even beside a
     required twin; a lone required field keeps [] *)
  let required = field ~key:"k" ~required:true "multiselect" in
  let optional = field ~key:"k" "multiselect" in
  let view =
    Form_present.create_view ~title:"T" ~fields:[ required; optional ]
  in
  let view = Form_present.set_answer view "k" (Json.Array []) in
  check "form empty multi twin drops"
    (Form_present.answer_of view "k" = None);
  let view = Form_present.create_view ~title:"T" ~fields:[ required ] in
  let view = Form_present.set_answer view "k" (Json.Array []) in
  check "form empty multi required keeps"
    (Form_present.answer_of view "k" = Some (Json.Array []));
  (* session placeholder: empty own placeholder stays empty,
     number bounds render JS-style *)
  check "form placeholder empty own"
    (Form_present.placeholder
       (field ~key:"a" ~placeholder:"" ~format:"email" "string")
     = "");
  check "form placeholder bounds"
    (Form_present.placeholder
       (field ~key:"a" ~minimum:1.5 ~maximum:2. "number")
     = "1.5-2");
  check "form placeholder at least"
    (Form_present.placeholder (field ~key:"a" ~minimum:3. "integer")
     = "at least 3");
  check "form placeholder boolean"
    (Form_present.placeholder (field ~key:"a" "boolean") = "Type your answer");
  (* action label on the custom row: edit while empty, toggle
     once it holds a value, done while editing *)
  let view = Form_present.create_view ~title:"T" ~fields:[ multi ] in
  let view = { view with Form_present.selected = 2 } in
  check "form action edit" (Form_present.action_label view = "edit");
  let view = Form_present.set_custom view "m" "u1" in
  check "form action toggle" (Form_present.action_label view = "toggle");
  let view = { view with Form_present.editing = true } in
  check "form action done" (Form_present.action_label view = "done")

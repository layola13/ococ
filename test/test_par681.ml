(* par681: sidebar/diff/mini/form/question rescan vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   feature-plugins/sidebar/{context,footer,limit,mcp,todo}.tsx,
   util/{todo,session,connected-provider,usage-limits,diff,
   form}.ts, feature-plugins/system/diff-viewer{,-image,
   -file-menu}.tsx + diff-viewer-file-tree-utils.ts,
   routes/session/{sidebar.tsx,tools/question.rs},
   mini/{form.shared,permission.shared,prompt.shared,
   session.shared,verbosity,mono,splash,catalog.shared,
   variant.shared}.ts, core tool/plugin/question.ts +
   session/diff.ts, cli-rs ui/form.rs, tui plugins/
   {sidebar_context.rs,diffs/{keys,help,sources,
   base_branch}.rs}, mini footers/mod.rs form settle).

   No provable new 1:1 gap found in this pass: the divergences
   met are the already-settled TS/cli-rs choices (form pattern
   and email/date-time semantics, mini commit trim/number
   parse, limitScope empty-vendor ListFormat falsiness,
   exit-command trim set, grouped/money Rust casts). These
   probes pin edges no earlier par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par681: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

module S = Mini_service
module F = Tui_feature

let () =
  (* --- sidebar footer onboarding gate (connected-provider.ts):
     a connection count alone opens it; otherwise only a
     non-deprecated model beyond the keyless opencode catalog
     counts, so deprecated-only and opencode-only stay shut --- *)
  check "connected by connection"
    (Tui_sidebar.has_connected_provider ~connections:[ 0; 2 ] []);
  check "connected deprecated only"
    (not
       (Tui_sidebar.has_connected_provider ~connections:[ 0 ]
          [ ("anthropic", true) ]));
  check "connected opencode only"
    (not
       (Tui_sidebar.has_connected_provider ~connections:[]
          [ ("opencode", false) ]));
  check "connected other provider"
    (Tui_sidebar.has_connected_provider ~connections:[]
       [ ("opencode", false); ("anthropic", false) ])

let () =
  (* --- sidebar context (context.tsx / sidebar_context.rs):
     cost alone shows the section with spent and the root-only
     subagent row; usage alone shows tokens/percent and the
     cold-start cache line instead of a percent --- *)
  let cost_only =
    Tui_sidebar.context_section ~color:false ~width:42
      (Tui_sidebar.create_sidebar ~color_enabled:false ~cost:2.
         ~subagent_cost:0.5 ())
    |> String.concat "\n"
  in
  check "context cost only"
    (contains cost_only "Context" && contains cost_only "$2.00 spent"
    && contains cost_only "$0.50 subagents"
    && not (contains cost_only "tokens"));
  let usage_only =
    Tui_sidebar.context_section ~color:false ~width:42
      (Tui_sidebar.create_sidebar ~color_enabled:false ~tokens:12345
         ~percent:42 ~cached_percent:"0" ~cold_start:true ())
    |> String.concat "\n"
  in
  check "context usage cold start"
    (contains usage_only "12,345 tokens"
    && contains usage_only "42% used"
    && contains usage_only "cold start"
    && not (contains usage_only "spent"));
  check "context empty hidden"
    (Tui_sidebar.context_section ~color:false ~width:42
       (Tui_sidebar.create_sidebar ~color_enabled:false ())
     = [])

let () =
  (* --- diff splitAddedPatch (util/diff.ts): the prefix before
     the header rides every chunk, the header's trailing
     context is dropped, and the no-newline marker (kept
     verbatim, suffix included) lands only on the last chunk;
     a marker in the middle is a non-added line and rejects --- *)
  let patch =
    "diff --git a/f b/f\n@@ -0,0 +1,3 @@ func\n+a\n+b\n+c\n\
     \\ No newline at end of file (really)"
  in
  (match Tui_util.split_added_patch patch 2 with
   | Some [ first; second ] ->
       check "split added first chunk"
         (first.Tui_util.patch
          = "diff --git a/f b/f\n@@ -0,0 +1,2 @@\n+a\n+b"
         && first.rows = 2 && first.lines = [ "+a"; "+b" ]);
       check "split added marker last only"
         (second.Tui_util.patch
          = "diff --git a/f b/f\n@@ -0,0 +3,1 @@\n+c\n\
             \\ No newline at end of file (really)"
         && second.rows = 1)
   | _ -> check "split added chunks" false);
  check "split added middle marker rejects"
    (Tui_util.split_added_patch
       "@@ -0,0 +1,3 @@\n+a\n\\ No newline at end of file\n+b" 2
     = None);
  check "split added size past count"
    (match Tui_util.split_added_patch "@@ -0,0 +1,1 @@\n+x" 99 with
     | Some [ chunk ] -> chunk.rows = 1
     | _ -> false)

let () =
  (* --- diff help (diffs/help.rs groups/height): Review and
     Scroll are fixed, View grows with the tree/fullscreen
     rows, and the height is sum(rows + 2) - 1 capped at
     terminal - 6 with a floor of one --- *)
  let view_rows ~tree ~fullscreen =
    F.diff_help_groups ~single:false ~tree ~fullscreen
    |> List.map (fun (title, rows) -> (title, List.length rows))
  in
  check "help groups bare"
    (view_rows ~tree:false ~fullscreen:false
     = [ ("Review", 5); ("Scroll", 4); ("View", 4) ]);
  check "help groups full"
    (view_rows ~tree:true ~fullscreen:true
     = [ ("Review", 5); ("Scroll", 4); ("View", 6) ]);
  let groups = F.diff_help_groups ~single:true ~tree:true ~fullscreen:true in
  check "help height content" (F.diff_help_height ~terminal_height:40 groups = 20);
  check "help height capped" (F.diff_help_height ~terminal_height:10 groups = 4);
  check "help height floor" (F.diff_help_height ~terminal_height:0 groups = 1);
  check "help height no groups"
    (F.diff_help_height ~terminal_height:40 [] = 1)

let () =
  (* --- diff file navigation (diff-viewer-file-tree-utils.ts):
     movePatchFileIndex finds the first duplicate, clamps at
     both ends, and an unknown current enters at the first;
     singlePatchFileIndex keeps a selected 0 --- *)
  check "move duplicate first"
    (F.move_patch_file_index [ 2; 2; 5 ] (Some 2) 1 = Some 2);
  check "move clamp end"
    (F.move_patch_file_index [ 2; 2; 5 ] (Some 5) 10 = Some 5);
  check "move clamp start"
    (F.move_patch_file_index [ 2; 2; 5 ] (Some 2) (-10) = Some 2);
  check "move unknown enters first"
    (F.move_patch_file_index [ 2; 2; 5 ] (Some 9) (-1) = Some 2);
  check "move empty" (F.move_patch_file_index [] (Some 1) 1 = None);
  check "single selected zero"
    (F.single_patch_file_index (Some 0) (Some 3) (Some 4) = Some 0);
  check "single falls through"
    (F.single_patch_file_index None None (Some 4) = Some 4)

let () =
  (* --- mini mono tool text (mono.ts monoToolText): only the
     last separator is rewritten, and only when the whole head
     is a completed/patch/questions label --- *)
  check "mono tool questions"
    (Mini.mono_tool_text "3 questions \xc2\xb7 a, b" true
     = "3 questions - a, b");
  check "mono tool zero questions"
    (Mini.mono_tool_text "0 questions \xc2\xb7 none" true
     = "0 questions - none");
  check "mono tool last separator only"
    (Mini.mono_tool_text "patch \xc2\xb7 a \xc2\xb7 b" true
     = "patch \xc2\xb7 a \xc2\xb7 b");
  check "mono tool plain head kept"
    (Mini.mono_tool_text "read \xc2\xb7 file" true
     = "read \xc2\xb7 file");
  check "mono tool off"
    (Mini.mono_tool_text "patch \xc2\xb7 a" false
     = "patch \xc2\xb7 a")

let () =
  (* --- mini form edges (form.shared.ts + util/form.ts): an
     empty placeholder/title is kept (nullish, not falsy), a
     lone multiselect is not single, confirm needs the field
     index past the end, and required only rejects the empty
     string/list, never false or zero --- *)
  let field type_ = S.form_field ~key:"a" type_ in
  check "form placeholder empty kept"
    (S.form_placeholder
       (Some (S.form_field ~key:"a" ~placeholder:"" S.F_string))
     = "");
  check "form placeholder number"
    (S.form_placeholder (Some (field S.F_number)) = "Enter a number");
  check "form label empty title kept"
    (S.form_label (S.form_field ~key:"a" ~title:"" S.F_string) = "");
  check "form label external url"
    (S.form_label
       (S.form_field ~key:"a" ~url:"https://example.com" S.F_external)
     = "https://example.com");
  let form fields = { S.id = "f"; session_id = "s"; fields } in
  check "form single multiselect no"
    (not (S.form_single (form [ field S.F_multiselect ])));
  check "form single string yes" (S.form_single (form [ field S.F_string ]));
  let state = S.form_create (form [ field S.F_string ]) in
  check "form confirm at end"
    (not (S.form_confirm (form [ field S.F_string ]) state)
    && S.form_confirm (form [ field S.F_string ])
         { state with field = 1 }
    && not
         (S.form_confirm (form [ field S.F_string ])
            { state with field = -1 }));
  check "form required false passes"
    (S.form_validate_value
       (S.form_field ~key:"a" ~required:true S.F_boolean)
       (Some (S.Bool false))
     = None);
  check "form required zero passes"
    (S.form_validate_value
       (S.form_field ~key:"a" ~required:true S.F_number)
       (Some (S.Num 0.))
     = None);
  check "form required empty string wrong type"
    (S.form_validate_value
       (S.form_field ~key:"a" ~required:true S.F_boolean)
       (Some (S.Str ""))
     = Some "Answer required");
  check "form nan minimum never binds"
    (S.form_validate_value
       (S.form_field ~key:"a" ~minimum:Float.nan S.F_number)
       (Some (S.Num (-100.)))
     = None);
  check "form empty options reject"
    (S.form_validate_value
       (S.form_field ~key:"a" ~options:[] S.F_string)
       (Some (S.Str "x"))
     = Some "Select an available option")

let () =
  (* --- question tool (core tool/plugin/question.ts): toField
     is multiselect only on multiple === true and keeps
     duplicate option labels; toModelContent joins answers,
     reads a missing/empty answer as Unanswered, ignores
     extra answers, and quotes the question verbatim --- *)
  let prompt multiple =
    {
      Tool_task.Question.question = "Pick \"one\"?";
      header = "Pick";
      options =
        [
          { Tool_task.Question.label = "a"; description = "first" };
          { Tool_task.Question.label = "a"; description = "second" };
        ];
      multiple;
    }
  in
  let single = Tool_task.Question.to_field (prompt (Some false)) 2 in
  check "question field single"
    (single.key = "q2" && single.type_ = "string" && single.custom
    && single.title = "Pick"
    && single.options = [ ("a", "a", "first"); ("a", "a", "second") ]);
  check "question field multiple"
    ((Tool_task.Question.to_field (prompt (Some true)) 0).type_
     = "multiselect");
  check "question model content"
    (Tool_task.Question.to_model_content
       [ prompt None; prompt None ]
       [ [ "a"; "b" ]; [] ]
     = "User has answered your questions: \"Pick \"one\"?\"=\"a, b\", \
        \"Pick \"one\"?\"=\"Unanswered\". You can now continue with \
        the user's answers in mind.");
  check "question model content extra answers ignored"
    (Tool_task.Question.to_model_content [ prompt None ]
       [ [ "a" ]; [ "extra" ] ]
     = "User has answered your questions: \"Pick \"one\"?\"=\"a\". \
        You can now continue with the user's answers in mind.")

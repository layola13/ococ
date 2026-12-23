(* par685: sidebar/diff/mini/form/question rescan vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   core/src/form.ts validateAnswer/validateFields/validateField,
   core/src/tool/plugin/question.ts, feature-plugins/sidebar/
   {context,footer,limit,mcp,todo}.tsx, util/{todo,session,
   usage-limits,diff,form}.ts, feature-plugins/system/
   diff-viewer{,-image,-file-menu}.tsx +
   diff-viewer-file-tree-utils.ts, mini/{form.shared,
   prompt.shared,session.shared,verbosity,mono,catalog.shared,
   variant.shared,turn-summary}.ts, core session/diff.ts).

   Gaps fixed, all in the core form reply validation
   (Session_deep.validate_answer, core/src/form.ts):
   - date-time was a 19-char date-prefix check: it refused the
     spec Date Time String Format shapes "2026-01-01",
     "2026-01" and "2026-01-01T12:00" that new Date() parses,
     yet took "2026-01-01T99:99:99" and any garbage suffix.
     It now parses the format (optional time/seconds/fraction/
     zone, hour 24 only as 24:00) plus the space separator.
   - a number answer spelled 1e999 (Infinity after JSON.parse)
     passed: validateField rejects !Number.isFinite before the
     integer check, so it is "Expected number" either way.
   - a when condition compared raw number text, so value 1.0
     never hit an answer spelled 1 (=== on parsed values).
   - unknown answer keys were reported in document order;
     Object.keys puts array-index keys first, so an unknown
     "2" beats an unknown "a" written ahead of it.

   The rest pins edges no earlier par test names directly:
   diff file-tree collapsed-chain expansion keyed on the chain
   head, duplicate/empty-segment files, question execute
   permission/cancel arms, mini verbosity custom cycling. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par685: " ^ name)

let field extra =
  Json.Object
    ([ ("key", Json.String "k"); ("type", Json.String "string") ] @ extra)

let answer fields value =
  Session_deep.validate_answer fields [ ("k", Json.String value) ]

let () =
  (* --- core form date-time (form.ts isDateTime) --- *)
  let fields = [ field [ ("format", Json.String "date-time") ] ] in
  let bad = Some "Expected date-time for form field: k" in
  let ok value = check ("date-time ok " ^ value) (answer fields value = None) in
  let no value = check ("date-time bad " ^ value) (answer fields value = bad) in
  ok "2026";
  ok "2026-01";
  ok "2026-01-01";
  ok "2026-01-01T12:00";
  ok "2026-01-01T12:00Z";
  ok "2026-01-01T12:00:30.25+02:00";
  ok "2026-01-01T24:00";
  ok "2026-01-01T24:00:00.000Z";
  ok "2026-01-01 12:00:30";
  ok "+002026-01-01T12:00";
  ok "2024-02-29T12:00";
  no "2026-13-01";
  no "2026-01-32";
  no "2026-02-29T12:00";
  no "2026-01-01T99:99:99";
  no "2026-01-01T12:60";
  no "2026-01-01T12:00:60";
  no "2026-01-01T24:01";
  no "2026-01-01T12:00.5";
  no "2026-01-01T12:00:00xyz";
  no "2026-01-01Tgarbage!!";
  no "2026-01-01T";
  no "2026-01-01Z";
  no "2026-01T12:00";
  no "2026-01-01T12:00+24:00";
  no "2026-01-01T12:00+02:60";
  no "12:00";
  no ""

let () =
  (* --- core form number finiteness (form.ts validateField) --- *)
  let fields type_ =
    [
      Json.Object
        [ ("key", Json.String "k"); ("type", Json.String type_) ];
    ]
  in
  let reply type_ raw =
    Session_deep.validate_answer (fields type_) [ ("k", Json.Number raw) ]
  in
  check "number infinity"
    (reply "number" "1e999" = Some "Expected number for form field: k");
  check "integer infinity is expected number"
    (reply "integer" "-1e999" = Some "Expected number for form field: k");
  check "number finite" (reply "number" "1e308" = None);
  check "integer finite" (reply "integer" "42.0" = None)

let () =
  (* --- core form when numeric spelling (form.ts matches) --- *)
  let fields op wanted =
    [
      Json.Object
        [ ("key", Json.String "n"); ("type", Json.String "number") ];
      Json.Object
        [
          ("key", Json.String "s");
          ("type", Json.String "string");
          ("required", Json.Bool true);
          ( "when",
            Json.Array
              [
                Json.Object
                  [
                    ("key", Json.String "n");
                    ("op", Json.String op);
                    ("value", Json.Number wanted);
                  ];
              ] );
        ];
    ]
  in
  check "when eq 1.0 hits 1"
    (Session_deep.validate_answer (fields "eq" "1.0")
       [ ("n", Json.Number "1"); ("s", Json.String "x") ]
     = None);
  check "when neq 1e2 misses 100"
    (Session_deep.validate_answer (fields "neq" "1e2")
       [ ("n", Json.Number "100"); ("s", Json.String "x") ]
     = Some "Form field is not active: s");
  check "when inactive required unanswered passes"
    (Session_deep.validate_answer (fields "eq" "2")
       [ ("n", Json.Number "1") ]
     = None)

let () =
  (* --- core form unknown key order (Object.keys) --- *)
  check "unknown array-index key first"
    (Session_deep.validate_answer [ field [] ]
       [ ("a", Json.String "x"); ("2", Json.String "y") ]
     = Some "Unknown form field: 2");
  check "unknown string keys keep order"
    (Session_deep.validate_answer [ field [] ]
       [ ("b", Json.String "x"); ("a", Json.String "y") ]
     = Some "Unknown form field: b")

let () =
  (* --- diff file tree (diff-viewer-file-tree-utils.ts):
     a collapsed a/b chain expands on the head id only, the
     intermediate id does not open it; duplicate files keep
     both rows (name tie by id) and a segment-less file is
     skipped without renumbering the rest --- *)
  let file name =
    {
      Tui_feature.file = name;
      patch = "";
      additions = 0;
      deletions = 0;
      status = "modified";
    }
  in
  let tree =
    Tui_feature.build_file_tree
      [ file "a/b/c.txt"; file "a/b/d.txt"; file "/"; file "a//b/c.txt" ]
  in
  let rows expanded =
    Tui_feature.flatten_file_tree ?expanded tree
    |> List.map (fun row ->
           (row.Tui_feature.row_name, row.Tui_feature.row_file_index))
  in
  check "tree chain rows"
    (rows None
     = [
         ("a/b", None);
         ("c.txt", Some 0);
         ("c.txt", Some 3);
         ("d.txt", Some 1);
       ]);
  check "tree expanded head opens" (rows (Some [ 0 ]) = rows None);
  check "tree expanded intermediate shut"
    (rows (Some [ 1 ]) = [ ("a/b", None) ]);
  check "tree parent directories"
    (List.sort compare (Tui_feature.file_parent_directories tree 3)
     = [ 0; 1 ]);
  check "tree ordered indexes"
    (Tui_feature.patch_file_indexes
       [ file "a/b/c.txt"; file "a/b/d.txt"; file "/"; file "a//b/c.txt" ]
     = [ 0; 3; 1 ])

let () =
  (* --- question execute (core tool/plugin/question.ts):
     permission denial never asks, a dismissal with a message
     is model-facing feedback, without one it raises --- *)
  let input =
    {
      Tool_task.Question.questions =
        [
          {
            Tool_task.Question.question = "Pick?";
            header = "Pick";
            options = [];
            multiple = None;
          };
        ];
    }
  in
  let asked = ref false in
  let run ~authorize state =
    Tool_task.Question.execute ~authorize
      ~ask:(fun _ ->
        asked := true;
        state)
      ~session_id:"ses" ~call_id:"call" input
  in
  check "question permission denied"
    (run ~authorize:(fun _ -> false)
       (Tool_task.Question.Answered [])
     = Error "Permission denied: question"
    && not !asked);
  check "question cancelled with message"
    (run ~authorize:(fun _ -> true)
       (Tool_task.Question.Cancelled (Some "not now"))
     = Error "not now");
  check "question cancelled raises"
    (try
       ignore
         (run ~authorize:(fun _ -> true)
            (Tool_task.Question.Cancelled None));
       false
     with Tool_task.Question.Cancelled -> true)

let () =
  (* --- mini verbosity (verbosity.ts cycleMiniVerbosity):
     a custom set cycles from its nearest preset, clamped at
     both ends, and verbosityChange is None only when the
     cycle lands back on the matched preset --- *)
  let module S = Mini_service in
  let custom =
    {
      Mini.default_options with
      Mini.thinking_show = true;
      tools_show = false;
      shell_output_show = false;
      turn_summary_show = false;
      footer_show = false;
    }
  in
  check "verbosity custom match" (S.match_verbosity custom = S.Custom_verbosity);
  check "verbosity custom cycle up"
    (S.cycle_verbosity custom 1 = S.Default_verbosity);
  check "verbosity custom cycle down clamps to quiet"
    (S.cycle_verbosity custom (-1) = S.Quiet);
  check "verbosity custom change down is a change"
    (S.verbosity_change custom (-1) = Some S.Quiet);
  let quiet = S.apply_verbosity custom S.Quiet in
  check "verbosity quiet cycle down stays"
    (S.cycle_verbosity quiet (-1) = S.Quiet
    && S.verbosity_change quiet (-1) = None);
  let everything = S.apply_verbosity custom S.Everything in
  check "verbosity everything cycle up stays"
    (S.cycle_verbosity everything 1 = S.Everything
    && S.verbosity_change everything 1 = None)

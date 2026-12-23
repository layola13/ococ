(* par597: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   routes/session/{sidebar,form}.tsx, feature-plugins/sidebar/*,
   feature-plugins/system/diff-viewer{,-file-menu,-file-tree,
   -image}.tsx + diff-viewer-file-tree-utils.ts, util/{diff,form,
   connected-provider,todo}.ts, mini/{form.shared,footer.form,
   session-data}.ts(x)).

   One gap fixed: the session form's initial selected row is
   formSelected(configuredFields[0], that field's own default)
   (form.tsx), not a lookup in the initial answers map, so a
   later twin sharing the key -- whose default wins
   answers[key] in formInitialValues -- does not move the
   initial row.  Mini differs: createFormBodyState reads
   initial.answers[fields[0].key], so there the twin does win;
   both sides are pinned below.  The rest pins edge semantics
   probed in this lane that earlier lines did not pin. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par597: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let any_line needle lines = List.exists (fun line -> contains line needle) lines

(* --- session form: initial selected row vs twin defaults --- *)

let () =
  let field = Form_present.make_field in
  (* first default true, twin default false: answers[key] is
     false (last twin wins) but the initial row stays Yes *)
  let view =
    Form_present.create_view ~title:"T"
      ~fields:
        [
          field ~key:"k" ~default:(Json.Bool true) "boolean";
          field ~key:"k" ~default:(Json.Bool false) "boolean";
        ]
  in
  check "form initial selected own default" (view.selected = 0);
  check "form initial answer twin wins"
    (Form_present.answer_of view "k" = Some (Json.Bool false));
  (* tabbing recomputes from the answers map, so even tab 0
     then selects No *)
  check "form focus recomputes from answers"
    ((Form_present.focus_tab view 0).selected = 1
    && (Form_present.focus_tab view 1).selected = 1);
  (* first field without a default: row 0 whatever the twin
     defaulted to *)
  let view =
    Form_present.create_view ~title:"T"
      ~fields:
        [
          field ~key:"k" "boolean";
          field ~key:"k" ~default:(Json.Bool false) "boolean";
        ]
  in
  check "form initial selected no default" (view.selected = 0);
  check "form initial answer twin default"
    (Form_present.answer_of view "k" = Some (Json.Bool false));
  (* a custom string default unmatched by the options selects
     the custom row even when the twin's matched default wins
     the answers map *)
  let options = [ ("a", "A", None); ("b", "B", None) ] in
  let view =
    Form_present.create_view ~title:"T"
      ~fields:
        [
          field ~key:"k" ~custom:true ~options
            ~default:(Json.String "own") "string";
          field ~key:"k" ~custom:true ~options
            ~default:(Json.String "a") "string";
        ]
  in
  check "form initial selected custom row" (view.selected = 2);
  check "form initial custom twin answer"
    (Form_present.answer_of view "k" = Some (Json.String "a"));
  (* an external field before the first answer field does not
     supply the initial row *)
  let view =
    Form_present.create_view ~title:"T"
      ~fields:
        [
          field ~key:"e" ~url:"https://example.com" "external";
          field ~key:"k" ~default:(Json.Bool false) "boolean";
        ]
  in
  check "form initial selected after external" (view.selected = 1);
  (* a when-hidden first field still supplies it: tab 0 shows
     the second field, the row is the hidden field's No *)
  let hidden : Form_present.when_condition =
    { when_key = "missing"; when_op = "eq"; when_value = Json.Bool true }
  in
  let view =
    Form_present.create_view ~title:"T"
      ~fields:
        [
          field ~key:"k" ~when_:[ hidden ] ~default:(Json.Bool false)
            "boolean";
          field ~key:"z" ~default:(Json.Bool true) "boolean";
        ]
  in
  check "form initial selected hidden first" (view.selected = 1);
  check "form hidden first tab shows second"
    (match Form_present.current_field view with
     | Some current -> current.key = "z"
     | None -> false);
  (* review display: a required unanswered field reads the
     validation error, an optional empty multiselect "(none)" *)
  let required = field ~key:"r" ~required:true "string" in
  let view = Form_present.create_view ~title:"T" ~fields:[ required ] in
  check "form display required unanswered"
    (Form_present.display_value view required = "Answer required");
  let multi = field ~key:"m" ~default:(Json.Array []) "multiselect" in
  let view = Form_present.create_view ~title:"T" ~fields:[ multi ] in
  check "form display empty multi"
    (Form_present.display_value view multi = "(none)");
  (* answered count: external only on acknowledgement, answer
     fields only while their answer validates *)
  let external_field = field ~key:"e" ~url:"https://example.com" "external" in
  let view =
    Form_present.create_view ~title:"T" ~fields:[ external_field; required ]
  in
  check "form answered none" (Form_present.answered_count view = 0);
  let view = Form_present.set_answer view "e" (Json.Bool true) in
  let view = Form_present.set_answer view "r" (Json.String "") in
  check "form answered external only"
    (Form_present.answered_count view = 1)

(* --- mini form: the twin does win the initial row --- *)

let () =
  let module S = Mini_service in
  let form : S.form =
    {
      id = "f";
      session_id = "s";
      fields =
        [
          S.form_field ~key:"k" ~default:(S.Bool true) S.F_boolean;
          S.form_field ~key:"k" ~default:(S.Bool false) S.F_boolean;
        ];
    }
  in
  let state = S.form_create form in
  check "mini initial selected answers map" (state.selected = 1);
  check "mini initial answer twin wins"
    (List.assoc_opt "k" state.answers = Some (S.Bool false));
  (* formMove wraps both ways and clears the error; a field
     with no rows returns the state untouched, error included *)
  let state = { state with error = "x" } in
  let moved = S.form_move state form 1 in
  check "mini move wraps" (moved.selected = 0 && moved.error = "");
  let textual : S.form =
    {
      id = "f";
      session_id = "s";
      fields = [ S.form_field ~key:"t" S.F_string ];
    }
  in
  let state = { (S.form_create textual) with error = "keep" } in
  check "mini move no rows untouched"
    ((S.form_move state textual 1).error = "keep");
  (* picking the custom row only opens the edit; picking a
     multiselect row toggles without advancing *)
  let multi : S.form =
    {
      id = "f";
      session_id = "s";
      fields =
        [
          S.form_field ~key:"m" ~custom:true
            ~options:
              [
                { S.value = "a"; label = "A"; description = None };
                { S.value = "b"; label = "B"; description = None };
              ]
            S.F_multiselect;
          S.form_field ~key:"z" S.F_boolean;
        ];
    }
  in
  let state = { (S.form_create multi) with selected = 2; error = "x" } in
  let picked = S.form_pick state multi in
  check "mini pick custom opens edit"
    (picked.editing && picked.field = 0 && picked.error = "");
  let state = { (S.form_create multi) with selected = 1 } in
  let picked = S.form_pick state multi in
  check "mini pick multi toggles in place"
    (picked.field = 0
    && List.assoc_opt "m" picked.answers = Some (S.Str_list [ "b" ]));
  let picked = S.form_pick picked multi in
  check "mini pick multi untoggles to empty list"
    (List.assoc_opt "m" picked.answers = Some (S.Str_list []));
  (* a multiselect custom commit validates the resulting
     selections: required and empty is an error, stays put *)
  let required_multi : S.form =
    {
      id = "f";
      session_id = "s";
      fields =
        [ S.form_field ~key:"m" ~required:true ~custom:true S.F_multiselect ];
    }
  in
  let state = { (S.form_create required_multi) with editing = true } in
  let committed = S.form_commit_input state required_multi "  " in
  check "mini multi commit required empty"
    (committed.error = "Select at least one option"
    && committed.editing && not committed.submitting);
  (* boolean/external commits are no-ops in mini *)
  let bool_form : S.form =
    {
      id = "f";
      session_id = "s";
      fields = [ S.form_field ~key:"b" S.F_boolean ];
    }
  in
  let state = { (S.form_create bool_form) with error = "keep" } in
  check "mini commit boolean no-op"
    ((S.form_commit_input state bool_form "yes").error = "keep")

(* --- sidebar: fold summaries, labels, onboarding gate --- *)

let () =
  let mcp name status : Tui_sidebar.mcp_server = { name; status } in
  let closed =
    Tui_sidebar.create_sidebar ~color_enabled:false ~mcp_open:false
      ~mcp:
        [
          mcp "a" Tui_sidebar.Failed;
          mcp "b" Tui_sidebar.Needs_auth;
          mcp "c" Tui_sidebar.Pending_mcp;
        ]
      ()
  in
  let lines = Tui_sidebar.mcp_section ~width:42 closed in
  check "sidebar mcp closed plural errors"
    (List.length lines = 1 && any_line "(0 active, 2 errors)" lines);
  let open_ =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~mcp:
        [
          mcp "a" Tui_sidebar.Pending_mcp;
          mcp "b" (Tui_sidebar.Other_mcp "warming");
        ]
      ()
  in
  let lines = Tui_sidebar.mcp_section ~width:42 open_ in
  check "sidebar mcp pending label" (any_line "Connecting" lines);
  check "sidebar mcp raw status label" (any_line "warming" lines);
  let todo content status : Tui_sidebar.todo = { content; status } in
  let closed =
    Tui_sidebar.create_sidebar ~color_enabled:false ~todo_open:false
      ~todos:
        [
          todo "a" Tui_sidebar.Pending;
          todo "b" Tui_sidebar.In_progress;
          todo "c" Tui_sidebar.Completed;
          todo "d" Tui_sidebar.Cancelled;
        ]
      ()
  in
  let lines = Tui_sidebar.todo_section ~width:42 closed in
  check "sidebar todo remaining counts open only"
    (List.length lines = 1 && any_line "(2 remaining)" lines);
  (* context rows: percent and cold start ride the tokens row *)
  let usage =
    Tui_sidebar.create_sidebar ~color_enabled:false ~tokens:500
      ~percent:25 ~cached_percent:"0" ~cold_start:true ()
  in
  let lines = Tui_sidebar.context_section ~width:42 usage in
  check "sidebar context percent" (any_line "25% used" lines);
  check "sidebar context cold start"
    (any_line "cold start" lines && any_line "0% cached" lines);
  (* onboarding card: terminal height 22 is the gate *)
  let onboarding =
    Tui_sidebar.create_sidebar ~color_enabled:false ~onboarding:true ()
  in
  check "sidebar onboarding below gate"
    (Tui_sidebar.onboarding_lines ~width:42 ~height:21 onboarding = []);
  let lines =
    Tui_sidebar.onboarding_lines ~width:42 ~height:22 onboarding
  in
  check "sidebar onboarding card"
    (any_line "Getting started" lines && any_line "/connect" lines);
  (* limit row: a sub-cent remainder reads "<$0.01" *)
  let limited =
    Tui_sidebar.create_sidebar ~color_enabled:false ~limit_left:0.001 ()
  in
  check "sidebar limit sub-cent"
    (any_line "<$0.01 remaining"
       (Tui_sidebar.limit_section ~width:42 limited))

(* --- diff: body state order, source detail, fallbacks --- *)

let diff_file file patch status : Tui_feature.diff_file =
  { file; patch; additions = 1; deletions = 2; status }

let () =
  let module F = Tui_feature in
  (* loading wins over a stale error detail *)
  check "diff body loading first"
    (F.diff_body_state ~loading:true ~mode:"branch"
       ~detail:(Some "Base or diff unavailable") ~file_count:3
     = F.Diff_loading);
  (* committed without a base is unavailable before it is empty *)
  check "diff body unavailable before empty"
    (F.diff_body_state ~loading:false ~mode:"committed"
       ~detail:(Some "Base not reported") ~file_count:0
     = F.Diff_unavailable);
  (* a working/turn load error reads reopen, never choose-a-base *)
  check "diff body working error reopens"
    (F.diff_body_state ~loading:false ~mode:"working"
       ~detail:(Some "Base or diff unavailable") ~file_count:0
     = F.Diff_error
         "Could not load diff. Reopen the diff viewer to try again.");
  check "diff body turn error reopens"
    (F.diff_body_state ~loading:false ~mode:"turn"
       ~detail:(Some "Diff unavailable") ~file_count:0
     = F.Diff_error
         "Could not load diff. Reopen the diff viewer to try again.");
  (* source detail: turn is silent while loading, working is
     always vs HEAD, a stale base detail yields to resolving *)
  check "diff detail turn loading silent"
    (F.diff_source_detail ~loading:true ~mode:"turn" ~detail:None = None);
  check "diff detail working loading"
    (F.diff_source_detail ~loading:true ~mode:"working" ~detail:None
     = Some "vs HEAD");
  check "diff detail resolving beats stale base"
    (F.diff_source_detail ~loading:true ~mode:"branch"
       ~detail:(Some "vs main")
     = Some "Resolving diff…");
  check "diff detail base reported"
    (F.diff_source_detail ~loading:false ~mode:"branch"
       ~detail:(Some "vs main")
     = Some "vs main");
  (* fallbacks: committed/deleted images explain themselves
     even with a patch; a whitespace patch is still a patch; a
     previewed image never falls back *)
  check "diff fallback committed image"
    (F.diff_file_fallback ~mode:"committed"
       (diff_file "a.png" "@@ -1 +1 @@\n+x\n" "modified")
     = Some
         "Committed image preview unavailable. The working-tree image \
          is not shown.");
  check "diff fallback deleted image"
    (F.diff_file_fallback ~mode:"branch"
       (diff_file "a.png" "" "deleted")
     = Some
         "Deleted image. The previous revision is not available for \
          preview.");
  check "diff fallback whitespace patch"
    (F.diff_file_fallback ~mode:"branch" (diff_file "a.txt" " \n" "modified")
     = None);
  check "diff fallback previewed image"
    (F.diff_file_fallback ~mode:"working" (diff_file "a.png" "" "added")
     = None);
  check "diff fallback no patch"
    (F.diff_file_fallback ~mode:"branch" (diff_file "a.txt" "" "modified")
     = Some "No patch available for this file.");
  (* heading: a reviewed image carries the check and Image,
     not counts *)
  let heading =
    F.diff_heading_line ~width:60 ~compact:false ~reviewed:true
      (diff_file "a.png" "" "modified")
  in
  check "diff heading reviewed image"
    (contains heading "✓" && contains heading "Image"
    && not (contains heading "+1"));
  (* directory chains drop whole leading segments and stop at
     the first segment that does not fit *)
  check "diff chain truncation"
    (F.truncate_directory_chain "a/bb/ccc" 6 = "…/ccc");
  check "diff chain keeps fitting tail"
    (F.truncate_directory_chain "aa/bb/cc" 7 = "…/bb/cc");
  check "diff chain fits whole"
    (F.truncate_directory_chain "a/b" 8 = "a/b");
  (* a tree row past the file list shows no status, reviewed
     check included *)
  let row : F.tree_row =
    {
      row_id = 0;
      row_name = "gone.txt";
      row_depth = 0;
      row_kind = `File;
      row_file_index = Some 9;
    }
  in
  check "diff tree status out of range"
    (F.tree_row_status [ diff_file "a.txt" "" "modified" ] row
       ~reviewed:true
     = "");
  (* splitAddedPatch: a marker-only zero-count patch splits to
     no chunks; an oversized chunk size keeps one chunk *)
  check "diff added marker only"
    (Tui_util.split_added_patch
       "@@ -0,0 +1,0 @@\n\\ No newline at end of file" 2
     = Some []);
  (match
     Tui_util.split_added_patch "@@ -0,0 +1,2 @@\n+a\n+b\n" 10
   with
   | Some [ only ] ->
       check "diff added oversized chunk"
         (only.Tui_util.rows = 2
         && contains only.Tui_util.patch "@@ -0,0 +1,2 @@")
   | _ -> check "diff added oversized shape" false);
  (* jump_hunk: a stale selection (scroll moved) falls back to
     the scan, landing on the first hunk below the header *)
  let anchors = [ (0, 0, 5); (0, 1, 20); (1, 0, 40) ] in
  check "diff jump stale selection scans"
    (F.jump_hunk ~anchors ~selected:(Some (0, 0, 999)) ~scroll_top:10 1
     = Some (0, 1, 20));
  check "diff jump selected steps"
    (F.jump_hunk ~anchors ~selected:(Some (0, 1, 10)) ~scroll_top:10 1
     = Some (1, 0, 40));
  check "diff jump selected past end"
    (F.jump_hunk ~anchors ~selected:(Some (1, 0, 10)) ~scroll_top:10 1
     = None)

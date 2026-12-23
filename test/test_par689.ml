(* par689: sidebar/diff/mini/form/question rescan vs opencode
   v2.6.6 (source read as text only, never compiled or run:
   feature-plugins/sidebar/{todo,mcp}.tsx + component/todo-item.tsx
   + util/todo.ts, feature-plugins/system/diff-viewer.tsx
   jumpRelativeHunk + util/diff.ts splitAddedPatch,
   mini/{permission.shared,form.shared,splash}.ts + util/form.ts).

   Gap fixed: the sidebar word wrap dropped an all-space line
   entirely (every split word is empty), so a space-only todo
   content -- kept by parseTodos, which only rejects "" -- lost
   its marker row.  TodoItem's row stands beside the content
   whatever it wraps to; the wrap now yields one empty row.

   The rest pins edges no earlier par test names directly:
   the mcp/todo fold headers at <=2 rows (mcp shows its count
   whenever closed, todo only when foldable), hunk jumps at the
   viewport edge and past the selected end, permissionRun's
   fall-through options, formSelected/formValidateValue type
   mismatches, and the entry splash leaf fallback. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par689: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

module S = Mini_service

let () =
  (* --- sidebar wrap / todo section (todo-item.tsx): a
     space-only content keeps its marker row; a blank line
     between words is a row too --- *)
  check "wrap spaces row" (Tui_sidebar.wrap 10 "   " = [ "" ]);
  check "wrap blank middle row"
    (Tui_sidebar.wrap 10 "a\n  \nb" = [ "a"; ""; "b" ]);
  let sidebar =
    Tui_sidebar.create_sidebar ~color_enabled:false
      ~todos:[ { Tui_sidebar.content = "   "; status = Tui_sidebar.Pending } ]
      ()
  in
  let lines = Tui_sidebar.todo_section ~width:42 sidebar in
  check "todo space content marker row"
    (List.length lines = 2 && contains (List.nth lines 1) "[ ]")

let () =
  (* --- sidebar fold headers (mcp.tsx/todo.tsx): at <=2 rows
     the toggle is inert and rows always show; the mcp count
     shows whenever closed, the todo remaining count only
     when foldable (>2) and closed --- *)
  let mcp name status = { Tui_sidebar.name; status } in
  let two_mcp =
    Tui_sidebar.create_sidebar ~color_enabled:false ~mcp_open:false
      ~mcp:
        [
          mcp "a" Tui_sidebar.Connected;
          mcp "b" Tui_sidebar.Failed;
        ]
      ()
  in
  let lines = Tui_sidebar.mcp_section ~width:42 two_mcp in
  check "mcp closed two count and rows"
    (List.length lines = 3
    && contains (List.hd lines) "(1 active, 1 error)");
  check "mcp toggle two inert"
    ((Tui_sidebar.toggle_mcp two_mcp).mcp_open = false);
  let todo content =
    { Tui_sidebar.content; status = Tui_sidebar.Pending }
  in
  let two_todo =
    Tui_sidebar.create_sidebar ~color_enabled:false ~todo_open:false
      ~todos:[ todo "a"; todo "b" ] ()
  in
  let lines = Tui_sidebar.todo_section ~width:42 two_todo in
  check "todo closed two no count rows show"
    (List.length lines = 3 && not (contains (List.hd lines) "remaining"));
  let three_todo =
    Tui_sidebar.create_sidebar ~color_enabled:false ~todo_open:false
      ~todos:[ todo "a"; todo "b"; todo "c" ] ()
  in
  let lines = Tui_sidebar.todo_section ~width:42 three_todo in
  check "todo closed three count only"
    (List.length lines = 1 && contains (List.hd lines) "(3 remaining)")

let () =
  (* --- diff hunk jump (diff-viewer.tsx jumpRelativeHunk): a
     selected hunk steps by index and past either end is a
     no-op; unselected, the scan is strict against
     contentTop = scrollTop + 2, so a hunk exactly at the top
     is skipped in both directions; a stale selected scroll
     position falls back to the scan --- *)
  let anchors = [ (0, 0, 10); (0, 1, 20); (1, 0, 30) ] in
  check "hunk selected next"
    (Tui_feature.jump_hunk ~anchors ~selected:(Some (0, 1, 18))
       ~scroll_top:18 1
    = Some (1, 0, 30));
  check "hunk selected past start noop"
    (Tui_feature.jump_hunk ~anchors ~selected:(Some (0, 0, 8))
       ~scroll_top:8 (-1)
    = None);
  check "hunk scan down strict"
    (Tui_feature.jump_hunk ~anchors ~selected:None ~scroll_top:8 1
    = Some (0, 1, 20));
  check "hunk scan up strict"
    (Tui_feature.jump_hunk ~anchors ~selected:None ~scroll_top:18 (-1)
    = Some (0, 0, 10));
  check "hunk stale selected scans"
    (Tui_feature.jump_hunk ~anchors ~selected:(Some (0, 0, 0))
       ~scroll_top:18 1
    = Some (1, 0, 30))

let () =
  (* --- mini permission (permission.shared.ts permissionRun /
     permissionShift): only always/reject/cancel are named, so
     a confirm option in the permission stage falls through to
     the once reply and a reject option in the always stage to
     the always reply; shift from a selection outside the list
     indexes from 0 (Math.max(0, indexOf)) --- *)
  let state stage selected : S.permission_state =
    {
      request_id = "r";
      session_id = "s";
      stage;
      selected;
      message = "";
      submitting = false;
      can_always = true;
    }
  in
  let _, reply = S.permission_run (state S.Permission S.Once) S.Confirm in
  check "permission confirm falls to once"
    (match reply with
     | Some reply -> reply.decision = Permission.Once
     | None -> false);
  let _, reply =
    S.permission_run (state S.Always S.Confirm) S.Reject_option
  in
  check "permission reject in always falls to always"
    (match reply with
     | Some reply -> reply.decision = Permission.Always
     | None -> false);
  let _, reply =
    S.permission_run (state S.Reject_stage S.Reject_option) S.Once
  in
  check "permission reject stage no reply" (reply = None);
  check "permission shift unknown selection"
    ((S.permission_shift (state S.Permission S.View_option) 1).selected
    = S.Always_option
    && (S.permission_shift (state S.Permission S.View_option) (-1)).selected
       = S.Reject_option)

let () =
  (* --- mini form (util/form.ts formSelected/formValidateValue):
     a custom multiselect string value selects the custom row;
     a value of the wrong type selects row 0; required checks
     "" and [] before the type checks, with the multiselect
     wording for both spellings --- *)
  let option value : S.form_option =
    { value; label = value; description = None }
  in
  let multi =
    S.form_field ~key:"k" ~options:[ option "a"; option "b" ]
      ~custom:true S.F_multiselect
  in
  check "form selected custom multiselect"
    (S.form_selected (Some multi) (Some (S.Str "zzz")) = 2);
  check "form selected list value zero"
    (S.form_selected (Some multi) (Some (S.Str_list [ "a" ])) = 0);
  let boolean = S.form_field ~key:"k" S.F_boolean in
  check "form selected boolean wrong type"
    (S.form_selected (Some boolean) (Some (S.Str "Yes")) = 0);
  let required_string =
    S.form_field ~key:"k" ~required:true S.F_string
  in
  check "form required empty list string field"
    (S.form_validate_value required_string (Some (S.Str_list []))
    = Some "Answer required");
  let required_multi =
    S.form_field ~key:"k" ~required:true
      ~options:[ option "a" ] S.F_multiselect
  in
  check "form required empty string multiselect"
    (S.form_validate_value required_multi (Some (S.Str ""))
    = Some "Select at least one option");
  let required_boolean =
    S.form_field ~key:"k" ~required:true S.F_boolean
  in
  check "form required empty string boolean"
    (S.form_validate_value required_boolean (Some (S.Str ""))
    = Some "Answer required")

let () =
  (* --- diff split (util/diff.ts splitAddedPatch): a +1,0
     header has a one-element [""] body, never count 0, so it
     does not split --- *)
  check "split added zero count"
    (Tui_util.split_added_patch "@@ -0,0 +1,0 @@\n" 10 = None)

let () =
  (* --- mini entry splash (splash.ts entrySplashLayout): a
     detail of pure separators has no segments, so the leaf
     falls back to the detail itself; an empty detail admits
     no path stage at all --- *)
  let label, metadata =
    Mini.entry_splash_layout ~width:80 ~version:"1" ~detail:"/"
      ~mono:false
  in
  check "splash separator detail leaf"
    (contains label "oc mini" && metadata = " v1 \xc2\xb7 /");
  let _, metadata =
    Mini.entry_splash_layout ~width:80 ~version:"1" ~detail:""
      ~mono:false
  in
  check "splash empty detail" (metadata = " v1")

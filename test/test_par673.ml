(* par673: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   feature-plugins/sidebar/limit.tsx + util/usage-limits.ts
   formatDollars, feature-plugins/system/diff-viewer.tsx body
   fallback switch, mini/permission.shared.ts permissionShift,
   mini/form.shared.ts formCommitInput vs routes/session/form.tsx
   commitInput, mini/splash.ts entrySplashLayout stages,
   mini/footer.width.ts footerStatuslinePolicy stages).

   No provable gap found in this pass: the sidebar sections,
   diff tree/body/image gates, mini queue/permission/form/
   verbosity/statusline/splash and session form commit/validate
   orderings all matched the TS surface or the cli-rs twin the
   tree already aligns to. These probes pin edges no earlier
   par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par673: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

module S = Mini_service
module F = Tui_feature

let () =
  (* --- sidebar limit: formatDollars keeps a sub-cent sliver
     as "<$0.01", whole amounts drop the fraction, and a NaN
     left still renders the row (the section shows whenever a
     limit applies, limit.tsx) --- *)
  let limit_lines left =
    Tui_sidebar.limit_section ~width:42
      (Tui_sidebar.create_sidebar ~color_enabled:false
         ~limit_left:left ())
    |> String.concat "\n"
  in
  check "limit sub-cent" (contains (limit_lines 0.005) "<$0.01 remaining");
  check "limit whole" (contains (limit_lines 5.) "$5 remaining");
  check "limit nan" (contains (limit_lines Float.nan) "$NaN remaining");
  check "limit absent"
    (Tui_sidebar.limit_section ~width:42
       (Tui_sidebar.create_sidebar ~color_enabled:false ())
     = [])

let () =
  (* --- diff fallback: a committed deleted image reads the
     committed line, not the deleted one (the mode check comes
     first in the fallback switch); a whitespace-only patch is
     still a patch, only the empty string falls back --- *)
  let file status patch =
    { F.file = "a.png"; patch; additions = 0; deletions = 0; status }
  in
  check "fallback committed deleted image"
    (F.diff_file_fallback ~mode:"committed" (file "deleted" "x")
     = Some
         "Committed image preview unavailable. The working-tree image \
          is not shown.");
  check "fallback working deleted image"
    (F.diff_file_fallback ~mode:"working" (file "deleted" "x")
     = Some
         "Deleted image. The previous revision is not available for \
          preview.");
  let text_file patch =
    { F.file = "a.txt"; patch; additions = 1; deletions = 0; status = "modified" }
  in
  check "fallback whitespace patch renders"
    (F.diff_file_fallback ~mode:"branch" (text_file " \n") = None);
  check "fallback empty patch"
    (F.diff_file_fallback ~mode:"branch" (text_file "")
     = Some "No patch available for this file.")

let () =
  (* --- mini permission: permissionShift anchors an unknown
     selected option at index 0 (Math.max(0, indexOf)), so
     shifting from a stale Confirm in the permission stage
     lands on Always/Reject, and from a stale Once in the
     always stage on Cancel either way --- *)
  let state stage selected can_always : S.permission_state =
    {
      request_id = "r";
      session_id = "s";
      stage;
      selected;
      message = "";
      submitting = false;
      can_always;
    }
  in
  check "shift stale confirm forward"
    ((S.permission_shift (state S.Permission S.Confirm true) 1).selected
     = S.Always_option);
  check "shift stale confirm backward"
    ((S.permission_shift (state S.Permission S.Confirm true) (-1)).selected
     = S.Reject_option);
  check "shift stale once in always"
    ((S.permission_shift (state S.Always S.Once true) 1).selected = S.Cancel
    && (S.permission_shift (state S.Always S.Once true) (-1)).selected
       = S.Cancel);
  (* Always selected but no longer offered (can_always false):
     the offered list is [Once; Reject], anchored at 0 *)
  check "shift unoffered always"
    ((S.permission_shift (state S.Permission S.Always_option false) 1)
       .selected
     = S.Reject_option
    && (S.permission_shift (state S.Permission S.Always_option false) (-1))
         .selected
       = S.Reject_option)

let () =
  (* --- mini vs session form: committing an empty custom
     multiselect answer validates in mini (form.shared.ts
     formCommitInput always validates the resulting values),
     so a required field errors in place; the session form
     (form.tsx commitInput) skips validation for that branch
     and only fails later at submit. An optional mini
     multiselect stores the empty list as its answer, unlike
     an optional string, whose empty commit clears it. --- *)
  let mini_multi required =
    {
      S.id = "f";
      session_id = "s";
      fields =
        [
          S.form_field ~key:"a" ~required ~custom:true
            ~options:
              [ { S.value = "x"; label = "X"; description = None } ]
            S.F_multiselect;
        ];
    }
  in
  let form = mini_multi true in
  let committed = S.form_commit_input (S.form_create form) form "" in
  check "mini commit empty required multi errors"
    (committed.error = "Select at least one option"
    && List.assoc_opt "a" committed.answers = None);
  let form = mini_multi false in
  let committed = S.form_commit_input (S.form_create form) form "" in
  check "mini commit empty optional multi stores empty"
    (committed.error = ""
    && List.assoc_opt "a" committed.answers = Some (S.Str_list [])
    && List.assoc_opt "a" committed.custom_text = Some "");
  let view =
    Form_present.create_view ~title:"t"
      ~fields:
        [
          Form_present.make_field ~key:"a" ~required:true ~custom:true
            ~options:[ ("x", "X", None) ] "multiselect";
        ]
  in
  let view, ok = Form_present.commit_input view in
  check "session commit empty required multi passes commit"
    (ok && not view.editing && view.error = "");
  check "session empty required multi fails validate"
    (Form_present.validate view = Some "Select at least one option")

let () =
  (* --- mini splash: entrySplashLayout stages run label ->
     leaf -> version -> paths and stop at the first stage that
     does not fit, so a leaf too wide for the row also keeps
     the short version out (no backfilling) --- *)
  let label, metadata =
    Mini.entry_splash_layout ~width:20 ~version:"1"
      ~detail:"/home/user/verylongleafname" ~mono:false
  in
  check "splash leaf blocks version" (metadata = "" && contains label "oc mini");
  let _, metadata =
    Mini.entry_splash_layout ~width:60 ~version:"1"
      ~detail:"/home/user/verylongleafname" ~mono:false
  in
  check "splash wide shows version and path"
    (contains metadata "v1" && contains metadata "verylongleafname")

let () =
  (* --- mini statusline: stages stop at the first non-fit.
     identity(Infinity) lands before the expanded work stage,
     so once the full model name is in, an expanded queued
     label that would only fit beside the truncated identity
     never replaces the short one. --- *)
  let name = String.make 30 'm' in
  let groups =
    Mini.footer_statusline_policy ~width:44 ~mono:false
      ~work:
        [
          ( Mini.Group_queued,
            {
              Mini.action_key = "q";
              action_label = "queued";
              action_expanded = Some "queued prompts";
            } );
        ]
      ~model:(name, None) ()
  in
  let text = Mini.statusline_text ~mono:false groups in
  check "statusline full identity blocks expanded work"
    (contains text name && contains text "q queued"
    && not (contains text "queued prompts"))

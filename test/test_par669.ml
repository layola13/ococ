(* par669: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only, never compiled or run:
   context/session-tabs-model.ts sessionTabOverflowWidth,
   ui/layout.ts clampSessionPaneWidth/clampSessionTabsWidth,
   feature-plugins/system/diff-viewer-file-tree-utils.ts
   movePatchFileIndex/singlePatchFileIndex/
   toggleFileTreeDirectory/fileTreeFileSelection,
   feature-plugins/system/diff-viewer.tsx DiffViewerHelpDialog
   height, mini/form.shared.ts formCurrent/formConfirm/formMove,
   mini/footer.command.tsx RunSettingsBody/RunVariantSelectBody,
   routes/session/form.tsx placeholder memo + reviewMaxHeight).

   No provable gap found in this pass: the divergences met
   (clampSessionTabsWidth leaving 44 in TS vs the preferred 64
   in cli-rs frame/layout.rs, splash title whitespace,
   exit-command trim, empty-multiselect answer() lookup) are
   already settled on the cli-rs side in tree and pinned by
   earlier par tests. These probes pin the edges above, which
   no earlier par test names directly. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par669: " ^ name)

module S = Mini_service
module F = Tui_feature

let () =
  (* --- sidebar: overflow marker width is digits + 2, so a
     zero count still reserves three cells and a three-digit
     count five (sessionTabOverflowWidth) --- *)
  check "overflow width zero" (Tui_sidebar.session_tab_overflow_width 0 = 3);
  check "overflow width hundred"
    (Tui_sidebar.session_tab_overflow_width 100 = 5);
  (* clampSessionPaneWidth on a degenerate total: half floors
     at 1, so even a zero-width request keeps one cell *)
  check "pane clamp zero total" (Tui_sidebar.clamp_pane_width 0 0 = 1);
  check "pane clamp one total" (Tui_sidebar.clamp_pane_width 42 1 = 1);
  check "pane clamp negative total" (Tui_sidebar.clamp_pane_width 42 (-10) = 1);
  (* the tab rail clamp floors at the compact width when the
     total leaves no room at all *)
  check "tabs clamp zero total" (Tui_sidebar.clamp_tabs_width 42 0 = 5);
  check "tabs clamp tiny total" (Tui_sidebar.clamp_tabs_width 42 60 = 5)

let () =
  (* --- diff: movePatchFileIndex anchors on the first of a
     duplicated index and clamps a long jump to either end;
     an unknown current restarts at the first file --- *)
  check "move duplicate anchors first"
    (F.move_patch_file_index [ 5; 5; 9 ] (Some 5) 1 = Some 5);
  check "move clamps forward"
    (F.move_patch_file_index [ 5; 5; 9 ] (Some 5) 99 = Some 9);
  check "move clamps backward"
    (F.move_patch_file_index [ 5; 5; 9 ] (Some 9) (-99) = Some 5);
  check "move unknown restarts"
    (F.move_patch_file_index [ 5; 5; 9 ] (Some 7) (-1) = Some 5);
  (* singlePatchFileIndex: a selected 0 is defined, so it wins
     over current and first (?? not ||) *)
  check "single selected zero wins"
    (F.single_patch_file_index (Some 0) (Some 3) (Some 1) = Some 0);
  check "single falls to current"
    (F.single_patch_file_index None (Some 3) (Some 1) = Some 3);
  (* toggleFileTreeDirectory with a stale/out-of-range row
     returns the expanded set untouched *)
  let tree =
    F.build_file_tree
      [
        { F.file = "a/b.txt"; patch = ""; additions = 1; deletions = 0; status = "modified" };
      ]
  in
  check "toggle directory out of range"
    (F.toggle_directory tree [ 0 ] (Some 99) = [ 0 ]
    && F.toggle_directory tree [ 0 ] (Some (-1)) = [ 0 ]
    && F.toggle_directory tree [ 0 ] None = [ 0 ]);
  (* fileTreeFileSelection for an unknown file index has no
     parent directories to reveal *)
  check "parent directories unknown" (F.file_parent_directories tree 99 = []);
  check "parent directories nested" (F.file_parent_directories tree 0 = [ 0 ]);
  (* help dialog height: tree + fullscreen rows add two to the
     content estimate, still capped by terminal height - 6 *)
  let groups = F.diff_help_groups ~single:false ~tree:true ~fullscreen:true in
  check "help height full content"
    (F.diff_help_height ~terminal_height:100 groups = 20);
  check "help height capped"
    (F.diff_help_height ~terminal_height:12 groups = 6)

let () =
  (* --- mini form: a stale negative field index reads no
     current field and is not the confirm step
     (fields[-1] is undefined, -1 >= length is false) --- *)
  let form : S.form =
    {
      id = "f";
      session_id = "s";
      fields = [ S.form_field ~key:"b" S.F_boolean ];
    }
  in
  let state = { (S.form_create form) with field = -1 } in
  check "form current negative" (S.form_current form state = None);
  check "form confirm negative" (not (S.form_confirm form state));
  check "form confirm past end"
    (S.form_confirm form { state with field = 1 });
  (* formMove wraps over the boolean Yes/No rows *)
  let state = S.form_create form in
  check "form move wraps forward"
    ((S.form_move { state with selected = 1 } form 1).selected = 0);
  check "form move wraps backward"
    ((S.form_move state form (-1)).selected = 1);
  (* RunVariantSelectBody: an empty-string current variant is
     not the Default row; it marks a literal "" variant row *)
  let entries = S.variant_menu ~current:(Some "") [ "" ] in
  check "variant empty current"
    (match entries with
     | [ default; empty ] ->
         (not default.current) && empty.current
         && empty.footer = Some "current"
     | _ -> false);
  (* RunSettingsBody work-spinner footer drops the block-
     prefix and turns dashes into spaces; a bare id stands *)
  let footer_of spinner =
    let options = { Mini.default_options with work_spinner = spinner } in
    S.settings_panel_entries options
    |> List.find (fun (entry : S.panel_entry) -> entry.item.display = "Work spinner")
    |> fun entry -> entry.item.footer
  in
  check "spinner footer block" (footer_of "block-soft-slide" = Some "soft slide");
  check "spinner footer plain" (footer_of "small-toggle" = Some "small toggle");
  check "spinner footer bare" (footer_of "seed" = Some "seed")

let () =
  (* --- session form: the number placeholder interpolates the
     bounds as JS prints them, NaN and infinities included
     (typeof NaN is still "number") --- *)
  let number ?minimum ?maximum () =
    Form_present.make_field ~key:"n" ?minimum ?maximum "number"
  in
  check "placeholder nan-infinity"
    (Form_present.placeholder
       (number ~minimum:Float.nan ~maximum:Float.infinity ())
     = "NaN-Infinity");
  check "placeholder at least negative infinity"
    (Form_present.placeholder (number ~minimum:Float.neg_infinity ())
     = "at least -Infinity");
  check "placeholder at most nan"
    (Form_present.placeholder (number ~maximum:Float.nan ()) = "at most NaN");
  (* reviewMaxHeight floors at three rows *)
  check "review max height floor"
    (Form_present.review_max_height 0 = 3
    && Form_present.review_max_height 17 = 3
    && Form_present.review_max_height 18 = 4)

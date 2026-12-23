(* par605: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (tag bd15a6c2; upstream read as text only, never compiled
   or run: plugins/diffs/{viewer,view,tree,sources,file_menu,
   base_branch,help,keys}.rs, plugins/sidebar_*.rs,
   routes/session/{sidebar,form,permission}.rs,
   routes/session/tools/question.rs, mini/footers/{form,menu,
   panel,permission,scroll}.rs, ui/src/{permission,form,diff}.rs,
   dialogs/usage.rs, api-types tool.rs).

   One provable gap, in the diff card heading.  Upstream
   view.rs heading() pre-truncates the path to
   pane - counts - 2, but heading_line() then lays the row out
   with padding left (compact 2, full 1) / right 1 and gap 1
   between the path, the reviewed check and the counts, the
   path node being the only shrinkable one (grow, min-width 0,
   truncate; the check and the +additions/-deletions counts are
   shrink(false)).  In compact the row therefore leaves only
   pane - counts - 3 cells for the path and the layout cuts it
   one cell shorter than the pre-truncation; in full (card
   inset 2, padding 1/1) the budget is exactly pane - counts
   - 2.  ococ used the -2 budget in both modes, so a compact
   heading with a long path painted width + 1 cells: the path
   one cell too long and the counts flush against the right
   edge with no right padding.  The fix reserves the extra
   compact padding cell in the path budget.

   Everything else rechecked in this lane matched: permission
   presentation (incl. apply_patch falling to the default arm
   with the original action name), sidebar fold-at-two
   asymmetry and limit/context sections, question transcript
   filtering, form validation order/wording, mini permission
   footer and form, session permission/form, diff sources /
   base picker / tree / body switch / source detail, mini
   menu/panel grouping, usage-limit level and format_dollars.
   The remaining checks pin edge semantics from those areas. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par605: " ^ name)

let ends_with s suffix =
  let n = String.length s and m = String.length suffix in
  n >= m && String.sub s (n - m) m = suffix

let starts_with s prefix =
  let n = String.length s and m = String.length prefix in
  n >= m && String.sub s 0 m = prefix

let diff_file ?(status = "modified") ?(additions = 1) ?(deletions = 1)
    ?(patch = "@@ -1 +1 @@\n-old\n+new\n") file : Tui_feature.diff_file =
  { file; patch; additions; deletions; status }

(* --- diff heading: compact path budget --- *)

let () =
  let long_path = "packages/opencode/src/cli/very/long/path/to/file.ml" in
  let line =
    Tui_feature.diff_heading_line ~width:40 ~compact:true
      ~reviewed:false (diff_file long_path)
  in
  check "compact heading exact width" (Tui.text_width line = 40);
  check "compact heading left pad" (starts_with line "  ");
  check "compact heading counts keep right pad"
    (ends_with line "+1 -1 ");
  let reviewed =
    Tui_feature.diff_heading_line ~width:40 ~compact:true
      ~reviewed:true (diff_file long_path)
  in
  check "compact reviewed heading exact width"
    (Tui.text_width reviewed = 40);
  check "compact reviewed heading right pad"
    (ends_with reviewed "✓ +1 -1 ");
  let image =
    Tui_feature.diff_heading_line ~width:40 ~compact:true
      ~reviewed:false
      (diff_file "packages/opencode/src/assets/very/long/image.png")
  in
  check "compact image heading exact width" (Tui.text_width image = 40);
  check "compact image heading right pad" (ends_with image "Image ");
  (* full mode budget is unchanged: inset 2 + padding 1/1 *)
  let full =
    Tui_feature.diff_heading_line ~width:40 ~compact:false
      ~reviewed:false (diff_file long_path)
  in
  check "full heading exact width" (Tui.text_width full = 40);
  check "full heading right pad" (ends_with full "+1 -1   ");
  (* a short compact path still right-aligns the counts *)
  let short =
    Tui_feature.diff_heading_line ~width:80 ~compact:true
      ~reviewed:false (diff_file "img.png")
  in
  check "compact short heading width" (Tui.text_width short = 80);
  check "compact short heading right" (ends_with short "Image ");
  (* the compact heading is exactly the pane width at every
     width, for plain, reviewed and image cards alike *)
  for width = 24 to 80 do
    List.iter
      (fun (reviewed, file) ->
        let line =
          Tui_feature.diff_heading_line ~width ~compact:true ~reviewed
            file
        in
        check
          (Printf.sprintf "compact heading width %d" width)
          (Tui.text_width line = width))
      [
        (false, diff_file long_path);
        (true, diff_file long_path);
        ( false,
          diff_file "packages/opencode/src/assets/very/long/image.png" );
      ]
  done

(* --- diff source detail / body switch order (viewer.rs
   source_detail, view.rs root body match) --- *)

let () =
  let detail = Tui_feature.diff_source_detail in
  (* working reads vs HEAD even while loading or failed *)
  check "working detail loading"
    (detail ~loading:true ~mode:"working" ~detail:None
    = Some "vs HEAD");
  check "working detail failed"
    (detail ~loading:false ~mode:"working"
       ~detail:(Some "Base or diff unavailable")
    = Some "vs HEAD");
  (* turn: only the failure detail shows *)
  check "turn detail loading"
    (detail ~loading:true ~mode:"turn" ~detail:None = None);
  check "turn detail failed"
    (detail ~loading:false ~mode:"turn"
       ~detail:(Some "Diff unavailable")
    = Some "Diff unavailable");
  (* branch/committed: failure beats resolving, resolving
     beats the reported base *)
  check "branch detail failed beats loading"
    (detail ~loading:true ~mode:"branch"
       ~detail:(Some "Base or diff unavailable")
    = Some "Base or diff unavailable");
  check "branch detail resolving"
    (detail ~loading:true ~mode:"branch" ~detail:(Some "vs main")
    = Some "Resolving diff…");
  check "branch detail base"
    (detail ~loading:false ~mode:"branch" ~detail:(Some "vs main")
    = Some "vs main");
  let body = Tui_feature.diff_body_state in
  check "body loading first"
    (body ~loading:true ~mode:"committed"
       ~detail:(Some "Base not reported") ~file_count:0
    = Tui_feature.Diff_loading);
  check "body committed no base beats empty"
    (body ~loading:false ~mode:"committed"
       ~detail:(Some "Base not reported") ~file_count:0
    = Tui_feature.Diff_unavailable);
  check "body branch no base is empty"
    (body ~loading:false ~mode:"branch"
       ~detail:(Some "Base not reported") ~file_count:0
    = Tui_feature.Diff_empty);
  check "body failed choose base"
    (body ~loading:false ~mode:"branch"
       ~detail:(Some "Base or diff unavailable") ~file_count:3
    = Tui_feature.Diff_error
        "Could not load diff. Choose a base branch from Diff source, \
         or select Uncommitted.");
  check "body failed turn reopen"
    (body ~loading:false ~mode:"turn"
       ~detail:(Some "Diff unavailable") ~file_count:0
    = Tui_feature.Diff_error
        "Could not load diff. Reopen the diff viewer to try again.")

(* --- diff card fallback priority (view.rs body) --- *)

let () =
  let fallback = Tui_feature.diff_file_fallback in
  (* a committed image explains itself even with a patch *)
  check "committed image fallback with patch"
    (fallback ~mode:"committed" (diff_file "a.png")
    = Some
        "Committed image preview unavailable. The working-tree image \
         is not shown.");
  (* committed beats deleted for an image *)
  check "committed deleted image fallback"
    (match
       fallback ~mode:"committed" (diff_file ~status:"deleted" "a.png")
     with
     | Some text -> starts_with text "Committed image"
     | None -> false);
  check "deleted image fallback"
    (match
       fallback ~mode:"working" (diff_file ~status:"deleted" "a.png")
     with
     | Some text -> starts_with text "Deleted image"
     | None -> false);
  (* a previewed image and a whitespace-only patch render *)
  check "previewed image no fallback"
    (fallback ~mode:"working" (diff_file "a.png") = None);
  check "whitespace patch no fallback"
    (fallback ~mode:"working" (diff_file ~patch:" \n" "a.ml") = None);
  check "empty patch fallback"
    (fallback ~mode:"working" (diff_file ~patch:"" "a.ml")
    = Some "No patch available for this file.")

(* --- usage limit level boundaries (dialogs/usage.rs level:
   out = left < one full-context request, low = left < three;
   equality is not below) --- *)

let () =
  let module S = Tui_screens in
  let model : S.limited_model =
    {
      limited_id = "m1";
      limited_provider_id = "opencode";
      limited_cost_input = [ 5. ];
      limited_context = 200_000;
    }
  in
  (* one full-context request costs exactly $1 *)
  let usage left : S.model_usage =
    {
      usage_left = left;
      usage_reached = false;
      usage_resets_at = 0;
      usage_limits = [];
    }
  in
  check "level left = one request is low"
    (S.usage_level_of (usage 1.) model = S.Usage_low);
  check "level left = three requests is plenty"
    (S.usage_level_of (usage 3.) model = S.Usage_plenty);
  check "level just under one request is out"
    (S.usage_level_of (usage 0.999) model = S.Usage_out);
  check "level reached flag wins"
    (S.usage_level_of
       { (usage 100.) with usage_reached = true }
       model
    = S.Usage_reached);
  check "limit label plenty is none"
    (S.limit_label (Some (usage 3.)) model = None);
  check "limit label low not danger"
    (S.limit_label (Some (usage 1.)) model = Some ("$1 left", false))

(* --- format_dollars edges (dialogs/usage.rs) --- *)

let () =
  let dollars = Tui_util.format_dollars in
  check "dollars sliver" (dollars 0.005 = "<$0.01");
  check "dollars negative sliver is not sliver"
    (dollars (-0.005) = "-$0.01");
  check "dollars zero" (dollars 0. = "$0");
  check "dollars negative zero" (dollars (-0.) = "$0");
  check "dollars whole no cents" (dollars 1234. = "$1,234");
  (* rounding up to a whole amount keeps the cents the
     non-integer input earned *)
  check "dollars rounds to whole keeps cents"
    (dollars 999.999 = "$1,000.00");
  check "dollars nan" (dollars Float.nan = "$NaN");
  check "dollars infinity" (dollars Float.infinity = "$inf");
  check "dollars negative infinity"
    (dollars Float.neg_infinity = "-$inf")

(* --- sidebar todo markers (tool_info.rs todo_marker, the
   sidebar passes ascii=false) --- *)

let () =
  check "todo marker completed"
    (Tui_sidebar.todo_marker Tui_sidebar.Completed = "[✓]");
  check "todo marker in progress"
    (Tui_sidebar.todo_marker Tui_sidebar.In_progress = "[•]");
  check "todo marker cancelled"
    (Tui_sidebar.todo_marker Tui_sidebar.Cancelled = "[-]");
  check "todo marker pending"
    (Tui_sidebar.todo_marker Tui_sidebar.Pending = "[ ]")

let () = print_endline "par605 ok"

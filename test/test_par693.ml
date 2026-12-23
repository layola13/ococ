(* par693: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run, reference tree untouched: TS
   feature-plugins/sidebar/{todo,mcp,context,limit,footer}.tsx,
   feature-plugins/system/diff-viewer.tsx + util/{todo,diff,form}.ts,
   mini/{form.shared,verbosity,variant.shared,splash}.ts,
   routes/session/{sidebar,form}.tsx; cli-rs
   tui/src/plugins/{sidebar_*,diffs/{tree,view,viewer}.rs},
   tui/src/routes/session/{sidebar,form}.rs, ui/src/{form,diff}.rs,
   mini/src/{settings,variants,splash}.rs + footers/form.rs).

   Gap fixed: the mini settings Work spinner footer derived its
   label by stripping a "block-" prefix only (and only when
   longer than the prefix).  Both originals compute
   work_spinner.replace("block-", "").replaceAll("-", " ")
   (footer.command.tsx, cli-rs footers/mod.rs): the first
   "block-" anywhere is removed, a bare "block-" leaves "".

   The rest pins edges no earlier par test names directly:
   the MCP collapsed header counting needs_auth as bad with the
   plural "errors", the todo remaining count over mixed
   statuses, the diff image fallback precedence when a deleted
   image is viewed in committed mode (and a deleted image with
   a patch), and the mini form external action label at the
   width-24 boundary plus acknowledged single/next. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par693: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

module S = Mini_service

let () =
  (* --- mini settings spinner footer (footer.command.tsx /
     footers/mod.rs replace("block-", "")): first occurrence
     anywhere, not a prefix strip --- *)
  let footer_of spinner =
    let options = { Mini.default_options with work_spinner = spinner } in
    S.settings_panel_entries options
    |> List.find (fun (entry : S.panel_entry) ->
           entry.item.display = "Work spinner")
    |> fun entry -> entry.item.footer
  in
  check "spinner footer literal" (footer_of "block-soft-slide" = Some "soft slide");
  check "spinner footer non-prefix block" (footer_of "xblock-y" = Some "xy");
  check "spinner footer bare block" (footer_of "block-" = Some "");
  check "spinner footer second block kept"
    (footer_of "block-block-x" = Some "block x");
  check "spinner footer first of two"
    (footer_of "ablock-bblock-c" = Some "abblock c");
  check "spinner footer no block" (footer_of "small-toggle" = Some "small toggle")

let () =
  (* --- sidebar MCP header (sidebar/mcp.tsx, sidebar_mcp.rs):
     bad counts failed + needs_auth, plural above one; rows
     hide only when foldable (>2) and closed --- *)
  let mcp name status = { Tui_sidebar.name; status } in
  let sidebar =
    Tui_sidebar.create_sidebar ~color_enabled:false ~mcp_open:false
      ~mcp:
        [
          mcp "a" Tui_sidebar.Connected;
          mcp "b" Tui_sidebar.Failed;
          mcp "c" Tui_sidebar.Needs_auth;
        ]
      ()
  in
  let lines = Tui_sidebar.mcp_section ~width:42 sidebar in
  check "mcp closed plural errors"
    (List.length lines = 1
    && contains (List.hd lines) "(1 active, 2 errors)");
  (* --- sidebar Todo header (sidebar/todo.tsx, sidebar_todo.rs):
     remaining counts pending + in_progress only --- *)
  let todo content status = { Tui_sidebar.content; status } in
  let sidebar =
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
  let lines = Tui_sidebar.todo_section ~width:42 sidebar in
  check "todo remaining mixed statuses"
    (List.length lines = 1 && contains (List.hd lines) "(2 remaining)")

let () =
  (* --- diff image fallback (diffs/view.rs body): committed
     wins over deleted, and a deleted image explains itself
     even when a patch exists; a previewed image never falls
     back --- *)
  let diff_file file patch status =
    { Tui_feature.file; patch; additions = 1; deletions = 1; status }
  in
  check "diff fallback committed deleted image"
    (Tui_feature.diff_file_fallback ~mode:"committed"
       (diff_file "a.png" "@@ -1 +1 @@\n+x\n" "deleted")
     = Some
         "Committed image preview unavailable. The working-tree image \
          is not shown.");
  check "diff fallback deleted image with patch"
    (Tui_feature.diff_file_fallback ~mode:"branch"
       (diff_file "a.png" "@@ -1 +1 @@\n+x\n" "deleted")
     = Some
         "Deleted image. The previous revision is not available for \
          preview.");
  check "diff fallback turn deleted image"
    (Tui_feature.diff_file_fallback ~mode:"turn"
       (diff_file "a.png" "" "deleted")
     = Some
         "Deleted image. The previous revision is not available for \
          preview.")

let () =
  (* --- mini form external action (footers/form.rs action):
     ready but unacknowledged reads "done" below 24 columns
     and "acknowledge" at 24; acknowledged reads "submit" for
     a lone external field and "next" with more fields --- *)
  let external_field =
    Form_present.make_field ~key:"e" ~url:"https://example.com" "external"
  in
  let view =
    Form_present.create_view ~title:"T" ~fields:[ external_field ]
  in
  let ready = { view with Form_present.external_ready = [ "e" ] } in
  let lines width view =
    Mini_live.form_view_lines ~width ~height:20 ~mono:false view
  in
  check "mini external action narrow done"
    (List.exists (fun line -> contains line "enter done") (lines 23 ready));
  check "mini external action wide acknowledge"
    (List.exists
       (fun line -> contains line "enter acknowledge")
       (lines 24 ready));
  let acknowledged =
    { view with Form_present.answers = [ ("e", Json.Bool true) ] }
  in
  check "mini external acknowledged single submit"
    (List.exists
       (fun line -> contains line "enter submit")
       (lines 40 acknowledged));
  let two =
    Form_present.create_view ~title:"T"
      ~fields:
        [
          external_field;
          Form_present.make_field ~key:"s" "string";
        ]
  in
  let two =
    { two with Form_present.answers = [ ("e", Json.Bool true) ] }
  in
  check "mini external acknowledged next"
    (List.exists (fun line -> contains line "enter next") (lines 40 two))

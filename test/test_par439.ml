(* par439: dialogs/palette/connect/model/agent rescan vs
   opencode v2.6.6 (read as text only: cli-rs dialogs agent,
   variant, theme_list, rename, worktree_name, stash, status,
   skill, mcp, settings, experiments, update, pair, debug,
   message, timeline, fork, queued, pending_steer,
   working_directory, usage, free_models, highlights, export,
   file_changes, palette, session_list, open, integration,
   automations/format, go_upsell; ui select/palette/confirm/
   alert/help/prompt/dialog; TS dialog-agent/variant/theme-list/
   session-rename/worktree-name/experiments. Those rescanned
   without a further change).

   Gaps fixed:
   - session list scope is project *and* directory
     (session_list.rs local_sessions): a same-directory session
     from another project no longer leaks into the scoped list.
   - open-dialog session label with an empty project name reads
     the directory basename alone (session_list.rs
     session_label), not " · base". *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par439: " ^ name)

let now = Message.now_ms ()

let entry ?(directory = "/tmp/proj") ?(project_id = "proj1") id title =
  Tui_dialog.make_session_entry ~id ~title ~directory ~project_id
    ~updated_ms:now ()

let values options =
  List.map (fun (item : Tui_dialog.item) -> item.value) options

(* --- session list scope (session_list.rs local_sessions) --- *)

let () =
  let sessions =
    [
      entry "ses_here" "Here";
      entry ~project_id:"proj2" "ses_same_dir_other" "Same dir, other project";
      entry ~directory:"/tmp/proj-other" "ses_sibling" "Sibling";
      entry ~directory:"" "ses_legacy" "Legacy";
      entry ~directory:"" ~project_id:"proj2" "ses_legacy_other"
        "Legacy other";
      entry ~project_id:"" "ses_unresolved" "Unresolved project";
    ]
  in
  let options =
    Tui_dialog.session_options ~now_ms:now ~directory:"/tmp/proj"
      ~project_id:"proj1" ~filter:"" sessions
  in
  check "scoped = project and directory"
    (List.sort String.compare (values options)
     = [ "ses_here"; "ses_legacy"; "ses_unresolved" ]);
  let options =
    Tui_dialog.session_options ~now_ms:now ~all_projects:true
      ~directory:"/tmp/proj" ~project_id:"proj1" ~filter:"" sessions
  in
  check "all projects keeps every root session"
    (List.length options = List.length sessions);
  (* an unresolved current project keeps the directory match *)
  let options =
    Tui_dialog.session_options ~now_ms:now ~directory:"/tmp/proj"
      ~project_id:"" ~filter:"" sessions
  in
  check "empty current project matches by directory"
    (List.mem "ses_same_dir_other" (values options)
     && not (List.mem "ses_legacy" (values options)));
  (* global project (non-git directory): the live session
     resolves to "global" while stored rows carry the
     directory-hash project id; scope by directory alone or
     the list empties (user report 2026-12-23) *)
  let options =
    Tui_dialog.session_options ~now_ms:now ~directory:"/tmp/proj"
      ~project_id:"global" ~filter:"" sessions
  in
  check "global current project matches by directory"
    (List.mem "ses_here" (values options)
     && List.mem "ses_same_dir_other" (values options)
     && not (List.mem "ses_sibling" (values options)));
  let options =
    Tui_dialog.session_options ~now_ms:now ~directory:"/tmp/proj"
      ~project_id:"proj1" ~filter:""
      [ entry ~project_id:"global" "ses_global_row" "Global row" ]
  in
  check "global stored row matches by directory"
    (values options = [ "ses_global_row" ])

(* --- open session label (session_list.rs session_label) --- *)

let () =
  let session project_name project_canonical : Tui_screens.open_session =
    {
      session_id = "ses_open";
      title = "Open me";
      directory = "/tmp/proj/packages/app";
      project_name;
      project_canonical;
      updated_ms = 0.;
      attention = false;
      running = false;
      in_tab = false;
      parent_id = None;
      archived = false;
    }
  in
  check "empty project name labels basename alone"
    (Tui_screens.open_session_label (session (Some "") (Some "/tmp/proj"))
     = "app");
  check "missing project name labels basename alone"
    (Tui_screens.open_session_label (session None None) = "app");
  check "named project outside canonical joins basename"
    (Tui_screens.open_session_label
       (session (Some "proj") (Some "/tmp/proj"))
     = "proj \xc2\xb7 app");
  check "name equal to basename stands alone"
    (Tui_screens.open_session_label
       (session (Some "APP") (Some "/tmp/proj"))
     = "APP")

let () = print_endline "test_par439 ok"

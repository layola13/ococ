(* par713: sidebar/diff/mini/form rescan vs opencode v2.6.6
   (source read as text only via git show v2.6.6:<path>, never
   compiled or run, reference tree untouched).

   No provable new 1:1 gap found in this pass; zero lib changes.
   Rescanned: feature-plugins/sidebar/{context,limit,mcp,todo,
   footer}.tsx + routes/session/sidebar.tsx + util/{session,todo,
   usage-limits}.ts, feature-plugins/system/diff-viewer{,
   -file-tree,-file-menu,-image}.tsx +
   diff-viewer-file-tree-utils.ts + util/diff.ts,
   mini/{catalog,session,variant,permission,form}.shared.ts +
   mini/{entry.body,turn-summary,verbosity,mono,splash,
   footer.width,footer.command}.ts(x), util/form.ts,
   routes/session/form.tsx, core/src/form.ts and
   core/src/tool/plugin/question.ts.  The known leftovers stay
   as reported before (diff memory.source cross-restart
   persistence; mini submitting visual + subagent inspector;
   a failed tool commit's bold error tone, par709).

   These probes pin edges no earlier par test names directly:
   permissionRun/Escape/Cancel/Shift fallthrough arms,
   formMove/formAnswer/formValidate external arms, the diff
   file tree's duplicate/empty-segment/chain-head rules,
   sidebar mcp/todo labels and connected-provider gate, and
   question toField/toModelContent arms. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par713: " ^ name)

module S = Mini_service
module F = Tui_feature

(* --- mini permission.shared.ts state machine fallthroughs --- *)

let perm ?(stage = S.Permission) ?(selected = S.Once) ?(message = "")
    ?(submitting = false) ?(can_always = true) () : S.permission_state =
  {
    request_id = "r1";
    session_id = "s1";
    stage;
    selected;
    message;
    submitting;
    can_always;
  }

let decision_of (_, reply) =
  Option.map (fun (r : S.permission_reply) -> r.decision) reply

let () =
  (* permissionRun: in the always stage anything but cancel
     confirms, even a reject/once option value *)
  check "always stage reject option confirms"
    (decision_of (S.permission_run (perm ~stage:S.Always ()) S.Reject_option)
     = Some Permission.Always);
  check "always stage once option confirms"
    (decision_of (S.permission_run (perm ~stage:S.Always ()) S.Once)
     = Some Permission.Always);
  (* in the permission stage anything but always/reject is once *)
  check "permission stage confirm option is once"
    (decision_of (S.permission_run (perm ()) S.Confirm)
     = Some Permission.Once);
  check "permission stage cancel option is once"
    (decision_of (S.permission_run (perm ()) S.Cancel)
     = Some Permission.Once);
  (* the reject stage never replies from permissionRun *)
  let state, reply =
    S.permission_run (perm ~stage:S.Reject_stage ()) S.Once
  in
  check "reject stage run is inert"
    (reply = None && state.stage = S.Reject_stage);
  (* permissionEscape: always backs out to always-selected,
     every other stage (reject included) lands on reject *)
  let escaped = S.permission_escape (perm ~stage:S.Always ()) in
  check "escape always"
    (escaped.stage = S.Permission && escaped.selected = S.Always_option);
  let escaped = S.permission_escape (perm ~stage:S.Reject_stage ()) in
  check "escape reject stays reject"
    (escaped.stage = S.Reject_stage && escaped.selected = S.Reject_option);
  let escaped = S.permission_escape (perm ()) in
  check "escape permission goes reject"
    (escaped.stage = S.Reject_stage && escaped.selected = S.Reject_option);
  (* permissionCancel always returns to permission/reject,
     whatever the stage *)
  let cancelled = S.permission_cancel (perm ~stage:S.Always ()) in
  check "cancel always"
    (cancelled.stage = S.Permission
    && cancelled.selected = S.Reject_option);
  let cancelled = S.permission_cancel (perm ()) in
  check "cancel permission"
    (cancelled.stage = S.Permission
    && cancelled.selected = S.Reject_option);
  (* submitting blocks run/reject only: escape and shift still
     move (permissionEscape/permissionShift never read it) *)
  let busy = perm ~submitting:true () in
  check "submitting blocks run"
    (decision_of (S.permission_run busy S.Once) = None);
  check "submitting blocks reject" (S.permission_reject busy = None);
  check "submitting escape still moves"
    ((S.permission_escape busy).stage = S.Reject_stage);
  check "submitting shift still moves"
    ((S.permission_shift busy 1).selected = S.Always_option);
  (* permissionShift: a selected value outside the stage list
     indexes as 0 (Math.max(0, indexOf)), so +1 lands on the
     second option and -1 wraps to the last *)
  let stray = perm ~selected:S.Confirm () in
  check "shift stray selected forward"
    ((S.permission_shift stray 1).selected = S.Always_option);
  check "shift stray selected backward"
    ((S.permission_shift stray (-1)).selected = S.Reject_option);
  (* the reject stage has no options: shift is identity *)
  let reject = perm ~stage:S.Reject_stage ~selected:S.Reject_option () in
  check "shift reject stage identity"
    ((S.permission_shift reject 1).selected = S.Reject_option);
  (* permissionReply message: trimmed, whitespace-only omitted *)
  let reply = S.permission_reject (perm ~message:"  no thanks  " ()) in
  check "reject message trimmed"
    (Option.map (fun (r : S.permission_reply) -> r.message) reply
     = Some (Some "no thanks"));
  let reply = S.permission_reject (perm ~message:"   " ()) in
  check "reject blank message omitted"
    (Option.map (fun (r : S.permission_reply) -> r.message) reply
     = Some None);
  (* options: always only with a save list (footer.permission) *)
  check "options without save"
    (S.permission_options_of_state (perm ~can_always:false ())
     = [ S.Once; S.Reject_option ]);
  check "options always stage"
    (S.permission_options_of_state (perm ~stage:S.Always ())
     = [ S.Confirm; S.Cancel ]);
  check "options reject stage"
    (S.permission_options_of_state (perm ~stage:S.Reject_stage ()) = [])

(* --- mini form.shared.ts / util/form.ts arms --- *)

let form fields : S.form = { id = "f1"; session_id = "s1"; fields }

let () =
  (* formPlaceholder: only a string field reads its placeholder;
     boolean/multiselect/external/none all read Enter a number *)
  let field kind = S.form_field ~key:"k" kind in
  check "placeholder boolean"
    (S.form_placeholder (Some (field S.F_boolean)) = "Enter a number");
  check "placeholder multiselect"
    (S.form_placeholder (Some (field S.F_multiselect)) = "Enter a number");
  check "placeholder external"
    (S.form_placeholder (Some (field S.F_external)) = "Enter a number");
  check "placeholder none" (S.form_placeholder None = "Enter a number");
  (* formSingle (mini): external counts, multiselect does not *)
  check "single external" (S.form_single (form [ field S.F_external ]));
  check "single boolean" (S.form_single (form [ field S.F_boolean ]));
  check "single number" (S.form_single (form [ field S.F_number ]));
  check "not single two fields"
    (not (S.form_single (form [ field S.F_boolean; field S.F_boolean ])));
  check "not single empty" (not (S.form_single (form [])));
  (* formMove with no rows and no custom row is identity,
     error included (total === 0 returns state untouched) *)
  let text_form = form [ field S.F_string ] in
  let state =
    { (S.form_create text_form) with selected = 3; error = "boom" }
  in
  let moved = S.form_move state text_form 1 in
  check "move no rows identity"
    (moved.selected = 3 && moved.error = "boom");
  (* formMove wraps over rows+custom and clears the error *)
  let bool_form = form [ field S.F_boolean ] in
  let state =
    { (S.form_create bool_form) with selected = 1; error = "boom" }
  in
  let moved = S.form_move state bool_form 1 in
  check "move wraps and clears" (moved.selected = 0 && moved.error = "");
  let moved = S.form_move state bool_form (-1) in
  check "move backward" (moved.selected = 0);
  (* formValidate: an external field answered anything but true
     reads Acknowledge <label>; the label is title, else url,
     else key (formLabel) *)
  let external_field =
    S.form_field ~key:"ext" ~url:"https://example.com" S.F_external
  in
  let ext_form = form [ external_field ] in
  let state = S.form_create ext_form in
  check "external unacknowledged"
    (S.form_validate ext_form state
     = Some "Acknowledge https://example.com");
  let state = { state with answers = [ ("ext", S.Bool false) ] } in
  check "external false unacknowledged"
    (S.form_validate ext_form state
     = Some "Acknowledge https://example.com");
  let state = { state with answers = [ ("ext", S.Bool true) ] } in
  check "external acknowledged" (S.form_validate ext_form state = None);
  let titled =
    S.form_field ~key:"ext" ~title:"Terms" ~url:"https://example.com"
      S.F_external
  in
  check "label title wins" (S.form_label titled = "Terms");
  check "label key fallback" (S.form_label (field S.F_string) = "k");
  (* formAnswer keeps falsy answers (false / 0 / "") and omits
     only undefined ones *)
  let mixed =
    form
      [
        S.form_field ~key:"b" S.F_boolean;
        S.form_field ~key:"n" S.F_number;
        S.form_field ~key:"s" S.F_string;
        S.form_field ~key:"u" S.F_string;
      ]
  in
  let state =
    {
      (S.form_create mixed) with
      answers = [ ("b", S.Bool false); ("n", S.Num 0.); ("s", S.Str "") ];
    }
  in
  check "answer keeps falsy"
    (S.form_answer mixed state
     = Some [ ("b", S.Bool false); ("n", S.Num 0.); ("s", S.Str "") ]);
  (* formConfirm is field past the end, single or not *)
  check "confirm past end"
    (S.form_confirm mixed { state with field = 4 }
    && not (S.form_confirm mixed { state with field = 3 }))

(* --- diff file tree (diff-viewer-file-tree-utils.ts) --- *)

let diff_file file : F.diff_file =
  { file; patch = ""; additions = 0; deletions = 0; status = "modified" }

let row_names rows =
  List.map (fun (row : F.tree_row) -> (row.row_name, row.row_file_index)) rows

let () =
  (* empty segments drop (split("/").filter(Boolean)): a leading
     slash, doubled slash and trailing slash name the same file,
     and a path of only slashes contributes no node *)
  let tree =
    F.build_file_tree
      [ diff_file "/a//b.txt"; diff_file "a/"; diff_file "///" ]
  in
  check "tree empty segments"
    (row_names (F.flatten_file_tree tree)
     = [ ("a", None); ("b.txt", Some 0); ("a", Some 1) ]);
  (* a directory and a file of the same name: directory first *)
  let tree =
    F.build_file_tree [ diff_file "x"; diff_file "x/y.txt" ]
  in
  check "tree directory before same-name file"
    (row_names (F.flatten_file_tree tree)
     = [ ("x", None); ("y.txt", Some 1); ("x", Some 0) ]);
  (* duplicate file paths keep both nodes, id order *)
  let tree =
    F.build_file_tree [ diff_file "a.txt"; diff_file "a.txt" ]
  in
  check "tree duplicates"
    (row_names (F.flatten_file_tree tree)
     = [ ("a.txt", Some 0); ("a.txt", Some 1) ]);
  (* flatten: the expanded set is read on the collapsed chain
     head, not its last directory *)
  let tree = F.build_file_tree [ diff_file "a/b/c.txt" ] in
  let head = (List.hd (F.flatten_file_tree tree)).row_id in
  check "flatten chain head expanded"
    (row_names (F.flatten_file_tree ~expanded:[ head ] tree)
     = [ ("a/b", None); ("c.txt", Some 0) ]);
  check "flatten chain head collapsed"
    (row_names (F.flatten_file_tree ~expanded:[] tree)
     = [ ("a/b", None) ]);
  (* toggle: a file row or an out-of-range id changes nothing *)
  let file_id =
    (List.find
       (fun (row : F.tree_row) -> row.row_kind = `File)
       (F.flatten_file_tree tree))
      .row_id
  in
  check "toggle file inert" (F.toggle_directory tree [] (Some file_id) = []);
  check "toggle out of range inert"
    (F.toggle_directory tree [ head ] (Some 999) = [ head ]);
  check "toggle none inert" (F.toggle_directory tree [ head ] None = [ head ]);
  check "toggle directory on/off"
    (F.toggle_directory tree [] (Some head) = [ head ]
    && F.toggle_directory tree [ head ] (Some head) = []);
  (* fileTreeFileSelection: every ancestor directory, no file *)
  let tree = F.build_file_tree [ diff_file "a/b/c.txt"; diff_file "d.txt" ] in
  check "parent directories count"
    (List.length (F.file_parent_directories tree 0) = 2);
  check "parent directories root file"
    (F.file_parent_directories tree 1 = []);
  check "parent directories unknown"
    (F.file_parent_directories tree 99 = []);
  (* singlePatchFileIndex / showDiffViewerFileTree *)
  check "single patch precedence"
    (F.single_patch_file_index (Some 1) (Some 2) (Some 3) = Some 1
    && F.single_patch_file_index None (Some 2) (Some 3) = Some 2
    && F.single_patch_file_index None None (Some 3) = Some 3
    && F.single_patch_file_index None None None = None);
  check "show file tree"
    (F.show_file_tree true 1 && not (F.show_file_tree true 0)
    && not (F.show_file_tree false 3))

(* --- sidebar labels / gates --- *)

let () =
  (* mcp.tsx Switch fallback: an unknown status reads raw *)
  check "mcp other label"
    (Tui_sidebar.mcp_status_label (Tui_sidebar.Other_mcp "starting")
     = "starting");
  check "mcp known labels"
    (Tui_sidebar.mcp_status_label Tui_sidebar.Connected = "Connected"
    && Tui_sidebar.mcp_status_label Tui_sidebar.Pending_mcp = "Connecting"
    && Tui_sidebar.mcp_status_label Tui_sidebar.Failed = "Error"
    && Tui_sidebar.mcp_status_label Tui_sidebar.Disabled = "Disabled"
    && Tui_sidebar.mcp_status_label Tui_sidebar.Needs_auth = "Sign in");
  (* util/todo.ts todoMarker *)
  check "todo markers"
    (Tui_sidebar.todo_marker Tui_sidebar.Completed = "[✓]"
    && Tui_sidebar.todo_marker Tui_sidebar.In_progress = "[•]"
    && Tui_sidebar.todo_marker Tui_sidebar.Cancelled = "[-]"
    && Tui_sidebar.todo_marker Tui_sidebar.Pending = "[ ]");
  (* util/connected-provider.ts: a connection counts, a
     non-deprecated non-opencode model counts, the keyless
     catalog and deprecated rows alone do not *)
  check "connected by connection"
    (Tui_sidebar.has_connected_provider ~connections:[ 0; 2 ] []);
  check "connected by model"
    (Tui_sidebar.has_connected_provider ~connections:[ 0 ]
       [ ("anthropic", false) ]);
  check "not connected keyless only"
    (not
       (Tui_sidebar.has_connected_provider ~connections:[]
          [ ("opencode", false) ]));
  check "not connected deprecated only"
    (not
       (Tui_sidebar.has_connected_provider ~connections:[ 0 ]
          [ ("anthropic", true) ]));
  check "group thousands"
    (Tui_sidebar.group_thousands 0 = "0"
    && Tui_sidebar.group_thousands 999 = "999"
    && Tui_sidebar.group_thousands 1234567 = "1,234,567"
    && Tui_sidebar.group_thousands (-1234) = "-1,234")

(* --- question tool (core/tool/plugin/question.ts) --- *)

let () =
  let prompt multiple : Tool_task.Question.prompt =
    {
      question = "Pick?";
      header = "Pick";
      options = [ { label = "A"; description = "first" } ];
      multiple;
    }
  in
  (* toField: only multiple === true is a multiselect *)
  check "question field single"
    ((Tool_task.Question.to_field (prompt None) 0).type_ = "string");
  check "question field multiple false"
    ((Tool_task.Question.to_field (prompt (Some false)) 1).type_ = "string");
  let field = Tool_task.Question.to_field (prompt (Some true)) 2 in
  check "question field multiselect"
    (field.type_ = "multiselect" && field.key = "q2" && field.custom
    && field.title = "Pick" && field.description = "Pick?"
    && field.options = [ ("A", "A", "first") ]);
  (* toModelContent: missing/empty answers read Unanswered,
     several answers join with ", " *)
  check "question content unanswered"
    (Tool_task.Question.to_model_content [ prompt None ] []
     = "User has answered your questions: \"Pick?\"=\"Unanswered\". You \
        can now continue with the user's answers in mind.");
  check "question content joined"
    (Tool_task.Question.to_model_content [ prompt None; prompt None ]
       [ [ "A"; "B" ]; [] ]
     = "User has answered your questions: \"Pick?\"=\"A, B\", \
        \"Pick?\"=\"Unanswered\". You can now continue with the user's \
        answers in mind.");
  check "question permission request"
    (Tool_task.Question.permission_request.action = "question"
    && Tool_task.Question.permission_request.resources = [ "*" ])

let () = print_endline "par713 ok"

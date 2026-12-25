(* par554: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, prompt/{attachment,
   codec,content,display,directory-completion,
   directory-recents,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   feature-plugins/{home,prompt}/footer.tsx,
   feature-plugins/prompt/{btw,goal}.tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   scripts-tab,terminals-tab}.tsx/ts, dialog-stash.tsx,
   dialog-image-preview.tsx, component/logo.tsx).

   Gap fixed: a staged home submit never painted the
   "Submitting prompt" progress. prompt/move.tsx startSubmit
   relabels a live progress to "Submitting prompt" (creating
   stays on, so the dots keep cycling), and
   component/prompt/index.tsx submitInner calls it in the shell
   and ordinary-prompt branches only -- the server-command
   branch keeps "Creating session" until finishSubmit clears
   it, and with no progress (existing-directory destination)
   startSubmit is a no-op. Worktree.move_progress_submitting
   existed but nothing used it; the wiring now paints that
   frame between "Creating session" and the replay. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par554: " ^ name)

let contains needle lines =
  List.exists
    (fun line ->
      let n = String.length needle and m = String.length line in
      let rec go i =
        i + n <= m && (String.sub line i n = needle || go (i + 1))
      in
      go 0)
    lines

let state_of session =
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~directory:session.Session.location.directory ~color_enabled:false
      session
  in
  Tui_app.create ~width:120 ~height:36 tui

let lines state =
  Tui_app.render_lines ~color:false ~width:(Tui_app.width state)
    ~height:(Tui_app.height state) state

let entry ?(mode = Tui_input.Normal) ?(pasted = []) text : Tui_input.history_entry =
  { text; mode; pasted; mentions = []; files = []; raw = None }

let staged ?delivery entry : Tui_app.staged_submit =
  {
    staged_selection = Worktree.New "feat";
    staged_entry = entry;
    staged_history_before = [];
    staged_delivery = Option.value delivery ~default:`Steer;
  }

(* A fresh session mid staged submit: "Creating session" live,
   dots cycling from the creation start, and a server command
   (/review, queueable) in the catalog. *)
let fresh_state () =
  let session = Session.create_new () in
  Session.add_user session "hi";
  let state = state_of session in
  let server_command =
    Tui_input.completion_option ~queueable:true ~kind:Tui_input.OCommand
      ~display:"/review" "review"
  in
  {
    state with
    Tui_app.move_destination = Some (Worktree.New "feat");
    move_progress = Some Worktree.move_progress_creating_session;
    move_progress_since = Some (Unix.gettimeofday () -. 1.5);
    candidates =
      { state.Tui_app.candidates with commands = [ server_command ] };
  }

let () =
  let state = fresh_state () in
  let since = state.Tui_app.move_progress_since in
  (* ordinary prompt: startSubmit relabels, dots keep cycling *)
  let started = Tui_app.staged_submit_start state (staged (entry "hello")) in
  check "normal submitting"
    (started.Tui_app.move_progress = Some Worktree.move_progress_submitting);
  check "normal dots continue" (started.Tui_app.move_progress_since = since);
  check "footer submitting dots"
    (contains "Submitting prompt." (lines started));
  check "footer submitting not reset"
    (not (contains "Submitting prompt.." (lines started)));
  (* shell branch calls startSubmit too, even for command text *)
  let shell =
    Tui_app.staged_submit_start state
      (staged (entry ~mode:Tui_input.Shell "/review"))
  in
  check "shell submitting"
    (shell.Tui_app.move_progress = Some Worktree.move_progress_submitting);
  (* queue delivery takes the same ordinary branch *)
  let queued =
    Tui_app.staged_submit_start state
      (staged ~delivery:`Queue (entry "later"))
  in
  check "queue submitting"
    (queued.Tui_app.move_progress = Some Worktree.move_progress_submitting);
  (* server command branch never calls startSubmit *)
  let command =
    Tui_app.staged_submit_start state (staged (entry "/review HEAD"))
  in
  check "server command keeps creating"
    (command.Tui_app.move_progress
    = Some Worktree.move_progress_creating_session);
  check "server command footer"
    (contains "Creating session." (lines command));
  (* an unknown slash name is an ordinary prompt *)
  let unknown =
    Tui_app.staged_submit_start state (staged (entry "/nope arg"))
  in
  check "unknown slash submitting"
    (unknown.Tui_app.move_progress = Some Worktree.move_progress_submitting);
  (* a leading space makes it an ordinary prompt, not a command *)
  let spaced =
    Tui_app.staged_submit_start state (staged (entry " /review"))
  in
  check "spaced slash submitting"
    (spaced.Tui_app.move_progress = Some Worktree.move_progress_submitting);
  (* inputText is the pasted-expanded text: a folded chip that
     expands to a server command keeps "Creating session" *)
  let folded =
    entry "[Pasted ~1 lines] "
      ~pasted:
        [
          {
            Tui_input.text = "/review HEAD";
            label = "[Pasted ~1 lines]";
            start = 0;
            stop = 17;
          };
        ]
  in
  let folded_started = Tui_app.staged_submit_start state (staged folded) in
  check "folded server command keeps creating"
    (folded_started.Tui_app.move_progress
    = Some Worktree.move_progress_creating_session);
  (* no live progress: startSubmit is a no-op *)
  let idle = { state with Tui_app.move_progress = None } in
  let idle_started = Tui_app.staged_submit_start idle (staged (entry "hi")) in
  check "no progress no-op" (idle_started.Tui_app.move_progress = None);
  (* finishSubmit (the replay) clears label and destination *)
  let done_state, _action =
    Tui_app.complete_staged_submit started (staged (entry "hello"))
  in
  check "complete clears progress" (done_state.Tui_app.move_progress = None);
  check "complete clears destination"
    (done_state.Tui_app.move_destination = None)

(* --- pins: composer tab order / busy tab (composer/tabs.ts:
   subagents, shell, scripts, terminals registered in that
   order; busyTab subagents > scripts > shell > subagents) --- *)

let () =
  check "tab order"
    (Tui_sidebar.composer_tab_order
    = [
        Tui_sidebar.Subagents;
        Tui_sidebar.Shell;
        Tui_sidebar.Jobs;
        Tui_sidebar.Terminals;
      ]);
  check "busy subagents first"
    (Tui_sidebar.busy_tab ~scripts:1 ~images:0 ~videos:0 ~subagents:1
       ~shells:1
    = Tui_sidebar.Subagents);
  check "busy scripts before shell"
    (Tui_sidebar.busy_tab ~scripts:1 ~images:0 ~videos:0 ~subagents:0
       ~shells:1
    = Tui_sidebar.Jobs);
  check "busy shell"
    (Tui_sidebar.busy_tab ~scripts:0 ~images:0 ~videos:0 ~subagents:0
       ~shells:2
    = Tui_sidebar.Shell);
  check "busy idle subagents"
    (Tui_sidebar.busy_tab ~scripts:0 ~images:0 ~videos:0 ~subagents:0
       ~shells:0
    = Tui_sidebar.Subagents)

(* --- pins: home placeholders (routes/home.tsx lists;
   placeholderText shell/normal forms and width truncation) --- *)

let () =
  let session = Session.create_new () in
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~color_enabled:false session
  in
  let normal = { tui with Tui.placeholder_index = 1 } in
  check "placeholder normal"
    (Tui.placeholder_text normal
    = "Ask anything… \"What is the tech stack of this project?\"");
  let shell = { normal with Tui.mode = Tui.Shell; placeholder_index = 2 } in
  check "placeholder shell"
    (Tui.placeholder_text shell = "Run a command… \"pwd\"");
  check "placeholder narrow truncates"
    (Tui.text_width (Tui.placeholder_visible ~terminal_width:30 normal)
    <= 25);
  check "placeholder wide caps at 75-5"
    (Tui.text_width (Tui.placeholder_visible ~terminal_width:200 normal)
    <= 70)

let () = print_endline "par554 ok"

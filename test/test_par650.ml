(* par650: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/footer}.tsx,
   component/prompt/{index,autocomplete,metadata,draft-stash,
   local-attachment}.tsx/ts, component/dialog-stash.tsx,
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,
   part,reference-completion,restore,stash,traits}.ts/tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   scripts-tab,terminals-tab}.tsx/ts, cli-rs prompt tests
   clearing_a_recalled_entry_drops_the_draft_so_down_stays_empty
   and down_past_the_newest_entry_restores_the_draft_text_and_
   shell_mode).

   No provable new 1:1 gap found in this lane (par642/par646 had
   just rescanned the same surfaces; the editor-context subsystem
   and the composer draft media strip remain the known gaps
   recorded earlier, not new findings).  This test pins edge
   semantics probed in this lane; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par650: " ^ name)

let contains haystack needle =
  let h = String.length haystack and n = String.length needle in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  n = 0 || go 0

let step state key = fst (Tui_input.step state key)

let entry ?(mode = Tui_input.Normal) text : Tui_input.history_entry =
  { text; mode; pasted = []; mentions = []; files = []; raw = None }

(* --- prompt/history.tsx + prompt.clear (cli-rs prompt.rs) --- *)

let () =
  (* Clearing a recalled entry drops the saved draft too
     (clearPrompt -> resetComposer -> history.reset), so Down
     afterwards stays empty instead of resurrecting the draft
     the user had typed before recalling. *)
  let state =
    {
      (Tui_input.of_text "unsent") with
      history = [ entry "previous" ];
      cursor = 0;
    }
  in
  let state = step state Tui_input.Up in
  check "recall shows previous" (state.text = "previous");
  check "draft saved on recall"
    (match state.draft with
     | Some draft -> draft.text = "unsent"
     | None -> false);
  let state = step state Tui_input.Ctrl_c in
  check "clear recalled empties" (state.text = "");
  check "clear recalled drops draft"
    (state.draft = None && state.history_index = 0);
  let state = step { state with cursor = 0 } Tui_input.Down in
  check "down after clear stays empty" (state.text = "");
  (* Down past the newest entry restores the draft's text and
     its shell mode, not just the text. *)
  let state =
    {
      (Tui_input.of_text "ls -la") with
      mode = Tui_input.Shell;
      history = [ entry "previous" ];
      cursor = 0;
    }
  in
  let state = step state Tui_input.Up in
  check "recall from shell draft"
    (state.text = "previous" && state.mode = Tui_input.Normal);
  let state = step { state with cursor = String.length state.text } Tui_input.Down in
  check "down restores shell draft"
    (state.text = "ls -la" && state.mode = Tui_input.Shell);
  (* A recalled shell entry likewise restores shell mode, and
     clearing it stays in shell (prompt.clear keeps the mode;
     only an empty-shell ctrl+c exits). *)
  let state =
    {
      (Tui_input.of_text "draft") with
      history = [ entry ~mode:Tui_input.Shell "git status" ];
      cursor = 0;
    }
  in
  let state = step state Tui_input.Up in
  check "recall shell entry mode"
    (state.text = "git status" && state.mode = Tui_input.Shell);
  let state = step state Tui_input.Ctrl_c in
  check "clear recalled shell stays shell"
    (state.text = "" && state.mode = Tui_input.Shell
    && state.draft = None)

(* --- component/prompt/autocomplete.tsx onInput hide/reopen --- *)

let () =
  let candidates =
    {
      Tui_input.no_candidates with
      agents =
        [
          Tui_input.completion_option ~kind:Tui_input.OAgent
            ~display:"@explore" "explore";
        ];
      commands =
        [
          Tui_input.completion_option ~kind:Tui_input.OCommand
            ~display:"/models" "models";
        ];
    }
  in
  let mode_of state =
    match state.Tui_input.autocomplete with
    | Some ac -> Some ac.mode
    | None -> None
  in
  (* Whitespace between trigger and cursor hides the popup; the
     same onInput does not re-run trigger detection, but deleting
     the space reopens it (the backspace-reopen comment). *)
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "@ex") candidates
  in
  check "mention popup open" (mode_of state = Some Tui_input.Reference);
  let state =
    Tui_input.refresh_autocomplete
      { state with text = "@ex "; cursor = 4 }
      candidates
  in
  check "space hides mention popup" (mode_of state = None);
  let state =
    Tui_input.refresh_autocomplete
      { state with text = "@ex"; cursor = 3 }
      candidates
  in
  check "deleting space reopens mention popup"
    (mode_of state = Some Tui_input.Reference);
  (* Moving the cursor to/before the trigger hides a command
     popup; moving back past it reopens from the slash at 0. *)
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "/mod") candidates
  in
  check "command popup open" (mode_of state = Some Tui_input.Command);
  let state =
    Tui_input.refresh_autocomplete { state with cursor = 0 } candidates
  in
  check "cursor at trigger hides command popup" (mode_of state = None);
  let state =
    Tui_input.refresh_autocomplete { state with cursor = 4 } candidates
  in
  check "cursor back reopens command popup"
    (mode_of state = Some Tui_input.Command);
  (* A slash that is not at offset 0 never opens command
     completion (slash === 0 gate), and a mention trigger needs
     whitespace (or start) before the @. *)
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "hi /mod") candidates
  in
  check "mid-text slash opens nothing" (mode_of state = None);
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "a@ex") candidates
  in
  check "glued mention opens nothing" (mode_of state = None);
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text "hi @ex") candidates
  in
  check "spaced mention opens" (mode_of state = Some Tui_input.Reference)

(* --- feature-plugins/home/footer.tsx visibility thresholds --- *)

let () =
  let session =
    Session.create_new
      ~location:{ Session.directory = "/tmp/proj"; workspaceID = None }
      ()
  in
  let tui =
    Tui.create ~agent:"build" ~directory:"/tmp/proj"
      ~color_enabled:false session
  in
  let mcp : Tui_dialogs.mcp_server =
    {
      name = "srv";
      status = "connected";
      error = None;
      integration_id = None;
    }
  in
  let render ~width ~height =
    let state =
      Tui_app.create ~width ~height ~mcp_servers:[ mcp ]
        ~plugin_failed:2 tui
    in
    Tui_app.render_lines ~color:false ~width ~height state
    |> String.concat "\n"
  in
  (* homeFooterVisibility: /mcps and the version at width >= 64,
     /plugins only at width >= 80; the segments themselves show
     whenever their counts are non-zero. *)
  let at63 = render ~width:63 ~height:40 in
  check "home footer segments at 63"
    (contains at63 "1 MCP" && contains at63 "2 plugins failed");
  check "home footer no commands at 63"
    (not (contains at63 "/mcps") && not (contains at63 "/plugins"));
  let at64 = render ~width:64 ~height:40 in
  check "home footer mcps command at 64" (contains at64 "/mcps");
  check "home footer no plugins command at 64"
    (not (contains at64 "/plugins"));
  let at79 = render ~width:79 ~height:40 in
  check "home footer no plugins command at 79"
    (not (contains at79 "/plugins"));
  let at80 = render ~width:80 ~height:40 in
  check "home footer plugins command at 80" (contains at80 "/plugins");
  (* The whole footer row hides under height 14 or width 44. *)
  check "home footer hidden at height 13"
    (not (contains (render ~width:80 ~height:13) "1 MCP"));
  check "home footer shown at height 14"
    (contains (render ~width:80 ~height:14) "1 MCP");
  check "home footer hidden at width 43"
    (not (contains (render ~width:43 ~height:40) "1 MCP"));
  check "home footer shown at width 44"
    (contains (render ~width:44 ~height:40) "1 MCP");
  print_endline "par650 ok"

(* par522: composer/home rescan vs opencode v2.6.6 (original
   read as text only, never compiled or run: TS routes/home.tsx,
   routes/session/composer/{index,tabs,subagents-tab,shell-tab,
   scripts-tab,terminals-tab}.tsx/ts, component/prompt/{index,
   autocomplete,metadata,draft-stash,local-attachment}.tsx/ts,
   prompt/{history,mention,attachment,directory-completion,
   frecency}.ts(x), feature-plugins/{home,prompt}/footer.tsx).

   Gap fixed: composer/index.tsx switchTab reads
   list.findIndex(active); a stale active tab that unregistered
   before pick() reruns gives index -1, so left lands on the
   second-to-last tab and right on the first.  step_composer
   defaulted the missing index to 0, stepping from the first tab
   instead.  The rest pins edge semantics probed in this lane:
   composer tab movement/close, history move/append, restored
   append/remove, clear retention, paste folding, autocomplete
   refresh/select/expand/destructive, metadata shedding,
   placeholder truncation, directory search/recents, attachment
   labels, pasted-filepath parsing, frecency decay, history
   parsing and editor mention realignment. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par522: " ^ name)

let repeat s n = String.concat "" (List.init n (fun _ -> s))

let entry ?(mode = Tui_input.Normal) ?(pasted = []) ?(mentions = [])
    ?(files = []) text : Tui_input.history_entry =
  { text; mode; pasted; mentions; files; raw = None }

let mention kind name start stop text : Tui_input.mention =
  { kind; name; start; stop; text; path = None }

let option ?(aliases = []) ?(kind = Tui_input.OCommand) ?description
    ?(is_directory = false) ?(queueable = false) ?(takes_arguments = false)
    ?server_path display value =
  Tui_input.completion_option ~aliases ~kind ?description ~is_directory
    ~queueable ~takes_arguments ?server_path ~display value

let with_ac state mode index query options selected confirming =
  {
    state with
    Tui_input.autocomplete =
      Some
        {
          Tui_input.mode;
          index;
          query;
          options;
          selected;
          failed = false;
          confirming;
        };
  }

let ac_of state =
  match state.Tui_input.autocomplete with
  | Some ac -> ac
  | None -> failwith "par522: expected autocomplete"

let () =
  (* routes/session/composer/index.tsx switchTab: findIndex of a
     stale active tab is -1 (left = second-to-last, right =
     first); a live active wraps; one tab never switches and
     does not mark the tab chosen *)
  let composer =
    Tui_sidebar.create_composer ~open_:true ~color_enabled:false
      ~registered:
        [ Tui_sidebar.Subagents; Tui_sidebar.Shell; Tui_sidebar.Jobs ]
      ~entries:[ (Tui_sidebar.Subagents, [ "a"; "b"; "c" ]) ]
      ()
  in
  let step composer key = fst (Tui_sidebar.step_composer composer key) in
  let stale = { composer with Tui_sidebar.active_tab = Tui_sidebar.Terminals } in
  check "switch left from stale active"
    ((step stale Tui_sidebar.Left).active_tab = Tui_sidebar.Shell);
  check "switch right from stale active"
    ((step stale Tui_sidebar.Right).active_tab = Tui_sidebar.Subagents);
  check "switch marks chosen" (step stale Tui_sidebar.Left).chosen;
  check "switch left wraps"
    ((step composer Tui_sidebar.Left).active_tab = Tui_sidebar.Jobs);
  check "switch right wraps"
    (let jobs = { composer with Tui_sidebar.active_tab = Tui_sidebar.Jobs } in
     (step jobs Tui_sidebar.Right).active_tab = Tui_sidebar.Subagents);
  let single =
    Tui_sidebar.create_composer ~open_:true ~color_enabled:false
      ~registered:[ Tui_sidebar.Shell ] ()
  in
  check "single tab does not switch"
    (let next = step single Tui_sidebar.Right in
     next.active_tab = Tui_sidebar.Shell && not next.chosen);
  (* tabs.ts busyTab priority: subagents, scripts, shell *)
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
       ~shells:1
    = Tui_sidebar.Shell);
  check "busy none defaults subagents"
    (Tui_sidebar.busy_tab ~scripts:0 ~images:0 ~videos:0 ~subagents:0
       ~shells:0
    = Tui_sidebar.Subagents);
  (* subagents/shell/scripts up at the top closes (even with no
     rows), down wraps and is a no-op on an empty list *)
  let empty =
    Tui_sidebar.create_composer ~open_:true ~color_enabled:false
      ~registered:[ Tui_sidebar.Subagents; Tui_sidebar.Shell ]
      ~entries:[ (Tui_sidebar.Subagents, []) ] ()
  in
  check "up at top closes empty"
    (let next, action = Tui_sidebar.step_composer empty Tui_sidebar.Up in
     (not next.open_) && action = Tui_sidebar.Close_composer);
  check "down empty is no-op"
    (let next, action = Tui_sidebar.step_composer empty Tui_sidebar.Down in
     next.open_ && next.selected = 0
     && action = Tui_sidebar.Composer_continue);
  check "down wraps"
    ((step { composer with Tui_sidebar.selected = 2 } Tui_sidebar.Down)
       .selected
    = 0);
  check "up steps"
    ((step { composer with Tui_sidebar.selected = 2 } Tui_sidebar.Up)
       .selected
    = 1);
  (* ctrl+a toggles only the subagents filter *)
  let shell_tab = { composer with Tui_sidebar.active_tab = Tui_sidebar.Shell } in
  check "ctrl+a off subagents is no-op"
    ((step shell_tab Tui_sidebar.Ctrl_a).subagents_active
    = composer.subagents_active);
  check "ctrl+a toggles subagents filter"
    ((step composer Tui_sidebar.Ctrl_a).subagents_active
    <> composer.subagents_active);
  check "return on jobs selects entry"
    (snd
       (Tui_sidebar.step_composer
          {
            composer with
            Tui_sidebar.active_tab = Tui_sidebar.Jobs;
            entries = [ (Tui_sidebar.Jobs, [ "script" ]) ];
          }
          Tui_sidebar.Return)
    = Tui_sidebar.Select_entry (Tui_sidebar.Jobs, 0));
  check "ctrl+d empty is no-op"
    (snd (Tui_sidebar.step_composer empty Tui_sidebar.Ctrl_d)
    = Tui_sidebar.Composer_continue);

  (* prompt/history.tsx usePromptHistory.move: draft is captured
     leaving index 0 and restored once; an edited shown entry
     refuses both directions, but an empty input bypasses the
     guard; a stale index past the oldest steps back into range
     only from an empty prompt *)
  let history = [ entry "a"; entry "b" ] in
  let state =
    { (Tui_input.of_text ~history "draft") with Tui_input.history_index = 0 }
  in
  let moved direction state =
    match Tui_input.history_move state direction with
    | Some (entry, state) -> (entry.Tui_input.text, state)
    | None -> failwith "par522: history move"
  in
  let text, state = moved (-1) state in
  check "history newest" (text = "b" && state.history_index = -1);
  let text, state = moved (-1) { state with Tui_input.text = "b" } in
  check "history oldest" (text = "a" && state.history_index = -2);
  check "history past oldest refuses"
    (Tui_input.history_move { state with Tui_input.text = "a" } (-1) = None);
  let text, state = moved 1 { state with Tui_input.text = "a" } in
  check "history back to newest" (text = "b");
  let text, state = moved 1 { state with Tui_input.text = "b" } in
  check "history draft restored"
    (text = "draft" && state.history_index = 0 && state.draft = None);
  check "history past draft refuses" (Tui_input.history_move state 1 = None);
  let showing =
    {
      (Tui_input.of_text ~history "edited") with
      Tui_input.history_index = -1;
      draft = Some (entry "draft");
    }
  in
  check "history edited refuses older"
    (Tui_input.history_move showing (-1) = None);
  check "history edited refuses newer"
    (Tui_input.history_move showing 1 = None);
  let text, _ = moved (-1) { showing with Tui_input.text = "" } in
  check "history empty input bypasses guard" (text = "a");
  let stale =
    { showing with Tui_input.text = ""; history_index = -3 }
  in
  let text, state = moved 1 stale in
  check "history stale index steps back"
    (text = "a" && state.history_index = -2);
  check "history stale index edited refuses"
    (Tui_input.history_move { stale with Tui_input.text = "x" } 1 = None);
  (* append: a consecutive duplicate records nothing but still
     resets navigation; the list caps at 50, oldest out *)
  let dup =
    Tui_input.append_history
      {
        (Tui_input.of_text ~history:[ entry "x" ] "x") with
        Tui_input.history_index = -1;
        draft = Some (entry "draft");
      }
      (entry "x")
  in
  check "history duplicate resets"
    (List.length dup.history = 1 && dup.history_index = 0
   && dup.draft = None);
  let many = List.init 50 (fun i -> entry (string_of_int i)) in
  let capped =
    Tui_input.append_history (Tui_input.of_text ~history:many "") (entry "new")
  in
  check "history caps at 50"
    (List.length capped.history = 50
    && (List.hd capped.history).text = "1"
    && (List.hd (List.rev capped.history)).text = "new");

  (* history.tsx appendPrompt + draft-stash appendToSessionPrompt:
     separator only behind a non-empty draft, chips shift by the
     offset, mode returns to normal, the append is recorded for
     redo unless redoable is false or the restored text is empty *)
  let restored =
    entry
      ~mentions:[ mention Tui_input.Agent "agent" 0 6 "@agent" ]
      "restored"
  in
  let appended =
    Tui_input.append_entry
      { (Tui_input.of_text "hi") with Tui_input.mode = Tui_input.Shell }
      restored
  in
  check "append separator and mode"
    (appended.text = "hi\n\nrestored" && appended.mode = Tui_input.Normal
   && appended.cursor = String.length appended.text);
  check "append shifts chips"
    (match appended.mentions with
     | [ m ] -> m.start = 4 && m.stop = 10
     | _ -> false);
  check "append records redo" (appended.restored = [ ("restored", 4) ]);
  let appended = Tui_input.append_entry (Tui_input.of_text "") restored in
  check "append to empty draft"
    (appended.text = "restored" && appended.restored = [ ("restored", 0) ]);
  let appended = Tui_input.append_entry (Tui_input.of_text "hi") (entry "") in
  check "append empty restored keeps separator"
    (appended.text = "hi\n\n" && appended.restored = []);
  let appended =
    Tui_input.append_entry ~redoable:false (Tui_input.of_text "hi") restored
  in
  check "append not redoable records nothing" (appended.restored = []);

  (* history.tsx removePrompt: the blank separator goes with the
     segment, a joiner appears only between two non-newline
     boundaries, overlapping chips drop and later chips shift *)
  let remove text at segment =
    (Tui_input.remove_restored_at (Tui_input.of_text text) segment at).text
  in
  check "remove with separator" (remove "a\n\nSEG\nb" 3 "SEG" = "a\nb");
  check "remove joins boundaries" (remove "a SEG b" 2 "SEG" = "a \n\n b");
  check "remove newline boundaries need no joiner"
    (remove "a\nSEG\nb" 2 "SEG" = "a\n\nb");
  check "remove edited segment is no-op"
    (remove "a\n\nSEX" 3 "SEG" = "a\n\nSEX");
  let chip_state =
    {
      (Tui_input.of_text "x\n\nSEG @a") with
      Tui_input.mentions =
        [
          mention Tui_input.Agent "in" 3 6 "@in";
          mention Tui_input.Agent "a" 7 9 "@a";
          mention Tui_input.Skill "free" 0 0 "";
        ];
    }
  in
  let removed = Tui_input.remove_restored_at chip_state "SEG" 3 in
  check "remove drops overlapping chip shifts later"
    (removed.text = "x\n\n @a"
    &&
    match removed.mentions with
    | [ later; free ] ->
        later.name = "a" && later.start = 4 && later.stop = 6
        && free.name = "free"
    | _ -> false);
  let cleared =
    Tui_input.clear_restored
      {
        (Tui_input.of_text "x\n\none\n\ntwo") with
        Tui_input.restored = [ ("one", 3); ("two", 8) ];
      }
  in
  check "clear restored newest first"
    (cleared.text = "x" && cleared.restored = []);

  (* prompt/index.tsx clearPrompt retention: 20 trimmed UTF-16
     units, pasted, files or agents retain; a skill-only mention
     does not, and the mode survives the clear *)
  let cleared state = Tui_input.clear_prompt state in
  check "clear short draft not retained"
    ((cleared (Tui_input.of_text (repeat "a" 19))).history = []);
  check "clear 20 chars retained"
    (List.length (cleared (Tui_input.of_text (repeat "a" 20))).history = 1);
  check "clear astral counts utf16"
    (List.length
       (cleared (Tui_input.of_text (repeat "\u{1f600}" 10))).history
    = 1
    && (cleared (Tui_input.of_text (repeat "\u{1f600}" 9 ^ "a"))).history
       = []);
  let skill_only =
    {
      (Tui_input.of_text "@s ") with
      Tui_input.mentions = [ mention Tui_input.Skill "s" 0 2 "@s" ];
      mode = Tui_input.Shell;
    }
  in
  check "clear skill only not retained mode kept"
    (let next = cleared skill_only in
     next.history = [] && next.text = "" && next.mode = Tui_input.Shell);
  let agent_only =
    {
      (Tui_input.of_text "@a ") with
      Tui_input.mentions = [ mention Tui_input.Agent "a" 0 2 "@a" ];
    }
  in
  check "clear agent retained"
    (List.length (cleared agent_only).history = 1);

  (* prompt/index.tsx pasteInputText folding: >= 3 trimmed lines
     or > 150 trimmed UTF-16 units folds, small pastes insert
     verbatim (untrimmed), paste=full never folds, and re-pasting
     the same folded text beside its chip expands it *)
  let pasted state text = Tui_input.paste state text in
  check "paste 150 chars verbatim"
    (let next = pasted (Tui_input.of_text "") (repeat "a" 150) in
     next.text = repeat "a" 150 && next.pasted = []);
  check "paste 151 chars folds"
    (let next = pasted (Tui_input.of_text "") (repeat "a" 151) in
     next.text = "[Pasted ~1 lines] " && List.length next.pasted = 1);
  check "paste two lines verbatim"
    ((pasted (Tui_input.of_text "") "a\nb").pasted = []);
  check "paste three lines folds trimmed"
    (let next = pasted (Tui_input.of_text "") "  a\nb\nc  " in
     next.text = "[Pasted ~3 lines] "
     &&
     match next.pasted with
     | [ p ] -> p.text = "a\nb\nc"
     | _ -> false);
  check "paste small untrimmed"
    ((pasted (Tui_input.of_text "") "  hi  ").text = "  hi  ");
  check "paste full never folds"
    (let state = Tui_input.of_text ~paste_full:true "" in
     (pasted state (repeat "a" 151)).pasted = []);
  let chip =
    {
      (Tui_input.of_text "[Pasted ~3 lines] ") with
      Tui_input.pasted =
        [
          {
            Tui_input.text = "a\nb\nc";
            label = "[Pasted ~3 lines]";
            start = 0;
            stop = 17;
          };
        ];
    }
  in
  check "paste same beside chip expands"
    ((pasted chip "a\nb\nc").text = "a\nb\nc ");
  check "paste different beside chip folds again"
    (List.length (pasted chip "x\ny\nz").pasted = 2);

  (* autocomplete.tsx onInput: a slash away from offset 0 opens
     nothing, a visible popup survives a second @ but hides on
     whitespace, /cd argument completion wins over the visible
     rule and keeps the whole argument as its query *)
  let candidates =
    {
      Tui_input.no_candidates with
      skills = [ option ~kind:Tui_input.OSkill "@skill" "skill" ];
      commands =
        List.init 12 (fun i ->
            let name = Printf.sprintf "cmd%02d" i in
            option ("/" ^ name) name);
      references =
        [
          option ~kind:Tui_input.OReference ~is_directory:true "@alias"
            "alias";
          option ~kind:Tui_input.OReference ~is_directory:true "@alias"
            "alias";
          option ~kind:Tui_input.OReference ~is_directory:true "@a" "a";
          option ~kind:Tui_input.OReference ~is_directory:true "@a/b" "a/b";
        ];
      files =
        [
          option ~kind:Tui_input.OReference "@a/b/c.ts" "a/b/c.ts";
          option ~kind:Tui_input.OReference "@a/other.ts" "a/other.ts";
        ];
    }
  in
  let refresh text =
    Tui_input.refresh_autocomplete (Tui_input.of_text text) candidates
  in
  check "slash away from start opens nothing"
    ((refresh "x /cmd").autocomplete = None);
  check "mention opens reference"
    (let ac = ac_of (refresh "x @ab") in
     ac.mode = Tui_input.Reference && ac.index = 2 && ac.query = "ab");
  check "empty command search uncapped"
    (List.length (ac_of (refresh "/")).options = 12);
  check "exact reference duplicates both list"
    (List.length (ac_of (refresh "@alias")).options = 2);
  check "nested reference longest alias wins"
    (match (ac_of (refresh "@a/b/c")).options with
     | [ opt ] -> opt.value = "a/b/c.ts"
     | _ -> false);
  let visible =
    with_ac (Tui_input.of_text "@a@b") Tui_input.Reference 0 "a"
      [ option ~kind:Tui_input.OFile "@a.ts" "a.ts" ]
      0 None
  in
  check "visible popup survives second mention"
    (let ac =
       ac_of (Tui_input.refresh_autocomplete visible candidates)
     in
     ac.mode = Tui_input.Reference && ac.query = "a@b");
  let visible =
    with_ac (Tui_input.of_text "@a b") Tui_input.Reference 0 "a"
      [ option ~kind:Tui_input.OFile "@a.ts" "a.ts" ]
      0 None
  in
  check "visible popup hides on whitespace"
    ((Tui_input.refresh_autocomplete visible candidates).autocomplete
    = None);
  check "cd argument keeps whole query"
    (let ac = ac_of (refresh "/cd a b") in
     ac.mode = Tui_input.Directory && ac.index = 4 && ac.query = "a b");

  (* autocomplete.tsx select/insertPart: an attached skill
     returns before inserting (typed query stays, popup closes),
     an agent pushes again, a queueable or argument command
     inserts "/name " keeping the suffix, a plain command runs
     after its token is deleted *)
  let select state = Tui_input.autocomplete_select state in
  let skill_state =
    with_ac
      {
        (Tui_input.of_text "@s") with
        Tui_input.mentions = [ mention Tui_input.Skill "s" 0 2 "@s" ];
      }
      Tui_input.Reference 0 "s"
      [ option ~kind:Tui_input.OSkill "@s" "s" ]
      0 None
  in
  check "select attached skill keeps query"
    (let next, _ = select skill_state in
     next.text = "@s" && next.autocomplete = None
     && next.dismissed = Some "@s" && List.length next.mentions = 1);
  let agent_state =
    with_ac
      {
        (Tui_input.of_text "@a @a") with
        Tui_input.mentions = [ mention Tui_input.Agent "a" 0 2 "@a" ];
      }
      Tui_input.Reference 3 "a"
      [ option ~kind:Tui_input.OAgent "@a" "a" ]
      0 None
  in
  check "select agent pushes again"
    (let next, _ = select agent_state in
     next.text = "@a @a " && List.length next.mentions = 2);
  let command_state opt =
    with_ac (Tui_input.of_text "/cmd tail") Tui_input.Command 0 "cmd"
      [ opt ] 0 None
  in
  check "select queueable command inserts slash"
    (let next, _ =
       select
         {
           (command_state (option ~queueable:true "/cmd" "cmd")) with
           Tui_input.cursor = 4;
         }
     in
     next.text = "/cmd  tail");
  check "select plain command deletes token and runs"
    (let next, action =
       select
         {
           (command_state (option "/cmd" "cmd")) with
           Tui_input.cursor = 4;
         }
     in
     next.text = " tail" && action = Tui_input.Run_command "cmd");
  (* expandDirectory: a reference value ending in a backslash
     trades it for "/", a directory value is trimEnd-ed first *)
  let expand state = fst (Tui_input.autocomplete_complete state) in
  check "expand reference backslash"
    ((expand
        (with_ac (Tui_input.of_text "@di") Tui_input.Reference 0 "di"
           [
             option ~kind:Tui_input.OFile ~is_directory:true "@dir\\"
               "dir\\";
           ]
           0 None))
       .text
    = "@dir/");
  check "expand directory trims trailing space"
    ((expand
        (with_ac (Tui_input.of_text "/cd di") Tui_input.Directory 4 "di"
           [ option ~kind:Tui_input.OFile ~is_directory:true "dir " "dir " ]
           0 None))
       .text
    = "/cd dir/");
  (* triggerDestructive: first ctrl+d arms, second removes and
     clamps the selection to the shrunk list *)
  let recent =
    option ~kind:Tui_input.OFile ~is_directory:true ~description:"recent"
      ~server_path:"/tmp/x" "~/x" "~/x"
  in
  let destructive =
    with_ac (Tui_input.of_text "/cd ") Tui_input.Directory 4 ""
      [ recent; option ~kind:Tui_input.OFile ~is_directory:true "y/" "y/" ]
      0 None
  in
  let armed, action = Tui_input.autocomplete_destructive destructive in
  check "destructive first press arms"
    ((ac_of armed).confirming = Some "/tmp/x"
    && action = Tui_input.Continue);
  let removed, action = Tui_input.autocomplete_destructive armed in
  check "destructive second press removes"
    (List.length (ac_of removed).options = 1
    && (ac_of removed).confirming = None
    && action = Tui_input.Remove_directory_recent "/tmp/x");

  (* component/prompt/metadata.tsx layout candidates shed auto,
     then provider; variant and limit never shed, the model
     truncates to at least 9 cells *)
  let session = Session.create_new ~title:"par522" () in
  let tui =
    Tui.create ~agent:"build" ~model:"paid" ~provider:"opencode"
      ~model_label:"Paid" ~provider_label:"OpenCode" ~auto:true
      ~variant:"high" ~limit_label:("10% left", false)
      ~color_enabled:false session
  in
  let layout width =
    Tui.metadata_layout ~width ~terminal_width:80 tui
  in
  check "metadata full row"
    (Tui.metadata_layout_text (layout 80)
    = "Build auto \u{00b7} Paid OpenCode \u{00b7} high  10% left");
  check "metadata sheds auto first"
    (let next = layout 38 in
     (not next.m_auto) && next.m_provider = "OpenCode");
  check "metadata sheds provider second"
    (let next = layout 29 in
     (not next.m_auto) && next.m_provider = "" && next.m_model = "Paid");
  let long =
    Tui.create ~agent:"build" ~model:"paid" ~provider:"opencode"
      ~model_label:"VeryLongModelName" ~provider_label:"OpenCode"
      ~auto:true ~variant:"high" ~limit_label:("10% left", false)
      ~color_enabled:false session
  in
  check "metadata truncates model to nine floor"
    (let next =
       Tui.metadata_layout ~width:28 ~terminal_width:80 long
     in
     next.m_model = "VeryLong\u{2026}"
     && next.m_variant = Some "high"
     && next.m_limit = Some ("10% left", false));
  (* placeholderText width: <44 is width-5, else min(75,
     width-4)-5, takeWidth then trimEnd *)
  let home = { tui with Tui.placeholder_index = 0 } in
  check "placeholder full at 80"
    (Tui.placeholder_visible ~terminal_width:80 home
    = "Ask anything\u{2026} \"Fix a TODO in the codebase\"");
  check "placeholder width 44"
    (Tui.placeholder_visible ~terminal_width:44 home
    = "Ask anything\u{2026} \"Fix a TODO in the co");
  check "placeholder width 43"
    (Tui.placeholder_visible ~terminal_width:43 home
    = "Ask anything\u{2026} \"Fix a TODO in the codeb");

  (* prompt/directory-completion.ts matches/recent/search *)
  check "directory hidden needs query"
    (not (Tui_input.directory_matches ".hidden" "")
    && Tui_input.directory_matches ".hidden" ".");
  check "directory match strips leading separators"
    (Tui_input.directory_matches "\\src" "s"
    && Tui_input.directory_matches "Src" "s"
    && not (Tui_input.directory_matches "src" "src/"));
  check "directory recent home forms"
    (Tui_input.directory_recent_value ~home:"/home/u" "/home/u" = "~"
    && Tui_input.directory_recent_value ~home:"/home/u" "/home/u/src"
       = "~/src"
    && Tui_input.directory_recent_value ~home:"/home/u" "/home/u2"
       = "/home/u2"
    && Tui_input.directory_recent_value ~home:"/" "/src" = "~/src");
  check "directory search tilde slash"
    (Tui_input.directory_search ~root:"/proj" ~home:"/home/u" "~/"
    = ("/home/u", "~/", ""));
  check "directory search tilde name is leaf"
    (Tui_input.directory_search ~root:"/proj" ~home:"/home/u" "~x"
    = ("/proj", "", "~x"));

  (* prompt/attachment.ts label: one past the highest existing
     number of the same kind *)
  let chip label : Tui_input.file_chip =
    {
      uri = "data:image/png;base64,x";
      name = None;
      description = None;
      path = None;
      server = None;
      label;
      start = 0;
      stop = String.length label;
    }
  in
  let chips = [ chip "[Image 2]"; chip "[Image 10]"; chip "[PDF 9]" ] in
  check "label past highest image"
    (Prompt_attach.label_for chips "data:image/png;base64,y"
    = Some "[Image 11]");
  check "label past highest pdf"
    (Prompt_attach.label_for chips "data:application/pdf;base64,y"
    = Some "[PDF 10]");
  check "label first video"
    (Prompt_attach.label_for chips "file:///p/a.mp4" = Some "[Video 1]");

  (* component/prompt/local-attachment.ts parsePastedFilepaths /
     normalizePastedFilepath *)
  check "filepaths cap 32"
    (List.length
       (Prompt_attach.parse_filepaths
          (String.concat " " (List.init 32 (fun i -> string_of_int i))))
    = 32
    && Prompt_attach.parse_filepaths
         (String.concat " " (List.init 33 (fun i -> string_of_int i)))
       = []);
  check "filepaths quotes and escapes"
    (Prompt_attach.parse_filepaths "'a b.png' c.png"
    = [ "a b.png"; "c.png" ]
    && Prompt_attach.parse_filepaths "a\\ b.png" = [ "a b.png" ]
    && Prompt_attach.parse_filepaths "'a\\b.png'" = [ "a\\b.png" ]
    && Prompt_attach.parse_filepaths "'open" = []);
  check "filepaths comment lines only in file lists"
    (Prompt_attach.parse_filepaths
       "# note\nfile:///a.png\nfile:///b.png"
    = [ "/a.png"; "/b.png" ]
    && Prompt_attach.parse_filepaths "#a.png b.png"
       = [ "#a.png"; "b.png" ]);
  check "normalize filepath forms"
    (Prompt_attach.normalize_filepath "'/a/b.png'" = "/a/b.png"
    && Prompt_attach.normalize_filepath "C:\\Users\\a.png"
       = "/mnt/c/Users/a.png"
    && Prompt_attach.normalize_filepath "C:a.png" = "C:a.png"
    && Prompt_attach.normalize_filepath "a\\\nb" = "a\\\nb");

  (* prompt/frecency.tsx parse keeps the latest line per path,
     skips invalid lines, sorts by lastOpen; the decay divides
     by 1 + age-days, so a future entry scores above its count *)
  let entries =
    Prompt_attach.parse_frecency
      "{\"path\":\"/a\",\"frequency\":1,\"lastOpen\":100}\n\
       not json\n\
       {\"path\":\"/b\",\"frequency\":2,\"lastOpen\":300}\n\
       {\"path\":\"/a\",\"frequency\":5,\"lastOpen\":200}\n"
  in
  check "frecency latest wins sorted"
    (List.map
       (fun (e : Prompt_attach.frecency_entry) ->
         (e.frecency_path, e.frequency))
       entries
    = [ ("/b", 2.); ("/a", 5.) ]);
  let entry_at last_open : Prompt_attach.frecency_entry =
    {
      frecency_path = "/a";
      frequency = 10.;
      last_open;
      frecency_raw = None;
    }
  in
  check "frecency decay"
    (Prompt_attach.frecency_score [ entry_at 0. ] ~now_ms:86400000. "/a"
    = 5.
    && Prompt_attach.frecency_score [ entry_at 43200000. ] ~now_ms:0. "/a"
       = 20.
    && Prompt_attach.frecency_score [ entry_at 0. ] ~now_ms:0. "/missing"
       = 0.);

  (* prompt/history.tsx parsePromptHistory: invalid lines drop,
     the newest 50 stay; a server file with no recorded origin
     reads back with server "" *)
  let lines =
    List.init 55 (fun i ->
        Printf.sprintf "{\"text\":\"t%d\",\"pasted\":[]}" i)
  in
  let parsed =
    Prompt_attach.parse_history (String.concat "\n" ("junk" :: lines))
  in
  check "history parse newest 50"
    (List.length parsed = 50
    && (List.hd parsed).text = "t5"
    && (List.hd (List.rev parsed)).text = "t54");
  let parsed =
    Prompt_attach.parse_history
      "{\"text\":\"x\",\"pasted\":[],\"files\":[{\"uri\":\"file:///x.png\"},\
       {\"uri\":\"file:///y.png\",\"mention\":{\"start\":0,\"end\":2,\
       \"text\":\"@y\"}}]}"
  in
  check "history server file origin default"
    (match parsed with
     | [ entry ] -> (
         match entry.files with
         | [ server_file ] -> server_file.server = Some ""
         | _ -> false)
     | _ -> false);

  (* prompt/mention.ts realignPromptMentions through the editor:
     longer texts claim occurrences first and protect them even
     against a shorter overlapping mention; a gone mention
     drops, an empty-text part stays; equal texts pair to the
     nearest occurrences; old ranges first shift by the pasted
     expansion the editor text carries *)
  let edited state content =
    Tui_input.apply_editor_result state (Some content)
  in
  let state =
    {
      (Tui_input.of_text "@ab @a") with
      Tui_input.mentions =
        [
          mention Tui_input.File "ab" 0 3 "@ab";
          mention Tui_input.Agent "a" 4 6 "@a";
        ];
    }
  in
  check "realign longer protects overlap"
    (match (edited state "@ab").mentions with
     | [ m ] -> m.name = "ab" && m.start = 0
     | _ -> false);
  let state =
    {
      (Tui_input.of_text "@gone") with
      Tui_input.mentions =
        [
          mention Tui_input.Agent "gone" 0 5 "@gone";
          mention Tui_input.Skill "free" 0 0 "";
        ];
    }
  in
  check "realign gone drops empty stays"
    (let next = edited state "hello" in
     next.cursor = 5
     &&
     match next.mentions with
     | [ m ] -> m.name = "free"
     | _ -> false);
  let state =
    {
      (Tui_input.of_text "@a @a") with
      Tui_input.mentions =
        [
          mention Tui_input.Agent "a" 10 12 "@a";
          mention Tui_input.Agent "a" 0 2 "@a";
        ];
    }
  in
  check "realign pairs nearest occurrences"
    (List.map
       (fun (m : Tui_input.mention) -> m.start)
       (edited state "@a @a").mentions
    = [ 3; 0 ]);
  let state =
    {
      (Tui_input.of_text "[Pasted ~3 lines] @a") with
      Tui_input.pasted =
        [
          {
            Tui_input.text = "one\ntwo\nthree";
            label = "[Pasted ~3 lines]";
            start = 0;
            stop = 17;
          };
        ];
      mentions = [ mention Tui_input.Agent "a" 18 20 "@a" ];
    }
  in
  check "realign shifts by pasted expansion"
    (match (edited state "one\ntwo\nthree @a @a").mentions with
     | [ m ] -> m.start = 14
     | _ -> false)

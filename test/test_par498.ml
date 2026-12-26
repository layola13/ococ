(* par498: composer/home rescan vs opencode v2.6.6 (original
   read as text only, never compiled or run: TS routes/home.tsx,
   component/prompt/{index,autocomplete,metadata}.tsx,
   prompt/{parse,display,content,mention,history,stash}.ts(x),
   feature-plugins/{home,prompt}/footer.tsx, component/logo.tsx,
   util/locale.ts; cli-rs twins routes/home.rs,
   prompt/{editor,submit,shell,paste,metadata}.rs,
   plugins/home_footer.rs).

   No provable 1:1 gap found in this lane: placeholder lists and
   truncation, logo responsive forms, metadata candidate shedding,
   shell entry/exit layers, submit blank/exit-word/argument-slash
   order, clear retention, paste folding, history move refusal,
   mention/slash triggers, autocomplete empty-search cap and
   option order, stash enablement and home/prompt footer
   thresholds all match the original text.  This test pins the
   edge semantics probed in this lane so a later change cannot
   silently drift them; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par498: " ^ name)

let repeat s n = String.concat "" (List.init n (fun _ -> s))

let submit_action text =
  snd (Tui_input.submit (Tui_input.of_text text))

let is_exit = function Tui_input.Exit -> true | _ -> false
let is_continue = function Tui_input.Continue -> true | _ -> false
let is_submit = function Tui_input.Submit _ -> true | _ -> false

let mention kind name =
  {
    Tui_input.kind;
    name;
    start = 0;
    stop = String.length name + 1;
    text = "@" ^ name;
    path = None;
  }

let () =
  (* submitInner trimmed/exitWord: JS trim (NBSP, U+3000 and
     U+FEFF count, U+0085 does not), case-sensitive *)
  check "exit nbsp" (is_exit (submit_action "\u{00a0}exit\u{3000}"));
  check "quit feff" (is_exit (submit_action "\u{feff}quit"));
  check "colon q" (is_exit (submit_action "  :q\n"));
  check "Exit is a prompt" (is_submit (submit_action "Exit"));
  check "exit word with tail" (is_submit (submit_action "exit now"));
  check "nel does not trim to exit"
    (is_submit (submit_action "\u{0085}exit"));
  (* blank trimmed text is swallowed whole, draft kept; a
     U+0085-only draft is not blank and submits *)
  let blank = Tui_input.of_text " \u{00a0}\u{3000} " in
  let after, action = Tui_input.submit blank in
  check "blank continue" (is_continue action);
  check "blank draft kept" (after.Tui_input.text = blank.Tui_input.text);
  check "nel only submits" (is_submit (submit_action "\u{0085}"));
  (* exit word fires in shell mode too (submitInner checks it
     before the mode branch) *)
  let shell_exit =
    { (Tui_input.of_text "exit") with Tui_input.mode = Tui_input.Shell }
  in
  check "shell exit word" (is_exit (snd (Tui_input.submit shell_exit)));

  (* clearPrompt retention: trimmed UTF-16 length >= 20 (an
     astral character counts 2), pasted/files/agents retain, a
     skill-only mention does not; resetComposer keeps the mode *)
  let cleared state = Tui_input.clear_prompt state in
  let kept state = List.length (cleared state).Tui_input.history in
  check "19 chars dropped" (kept (Tui_input.of_text (repeat "a" 19)) = 0);
  check "20 chars kept" (kept (Tui_input.of_text (repeat "a" 20)) = 1);
  check "padding does not count"
    (kept (Tui_input.of_text ("  " ^ repeat "a" 19 ^ "  ")) = 0);
  check "10 astral kept" (kept (Tui_input.of_text (repeat "\u{1f642}" 10)) = 1);
  check "9 astral + 1 dropped"
    (kept (Tui_input.of_text (repeat "\u{1f642}" 9 ^ "a")) = 0);
  let with_mention kind =
    {
      (Tui_input.of_text "@x") with
      Tui_input.mentions = [ mention kind "x" ];
    }
  in
  check "skill only dropped" (kept (with_mention Tui_input.Skill) = 0);
  check "agent kept" (kept (with_mention Tui_input.Agent) = 1);
  check "file kept" (kept (with_mention Tui_input.File) = 1);
  check "reference kept" (kept (with_mention Tui_input.Reference) = 1);
  let shell_draft =
    {
      (Tui_input.of_text (repeat "a" 20)) with
      Tui_input.mode = Tui_input.Shell;
    }
  in
  let after = cleared shell_draft in
  check "clear keeps shell mode" (after.Tui_input.mode = Tui_input.Shell);
  check "clear records shell entry"
    ((List.hd after.Tui_input.history).Tui_input.mode = Tui_input.Shell);
  check "clear empties text" (after.Tui_input.text = "");

  (* pasteInputText folding: >= 3 lines or > 150 UTF-16 units of
     the trimmed content; the label counts the trimmed lines,
     so a long single line folds as "~1 lines"; a non-folding
     paste inserts the untrimmed normalized text *)
  let pasted raw = Tui_input.paste (Tui_input.create ()) raw in
  let long150 = pasted (repeat "a" 150) in
  check "150 not folded" (long150.Tui_input.pasted = []);
  let long151 = pasted (repeat "a" 151) in
  check "151 folded" (List.length long151.Tui_input.pasted = 1);
  check "151 label"
    ((List.hd long151.Tui_input.pasted).Tui_input.label
    = "[Pasted ~1 lines]");
  check "fold inserts label plus space"
    (long151.Tui_input.text = "[Pasted ~1 lines] ");
  let three = pasted "a\nb\nc" in
  check "3 lines folded"
    ((List.hd three.Tui_input.pasted).Tui_input.label
    = "[Pasted ~3 lines]");
  let two = pasted "a\nb" in
  check "2 lines not folded" (two.Tui_input.pasted = []);
  let padded = pasted ("  " ^ repeat "a" 151 ^ "  ") in
  check "chip stores trimmed content"
    ((List.hd padded.Tui_input.pasted).Tui_input.text = repeat "a" 151);
  let untrimmed = pasted "  hi  " in
  check "small paste untrimmed" (untrimmed.Tui_input.text = "  hi  ");
  let full =
    Tui_input.paste
      (Tui_input.create ~paste_full:true ())
      (repeat "a" 200)
  in
  check "paste full never folds" (full.Tui_input.pasted = []);
  (* pasting the same folded text again beside its chip expands
     it; the same text elsewhere folds a second chip *)
  let again = Tui_input.paste long151 (repeat "a" 151) in
  check "repeat paste expands" (again.Tui_input.text = repeat "a" 151 ^ " ");
  check "repeat paste drops chip" (again.Tui_input.pasted = []);
  let moved = { long151 with Tui_input.cursor = 0 } in
  let elsewhere = Tui_input.paste moved (repeat "a" 151) in
  check "non-adjacent repeat folds again"
    (List.length elsewhere.Tui_input.pasted = 2);

  (* usePromptHistory.move: an edited recalled entry refuses
     both directions, but clearing it to empty lets Down reach
     the draft; the draft restores its shell mode *)
  let entry text mode : Tui_input.history_entry =
    { text; mode; pasted = []; mentions = []; files = []; raw = None }
  in
  let hist =
    {
      (Tui_input.of_text "echo pen") with
      Tui_input.mode = Tui_input.Shell;
      history = [ entry "previous" Tui_input.Normal ];
    }
  in
  let recalled, hist =
    match Tui_input.history_move hist (-1) with
    | Some pair -> pair
    | None -> failwith "par498: recall"
  in
  check "recalled entry" (recalled.Tui_input.text = "previous");
  let shown = Tui_input.apply_history_entry hist recalled false in
  check "recall leaves shell" (shown.Tui_input.mode = Tui_input.Normal);
  check "up past oldest refused"
    (Tui_input.history_move shown (-1) = None);
  let edited = { shown with Tui_input.text = "previous!" } in
  check "edited entry refuses down"
    (Tui_input.history_move edited 1 = None);
  check "edited entry refuses up"
    (Tui_input.history_move edited (-1) = None);
  let emptied = { shown with Tui_input.text = "" } in
  (match Tui_input.history_move emptied 1 with
   | Some (draft, _) ->
       check "draft text restored" (draft.Tui_input.text = "echo pen");
       check "draft shell restored" (draft.Tui_input.mode = Tui_input.Shell)
   | None -> failwith "par498: draft restore");
  check "down at draft refused" (Tui_input.history_move hist 1 = None);

  (* display.ts triggers: mention reads only the last @, slash
     walks back over non-whitespace-preceded slashes but a
     whitespace or inner slash in the query kills it *)
  let mention_at text =
    Tui_input.mention_trigger text (String.length text)
  in
  let slash_at text = Tui_input.slash_trigger text (String.length text) in
  check "mention at start" (mention_at "@abc" = Some 0);
  check "mention after space" (mention_at "x @abc" = Some 2);
  check "mention glued" (mention_at "x@abc" = None);
  check "mention last only" (mention_at "@a@b" = None);
  check "mention query whitespace" (mention_at "@a b" = None);
  check "mention nbsp before" (mention_at "\u{00a0}@a" = Some 2);
  check "slash at start" (slash_at "/cmd" = Some 0);
  check "slash after space" (slash_at "x /cmd" = Some 2);
  check "slash inner" (slash_at "/a/b" = None);
  check "slash query whitespace" (slash_at "/cmd arg" = None);
  check "slash glued then inner" (slash_at "x /a/b" = None);

  (* autocomplete options: an empty search is not capped at 10,
     a searched prefix family is not either (2026-12-26); reference
     order is skills, references,
     agents, then files *)
  let command i =
    Tui_input.completion_option ~kind:Tui_input.OCommand
      ~display:(Printf.sprintf "/cmd%02d" i)
      (Printf.sprintf "cmd%02d" i)
  in
  let commands = List.init 15 command in
  let candidates =
    { Tui_input.no_candidates with Tui_input.commands }
  in
  let options_of text candidates =
    let state = Tui_input.of_text text in
    let state = Tui_input.refresh_autocomplete state candidates in
    match state.Tui_input.autocomplete with
    | Some ac -> ac.Tui_input.options
    | None -> []
  in
  check "empty command search uncapped"
    (List.length (options_of "/" candidates) = 15);
  check "searched prefix commands uncapped"
    (List.length (options_of "/cmd" candidates) = 15);
  let named kind name =
    Tui_input.completion_option ~kind ~display:("@" ^ name) name
  in
  let reference_candidates =
    {
      Tui_input.no_candidates with
      Tui_input.skills = [ named Tui_input.OSkill "skill" ];
      references = [ named Tui_input.OReference "ref" ];
      agents = [ named Tui_input.OAgent "agent" ];
      files = [ named Tui_input.OFile "file" ];
    }
  in
  check "reference option order"
    (List.map
       (fun (o : Tui_input.completion_option) -> o.Tui_input.value)
       (options_of "@" reference_candidates)
    = [ "skill"; "ref"; "agent"; "file" ]);

  (* placeholderText truncation: width < 44 takes width - 5,
     wider takes min(75, width - 4) - 5, so 43 columns show
     more of the example than 44 do *)
  let session = Session.create_new ~title:"Par498" () in
  let tui =
    Tui.create ~agent:"build" ~model:"m0" ~provider:"p0"
      ~color_enabled:false session
  in
  let tui = { tui with Tui.placeholder_index = 0 } in
  let at43 = Tui.placeholder_visible ~terminal_width:43 tui in
  let at44 = Tui.placeholder_visible ~terminal_width:44 tui in
  check "placeholder 43 wider than 44"
    (Tui.text_width at43 > Tui.text_width at44);
  check "placeholder full at 80"
    (Tui.placeholder_visible ~terminal_width:80 tui
    = Tui.placeholder_text tui);
  let shell_tui = { tui with Tui.mode = Tui.Shell } in
  check "shell placeholder"
    (Tui.placeholder_text shell_tui = "Run a command\u{2026} \"ls -la\"");
  check "placeholder index wraps"
    (Tui.placeholder_text { tui with Tui.placeholder_index = 3 }
    = Tui.placeholder_text tui);

  (* component/logo.tsx responsive forms *)
  let logo_rows ~width ~height =
    List.length
      (Tui.logo_block ~terminal_width:width ~terminal_height:height
         ~width ~height tui)
  in
  check "logo hidden under height 12" (logo_rows ~width:80 ~height:11 = 0);
  check "logo go form" (logo_rows ~width:21 ~height:12 = 3);
  check "logo stacked form" (logo_rows ~width:22 ~height:12 = 7);
  check "logo stacked at 43" (logo_rows ~width:43 ~height:12 = 7);
  check "logo side by side" (logo_rows ~width:44 ~height:12 = 4);
  check "logo width go" (Tui.logo_width ~width:21 ~height:12 = 4);
  check "logo width stacked" (Tui.logo_width ~width:43 ~height:12 = 19);
  check "logo width full" (Tui.logo_width ~width:44 ~height:12 = 39);
  check "logo width hidden" (Tui.logo_width ~width:44 ~height:11 = 0);

  (* metadata.tsx layout: auto sheds first, then the provider,
     the limit stays in the suffix; under 44 columns the agent
     and provider drop but auto survives *)
  let meta =
    Tui.create ~agent:"build" ~model:"model-x" ~provider:"prov"
      ~auto:true ~color_enabled:false session
  in
  let visible ~width ~terminal_width =
    Tui.metadata_visible ~width ~terminal_width meta
  in
  check "metadata full"
    (visible ~width:100 ~terminal_width:80
    = "Build auto \u{00b7} model-x prov");
  check "metadata auto sheds first"
    (visible ~width:24 ~terminal_width:80
    = "Build \u{00b7} model-x prov");
  check "metadata provider sheds next"
    (visible ~width:19 ~terminal_width:80 = "Build \u{00b7} model-x");
  check "metadata narrow keeps auto"
    (visible ~width:100 ~terminal_width:40 = "auto model-x");
  let limited =
    Tui.create ~agent:"build" ~model:"model-x" ~provider:"prov"
      ~limit_label:("$0.50 left", false) ~color_enabled:false
      session
  in
  check "metadata limit kept while truncating"
    (let text =
       Tui.metadata_visible ~width:24 ~terminal_width:80 limited
     in
     String.length text >= 10
     && String.sub text (String.length text - 10) 10 = "$0.50 left");
  print_endline "par498 ok"

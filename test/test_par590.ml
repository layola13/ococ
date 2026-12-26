(* par590: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, prompt/{attachment,
   codec,content,directory-completion,directory-recents,display,
   frecency,history,mention,parse,part,reference-completion,
   restore,stash,traits}.ts/tsx, routes/home.tsx,
   feature-plugins/home/footer.tsx).

   No provable 1:1 gap found in this lane: autocomplete
   options/insert/move/destructive, directory completion and
   recents, attachment labels, history move, metadata layout,
   stash parsing, move progress dots, home placeholders/footer
   and submit/queue gates were rechecked item by item and
   matched (editor-context and the composer draft media strip
   remain the known gaps recorded earlier, not new findings).
   This test pins edge semantics probed in this lane; zero
   library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par590: " ^ name)

let opt kind display value =
  Tui_input.completion_option ~kind ~display value

let candidates ?(files = []) ?(agents = []) ?(skills = [])
    ?(references = []) ?(commands = []) ?(directory_root = "")
    ?(directory_recents = []) () : Tui_input.candidates =
  { Tui_input.files; agents; skills; references; commands;
    directory_root; directory_recents; frecency = [] }

let refresh text cand =
  let state = Tui_input.refresh_autocomplete (Tui_input.of_text text) cand in
  match state.Tui_input.autocomplete with
  | Some ac -> ac
  | None -> failwith "par590: autocomplete closed"

(* --- autocomplete.tsx commands(): the commandNames set is built
       but never consulted, so a server command sharing a keymap
       slash name lists as its own second row (queueable), after
       the keymap row in the stable display sort --- *)

let () =
  let options =
    Tui_slash.completion_options
      ~server:
        [ { Tui_slash.server_name = "new";
            server_description = Some "server new" } ]
      ()
  in
  let news =
    List.filter
      (fun (o : Tui_input.completion_option) -> o.value = "new")
      options
  in
  check "duplicate server/keymap rows both list" (List.length news = 2);
  check "keymap row first, server row queueable"
    (match news with
     | [ keymap; server ] ->
         (not keymap.queueable) && server.queueable
         && server.description = Some "server new"
     | _ -> false)

(* --- autocomplete.tsx options(): an empty search is not capped
       at 10 (only the fuzzysort branch slices); a searched
       reference list caps the total at 10, files included.
       Searched command prefix families are uncapped since
       2026-12-26 (plugin families /cxu-...) --- *)

let () =
  let agents =
    List.init 15 (fun i ->
        opt Tui_input.OAgent
          (Printf.sprintf "@agent%02d" i)
          (Printf.sprintf "agent%02d" i))
  in
  let ac = refresh "@" (candidates ~agents ()) in
  check "empty reference search uncapped"
    (List.length ac.options = 15);
  let ac = refresh "@agent" (candidates ~agents ()) in
  check "searched reference capped at 10"
    (List.length ac.options = 10);
  let commands =
    List.init 15 (fun i ->
        opt Tui_input.OCommand
          (Printf.sprintf "/cmd%02d" i)
          (Printf.sprintf "cmd%02d" i))
  in
  let ac = refresh "/" (candidates ~commands ()) in
  check "empty command search uncapped"
    (List.length ac.options = 15);
  let ac = refresh "/cmd" (candidates ~commands ()) in
  check "searched prefix commands uncapped"
    (List.length ac.options = 15)

(* --- autocomplete.tsx matchedAlias: an exact alias wins over a
       prefix alias, and a display already starting with the
       search keeps the command name --- *)

let () =
  let exit =
    { (opt Tui_input.OCommand "/exit" "exit") with
      Tui_input.aliases = [ "quit"; "q" ] }
  in
  let shown query =
    match Tui_input.filter_options Tui_input.Command query [ exit ] with
    | [ o ] -> String.trim o.display
    | _ -> ""
  in
  check "exact alias q" (shown "q" = "/q");
  check "prefix alias quit" (shown "qu" = "/quit");
  check "display prefix keeps name" (shown "e" = "/exit")

(* --- autocomplete.tsx triggerDestructive: the second ctrl+d
       removes the row and clamps the selection against the old
       length, so a middle row keeps its index and the last row
       steps back one --- *)

let () =
  let recent name =
    Tui_input.completion_option ~kind:Tui_input.OFile
      ~is_directory:true ~display:name ~description:"recent"
      ~server_path:("/" ^ name) name
  in
  let destructive selected =
    let ac : Tui_input.autocomplete =
      { mode = Tui_input.Directory; index = 4; query = "";
        options = [ recent "a"; recent "b"; recent "c" ];
        selected; failed = false;
        confirming =
          Some ("/" ^ [| "a"; "b"; "c" |].(selected)) }
    in
    let state =
      { (Tui_input.of_text "/cd ") with autocomplete = Some ac }
    in
    let next, action = Tui_input.autocomplete_destructive state in
    (next, action)
  in
  let next, action = destructive 1 in
  check "destructive middle keeps index"
    (match (next.autocomplete, action) with
     | Some ac, Tui_input.Remove_directory_recent "/b" ->
         ac.selected = 1 && List.length ac.options = 2
         && ac.confirming = None
     | _ -> false);
  let next, action = destructive 2 in
  check "destructive last steps back"
    (match (next.autocomplete, action) with
     | Some ac, Tui_input.Remove_directory_recent "/c" ->
         ac.selected = 1 && List.length ac.options = 2
     | _ -> false);
  (* first press only arms *)
  let ac : Tui_input.autocomplete =
    { mode = Tui_input.Directory; index = 4; query = "";
      options = [ recent "a" ]; selected = 0; failed = false;
      confirming = None }
  in
  let state =
    { (Tui_input.of_text "/cd ") with autocomplete = Some ac }
  in
  let next, action = Tui_input.autocomplete_destructive state in
  check "destructive first press arms"
    (action = Tui_input.Continue
     && match next.autocomplete with
        | Some ac -> ac.confirming = Some "/a"
        | None -> false)

(* --- prompt/directory-completion.ts + autocomplete.tsx
       supplementalDirectoryOptions: recents prepend only on an
       empty query, and a searched directory a recent already
       names (by absolute) is not repeated --- *)

let () =
  let root =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "par590-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir root 0o755 with Unix.Unix_error _ -> ());
  Unix.mkdir (Filename.concat root "alpha") 0o755;
  Unix.mkdir (Filename.concat root "beta") 0o755;
  let cand =
    candidates ~directory_root:root
      ~directory_recents:[ Filename.concat root "alpha" ] ()
  in
  let ac = refresh "/cd " cand in
  let values =
    List.map (fun (o : Tui_input.completion_option) -> o.value)
      ac.options
  in
  check "recent first, searched deduped"
    (values
     = [ Filename.concat root "alpha"; "beta/" ]);
  let ac = refresh "/cd a" cand in
  let values =
    List.map (fun (o : Tui_input.completion_option) -> o.value)
      ac.options
  in
  check "no recents on a typed query" (values = [ "alpha/" ]);
  Unix.rmdir (Filename.concat root "alpha");
  Unix.rmdir (Filename.concat root "beta");
  Unix.rmdir root

(* --- prompt/attachment.ts promptAttachmentLabel: numbering is
       per kind past the highest existing label, an identical
       image reuses its label, a PDF/video never does --- *)

let () =
  let chip label uri name : Tui_input.file_chip =
    { uri; name; description = None; path = None; server = None;
      label; start = 0; stop = String.length label }
  in
  let files =
    [ chip "[Image 2]" "data:image/png;base64,aa" (Some "a.png");
      chip "[PDF 5]" "data:application/pdf;base64,bb" None ]
  in
  check "image numbers past highest"
    (Prompt_attach.label_for files "data:image/png;base64,cc"
     = Some "[Image 3]");
  check "identical image reuses label"
    (Prompt_attach.label_for ~name:"a.png" files
       "data:image/png;base64,aa"
     = Some "[Image 2]");
  check "metadata mismatch takes new label"
    (Prompt_attach.label_for ~name:"b.png" files
       "data:image/png;base64,aa"
     = Some "[Image 3]");
  check "pdf numbers independently"
    (Prompt_attach.label_for files "data:application/pdf;base64,bb"
     = Some "[PDF 6]");
  check "file video label"
    (Prompt_attach.label_for files "file:///tmp/clip.MP4"
     = Some "[Video 1]");
  check "unsupported uri has no label"
    (Prompt_attach.label_for files "data:text/plain;base64,aa"
     = None)

(* --- prompt/history.tsx usePromptHistory.move: editing a
       recalled entry refuses the next move in either direction;
       the live draft (with its mode) comes back past the newest
       entry --- *)

let () =
  let entry text mode : Tui_input.history_entry =
    { text; mode; pasted = []; mentions = []; files = []; raw = None }
  in
  let state =
    { (Tui_input.of_text "draft") with
      mode = Tui_input.Shell;
      history =
        [ entry "old" Tui_input.Normal;
          entry "new" Tui_input.Normal ] }
  in
  let state = Tui_input.history_previous state in
  (* cursor starts at the end, so the first up only homes it *)
  let state = { state with cursor = 0 } in
  let state = Tui_input.history_previous state in
  check "recall newest" (state.text = "new");
  let edited = { state with text = "new!" } in
  check "edited recall refuses up"
    ((Tui_input.history_previous
        { edited with cursor = 0 }).text
     = "new!");
  check "edited recall refuses down"
    ((Tui_input.history_next
        { edited with cursor = 4 }).text
     = "new!");
  let back =
    Tui_input.history_next { state with cursor = String.length state.text }
  in
  check "draft restored with mode"
    (back.text = "draft" && back.mode = Tui_input.Shell)

(* --- component/prompt/metadata.tsx promptMetadataLayout:
       under terminal width 44 the agent and provider drop but
       the model row stays; shell shows Shell alone --- *)

let () =
  let session = Session.create_new ~title:"t" () in
  let tui =
    Tui.create ~agent:"build" ~model:"paid" ~provider:"opencode"
      ~model_label:"Paid" ~provider_label:"OpenCode"
      ~color_enabled:false session
  in
  let narrow =
    Tui.metadata_layout ~width:40 ~terminal_width:43 tui
  in
  check "narrow drops agent and provider"
    (Tui.metadata_layout_text narrow = "Paid");
  let shell =
    Tui.metadata_layout ~width:40 ~terminal_width:80
      { tui with Tui.mode = Tui.Shell }
  in
  check "shell metadata" (Tui.metadata_layout_text shell = "Shell");
  let no_agent =
    Tui.metadata_layout ~width:40 ~terminal_width:80
      { tui with Tui.agent = "" }
  in
  check "no agent blanks the row"
    (Tui.metadata_layout_text no_agent = "")

(* --- prompt/stash.tsx parsePromptStash: invalid lines drop,
       the newest 50 stay, a non-number timestamp drops --- *)

let () =
  let line i =
    Printf.sprintf
      {|{"prompt":{"text":"s%d","pasted":[]},"timestamp":%d}|} i i
  in
  let text =
    String.concat "\n"
      (List.init 55 line
       @ [ "not json";
           {|{"prompt":{"text":"x","pasted":[]},"timestamp":"1"}|};
           {|{"prompt":{"text":1,"pasted":[]},"timestamp":99}|} ])
  in
  let entries = Tui_data.parse_stash text in
  check "stash keeps newest 50" (List.length entries = 50);
  check "stash oldest kept is s5"
    ((List.hd entries).Tui_screens.text = "s5");
  check "stash newest is s54"
    ((List.hd (List.rev entries)).Tui_screens.text = "s54")

(* --- prompt/move.tsx creatingDots: 3 -> 1 -> 2 -> 3 --- *)

let () =
  check "dots cycle"
    (Worktree.creating_dots_next 3 = 1
     && Worktree.creating_dots_next 1 = 2
     && Worktree.creating_dots_next 2 = 3)

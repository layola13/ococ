(* par610: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run: routes/home.tsx,
   feature-plugins/{home/footer,prompt/{footer,goal,btw}}.tsx,
   component/prompt/{index,autocomplete,metadata,move,
   draft-stash,local-attachment}.tsx/ts, component/dialog-stash.tsx,
   prompt/{attachment,codec,content,directory-completion,
   directory-recents,display,frecency,history,mention,parse,part,
   reference-completion,restore,stash,traits}.ts/tsx,
   routes/session/composer/{index,tabs}.tsx/ts).

   No provable new 1:1 gap found in this lane: home placeholders
   and startup prompt, prompt submit/queue/exit/shell gates,
   clear retention, paste folding and attachment labels,
   autocomplete triggers/options/select/expand/destructive,
   directory and reference completion, history/stash/draft
   restore, metadata shedding, footer location/move rows and
   the btw/goal dialogs were rechecked item by item and matched
   (the editor-context subsystem and the composer draft media
   strip remain the known gaps recorded earlier, not new
   findings).  This test pins edge semantics probed in this
   lane that earlier lines did not pin; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par610: " ^ name)

let chip ?name ?description ~uri ~label () : Tui_input.file_chip =
  {
    uri;
    name;
    description;
    path = None;
    server = None;
    label;
    start = 0;
    stop = String.length label;
  }

let entry text : Tui_input.history_entry =
  { text; mode = Tui_input.Normal; pasted = []; mentions = []; files = []; raw = None }

let mention kind name start : Tui_input.mention =
  {
    kind;
    name;
    start;
    stop = start + String.length name + 1;
    text = "@" ^ name;
    path = None;
  }

(* --- autocomplete.tsx emptyMessage: the command popup never
       reads as searching/failed; reference and directory do --- *)

let () =
  check "command empty ignores failed"
    (Tui_input.autocomplete_empty_message ~failed:true Tui_input.Command
     = "No matching commands");
  check "reference empty failed"
    (Tui_input.autocomplete_empty_message ~failed:true Tui_input.Reference
     = "Could not search files. Keep typing to try again.");
  check "directory empty failed"
    (Tui_input.autocomplete_empty_message ~failed:true Tui_input.Directory
     = "Could not search directories. Keep typing to try again.");
  check "reference empty plain"
    (Tui_input.autocomplete_empty_message Tui_input.Reference
     = "No matching files, agents, or references");
  check "directory empty plain"
    (Tui_input.autocomplete_empty_message Tui_input.Directory
     = "No matching directories")

(* --- prompt/attachment.ts promptAttachmentLabel: kind gates,
       image-only label reuse, per-kind numbering --- *)

let () =
  let label = Prompt_attach.label_for in
  check "image label first"
    (label [] "data:image/png;base64,AA" = Some "[Image 1]");
  check "pdf needs the semicolon" (label [] "data:application/pdf" = None);
  check "pdf label"
    (label [] "data:application/pdf;base64,AA" = Some "[PDF 1]");
  check "video file label any case"
    (label [] "file:///tmp/clip.MP4" = Some "[Video 1]");
  check "video file query is not a video"
    (label [] "file:///tmp/clip.mp4?x=1" = None);
  check "video data label"
    (label [] "data:video/mp4;base64,AA" = Some "[Video 1]");
  let existing =
    chip ~name:"clipboard" ~uri:"data:image/png;base64,AA"
      ~label:"[Image 3]" ()
  in
  check "identical image reuses its label"
    (label ~name:"clipboard" [ existing ] "data:image/png;base64,AA"
     = Some "[Image 3]");
  check "renamed image counts past the highest"
    (label ~name:"other" [ existing ] "data:image/png;base64,AA"
     = Some "[Image 4]");
  let pdf =
    chip ~uri:"data:application/pdf;base64,AA" ~label:"[PDF 2]" ()
  in
  check "pdf never reuses"
    (label [ pdf ] "data:application/pdf;base64,AA" = Some "[PDF 3]");
  let mixed =
    [
      chip ~uri:"data:image/png;base64,AA" ~label:"[Image 007]" ();
      chip ~uri:"data:application/pdf;base64,AA" ~label:"[PDF 9]" ();
    ]
  in
  check "numbering is per kind, leading zeros count"
    (label mixed "data:image/gif;base64,AA" = Some "[Image 8]")

(* --- component/prompt/local-attachment.ts parsePastedFilepaths
       and normalizePastedFilepath --- *)

let () =
  let paths n =
    List.init n (fun i -> Printf.sprintf "f%d" i) |> String.concat " "
  in
  check "32 pasted paths kept"
    (List.length (Prompt_attach.parse_filepaths (paths 32)) = 32);
  check "33 pasted paths rejected"
    (Prompt_attach.parse_filepaths (paths 33) = []);
  check "quoted paths keep spaces"
    (Prompt_attach.parse_filepaths "'a b' \"c d\"" = [ "a b"; "c d" ]);
  check "open quote rejected"
    (Prompt_attach.parse_filepaths "\"a" = []);
  check "empty quotes name nothing"
    (Prompt_attach.parse_filepaths "'' a" = [ "a" ]);
  check "escaped space joins"
    (Prompt_attach.parse_filepaths "a\\ b" = [ "a b" ]);
  check "comment lines only in a file url list"
    (Prompt_attach.parse_filepaths "# note\nfile:///tmp/a.png /tmp/b.png"
     = [ "/tmp/a.png"; "/tmp/b.png" ]
    && Prompt_attach.parse_filepaths "# note\n/tmp/a.png /tmp/b.png"
       = [ "#"; "note"; "/tmp/a.png"; "/tmp/b.png" ]);
  let norm = Prompt_attach.normalize_filepath in
  check "normalize strips every quote"
    (norm "\"'/tmp/a.png'\"" = "/tmp/a.png");
  check "normalize maps a windows drive to wsl"
    (norm "C:\\Users\\a.png" = "/mnt/c/Users/a.png");
  check "normalize unescapes" (norm "a\\ b" = "a b");
  check "normalize keeps a trailing backslash" (norm "a\\" = "a\\");
  check "normalize decodes a file url"
    (norm "file:///tmp/a%20b.png" = "/tmp/a b.png");
  check "normalize leaves a remote file url"
    (norm "file://host/tmp/a.png" = "file://host/tmp/a.png")

(* --- prompt/directory-completion.ts search/matches/recent --- *)

let () =
  let search = Tui_input.directory_search ~root:"/proj" ~home:"/home/u" in
  check "directory search tilde" (search "~" = ("/home/u", "~/", ""));
  check "directory search under home"
    (search "~/src/ma" = ("/home/u/src/", "~/src/", "ma"));
  check "directory search dotdot"
    (search ".." = ("/proj/..", "../", ""));
  check "directory search dotdot chain"
    (search "../.." = ("/proj/../..", "../../", ""));
  check "directory search absolute"
    (search "/etc/ma" = ("/etc/", "/etc/", "ma"));
  check "directory search trailing slash"
    (search "src/" = ("/proj/src/", "src/", ""));
  check "directory search empty" (search "" = ("/proj", "", ""));
  check "dot directory hidden on empty leaf"
    (not (Tui_input.directory_matches ".git" ""));
  check "dot directory shown once typed"
    (Tui_input.directory_matches ".git" ".");
  check "directory match is a case-insensitive prefix"
    (Tui_input.directory_matches "Src" "s"
    && Tui_input.directory_matches "\\Src" "s"
    && not (Tui_input.directory_matches "src" "rc"));
  let recent = Tui_input.directory_recent_value ~home:"/home/u" in
  check "recent home itself" (recent "/home/u" = "~");
  check "recent under home" (recent "/home/u/src" = "~/src");
  check "recent sibling prefix is outside" (recent "/home/u2" = "/home/u2");
  check "recent parent is outside" (recent "/home" = "/home");
  check "recent under root home"
    (Tui_input.directory_recent_value ~home:"/" "/etc" = "~/etc")

(* --- prompt/parse.ts line ranges and the mention search base --- *)

let () =
  let range text =
    let parsed = Tui_util.parse_file_line_range text in
    (parsed.base, parsed.line_range)
  in
  check "line range single" (range "a.ts#7" = ("a.ts", Some (7., Some 7.)));
  check "line range open end" (range "a.ts#7-" = ("a.ts", Some (7., None)));
  check "line range zero open end stays zero"
    (range "a.ts#0-" = ("a.ts", Some (0., Some 0.)));
  check "line range backwards runs to eof"
    (range "a.ts#7-3" = ("a.ts", Some (7., None)));
  check "line range equal ends" (range "a.ts#7-7" = ("a.ts", Some (7., Some 7.)));
  check "bare hash range is no range" (range "#7" = ("#7", None));
  check "trailing hash is no range" (range "a.ts#" = ("a.ts#", None));
  check "last hash wins" (range "a#b#3" = ("a#b", Some (3., Some 3.)));
  let base = Tui_input.mention_search_base in
  check "search base strips a bare trailing hash" (base "file#" = "file");
  check "search base keeps a lone hash" (base "#" = "#");
  check "search base strips one hash" (base "a##" = "a#");
  check "search base strips a complete range" (base "file#7" = "file");
  check "search base half-typed range"
    (base "file#7#" = "file#7")

(* --- component/dialog-stash.tsx relative time and preview --- *)

let () =
  let now = 1_000_000_000_000. in
  let rel delta =
    Tui_screens.stash_relative_time ~now_ms:now
      ~datetime:(fun _ -> "DATE") (now -. delta)
  in
  check "stash future is just now" (rel (-60_000.) = "just now");
  check "stash 59.999s is just now" (rel 59_999. = "just now");
  check "stash 60s is a minute" (rel 60_000. = "1m ago");
  check "stash 59m" (rel (59. *. 60_000.) = "59m ago");
  check "stash 60m is an hour" (rel (60. *. 60_000.) = "1h ago");
  check "stash 23h" (rel (23. *. 3_600_000.) = "23h ago");
  check "stash 24h is a day" (rel (24. *. 3_600_000.) = "1d ago");
  check "stash 6d" (rel (6. *. 86_400_000.) = "6d ago");
  check "stash 7d is a date" (rel (7. *. 86_400_000.) = "DATE");
  check "stash preview first line trimmed"
    (Tui_screens.stash_preview "  hello  \nworld" = "hello");
  check "stash preview empty first line"
    (Tui_screens.stash_preview "\nhello" = "");
  check "stash line count trailing newline"
    (Tui_screens.stash_line_count "a\n" = 2
    && Tui_screens.stash_line_count "" = 1)

(* --- component/prompt/index.tsx clearPrompt retention: 20
       UTF-16 units, pasted/files/agents retain, skills do not;
       resetComposer keeps the mode --- *)

let () =
  let cleared state = Tui_input.clear_prompt state in
  let history_len state = List.length (cleared state).history in
  check "clear 19 chars drops"
    (history_len (Tui_input.of_text (String.make 19 'a')) = 0);
  check "clear 20 chars retains"
    (history_len (Tui_input.of_text (String.make 20 'a')) = 1);
  let emoji = "\u{1F600}" in
  let repeat n = String.concat "" (List.init n (fun _ -> emoji)) in
  check "clear counts utf16 units"
    (history_len (Tui_input.of_text (repeat 10)) = 1
    && history_len (Tui_input.of_text (repeat 9 ^ "a")) = 0);
  let with_mention kind =
    {
      (Tui_input.of_text "@a") with
      mentions = [ mention kind "a" 0 ];
    }
  in
  check "clear skill-only drops"
    (history_len (with_mention Tui_input.Skill) = 0);
  check "clear agent retains" (history_len (with_mention Tui_input.Agent) = 1);
  check "clear file retains" (history_len (with_mention Tui_input.File) = 1);
  let shell =
    { (Tui_input.of_text "ls") with mode = Tui_input.Shell }
  in
  let after = cleared shell in
  check "clear keeps shell mode"
    (after.mode = Tui_input.Shell && after.text = "")

(* --- component/prompt/index.tsx pasteInputText folding --- *)

let () =
  let paste = Tui_input.paste in
  let flat = paste (Tui_input.create ()) (String.make 150 'a') in
  check "paste 150 chars stays flat"
    (flat.text = String.make 150 'a' && flat.pasted = []);
  let folded = paste (Tui_input.create ()) (String.make 151 'a') in
  check "paste 151 chars folds"
    (folded.text = "[Pasted ~1 lines] "
    && List.length folded.pasted = 1);
  let two = paste (Tui_input.create ()) "a\nb" in
  check "paste two lines stays flat" (two.text = "a\nb" && two.pasted = []);
  let three = paste (Tui_input.create ()) "  a\nb\nc  " in
  check "paste three lines folds trimmed"
    (three.text = "[Pasted ~3 lines] "
    && (List.hd three.pasted).text = "a\nb\nc");
  let small = paste (Tui_input.create ()) "  hi  " in
  check "small paste inserts untrimmed" (small.text = "  hi  ");
  let full =
    paste (Tui_input.create ~paste_full:true ()) (String.make 151 'a')
  in
  check "paste full never folds"
    (full.text = String.make 151 'a' && full.pasted = []);
  let again = paste three "a\nb\nc" in
  check "repasting beside the chip expands it"
    (again.text = "a\nb\nc " && again.pasted = [])

(* --- prompt/history.tsx move/append --- *)

let () =
  let history = [ entry "old"; entry "new" ] in
  let state =
    { (Tui_input.create ~history ()) with text = "draft"; cursor = 5 }
  in
  let step state direction =
    match Tui_input.history_move state direction with
    | Some (item, next) ->
        (item.text, Tui_input.apply_history_entry next item (direction > 0))
    | None -> ("<none>", state)
  in
  let text, state = step state (-1) in
  check "history previous is newest" (text = "new");
  let text, state = step state (-1) in
  check "history previous again is oldest" (text = "old");
  let text, state = step state (-1) in
  check "history past oldest refuses" (text = "<none>");
  let text, state = step state 1 in
  check "history next returns" (text = "new");
  let text, state = step state 1 in
  check "history next restores the draft" (text = "draft");
  let text, _ = step state 1 in
  check "history next at draft refuses" (text = "<none>");
  let edited =
    {
      (Tui_input.create ~history ()) with
      text = "edited";
      history_index = -1;
    }
  in
  check "edited history entry blocks both ways"
    (Tui_input.history_move edited (-1) = None
    && Tui_input.history_move edited 1 = None);
  let emptied = { edited with text = "" } in
  check "emptied history entry may move"
    (match Tui_input.history_move emptied (-1) with
     | Some (item, _) -> item.text = "old"
     | None -> false);
  let appended =
    List.fold_left
      (fun state i ->
        Tui_input.append_history state
          (entry (Printf.sprintf "entry-%d" i)))
      (Tui_input.create ()) (List.init 55 (fun i -> i))
  in
  check "history caps at 50 dropping oldest"
    (List.length appended.history = 50
    && (List.hd appended.history).text = "entry-5");
  let duplicate =
    Tui_input.append_history appended (entry "entry-54")
  in
  check "duplicate last entry is not appended"
    (List.length duplicate.history = 50);
  let other_mode =
    Tui_input.append_history appended
      { (entry "entry-54") with mode = Tui_input.Shell }
  in
  check "same text in shell mode appends"
    ((List.hd (List.rev other_mode.history)).mode = Tui_input.Shell)

(* --- prompt/part.ts expandTrackedPastedText stale ranges --- *)

let () =
  let expand = Tui_input.expand_tracked in
  check "expand tracked basic"
    (expand "abcdef" [ (2, 4, "XY") ] = "abXYef");
  check "expand tracked past the end appends"
    (expand "abcdef" [ (10, 12, "XY") ] = "abcdefXY");
  check "expand tracked negative prepends"
    (expand "abcdef" [ (-2, -1, "XY") ] = "XYabcdef");
  check "expand tracked inverted duplicates the span"
    (expand "abcdef" [ (4, 2, "XY") ] = "abcdXYcdef");
  check "expand tracked equal starts keep order"
    (expand "abc" [ (1, 2, "A"); (1, 2, "B") ] = "aBc");
  check "expand tracked snaps inside a grapheme"
    (expand "a\u{1F600}b" [ (3, 5, "X") ] = "aXb")

(* --- component/prompt/metadata.tsx layout shedding --- *)

let () =
  let session = Session.create_new ~title:"Par610" () in
  let state =
    Tui.create ~agent:"build" ~model:"model-x" ~provider:"prov"
      ~variant:"high" ~auto:true session
  in
  let text ~width ~terminal_width state =
    Tui.metadata_layout_text
      (Tui.metadata_layout ~width ~terminal_width state)
  in
  check "metadata full row"
    (text ~width:80 ~terminal_width:80 state
     = "Build auto \u{00b7} model-x prov \u{00b7} high");
  check "metadata sheds auto first"
    (text ~width:31 ~terminal_width:80 state
     = "Build \u{00b7} model-x prov \u{00b7} high");
  check "metadata sheds provider second"
    (text ~width:26 ~terminal_width:80 state
     = "Build \u{00b7} model-x \u{00b7} high");
  check "metadata narrow terminal drops agent and provider"
    (text ~width:80 ~terminal_width:43 state
     = "auto model-x \u{00b7} high");
  check "metadata shell row"
    (text ~width:80 ~terminal_width:80 { state with mode = Tui.Shell }
     = "Shell");
  check "metadata no agent is blank"
    (text ~width:80 ~terminal_width:80
       (Tui.create ~agent:"" ~model:"model-x" session)
     = "");
  check "metadata no model reads connect"
    (text ~width:80 ~terminal_width:80 (Tui.create ~agent:"build" session)
     = "Build \u{00b7} No provider selected Connect a provider");
  let long =
    Tui.create ~agent:"build" ~model:(String.make 30 'a') session
  in
  let layout = Tui.metadata_layout ~width:20 ~terminal_width:80 long in
  check "metadata truncates the model to the room"
    (layout.m_model = String.make 11 'a' ^ "\u{2026}"
    && not layout.m_auto && layout.m_provider = "")

(* --- routes/home.tsx placeholders --- *)

let () =
  let session = Session.create_new ~title:"Par610" () in
  let state =
    { (Tui.create session) with placeholder_index = 0 }
  in
  check "home placeholder normal"
    (Tui.placeholder_text state
     = "Ask anything\u{2026} \"Fix a TODO in the codebase\"");
  check "home placeholder shell"
    (Tui.placeholder_text { state with mode = Tui.Shell }
     = "Run a command\u{2026} \"ls -la\"");
  check "home placeholder index wraps"
    (Tui.placeholder_text
       { state with mode = Tui.Shell; placeholder_index = 4 }
     = "Run a command\u{2026} \"git status\"");
  let visible = Tui.placeholder_visible ~terminal_width:44 state in
  check "home placeholder truncates to the prompt room"
    (Tui.text_width visible <= 35
    && not (String.ends_with ~suffix:" " visible))

(* --- feature-plugins/prompt/{btw,goal}.tsx dialog heights,
       labels and actions --- *)

let () =
  check "btw height floor"
    (Tui_screens.btw_max_height ~terminal_height:10 = 8
    && Tui_screens.btw_max_height ~terminal_height:20 = 12
    && Tui_screens.btw_max_height ~terminal_height:100 = 60);
  check "goal height formula"
    (Tui_screens.goal_max_height ~terminal_height:10 = 3
    && Tui_screens.goal_max_height ~terminal_height:20 = 7
    && Tui_screens.goal_max_height ~terminal_height:40 = 22
    && Tui_screens.goal_max_height ~terminal_height:100 = 60);
  check "goal footer labels"
    (Tui_screens.goal_footer_label Tui_screens.Goal_active
     = "\u{25ce} goal"
    && Tui_screens.goal_footer_label Tui_screens.Goal_paused
       = "\u{25ce} goal paused"
    && Tui_screens.goal_footer_label Tui_screens.Goal_complete
       = "\u{25ce} goal met");
  check "goal dialog actions by status"
    (Tui_screens.goal_actions Tui_screens.Goal_active
     = [ ("pause", "p"); ("clear", "x") ]
    && Tui_screens.goal_actions Tui_screens.Goal_paused
       = [ ("resume", "r"); ("clear", "x") ]
    && Tui_screens.goal_actions Tui_screens.Goal_complete
       = [ ("clear", "x") ])

(* --- prompt/content.ts normalizePromptContent via the editor
       result: empty content keeps the prompt, a lone newline
       clears it --- *)

let () =
  let norm = Tui_input.normalize_editor_content in
  check "editor single trailing newline is the editor's"
    (norm "a\n" = "a" && norm "a\r\n" = "a" && norm "\n" = "");
  check "editor multiline keeps its trailing newline"
    (norm "a\nb\n" = "a\nb\n" && norm "a\n\n" = "a\n\n");
  check "editor lone carriage return stays" (norm "a\r" = "a\r");
  let state = Tui_input.of_text "draft" in
  check "editor empty result keeps the prompt"
    ((Tui_input.apply_editor_result state (Some "")).text = "draft"
    && (Tui_input.apply_editor_result state None).text = "draft");
  check "editor lone newline clears the prompt"
    ((Tui_input.apply_editor_result state (Some "\n")).text = "")

(* --- prompt/display.ts triggers and prompt/parse.ts slash head --- *)

let () =
  let mention text =
    Tui_input.mention_trigger text (String.length text)
  in
  check "mention trigger after space" (mention "hi @fi" = Some 3);
  check "mention trigger needs whitespace before"
    (mention "a@fi" = None);
  check "mention trigger is the last at" (mention "@fi @se" = Some 4);
  check "mention trigger whitespace in query hides"
    (mention "hi @fi there" = None);
  let slash text = Tui_input.slash_trigger text (String.length text) in
  check "slash trigger at start" (slash "/mo" = Some 0);
  check "slash trigger after space" (slash " /mo" = Some 1);
  check "slash trigger inner slash hides" (slash "/a/b" = None);
  check "slash trigger needs whitespace before" (slash "a/b" = None);
  check "slash trigger last candidate" (slash "x /a /b" = Some 5);
  check "slash trigger whitespace in query hides" (slash "/a b" = None);
  check "slash head one separator"
    (Tui_input.slash_head_js "/cd  /tmp" = Some ("cd", " /tmp"));
  check "slash head bare" (Tui_input.slash_head_js "/" = Some ("", ""));
  check "slash head leading space is a prompt"
    (Tui_input.slash_head_js " /cd" = None);
  check "slash head nbsp separator"
    (Tui_input.slash_head_js "/cd\u{00a0}/tmp" = Some ("cd", "/tmp"))

(* --- component/prompt/autocomplete.tsx options composition:
       empty search uncapped, exact reference alone, nested
       reference direct entries, alias row relabel --- *)

let opt ?description ?(is_directory = false) ?(aliases = []) ?server_path
    ~kind ~display value =
  Tui_input.completion_option ?description ~is_directory ~aliases
    ?server_path ~kind ~display value

let refreshed text candidates =
  let state =
    Tui_input.refresh_autocomplete (Tui_input.of_text text) candidates
  in
  match state.autocomplete with
  | Some ac -> ac.options
  | None -> []

let () =
  let skills =
    List.init 12 (fun i ->
        let id = Printf.sprintf "skill%d" i in
        opt ~kind:Tui_input.OSkill ~display:("@" ^ id) id)
  in
  let files =
    List.init 3 (fun i ->
        let name = Printf.sprintf "file%d.txt" i in
        opt ~kind:Tui_input.OFile ~display:name name)
  in
  let options =
    refreshed "@"
      { Tui_input.no_candidates with skills; files }
  in
  check "empty reference search is uncapped"
    (List.length options = 15
    && (List.hd options).value = "skill0"
    && (List.nth options 12).value = "file0.txt");
  let references =
    [
      opt ~kind:Tui_input.OReference ~is_directory:true
        ~server_path:"/one" ~display:"@docs" "docs";
      opt ~kind:Tui_input.OReference ~is_directory:true
        ~server_path:"/two" ~display:"@docs" "docs";
    ]
  in
  let options =
    refreshed "@docs"
      { Tui_input.no_candidates with references; skills; files }
  in
  check "exact reference lists only its alias rows"
    (List.length options = 2
    && List.for_all
         (fun (o : Tui_input.completion_option) -> o.value = "docs")
         options);
  let nested_files =
    [
      opt ~kind:Tui_input.OReference ~display:"docs/a.txt" "docs/a.txt";
      opt ~kind:Tui_input.OReference ~is_directory:true
        ~display:"docs/sub/" "docs/sub/";
      opt ~kind:Tui_input.OReference ~display:"docs/sub/b.txt"
        "docs/sub/b.txt";
    ]
  in
  let candidates =
    {
      Tui_input.no_candidates with
      references = [ List.hd references ];
      files = nested_files;
    }
  in
  let values text =
    List.map
      (fun (o : Tui_input.completion_option) -> o.value)
      (refreshed text candidates)
  in
  check "nested reference lists direct entries"
    (values "@docs/" = [ "docs/a.txt"; "docs/sub/" ]);
  check "nested reference leaf is a substring"
    (values "@docs/su" = [ "docs/sub/" ]);
  check "nested reference descends"
    (values "@docs/sub/" = [ "docs/sub/b.txt" ]);
  check "nested reference dotdot lists nothing"
    (values "@docs/../" = []);
  let commands =
    [
      opt ~kind:Tui_input.OCommand ~display:"/b" "b";
      opt ~kind:Tui_input.OCommand ~display:"/a" "a";
    ]
  in
  check "empty command search sorted"
    (List.map
       (fun (o : Tui_input.completion_option) -> o.value)
       (refreshed "/" { Tui_input.no_candidates with commands })
     = [ "a"; "b" ]);
  let aliased =
    opt ~kind:Tui_input.OCommand ~aliases:[ "quit" ]
      ~display:"/exit     " "exit"
  in
  let filtered =
    Tui_input.filter_options Tui_input.Command "quit" [ aliased ]
  in
  check "alias search relabels the row at the same width"
    (match filtered with
     | [ row ] -> row.display = "/quit     "
     | _ -> false)

(* --- component/prompt/autocomplete.tsx insertPart: trailing
       space, skill duplicate, agent duplicate, file dedup --- *)

let select state mode index opt =
  let ac : Tui_input.autocomplete =
    {
      mode;
      index;
      query = "";
      options = [ opt ];
      selected = 0;
      failed = false;
      confirming = None;
    }
  in
  fst (Tui_input.autocomplete_select { state with autocomplete = Some ac })

let () =
  let file_opt =
    opt ~kind:Tui_input.OFile ~display:"file.txt" "file.txt"
  in
  let state =
    { (Tui_input.of_text "@fi x") with cursor = 3 }
  in
  let after = select state Tui_input.Reference 0 file_opt in
  check "insert part keeps an existing space"
    (after.text = "@file.txt x"
    && (List.hd after.mentions).stop = 9);
  let state =
    { (Tui_input.of_text "@fi\tx") with cursor = 3 }
  in
  let after = select state Tui_input.Reference 0 file_opt in
  check "insert part adds a space before a tab"
    (after.text = "@file.txt \tx");
  let skill_opt = opt ~kind:Tui_input.OSkill ~display:"@a" "a" in
  let state =
    {
      (Tui_input.of_text "@a") with
      mentions = [ mention Tui_input.Skill "a" 0 ];
    }
  in
  let after = select state Tui_input.Reference 0 skill_opt in
  check "attached skill inserts nothing and dismisses"
    (after.text = "@a" && after.autocomplete = None
    && after.dismissed = Some "@a");
  let agent_opt = opt ~kind:Tui_input.OAgent ~display:"@a" "a" in
  let state =
    {
      (Tui_input.of_text "@a @") with
      mentions = [ mention Tui_input.Agent "a" 0 ];
    }
  in
  let after = select state Tui_input.Reference 3 agent_opt in
  check "agent mentions duplicate"
    (List.length after.mentions = 2 && after.text = "@a @a ");
  let state =
    {
      (Tui_input.of_text "@file.txt @fi") with
      mentions = [ mention Tui_input.File "file.txt" 0 ];
    }
  in
  let after = select state Tui_input.Reference 10 file_opt in
  check "file mention moves instead of duplicating"
    (List.length after.mentions = 1
    && (List.hd after.mentions).start = 10
    && after.text = "@file.txt @file.txt ")

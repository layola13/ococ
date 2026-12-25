(* par674: composer/home rescan vs opencode v2.6.6 (source read
   as text only, never compiled or run:
   packages/tui/src/component/prompt/{index,autocomplete,
   metadata}.tsx, prompt/{attachment,directory-completion,
   display,history,parse,reference-completion}.ts/tsx,
   routes/home.tsx, feature-plugins/home/footer.tsx).

   No provable new 1:1 gap found in this lane (par650/par654/
   par662/par666/par670 had just rescanned the same surfaces;
   the editor-context subsystem and the composer draft media
   strip remain the known gaps recorded earlier, not new
   findings).  This test pins edge semantics probed in this
   lane; zero library change. *)

open Ocaml_opencode_lib

let check name cond = if not cond then failwith ("par674: " ^ name)

let popup text mode index opt =
  {
    (Tui_input.of_text text) with
    autocomplete =
      Some
        {
          Tui_input.mode;
          index;
          query = "";
          options = [ opt ];
          selected = 0;
          failed = false;
          confirming = None;
        };
  }

let option kind value =
  Tui_input.completion_option ~kind ~display:("@" ^ value) value

(* --- autocomplete.tsx insertPart needsSpace / dedup --- *)

let () =
  let agent = option Tui_input.OAgent "general" in
  (* needsSpace reads only the next cell: a following space is
     kept as the separator (cursor lands before it), a newline
     or tab still earns an inserted space *)
  let state, _ =
    Tui_input.autocomplete_select
      {
        (popup "@gen rest" Tui_input.Reference 0 agent) with
        cursor = 4;
      }
  in
  check "insert part before space"
    (state.text = "@general rest" && state.cursor = 8);
  let state, _ =
    Tui_input.autocomplete_select
      {
        (popup "@gen\nrest" Tui_input.Reference 0 agent) with
        cursor = 4;
      }
  in
  check "insert part before newline adds space"
    (state.text = "@general \nrest" && state.cursor = 9);
  let state, _ =
    Tui_input.autocomplete_select
      {
        (popup "@gen\trest" Tui_input.Reference 0 agent) with
        cursor = 4;
      }
  in
  check "insert part before tab adds space"
    (state.text = "@general \trest");
  (* agents are pushed again (insertPart has no agent dedup);
     only skills return early *)
  let mention : Tui_input.mention =
    {
      kind = Agent;
      name = "general";
      start = 0;
      stop = 8;
      text = "@general";
      path = None;
    }
  in
  let state =
    {
      (popup "@general @gen" Tui_input.Reference 9 agent) with
      mentions = [ mention ];
    }
  in
  let state, _ = Tui_input.autocomplete_select state in
  check "agent mention duplicates"
    (List.length state.mentions = 2 && state.text = "@general @general ");
  let skill = option Tui_input.OSkill "review" in
  let state =
    {
      (popup "@review @rev" Tui_input.Reference 8 skill) with
      mentions = [ { mention with kind = Skill; name = "review"; text = "@review" } ];
    }
  in
  let state, _ = Tui_input.autocomplete_select state in
  check "skill duplicate keeps typed token"
    (state.text = "@review @rev" && state.autocomplete = None
    && List.length state.mentions = 1)

(* --- autocomplete.tsx insertSlash / hide(removeToken) --- *)

let () =
  (* insertSlash deletes (0,0)..cursor and keeps the suffix *)
  let state =
    { (Tui_input.of_text "line1\n/modXYZ") with cursor = 10 }
  in
  let state = Tui_input.insert_slash state "model" in
  check "insert slash keeps suffix"
    (state.text = "/model XYZ" && state.cursor = 7);
  (* hide(true) removes the token only in command mode;
     reference and directory tokens stay as typed *)
  let opt = option Tui_input.OAgent "general" in
  let state =
    Tui_input.autocomplete_hide
      (popup "hi @gen" Tui_input.Reference 3 opt)
      true
  in
  check "hide reference keeps token"
    (state.text = "hi @gen" && state.autocomplete = None);
  let state =
    Tui_input.autocomplete_hide
      (popup "/cd sr" Tui_input.Directory 4 opt)
      true
  in
  check "hide directory keeps token" (state.text = "/cd sr");
  let state =
    {
      (popup "/modXYZ" Tui_input.Command 0 opt) with
      cursor = 4;
    }
  in
  let state = Tui_input.autocomplete_hide state true in
  check "hide command removes token keeps suffix"
    (state.text = "XYZ" && state.cursor = 0);
  let state =
    Tui_input.autocomplete_hide
      (popup "/mod" Tui_input.Command 0 opt)
      false
  in
  check "hide without remove keeps command" (state.text = "/mod")

(* --- autocomplete.tsx expandDirectory (tab) --- *)

let () =
  let dir value =
    Tui_input.completion_option ~kind:Tui_input.OFile ~is_directory:true
      ~display:value value
  in
  (* reference: displayText is trimEnd-ed first, so a trailing
     space in the value does not survive the expansion *)
  let state, _ =
    Tui_input.autocomplete_complete
      (popup "@sr" Tui_input.Reference 0 (dir "src/ "))
  in
  check "reference expand trims value" (state.text = "@src/");
  let state, _ =
    Tui_input.autocomplete_complete
      (popup "@sr" Tui_input.Reference 0 (dir "src"))
  in
  check "reference expand adds slash" (state.text = "@src/");
  (* directory: a leading @ of the value is stripped too, and
     the platform separator is appended *)
  let state, _ =
    Tui_input.autocomplete_complete
      (popup "/cd f" Tui_input.Directory 4 (dir "@foo"))
  in
  check "directory expand strips at" (state.text = "/cd foo/");
  let state, _ =
    Tui_input.autocomplete_complete
      (popup "/cd ~" Tui_input.Directory 4 (dir "~/foo/"))
  in
  check "directory expand keeps trailing slash"
    (state.text = "/cd ~/foo/");
  (* tab on a non-directory selects it instead *)
  let state, _ =
    Tui_input.autocomplete_complete
      (popup "@gen" Tui_input.Reference 0 (option Tui_input.OAgent "general"))
  in
  check "tab on agent selects" (state.text = "@general ")

(* --- autocomplete.tsx options: line range, ranking, filter --- *)

let () =
  let file value = option Tui_input.OFile value in
  let dir =
    Tui_input.completion_option ~kind:Tui_input.OFile ~is_directory:true
      ~display:"src/" "src/"
  in
  (* with_line_range: directories never take the suffix, a
     backwards range reads as open-ended (#9-), an equal range
     as one line *)
  let values query =
    List.map
      (fun (o : Tui_input.completion_option) -> o.value)
      (Tui_input.with_line_range query [ file "a.ts"; dir ])
  in
  check "line range file only" (values "a#3" = [ "a.ts#3"; "src/" ]);
  check "line range span" (values "a#3-5" = [ "a.ts#3-5"; "src/" ]);
  check "line range equal is one line"
    (values "a#3-3" = [ "a.ts#3"; "src/" ]);
  check "line range backwards is open"
    (values "a#9-2" = [ "a.ts#9-"; "src/" ]);
  check "line range absent" (values "a" = [ "a.ts"; "src/" ]);
  (* rank_files: reference entries never surface in the project
     listing, and an empty base caps at 20 in walked order *)
  let reference =
    Tui_input.completion_option ~kind:Tui_input.OReference
      ~display:"@docs/readme.md" "docs/readme.md"
  in
  let files =
    reference
    :: List.init 25 (fun i -> file (Printf.sprintf "f%02d.ts" i))
  in
  let ranked = Tui_input.rank_files "" files in
  check "rank empty caps and drops reference"
    (List.length ranked = 20
    && (List.hd ranked).value = "f00.ts");
  (* filter_options: description matches only for commands;
     a reference search never surfaces an option by its
     description alone *)
  let described =
    {
      (option Tui_input.OAgent "general") with
      description = Some "zebra helper";
    }
  in
  check "reference filter ignores description"
    (Tui_input.filter_options Tui_input.Reference "zebra" [ described ]
     = []);
  let command =
    {
      (Tui_input.completion_option ~kind:Tui_input.OCommand
         ~display:"/general" "general")
      with
      description = Some "zebra helper";
    }
  in
  check "command filter matches description"
    (List.length
       (Tui_input.filter_options Tui_input.Command "zebra" [ command ])
     = 1);
  (* matched alias display pads to the padded display length *)
  let exit =
    Tui_input.completion_option ~kind:Tui_input.OCommand
      ~aliases:[ "quit"; "q" ] ~display:"/exit      " "exit"
  in
  (match Tui_input.filter_options Tui_input.Command "quit" [ exit ] with
   | [ shown ] ->
       check "alias display padded"
           (shown.display = "/quit      "
           && String.length shown.display = String.length "/exit      ")
   | _ -> failwith "par674: alias display padded");
  (* empty message: command ignores a failed flag, reference
     and directory failures read as retryable errors *)
  check "empty message command failed"
    (Tui_input.autocomplete_empty_message ~failed:true Tui_input.Command
     = "No matching commands");
  check "empty message reference failed"
    (Tui_input.autocomplete_empty_message ~failed:true Tui_input.Reference
     = "Could not search files. Keep typing to try again.");
  check "empty message directory"
    (Tui_input.autocomplete_empty_message Tui_input.Directory
     = "No matching directories")

(* --- prompt/directory-completion.ts search shapes --- *)

let () =
  let search = Tui_input.directory_search ~root:"/proj/app" ~home:"/home/u" in
  (* "~//etc": the absolute parent discards home, the typed
     prefix keeps "~//" *)
  check "directory search tilde double slash"
    (search "~//etc" = ("/", "~//", "etc"));
  (* a parent chain must be the whole query: "../a/.." is an
     ordinary parent search whose leaf is ".." *)
  check "directory search mixed parent chain"
    (search "../a/.." = ("/proj/app/../a/", "../a/", ".."));
  check "directory search four dots" (search "...." = ("/proj/app", "", "...."));
  check "directory search parent chain"
    (search "../../.." = ("/proj/app/../../..", "../../../", ""));
  check "directory search tilde name"
    (search "~root" = ("/proj/app", "", "~root"))

(* --- prompt/history.tsx move / appendPrompt --- *)

let entry text mode : Tui_input.history_entry =
  { text; mode; pasted = []; mentions = []; files = []; raw = None }

let () =
  let history = [ entry "one" Normal; entry "two" Shell ] in
  let state = { (Tui_input.of_text "draft") with history } in
  (* an edited recalled entry refuses both directions while
     non-empty; clearing it lets the move through *)
  let state =
    {
      state with
      text = "edited";
      cursor = 6;
      history_index = -1;
      draft = Some (entry "draft" Normal);
    }
  in
  check "history edited refuses up"
    (Tui_input.history_move state (-1) = None);
  check "history edited refuses down"
    (Tui_input.history_move state 1 = None);
  let cleared = { state with text = ""; cursor = 0 } in
  (match Tui_input.history_move cleared 1 with
   | Some (restored, next) ->
       check "history cleared down restores draft"
         (restored.text = "draft" && next.history_index = 0
         && next.draft = None)
   | None -> failwith "par674: history cleared down restores draft");
  (* appendPrompt: an empty restored text still leaves the
     separator behind a draft, and the mode returns to normal *)
  let draft = { (Tui_input.of_text "hi") with mode = Shell } in
  let appended = Tui_input.append_entry draft (entry "" Normal) in
  check "append empty restored keeps separator"
    (appended.text = "hi\n\n" && appended.mode = Normal
    && appended.cursor = 4 && appended.restored = []);
  let appended = Tui_input.append_entry (Tui_input.of_text "") (entry "back" Shell) in
  check "append into empty draft"
    (appended.text = "back" && appended.mode = Normal
    && appended.restored = [ ("back", 0) ]);
  (* a mentionless chip (empty label at 0,0) does not shift on
     append; an empty-label chip elsewhere is a present mention
     and shifts like any other *)
  let chip label start stop : Tui_input.file_chip =
    {
      uri = "file:///x.png";
      name = None;
      description = None;
      path = None;
      server = None;
      label;
      start;
      stop;
    }
  in
  let restored =
    {
      (entry "back" Normal) with
      files = [ chip "" 0 0; chip "" 2 2; chip "[Image 1]" 0 9 ];
    }
  in
  let appended = Tui_input.append_entry (Tui_input.of_text "hi") restored in
  check "append chip shifting"
    (List.map
       (fun (f : Tui_input.file_chip) -> (f.start, f.stop))
       appended.files
     = [ (0, 0); (6, 6); (4, 13) ])

(* --- prompt/attachment.ts promptAttachmentLabel kinds --- *)

let () =
  let label = Prompt_attach.label_for [] in
  check "label pdf needs semicolon"
    (label "data:application/pdf;base64,AAA" = Some "[PDF 1]"
    && label "data:application/pdf" = None);
  check "label image bare data"
    (label "data:image/png" = Some "[Image 1]");
  check "label video file uppercase"
    (label "FILE:///tmp/clip.MP4" = Some "[Video 1]");
  check "label video file query is not video"
    (label "file:///tmp/clip.mp4?x=1" = None);
  check "label video data"
    (label "data:video/quicktime;base64,AAA" = Some "[Video 1]");
  (* reuse returns the existing mention text whatever it says,
     as long as uri and metadata match *)
  let existing : Tui_input.file_chip =
    {
      uri = "data:image/png;base64,AAA";
      name = Some "a.png";
      description = None;
      path = None;
      server = None;
      label = "[PDF 7]";
      start = 0;
      stop = 7;
    }
  in
  check "label reuse verbatim"
    (Prompt_attach.label_for ~name:"a.png" [ existing ]
       "data:image/png;base64,AAA"
     = Some "[PDF 7]");
  check "label reuse metadata differs"
    (Prompt_attach.label_for ~name:"b.png" [ existing ]
       "data:image/png;base64,AAA"
     = Some "[Image 1]")

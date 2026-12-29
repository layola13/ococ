(* Mini (direct interactive mode) mirroring opencode's mini frontend.
   See docs/MINI.md for original-source evidence. The original is a
   split-footer UI: immutable append-only scrollback above, a repainting
   footer (prompt + statusline) below. Rendering and key stepping are
   pure so they can be tested without a terminal; [run] is the loop. *)

type mode = Normal | Shell

type phase = Idle | Running

type entry_kind =
  | User
  | Assistant
  | Reasoning
  | Tool
  | System
  | Error_entry
  | Summary

(* [detail] carries structured extras for plugin frontends
   (tool input summary); host renderers read only its appended
   [_status] (entry_failed). *)
type entry = { kind : entry_kind; text : string; detail : string }

(* packages/cli/src/mini.ts MiniCommandInput + handler defaults:
   replay defaults true (config mini.replay, then true), replay-limit
   defaults to config mini.replay_limit, else 200 at the transport. *)
type options = {
  continue_ : bool;
  session_id : string option;
  fork : bool;
  replay : bool;
  replay_limit : int option;
  model : string option;
  agent : string option;
  prompt : string option;
  directory : string;
  version : string;
  mono : bool;
  footer_show : bool;
  splash_show : bool;
  show_timing : bool;
  demo : bool;
  (* footer settings: shell_output hide (default) / show,
     turn_summary show (default) / hide *)
  shell_output_show : bool;
  turn_summary_show : bool;
  (* runtime.boot.ts resolveMiniSettings: thinking show, tools hide *)
  thinking_show : bool;
  tools_show : bool;
  work_spinner : string;
  (* plugin frontend: per-turn token usage in the summary line *)
  show_tokens : bool;
}

let default_options =
  {
    continue_ = false;
    session_id = None;
    fork = false;
    replay = true;
    replay_limit = None;
    model = None;
    agent = None;
    prompt = None;
    directory = "";
    version = "";
    mono = false;
    footer_show = true;
    splash_show = true;
    show_timing = false;
    demo = false;
    shell_output_show = false;
    turn_summary_show = true;
    thinking_show = true;
    tools_show = false;
    work_spinner = "block-soft-slide";
    show_tokens = false;
  }

(* config/index.tsx MiniWorkSpinner literals *)
let work_spinners =
  [
    "block-soft-slide"; "block-soft-sweep"; "block-low-comet";
    "block-low-duet"; "block-shuttle"; "block-bridge"; "block-squeeze";
    "small-toggle"; "square-toggle"; "grow-shrink"; "quadrant-orbit";
    "crosshatch"; "density-wave"; "seed";
  ]

let default_replay_limit = 200

(* cli config mini section (tui/src/config/index.tsx Info.mini +
   cli/src/config/config.ts merge): cli.json deep-merged with
   OPENCODE_CLI_CONFIG_CONTENT (content wins per key, records merge
   recursively). A document whose mini section fails the schema
   (wrong literal/bool, replay_limit not a positive int) fails the
   whole Info decode in the original, so that document drops out
   and the other one stands. Unknown keys are ignored here (the
   schema decode is the boundary for the fields mini reads). *)
type mini_config = {
  cfg_replay : bool option;
  cfg_replay_limit : int option;
  cfg_mono : bool option;
  cfg_footer_show : bool option;
  cfg_splash_show : bool option;
  cfg_shell_output_show : bool option;
  cfg_turn_summary_show : bool option;
  cfg_thinking_show : bool option;
  cfg_tools_show : bool option;
  cfg_work_spinner : string option;
}

let empty_mini_config =
  {
    cfg_replay = None;
    cfg_replay_limit = None;
    cfg_mono = None;
    cfg_footer_show = None;
    cfg_splash_show = None;
    cfg_shell_output_show = None;
    cfg_turn_summary_show = None;
    cfg_thinking_show = None;
    cfg_tools_show = None;
    cfg_work_spinner = None;
  }

(* Some config when the document is a record whose mini section
   (if present) is schema-valid; None when it drops out. *)
let mini_config_of_json = function
  | Json.Object fields -> (
      match List.assoc_opt "mini" fields with
      | None -> Some empty_mini_config
      | Some (Json.Object mini) ->
          let valid = ref true in
          let show_hide key =
            match List.assoc_opt key mini with
            | None -> None
            | Some (Json.String "show") -> Some true
            | Some (Json.String "hide") -> Some false
            | Some _ ->
                valid := false;
                None
          in
          let bool_field key =
            match List.assoc_opt key mini with
            | None -> None
            | Some (Json.Bool value) -> Some value
            | Some _ ->
                valid := false;
                None
          in
          let replay_limit =
            match List.assoc_opt "replay_limit" mini with
            | None -> None
            | Some (Json.Number text) -> (
                (* Schema.Int accepts 5.0, rejects 1.5. *)
                match float_of_string_opt text with
                | Some n
                  when Float.is_finite n && Float.is_integer n && n > 0. ->
                    Some (int_of_float n)
                | _ ->
                    valid := false;
                    None)
            | Some _ ->
                valid := false;
                None
          in
          (* work_spinner is schema-checked even though the pure
             renderer does not animate it yet *)
          let work_spinner =
            match List.assoc_opt "work_spinner" mini with
            | None -> None
            | Some (Json.String value)
              when List.mem value
                     [
                       "block-soft-slide"; "block-soft-sweep";
                       "block-low-comet"; "block-low-duet"; "block-shuttle";
                       "block-bridge"; "block-squeeze"; "small-toggle";
                       "square-toggle"; "grow-shrink"; "quadrant-orbit";
                       "crosshatch"; "density-wave"; "seed";
                     ] ->
                Some value
            | Some _ ->
                valid := false;
                None
          in
          let config =
            {
              cfg_replay = bool_field "replay";
              cfg_replay_limit = replay_limit;
              cfg_mono = bool_field "mono";
              cfg_footer_show = show_hide "footer";
              cfg_splash_show = show_hide "splash";
              cfg_shell_output_show = show_hide "shell_output";
              cfg_turn_summary_show = show_hide "turn_summary";
              cfg_thinking_show = show_hide "thinking";
              cfg_tools_show = show_hide "tools";
              cfg_work_spinner = work_spinner;
            }
          in
          if !valid then Some config else None
      | Some _ -> None)
  | _ -> None

let mini_config_of_text text =
  match Json.parse text with
  | Ok json -> mini_config_of_json json
  | Error _ -> None

(* mergeRecords(file, content) restricted to the mini section:
   content keys win, absent keys keep the file value. A dropped
   (invalid) document contributes nothing. *)
let merge_mini_config file content =
  let pick a b = match b with Some _ -> b | None -> a in
  let file = Option.value file ~default:empty_mini_config in
  let content = Option.value content ~default:empty_mini_config in
  {
    cfg_replay = pick file.cfg_replay content.cfg_replay;
    cfg_replay_limit = pick file.cfg_replay_limit content.cfg_replay_limit;
    cfg_mono = pick file.cfg_mono content.cfg_mono;
    cfg_footer_show = pick file.cfg_footer_show content.cfg_footer_show;
    cfg_splash_show = pick file.cfg_splash_show content.cfg_splash_show;
    cfg_shell_output_show =
      pick file.cfg_shell_output_show content.cfg_shell_output_show;
    cfg_turn_summary_show =
      pick file.cfg_turn_summary_show content.cfg_turn_summary_show;
    cfg_thinking_show = pick file.cfg_thinking_show content.cfg_thinking_show;
    cfg_tools_show = pick file.cfg_tools_show content.cfg_tools_show;
    cfg_work_spinner = pick file.cfg_work_spinner content.cfg_work_spinner;
  }

(* handlers/mini.ts: replay = flag ?? config.mini.replay ?? true,
   replayLimit = flag ?? config.mini.replay_limit; the remaining
   settings resolve through resolveMiniSettings defaults, already
   in [options]. *)
let apply_mini_config options config ~flag_replay ~flag_replay_limit =
  let or_default value current = Option.value value ~default:current in
  {
    options with
    replay =
      (match flag_replay with
       | Some value -> value
       | None -> or_default config.cfg_replay true);
    replay_limit =
      (match flag_replay_limit with
       | Some _ -> flag_replay_limit
       | None -> config.cfg_replay_limit);
    mono = or_default config.cfg_mono options.mono;
    footer_show = or_default config.cfg_footer_show options.footer_show;
    splash_show = or_default config.cfg_splash_show options.splash_show;
    shell_output_show =
      or_default config.cfg_shell_output_show options.shell_output_show;
    turn_summary_show =
      or_default config.cfg_turn_summary_show options.turn_summary_show;
    thinking_show = or_default config.cfg_thinking_show options.thinking_show;
    tools_show = or_default config.cfg_tools_show options.tools_show;
    work_spinner = or_default config.cfg_work_spinner options.work_spinner;
  }
let history_limit = 200
let textarea_max_rows = 6
let footer_menu_rows = 8

(* packages/cli/src/mini.ts validate() + parseModel() error messages. *)
let validate_options options =
  match options.replay_limit with
  | Some limit when limit <= 0 ->
      Error "--replay-limit must be a positive integer"
  | _ ->
      if options.fork && not options.continue_ && options.session_id = None
      then Error "--fork requires --continue or --session"
      else
        match options.model with
        | None -> Ok ()
        | Some model -> (
            match Model_ref.parse model with
            | Ok _ -> Ok ()
            | Error _ ->
                Error "--model must use the format provider/model[#variant]")

(* packages/cli/src/mini.ts mergeInput: piped stdin, then --prompt.
   Both sides are truthiness-filtered (cli-rs mini stdin.rs
   merge_input filters empty on both), so an empty --prompt ""
   is no prompt at all: alone it merges to None, and beside
   piped text it adds no trailing blank line. *)
let merge_input piped prompt =
  match (prompt, piped) with
  | None, piped | Some "", piped ->
      (match piped with Some "" -> None | other -> other)
  | Some prompt, None -> Some prompt
  | Some prompt, Some "" -> Some prompt
  | Some prompt, Some piped -> Some (piped ^ "\n" ^ prompt)

(* One history entry's restorable draft (footer.prompt.tsx
   restore(value): shell mode plus the file/agent/skill parts;
   the stash is the same shape for the live draft). File parts
   ride as attachment chips (an @file mention's label is its
   mention text, so resubmit emits the same file shape);
   agent/skill parts ride as mentions. *)
type history_parts = {
  shell : bool;
  attachments : Tui_input.file_chip list;
  mentions : Tui_input.mention list;
}

let empty_history_parts = { shell = false; attachments = []; mentions = [] }

type state = {
  session : Session.t;
  options : options;
  input : string;
  cursor : int; (* code-point offset into input *)
  mode : mode;
  phase : phase;
  first : bool;
  agent : string;
  model : string;
  provider : string;
  variant : string option;
  status : string;
  notice : string;
  interrupt_armed : bool;
  exit_armed : bool;
  entries : entry list; (* scrollback, chronological *)
  history : string list; (* prompt history, chronological *)
  (* promptSame keys parallel to [history]: shell flag + the
     normalized part list, so push dedup compares the whole
     RunPrompt (prompt.shared.ts promptSame / parts.rs same),
     not the text alone. *)
  history_keys : string list;
  (* Restorable parts parallel to [history] (restore(value) on
     recall); a hand-built ring without them reads as plain
     normal prompts, like the keys. *)
  history_parts_list : history_parts list;
  history_index : int option;
  history_draft : string;
  (* stash: the live draft's parts, saved on the first Up and
     restored when stepping past the newest entry *)
  history_draft_parts : history_parts;
  (* current draft's agent/skill/file mentions as last restored
     or synced by the live layer (footer.prompt.tsx draft
     parts); the live layer adopts it after a history step *)
  draft_mentions : Tui_input.mention list;
  (* Pasted file attachments (footer.prompt.tsx draftParts file
     parts): chips whose label text sits in [input]; synced against
     the input text at submit (syncParts drops a chip whose label
     was edited away). *)
  attachments : Tui_input.file_chip list;
}

let trim = String.trim

(* cli-rs mini prompt/parts.rs: command and content checks trim
   with Rust str::trim (Unicode White_Space: NBSP/NEL/ideographic
   space count, U+FEFF does not) *)
let trim_rust = Fuzzy.trim_rust
let lower = String.lowercase_ascii

(* mini/theme.ts RunTheme tones over the default theme: splash
   label text.base + metadata text.muted, prompt rail agent
   categorical[400], input text.base, placeholder text.muted,
   statusline agent colored / model+keys text.base / separators
   and labels text.muted. Mono or NO_COLOR disables color. *)
let mini_theme = Tui_theme.default

let color_enabled state =
  (not state.options.mono) && Sys.getenv_opt "NO_COLOR" = None

let styled state fg text =
  Tui_theme.style ~enabled:(color_enabled state) ~fg text

let agent_color state =
  let index = match state.agent with "plan" -> 1 | _ -> 0 in
  let scales = mini_theme.categorical in
  Tui_theme.hue_get (List.nth scales (index mod List.length scales)) 400

(* footer.view labels are display names (Build · Big Pickle ·
   OpenCode), not ids; ids arriving here are titlecased per word,
   with the opencode provider spelled OpenCode. *)
let display_label id =
  match id with
  | "opencode" -> "OpenCode"
  | "big-pickle" -> "Big Pickle"
  | "openai" -> "OpenAI"
  | _ ->
      if String.contains id '-' || String.contains id '_' then id
      else if id = "" then id
      else
        String.make 1 (Char.uppercase_ascii id.[0])
        ^ String.sub id 1 (String.length id - 1)

(* prompt.shared.ts EXIT_COMMANDS / isExitCommand / isNewCommand /
   isCompactCommand *)
let is_exit_command input =
  let text = lower (trim_rust input) in
  text = ":q" || List.mem text [ "/exit"; "/quit"; "/q" ]

let is_new_command input = lower (trim_rust input) = "/new"
let is_compact_command input = lower (trim_rust input) = "/compact"
let is_settings_command input = lower (trim_rust input) = "/settings"

(* /memory on|off|status (user addition): returns the argument *)
let memory_command_args input =
  let text = trim input in
  if text = "/memory" then Some ""
  else if
    String.length text > 8
    && String.sub text 0 8 = "/memory "
  then Some (trim (String.sub text 8 (String.length text - 8)))
  else None
(* /fps on|off|status (user addition): returns the argument *)
let fps_command_args input =
  let text = trim input in
  if text = "/fps" then Some ""
  else if
    String.length text > 5 && String.sub text 0 5 = "/fps "
  then Some (trim (String.sub text 5 (String.length text - 5)))
  else None
let is_editor_command input = lower (trim_rust input) = "/editor"

(* /goal server command (parseSlashHead, case-sensitive) *)
let is_goal_command input =
  let text = trim input in
  text = "/goal"
  || (String.length text > 6
      && String.sub text 0 5 = "/goal"
      && (text.[5] = ' ' || text.[5] = '\t' || text.[5] = '\n'
         || text.[5] = '\r'))

let take_last limit list =
  let len = List.length list in
  if len <= limit then list
  else List.filteri (fun i _ -> i >= len - limit) list

(* stream-v2.transport.ts renderMessage over the projected
   messages: only user/assistant/compaction/skill/shell replay
   (bookkeeping rows render nothing and do not count toward the
   limit); user text renders when non-blank, then one image entry
   per visible image attachment (stream-v2.image.ts
   userImageCommits, deduplicated by mime+name+mention+data);
   skill rows only with tools shown; assistant text is suppressed
   when the message has tools and tools are hidden, reasoning only
   with thinking shown, tool rows only with tools shown, and the
   settled error last. *)
let file_json_string files key =
  match files with
  | Message.Object fields -> (
      match List.assoc_opt key fields with
      | Some (Message.String value) -> Some value
      | _ -> None)
  | _ -> None

let user_image_entries files =
  let images =
    Option.value files ~default:[]
    |> List.filter_map (fun file ->
           match file_json_string file "uri" with
           | Some uri
             when String.length uri > 11
                  && String.sub uri 0 11 = "data:image/" ->
               (* the mediatype runs to the first ';' or ','
                  ("data:image/gif,.." is gif, not the png
                  default a ';'-only scan fell back to) *)
               let mime =
                 let stop =
                   match
                     ( String.index_opt uri ';',
                       String.index_opt uri ',' )
                   with
                   | Some a, Some b -> min a b
                   | Some a, None -> a
                   | None, Some b -> b
                   | None, None -> String.length uri
                 in
                 String.sub uri 5 (stop - 5)
               in
               let mention =
                 match file with
                 | Message.Object fields -> (
                     match List.assoc_opt "mention" fields with
                     | Some mention -> file_json_string mention "text"
                     | None -> None)
                 | _ -> None
               in
               Some
                 ( mime,
                   file_json_string file "name",
                   file_json_string file "description",
                   mention,
                   uri )
           | _ -> None)
  in
  let deduped =
    List.fold_left
      (fun acc ((mime, name, description, mention, uri) as image) ->
        (* prompt/attachment.ts deduplicateVisibleImages: only
           inline images whose mention text is truthy dedupe,
           on [mime, name ?? null, description ?? null,
           mention.text] + payload -- a differing description
           or an empty mention text keeps both copies *)
        if
          (match mention with Some text -> text <> "" | None -> false)
          && List.exists
               (fun (m, n, d, t, u) ->
                 m = mime && n = name && d = description && t = mention
                 && u = uri)
               acc
        then acc
        else acc @ [ image ])
      [] images
  in
  List.mapi
    (fun index (_mime, name, _description, mention, _uri) ->
      {
        kind = User;
        text =
          (match (name, mention) with
           | Some name, _ -> name
           | None, Some mention -> mention
           | None, None -> Printf.sprintf "[Image %d]" (index + 1));
        detail = "";
      })
    deduped


(* Structured tool input for plugin frontends (exec command,
   read/search targets, plan steps, patch diffs), as JSON. *)
let rec json_of_message_json = function
  | Message.Null -> Json.Null
  | Message.Bool b -> Json.Bool b
  | Message.Int i -> Json.Number (string_of_int i)
  | Message.Float f -> Json.Number (string_of_float f)
  | Message.String s -> Json.String s
  | Message.Array items -> Json.Array (List.map json_of_message_json items)
  | Message.Object fields ->
      Json.Object
        (List.map (fun (k, v) -> (k, json_of_message_json v)) fields)

(* Tool input JSON plus generic execution extras under
   underscore keys (status + result metadata such as shell exit
   code / edit file diffs) so plugin frontends can render
   outcome-aware cells. The appended [_status] is also the host
   renderers' toolState (entry_failed below): it sits after the
   input fields, so a tool input carrying its own [_status]
   never shadows the real outcome. *)
let tool_detail state =
  let input, status, metadata =
    match state with
    | Message.Streaming _ -> (None, "streaming", [])
    | Message.Running { input; metadata; _ } ->
        (Some input, "running", metadata)
    | Message.Completed { input; metadata; _ } ->
        (Some input, "completed", Option.value metadata ~default:[])
    | Message.Error { input; metadata; _ } ->
        (Some input, "error", Option.value metadata ~default:[])
  in
  match (input, state) with
  | None, Message.Streaming { input } -> input
  | _ ->
      let fields =
        List.map
          (fun (k, v) -> (k, json_of_message_json v))
          (Option.value input ~default:[])
      in
      Json.to_string
        (Json.Object
           (fields
           @ [
               ("_status", Json.String status);
               ( "_metadata",
                 Json.Object
                   (List.map
                      (fun (k, v) -> (k, json_of_message_json v))
                      metadata) );
             ]))

(* scrollback.shared.ts entryFailed: a tool commit whose
   toolState / part state is "error". Tool entries carry that
   state as tool_detail's appended [_status]; the last [_status]
   field decides, so an input field of the same name (earlier in
   the object) cannot spoof or mask the outcome. The substring
   precheck keeps non-failed entries parse-free: tool_detail
   serializes compactly, so a failed entry's detail always
   contains the needle, and only a possible failure pays the
   JSON parse that confirms it. *)
let entry_failed entry =
  entry.kind = Tool
  &&
  let needle = "\"_status\":\"error\"" in
  let n = String.length needle and h = String.length entry.detail in
  let rec contains i =
    i + n <= h && (String.sub entry.detail i n = needle || contains (i + 1))
  in
  contains 0
  &&
  match Json.parse entry.detail with
  | Ok (Json.Object fields) ->
      List.fold_left
        (fun acc (key, value) ->
          if key = "_status" then value = Json.String "error" else acc)
        false fields
  | _ -> false

let entries_of_message options message =
  match message with
  | Message.User { text; files; _ } ->
      (if trim text = "" then [] else [ { kind = User; text; detail = "" } ])
      @ user_image_entries files
  | Message.Skill { name; _ } ->
      if options.tools_show then
        [ { kind = System; text = Printf.sprintf "\xe2\x86\x92 Skill \"%s\"" name; detail = "" } ]
      else []
  | Message.Shell { command; status; exit; output; _ } ->
      let start = [ { kind = System; text = "$ " ^ command; detail = "" } ] in
      let body =
        match output with
        | Some output when options.shell_output_show && output.output <> "" ->
            [ { kind = System; text = String.trim output.output; detail = "" } ]
        | _ -> []
      in
      let terminal =
        if status = "exited" && exit = Some 0. then []
        else if status = "exited" then
          [
            {
              kind = Error_entry;
              text =
                Printf.sprintf "Shell exited with code %s"
                  (match exit with
                   | Some code -> string_of_int (int_of_float code)
                   | None -> "unknown");
              detail = "";
            };
          ]
        else if status = "running" then []
        else [ { kind = Error_entry; text = "Shell " ^ status; detail = "" } ]
      in
      start @ body @ terminal
  | Message.Compaction { status; _ } -> (
      let header = { kind = System; text = "Compaction"; detail = "" } in
      match status with
      | Message.Compaction_failed { error; _ } ->
          if error.Message.type_ = "aborted" then []
          else [ header; { kind = Error_entry; text = error.message; detail = "" } ]
      | Message.Compaction_running { summary }
      | Message.Compaction_completed { summary; _ } ->
          header
          :: (if summary = "" then []
              else [ { kind = Assistant; text = summary; detail = "" } ]))
  | Message.Assistant { content; error; _ } ->
      let has_tools =
        List.exists
          (function Message.Tool _ -> true | _ -> false)
          content
      in
      let entries =
        List.filter_map
          (function
            | Message.Text { text; _ } ->
                if text = "" || (has_tools && not options.tools_show) then
                  None
                else Some { kind = Assistant; text; detail = "" }
            | Message.Reasoning { text; _ } ->
                if trim text = "" || not options.thinking_show then None
                else
                  Some
                    {
                      kind = Reasoning;
                      text =
                        (if
                           String.length text >= 9
                           && String.sub text 0 9 = "Thinking:"
                         then text
                         else "Thinking: " ^ text);
                      detail = "";
                    }
            | Message.Tool { name; state; _ } ->
                if options.tools_show then
                  Some
                    {
                      kind = Tool;
                      text = name;
                      detail = tool_detail state;
                    }
                else None
            | Message.Compaction_part _ -> None)
          content
      in
      entries
      @ (match error with
         | Some error -> [ { kind = Error_entry; text = error.message; detail = "" } ]
         | None -> [])
  | _ -> []

let entry_of_message message =
  match entries_of_message default_options message with
  | entry :: _ -> entry
  | [] -> { kind = System; text = Message.text_of message; detail = "" }

(* projectedMessages: newest replay-limit replayed-type messages;
   the paging loop only changes how many pages are fetched, never
   which messages land. With --no-replay scrollback starts empty
   (history is still hydrated silently in the original, so prompt
   history and first-turn state are unaffected). *)
let replayed_type = function
  | "user" | "assistant" | "compaction" | "skill" | "shell" -> true
  | _ -> false

let replay_entries options session =
  if not options.replay then []
  else
    let limit =
      Option.value options.replay_limit ~default:default_replay_limit
    in
    Session.history session
    |> List.filter (fun message -> replayed_type (Message.type_name message))
    |> take_last limit
    |> List.concat_map (entries_of_message options)

(* session.shared.ts sessionHistory: user prompts with text or a
   file part, adjacent duplicates (text+parts) dropped, newest 200.
   Each entry keeps its promptSame key for push dedup and its
   parts for restore on recall.
   promptSame / RunPrompt::same compare the whole part list, so
   the dedup key is the normalized parts (prompt/parts.rs
   from_message: file uri from source.uri, else uri, else a
   data: URI built from mime+data; mime/name/description and the
   mention ride along; agents by name, skills by id, each with
   their mention) -- two prompts with the same text and file uri
   but a different filename, mime, mention, agent or skill are
   distinct history entries, not adjacent duplicates. *)
let history_parts_key files agents skills =
  let field json key =
    match json with
    | Message.Object fields -> List.assoc_opt key fields
    | _ -> None
  in
  let mention json =
    match
      ( field json "start",
        field json "end",
        file_json_string json "text" )
    with
    | Some (Message.Int start), Some (Message.Int stop), Some text
      when start >= 0 && stop >= 0 ->
        Json.Array
          [
            Json.Number (string_of_int start);
            Json.Number (string_of_int stop);
            Json.String text;
          ]
    | _ -> Json.Null
  in
  let opt_string = function
    | Some value -> Json.String value
    | None -> Json.Null
  in
  let file_part file =
    let uri =
      let source = Option.value (field file "source") ~default:Message.Null in
      match
        (if file_json_string source "type" = Some "uri" then
           file_json_string source "uri"
         else None)
      with
      | Some uri -> uri
      | None -> (
          match file_json_string file "uri" with
          | Some uri -> uri
          | None ->
              Printf.sprintf "data:%s;base64,%s"
                (Option.value (file_json_string file "mime") ~default:"")
                (Option.value (file_json_string file "data") ~default:""))
    in
    (* a pushed chip carries no mime field; its data: uri names
       it, as the loaded message's mime does *)
    let mime =
      match file_json_string file "mime" with
      | Some _ as mime -> mime
      | None ->
          if String.length uri > 5 && String.sub uri 0 5 = "data:" then
            match String.index_opt uri ';' with
            | Some stop when stop > 5 -> Some (String.sub uri 5 (stop - 5))
            | _ -> None
          else None
    in
    Json.Array
      [
        Json.String "file";
        Json.String uri;
        opt_string mime;
        opt_string (file_json_string file "name");
        opt_string (file_json_string file "description");
        mention (Option.value (field file "mention") ~default:Message.Null);
      ]
  in
  let named_part kind key item =
    Json.Array
      [
        Json.String kind;
        Json.String
          (Option.value (file_json_string item key) ~default:"");
        mention (Option.value (field item "mention") ~default:Message.Null);
      ]
  in
  Json.Array
    (List.map file_part (Option.value files ~default:[])
    @ List.map (named_part "agent" "name")
        (Option.value agents ~default:[])
    @ List.map (named_part "skill" "id")
        (Option.value skills ~default:[]))

(* The promptSame key of one history entry: mode plus parts.
   Loaded session prompts are normal-mode with no command
   (session.shared.ts messagePrompt); a pushed shell prompt
   differs from a normal one with the same text. *)
let history_key ~shell files agents skills =
  (if shell then "shell\n" else "normal\n")
  ^ Json.to_string (history_parts_key files agents skills)

(* messagePrompt parts as restorable draft parts: files become
   chips carrying their mention label (or none), agents/skills
   become mentions (mentionless ones keep empty text). *)
let history_parts_of_message files agents skills =
  let field json key =
    match json with
    | Message.Object fields -> List.assoc_opt key fields
    | _ -> None
  in
  let mention_of json =
    let mention =
      Option.value (field json "mention") ~default:Message.Null
    in
    match
      ( field mention "start",
        field mention "end",
        file_json_string mention "text" )
    with
    | Some (Message.Int start), Some (Message.Int stop), Some text
      when start >= 0 && stop >= 0 ->
        (start, stop, text)
    | _ -> (0, 0, "")
  in
  let file_chip file =
    let source = Option.value (field file "source") ~default:Message.Null in
    let uri =
      match
        (if file_json_string source "type" = Some "uri" then
           file_json_string source "uri"
         else None)
      with
      | Some uri -> uri
      | None -> (
          match file_json_string file "uri" with
          | Some uri -> uri
          | None ->
              Printf.sprintf "data:%s;base64,%s"
                (Option.value (file_json_string file "mime") ~default:"")
                (Option.value (file_json_string file "data") ~default:""))
    in
    let start, stop, label = mention_of file in
    {
      Tui_input.uri;
      name = file_json_string file "name";
      description = file_json_string file "description";
      path = None;
      server = None;
      label;
      start;
      stop;
    }
  in
  let named kind key item =
    let start, stop, text = mention_of item in
    {
      Tui_input.kind;
      name = Option.value (file_json_string item key) ~default:"";
      start;
      stop;
      text;
      path = None;
    }
  in
  {
    shell = false;
    attachments = List.map file_chip (Option.value files ~default:[]);
    mentions =
      List.map (named Tui_input.Agent "name")
        (Option.value agents ~default:[])
      @ List.map (named Tui_input.Skill "id")
          (Option.value skills ~default:[]);
  }

let prompt_history_entries_of_session session =
  Session.history session
  |> List.filter_map (function
       | Message.User { text; files; agents; skills; _ } ->
           let has_file =
             match files with Some (_ :: _) -> true | _ -> false
           in
           if trim_rust text = "" && not has_file then None
           else
             Some
               ( text,
                 history_key ~shell:false files agents skills,
                 history_parts_of_message files agents skills )
       | _ -> None)
  |> List.fold_left
       (fun acc item ->
         match List.rev acc with
         | last :: _ when last = item -> acc
         | _ -> acc @ [ item ])
       []
  |> take_last history_limit

let prompt_history_of_session session =
  List.map (fun (text, _, _) -> text) (prompt_history_entries_of_session session)

let create ?(options = default_options) session =
  let model, provider, variant =
    match options.model with
    | Some value -> (
        match Model_ref.parse value with
        | Ok ref -> (ref.Model_ref.model_id, ref.provider_id, ref.variant)
        | Error _ -> ("", "", None))
    | None -> ("", "", None)
  in
  let history_entries = prompt_history_entries_of_session session in
  {
    session;
    options;
    input = "";
    cursor = 0;
    mode = Normal;
    phase = Idle;
    first = Session.count session = 0;
    agent = Option.value options.agent ~default:Session.default_agent;
    model;
    provider;
    variant;
    status = "";
    notice = "";
    interrupt_armed = false;
    exit_armed = false;
    entries = replay_entries options session;
    history = List.map (fun (text, _, _) -> text) history_entries;
    history_keys = List.map (fun (_, key, _) -> key) history_entries;
    history_parts_list =
      List.map (fun (_, _, parts) -> parts) history_entries;
    history_index = None;
    history_draft = "";
    history_draft_parts = empty_history_parts;
    draft_mentions = [];
    attachments = [];
  }

(* --- pure rendering --- *)

let text_width = Tui.text_width
let truncate = Tui.truncate
let pad = Tui.pad

let clean_text text =
  let buf = Buffer.create (String.length text) in
  let rec go i =
    if i < String.length text then begin
      if text.[i] = '\r' then begin
        Buffer.add_char buf '\n';
        go (if i + 1 < String.length text && text.[i + 1] = '\n' then i + 2 else i + 1)
      end
      else begin
        Buffer.add_char buf text.[i];
        go (i + 1)
      end
    end
  in
  go 0;
  Buffer.contents buf

(* mini/mono.ts + cli-rs mini theme.rs mono_text/mono_prefix/
   mono_tool_text/mono_snapshot: mono scrollback is ASCII only.
   Streaming assistant/reasoning text expands known glyphs
   (mono_text: em dash "--", ellipsis "...", unknown "?");
   static entries (user/tool/system/error/summary, splash) go
   through the snapshot cell map instead, one ASCII cell per
   painted cell (ellipsis ".", wide glyph "? " keeping its two
   cells, box-drawing "-" / "|"). The cli-rs ascii table is the
   one used here: it has no ballot-box arm, so U+2610/U+2611
   read "?" where the TS markdown table expands "[ ]"/"[x]". *)
let mono_prefix_glyph cp =
  match cp with
  | 0x2192 -> Some "->"
  | 0x2190 -> Some "<-"
  | 0x2731 | 0x2699 | 0x25c8 | 0x25c9 | 0x27f3 -> Some "*"
  | 0x2716 | 0x2717 -> Some "!"
  | _ -> None

let mono_ascii cp =
  match mono_prefix_glyph cp with
  | Some _ as glyph -> glyph
  | None -> (
      match cp with
      | 0x00a0 -> Some " "
      | 0x00b7 | 0x2010 | 0x2011 | 0x2012 | 0x2013 -> Some "-"
      | 0x2014 -> Some "--"
      | 0x2018 | 0x2019 -> Some "'"
      | 0x201c | 0x201d -> Some "\""
      | 0x2022 -> Some "*"
      | 0x2026 -> Some "..."
      | 0x2191 -> Some "up"
      | 0x2193 -> Some "down"
      | _ -> None)

let mono_text value =
  Tui_util.codepoints value
  |> List.map (fun (cp, text) ->
         if cp = 0x09 || cp = 0x0a || (cp >= 0x20 && cp <= 0x7e) then text
         else Option.value (mono_ascii cp) ~default:"?")
  |> String.concat ""

let mono_prefix value mono =
  if not mono then value
  else
    match Tui_util.codepoints value with
    | (cp, text) :: _ -> (
        match mono_prefix_glyph cp with
        | Some glyph ->
            glyph
            ^ String.sub value (String.length text)
                (String.length value - String.length text)
        | None -> value)
    | [] -> value

let mono_tool_text value mono =
  let result = mono_prefix value mono in
  if not mono then result
  else
    let separator = " \xc2\xb7 " in
    let sep_len = String.length separator in
    let rec last index i =
      if i + sep_len > String.length result then index
      else if String.sub result i sep_len = separator then
        last (Some i) (i + 1)
      else last index (i + 1)
    in
    match last None 0 with
    | None -> result
    | Some index ->
        let head = String.sub result 0 index in
        let contains needle =
          let n = String.length needle in
          let rec go i =
            i + n <= String.length head
            && (String.sub head i n = needle || go (i + 1))
          in
          go 0
        in
        let questions =
          let suffix = " questions" in
          let n = String.length suffix in
          String.length head > n
          && String.sub head (String.length head - n) n = suffix
          &&
          let count = String.sub head 0 (String.length head - n) in
          String.for_all (fun c -> c >= '0' && c <= '9') count
        in
        if (not (contains " completed")) && head <> "patch" && not questions
        then result
        else
          head ^ " - "
          ^ String.sub result (index + sep_len)
              (String.length result - index - sep_len)

let mono_snapshot_text value =
  Tui_util.codepoints value
  |> List.map (fun (cp, text) ->
         if cp <= 0x7f then text
         else
           let cell =
             if cp = 0x2500 then "-"
             else if cp = 0x2502 then "|"
             else
               match mono_ascii cp with
               | Some ascii -> String.sub ascii 0 1
               | None -> "?"
           in
           let width = text_width text in
           if width <= 0 then ""
           else cell ^ String.make (width - 1) ' ')
  |> String.concat ""

(* splash.ts entrySplashLayout: stages label -> leaf -> version ->
   progressively longer paths (…/b/c) -> full detail, stopping at
   the first stage that does not fit (no backfilling). Label in
   splash right (text.base), metadata in splash left (text.muted).
   Height 2 with paddingTop 1. *)
let entry_splash_layout ~width ~version ~detail ~mono =
  let segments =
    String.split_on_char '/' detail
    |> List.concat_map (String.split_on_char '\\')
    |> List.filter (fun seg -> seg <> "")
  in
  let leaf =
    match List.rev segments with last :: _ -> last | [] -> detail
  in
  let separator = if mono then " - " else " \xc2\xb7 " in
  let ellipsis = if mono then "..." else "\xe2\x80\xa6" in
  let slash = if String.contains detail '\\' then "\\" else "/" in
  let paths =
    let rec suffixes index acc =
      if index >= List.length segments then acc
      else
        let path =
          ellipsis ^ slash
          ^ String.concat slash
              (List.filteri (fun i _ -> i >= index) segments)
        in
        suffixes (index + 1) (path :: acc)
    in
    (* segments.slice(1) mapped, reversed: shortest suffix first *)
    suffixes 1 []
    |> List.filter (fun path -> text_width path < text_width detail)
  in
  let label0 = truncate width "oc mini" in
  let stages =
    [ (Some (if mono then "[O] oc mini" else "\xe2\x96\xaa oc mini"), None, None) ]
    @ (if leaf <> "" then [ (None, None, Some leaf) ] else [])
    @ (if version <> "" then [ (None, Some version, None) ] else [])
    @ List.map
        (fun path -> (None, None, Some path))
        (paths @ if detail <> "" then [ detail ] else [])
  in
  let layout = ref (label0, "", "") in
  let metadata_of (_, version, path) =
    (if version <> "" then " v" ^ version else "")
    ^ if path <> "" then separator ^ path else ""
  in
  (try
     List.iter
       (fun (label, version, path) ->
         let cur_label, cur_version, cur_path = !layout in
         let next =
           ( Option.value label ~default:cur_label,
             Option.value version ~default:cur_version,
             Option.value path ~default:cur_path )
         in
         if text_width (let l, _, _ = next in l ^ metadata_of next) <= width
         then layout := next
         else raise Exit)
       stages
   with Exit -> ());
  let label, _, _ = !layout in
  (label, metadata_of !layout)

let entry_splash_lines ~width state =
  if not state.options.splash_show then []
  else
    let label, metadata =
      entry_splash_layout ~width ~version:state.options.version
        ~detail:state.options.directory ~mono:state.options.mono
    in
    let colored =
      styled state mini_theme.text_base label
      ^ styled state mini_theme.text_muted metadata
    in
    let lines = [ pad width ""; pad width colored ] in
    if state.options.mono then List.map mono_snapshot_text lines else lines

(* splash.rs title(): split_whitespace (Rust Unicode White_Space,
   so NBSP/NEL/ideographic runs collapse too, FEFF does not) joined
   with one space, fallback, then truncate to 50 *characters*
   (select::truncate / mono_truncate count chars, not display
   width: a 30-char wide title stays whole). *)
let splash_title text mono =
  let value = String.concat " " (Fuzzy.split_rust_whitespace text) in
  if value = "" then "Untitled session"
  else
    let chars = List.map snd (Tui_util.codepoints value) in
    if List.length chars <= 50 then value
    else if mono then
      String.concat "" (List.filteri (fun i _ -> i < 47) chars) ^ "..."
    else
      String.concat "" (List.filteri (fun i _ -> i < 49) chars)
      ^ "\xe2\x80\xa6"

(* shell.rs is_fallback_title / splashTitle: a stored
   "New|Child session - <ISO stamp>" title is the timestamped
   fallback, not a real title, so the exit splash reads the
   first prompt in the history ring instead; with no history
   text the fallback title itself shows. Any other stored
   title (an empty one included, cli-rs filter) wins as-is. *)
let is_fallback_title title =
  let stamp =
    let strip prefix =
      let len = String.length prefix in
      if String.length title >= len && String.sub title 0 len = prefix
      then Some (String.sub title len (String.length title - len))
      else None
    in
    match strip "New session - " with
    | Some _ as found -> found
    | None -> strip "Child session - "
  in
  match stamp with
  | None -> false
  | Some stamp ->
      let shape = "0000-00-00T00:00:00.000Z" in
      String.length stamp = String.length shape
      &&
      let rec go i =
        i >= String.length shape
        || (let have = stamp.[i] and want = shape.[i] in
            (if want = '0' then have >= '0' && have <= '9'
             else have = want)
            && go (i + 1))
      in
      go 0

(* splash.ts exitSplash: go.right logo rows (slice 1) at left,
   Session/Continue beside them; narrow drops to the wrapped
   command only. *)
let exit_splash_lines ~width state =
  let raw_title =
    match state.session.Session.title with
    | Some title when not (is_fallback_title title) -> title
    | stored -> (
        match
          List.find_opt (fun text -> trim_rust text <> "") state.history
        with
        | Some text -> text
        | None -> Option.value stored ~default:"")
  in
  let title = splash_title raw_title state.options.mono in
  let command = "opencode mini -s " ^ Session.id state.session in
  let mark =
    if state.options.mono then [ "[O]" ]
    else [ "\xe2\x96\x88\xe2\x96\x80\xe2\x96\x80\xe2\x96\x88";
           "\xe2\x96\x88__\xe2\x96\x88";
           "\xe2\x96\x80\xe2\x96\x80\xe2\x96\x80\xe2\x96\x80" ]
  in
  let body_left = text_width (List.hd mark) + 2 in
  let label = "Continue " in
  let wide = body_left + text_width (label ^ command) <= width in
  let lines =
  if not wide then
    (* command wraps by char at full width, bold right tone *)
    let rec wrap text acc =
      if text_width text <= width then List.rev (text :: acc)
      else
        let head = truncate width text in
        wrap
          (String.sub text (String.length head)
             (String.length text - String.length head))
          (head :: acc)
    in
    pad width ""
    :: List.map
         (fun line ->
           pad width
             (Tui_theme.style ~enabled:(color_enabled state)
                ~fg:mini_theme.text_base ~bold:true line))
         (wrap command [])
  else
    let draw row =
      (* cells(): _ full shadow bg, ^ mix, ~ top shadow fg *)
      let buf = Buffer.create 64 in
      let rec go i =
        if i < String.length row then
          let c = row.[i] in
          if c = '_' then begin
            Buffer.add_string buf
              (Tui_theme.style ~enabled:(color_enabled state)
                 ~fg:mini_theme.text_muted
                 ~bg:mini_theme.background_raised_base " ");
            go (i + 1)
          end
          else if c = '^' then begin
            Buffer.add_string buf
              (Tui_theme.style ~enabled:(color_enabled state)
                 ~fg:mini_theme.text_muted
                 ~bg:mini_theme.background_raised_base "\xe2\x96\x80");
            go (i + 1)
          end
          else if c = '~' then begin
            Buffer.add_string buf
              (Tui_theme.style ~enabled:(color_enabled state)
                 ~fg:mini_theme.background_raised_base "\xe2\x96\x80");
            go (i + 1)
          end
          else begin
            let step =
              let code = Char.code c in
              if code < 0x80 then 1
              else if code < 0xE0 then 2
              else if code < 0xF0 then 3
              else 4
            in
            Buffer.add_string buf
              (styled state mini_theme.text_muted
                 (String.sub row i step));
            go (i + step)
          end
      in
      go 0;
      Buffer.contents buf
    in
    (* height = top(1) + max(mark rows, 2): the mono "[O]" mark
       is one row, so the Continue row sits under a blank mark
       cell instead of dropping with the second logo row *)
    let rows =
      List.init (max (List.length mark) 2) (fun index ->
          let row =
            match List.nth_opt mark index with Some row -> row | None -> ""
          in
          let side =
            if index = 0 then
              styled state mini_theme.text_muted "Session  "
              ^ Tui_theme.style ~enabled:(color_enabled state)
                  ~fg:mini_theme.text_base ~bold:true title
            else if index = 1 then
              styled state mini_theme.text_muted label
              ^ Tui_theme.style ~enabled:(color_enabled state)
                  ~fg:mini_theme.text_base ~bold:true command
            else ""
          in
          let drawn = draw row in
          pad width
            (drawn
            ^ String.make (max 0 (body_left - text_width drawn)) ' '
            ^ side))
    in
    pad width "" :: rows
  in
  if state.options.mono then List.map mono_snapshot_text lines else lines

(* entry.body.ts / cli-rs scrollback.rs entry_body: user
   "› text" (mono "> text") behind any leading newlines,
   assistant markdown as-is, reasoning "Thinking:" mark (the
   rest trim_start-ed, one space after the mark), system/error
   trimmed with a mono prefix glyph, tool mono_tool_text.
   Trims are Rust str::trim (NBSP/NEL count, FEFF does not).
   Mono: assistant/reasoning stream through mono_text, the
   static kinds through the snapshot cell map after wrapping. *)
let entry_lines ~width ~mono entry =
  let raw = clean_text entry.text in
  let leading_newlines text =
    let rec count i =
      if i < String.length text && text.[i] = '\n' then count (i + 1) else i
    in
    let n = count 0 in
    (String.sub text 0 n, String.sub text n (String.length text - n))
  in
  let trim_start_rust text =
    let rec drop = function
      | (cp, _) :: rest when Fuzzy.is_rust_whitespace cp -> drop rest
      | rest -> rest
    in
    Tui_util.codepoints text |> drop |> List.map snd |> String.concat ""
  in
  let body =
    match entry.kind with
    | User ->
        if trim_rust raw = "" then ""
        else
          let lead, rest = leading_newlines raw in
          lead ^ (if mono then "> " else "› ") ^ rest
    | Reasoning ->
        let clean =
          let needle = "[REDACTED]" in
          let rec strip s =
            let h = String.length s and n = String.length needle in
            let rec find i =
              if i + n > h then None
              else if String.sub s i n = needle then Some i
              else find (i + 1)
            in
            match find 0 with
            | None -> s
            | Some i ->
                strip (String.sub s 0 i ^ String.sub s (i + n) (h - i - n))
          in
          strip raw
        in
        if clean = "" then ""
        else
          let lead, rest = leading_newlines clean in
          if String.length rest >= 9 && String.sub rest 0 9 = "Thinking:"
          then
            lead ^ "Thinking: "
            ^ trim_start_rust
                (String.sub rest 9 (String.length rest - 9))
          else clean
    | System | Error_entry -> mono_prefix (trim_rust raw) mono
    | Summary -> trim_rust raw
    | Tool -> mono_tool_text raw mono
    | Assistant -> raw
  in
  let body =
    if mono && (entry.kind = Assistant || entry.kind = Reasoning) then
      mono_text body
    else body
  in
  if body = "" then []
  else
    let enabled = (not mono) && Sys.getenv_opt "NO_COLOR" = None in
    (* scrollback.shared.ts entryLook over theme.ts entry tones:
       user text.base, assistant markdown.text, reasoning/tool/
       system (incl. the final summary) text.muted, error
       feedback.error + BOLD. Tool start shares the muted body
       tone; a failed tool commit (entryFailed) is bold error,
       checked before the tool/system arms. *)
    let failed = entry_failed entry in
    let fg =
      if failed then mini_theme.text_feedback_error.base
      else
        match entry.kind with
        | Error_entry -> mini_theme.text_feedback_error.base
        | Reasoning | System | Summary | Tool -> mini_theme.text_muted
        | Assistant -> mini_theme.markdown.text
        | User -> mini_theme.text_base
    in
    let bold = failed || entry.kind = Error_entry in
    (* scrollback word-wraps long lines instead of truncating
       them (split-footer scrollback reflows at terminal width) *)
    String.split_on_char '\n' body
    |> List.concat_map (fun line ->
           if line = "" then [ "" ]
           else
             Tui_util.wrap_rows (max 1 width) line
             |> List.map (fun (a, b) -> String.sub line a (b - a)))
    |> List.map (fun line ->
           let line =
             if
               mono && entry.kind <> Assistant && entry.kind <> Reasoning
             then mono_snapshot_text line
             else line
           in
           pad width (Tui_theme.style ~enabled ~fg ~bold line))

let scrollback_lines ~width state =
  entry_splash_lines ~width state
  @ List.concat_map
      (entry_lines ~width ~mono:state.options.mono)
      state.entries

(* footer.prompt.tsx placeholder *)
let placeholder_text state =
  match state.mode with
  | Shell -> I18n.tr "Run a command" ^ "… \"git status\""
  | Normal ->
      if not state.first then ""
      else
        I18n.tr "Ask anything, / for commands, @ for context"
        ^ if state.options.mono then "..." else "…"

(* --- generic plugin frontend layout descriptor ---
   A TUI plugin may request a frontend switch (dispatch_result
   mode) together with a layout descriptor (dispatch_result
   layout.frontend): the host re-enters the waterfall frontend
   on the same session and renders it through this descriptor
   instead of the built-in mini chrome. The descriptor is
   data only -- header template lines, per-kind transcript
   prefixes, composer prompt/placeholder, footer templates and
   a working label -- so a plugin can present a genuinely
   different TUI layout (header/composer/status/transcript)
   without host code knowing which plugin it is. Templates
   substitute {model} {provider} {agent} {directory} {version}
   {tokens}. [exit_slashes] names slash commands that leave the
   layout frontend back to the original opencode frontend. *)
type frontend_layout = {
  header : string list;
  user_prefix : string;
  assistant_prefix : string;
  tool_prefix : string;
  reasoning_prefix : string;
  system_prefix : string;
  error_prefix : string;
  summary_prefix : string;
  composer_prompt : string;
  placeholder : string;
  footer_left : string;
  footer_right : string;
  working_label : string;
  accent : Tui_theme.color option;
  exit_slashes : string list;
}

let layout_of_json = function
  | Json.Object fields ->
      let str name default =
        match List.assoc_opt name fields with
        | Some (Json.String value) -> value
        | _ -> default
      in
      let strs name =
        match List.assoc_opt name fields with
        | Some (Json.Array items) ->
            List.filter_map
              (function Json.String value -> Some value | _ -> None)
              items
        | _ -> []
      in
      let accent =
        match List.assoc_opt "accent" fields with
        | Some (Json.String hex) -> (
            try Some (Tui_theme.of_hex hex) with _ -> None)
        | _ -> None
      in
      Some
        {
          header = strs "header";
          user_prefix = str "userPrefix" "› ";
          assistant_prefix = str "assistantPrefix" "• ";
          tool_prefix = str "toolPrefix" "• ";
          reasoning_prefix = str "reasoningPrefix" "• ";
          system_prefix = str "systemPrefix" "• ";
          error_prefix = str "errorPrefix" "■ ";
          summary_prefix = str "summaryPrefix" "• ";
          composer_prompt = str "composerPrompt" "› ";
          placeholder = str "placeholder" "";
          footer_left = str "footerLeft" "";
          footer_right = str "footerRight" "{model} · {directory}";
          working_label = str "workingLabel" "• Working";
          accent;
          exit_slashes = strs "exitSlashes";
        }
  | _ -> None

let layout_substitute ~model ~provider ~agent ~directory ~version ~tokens
    template =
  let replacements =
    [
      ("{model}", model);
      ("{provider}", provider);
      ("{agent}", agent);
      ("{directory}", directory);
      ("{version}", version);
      ("{tokens}", tokens);
    ]
  in
  List.fold_left
    (fun acc (needle, value) ->
      let n = String.length needle in
      let buf = Buffer.create (String.length acc) in
      let rec go i =
        if i >= String.length acc then ()
        else if
          i + n <= String.length acc && String.sub acc i n = needle
        then begin
          Buffer.add_string buf value;
          go (i + n)
        end
        else begin
          Buffer.add_char buf acc.[i];
          go (i + 1)
        end
      in
      go 0;
      Buffer.contents buf)
    template replacements

let layout_header_lines ~width layout ~model ~provider ~agent ~directory
    ~version =
  List.map
    (fun line ->
      let line =
        layout_substitute ~model ~provider ~agent ~directory ~version
          ~tokens:"" line
      in
      pad width
        (match layout.accent with
         | Some accent ->
             (* accent the leading marker token, rest plain *)
             let marker_end =
               match String.index_opt line ' ' with
               | Some i -> i
               | None -> String.length line
             in
             Tui_theme.style ~fg:accent ~bold:true
               (String.sub line 0 marker_end)
             ^ String.sub line marker_end
                 (String.length line - marker_end)
         | None -> line))
    layout.header

let layout_entry_lines ~width ~mono layout entry =
  let raw = clean_text entry.text in
  let prefix, body =
    match entry.kind with
    | User -> (layout.user_prefix, raw)
    | Assistant -> (layout.assistant_prefix, raw)
    | Tool -> (layout.tool_prefix, raw)
    | Reasoning ->
        let body =
          if
            String.length raw >= 9
            && String.sub raw 0 9 = "Thinking:"
          then trim (String.sub raw 9 (String.length raw - 9))
          else raw
        in
        (layout.reasoning_prefix, body)
    | System -> (layout.system_prefix, trim raw)
    | Error_entry -> (layout.error_prefix, raw)
    | Summary -> (layout.summary_prefix, trim raw)
  in
  if trim body = "" then []
  else
    let enabled = (not mono) && Sys.getenv_opt "NO_COLOR" = None in
    let fg =
      match entry.kind with
      | Error_entry -> mini_theme.text_feedback_error.base
      | Reasoning | System | Summary -> mini_theme.text_muted
      | User | Assistant | Tool -> mini_theme.text_base
    in
    let prefix_width = text_width prefix in
    let continuation = String.make prefix_width ' ' in
    let first = ref true in
    String.split_on_char '\n' body
    |> List.concat_map (fun line ->
           if line = "" then [ "" ]
           else
             Tui_util.wrap_rows (max 1 (width - prefix_width)) line
             |> List.map (fun (a, b) -> String.sub line a (b - a)))
    |> List.map (fun line ->
           let lead = if !first then prefix else continuation in
           first := false;
           pad width
             (Tui_theme.style ~enabled
                ~fg:(Option.value layout.accent ~default:fg)
                ~bold:(entry.kind = User)
                lead
              ^ Tui_theme.style ~enabled ~fg line))

let layout_composer_line ~width layout state =
  pad width
    (Tui_theme.style ~enabled:(color_enabled state)
       ~fg:(Option.value layout.accent ~default:mini_theme.text_base)
       ~bold:true layout.composer_prompt
     ^
     if state.input = "" then
       styled state mini_theme.text_muted layout.placeholder
     else state.input)

let layout_footer_line ~width layout ~model ~provider ~agent ~directory
    ~version ~tokens =
  let subst =
    layout_substitute ~model ~provider ~agent ~directory ~version ~tokens
  in
  let left = subst layout.footer_left in
  let right = subst layout.footer_right in
  let gap =
    max 1 (width - text_width left - text_width right)
  in
  pad width
    (Tui_theme.style ~fg:mini_theme.text_muted left
     ^ String.make gap ' '
     ^ Tui_theme.style ~fg:mini_theme.text_muted right)

(* footerPromptLayout: padding 1 when height >= max rows + 4,
   textarea 1..6 rows. *)
let prompt_padding ~height =
  if height >= textarea_max_rows + footer_menu_rows + 4 then 1 else 0

let prompt_lines ~width ~height state =
  let padding = prompt_padding ~height in
  let rail = if state.options.mono then "|" else "┃" in
  let shown =
    if state.input = "" then placeholder_text state else state.input
  in
  let lines =
    if state.input = "" then [ shown ]
    else
      (* textarea soft wrap within the footer prompt *)
      Tui_util.wrap_rows (max 1 (width - 2)) shown
      |> List.map (fun (a, b) -> String.sub shown a (b - a))
  in
  let lines = take_last textarea_max_rows lines in
  let body =
    List.map
      (fun line ->
        let fg =
          if state.input = "" then mini_theme.text_muted
          else mini_theme.text_base
        in
        pad width
          (styled state (agent_color state) rail
          ^ " "
          ^ styled state fg line))
      lines
  in
  let blank = pad width "" in
  (if padding = 1 then [ blank ] else [])
  @ body
  @ if padding = 1 then [ blank ] else []

(* ui/one-cell-motion.ts WORK_SPINNERS + oneCellFrame, and
   ui/subcell.ts octantGlyph: the busy statusline spinner is a
   one-cell animation chosen by the work_spinner setting (mono
   is SEED_MONO), aged from the turn start. Frame levels only
   modulate the glyph alpha in the original; the glyph itself
   is what a cell renderer can show, so levels are not ported. *)
type one_cell_motion = {
  motion_frames : string list;
  motion_interval : int; (* ms per frame *)
  motion_intro : (string list * int) option;
  motion_once : bool;
  motion_pace : (float * float * float * float) option;
    (* initial, final, after ms, duration ms *)
}

let octant_glyph mask =
  let reused =
    [
      (0x00, " "); (0x01, "\u{1cea8}"); (0x02, "\u{1ceab}");
      (0x03, "\u{1fb82}"); (0x05, "\u{2598}"); (0x0a, "\u{259d}");
      (0x0f, "\u{2580}"); (0x14, "\u{1fbe6}"); (0x28, "\u{1fbe7}");
      (0x3f, "\u{1fb85}"); (0x40, "\u{1cea3}"); (0x50, "\u{2596}");
      (0x55, "\u{258c}"); (0x5a, "\u{259e}"); (0x5f, "\u{259b}");
      (0x80, "\u{1cea0}"); (0xa0, "\u{2597}"); (0xa5, "\u{259a}");
      (0xaa, "\u{2590}"); (0xaf, "\u{259c}"); (0xc0, "\u{2582}");
      (0xf0, "\u{2584}"); (0xf5, "\u{2599}"); (0xfa, "\u{259f}");
      (0xfc, "\u{2586}"); (0xff, "\u{2588}");
    ]
  in
  match List.assoc_opt mask reused with
  | Some glyph -> glyph
  | None ->
      let below =
        List.length (List.filter (fun (value, _) -> value < mask) reused)
      in
      let buf = Buffer.create 4 in
      Buffer.add_utf_8_uchar buf (Uchar.of_int (0x1cd00 + mask - below));
      Buffer.contents buf

let work_pace = Some (1.2, 0.96, 30_000., 30_000.)

let one_cell_motion_of_name = function
  | "block-soft-sweep" ->
      {
        motion_frames =
          List.map octant_glyph
            [ 0x14; 0x14; 0x14; 0x1c; 0x3c; 0x38; 0x28; 0x28; 0x28;
              0x38; 0x3c; 0x1c ];
        motion_interval = 100;
        motion_intro = None;
        motion_once = false;
        motion_pace = work_pace;
      }
  | "block-low-comet" ->
      let lower = [ 2; 3; 5; 7; 6; 4 ] in
      {
        motion_frames =
          List.concat
            (List.mapi
               (fun index point ->
                 let at offset = List.nth lower ((index + offset) mod 6) in
                 let leading = (1 lsl point) lor (1 lsl at 5) in
                 let full = leading lor (1 lsl at 4) in
                 List.map octant_glyph [ full; full; full; leading; leading ])
               lower);
        motion_interval = 40;
        motion_intro = None;
        motion_once = false;
        motion_pace = work_pace;
      }
  | "block-low-duet" ->
      let lower = [ 2; 3; 5; 7; 6; 4 ] in
      {
        motion_frames =
          List.concat
            (List.mapi
               (fun index point ->
                 let heads = (1 lsl point) lor (1 lsl List.nth lower (index + 3)) in
                 let full =
                   heads
                   lor (1 lsl List.nth lower (index + 2))
                   lor (1 lsl List.nth lower (index + 5))
                 in
                 List.map octant_glyph [ full; full; full; heads ])
               [ 2; 3; 5 ]);
        motion_interval = 60;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "block-shuttle" ->
      {
        motion_frames = List.map octant_glyph [ 0x14; 0x28 ];
        motion_interval = 500;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "block-bridge" ->
      {
        motion_frames =
          List.map octant_glyph
            [ 0x14; 0x14; 0x14; 0x3c; 0x28; 0x28; 0x28; 0x3c ];
        motion_interval = 120;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "block-squeeze" ->
      {
        motion_frames =
          List.map octant_glyph
            [ 0x14; 0x14; 0x14; 0x10; 0x20; 0x28; 0x28; 0x28; 0x20;
              0x10 ];
        motion_interval = 100;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "small-toggle" ->
      {
        motion_frames = [ "\u{25ab}"; "\u{25aa}" ];
        motion_interval = 320;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "square-toggle" ->
      {
        motion_frames = [ "\u{25a1}"; "\u{25a0}" ];
        motion_interval = 500;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "grow-shrink" ->
      {
        motion_frames =
          [ "\u{25ab}"; "\u{25ab}"; "\u{25aa}"; "\u{25a0}"; "\u{25aa}" ];
        motion_interval = 180;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "quadrant-orbit" ->
      {
        motion_frames = [ "\u{2598}"; "\u{259d}"; "\u{2597}"; "\u{2596}" ];
        motion_interval = 160;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "crosshatch" ->
      {
        motion_frames = [ "\u{25a7}"; "\u{25a9}"; "\u{25a8}"; "\u{25a9}" ];
        motion_interval = 240;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "density-wave" ->
      {
        motion_frames =
          [ "\u{2591}"; "\u{2591}"; "\u{2591}"; "\u{2592}"; "\u{2593}";
            "\u{2588}"; "\u{2593}"; "\u{2592}" ];
        motion_interval = 160;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
  | "seed" ->
      {
        motion_frames = List.init 40 (fun _ -> "\u{25aa}");
        motion_interval = 40;
        motion_intro = Some (List.init 80 (fun _ -> "\u{25aa}"), 40);
        motion_once = false;
        motion_pace = Some (1.25, 0.5, 30_000., 30_000.);
      }
  | _ ->
      (* block-soft-slide, the default *)
      {
        motion_frames =
          List.map octant_glyph
            [ 0x14; 0x14; 0x14; 0x14; 0x14; 0x28; 0x28; 0x28; 0x28;
              0x28 ];
        motion_interval = 100;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }

(* oneCellFrame(animation, elapsed) glyph: intro clip first,
   pace integrates the changing rate so slowing down does not
   jump or restart the motion. *)
let one_cell_glyph motion elapsed_ms =
  let elapsed = max 0. elapsed_ms in
  let intro_duration =
    match motion.motion_intro with
    | Some (frames, interval) ->
        float_of_int (List.length frames * interval)
    | None -> 0.
  in
  let intro = elapsed < intro_duration in
  let frames, interval =
    if intro then Option.get motion.motion_intro
    else (motion.motion_frames, motion.motion_interval)
  in
  let time =
    if intro then elapsed
    else
      match motion.motion_pace with
      | None -> elapsed -. intro_duration
      | Some (initial, final, after, duration) ->
          let progress =
            max 0. (min 1. ((elapsed -. after) /. duration))
          in
          ((elapsed -. intro_duration) *. initial)
          +. ((final -. initial)
             *. ((duration
                 *. ((progress ** 3.) -. ((progress ** 4.) /. 2.)))
                +. max 0. (elapsed -. after -. duration)))
  in
  let count = List.length frames in
  let frame =
    int_of_float
      (floor
         (time *. float_of_int count
         /. (float_of_int interval *. float_of_int count)))
  in
  let index =
    if (not intro) && motion.motion_once then min frame (count - 1)
    else frame mod count
  in
  List.nth frames index

let work_spinner_glyph ~name ~mono ~elapsed_ms =
  if mono then
    one_cell_glyph
      {
        motion_frames = [ "-"; "\\"; "|"; "/" ];
        motion_interval = 120;
        motion_intro = None;
        motion_once = false;
        motion_pace = None;
      }
      elapsed_ms
  else one_cell_glyph (one_cell_motion_of_name name) elapsed_ms

(* footer.view.tsx statusText + footer.width.ts
   footerStatuslinePolicy (cli-rs mini prompt/status.rs is the
   same policy): required groups (spinner, status, escape) take
   space first and may wrap; optional groups are then admitted
   in stage order -- work hints, model identity truncated to 8
   cells, agent, compact context, identity 24, full context,
   cost, provider, menu, full identity, expanded work labels,
   expanded status -- stopping at the first stage that does not
   fit (no backfilling shorter lower-priority groups, so
   resizing is stable). Display order is spinner, status,
   escape, queued, subagents, agent, model, context, provider,
   cost, menu; the spinner is followed by one space, the rest
   by the separator. *)

type statusline_tone = Tone_text | Tone_muted | Tone_agent | Tone_status

type statusline_group_id =
  | Group_spinner
  | Group_status
  | Group_escape
  | Group_queued
  | Group_subagents
  | Group_agent
  | Group_model
  | Group_context
  | Group_provider
  | Group_cost
  | Group_menu

type statusline_action = {
  action_key : string;
  action_label : string;
  action_expanded : string option;
}

type statusline_group = {
  group_id : statusline_group_id;
  group_parts : (string * statusline_tone) list;
}

let statusline_group_rank = function
  | Group_spinner -> 0
  | Group_status -> 1
  | Group_escape -> 2
  | Group_queued -> 3
  | Group_subagents -> 4
  | Group_agent -> 5
  | Group_model -> 6
  | Group_context -> 7
  | Group_provider -> 8
  | Group_cost -> 9
  | Group_menu -> 10

let statusline_text ~mono groups =
  let separator = if mono then " - " else " \u{b7} " in
  let rec go previous = function
    | [] -> ""
    | group :: rest ->
        let prefix =
          match previous with
          | None -> ""
          | Some Group_spinner -> " "
          | Some _ -> separator
        in
        prefix
        ^ String.concat "" (List.map fst group.group_parts)
        ^ go (Some group.group_id) rest
  in
  go None groups

let footer_statusline_policy ~width ~mono ?status ?escape ?(work = [])
    ?model ?agent ?context ?cost ?provider ?menu ?spinner () =
  let mk_group id text tone = { group_id = id; group_parts = [ (text, tone) ] } in
  let action id value expanded =
    {
      group_id = id;
      group_parts =
        [
          (value.action_key, Tone_text);
          ( " "
            ^ (if expanded then
                 Option.value value.action_expanded
                   ~default:value.action_label
               else value.action_label),
            Tone_muted );
        ];
    }
  in
  let identity cells =
    match model with
    | None -> None
    | Some (name, variant) ->
        let ellipsis = if mono then "..." else "\u{2026}" in
        let text =
          if text_width name - text_width ellipsis > cells then
            (* take_width(name, cells).trim_end() + ellipsis:
               cli-rs status.rs trims the Rust White_Space set
               (NEL counts, FEFF does not), not the JS trimEnd
               set footer.width.ts uses *)
            let taken = Tui_util.take_width name cells in
            let rec drop = function
              | (cp, _) :: rest when Fuzzy.is_rust_whitespace cp ->
                  drop rest
              | rest -> rest
            in
            (Tui_util.codepoints taken |> List.rev |> drop |> List.rev
             |> List.map snd |> String.concat "")
            ^ ellipsis
          else name
        in
        Some
          (mk_group Group_model
             (text
             ^ match variant with
               (* footer.width.ts identity: variant ? [variant]
                  -- an empty variant is falsy, no brackets *)
               | Some variant when variant <> "" ->
                   " [" ^ variant ^ "]"
               | _ -> "")
             Tone_text)
  in
  let replace selected stage =
    stage
    :: List.filter (fun g -> g.group_id <> stage.group_id) selected
    |> List.sort (fun a b ->
           compare (statusline_group_rank a.group_id)
             (statusline_group_rank b.group_id))
  in
  let fits selected =
    let text = statusline_text ~mono selected in
    text_width text <= width && not (String.contains text '\n')
  in
  (* footer.width.ts: spinner/agent/cost/provider and the
     expanded forms are truthiness-checked, so an empty string
     (cost() is "" before any spend) admits no group at all --
     an empty group would still spend its separator and could
     stop later stages from fitting *)
  let nonempty = function Some text when text <> "" -> Some text | _ -> None in
  let selected =
    []
    |> (fun selected ->
         match nonempty spinner with
         | Some spinner -> replace selected (mk_group Group_spinner spinner Tone_text)
         | None -> selected)
    |> (fun selected ->
         match status with
         | Some (text, _) when text <> "" ->
             replace selected (mk_group Group_status text Tone_status)
         | _ -> selected)
    |> fun selected ->
    match escape with
    | Some escape -> replace selected (action Group_escape escape false)
    | None -> selected
  in
  if not (fits selected) then selected
  else
    let stages =
      List.map (fun (id, item) -> Some (action id item false)) work
      @ [
          identity 8;
          Option.map (fun agent -> mk_group Group_agent agent Tone_agent) (nonempty agent);
          Option.map
            (fun (compact, _) -> mk_group Group_context compact Tone_muted)
            context;
          identity 24;
          Option.map
            (fun (_, full) -> mk_group Group_context full Tone_muted)
            context;
          Option.map (fun cost -> mk_group Group_cost cost Tone_muted) (nonempty cost);
          Option.map
            (fun provider -> mk_group Group_provider provider Tone_muted)
            (nonempty provider);
          Option.map (fun menu -> action Group_menu menu false) menu;
          identity max_int;
        ]
      @ List.filter_map
          (fun (id, item) ->
            match nonempty item.action_expanded with
            | Some _ -> Some (Some (action id item true))
            | None -> None)
          work
      @ [
          (match status with
           | Some (_, Some expanded) when expanded <> "" ->
               Some (mk_group Group_status expanded Tone_status)
           | _ -> None);
        ]
    in
    let rec go selected = function
      | [] -> selected
      | None :: rest -> go selected rest
      | Some stage :: rest ->
          let next = replace selected stage in
          if fits next then go next rest else selected
    in
    go selected stages

(* replay.rs Usage + shell.rs apply_usage_percent /
   usage_cache_label + prompt/status.rs context_usage / money:
   the statusline context and cost groups. A step measurement
   (session.step.ended) replaces the token total and freezes the
   percent against the current model's context limit; a
   session.usage.updated only moves the authoritative cost and
   keeps the last step's tokens/percent/cache. Step costs sum
   into a fallback that never adds onto the authoritative cost
   (the shown cost is the larger of the two). *)
type usage = {
  usage_tokens : int;
  usage_percent : int option;
  (* locale format_percent's number, without the % sign *)
  usage_cache_hit : string option;
  usage_cost : float option;
}

type usage_tracker = {
  tracker_session_cost : float option;
  tracker_fallback_cost : float option;
  tracker_last : usage option;
}

let empty_usage_tracker =
  {
    tracker_session_cost = None;
    tracker_fallback_cost = None;
    tracker_last = None;
  }

let positive_finite value =
  match value with
  | Some value when Float.is_finite value && value > 0. -> Some value
  | _ -> None

(* session.usage.updated: with neither a step measurement nor a
   positive session cost there is nothing to show yet. *)
let usage_updated tracker ~cost =
  let session_cost = positive_finite cost in
  let tracker = { tracker with tracker_session_cost = session_cost } in
  match tracker.tracker_last with
  | Some last ->
      {
        tracker with
        tracker_last = Some { last with usage_cost = session_cost };
      }
  | None -> (
      match session_cost with
      | None -> tracker
      | Some _ ->
          {
            tracker with
            tracker_last =
              Some
                {
                  usage_tokens = 0;
                  usage_percent = None;
                  usage_cache_hit = None;
                  usage_cost = session_cost;
                };
          })

(* session.step.ended: total is the five token fields summed as
   floats, truncated to an integer count; a non-finite or zero
   total clears the step measurement (the cost may still show).
   The cache hit is read only when cache.read > 0. *)
let usage_step tracker ~(tokens : Message.tokens) ~cost ~limit =
  let total =
    tokens.input +. tokens.output +. tokens.reasoning +. tokens.cache_read
    +. tokens.cache_write
  in
  let total_tokens =
    if Float.is_finite total && total > 0. then
      if total >= float_of_int max_int then max_int
      else int_of_float total
    else 0
  in
  let cache_hit =
    if tokens.cache_read > 0. then
      Tui_util.cache_hit_percent ~input:tokens.input
        ~cache_read:tokens.cache_read ~cache_write:tokens.cache_write
    else None
  in
  let fallback_cost =
    match positive_finite cost with
    | None -> tracker.tracker_fallback_cost
    | Some step_cost -> (
        let sum =
          Option.value tracker.tracker_fallback_cost ~default:0. +. step_cost
        in
        if Float.is_finite sum then Some sum
        else tracker.tracker_fallback_cost)
  in
  let next_cost =
    positive_finite
      (match tracker.tracker_session_cost with
       | Some session_cost ->
           Some
             (max session_cost
                (Option.value fallback_cost ~default:0.))
       | None -> fallback_cost)
  in
  let percent =
    match limit with
    | Some limit when total_tokens > 0 && limit > 0 ->
        let value =
          Float.floor
            (float_of_int total_tokens /. float_of_int limit *. 100. +. 0.5)
        in
        Some
          (if value >= float_of_int max_int then max_int
           else int_of_float value)
    | _ -> None
  in
  let last =
    if total_tokens > 0 || next_cost <> None then
      Some
        {
          usage_tokens = total_tokens;
          usage_percent = percent;
          usage_cache_hit =
            (if total_tokens > 0 then cache_hit else None);
          usage_cost = next_cost;
        }
    else None
  in
  {
    tracker with
    tracker_fallback_cost = fallback_cost;
    tracker_last = last;
  }

(* prompt/status.rs context_usage: Locale.number of the tokens,
   then the percent. *)
let context_usage_text tokens percent =
  let value =
    if tokens >= 999_950 then
      Printf.sprintf "%.1fM" (float_of_int tokens /. 1_000_000.)
    else if tokens >= 1000 then
      Printf.sprintf "%.1fK" (float_of_int tokens /. 1000.)
    else string_of_int tokens
  in
  match percent with
  | Some percent -> Printf.sprintf "%s (%d%%)" value percent
  | None -> value

(* prompt/status.rs money: Intl USD currency, cents rounded half
   away from zero, a negative that rounds to zero loses its sign. *)
let money_text value =
  let cents_float = Float.round (Float.abs value *. 100.) in
  let cents =
    if cents_float >= float_of_int max_int then max_int
    else int_of_float cents_float
  in
  let dollars = string_of_int (cents / 100) in
  let grouped =
    let length = String.length dollars in
    let first = if length mod 3 = 0 then 3 else length mod 3 in
    let rec go index acc =
      if index >= length then acc
      else
        let take = if index = 0 then first else 3 in
        go (index + take)
          (acc ^ (if index = 0 then "" else ",")
          ^ String.sub dollars index take)
    in
    go 0 ""
  in
  let sign = if value < 0. && cents > 0 then "-" else "" in
  Printf.sprintf "%s$%s.%02d" sign grouped (cents mod 100)

(* shell.rs statusline context pair: compact is "N% ctx" when a
   percent is known, else the full base; full appends the cache
   label. Hidden at zero tokens. *)
let usage_context_pair usage =
  if usage.usage_tokens <= 0 then None
  else
    let base = context_usage_text usage.usage_tokens usage.usage_percent in
    let compact =
      match usage.usage_percent with
      | Some percent -> Printf.sprintf "%d%% ctx" percent
      | None -> base
    in
    let full =
      match usage.usage_cache_hit with
      | Some hit -> base ^ " \u{b7} " ^ hit ^ "% cache"
      | None -> base
    in
    Some (compact, full)

let usage_cost_text usage =
  Option.map money_text (positive_finite usage.usage_cost)

(* footer.view.tsx statusText: the armed exit/interrupt phrases
   shrink to fit statusWidth (width less the busy spinner box
   and its gap); a busy "reconnecting" status wins over the
   interrupt hint. Shortcuts are the keybind.ts defaults
   (prompt.clear ctrl+c, session.interrupt escape shown as esc),
   as elsewhere in this frontend. *)
let status_text ?(width = max_int) state =
  let busy = state.phase = Running in
  if state.exit_armed || (busy && state.interrupt_armed) then
    let key = if state.exit_armed then "ctrl+c" else "esc" in
    let verb = if state.exit_armed then "exit" else "interrupt" in
    let action = if state.exit_armed then "exit" else "stop" in
    let status_width = max 1 (width - if busy then 2 else 0) in
    let phrases =
      [
        "Press " ^ key ^ " again to " ^ verb;
        key ^ " again to " ^ verb;
        key ^ " again: " ^ action;
        key ^ " " ^ action;
      ]
    in
    match
      List.find_opt (fun text -> text_width text <= status_width) phrases
    with
    | Some text -> text
    | None -> key ^ " " ^ action
  else if Tui_util.trim_js state.notice <> "" then
    Tui_util.trim_js state.notice
  else if not state.options.footer_show then
    if state.mode = Shell then "Shell" else ""
  else if busy then
    if Tui_util.trim_js state.status = "reconnecting" then "reconnecting"
    else "esc stop"
  else if Tui_util.trim_js state.status <> "" then
    Tui_util.trim_js state.status
  else if state.mode = Shell then "Shell"
  else ""

(* footer.view.tsx statusColor: exit error, armed warning, busy /
   notice / state status in text.base, otherwise muted. *)
let status_color state =
  if state.exit_armed then mini_theme.text_feedback_error.base
  else if state.interrupt_armed then
    mini_theme.text_feedback_warning.base
  else if
    state.phase = Running
    || Tui_util.trim_js state.notice <> ""
    || Tui_util.trim_js state.status <> ""
  then mini_theme.text_base
  else mini_theme.text_muted

let statusline_groups ?(queued = 0) ?(subagents = 0) ?context ?cost ?spinner_glyph ~width
    state =
  let mono = state.options.mono in
  let busy = state.phase = Running in
  let takeover =
    state.exit_armed
    || (busy && state.interrupt_armed)
    || Tui_util.trim_js state.notice <> ""
  in
  let details = state.options.footer_show && not takeover in
  let prompt = state.mode = Normal in
  let work =
    if details && prompt then
      (if queued > 0 then
         [
           ( Group_queued,
             {
               action_key = "ctrl+x q";
               action_label = string_of_int queued ^ " pending";
               action_expanded = None;
             } );
         ]
       else [])
      @
      if subagents > 0 then
        [
          ( Group_subagents,
            {
              action_key = (if mono then "down" else "\u{2193}");
              action_label = string_of_int subagents ^ " sub";
              action_expanded =
                Some
                  (string_of_int subagents ^ " subagent"
                  ^ if subagents = 1 then "" else "s");
            } );
        ]
      else []
    else []
  in
  let model =
    if details && prompt && Tui_util.trim_js state.model <> "" then
      Some (display_label state.model, state.variant)
    else None
  in
  footer_statusline_policy ~width ~mono
    ~status:
      ( status_text ~width state,
        if details && busy then Some "esc interrupt" else None )
    ?escape:
      (if state.mode = Shell && not takeover then
         Some
           {
             action_key = "esc";
             action_label = "normal";
             action_expanded = None;
           }
       else None)
    ~work ?model
    ?agent:
      (if details && prompt then Some (display_label state.agent) else None)
    (* shell.rs: usage is filtered by details alone, so the
       context group survives shell mode unlike model/agent *)
    ?context:(if details then context else None)
    ?cost:(if details then cost else None)
    ?provider:
      (match model with
       | Some _ when state.provider <> "" ->
           Some (display_label state.provider)
       | _ -> None)
    ?menu:
      (if prompt && not takeover then
         Some
           {
             action_key = "ctrl+p";
             action_label = "menu";
             action_expanded = None;
           }
       else None)
    ?spinner:
      (if busy then
         Some
           (Option.value spinner_glyph
              ~default:(if mono then "*" else "\u{25aa}"))
       else None)
    ()

(* The statusline rows: the busy spinner box (one cell plus the
   row gap, agent-colored; the animated work-spinner glyph the
   caller ages from the turn start) beside the sections word-
   wrapped at statusWidth, so required groups grow the footer
   instead of being dropped or truncated. *)
let statusline_lines ?queued ?subagents ?context ?cost ?spinner_glyph ~width state =
  let mono = state.options.mono in
  let busy = state.phase = Running in
  let groups =
    statusline_groups ?queued ?subagents ?context ?cost ?spinner_glyph ~width state
  in
  let spinner, sections =
    List.partition (fun g -> g.group_id = Group_spinner) groups
  in
  let separator = if mono then " - " else " \u{b7} " in
  let tone_color = function
    | Tone_text -> mini_theme.text_base
    | Tone_muted -> mini_theme.text_muted
    | Tone_agent -> agent_color state
    | Tone_status -> status_color state
  in
  (* plain text with a color per byte, for word wrapping *)
  let plain = Buffer.create 64 in
  let colors = ref [] in
  let add text color =
    Buffer.add_string plain text;
    colors :=
      !colors @ List.init (String.length text) (fun _ -> color)
  in
  List.iteri
    (fun index group ->
      if index > 0 then add separator mini_theme.text_muted;
      List.iter
        (fun (text, tone) -> add text (tone_color tone))
        group.group_parts)
    sections;
  let plain = Buffer.contents plain in
  let colors = Array.of_list !colors in
  let status_width = max 1 (width - if busy then 2 else 0) in
  let rows =
    if plain = "" then [ (0, 0) ]
    else Tui_util.wrap_rows status_width plain
  in
  List.mapi
    (fun row (start, stop) ->
      let stop =
        let rec trim stop =
          if stop > start && plain.[stop - 1] = ' ' then trim (stop - 1)
          else stop
        in
        trim stop
      in
      let body = Buffer.create 64 in
      let rec emit i =
        if i < stop then begin
          let color = colors.(i) in
          let j = ref i in
          while !j < stop && colors.(!j) = color do
            incr j
          done;
          Buffer.add_string body
            (styled state color (String.sub plain i (!j - i)));
          emit !j
        end
      in
      emit start;
      let prefix =
        if busy then
          if row = 0 then
            styled state (agent_color state)
              (match spinner with
               | group :: _ ->
                   String.concat "" (List.map fst group.group_parts)
               | [] -> if mono then "*" else "\u{25aa}")
            ^ " "
          else "  "
        else ""
      in
      pad width (prefix ^ Buffer.contents body))
    rows

let statusline ?queued ?subagents ?context ?cost ?spinner_glyph ~width state =
  String.concat "\n"
    (statusline_lines ?queued ?subagents ?context ?cost ?spinner_glyph ~width state)

let footer_lines ?queued ?subagents ?context ?cost ?spinner_glyph ~width ~height state =
  prompt_lines ~width ~height state
  @ statusline_lines ?queued ?subagents ?context ?cost ?spinner_glyph ~width state

(* (row, col) of the input insertion point within footer_lines,
   so paint can park the terminal cursor there instead of at the
   end of the statusline. *)
let prompt_cursor ~width ~height state =
  let padding = prompt_padding ~height in
  let inner = max 1 (width - 2) in
  if state.input = "" then (padding, 2)
  else
    let byte_cursor =
      List.map snd (Tui_util.codepoints state.input)
      |> List.filteri (fun i _ -> i < state.cursor)
      |> List.fold_left (fun acc c -> acc + String.length c) 0
    in
    let row, col = Tui_util.wrap_cursor inner state.input byte_cursor in
    let rows = List.length (Tui_util.wrap_rows inner state.input) in
    let shown = min textarea_max_rows rows in
    let row = max 0 (min (shown - 1) (row - (rows - shown))) in
    (padding + row, 2 + col)

let render_lines ~width ~height state =
  let width = max 1 width and height = max 1 height in
  let footer = footer_lines ~width ~height state in
  let body_height = max 0 (height - List.length footer) in
  let body = take_last body_height (scrollback_lines ~width state) in
  let blanks =
    List.init (body_height - List.length body) (fun _ -> pad width "")
  in
  blanks @ body @ footer

let render ~width ~height state =
  String.concat "\r\n" (render_lines ~width ~height state)

(* Resize replay: with replay on, scrollback is repainted from the
   newest replay-limit entries; with --no-replay it is left as-is. *)
let replay_on_resize state =
  if not state.options.replay then state
  else
    let limit =
      Option.value state.options.replay_limit ~default:default_replay_limit
    in
    { state with entries = take_last limit state.entries }

(* --- key handling (pure step) --- *)

type key =
  | Char of string
  | Paste of string
  | Enter
  | Newline
  | Backspace
  | Delete
  | Ctrl_a
  | Ctrl_c
  | Ctrl_d
  | Ctrl_e
  | Ctrl_k
  | Ctrl_l
  | Ctrl_p
  | Ctrl_t
  | Ctrl_u
  | Ctrl_w
  | Ctrl_x (* leader: leader+return queues the prompt *)
  | Ctrl_f
  | Ctrl_n
  | Ctrl_space
  | Function_key of int
  | Wheel_up
  | Wheel_down
  | Focus_in (* mode 1004 CSI I *)
  | Focus_out (* mode 1004 CSI O *)
  (* SGR mouse: button, x, y (1-based), pressed (M) vs release (m);
     drag motion carries button+32. Wheel stays Wheel_up/down. *)
  | Mouse of int * int * int * bool
  | Shift_up
  | Shift_down
  | Shift_left
  | Shift_right
  | Escape
  | Alt_escape (* ESC ESC in one read; see step *)
  | Up
  | Down
  | Left
  | Right
  | Word_left
  | Word_right
  | Home
  | End
  | Page_up
  | Page_down
  | Tab
  | Shift_tab
  | Eof
  | Other

type action =
  | Continue
  | Exit
  | Submit of string
  | Shell_submit of string
  | New_session
  | Compact
  | Memory of string
  | Fps of string
  | Settings
  | Editor
  | Interrupt
  | Clear_screen
  | Command_palette
  | Agent_cycle
  | Variant_cycle
  | Status of string

(* Strict decode via Tui_util: invalid bytes become U+FFFD
   instead of a lone lead byte reaching the renderer. *)
let codepoints s = List.map snd (Tui_util.codepoints s)

let insert_at_cursor state text =
  let chars = codepoints state.input in
  let before = List.filteri (fun i _ -> i < state.cursor) chars in
  let after = List.filteri (fun i _ -> i >= state.cursor) chars in
  {
    state with
    input = String.concat "" before ^ text ^ String.concat "" after;
    cursor = state.cursor + List.length (codepoints text);
    exit_armed = false;
    interrupt_armed = false;
  }

(* prompt.shared.ts pushPromptHistory / history.rs push: a
   prompt with no content (blank text and no file part) leaves
   the ring untouched, index and draft included; an adjacent
   repeat under promptSame (mode + text + parts + command)
   only resets the browse position. [key] is that mode+parts
   key; the default is a plain normal prompt. A ring built by
   hand without keys reads as plain normal prompts. *)
let push_history ?(has_file = false)
    ?(key = history_key ~shell:false None None None)
    ?(parts = empty_history_parts) state text =
  if trim_rust text = "" && not has_file then state
  else
    let keys =
      if List.length state.history_keys = List.length state.history
      then state.history_keys
      else
        List.map
          (fun _ -> history_key ~shell:false None None None)
          state.history
    in
    let parts_list =
      if List.length state.history_parts_list = List.length state.history
      then state.history_parts_list
      else List.map (fun _ -> empty_history_parts) state.history
    in
    match (List.rev state.history, List.rev keys) with
    | last :: _, last_key :: _ when last = text && last_key = key ->
        {
          state with
          history_index = None;
          history_draft = "";
          history_draft_parts = empty_history_parts;
        }
    | _ ->
        {
          state with
          history = take_last history_limit (state.history @ [ text ]);
          history_keys = take_last history_limit (keys @ [ key ]);
          history_parts_list =
            take_last history_limit (parts_list @ [ parts ]);
          history_index = None;
          history_draft = "";
          history_draft_parts = empty_history_parts;
        }


(* --- prompt attachments (footer.prompt.tsx paste/pasteAttachment) --- *)

(* promptAttachmentLabel: an identical image (same uri+name) reuses
   its existing label; otherwise [Image/PDF/Video N] past the
   highest existing number. *)
let attachment_label state uri name =
  Prompt_attach.label_for ?name state.attachments uri

let attach_file state ~uri ~name ~path =
  match attachment_label state uri name with
  | None -> state
  | Some label ->
      let start = state.cursor in
      let state = insert_at_cursor state (label ^ " ") in
      {
        state with
        attachments =
          state.attachments
          @ [
              {
                Tui_input.uri;
                name;
                description = None;
                path;
                server = None;
                label;
                start;
                stop = start + String.length label;
              };
            ];
      }

(* syncParts: a chip survives only while its label text is still in
   the input; surviving mention offsets are the label's current
   position (codepoint offsets, as the textarea extmarks report). *)
let sync_attachments input attachments =
  let codepoint_offset byte =
    List.length (codepoints (String.sub input 0 byte))
  in
  let find_from from label =
    let n = String.length input and m = String.length label in
    let rec go i =
      if i + m > n then None
      else if String.sub input i m = label then Some i
      else go (i + 1)
    in
    go from
  in
  let _, kept =
    List.fold_left
      (fun (from, acc) (chip : Tui_input.file_chip) ->
        match find_from from chip.label with
        | None -> (from, acc)
        | Some byte ->
            let start = codepoint_offset byte in
            ( byte + String.length chip.label,
              acc
              @ [
                  {
                    chip with
                    Tui_input.start;
                    stop = start + String.length chip.label;
                  };
                ] ))
      (0, []) attachments
  in
  kept

(* footer.prompt.tsx paste(): shell pastes stay text; otherwise a
   pasted local image/PDF path becomes a chip, SVG folds in as its
   text content, anything else inserts as text. Mini never enables
   the video branch (resolvePastedAttachments default). *)
let paste_text state text =
  (* footer.prompt.tsx paste(): stripAnsiSequences + newline
     normalization run before resolvePastedAttachments and
     before the plain insert *)
  let text = Tui_input.normalize_newlines (Tui_input.strip_ansi text) in
  if text = "" then state
  else if state.mode = Shell then insert_at_cursor state text
  else
    match Prompt_attach.resolve_pasted text with
    | None -> insert_at_cursor state text
    | Some attachments ->
        List.fold_left
          (fun state attachment ->
            match attachment with
            | Prompt_attach.Svg_text { content; _ } ->
                insert_at_cursor state content
            | Prompt_attach.File_data { uri; filename; path } ->
                attach_file state ~uri ~name:(Some filename)
                  ~path:(Some path))
          state attachments

(* Empty bracketed paste reads the clipboard (onPaste with no
   bytes): an image becomes a "clipboard" chip, unavailable in
   shell mode with the original status wording. *)
let paste_clipboard state =
  match Prompt_attach.read_clipboard () with
  | Some (Prompt_attach.Image (mime, data)) ->
      if state.mode = Shell then
        { state with notice = "image attachments are unavailable in shell mode" }
      else
        attach_file state
          ~uri:("data:" ^ mime ^ ";base64," ^ data)
          ~name:(Some "clipboard") ~path:None
  | Some (Prompt_attach.Text text) -> paste_text state text
  | None -> state

let submit ?message_id ?admitted_at ?(mentions = []) state =
  let text = state.input in
  (* a recalled draft carries its mentions in the state; the
     live layer passes its own list explicitly when it has one *)
  let mentions = if mentions = [] then state.draft_mentions else mentions in
  (* the draft's promptSame key (mode + synced parts), for the
     history push on every submit path *)
  let draft_mentions =
    List.filter
      (fun (mention : Tui_input.mention) ->
        let n = String.length text and m = String.length mention.text in
        let rec go i =
          i + m <= n && (String.sub text i m = mention.text || go (i + 1))
        in
        m = 0 || go 0)
      mentions
  in
  let draft_key shell =
    let mention_files = Prompt_attach.mention_files_json draft_mentions in
    let files =
      match
        ( Prompt_attach.files_json (sync_attachments text state.attachments),
          mention_files )
      with
      | None, [] -> None
      | Some files, [] -> Some files
      | None, mention_files -> Some mention_files
      | Some files, mention_files -> Some (files @ mention_files)
    in
    history_key ~shell files
      (Some (Prompt_attach.agents_json draft_mentions))
      (Some (Prompt_attach.skills_json draft_mentions))
  in
  let draft_has_file =
    sync_attachments text state.attachments <> []
    || Prompt_attach.mention_files_json draft_mentions <> []
  in
  (* the pushed entry's restorable parts (restore on recall) *)
  let draft_parts shell =
    {
      shell;
      attachments = sync_attachments text state.attachments;
      mentions = draft_mentions;
    }
  in
  if trim_rust text = "" then
    let message =
      if state.phase = Running then "waiting for current response"
      else "empty prompt ignored"
    in
    ({ state with notice = message }, Status message)
  else if state.mode <> Shell && is_exit_command text then (state, Exit)
  else if state.mode <> Shell && is_settings_command text then
    ( { state with input = ""; cursor = 0; attachments = []; draft_mentions = [] },
      Settings )
  else if state.mode <> Shell && is_editor_command text then
    ( { state with input = ""; cursor = 0; attachments = []; draft_mentions = [] },
      Editor )
  else if state.mode <> Shell && is_new_command text then begin
    (* /new creates a fresh session (new id, empty history); the
       old session keeps its history in the store. Clearing the
       same object reused the id and destroyed the old transcript,
       so later turns/persistence conflated the two conversations.
       Project/location and the agent/model selection carry over. *)
    let old = state.session in
    let fresh =
      Session.create_new ~projectID:old.Session.projectID
        ~location:old.Session.location ?agent:old.Session.agent
        ?model:old.Session.model ()
    in
    ( {
        state with
        session = fresh;
        input = "";
        cursor = 0;
        first = true;
        (* runtime.ts onNewSession: scrollback is append-only and
           keeps the old conversation; a system row marks the
           switch. Only the prompt history ring resets. *)
        entries =
          state.entries
          @ [
              {
                kind = System;
                text = "new session " ^ Session.id fresh;
                detail = "";
              };
            ];
        history = [];
        history_keys = [];
        history_parts_list = [];
        history_index = None;
        history_draft = "";
        history_draft_parts = empty_history_parts;
        draft_mentions = [];
        notice = "";
        attachments = [];
      },
      New_session )
  end
  else if state.mode <> Shell && is_compact_command text then
    ( push_history ~has_file:draft_has_file ~key:(draft_key false)
        ~parts:(draft_parts false)
        {
          state with
          input = "";
          cursor = 0;
          attachments = [];
          draft_mentions = [];
        }
        text,
      Compact )
  else if
    state.mode <> Shell
    && (memory_command_args text <> None
       || fps_command_args text <> None)
  then
    ( push_history ~has_file:draft_has_file ~key:(draft_key false)
        ~parts:(draft_parts false)
        {
          state with
          input = "";
          cursor = 0;
          attachments = [];
          draft_mentions = [];
        }
        text,
      (match fps_command_args text with
       | Some args -> Fps args
       | None ->
           Memory
             (Option.value (memory_command_args text) ~default:"")) )
  else if state.mode <> Shell && is_goal_command text then
    (* server command: no user message; transport executes the
       goal command, kickoff synthetic drives the turn *)
    let state =
      push_history ~has_file:draft_has_file ~key:(draft_key false)
        ~parts:(draft_parts false)
        {
          state with
          input = "";
          cursor = 0;
          first = false;
          notice = "";
          attachments = [];
          draft_mentions = [];
        }
        text
    in
    (state, Submit text)
  else if state.mode = Shell then
    (* Shell turns are not user prompts: no add_user (the command
       must never reach the model as a prompt); scrollback shows
       "$ cmd" (tool.ts shell start body), output stays in the
       Shell message (shell_output defaults to hide). *)
    let state =
      push_history ~has_file:draft_has_file ~key:(draft_key true)
        ~parts:(draft_parts true)
        {
          state with
          input = "";
          cursor = 0;
          first = false;
          notice = "";
          mode = Normal;
          attachments = [];
          draft_mentions = [];
          entries = state.entries @ [ { kind = System; text = "$ " ^ text; detail = "" } ];
        }
        text
    in
    (state, Shell_submit text)
  else begin
    let files = sync_attachments text state.attachments in
    (* @mention parts (footer.prompt.tsx select): file/reference
       mentions ride as file parts beside pasted chips, agent
       mentions as agent parts; a mention whose text was edited
       away drops out, like syncParts. *)
    let mentions =
      List.filter
        (fun (mention : Tui_input.mention) ->
          let n = String.length text and m = String.length mention.text in
          let rec go i =
            i + m <= n && (String.sub text i m = mention.text || go (i + 1))
          in
          m = 0 || go 0)
        mentions
    in
    let mention_files = Prompt_attach.mention_files_json mentions in
    let files_json =
      match (Prompt_attach.files_json files, mention_files) with
      | None, [] -> None
      | Some files, [] -> Some files
      | None, mention_files -> Some mention_files
      | Some files, mention_files -> Some (files @ mention_files)
    in
    let agents_json = Prompt_attach.agents_json mentions in
    ignore
      (Session.add_message state.session
         (Message.user ?id:message_id ?time_created:admitted_at
            ?files:files_json
            ?agents:
              (if agents_json = [] then None else Some agents_json)
            text));
    let state =
      push_history ~has_file:draft_has_file ~key:(draft_key false)
        ~parts:(draft_parts false)
        {
          state with
          input = "";
          cursor = 0;
          first = false;
          notice = "";
          attachments = [];
          draft_mentions = [];
          entries =
            state.entries @ [ { kind = User; text; detail = "" } ]
            @ user_image_entries (Prompt_attach.files_json files);
        }
        text
    in
    (state, Submit text)
  end

let request_exit state =
  (* prompt.clear: ctrl+c clears a live draft first; otherwise the
     two-press exit pattern (5s window in the terminal loop). *)
  if state.input <> "" then
    ( {
        state with
        input = "";
        cursor = 0;
        exit_armed = false;
        attachments = [];
        draft_mentions = [];
      },
      Continue )
  else if state.exit_armed then (state, Exit)
  else ({ state with exit_armed = true; interrupt_armed = false }, Continue)

let delete_word_before state =
  let chars = codepoints state.input in
  let before = List.filteri (fun i _ -> i < state.cursor) chars in
  let after = List.filteri (fun i _ -> i >= state.cursor) chars in
  let rec drop_spaces = function
    | " " :: rest -> drop_spaces rest
    | other -> other
  in
  let rec drop_word = function
    | [] -> []
    | " " :: _ as other -> other
    | _ :: rest -> drop_word rest
  in
  let kept = before |> List.rev |> drop_spaces |> drop_word |> List.rev in
  {
    state with
    input = String.concat "" (kept @ after);
    cursor = List.length kept;
  }

(* mini prompt/mod.rs history(): when the history step does not
   apply, Up/Down move by line first (EditorAction::MoveUp /
   MoveDown, keeping the display column), and only on the first
   / last line jump to the start / end. The composer state here
   carries no width, so lines are the logical (newline) lines. *)
let move_line state up =
  let chars = codepoints state.input in
  let cursor = max 0 (min (List.length chars) state.cursor) in
  let lines =
    let rec go start current index = function
      | [] -> [ (start, List.rev current) ]
      | "\n" :: rest ->
          (start, List.rev current) :: go (index + 1) [] (index + 1) rest
      | char :: rest -> go start (char :: current) (index + 1) rest
    in
    go 0 [] 0 chars
  in
  let line_index, line_start, line =
    let rec find index = function
      | [] -> (0, 0, [])
      | (start, line) :: rest ->
          if cursor <= start + List.length line then (index, start, line)
          else find (index + 1) rest
    in
    find 0 lines
  in
  let column =
    line
    |> List.filteri (fun i _ -> i < cursor - line_start)
    |> List.fold_left (fun width char -> width + text_width char) 0
  in
  let target =
    if up then
      if line_index = 0 then None else List.nth_opt lines (line_index - 1)
    else List.nth_opt lines (line_index + 1)
  in
  match target with
  | None ->
      { state with cursor = (if up then 0 else List.length chars) }
  | Some (start, line) ->
      let rec place width offset = function
        | [] -> offset
        | char :: rest ->
            let next = width + text_width char in
            if next > column then offset else place next (offset + 1) rest
      in
      { state with cursor = start + place 0 0 line }

let step state key =
  match key with
  | Eof -> (state, Exit)
  | Paste text ->
      (* bracketed paste inserts whole, never submits per line;
         attachment paths become chips, empty paste reads the
         clipboard (footer.prompt.tsx onPaste) *)
      if text = "" then (paste_clipboard state, Continue)
      else (paste_text state text, Continue)
  | Tab -> (state, Continue)
  | Page_up | Page_down -> (state, Continue)
  | Ctrl_x -> (state, Continue)
  | Ctrl_a -> ({ state with cursor = 0 }, Continue)
  | Ctrl_e ->
      ({ state with cursor = List.length (codepoints state.input) }, Continue)
  | Ctrl_k ->
      let chars = codepoints state.input in
      let kept = List.filteri (fun i _ -> i < state.cursor) chars in
      ({ state with input = String.concat "" kept }, Continue)
  | Ctrl_u ->
      let chars = codepoints state.input in
      let kept = List.filteri (fun i _ -> i >= state.cursor) chars in
      ({ state with input = String.concat "" kept; cursor = 0 }, Continue)
  | Ctrl_w -> (delete_word_before state, Continue)
  | Word_left ->
      let chars = codepoints state.input in
      let before = List.filteri (fun i _ -> i < state.cursor) chars in
      let rec skip_spaces i =
        if i > 0 && List.nth before (i - 1) = " " then skip_spaces (i - 1)
        else i
      in
      let rec skip_word i =
        if i > 0 && List.nth before (i - 1) <> " " then skip_word (i - 1)
        else i
      in
      ({ state with cursor = skip_word (skip_spaces state.cursor) }, Continue)
  | Word_right ->
      let chars = codepoints state.input in
      let len = List.length chars in
      let rec skip_spaces i =
        if i < len && List.nth chars i = " " then skip_spaces (i + 1) else i
      in
      let rec skip_word i =
        if i < len && List.nth chars i <> " " then skip_word (i + 1) else i
      in
      ({ state with cursor = skip_word (skip_spaces state.cursor) }, Continue)
  | Ctrl_c -> request_exit state
  | Ctrl_d ->
      if state.input <> "" && state.cursor < List.length (codepoints state.input)
      then
        let chars = codepoints state.input in
        let kept = List.filteri (fun i _ -> i <> state.cursor) chars in
        ({ state with input = String.concat "" kept }, Continue)
      else (state, Continue)
  | Ctrl_l -> (state, Clear_screen)
  | Ctrl_p -> (state, Command_palette)
  | Ctrl_t -> (state, Variant_cycle)
  | Shift_tab -> (state, Agent_cycle)
  | Escape ->
      if state.mode = Shell then
        ({ state with mode = Normal; exit_armed = false }, Continue)
      else if state.phase = Running then
        if state.interrupt_armed then
          ( { state with interrupt_armed = false; notice = "interrupting" },
            Interrupt )
        else ({ state with interrupt_armed = true }, Continue)
      else
        (* idle escape clears armed interrupt/exit hints *)
        ({ state with interrupt_armed = false; exit_armed = false }, Continue)
  | Alt_escape ->
      (* Same deviation as the main TUI (Tui_live): Alt+Escape
         is unbound, so while running it is one interrupt
         press; in a web container it is two coalesced esc
         presses and interrupts at once. Idle/shell: inert,
         plain esc keeps its meanings there. *)
      if state.mode = Shell || state.phase <> Running then
        (state, Continue)
      else if
        state.interrupt_armed
        || Image_web_preview.is_web_container ()
      then
        ( { state with interrupt_armed = false; notice = "interrupting" },
          Interrupt )
      else ({ state with interrupt_armed = true }, Continue)
  | Enter -> submit state
  | Newline -> (insert_at_cursor state "\n", Continue)
  | Backspace ->
      if state.mode = Shell && state.cursor = 0 then
        ({ state with mode = Normal }, Continue)
      else if state.cursor = 0 then (state, Continue)
      else
        let chars = codepoints state.input in
        let kept =
          List.filteri (fun i _ -> i <> state.cursor - 1) chars
        in
        ( { state with input = String.concat "" kept; cursor = state.cursor - 1 },
          Continue )
  | Delete ->
      let chars = codepoints state.input in
      if state.cursor >= List.length chars then (state, Continue)
      else
        let kept = List.filteri (fun i _ -> i <> state.cursor) chars in
        ({ state with input = String.concat "" kept }, Continue)
  | Left -> ({ state with cursor = max 0 (state.cursor - 1) }, Continue)
  | Right ->
      ( {
          state with
          cursor =
            min (List.length (codepoints state.input)) (state.cursor + 1);
        },
        Continue )
  | Home -> ({ state with cursor = 0 }, Continue)
  | End ->
      ({ state with cursor = List.length (codepoints state.input) }, Continue)
  | Up ->
      (* prompt.history.previous: only from cursor offset 0;
         otherwise move up a line, then to the start. At the
         oldest entry the step does not apply (history.rs step:
         up at index 0 is None), so an edited recall stays.
         A successful step restores the entry whole
         (footer.prompt.tsx move + restore(value)): shell mode
         and file/agent/skill parts, not text alone; the first
         step stashes the live draft's parts beside its text. *)
      if state.cursor <> 0 || state.history = [] then
        (move_line state true, Continue)
      else if state.history_index = Some 0 then (state, Continue)
      else
        let index =
          match state.history_index with
          | None -> List.length state.history - 1
          | Some i -> max 0 (i - 1)
        in
        let draft, draft_parts =
          match state.history_index with
          | None ->
              ( state.input,
                {
                  shell = state.mode = Shell;
                  attachments = state.attachments;
                  mentions = state.draft_mentions;
                } )
          | Some _ -> (state.history_draft, state.history_draft_parts)
        in
        let parts =
          Option.value
            (List.nth_opt state.history_parts_list index)
            ~default:empty_history_parts
        in
        ( {
            state with
            input = List.nth state.history index;
            attachments = parts.attachments;
            draft_mentions = parts.mentions;
            mode = (if parts.shell then Shell else Normal);
            cursor = 0;
            history_index = Some index;
            history_draft = draft;
            history_draft_parts = draft_parts;
          },
          Continue )
  | Down ->
      let len = List.length (codepoints state.input) in
      if state.cursor <> len then (move_line state false, Continue)
      else
        (match state.history_index with
         | None -> (state, Continue)
         | Some i when i + 1 >= List.length state.history ->
             (* stepping past the newest restores the stash whole *)
             let parts = state.history_draft_parts in
             ( {
                 state with
                 input = state.history_draft;
                 attachments = parts.attachments;
                 draft_mentions = parts.mentions;
                 mode = (if parts.shell then Shell else Normal);
                 cursor = List.length (codepoints state.history_draft);
                 history_index = None;
               },
               Continue )
         | Some i ->
             let text = List.nth state.history (i + 1) in
             let parts =
               Option.value
                 (List.nth_opt state.history_parts_list (i + 1))
                 ~default:empty_history_parts
             in
             ( {
                 state with
                 input = text;
                 attachments = parts.attachments;
                 draft_mentions = parts.mentions;
                 mode = (if parts.shell then Shell else Normal);
                 cursor = List.length (codepoints text);
                 history_index = Some (i + 1);
               },
               Continue ))
  | Char "!" when state.mode = Normal && state.cursor = 0 ->
      ({ state with mode = Shell }, Continue)
  | Char text -> (insert_at_cursor state text, Continue)
  | Other | Ctrl_f | Ctrl_n | Ctrl_space | Wheel_up | Wheel_down
  | Focus_in | Focus_out
  | Mouse _ | Shift_up | Shift_down | Shift_left | Shift_right
  | Function_key _ ->
      (state, Continue)

(* --- terminal loop --- *)

let terminal_size = Tui.terminal_size

(* --- terminal default-color probe (OSC 10/11) ---
   Generic capability for plugin frontends that blend against
   the real terminal fg/bg. Bounded: one query, short deadline,
   [None] for terminals that do not answer (callers fall back,
   never guess). Reply shape: ESC ] 10 ; rgb:RRRR/GGGG/BBBB
   terminated by BEL or ST; components are 1-4 hex digits
   scaled to 8 bits. *)
let parse_osc_color_reply text =
  let find_sub needle =
    let n = String.length needle and h = String.length text in
    let rec go i =
      if i + n > h then None
      else if String.sub text i n = needle then Some i
      else go (i + 1)
    in
    go 0
  in
  let component hex =
    match int_of_string_opt ("0x" ^ hex) with
    | None -> None
    | Some value ->
        let digits = String.length hex in
        if digits = 0 || digits > 4 then None
        else
          let maxv = (1 lsl (4 * digits)) - 1 in
          Some (value * 255 / maxv)
  in
  let slot code =
    match find_sub (Printf.sprintf "]%d;rgb:" code) with
    | None -> None
    | Some at ->
        let rest =
          String.sub text (at + 8) (String.length text - at - 8)
        in
        let stop =
          let rec go i =
            if i >= String.length rest then i
            else
              match rest.[i] with
              | '0' .. '9' | 'a' .. 'f' | 'A' .. 'F' | '/' -> go (i + 1)
              | _ -> i
          in
          go 0
        in
        (match String.split_on_char '/' (String.sub rest 0 stop) with
         | [ r; g; b ] -> (
             match (component r, component g, component b) with
             | Some r, Some g, Some b -> Some (r, g, b)
             | _ -> None)
         | _ -> None)
  in
  (slot 10, slot 11)

(* Query on [fd] (already raw, echo off). Non-tty or no answer
   within [timeout] seconds yields [(None, None)]. Any stray
   bytes read are consumed here; late replies are swallowed by
   the input decoder's OSC handling. *)
let probe_terminal_colors ?(timeout = 0.15) fd =
  if not (Unix.isatty fd) then (None, None)
  else
    try
      let query = "\027]10;?\027\\\027]11;?\027\\" in
      let bytes = Bytes.of_string query in
      ignore (Unix.write Unix.stdout bytes 0 (Bytes.length bytes));
      let deadline = Unix.gettimeofday () +. timeout in
      let buf = Buffer.create 128 in
      let chunk = Bytes.create 256 in
      let rec loop () =
        let fg, bg = parse_osc_color_reply (Buffer.contents buf) in
        if fg <> None && bg <> None then (fg, bg)
        else
          let wait = deadline -. Unix.gettimeofday () in
          if wait <= 0. then (fg, bg)
          else
            match Platform.Process.select [ fd ] [] [] wait with
            | [], _, _ -> (fg, bg)
            | _ ->
                let got = Unix.read fd chunk 0 (Bytes.length chunk) in
                if got = 0 then (fg, bg)
                else begin
                  Buffer.add_subbytes buf chunk 0 got;
                  loop ()
                end
      in
      loop ()
    with Unix.Unix_error _ -> (None, None)

(* Tokens occupying the context window after the most recent
   completed step (last assistant usage, not the session
   cumulative total): input + cache + output of that step. *)
let last_context_used messages =
  List.fold_left
    (fun acc message ->
      match message with
      | Message.Assistant { tokens = Some t; _ } ->
          int_of_float
            (t.Message.input +. t.cache_read +. t.cache_write
           +. t.output)
      | _ -> acc)
    0 messages

(* --- input decoding ---
   Streaming decoder: bytes may arrive in any chunking (fast
   typing, bracketed paste split across reads, CSI sequences with
   modifiers). [feed_decoder] returns every complete key and
   keeps an incomplete tail buffered; [flush_decoder] resolves a
   lone ESC / partial sequence after a short idle timeout so the
   esc key itself never waits for a following byte forever.
   Unknown CSI/SS3/alt sequences decode to Other and are consumed
   whole: no residual parameter bytes fall into the input. *)
type decoder = { mutable pending : string }

let create_decoder () = { pending = "" }

let ctrl_key_of_letter = function
  | 'a' -> Ctrl_a
  | 'c' -> Ctrl_c
  | 'd' -> Ctrl_d
  | 'e' -> Ctrl_e
  | 'f' -> Ctrl_f
  | 'n' -> Ctrl_n
  | 'k' -> Ctrl_k
  | 'l' -> Ctrl_l
  | 'p' -> Ctrl_p
  | 't' -> Ctrl_t
  | 'u' -> Ctrl_u
  | 'w' -> Ctrl_w
  | 'x' -> Ctrl_x
  | _ -> Other

let key_of_control code =
  match code with
  | 1 -> Ctrl_a
  | 3 -> Ctrl_c
  | 4 -> Ctrl_d
  | 0 -> Ctrl_space
  | 5 -> Ctrl_e
  | 6 -> Ctrl_f
  | 14 -> Ctrl_n
  | 9 -> Tab
  | 10 -> Newline (* ctrl+j *)
  | 11 -> Ctrl_k
  | 12 -> Ctrl_l
  | 13 -> Enter
  | 16 -> Ctrl_p
  | 20 -> Ctrl_t
  | 21 -> Ctrl_u
  | 23 -> Ctrl_w
  | 24 -> Ctrl_x
  | 8 | 127 -> Backspace
  | _ -> Other

let csi_key params final =
  let nums =
    String.split_on_char ';' params
    |> List.map (fun part ->
           if part = "" then 1 else Option.value (int_of_string_opt part) ~default:0)
  in
  let first = match nums with n :: _ -> n | [] -> 1 in
  let modifier = match nums with _ :: m :: _ -> m | _ -> 1 in
  let ctrl = (modifier - 1) land 4 <> 0 in
  let shift = (modifier - 1) land 1 <> 0 in
  match final with
  | 'I' when params = "" -> Focus_in
  | 'O' when params = "" -> Focus_out
  | 'A' -> if shift then Shift_up else Up
  | 'B' -> if shift then Shift_down else Down
  | 'C' -> if ctrl then Word_right else if shift then Shift_right else Right
  | 'D' -> if ctrl then Word_left else if shift then Shift_left else Left
  | 'H' -> Home
  | 'F' -> End
  | 'Z' -> Shift_tab
  | '~' -> (
      match first with
      | 11 | 12 | 13 | 14 | 15 | 17 | 18 | 19 | 20 | 21 | 23 | 24 ->
          Function_key
            (match first with
             | 11 -> 1 | 12 -> 2 | 13 -> 3 | 14 -> 4 | 15 -> 5
             | 17 -> 6 | 18 -> 7 | 19 -> 8 | 20 -> 9 | 21 -> 10
             | 23 -> 11 | _ -> 12)
      | 1 | 7 -> Home
      | 2 -> Other (* insert *)
      | 3 -> Delete
      | 4 | 8 -> End
      | 5 -> Page_up
      | 6 -> Page_down
      | 27 ->
          (* modifyOtherKeys: ESC[27;mod;code~ *)
          let code = match nums with _ :: _ :: c :: _ -> c | _ -> 0 in
          if ctrl && code >= 97 && code <= 122 then
            ctrl_key_of_letter (Char.chr code)
          else if code = 13 then if shift then Newline else Enter
          else Other
      | _ -> Other)
  | 'u' ->
      (* kitty keyboard: ESC[code;mod u *)
      if ctrl && first = 32 then Ctrl_space
      else if ctrl && first >= 97 && first <= 122 then
        ctrl_key_of_letter (Char.chr first)
      else if first = 13 then if shift then Newline else Enter
      else if first = 9 then if shift then Shift_tab else Tab
      else if first = 27 then Escape
      else if first = 127 then Backspace
      else if first >= 32 && first < 127 then Char (String.make 1 (Char.chr first))
      else Other
  | _ -> Other

(* Parse one key from the head of [s]. [None] = need more bytes. *)
let parse_key s =
  let n = String.length s in
  if n = 0 then None
  else
    let c = s.[0] in
    if c = '\027' then
      if n = 1 then None
      else if s.[1] = '[' then
        if n >= 6 && String.sub s 0 6 = "\027[200~" then
          (* bracketed paste: whole segment, no per-line submit *)
          let close = "\027[201~" in
          let rec find i =
            if i + 6 > n then None
            else if String.sub s i 6 = close then Some i
            else find (i + 1)
          in
          (match find 6 with
           | None -> None
           | Some i ->
               Some (Paste (String.sub s 6 (i - 6)), i + 6))
        else if n >= 3 && s.[2] = '<' then
          (* SGR mouse: ESC[<button;x;yM/m; wheel = 64/65 *)
          let rec scan i =
            if i >= n then None
            else if s.[i] = 'M' || s.[i] = 'm' then
              let nums =
                String.split_on_char ';' (String.sub s 3 (i - 3))
                |> List.map int_of_string_opt
              in
              let button =
                match nums with b :: _ -> b | [] -> None
              in
              Some
                ( (match (button, nums) with
                   | Some 64, _ -> Wheel_up
                   | Some 65, _ -> Wheel_down
                   | Some b, [ _; Some x; Some y ] ->
                       Mouse (b, x, y, s.[i] = 'M')
                   | _ -> Other),
                  i + 1 )
            else scan (i + 1)
          in
          scan 3
        else
          let rec scan i =
            if i >= n then None
            else
              let code = Char.code s.[i] in
              if code >= 0x40 && code <= 0x7e then
                Some
                  ( csi_key (String.sub s 2 (i - 2)) s.[i],
                    i + 1 )
              else if code >= 0x20 && code <= 0x3f then scan (i + 1)
              else Some (Other, i)
          in
          scan 2
      else if s.[1] = ']' then
        (* OSC reply (e.g. late OSC 10/11 palette answer): swallow
           through BEL or ST so it never reaches the composer *)
        let rec find i =
          if i >= n then None
          else if s.[i] = '\007' then Some (Other, i + 1)
          else if s.[i] = '\027' && i + 1 < n && s.[i + 1] = '\\' then
            Some (Other, i + 2)
          else find (i + 1)
        in
        find 2
      else if s.[1] = 'O' then
        if n < 3 then None
        else
          Some
            ( (match s.[2] with
               | 'A' -> Up
               | 'B' -> Down
               | 'C' -> Right
               | 'D' -> Left
               | 'H' -> Home
               | 'F' -> End
               | 'P' -> Function_key 1
               | 'Q' -> Function_key 2
               | 'R' -> Function_key 3
               | 'S' -> Function_key 4
               | _ -> Other),
              3 )
      else if s.[1] = '\r' || s.[1] = '\n' then Some (Newline, 2)
      else if s.[1] = '\027' then
        Some (Alt_escape, 2) (* alt+escape: one event *)
      else Some (Other, 2) (* alt+key: consumed, nothing inserted *)
    else if c = '\r' && n >= 2 && s.[1] = '\n' then
      (* Cooked-console Enter flushes as CRLF in one read
         (Windows run 52080689112): one Enter key, not Enter
         plus a queued Newline. Bracketed paste above keeps
         its CRLF as text; CR CR stays two Enters. *)
      Some (Enter, 2)
    else if Char.code c < 0x20 || c = '\127' then
      Some (key_of_control (Char.code c), 1)
    else if Char.code c < 0x80 then Some (Char (String.make 1 c), 1)
    else
      let need =
        if Char.code c < 0xE0 then 2
        else if Char.code c < 0xF0 then 3
        else 4
      in
      if n < need then
        (* incomplete only if the tail could still complete it *)
        let rec cont i =
          i >= n || (Char.code s.[i] land 0xC0 = 0x80 && cont (i + 1))
        in
        if cont 1 then None else Some (Char "\xef\xbf\xbd", 1)
      else Some (Char (String.sub s 0 need), need)

let feed_decoder decoder chunk =
  decoder.pending <- decoder.pending ^ chunk;
  let rec go acc =
    match parse_key decoder.pending with
    | None -> List.rev acc
    | Some (key, consumed) ->
        decoder.pending <-
          String.sub decoder.pending consumed
            (String.length decoder.pending - consumed);
        go (key :: acc)
  in
  go []

let flush_decoder decoder =
  let pending = decoder.pending in
  decoder.pending <- "";
  if pending = "" then []
  else if pending = "\027" then [ Escape ]
  else if
    String.length pending >= 6 && String.sub pending 0 6 = "\027[200~"
  then
    (* unterminated paste at EOF/timeout: insert what arrived *)
    [ Paste (String.sub pending 6 (String.length pending - 6)) ]
  else [ Other ]

let decode_keys chunk =
  let decoder = create_decoder () in
  let keys = feed_decoder decoder chunk in
  keys @ flush_decoder decoder

(* One decoder + key queue per process: read_key is only ever
   driven from the mini main thread. *)
let input_decoder = create_decoder ()
let input_queue : key list ref = ref []

(* Wait for one key. [timeout] bounds the wait (None = the next
   key or a resize, surfaced as Other so loops repaint); a
   timeout returns None so the caller can tick/drain events.
   EOF surfaces as Eof once the queue drains, never a busy loop. *)
let read_key_timeout fd timeout =
  let start_size = terminal_size () in
  let deadline =
    Option.map (fun seconds -> Unix.gettimeofday () +. seconds) timeout
  in
  let rec loop () =
    match !input_queue with
    | key :: rest ->
        input_queue := rest;
        Some key
    | [] ->
        let now = Unix.gettimeofday () in
        let wait =
          match deadline with
          | None -> 0.25
          | Some deadline -> min 0.25 (max 0. (deadline -. now))
        in
        if wait <= 0. then None
        else
          (match Platform.Process.select [ fd ] [] [] wait with
           | [], _, _ ->
               if terminal_size () <> start_size then Some Other
               else if input_decoder.pending <> "" then begin
                 (* partial sequence went idle: lone esc etc. *)
                 input_queue := flush_decoder input_decoder;
                 loop ()
               end
               else loop ()
           | _ -> (
               let buf = Bytes.create 8192 in
               match Unix.read fd buf 0 (Bytes.length buf) with
               | 0 ->
                   if input_decoder.pending <> "" then begin
                     input_queue := flush_decoder input_decoder @ [ Eof ];
                     loop ()
                   end
                   else Some Eof
               | got ->
                   input_queue :=
                     feed_decoder input_decoder (Bytes.sub_string buf 0 got);
                   if !input_queue = [] then
                     (* incomplete sequence: brief grace for the rest *)
                     match Platform.Process.select [ fd ] [] [] 0.025 with
                     | [], _, _ ->
                         input_queue := flush_decoder input_decoder;
                         loop ()
                     | _ -> loop ()
                     | exception Unix.Unix_error (Unix.EINTR, _, _) -> loop ()
                   else loop ()
               | exception Unix.Unix_error (Unix.EINTR, _, _) -> loop ())
           | exception Unix.Unix_error (Unix.EINTR, _, _) ->
               if terminal_size () <> start_size then Some Other else loop ())
  in
  loop ()

let read_key fd =
  match read_key_timeout fd None with Some key -> key | None -> Other

let fail message =
  Printf.eprintf "\027[91m\027[1mError: \027[0m%s\n" message;
  1

let read_all_stdin () =
  let buf = Buffer.create 256 in
  (try
     while true do
       Buffer.add_channel buf stdin 256
     done
   with End_of_file -> ());
  Buffer.contents buf

(* Split-footer loop skeleton: scrollback is printed once and only
   appended to; the footer region is repainted in place. No alternate
   screen, so terminal scrollback keeps the transcript. *)
let run ?(options = default_options) session =
  match validate_options options with
  | Error message -> fail message
  | Ok () ->
      if not (Unix.isatty Unix.stdout) then
        fail "opencode mini requires a TTY stdout"
      else
        let piped =
          if Unix.isatty Unix.stdin then None else Some (read_all_stdin ())
        in
        let initial = merge_input piped options.prompt in
        let input_fd, close_input =
          if Unix.isatty Unix.stdin then (Unix.stdin, fun () -> ())
          else
            try
              let fd =
                Unix.openfile Platform.Terminal.controlling_terminal_path
                  [ Unix.O_CLOEXEC; Unix.O_RDONLY ] 0
              in
              (fd, fun () -> Unix.close fd)
            with Unix.Unix_error _ -> (Unix.stdin, fun () -> ())
        in
        if (not (Unix.isatty Unix.stdin)) && input_fd = Unix.stdin then
          fail "opencode mini requires a controlling terminal for input"
        else begin
          let options =
            if options.directory = "" then
              { options with directory = Sys.getcwd () }
            else options
          in
          let state = ref (create ~options session) in
          (match initial with
           | Some text when trim text <> "" ->
               state := { !state with input = text; cursor = 0 };
               let next, _ = submit !state in
               state := next
           | _ -> ());
          (* Windows: console VT raw mode (Enter is CR, ctrl+c
             is a byte); POSIX: the exact termios transform. *)
          let term_mode =
            Platform.Terminal.create input_fd ~windows:Platform.Terminal.Raw_no_isig
              (fun original ->
                {
                  original with
                  Unix.c_icanon = false;
                  c_echo = false;
                  c_isig = false;
                  c_ixon = false;
                  c_icrnl = false;
                  c_vmin = 1;
                  c_vtime = 0;
                })
          in
          let footer_height = ref 0 in
          let parked_row = ref 0 in
          let to_frame_top () =
            if !footer_height > 0 then
              Printf.printf "\r\027[%dA" !parked_row
          in
          let paint_footer () =
            let width, height = terminal_size () in
            to_frame_top ();
            let lines = footer_lines ~width ~height !state in
            List.iter
              (fun line -> print_string ("\r\027[2K" ^ line ^ "\r\n"))
              lines;
            footer_height := List.length lines;
            let row, col = prompt_cursor ~width ~height !state in
            parked_row := row;
            Printf.printf "\027[%dA\r" (List.length lines - row);
            if col > 0 then Printf.printf "\027[%dC" col;
            flush stdout
          in
          let append_scrollback lines =
            to_frame_top ();
            List.iter
              (fun line -> print_string ("\r\027[2K" ^ line ^ "\r\n"))
              lines;
            footer_height := 0;
            paint_footer ()
          in
          Platform.Terminal.apply term_mode;
          print_string "\027[?2004h\027[?1004h";
          flush stdout;
          let restore () =
            print_string "\027[?2004l\027[?1004l";
            flush stdout;
            Platform.Terminal.restore term_mode;
            close_input ()
          in
          (try
             let width, _ = terminal_size () in
             List.iter print_endline (scrollback_lines ~width !state);
             paint_footer ();
             let rec loop () =
               let key = read_key input_fd in
               (* Focus-in after switching away: re-assert paste/
                  focus modes a terminal may have dropped while
                  unfocused; the footer repaint below follows. *)
               if key = Focus_in then begin
                 print_string "\027[?2004h\027[?1004h";
                 flush stdout
               end;
               let next, action = step !state key in
               let submitted =
                 match action with
                 | Submit text | Shell_submit text -> Some text
                 | _ -> None
               in
               state := next;
               match action with
               | Exit -> ()
               | Clear_screen ->
                   print_string "\027[H\027[2J";
                   footer_height := 0;
                   parked_row := 0;
                   let width, _ = terminal_size () in
                   List.iter print_endline (scrollback_lines ~width !state);
                   paint_footer ();
                   loop ()
               | _ ->
                   (match submitted with
                    | Some text ->
                        let width, _ = terminal_size () in
                        append_scrollback
                          (entry_lines ~width ~mono:options.mono
                             { kind = User; text; detail = "" })
                    | None -> paint_footer ());
                   loop ()
             in
             loop ()
           with e ->
             restore ();
             raise e);
          restore ();
          if (not !state.first) && options.splash_show then begin
            let width, _ = terminal_size () in
            List.iter print_endline (exit_splash_lines ~width !state)
          end;
          0
        end

(* TUI live turn wiring: submit -> streaming Turn.event fold ->
   message rendering, with spinner, two-stage esc interrupt and the
   permission footer. Interface semantics are 1:1 opencode: layout,
   keybindings and theme stay in lib/tui.ml, lib/tui_message.ml,
   lib/tui_dialog.ml and lib/tui_theme.ml; the permission footer
   state machine is Mini_service's (permission.shared.ts) and the
   interrupt hint/spinner come from Tui_message
   (component/prompt/index.tsx InterruptHint, component/spinner.tsx).
   This module is the transport-independent core: the caller injects
   a [transport] emitting provider-neutral [Turn.event]s (mock in
   tests; Provider_transport.stream_openai/stream_anthropic adapt to
   it at the cli wiring segment) and an [ask] for permission
   requests raised while a turn runs. *)

(* [session] is the live session object the prompt was admitted
   to (the user message is already appended to it): after
   session.new/session.clear or a tab switch this is NOT the
   session the TUI started on, so transports must run the turn
   against it, never a startup-captured session. *)
type request = {
  session : Session.t;
  session_id : string;
  prompt : string;
  agent : string;
  model : Message.model_ref;
}

(* Emits one turn's events through the callback; Ok when the stream
   ends, Error message on failure. The [ask] callback answers
   permission requests raised mid-turn (tool loop); the footer is
   put up before it is consulted. Provider transports ignore it. *)
type ask = Permission.request -> Permission.reply * string option

type transport =
  request -> (Turn.event -> unit) -> ask -> (unit, string) result

(* The transport result is a bare message; the cli transport parks
   the structured SessionError here so the settled assistant
   message keeps type/status/retryAfterMs (the TUI reads
   retryAfterMs for usage-limit resets). *)
(* Per drive thread: concurrent sessions must not take each
   other's structured error. *)
let structured_errors : (int, Message.error option) Hashtbl.t =
  Hashtbl.create 8

let structured_errors_mutex = Mutex.create ()

let set_structured_error error =
  Mutex.lock structured_errors_mutex;
  Hashtbl.replace structured_errors (Thread.id (Thread.self ())) error;
  Mutex.unlock structured_errors_mutex

let take_structured_error message =
  Mutex.lock structured_errors_mutex;
  let error =
    Option.join
      (Hashtbl.find_opt structured_errors (Thread.id (Thread.self ())))
  in
  Hashtbl.remove structured_errors (Thread.id (Thread.self ()));
  Mutex.unlock structured_errors_mutex;
  match error with
  | Some error when error.Message.message = message -> Some error
  | _ -> None

type phase = Idle | Running

type permission_footer = {
  request : Permission.request;
  footer : Mini_service.permission_state;
  expanded : bool;
  (* routes/session/permission.rs: [child] is whether the
     *requesting* session has a parent (its rejection asks for a
     reason); [show_view]/[origin] apply when the asker sits below
     the viewed session (the View choice and the origin line).
     Tui_app enriches these from its session table; the default
     here is the viewed session's own parentage (the ask usually
     belongs to it or below it) with no View, and enrichment
     corrects both to the requesting session. *)
  child : bool;
  show_view : bool;
  origin : string option;
  scroll : int;
  (* permission.tsx EditBody scrollbox offset (wheel / scrollbar
     drag over the diff or patch body) *)
}

type state = {
  app : Tui_notty.app;
  (* the session/agent/model the running turn was admitted with:
     switching session or selection mid-turn must not move the
     settle (or its attribution) to the new target *)
  turn_session : Session.t option;
  turn_agent : string;
  turn_model : Message.model_ref;
  phase : phase;
  turn : Turn.state option;
  frame : int;
  started_at : float option;
  interrupt_armed_at : float option;
  (* prompt/index.tsx session.interrupt: every press schedules its
     own 5s setTimeout clearing the count, and no press (or the
     status/reset clears) cancels an earlier one, so a timer from
     an earlier press can disarm a later arm. Deadlines of the
     still-pending clears, oldest first. *)
  interrupt_clear_at : float list;
  permission : permission_footer option;
  last_error : string option;
  expanded_reasoning_groups : string list;
}

type action =
  | Continue
  | Exit
  | Submit of string
  | Command of string
  | Interrupt
  | Permission_reply of Mini_service.permission_reply
  | Permission_view of string

let create ?width ?height tui =
  {
    app = Tui_notty.create_app ?width ?height tui;
    turn_session = None;
    turn_agent = tui.Tui.agent;
    turn_model =
      { Message.id = tui.Tui.model; providerID = tui.Tui.provider; variant = tui.Tui.variant };
    phase = Idle;
    turn = None;
    frame = 0;
    started_at = None;
    interrupt_armed_at = None;
    interrupt_clear_at = [];
    permission = None;
    last_error = None;
    expanded_reasoning_groups = [];
  }

let of_app app =
  {
    app;
    turn_session = None;
    turn_agent = app.tui.Tui.agent;
    turn_model =
      {
        Message.id = app.tui.Tui.model;
        providerID = app.tui.Tui.provider;
        variant = app.tui.Tui.variant;
      };
    phase = Idle;
    turn = None;
    frame = 0;
    started_at = None;
    interrupt_armed_at = None;
    interrupt_clear_at = [];
    permission = None;
    last_error = None;
    expanded_reasoning_groups = [];
  }

let is_running state = state.phase = Running
let awaiting_permission state = state.permission <> None

let model_ref state =
  let tui = state.app.tui in
  {
    Message.id = tui.Tui.model;
    providerID = tui.Tui.provider;
    variant = tui.Tui.variant;
  }

let request_of_prompt state prompt =
  {
    session = state.app.tui.session;
    session_id = Session.id state.app.tui.session;
    prompt;
    agent = state.app.tui.agent;
    model = model_ref state;
  }

(* --- turn lifecycle --- *)

let begin_turn ?(now = Unix.gettimeofday ()) state _prompt =
  {
    state with
    turn_session = Some state.app.tui.session;
    turn_agent = state.app.tui.agent;
    turn_model = model_ref state;
    phase = Running;
    turn = Some (Turn.empty ());
    frame = 0;
    started_at = Some now;
    interrupt_armed_at = None;
    last_error = None;
  }

let on_turn_event state event =
  match state.turn with
  | None -> state
  | Some turn ->
      ignore (Turn.reduce turn event);
      state

(* The in-progress assistant message, folded from the events seen so
   far. Rendered (without the completed footer) while running. *)
let live_message state =
  match state.turn with
  | None -> None
  | Some turn ->
      Some
        (Message.assistant ~agent:state.turn_agent ~model:state.turn_model
           (Turn.content turn))

(* The live tail to paint beside [history]: [None] when the
   fold's terminal step already settled into history as its
   last assistant message.  The runner settles an intermediate
   step into the session and only then starts the next step;
   the boundary Step_start resets the fold, but a frame can
   still land between the settle and the event, painting the
   step twice (history copy + live tail -- the ghost duplicate
   that lingered until the next step's first token).  Tool call
   ids are the identity: a verbatim text repeat carrying a new
   call still paints. *)
let live_message_unsettled state history =
  match state.turn with
  | Some turn when turn.Turn.terminal <> None ->
      let content = Turn.content turn in
      let has_tool =
        List.exists
          (function Message.Tool _ -> true | _ -> false)
          content
      in
      if not has_tool then live_message state
      else
        let rec last_assistant = function
          | [] -> None
          | Message.Assistant { content; _ } :: _ -> Some content
          | _ :: rest -> last_assistant rest
        in
        let part_same a b =
          match (a, b) with
          | Message.Text x, Message.Text y -> x.text = y.text
          | Message.Reasoning x, Message.Reasoning y -> x.text = y.text
          | Message.Tool x, Message.Tool y -> x.id = y.id && x.name = y.name
          | _ -> false
        in
        (match last_assistant (List.rev history) with
         | Some settled
           when List.length settled = List.length content
                && List.for_all2 part_same settled content ->
             None
         | _ -> live_message state)
  | _ -> live_message state

let started_ms state =
  Option.map (fun started -> Int64.of_float (started *. 1000.)) state.started_at

let duration_ms ?(now = Unix.gettimeofday ()) state =
  match state.started_at with
  | None -> None
  | Some started -> Some (int_of_float ((now -. started) *. 1000.))

let settle state message =
  let session =
    Option.value state.turn_session ~default:state.app.tui.session
  in
  ignore (Session.add_message session message);
  {
    state with
    phase = Idle;
    turn = None;
    interrupt_armed_at = None;
    permission = None;
  }

(* Stream ended cleanly: fold must have a terminal finish, exactly
   as the runner requires; a finish error settles with that error. *)
let finish_turn state =
  match state.turn with
  | None -> (state, None)
  | Some turn -> (
      match Turn.complete turn with
      | Error message ->
          let assistant =
            Message.assistant
              ~error:(Message.error_of_message message)
              ?time_created:(started_ms state)
              ?time_first_token:turn.Turn.time_first_token
              ?time_streamed:turn.Turn.time_streamed
              ~time_completed:(Message.now_ms ())
              ~agent:state.turn_agent ~model:state.turn_model
              (Message.fail_unsettled_tools (Turn.content turn))
          in
          ({ (settle state assistant) with last_error = Some message },
           Some message)
      | Ok result ->
          let error =
            if result.Turn.finish.reason = Turn.Error then
              Some
                (Message.error_of_message
                   (Option.value result.Turn.finish.detail
                      ~default:"The model returned an error."))
            else None
          in
          let assistant =
            Message.assistant
              ~finish:(Turn.finish_reason_to_string result.Turn.finish.reason)
              ?rawFinish:result.Turn.finish.raw
              ?cost:
                (Option.bind result.Turn.usage (fun u -> u.Turn.cost_usd))
              ~tokens:result.Turn.tokens ?error
              ?time_created:(started_ms state)
              ?time_first_token:result.Turn.time_first_token
              ?time_streamed:result.Turn.time_streamed
              ~time_completed:(Message.now_ms ())
              ~agent:state.turn_agent ~model:state.turn_model
              result.Turn.content
          in
          let state = settle state assistant in
          (match error with
           | Some e -> ({ state with last_error = Some e.message }, Some e.message)
           | None -> (state, None)))

let fail_turn state message =
  let error =
    match take_structured_error message with
    | Some error -> error
    | None -> Message.error_of_message message
  in
  match state.turn with
  | None -> ({ state with last_error = Some message }, Some message)
  | Some turn ->
      let assistant = Message.assistant ~error
          ?time_created:(started_ms state)
          ?time_first_token:turn.Turn.time_first_token
          ?time_streamed:turn.Turn.time_streamed
          ~time_completed:(Message.now_ms ())
          ~agent:state.turn_agent ~model:state.turn_model
          (Message.fail_unsettled_tools (Turn.content turn))
      in
      ({ (settle state assistant) with last_error = Some message },
       Some message)

(* session.interrupt: partial content settles with the original
   (I18n.tr "Step interrupted") error, which the assistant footer renders as
   "· interrupted" (routes/session/index.tsx AssistantFooter). *)
let interrupt_turn state =
  match state.turn with
  | None -> state
  | Some turn ->
      let assistant =
        Message.assistant
          ~error:
            {
              Message.type_ = "aborted";
              message = "Step interrupted";
              status = None;
              retryAfterMs = None; response_body = None;
            }
          ?time_created:(started_ms state)
          ?time_first_token:turn.Turn.time_first_token
          ?time_streamed:turn.Turn.time_streamed
          ~time_completed:(Message.now_ms ())
          ~agent:state.turn_agent ~model:state.turn_model
          (Message.fail_unsettled_tools (Turn.content turn))
      in
      settle state assistant

(* --- permission footer --- *)

let request_permission state (request : Permission.request) =
  let viewed = state.app.tui.Tui.session in
  {
    state with
    permission =
      Some
        {
          request;
          footer = Mini_service.permission_create request;
          expanded = false;
          (* permission.tsx session()?.parentID: empty is falsy,
             so reject replies at once instead of asking why *)
          child =
            (match viewed.Session.parentID with
             | Some parent -> parent <> ""
             | None -> false);
          show_view = false;
          origin = None;
          scroll = 0;
        };
  }

(* routes/session/permission.tsx + util/permission.ts:
   permissionPresentation per action. *)
let permission_presentation ?(base = "") ?home
    (request : Permission.request) =
  (* util/permission.ts formatPath: relative to the session
     directory, home-abbreviated outside it. Without a base
     (unit surfaces) the raw path stands. *)
  let fmt path =
    if base = "" || path = "" then path
    else Tui_util.format_path ?home ~base (Some path)
  in
  let action =
    match request.action with
    | "bash" -> "shell"
    | "task" -> "subagent"
    | "apply_patch" -> "patch"
    | a -> a
  in
  let input = Option.value request.tool_input ~default:Message.Null in
  let field name =
    match input with
    | Message.Object fields -> (
        match List.assoc_opt name fields with
        | Some (Message.String v) -> v
        | _ -> "")
    | _ -> ""
  in
  let meta name =
    match List.assoc_opt name request.metadata with
    | Some value -> value
    | None -> (
        match request.metadata_json with
        | Some metadata -> (
            match List.assoc_opt name metadata with
            | Some (Message.String value) -> value
            | _ -> "")
        | None -> "")
  in
  let first_resource =
    match request.resources with r :: _ -> r | [] -> ""
  in
  let path =
    let p = field "path" in
    if p <> "" then p
    else
      let p = field "filePath" in
      if p <> "" then p else field "filepath"
  in
  match action with
  | "edit" ->
      let file = if path <> "" then path else first_resource in
      ("\u{2192}", "Edit " ^ fmt file, [])
  | "read" | "list" ->
      let value = if path <> "" then path else first_resource in
      let title = if action = "read" then "Read" else "List" in
      ( "\u{2192}",
        title ^ " " ^ fmt value,
        if value = "" then [] else [ "Path: " ^ fmt value ] )
  | "glob" | "grep" ->
      let pattern =
        let p = field "pattern" in
        if p <> "" then p else first_resource
      in
      let title = if action = "glob" then "Glob" else "Grep" in
      ( "\u{2731}",
        title ^ " \"" ^ pattern ^ "\"",
        if pattern = "" then [] else [ "Pattern: " ^ pattern ] )
  | "shell" ->
      let command = field "command" in
      ( "#",
        "Shell command",
        if command <> "" then [ "$ " ^ command ]
        else List.map (fun r -> "- " ^ r) request.resources )
  | "subagent" ->
      let agent =
        let a = field "agent" in
        let a = if a <> "" then a else field "subagent_type" in
        if a = "" then "general" else a
      in
      let description = field "description" in
      let title =
        Tui.titlecase agent ^ " Subagent"
      in
      ( "#",
        title,
        if description = "" then [] else [ "\u{25c9} " ^ description ] )
  | "webfetch" ->
      let url =
        let u = field "url" in
        if u <> "" then u else meta "url"
      in
      ("%", "WebFetch " ^ url, if url = "" then [] else [ "URL: " ^ url ])
  | "websearch" ->
      let query =
        let q = field "query" in
        if q <> "" then q else meta "query"
      in
      let provider = meta "provider" in
      let title =
        if provider = "" then "Web Search"
        else
          "Web Search via "
          ^ Tui_message.web_search_provider_name (Some provider)
      in
      ( "\u{25c8}",
        (if query = "" then title else title ^ " \"" ^ query ^ "\""),
        if query = "" then [] else [ "Query: " ^ query ] )
  | "lsp" ->
      let operation =
        let o = field "operation" in
        if o = "" then "request" else o
      in
      (* util/permission.ts finiteNumber + `${line}:${character}`:
         JS number text, so 1e21, 1e-7 and -0 render as JS does *)
      let number name =
        match input with
        | Message.Object fields -> (
            match List.assoc_opt name fields with
            | Some (Message.Int value) ->
                Some (Json.js_number_text (float_of_int value))
            | Some (Message.Float value)
              when Float.is_finite value ->
                Some (Json.js_number_text value)
            | _ -> None)
        | _ -> None
      in
      let position =
        match (number "line", number "character") with
        | Some line, Some character -> Some (line ^ ":" ^ character)
        | _ -> None
      in
      ( "\u{2192}",
        "LSP " ^ operation
        ^ (if path = "" then ""
           else
             " " ^ fmt path
             ^ match position with
               | Some position -> ":" ^ position
               | None -> ""),
        (* util/permission.ts: the Operation line gates on the
           raw input.operation truthiness, not on its text -- a
           non-string truthy value (123, true, {}) still shows
           the line, reading the "request" fallback, while 0,
           false, null and "" hide it *)
        (let operation_truthy =
           match input with
           | Message.Object fields -> (
               match List.assoc_opt "operation" fields with
               | Some (Message.String text) -> text <> ""
               | Some (Message.Bool value) -> value
               | Some (Message.Int value) -> value <> 0
               | Some (Message.Float value) ->
                   value <> 0. && not (Float.is_nan value)
               | Some (Message.Array _ | Message.Object _) -> true
               | Some Message.Null | None -> false)
           | _ -> false
         in
         if operation_truthy then [ "Operation: " ^ operation ] else [])
        @ (if path = "" then [] else [ "Path: " ^ fmt path ])
        @ match position with
          | Some position -> [ "Position: " ^ position ]
          | None -> [] )
  | "external_directory" ->
      let raw =
        let r = meta "parentDir" in
        let r = if r <> "" then r else meta "filepath" in
        if r <> "" then r else first_resource
      in
      let directory =
        match String.index_opt raw '*' with
        | None -> raw
        | Some i ->
            let prefix = String.sub raw 0 i in
            (* util/permission.ts wildcardDirectory: a root
               prefix ("/", "//", "C:\\") keeps its slash *)
            let is_root =
              let rec all_slashes i =
                i >= String.length prefix
                || ((prefix.[i] = '/' || prefix.[i] = '\\')
                    && all_slashes (i + 1))
              in
              (prefix <> "" && all_slashes 0)
              || (String.length prefix = 3
                  && ((prefix.[0] >= 'a' && prefix.[0] <= 'z')
                      || (prefix.[0] >= 'A' && prefix.[0] <= 'Z'))
                  && prefix.[1] = ':'
                  && (prefix.[2] = '/' || prefix.[2] = '\\'))
            in
            if is_root then prefix
            else
              let rec strip s =
                let n = String.length s in
                if n > 1 && (s.[n - 1] = '/' || s.[n - 1] = '\\') then
                  strip (String.sub s 0 (n - 1))
                else s
              in
              strip prefix
      in
      ( "\u{2190}",
        "Access external directory " ^ fmt directory,
        List.map (fun r -> "- " ^ r) request.resources )
  | "artifact_publish" ->
      ( "\u{2191}",
        Printf.sprintf "Publish \"%s\" to %s (%s)" (meta "title")
          (meta "destination") (meta "visibility"),
        [] )
  | "doom_loop" ->
      ( "\u{27f3}",
        "Continue after repeated failures",
        [ "This keeps the session running despite repeated failures." ] )
  | _ ->
      ("\u{2699}", "Call tool " ^ request.action, [ "Tool: " ^ request.action ])

(* SessionQuestion options: always only when save patterns exist. *)
let permission_options_of ?(show_view = false)
    (request : Permission.request) =
  let base =
    match request.save with
    | Some (_ :: _) ->
        [
          Mini_service.Once;
          Mini_service.Always_option;
          Mini_service.Reject_option;
        ]
    | _ -> [ Mini_service.Once; Mini_service.Reject_option ]
  in
  (* permission.rs choices(): a request from below the viewed
     session ends with View, which jumps to the asker and leaves
     the request pending *)
  if show_view then base @ [ Mini_service.View_option ] else base

(* permission.shared.ts permissionOptions: the always stage is a
   final confirmation (Confirm/Cancel) before granting permanent
   access; selecting Always + enter lands here, it does not reply. *)
let permission_options_for ?(show_view = false)
    (footer : Mini_service.permission_state)
    (request : Permission.request) =
  match footer.stage with
  | Mini_service.Always -> [ Mini_service.Confirm; Mini_service.Cancel ]
  | Mini_service.Reject_stage -> []
  | Mini_service.Permission -> permission_options_of ~show_view request

let permission_edit_diff (request : Permission.request) =
  (* metadata.files[0].patch/diff (request.files), else patchText *)
  let from_files =
    match request.files with
    | Some (Message.Array (first :: _)) -> (
        let get name =
          match first with
          | Message.Object fields -> (
              match List.assoc_opt name fields with
              | Some (Message.String v) when v <> "" -> Some v
              | _ -> None)
          | _ -> None
        in
        match get "patch" with Some _ as v -> v | None -> get "diff")
    | _ -> None
  in
  match from_files with
  | Some _ as v -> v
  | None -> (
      (* util/permission.ts: metadata.diff is the next fallback
         before the patchText patch body *)
      let from_metadata =
        match List.assoc_opt "diff" request.metadata with
        | Some value when value <> "" -> Some value
        | _ -> (
            match request.metadata_json with
            | Some metadata -> (
                match List.assoc_opt "diff" metadata with
                | Some (Message.String value) when value <> "" ->
                    Some value
                | _ -> None)
            | None -> None)
      in
      match from_metadata with
      | Some _ as v -> v
      | None -> (
      match request.tool_input with
      | Some (Message.Object fields) -> (
          match List.assoc_opt "patchText" fields with
          | Some (Message.String v) when v <> "" -> Some v
          | _ -> None)
      | _ -> None))

(* permission.rs question_view hints: the fullscreen shortcut
   (only when bound), ⇆ select (only with more than one choice),
   enter confirm. The Always confirm stage is mini-only; its esc
   cancel hint stays for that dead-in-main stage. *)
let permission_hint_pairs ?(fullscreen_key = Some "ctrl+f") ~expanded
    ~choices ~always_stage () =
  (match fullscreen_key with
   | Some key -> [ (key, if expanded then "minimize" else "fullscreen") ]
   | None -> [])
  @ (if choices > 1 then [ ("\u{21c6}", "select") ] else [])
  @ [ ("enter", "confirm") ]
  @ (if always_stage then [ ("esc", "cancel") ] else [])

(* permission.rs footer band stacking: narrow (< 80) or the choices
   and hints no longer fit side by side in the box (its border and
   padding taken off), so the hints drop to their own row instead
   of clipping enter confirm. The reject band stacks when narrow. *)
let permission_stacked ?(fullscreen_key = Some "ctrl+f") ~width state =
  match state.permission with
  | None -> false
  | Some { request; footer; expanded; show_view; _ } ->
      if footer.stage = Mini_service.Reject_stage then width < 80
      else
        let options = permission_options_for ~show_view footer request in
        let choices_w =
          List.fold_left
            (fun acc option ->
              acc + Tui.text_width (Mini_service.permission_label option) + 2)
            0 options
          + max 0 (List.length options - 1)
        in
        let hints =
          permission_hint_pairs ~fullscreen_key ~expanded
            ~choices:(List.length options)
            ~always_stage:(footer.stage = Mini_service.Always) ()
        in
        let hints_w =
          List.fold_left
            (fun acc (key, label) ->
              acc + Tui.text_width key + 1 + Tui.text_width label)
            0 hints
          + 2 * max 0 (List.length hints - 1)
        in
        width < 80 || choices_w + hints_w + 1 > width - 6

(* SessionQuestion box (permission.rs): left ┃ border, raised bg,
   header △ + origin + icon/title, body, actions bar on decreased
   bg with fullscreen / ⇆ select / enter confirm hints. *)
let permission_lines ?color ?(diff_view = "auto")
    ?(diff_wrap = Tui_message.Wrap_word)
    ?(fullscreen_key = Some "ctrl+f") ?(waiting = 1) ?height
    ?scroll_metrics ~width state =
  match state.permission with
  | None -> []
  | Some
      ({ request; footer; expanded; origin; show_view; scroll; _ } as
       pending) ->
      ignore pending;
      let tui = state.app.tui in
      let color = Option.value color ~default:tui.color_enabled in
      let theme = tui.theme in
      let width = max 10 width in
      let raised = theme.Tui_theme.background_raised_base in
      let actions_bg = Tui_theme.decrease theme raised 1 in
      let styled ?fg ?bg text =
        Tui_theme.style ~enabled:color ?fg ?bg text
      in
      let row ?(bg = raised) ?(border_fg = theme.Tui_theme.background_action_primary.focused)
          segments =
        let visible =
          List.fold_left (fun acc (t, _) -> acc + Tui.text_width t) 1 segments
        in
        styled ~fg:border_fg ~bg "\u{2503}"
        ^ String.concat ""
            (List.map
               (fun (text, fg) -> styled ~fg ~bg text)
               segments)
        ^ styled ~bg (String.make (max 0 (width - visible)) ' ')
      in
      let blank ?bg ?border_fg () = row ?bg ?border_fg [] in
      let base = theme.Tui_theme.text_base in
      let muted = theme.Tui_theme.text_muted in
      let icon, title, lines =
        permission_presentation ~base:state.app.tui.Tui.directory
          ?home:(Sys.getenv_opt "HOME") request
      in
      let reject = footer.stage = Mini_service.Reject_stage in
      let always_stage = footer.stage = Mini_service.Always in
      let header =
        if reject then
          [
            blank ~border_fg:theme.Tui_theme.text_feedback_error.base ();
            row
              ~border_fg:theme.Tui_theme.text_feedback_error.base
              [
                ("  ", base);
                ( "\u{25b3} ",
                  theme.Tui_theme.text_feedback_error.base );
                ("Reject permission", base);
              ];
            blank ~border_fg:theme.Tui_theme.text_feedback_error.base ();
            row
              ~border_fg:theme.Tui_theme.text_feedback_error.base
              [ ("   Tell OpenCode what to do differently", muted) ];
            blank ~border_fg:theme.Tui_theme.text_feedback_error.base ();
          ]
        else
          let title_row =
            (* permission.rs: only the exact "shell" action hides
               the icon/title row; a legacy "bash" ask shows
               "# Shell command" *)
            if request.action = "shell" || title = "" then []
            else
              [
                row
                  [
                    ("   ", muted);
                    (icon ^ " ", muted);
                    (Tui.truncate (max 1 (width - 8)) title, base);
                  ];
              ]
          in
          [
            blank ();
            row
              ([
                 ("  ", base);
                 ("\u{25b3} ", theme.Tui_theme.text_feedback_warning.base);
                 ( (if always_stage then "Always allow"
                    else "Permission required"),
                   base );
               ]
              @
              (* permission.rs: "1 of N" at the title row's right
                 when more requests wait in the subtree *)
              if waiting > 1 then
                let label = Printf.sprintf "1 of %d" waiting in
                let title =
                  if always_stage then "Always allow"
                  else "Permission required"
                in
                let used = 1 + 2 + 2 + Tui.text_width title in
                let gap =
                  max 1 (width - 3 - Tui.text_width label - used)
                in
                [ (String.make gap ' ', base); (label, muted) ]
              else []);
          ]
          @ (match origin with
             | Some origin ->
                 [
                   row
                     [
                       ( "   "
                         ^ Tui.truncate (max 1 (width - 5)) origin,
                         muted );
                     ];
                 ]
             | None -> [])
          @ title_row @ [ blank () ]
      in
      let body =
        if reject then []
        else if always_stage || footer.selected = Mini_service.Always_option then
          let always =
            Mini_service.permission_always_lines ~action:request.action
              ~save:(Option.value request.save ~default:[])
          in
          (* permission.rs lines_view: column gap=1 between
             every line, sentence and each pattern alike *)
          List.concat
            (List.mapi
               (fun i line ->
                 (if i > 0 then [ blank () ] else [])
                 @ [
                     row
                       [
                         ( "  " ^ Tui.truncate (max 1 (width - 6)) line,
                           if i = 0 then muted else base );
                       ];
                   ])
               always)
        else if request.action = "edit" then
          match permission_edit_diff request with
          | Some diff ->
              (* permission.tsx EditBody + patch-diff.tsx: view from
                 config diffs.view (auto: split when width > 120),
                 line-number gutters, added/removed/context
                 backgrounds, subsequent hunk headers on the
                 line-number background *)
              let split =
                match diff_view with
                | "split" -> true
                | "unified" -> false
                | _ -> width > 120
              in
              let dt = theme.Tui_theme.diff in
              let lines =
                String.split_on_char '\n' diff
                |> List.map (fun line ->
                       let len = String.length line in
                       if len > 0 && line.[len - 1] = '\r' then
                         String.sub line 0 (len - 1)
                       else line)
              in
              let starts prefix line =
                String.length line >= String.length prefix
                && String.sub line 0 (String.length prefix) = prefix
              in
              (* entries: (old_no, new_no, sign, text) with sign
                 ' ' context, '-' removed, '+' added, '@' hunk
                 header (text = header), '!' meta line.  Same
                 reading as Tui_message.parse_diff (patch-diff.tsx
                 over util/diff.ts splitPatchHunks): each hunk
                 side's count is independently optional
                 (@@ -5 +5,2 @@), only hunks after the first get
                 a header row, a bare empty line inside a hunk is
                 a blank context row, "\ No newline..." is not a
                 row, and ---/+++ file headers are only headers
                 outside a hunk (inside, they are content rows
                 whose text starts with -- / ++).  The remaining
                 counts tell inside from outside. *)
              let entries =
                let rec go old_no new_no old_left new_left seen_hunk acc
                    = function
                  | [] -> List.rev acc
                  | line :: rest -> (
                      match Tui_util.parse_hunk_header line with
                      | Some (o, old_count, n, new_count) ->
                          go o n old_count new_count true
                            (if seen_hunk then (o, n, '@', line) :: acc
                             else acc)
                            rest
                      | None ->
                          let in_hunk = old_left > 0 || new_left > 0 in
                          if
                            (not in_hunk)
                            && (starts "+++ " line || starts "--- " line
                               || starts "diff --git " line
                               || starts "index " line
                               || starts "new file" line
                               || starts "deleted file" line
                               || starts "old mode" line
                               || starts "new mode" line
                               || starts "similarity " line
                               || starts "rename " line
                               || starts "copy " line
                               || starts "Binary files" line
                               || starts "\\ " line)
                          then
                            go old_no new_no old_left new_left seen_hunk
                              acc rest
                          else if starts "+" line then
                            go old_no (new_no + 1) old_left
                              (new_left - 1) seen_hunk
                              (( 0,
                                 new_no,
                                 '+',
                                 String.sub line 1
                                   (String.length line - 1) )
                              :: acc)
                              rest
                          else if starts "-" line then
                            go (old_no + 1) new_no (old_left - 1) new_left
                              seen_hunk
                              (( old_no,
                                 0,
                                 '-',
                                 String.sub line 1
                                   (String.length line - 1) )
                              :: acc)
                              rest
                          else if line = "" && not in_hunk then
                            go old_no new_no old_left new_left seen_hunk
                              acc rest
                          else if starts "\\ " line then
                            go old_no new_no old_left new_left seen_hunk
                              acc rest
                          else
                            let text =
                              if starts " " line then
                                String.sub line 1 (String.length line - 1)
                              else line
                            in
                            go (old_no + 1) (new_no + 1) (old_left - 1)
                              (new_left - 1) seen_hunk
                              ((old_no, new_no, ' ', text) :: acc)
                              rest)
                in
                go 1 1 0 0 false [] lines
              in
              (* patch-diff.tsx gutter minDigits: widest line
                 number any hunk header reaches, headers only *)
              let digits = Tui_util.diff_gutter_digits diff in
              let num n =
                if n = 0 then String.make digits ' '
                else Printf.sprintf "%*d" digits n
              in
              let row3 segments =
                let visible =
                  List.fold_left
                    (fun acc (t, _, _) -> acc + Tui.text_width t)
                    1 segments
                in
                styled
                  ~fg:theme.Tui_theme.background_action_primary.focused
                  ~bg:raised "\u{2503}"
                ^ String.concat ""
                    (List.map
                       (fun (text, fg, bg) -> styled ~fg ~bg text)
                       segments)
                ^ styled ~bg:raised
                    (String.make (max 0 (width - visible)) ' ')
              in
              let pad_to w text =
                let text = Tui.truncate (max 0 w) text in
                text
                ^ String.make (max 0 (w - Tui.text_width text)) ' '
              in
              let cell_bg = function
                | '+' -> dt.background_added
                | '-' -> dt.background_removed
                | _ -> dt.background_context
              in
              let cell_fg = function
                | '+' -> dt.text_added
                | '-' -> dt.text_removed
                | _ -> dt.text_context
              in
              let gutter_bg = function
                | '+' -> dt.line_number_background_added
                | '-' -> dt.line_number_background_removed
                | _ -> raised
              in
              let inner = max 10 (width - 4) in
              (* config diffs.wrap, same word-break as diff_lines *)
              let segments body_w text =
                match diff_wrap with
                | Tui_message.Wrap_none -> [ text ]
                | Tui_message.Wrap_word ->
                    Tui_util.wrap_rows (max 1 body_w) text
                    |> List.map (fun (start, stop) ->
                           let seg =
                             String.sub text start (stop - start)
                           in
                           let len = ref (String.length seg) in
                           while !len > 0 && seg.[!len - 1] = ' ' do
                             decr len
                           done;
                           String.sub seg 0 !len)
              in
              let unified_rows (o, n, sign, text) =
                if sign = '@' then
                  [
                    row3
                      [
                        ("   ", muted, raised);
                        ( pad_to inner (" " ^ text),
                          dt.text_hunk_header,
                          raised );
                      ];
                  ]
                else
                  let gutter = " " ^ num o ^ " " ^ num n ^ " " in
                  let blank_gutter =
                    String.make (Tui.text_width gutter) ' '
                  in
                  let body_w = max 1 (inner - Tui.text_width gutter - 2) in
                  segments body_w text
                  |> List.mapi (fun i seg ->
                         let first = i = 0 in
                         row3
                           [
                             ("   ", muted, raised);
                             ( (if first then gutter else blank_gutter),
                               dt.line_number_text,
                               gutter_bg sign );
                             ( (if first then String.make 1 sign else " ")
                               ^ " ",
                               (if sign = '+' then dt.highlight_added
                                else if sign = '-' then
                                  dt.highlight_removed
                                else muted),
                               cell_bg sign );
                             (pad_to body_w seg, cell_fg sign, cell_bg sign);
                           ])
              in
              let split_rows entries =
                let half = max 10 ((inner - 3) / 2) in
                (* one cell -> visual rows (segment lists) *)
                let side_rows (no, sign, text) =
                  if sign = '!' then
                    [ [ (pad_to half "", muted, raised) ] ]
                  else
                    let gutter = " " ^ num no ^ " " in
                    let blank_gutter =
                      String.make (Tui.text_width gutter) ' '
                    in
                    let body_w =
                      max 1 (half - Tui.text_width gutter - 2)
                    in
                    segments body_w text
                    |> List.mapi (fun i seg ->
                           let first = i = 0 in
                           [
                             ( (if first then gutter else blank_gutter),
                               dt.line_number_text,
                               gutter_bg sign );
                             ( (if first then String.make 1 sign else " ")
                               ^ " ",
                               (if sign = '+' then dt.highlight_added
                                else if sign = '-' then
                                  dt.highlight_removed
                                else muted),
                               cell_bg sign );
                             (pad_to body_w seg, cell_fg sign, cell_bg sign);
                           ])
                in
                let join_sides left right =
                  let blank = [ (pad_to half "", muted, raised) ] in
                  let count =
                    max (List.length left) (List.length right)
                  in
                  List.init count (fun i ->
                      row3
                        (("   ", muted, raised)
                         :: Option.value (List.nth_opt left i)
                              ~default:blank
                         @ [ (" \u{2502} ", muted, raised) ]
                         @ Option.value (List.nth_opt right i)
                             ~default:blank))
                in
                let blank_side = (0, '!', "") in
                let rec go acc = function
                  | [] -> List.rev acc
                  | (_, _, '@', text) :: rest ->
                      go
                        (row3
                           [
                             ("   ", muted, raised);
                             ( pad_to inner (" " ^ text),
                               dt.text_hunk_header,
                               raised );
                           ]
                         :: acc)
                        rest
                  | (o, n, ' ', text) :: rest ->
                      go
                        (List.rev_append
                           (join_sides (side_rows (o, ' ', text))
                              (side_rows (n, ' ', text)))
                           acc)
                        rest
                  | entries ->
                      let rec take sign taken = function
                        | (o, n, s, text) :: rest when s = sign ->
                            take sign ((o, n, s, text) :: taken) rest
                        | rest -> (List.rev taken, rest)
                      in
                      let dels, rest = take '-' [] entries in
                      let adds, rest = take '+' [] rest in
                      if dels = [] && adds = [] then
                        match entries with
                        | _ :: rest -> go acc rest
                        | [] -> List.rev acc
                      else
                        let rows =
                          List.init
                            (max (List.length dels) (List.length adds))
                            (fun i ->
                              let left =
                                match List.nth_opt dels i with
                                | Some (o, _, _, text) -> (o, '-', text)
                                | None -> blank_side
                              in
                              let right =
                                match List.nth_opt adds i with
                                | Some (_, n, _, text) -> (n, '+', text)
                                | None -> blank_side
                              in
                              join_sides (side_rows left)
                                (side_rows right))
                          |> List.concat
                        in
                        go (List.rev_append rows acc) rest
                in
                go [] entries
              in
              let rows =
                if split then split_rows entries
                else List.concat_map unified_rows entries
              in
              (* EditBody scrollbox: every diff row is reachable
                 by wheel/scrollbar; the assembly windows it *)
              rows
          | None -> [ row [ ("   No diff provided", muted) ] ]
        else if request.action = "external_directory" then
          if lines = [] then []
          else
            row [ ("  Patterns", muted) ]
            :: blank ()
            :: List.map
                 (fun line ->
                   row [ ("  " ^ Tui.truncate (max 1 (width - 6)) line, base) ])
                 lines
        else
          let fg =
            if
              List.mem request.action [ "shell"; "subagent"; "task" ]
            then base
            else muted
          in
          List.concat_map
            (fun line ->
              Tui_message.wrap (max 1 (width - 6)) line
              |> List.map (fun part -> row [ ("  " ^ part, fg) ]))
            lines
      in
      let stacked = permission_stacked ~fullscreen_key ~width state in
      (* one footer-band row from (text, fg, bg) segments *)
      let band_row ?(border_fg = theme.Tui_theme.background_action_primary.focused)
          segments =
        let visible =
          List.fold_left (fun acc (t, _, _) -> acc + Tui.text_width t) 1 segments
        in
        styled ~fg:border_fg ~bg:actions_bg "\u{2503}"
        ^ String.concat ""
            (List.map (fun (text, fg, bg) -> styled ~fg ~bg text) segments)
        ^ styled ~bg:actions_bg (String.make (max 0 (width - visible)) ' ')
      in
      let hint_segments pairs =
        List.concat
          (List.mapi
             (fun i (key, label) ->
               (if i = 0 then [] else [ ("  ", muted, actions_bg) ])
               @ [ (key ^ " ", base, actions_bg); (label, muted, actions_bg) ])
             pairs)
      in
      let actions =
        if reject then
          let error_fg = theme.Tui_theme.text_feedback_error.base in
          let hints =
            hint_segments [ ("enter", "confirm"); ("esc", "cancel") ]
          in
          let hints_w = Tui.text_width "enter confirm  esc cancel" in
          (* the reason field is a textarea: a pasted newline
             stays in the message and renders as its own row *)
          let input_rows =
            String.split_on_char '\n' footer.message
            |> List.map (fun line ->
                   let line =
                     if String.ends_with ~suffix:"\r" line then
                       String.sub line 0 (String.length line - 1)
                     else line
                   in
                   "  " ^ line)
          in
          let input_rows = if input_rows = [] then [ "  " ] else input_rows in
          if stacked then
            [ blank ~bg:actions_bg ~border_fg:error_fg () ]
            @ List.map
                (fun left ->
                  band_row ~border_fg:error_fg [ (left, base, actions_bg) ])
                input_rows
            @ [
                band_row ~border_fg:error_fg
                  (("  ", base, actions_bg) :: hints);
                blank ~bg:actions_bg ~border_fg:error_fg ();
              ]
          else
            let rec rows = function
              | [] -> []
              | [ left ] ->
                  let gap =
                    max 1
                      (width - 1 - Tui.text_width left - hints_w - 3)
                  in
                  [
                    band_row ~border_fg:error_fg
                      ((left, base, actions_bg)
                       :: (String.make gap ' ', base, actions_bg)
                       :: hints);
                  ]
              | left :: rest ->
                  band_row ~border_fg:error_fg [ (left, base, actions_bg) ]
                  :: rows rest
            in
            [ blank ~bg:actions_bg ~border_fg:error_fg () ]
            @ rows input_rows
            @ [ blank ~bg:actions_bg ~border_fg:error_fg () ]
        else
          let options = permission_options_for ~show_view footer request in
          let buttons_w =
            List.fold_left
              (fun acc option ->
                acc
                + Tui.text_width (Mini_service.permission_label option)
                + 2)
              0 options
            + max 0 (List.length options - 1)
          in
          let hints =
            permission_hint_pairs ~fullscreen_key ~expanded
              ~choices:(List.length options) ~always_stage ()
          in
          let hints_w =
            List.fold_left
              (fun acc (key, label) ->
                acc + Tui.text_width key + 1 + Tui.text_width label)
              0 hints
            + 2 * max 0 (List.length hints - 1)
          in
          let button_segments =
            List.concat
              (List.mapi
                 (fun i option ->
                   let label = Mini_service.permission_label option in
                   let selected = option = footer.selected in
                   let bg =
                     if selected then
                       theme.Tui_theme.background_action_primary.focused
                     else theme.Tui_theme.background_action_primary.base
                   in
                   let fg =
                     if selected then
                       theme.Tui_theme.text_action_primary.focused
                     else theme.Tui_theme.text_action_primary.base
                   in
                   (if i = 0 then [] else [ (" ", base, actions_bg) ])
                   @ [ (" " ^ label ^ " ", fg, bg) ])
                 options)
          in
          if stacked then
            [
              blank ~bg:actions_bg ();
              band_row (("  ", base, actions_bg) :: button_segments);
              band_row (("  ", base, actions_bg) :: hint_segments hints);
              blank ~bg:actions_bg ();
            ]
          else
            let gap = max 1 (width - 1 - 2 - buttons_w - hints_w - 3) in
            [
              blank ~bg:actions_bg ();
              band_row
                ((("  ", base, actions_bg) :: button_segments)
                 @ [ (String.make gap ' ', base, actions_bg) ]
                 @ hint_segments hints);
              blank ~bg:actions_bg ();
            ]
      in
      let all = header @ body @ [ blank () ] @ actions in
      (* non-expanded region maxHeight 15; the expanded overlay
         leaves the first and last screen rows visible
         (permission.rs render: top 1, bottom 1), so its body
         windows to height - 2 with header/actions pinned *)
      let cap =
        if expanded then
          match height with Some height -> max 5 (height - 2) | None -> max_int
        else 15
      in
      if List.length all <= cap then begin
        Option.iter
          (fun metrics ->
            metrics :=
              (List.length header, List.length body, List.length body, 0))
          scroll_metrics;
        all
      end
      else
        let tail = [ blank () ] @ actions in
        let room = max 0 (cap - List.length header - List.length tail) in
        (* only the edit diff/patch body is a scrollbox upstream;
           other bodies clip at the top *)
        let scrollable =
          request.action = "edit" && footer.stage <> Mini_service.Always
          && footer.selected <> Mini_service.Always_option
        in
        let total = List.length body in
        let offset =
          if scrollable then max 0 (min scroll (max 0 (total - room)))
          else 0
        in
        Option.iter
          (fun metrics ->
            metrics := (List.length header, room, total, offset))
          scroll_metrics;
        let window =
          body
          |> List.filteri (fun i _ -> i >= offset && i < offset + room)
        in
        let window =
          if (not scrollable) || room <= 0 || total <= room then window
          else
            (* verticalScrollbarOptions: track background.base,
               thumb scrollbar.base over the body's right cell *)
            let thumb_h = max 1 (room * room / total) in
            let thumb_y =
              offset * (room - thumb_h) / max 1 (total - room)
            in
            List.mapi
              (fun i line ->
                let cell, fg =
                  if i >= thumb_y && i < thumb_y + thumb_h then
                    ("\u{2588}", theme.Tui_theme.scrollbar_base)
                  else (" ", theme.Tui_theme.background_base)
                in
                Tui_sidebar.drop_last_cell line
                ^ styled ~fg ~bg:theme.Tui_theme.background_base cell)
              window
        in
        header @ window @ tail

let permission_set_scroll state offset =
  match state.permission with
  | None -> state
  | Some pending ->
      {
        state with
        permission =
          Some { pending with scroll = max 0 offset };
      }

let permission_scroll_by state delta =
  match state.permission with
  | None -> state
  | Some pending -> permission_set_scroll state (pending.scroll + delta)

(* Option under a click: [x] relative to the box left edge,
   actions row geometry matches permission_lines. *)
let permission_option_at ~width state x =
  match state.permission with
  | None -> None
  | Some { request; footer; show_view; _ } ->
      if footer.stage = Mini_service.Reject_stage then None
      else
        let options = permission_options_for ~show_view footer request in
        let rec go pos = function
          | [] -> None
          | option :: rest ->
              let w =
                Tui.text_width (Mini_service.permission_label option) + 2
              in
              if x >= pos && x < pos + w then Some option
              else go (pos + w + 1) rest
        in
        ignore width;
        go 3 options

(* Reject-band hint under a click (permission.rs reject_view:
   enter confirm / esc cancel are clickable), [x] relative to the
   box left edge, geometry matching permission_lines. *)
let permission_reject_hint_at ?(fullscreen_key = Some "ctrl+f") ~width state x =
  match state.permission with
  | Some { footer; _ }
    when footer.stage = Mini_service.Reject_stage ->
      let start =
        if permission_stacked ~fullscreen_key ~width state then 3
        else width - 3 - Tui.text_width "enter confirm  esc cancel"
      in
      if x >= start && x < start + 13 then Some `Confirm
      else if x >= start + 15 && x < start + 25 then Some `Cancel
      else None
  | _ -> None

(* bracketed paste into the reject-stage message; the options
   stage has no text field, so paste goes nowhere there. The
   field is a textarea, so pasted newlines stay in the reason. *)
let permission_paste state text =
  match state.permission with
  | Some ({ footer; _ } as pending)
    when footer.stage = Mini_service.Reject_stage ->
      {
        state with
        permission =
          Some
            {
              pending with
              footer =
                {
                  footer with
                  message = footer.message ^ text;
                };
            };
      }
  | _ -> state

let permission_select state option =
  match state.permission with
  | None -> state
  | Some pending when pending.footer.selected = option -> state
  | Some pending ->
      {
        state with
        permission =
          Some
            {
              pending with
              footer = { pending.footer with selected = option };
            };
      }

(* permission.tsx keys: left/h right/l cycle, return selects
   (always replies immediately; reject opens the feedback stage
   only for child sessions), esc/ctrl+c reject (expanded first
   minimizes), ctrl+f fullscreen toggle. Reject stage: typing,
   return confirm, esc/ctrl+c cancel back. *)
let rec step_permission state event =
  match state.permission with
  | None -> (state, Continue)
  | Some ({ footer; expanded; _ } as pending) ->
      let with_footer footer =
        { state with permission = Some { pending with footer } }
      in
      let reply decision message =
        ( { state with permission = None },
          Permission_reply
            (* permission.tsx reply: the reject message goes
               out untrimmed (message || undefined); the trim
               in Mini_service.make_reply is mini-only
               (mini/permission.shared.ts permissionReply) *)
            {
              Mini_service.session_id = footer.session_id;
              request_id = footer.request_id;
              decision;
              message;
            } )
      in
      (* permission.rs select(): the *requesting* session's
         parent decides the reason prompt, not the viewed one --
         a subagent ask shown in its parent still asks why, and a
         root ask shown from a child tab rejects at once *)
      let child = pending.child in
      let select option =
        match (footer.stage, option) with
        | Mini_service.Always, Mini_service.Confirm ->
            reply Permission.Always None
        | Mini_service.Always, Mini_service.Cancel ->
            ( with_footer
                {
                  footer with
                  stage = Mini_service.Permission;
                  selected = Mini_service.Always_option;
                },
              Continue )
        | _, Mini_service.Once -> reply Permission.Once None
        | _, Mini_service.Always_option ->
            (* routes/session/permission.tsx onSelect: Always
               replies immediately in the main TUI; the
               Confirm/Cancel stage is mini-only
               (mini/permission.shared.ts). The always lines are
               previewed while the option is highlighted. *)
            reply Permission.Always None
        | _, Mini_service.View_option ->
            (* jump to the asker, leaving the request pending *)
            (state, Permission_view pending.request.session_id)
        | _, Mini_service.Reject_option ->
            if child then
              ( with_footer
                  {
                    footer with
                    stage = Mini_service.Reject_stage;
                    selected = Mini_service.Reject_option;
                  },
                Continue )
            else reply Permission.Reject None
        | _ -> (state, Continue)
      in
      let cancel_always () =
        ( with_footer
            {
              footer with
              stage = Mini_service.Permission;
              selected = Mini_service.Always_option;
            },
          Continue )
      in
      if footer.stage = Mini_service.Reject_stage then
        if Tui_notty.is_ctrl 'c' event || Tui_notty.is_ctrl 'd' event then
          (* RejectPrompt app.exit: ctrl+c with text clears it;
             ctrl+d, or ctrl+c on an empty message, cancels back *)
          if Tui_notty.is_ctrl 'c' event && footer.message <> "" then
            (with_footer { footer with message = "" }, Continue)
          else
            ( {
                state with
                permission =
                  Some
                    {
                      pending with
                      expanded = false;
                      footer =
                        {
                          footer with
                          stage = Mini_service.Permission;
                          selected = Mini_service.Once;
                          message = "";
                        };
                    };
              },
              Continue )
        else
          match event with
          | `Key (`Escape, _) ->
              (* cancel_reject re-asks: selection resets to the
                 first choice, expanded clears, reason kept in
                 the dropped field only *)
              ( {
                  state with
                  permission =
                    Some
                      {
                        pending with
                        expanded = false;
                        footer =
                          {
                            footer with
                            stage = Mini_service.Permission;
                            selected = Mini_service.Once;
                            message = "";
                          };
                      };
                },
                Continue )
          | `Key (`Backspace, _) ->
              ( with_footer
                  { footer with message = Tui.drop_last_char footer.message },
                Continue )
          | _ when Tui_notty.is_return event ->
              reply Permission.Reject
                (if footer.message = "" then None
                 else Some footer.message)
          | _ -> (
              match Tui_notty.text_of_event event with
              | Some text ->
                  (with_footer { footer with message = footer.message ^ text },
                   Continue)
              | None -> (state, Continue))
      else if Tui_notty.is_ctrl 'f' event then
        ( { state with permission = Some { pending with expanded = not expanded } },
          Continue )
      else if Tui_notty.is_ctrl 'c' event || Tui_notty.is_ctrl 'd' event then
        if expanded then
          ({ state with permission = Some { pending with expanded = false } },
           Continue)
        else if footer.stage = Mini_service.Always then cancel_always ()
        else select Mini_service.Reject_option
      else
        match event with
        | `Key (`Escape, _) ->
            if expanded then
              ( { state with
                  permission = Some { pending with expanded = false }
                },
                Continue )
            else if footer.stage = Mini_service.Always then cancel_always ()
            else select Mini_service.Reject_option
        | `Key (`Arrow `Left, _) ->
            ( with_footer
                (let options =
                   permission_options_for ~show_view:pending.show_view footer
                     pending.request
                 in
                 let rec idx i = function
                   | [] -> 0
                   | o :: _ when o = footer.selected -> i
                   | _ :: rest -> idx (i + 1) rest
                 in
                 let n = List.length options in
                 {
                   footer with
                   selected =
                     List.nth options ((idx 0 options - 1 + n) mod n);
                 }),
              Continue )
        | `Key (`Arrow `Right, _) ->
            ( with_footer
                (let options =
                   permission_options_for ~show_view:pending.show_view footer
                     pending.request
                 in
                 let rec idx i = function
                   | [] -> 0
                   | o :: _ when o = footer.selected -> i
                   | _ :: rest -> idx (i + 1) rest
                 in
                 let n = List.length options in
                 {
                   footer with
                   selected = List.nth options ((idx 0 options + 1) mod n);
                 }),
              Continue )
        | _ when Tui_notty.is_return event -> select footer.selected
        | _ -> (
            match Tui_notty.text_of_event event with
            | Some "h" ->
                step_permission state (`Key (`Arrow `Left, []))
            | Some "l" ->
                step_permission state (`Key (`Arrow `Right, []))
            | _ -> (state, Continue))

(* --- key / terminal-event step --- *)

(* prompt/index.tsx: esc while running arms the interrupt hint,
   a second esc interrupts; each press's own 5s timer clears the
   arm, so an earlier press's timer can disarm a later arm.

   Deviation (user report, Google Cloud Shell: esc pressed
   twice, still "esc again to interrupt"): a web terminal
   coalesces the two presses into one read, and same-read
   ESC ESC decodes as one Alt+Escape event (original parser
   behavior, test_esc2/test_par78), which session.interrupt
   ignored; web latency can also push the second press past
   the 5s arm. Alt+Escape has no default binding (keybind
   table binds only plain "escape"), so while Running it
   counts as one interrupt press everywhere; in a web
   container (Image_web_preview detection) that event is two
   coalesced presses and counts as two, and the arm window
   widens to 15s. The decoder still emits one Alt+Escape
   event, so non-Running esc behavior and alt+other keys are
   untouched; per-press timer stacking (par626) is kept at
   either window. *)
let interrupt_window_s () =
  if Image_web_preview.is_web_container () then 15. else 5.

(* Fire the pending clears whose deadline has passed: each one
   zeroes the arm, whichever press scheduled it. A deadline
   exactly at [now] has not fired yet, matching the existing
   boundary (a second esc at exactly +window still interrupts). The
   armed-at age check covers an arm recorded without a timer. *)
let apply_interrupt_timers state now =
  let pending =
    List.filter (fun at -> at >= now) state.interrupt_clear_at
  in
  let cleared =
    List.length pending <> List.length state.interrupt_clear_at
    ||
    match state.interrupt_armed_at with
    | Some armed -> now -. armed > interrupt_window_s ()
    | None -> false
  in
  if cleared then
    { state with interrupt_armed_at = None; interrupt_clear_at = pending }
  else { state with interrupt_clear_at = pending }

(* One session.interrupt press at [now]: due timers land first,
   then the press arms (or, already armed, fires and disarms);
   either way it schedules its own clear one window out,
   stacking with any still pending. Returns the state and
   whether it fired. *)
let interrupt_press state now =
  let state = apply_interrupt_timers state now in
  let interrupt_clear_at =
    state.interrupt_clear_at @ [ now +. interrupt_window_s () ]
  in
  match state.interrupt_armed_at with
  | Some _ ->
      ({ state with interrupt_armed_at = None; interrupt_clear_at }, true)
  | None ->
      ( { state with interrupt_armed_at = Some now; interrupt_clear_at },
        false )

let is_meta_escape = function
  | `Key (`Escape, [ `Meta ]) -> true
  | _ -> false

(* One interrupt key event: plain escape (or a rebound
   session.interrupt key) is one press; Alt+Escape is one
   press, or two coalesced presses in a web container (see
   the deviation note above). A firing first press swallows
   the second coalesced press instead of re-arming. *)
let interrupt_press_event state now event =
  let state, fired = interrupt_press state now in
  if fired || not (is_meta_escape event) then (state, fired)
  else
    (* ESC ESC in one read decodes as one Alt+Escape: that is
       two physical presses coalesced by the terminal, not an
       Alt chord the user meant (Alt+Escape is unbound). Count
       both everywhere, not only web containers -- a fast
       double-esc on a local terminal otherwise only armed
       and looked like esc doing nothing (user 2026-12-31).
       Deviation from the original parser, labeled. *)
    interrupt_press state now

let step_term_event ?(now = Unix.gettimeofday ()) state
    (event : Tui_notty.term_event) =
  match state.permission with
  | Some _ -> (
      match event with
      | `Key _ as event -> step_permission state event
      | `Resize (width, height) ->
          let app, _ = Tui_notty.step_app state.app event in
          ignore (width, height);
          ({ state with app }, Continue)
      | _ -> (state, Continue))
  | None -> (
      match event with
      | `Key (`Escape, ([] | [ `Meta ])) when state.phase = Running ->
          let state, fired = interrupt_press_event state now event in
          (state, if fired then Interrupt else Continue)
      | _ ->
          let app, action = Tui_notty.step_app state.app event in
          let state = { state with app } in
          (match action with
           | Tui_notty.Continue -> (state, Continue)
           | Tui_notty.Exit -> (state, Exit)
           | Tui_notty.Command command -> (state, Command command)
           | Tui_notty.Submit prompt ->
               if state.phase = Running then
                 (* A second submit while a turn runs does not start
                    a parallel turn; queueing is the session layer's
                    job (mini runtime.queue), not this core's. *)
                 (state, Continue)
               else (begin_turn ~now state prompt, Submit prompt)))

(* Spinner tick (40ms cadence: knight-rider interval; braille
   frames render frame/2 for their 80ms cadence) and armed-hint
   expiry. The run loop calls this on its select timeout.
   Like the original's shared animation clock (spinner-renderable
   ticks on frames it shares with other animations, Solid
   onAnimationTick accumulates deltaTime), the frame is derived
   from the wall clock, not counted per tick: model streaming,
   tool execution or a slow frame can delay a paint but never
   slow the YOYO down or freeze it -- the next paint lands on
   the frame the clock says. Footer knight-rider and transcript
   running-part spinners read this same frame. *)
let animation_frame now = int_of_float (now /. 0.04)

let tick ?(now = Unix.gettimeofday ()) state =
  let state =
    if state.phase = Running then
      let frame = animation_frame now in
      if frame = state.frame then state else { state with frame }
    else state
  in
  apply_interrupt_timers state now

(* --- rendering --- *)

(* Full transcript body lines (routes/session scrollbox content):
   every history message plus the live turn, unsliced. The app
   layer windows these by its independent transcript scroll
   offset; [render_lines] below keeps the sticky-bottom slice. *)
let verbosity_of_tui (tui : Tui.state) = Tui_message.verbosity_of_string tui.session_verbosity

let grouping_of_tui (tui : Tui.state) =
  if tui.session_grouping_auto then Tui_message.Grouping_auto
  else Tui_message.Grouping_none

let markdown_of_tui (tui : Tui.state) =
  if tui.session_markdown_source then Tui_message.Source else Tui_message.Rendered

(* routes/session/rows.ts reduce(): a staged revert hides from
   the boundary's place (IDs only when the boundary is not
   loaded); index.tsx then shows RevertMessage with the reverted
   user count and revert.files. *)
let visible_history (tui : Tui.state) =
  let history = Session.history tui.session in
  match tui.session.revert with
  | None -> (history, None)
  | Some revert ->
      let rec cut index = function
        | [] -> None
        | message :: rest ->
            if Message.id message = revert.messageID then Some index
            else cut (index + 1) rest
      in
      let visible, reverted =
        match cut 0 history with
        | Some index ->
            ( List.filteri (fun i _ -> i < index) history,
              List.filteri (fun i _ -> i >= index) history )
        | None ->
            (* rows.ts hides by ID when the boundary is not
               loaded, but index.tsx messagesFromRevert is []
               then, so the RevertMessage count is 0 even when
               loaded messages sort at/after the boundary. *)
            ( List.filter
                (fun message -> Message.id message < revert.messageID)
                history,
              [] )
      in
      let count =
        List.fold_left
          (fun acc message ->
            match message with Message.User _ -> acc + 1 | _ -> acc)
          0 reverted
      in
      let files =
        Option.value revert.files ~default:[]
        |> List.filter_map (function
             | Json.Object fields ->
                 let string key =
                   match List.assoc_opt key fields with
                   | Some (Json.String value) -> value
                   | _ -> ""
                 in
                 let int key =
                   match List.assoc_opt key fields with
                   | Some (Json.Number value) ->
                       int_of_float
                         (Option.value (float_of_string_opt value)
                            ~default:0.)
                   | _ -> 0
                 in
                 Some
                   ( string "file",
                     string "status",
                     int "additions",
                     int "deletions" )
             | _ -> None)
      in
      (visible, Some (count, files))

let revert_lines ?hovered_key ~color ~width (tui : Tui.state) revert =
  match revert with
  | None -> []
  | Some (count, files) ->
      (* RevertMessage hover: the app carries the panel under
         the pointer as the bare "revert" transcript hover key *)
      Tui_message.revert_message_lines ~color ~theme:tui.theme ~width
        ~hovered:(hovered_key = Some "revert") ~count ~files ()

(* config.animations ?? true, carried on Tui.state; the minimal
   UI tier also stills spinners (spinner.tsx fallback) *)
let animations_of (tui : Tui.state) =
  tui.animations && not (Gc_policy.minimal_ui ())

(* routes/session rows.ts pendingPermissions +
   useToolPermission: the viewed session's permission-blocked
   tool part partitions out of its collapsed group; it paints
   in the warning color unless autoaccept suppresses it (a
   required ask still warns). *)
let pending_permission_tools state =
  match state.permission with
  | Some { request; _ }
    when request.session_id = Session.id state.app.tui.session -> (
      match request.source with
      | Some source ->
          [ (source.id, (not state.app.tui.auto) || request.required) ]
      | None -> [])
  | _ -> []

let transcript_lines ?color ?diff_view ?diff_wrap ?hovered_key ?find ?subagent_costs
    ?model_names ?subagent_running ?directory ?terminal_width ?session_label ~width ~height
    state =
  let width = max 1 width and height = max 1 height in
  let tui = state.app.tui in
  let color = Option.value color ~default:tui.color_enabled in
  let history, revert = visible_history tui in
  if history = [] && revert = None && state.phase = Idle then
    (* home: logo + prompt, exactly the shell rendering *)
    Tui.render_lines ~color ~width ~height tui
    |> List.filteri (fun i _ -> i < max 0 (height - 6))
  else
    Tui_message.render_messages ~color ~theme:tui.theme ~agent_colors:tui.agent_colors
      ~session_agent:(Option.value tui.session.agent ~default:"build")
      ~new_designs:tui.new_designs ~animations:(animations_of tui)
      ?model_name:
        (if tui.model_label <> "" then Some tui.model_label else None)
      ~thinking:(if tui.thinking_show then Tui_message.Show else Hide)
      ~verbosity:(verbosity_of_tui tui) ~grouping:(grouping_of_tui tui)
      ~markdown:(markdown_of_tui tui)
      ~tps:tui.tps_show
      ~turn_tokens:(Tui_message.turn_tokens_of_string tui.debug_turn_tokens)
      ~expanded_groups:state.expanded_reasoning_groups
      ~compaction_fold:tui.compaction_fold ?hovered_key ?find ?subagent_costs
      ?model_names ?subagent_running
      ~pending_tools:(pending_permission_tools state)
      ?directory:(match directory with Some _ as v -> v | None -> Some tui.directory)
      ~frame:(state.frame / 2) ?diff_view ?diff_wrap ?terminal_width ?session_label ~width history
    |> fun history_lines ->
    List.rev_append
      (List.rev
         (history_lines @ revert_lines ?hovered_key ~color ~width tui revert))
      (match live_message_unsettled state history with
       | None -> []
       | Some message ->
           (* live parts only; the agent/model footer settles
              with the completed message *)
           let lines =
             Tui_message.message_lines ~color ~theme:tui.theme ~agent_colors:tui.agent_colors
      ~session_agent:(Option.value tui.session.agent ~default:"build")
      ~new_designs:tui.new_designs ~animations:(animations_of tui)
               ~thinking:
                 (if tui.thinking_show then Tui_message.Show else Hide)
               ~verbosity:(verbosity_of_tui tui)
               ~grouping:(grouping_of_tui tui)
               ~markdown:(markdown_of_tui tui)
               ~frame:(state.frame / 2) ?diff_view ?diff_wrap ?hovered_key ?find
               ?subagent_costs ?model_names ?subagent_running
               ~pending_tools:(pending_permission_tools state)
               ?directory:(match directory with Some _ as v -> v | None -> Some tui.directory) ?terminal_width ?session_label ~width message
           in
           (* no footer on a live (non-terminal) message and no
              trailing spinner row: the only running animation
              outside thinking/tool headers is the prompt footer
              knight-rider (prompt/index.tsx) *)
           lines)

(* Total transcript rows without concatenating every rendered
   line: metrics/scrollbar ask per frame, and building the full
   line list just to count it churned tens of MB on long
   sessions. Same total as [transcript_lines] length. *)
let transcript_total ?color ?diff_view ?diff_wrap ?hovered_key ?find ?subagent_costs
    ?model_names ?subagent_running ?directory ?terminal_width ?session_label ~width ~height
    state =
  let width = max 1 width and height = max 1 height in
  let tui = state.app.tui in
  let color = Option.value color ~default:tui.color_enabled in
  let history, revert = visible_history tui in
  if history = [] && revert = None && state.phase = Idle then
    List.length
      (Tui.render_lines ~color ~width ~height tui
      |> List.filteri (fun i _ -> i < max 0 (height - 6)))
  else
    let hist_total, _, _ =
      Tui_message.render_messages_window ~color ~theme:tui.theme ~agent_colors:tui.agent_colors
      ~session_agent:(Option.value tui.session.agent ~default:"build")
      ~new_designs:tui.new_designs ~animations:(animations_of tui)
        ?model_name:
          (if tui.model_label <> "" then Some tui.model_label else None)
        ~thinking:(if tui.thinking_show then Tui_message.Show else Hide)
      ~verbosity:(verbosity_of_tui tui) ~grouping:(grouping_of_tui tui)
      ~markdown:(markdown_of_tui tui)
        ~tps:tui.tps_show
        ~turn_tokens:(Tui_message.turn_tokens_of_string tui.debug_turn_tokens)
        ~expanded_groups:state.expanded_reasoning_groups
        ~compaction_fold:tui.compaction_fold ?hovered_key ?find ?subagent_costs
        ?model_names ?subagent_running
        ~pending_tools:(pending_permission_tools state)
        ?directory:(match directory with Some _ as v -> v | None -> Some tui.directory)
        (* same copy-icons variant as the body window, or the
           two calls evict each other's per-message cache
           entries and re-render the whole history per frame *)
        ~copy_icons:true
        ~frame:(state.frame / 2) ?diff_view ?diff_wrap ?terminal_width ?session_label ~width ~height:0 ~offset:(Some 0)
        history
    in
    let live_len =
      match live_message_unsettled state history with
      | None -> 0
      | Some message ->
          let lines =
            Tui_message.message_lines ~color ~theme:tui.theme ~agent_colors:tui.agent_colors
      ~session_agent:(Option.value tui.session.agent ~default:"build")
      ~new_designs:tui.new_designs ~animations:(animations_of tui)
              ~thinking:
                (if tui.thinking_show then Tui_message.Show else Hide)
              ~verbosity:(verbosity_of_tui tui)
              ~grouping:(grouping_of_tui tui)
              ~markdown:(markdown_of_tui tui)
              ~frame:(state.frame / 2) ?diff_view ?diff_wrap ?hovered_key ?find
               ?subagent_costs ?model_names ?subagent_running
               ~pending_tools:(pending_permission_tools state)
               ?directory:(match directory with Some _ as v -> v | None -> Some tui.directory) ?terminal_width ?session_label ~width message
          in
          List.length lines
    in
    hist_total
    + List.length (revert_lines ?hovered_key ~color ~width tui revert)
    + live_len

(* Windowed session body: [Tui.pad width ""] :: transcript,
   sliced to [height] by [offset] (None = sticky bottom) and
   padded when short. Only visible history lines are
   concatenated, so frame cost stays flat as history grows. *)
let transcript_body_window ?color ?copied_id ?diff_view ?diff_wrap ?(pending_lines = []) ?hovered_key ?find ?subagent_costs ?model_names ?subagent_running ?directory ?terminal_width ?session_label ~width ~height ~offset state =
  let width = max 1 width and height = max 0 height in
  let tui = state.app.tui in
  let color = Option.value color ~default:tui.color_enabled in
  let history, revert = visible_history tui in
  let live =
    match live_message_unsettled state history with
    | None -> []
    | Some message ->
        let lines =
          Tui_message.message_lines ~color ~theme:tui.theme ~agent_colors:tui.agent_colors
      ~session_agent:(Option.value tui.session.agent ~default:"build")
      ~new_designs:tui.new_designs ~animations:(animations_of tui)
            ~thinking:(if tui.thinking_show then Tui_message.Show else Hide)
      ~verbosity:(verbosity_of_tui tui) ~grouping:(grouping_of_tui tui)
      ~markdown:(markdown_of_tui tui)
            (* braille spinners step on the original's 80ms
               interval (component/spinner.tsx), the tick is
               40ms: frame/2, as transcript_lines/total -- the
               raw tick spun the painted body at twice the
               original speed and alternated the spinning
               chunks' cache params against the geometry call *)
            ~frame:(state.frame / 2) ?diff_view ?diff_wrap ?hovered_key ?find ?subagent_costs
            ?model_names ?subagent_running
            ~pending_tools:(pending_permission_tools state)
            ?directory:(match directory with Some _ as v -> v | None -> Some tui.directory) ?terminal_width ?session_label ~width message
        in
        lines
  in
  (* ask for a window covering the whole body height from the
     history, then merge the (small) live tail and re-slice:
     total = 1 pad + history_total + live_len *)
  let hist_total, hist_offset, hist_window =
    Tui_message.render_messages_window ~color ~theme:tui.theme ~agent_colors:tui.agent_colors
      ~session_agent:(Option.value tui.session.agent ~default:"build")
      ~new_designs:tui.new_designs ~animations:(animations_of tui)
      ?model_name:
        (if tui.model_label <> "" then Some tui.model_label else None)
      ~thinking:(if tui.thinking_show then Tui_message.Show else Hide)
      ~verbosity:(verbosity_of_tui tui) ~grouping:(grouping_of_tui tui)
      ~markdown:(markdown_of_tui tui)
      ~tps:tui.tps_show
      ~turn_tokens:(Tui_message.turn_tokens_of_string tui.debug_turn_tokens)
      ~expanded_groups:state.expanded_reasoning_groups
      ~compaction_fold:tui.compaction_fold ?hovered_key ?find ?subagent_costs
      ?model_names ?subagent_running
      ~pending_tools:(pending_permission_tools state)
      ~frame:(state.frame / 2)
      ~copy_icons:true ?copied_id ?diff_view ?diff_wrap
      (* must match transcript_total's directory: the render
         cache params carry dir (tool paths render relative to
         it), and a body window without it alternated params
         with the geometry call every frame, missing the whole
         history cache each time (0.1.191 frame regression) *)
      ?directory:(match directory with Some _ as v -> v | None -> Some tui.directory)
      ?terminal_width ?session_label ~width ~height:(height + List.length live)
      ~offset:
        (match offset with
         | None -> None
         | Some offset -> Some (max 0 (offset - 1)))
      history
  in
  let live =
    revert_lines ?hovered_key ~color ~width tui revert @ live @ pending_lines
  in
  let total = 1 + hist_total + List.length live in
  let max_offset = max 0 (total - height) in
  let offset =
    match offset with
    | None -> max_offset
    | Some offset -> max 0 (min offset max_offset)
  in
  (* hist_window starts at max 0 (offset-1) clamped to its own
     bottom; rebuild the exact slice from pad+window+live when
     the window reaches the tail, else it is already exact *)
  let assembled =
    if offset = 0 then Tui.pad width "" :: (hist_window @ live)
    else hist_window @ live
  in
  let drop =
    if offset = 0 then 0
    else
      (* hist_window starts at hist_offset in history rows
         (render_messages_window's clamped offset). The old
         formula recomputed that start with the shadowed
         [live] length (live tail + revert + pending/slack),
         while the window was requested with height + live
         tail only: drop came out short by the pending row
         count P, visible rows shrank to height-P and the
         rest padded blank -- P >= height (big steer paste,
         revert panel, navigation slack) painted a black
         waterfall with only composer/sidebar alive (user
         screenshot 2026-12-30). *)
      max 0 (offset - 1 - hist_offset)
  in
  let visible =
    assembled
    |> List.filteri (fun i _ -> i >= drop && i < drop + height)
  in
  visible
  @ List.init (max 0 (height - List.length visible)) (fun _ ->
        Tui.pad width "")

let render_lines ?color ~width ~height state =
  let width, height = Tui_util.clamp_terminal_size width height in
  let tui = state.app.tui in
  let color = Option.value color ~default:tui.color_enabled in
  match state.app.dialog with
  | Some dialog -> Tui_dialog.render_lines ~width ~height dialog
  | None ->
      let body = transcript_lines ~color ~width ~height state in
      let bottom =
        match state.permission with
        | Some _ -> permission_lines ~color ~width state
        | None ->
            Tui.prompt_lines ~color ~width tui
            @ [
                (if state.phase = Running then
                   (* prompt footer: spinner + interrupt left, the
                      indicator / commands cluster right *)
                   let armed = state.interrupt_armed_at <> None in
                   Tui.footer_line ~color
                     ~show_details:(not armed || width >= 80)
                     ~left:
                       ( Tui_message.interrupt_status_visible
                           ~animations:(animations_of tui) ~armed (),
                         " "
                         ^ Tui_message.knight_rider_line ~color
                             ~theme:tui.theme
                             ~animations:(animations_of tui)
                             ~frame:state.frame
                             ~fg:(Tui.agent_color tui) ()
                         ^ " "
                         ^ Tui_message.interrupt_hint ~color
                             ~theme:tui.theme ~armed () )
                     ~width tui
                 else Tui.footer_line ~color ~width tui);
              ]
      in
      let body_height = max 0 (height - List.length bottom) in
      let body =
        let len = List.length body in
        if len > body_height then
          List.filteri (fun i _ -> i >= len - body_height) body
        else body @ List.init (body_height - len) (fun _ -> Tui.pad width "")
      in
      body @ bottom

let image_of_state state =
  Tui_notty.image_of_lines
    ~default_bg:
      (Tui_notty.notty_color state.app.tui.Tui.theme.background_base)
    ~width:state.app.width ~height:state.app.height
    (render_lines ~width:state.app.width ~height:state.app.height state)

let cursor_of_state state =
  if state.permission <> None then None
  else Tui_notty.cursor_of_app state.app

(* --- synchronous drive (mock transport in tests) --- *)

exception Interrupted

(* Run one turn to completion. [on_render] fires after begin, after
   every stream event and after settle, so a caller can redraw the
   live message exactly as events arrive. [ask] answers permission
   requests raised during the turn: the footer is put up (and
   rendered) before [ask] is consulted, and cleared with its reply.
   [poll_interrupt], when given, is consulted after every event;
   returning true aborts the transport and settles interrupted. *)
(* [on_settle] runs right after the settled assistant message
   lands in the session (finish, failure and interrupt alike):
   the host persists there, like the original runner persisting
   each step message as it settles. Without it the final step
   lived only in memory until exit, so a refresh/restart after
   a completed answer lost the latter half of the conversation
   (intermediate steps were already persisted). *)
let drive ?(on_render = fun _ -> ()) ?(ask = fun _ -> (Permission.Reject, None))
    ?(poll_interrupt = fun _ -> false) ?(on_settle = fun _ -> ()) ~transport
    state prompt =
  let state = ref (begin_turn state prompt) in
  on_render !state;
  let request = request_of_prompt !state prompt in
  let interrupted = ref false in
  (* Tool calls run concurrently and emit progress from their own
     threads; the fold state serializes here. *)
  let state_mutex = Mutex.create () in
  let with_state f =
    Mutex.lock state_mutex;
    Fun.protect ~finally:(fun () -> Mutex.unlock state_mutex) f
  in
  let on_event event =
    with_state (fun () ->
        state := on_turn_event !state event;
        on_render !state;
        if poll_interrupt !state then begin
          interrupted := true;
          raise Interrupted
        end)
  in
  (* Permission asks during the turn go through the footer state;
     transports/tool loops that need one call this via [ask]. *)
  let ask_with_footer permission_request =
    with_state (fun () ->
        state := request_permission !state permission_request;
        on_render !state);
    let reply = ask permission_request in
    with_state (fun () ->
        state := { !state with permission = None };
        on_render !state);
    reply
  in
  let result =
    try transport request on_event ask_with_footer
    with
    | Interrupted -> Error "interrupted"
    | Provider_transport.Interrupted_stream ->
        interrupted := true;
        Error "interrupted"
  in
  if !interrupted then begin
    state := interrupt_turn !state;
    on_render !state;
    on_settle
      (Option.value !state.turn_session ~default:!state.app.tui.session);
    (!state, Error "interrupted")
  end
  else
    match result with
    | Error message ->
        let session =
          Option.value !state.turn_session ~default:!state.app.tui.session
        in
        let state, _ = fail_turn !state message in
        on_render state;
        on_settle session;
        (state, Error message)
    | Ok () ->
        let session =
          Option.value !state.turn_session ~default:!state.app.tui.session
        in
        let state, error = finish_turn !state in
        (* paint the final frame before the settle persist: a
           slow save must not freeze the completed answer *)
        on_render state;
        on_settle session;
        (match error with
         | Some message -> (state, Error message)
         | None -> (state, Ok ()))

(* Adapt a Provider_transport stream to [transport]: the caller
   builds the provider request (url/body/auth) from our [request],
   so credentials never pass through this module. *)
let transport_of_provider ~build ~stream prompt_request on_event _ask =
  match stream (build prompt_request) ~on_event with
  | Ok _ -> Ok ()
  | Error (e : Provider_transport.error) ->
      set_structured_error
        (Some
           (Message.normalize_error
              {
                Message.type_ = e.problem;
             message = e.message;
             status = e.status;
             retryAfterMs =
               (match e.problem with
                | "quota" | "rate-limit" | "internal" -> e.retry_after_ms
                | _ -> None);
                response_body = None;
              }));
      Error e.message

(* --- terminal run loop --- *)

(* Idle: block on terminal events. Submit starts a turn driven
   synchronously; between stream events the keyboard is polled
   non-blockingly so esc can arm/confirm the interrupt, and the
   spinner frame advances per event. A turn with no events for a
   long stretch therefore does not animate or take esc until the
   next event arrives; the service-backed loop (SSE + select over
   both fds) replaces this at the cli wiring segment. *)
let run ?agent ?model ?provider ?variant ?directory ?theme ?color_enabled
    ?(on_command = fun _ -> true) ~transport session =
  let directory =
    match directory with Some d -> d | None -> Sys.getcwd ()
  in
  if not (Unix.isatty Unix.stdin) then begin
    let tui =
      Tui.create ?agent ?model ?provider ?variant ~directory ?theme
        ?color_enabled session
    in
    let state = ref (create tui) in
    let session = ref session in
    let rec lines () =
      match input_line stdin with
      | exception End_of_file -> 0
      | line ->
          let text = String.trim line in
          if text = "/clear" || text = "/new" then begin
            (* session.clear/session.new: fresh session, same
               project/location; never send the command itself or
               the old history to the model *)
            let fresh =
              Session.create_new
                ~projectID:!session.Session.projectID
                ~location:!session.Session.location ()
            in
            session := fresh;
            let app = !state.app in
            state :=
              create
                { app.tui with Tui.session = fresh; input = "" }
          end
          else if text <> "" then begin
            Session.add_user !session text;
            let next, _ = drive ~transport !state text in
            state := next
          end;
          lines ()
    in
    lines ()
  end
  else begin
    let tui =
      Tui.create ?agent ?model ?provider ?variant ~directory ?theme
        ?color_enabled session
    in
    let term = Tui_notty.create_term () in
    let width, height = Notty_unix.Term.size term in
    let state = ref (create ~width ~height tui) in
    let frame_diff = Tui_notty.create_frame_diff () in
    let draw () =
      let width, height = Notty_unix.Term.size term in
      if
        not
          (Tui_notty.write_frame
             (Tui_notty.diff_frame_output frame_diff ~width ~height
                (image_of_state !state) ~cursor:(cursor_of_state !state)))
      then Tui_notty.invalidate_frame frame_diff
    in
    let cleanup () = Tui_notty.release_term term in
    (try
       let rec loop () =
         draw ();
         let event = Notty_unix.Term.event term in
         let next, action = step_term_event !state (event :> Tui_notty.term_event) in
         state := next;
         match action with
         | Exit -> ()
         | Continue | Interrupt | Permission_reply _ | Permission_view _ ->
             loop ()
         | Command command -> if on_command command then loop ()
         | Submit prompt ->
             let poll_interrupt _ =
               if Notty_unix.Term.pending term then begin
                 let event = Notty_unix.Term.event term in
                 let next, action = step_term_event !state (event :> Tui_notty.term_event) in
                 state := next;
                 action = Interrupt
               end
               else false
             in
             let next, _ =
               drive
                 ~on_render:(fun s ->
                   state := s;
                   draw ())
                 ~poll_interrupt ~transport !state prompt
             in
             state := next;
             loop ()
       in
       loop ()
     with e ->
       cleanup ();
       raise e);
    cleanup ();
    0
  end

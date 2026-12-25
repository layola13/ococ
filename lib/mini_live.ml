(* Mini live turn wiring: submit -> queue decision -> streaming
   Turn.event fold -> scrollback entries, with the permission/form
   blocker footer and the durable pending queue in the statusline.
   Interface semantics are 1:1 opencode: layout, placeholder,
   statusline and keybindings stay in lib/mini.ml; queue, blocker
   and menu state machines are Mini_service's (runtime.queue.ts,
   permission.shared.ts, form.shared.ts, session-data.ts
   pickBlockerView). This module is the transport-independent core:
   the caller injects a [transport] emitting provider-neutral
   [Turn.event]s (mock in tests; [transport_of_runner] adapts
   Runner_routing.stream, which resolves catalog/auth, routes the
   package protocol and streams through Provider_transport) and an
   [ask] for permission requests raised while a turn runs. The footer is put up before [ask] is
   consulted, exactly as the original replaces the prompt footer
   with the blocker view. *)

type request = {
  session_id : string;
  (* The live session the prompt was admitted to. Transports must
     run against this object, never a startup-captured session:
     after /new the captured object is the old conversation. *)
  session : Session.t;
  prompt : string;
  files : Tui_input.file_chip list;
  shell : bool;
  agent : string;
  model : Message.model_ref;
  delivery : Mini_service.delivery;
}

type ask = Permission.request -> Permission.reply * string option

type transport =
  request -> (Turn.event -> unit) -> ask -> (unit, string) result

(* As Tui_live: the structured SessionError beside the bare
   transport message, for the settled assistant message. *)
let structured_error : Message.error option ref = ref None

let set_structured_error error = structured_error := error

let take_structured_error message =
  let error = !structured_error in
  structured_error := None;
  match error with
  | Some error when error.Message.message = message -> Some error
  | _ -> None

(* One settled permission decision, kept for the transcript so
   plugin frontends can render approval history cells after the
   blocker footer is gone. *)
type permission_decision = {
  request_id : string;
  action : string;
  resources : string list;
  (* once | always | reject | cancel (interrupt-cancelled
     waiter; the reply itself is still Reject) *)
  decision : string;
  actor : string; (* user | guardian *)
  message : string option;
}

(* footer.prompt.tsx catalog + footer.command.tsx panel data,
   installed by the host (commands None = not loaded yet, a typed
   slash submit waits with "loading commands"; providers None =
   models still loading). *)
type catalog = {
  commands : Mini_service.slash_command list option;
  agents : Agent.info list;
  references : Mini_service.reference list;
  providers : Mini_service.catalog_provider list option;
  variants : string list;
  find_files : string -> string list;
}

let empty_catalog =
  {
    commands = Some [];
    agents = [];
    references = [];
    providers = None;
    variants = [];
    find_files = (fun _ -> []);
  }

(* the hook receives the current mini state (model/provider for
   variants); it runs under the engine lock, so it must not call
   back into the engine *)
let catalog_hook : (Mini.state -> catalog) ref =
  ref (fun _ -> empty_catalog)

let set_catalog_hook hook = catalog_hook := hook

(* variants.rs context_limit: the current model's context window
   from the catalog, for the statusline usage percent. Installed
   by the host beside the catalog hook. *)
let context_limit_hook : (Mini.state -> int option) ref =
  ref (fun _ -> None)

let set_context_limit_hook hook = context_limit_hook := hook

(* plugin frontends own their composer/menu surface; the core
   completion/palette stays out of their way *)
let completion_enabled = ref true

let set_completion_enabled enabled = completion_enabled := enabled

(* prompt autocomplete menu (footer.prompt.tsx mode/at/query +
   footer.menu.tsx selection) *)
type completion = {
  completion_mode : [ `Slash | `Mention ];
  at : int; (* byte offset of the / or @ trigger *)
  query : string;
  options : Mini_service.completion_option list;
  menu : Mini_service.menu_state;
}

type panel_kind =
  | Panel_command
  | Panel_agent
  | Panel_model
  | Panel_variant
  | Panel_settings
  | Panel_queued
  | Panel_subagent

(* footer.command.tsx searchable panel *)
type panel = {
  panel_kind : panel_kind;
  panel_query : string;
  panel_menu : Mini_service.menu_state;
  (* footer.menu.tsx groupOffset state for the grouped window *)
  panel_group : Mini_service.group_state;
  panel_entries : Mini_service.panel_entry list; (* query-filtered *)
  panel_total : int;
}

type state = {
  mini : Mini.state;
  completion : completion option;
  panel : panel option;
  (* @mention parts selected from the completion menu, carried
     into the next submit (footer.prompt.tsx draft parts) *)
  mentions : Tui_input.mention list;
  permission_decisions : permission_decision list;
  queue : Mini_service.queue_state;
  (* Durable admitted prompts (runtime.queue Admit): shown in the
     footer as "N pending" until promoted after the active turn. *)
  pending : Mini_service.queued_prompt list;
  turn : Turn.state option;
  permission : (Permission.request * Mini_service.permission_state) option;
  form : (Mini_service.form * Mini_service.form_state) option;
  (* Form_present view installed by the async engine's presenter
     (question/form footer); permission still wins over it. *)
  form_view : Form_present.view option;
  (* footer.form.tsx scrollbox offset over the form content
     (pgup/pgdn page it, selection changes reveal the row) *)
  form_scroll : int;
  leader : bool; (* ctrl+x pressed: leader+return queues,
                      leader+q opens the pending menu *)
  (* Subagent tabs of the current session (footer.view.tsx
     subagent state), refreshed from the host hook on tick/key;
     each tab carries its detail transcript entries for the
     inspector. [inspector] is the open child session plus how
     many detail lines are scrolled up from the sticky bottom;
     [subagent_active] is the select menu's active/inactive
     toggle (tab), reset to active on every open. *)
  subagent_tabs : (Mini_service.subagent_tab * Mini.entry list) list;
  inspector : (string * int) option;
  subagent_active : bool;
  (* statusline context/cost usage (replay.rs Usage tracker) *)
  usage : Mini.usage_tracker;
  frame : int;
  started_at : float option;
  last_error : string option;
  next_id : int;
}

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
  | Queued of Mini_service.delivery
  | Enqueued
  | Agent_select of string
  | Model_select of string * string (* provider, model *)
  | Variant_select of string option
  | Setting_changed of string (* settings key; host persists *)
  | Subagent_interrupt of string (* child session id *)
  | Permission_reply of Mini_service.permission_reply
  | Form_reply of Mini_service.form_reply
  | Form_outcome of Form_present.outcome
  | Form_cancelled

(* A resumed session seeds the usage tracker from its last
   assistant measurement and stored cost (the hydration
   session.usage.updated); the percent waits for the next step,
   whose limit lookup needs the catalog hook. *)
let seed_usage session =
  let tracker =
    Mini.usage_updated Mini.empty_usage_tracker
      ~cost:(Some session.Session.cost)
  in
  match
    Context_usage.last_assistant_with_usage (Session.history session)
  with
  | Some (tokens, _model) ->
      Mini.usage_step tracker ~tokens ~cost:None ~limit:None
  | None -> tracker

let create ?options session =
  {
    mini = Mini.create ?options session;
    usage = seed_usage session;
    completion = None;
    panel = None;
    mentions = [];
    queue = Mini_service.empty_queue;
    permission_decisions = [];
    pending = [];
    turn = None;
    permission = None;
    form = None;
    form_view = None;
    form_scroll = 0;
    leader = false;
    subagent_tabs = [];
    inspector = None;
    subagent_active = true;
    frame = 0;
    started_at = None;
    last_error = None;
    next_id = 1;
  }

let of_mini mini =
  {
    mini;
    usage = seed_usage mini.Mini.session;
    completion = None;
    panel = None;
    mentions = [];
    queue = Mini_service.empty_queue;
    permission_decisions = [];
    pending = [];
    turn = None;
    permission = None;
    form = None;
    form_view = None;
    form_scroll = 0;
    leader = false;
    subagent_tabs = [];
    inspector = None;
    subagent_active = true;
    frame = 0;
    started_at = None;
    last_error = None;
    next_id = 1;
  }

(* Host inbox admission for mid-turn prompts (footer.prompt.tsx
   submitPrompt delivery -> session prompt/command admission):
   Enter admits delivery=steer and leader+return delivery=queue
   into the session inbox at once, so a steer promotes before
   the agent's next model call (runner advanceToStep) and a
   queue stays parked until the turn ends. Without this the
   pending list was local-only and every mid-turn prompt --
   steer included -- waited for the whole turn to settle.
   Update covers queued->steer (blank Enter / queued menu),
   steer->queue and cancel. *)
let pending_admit_hook :
    (string -> Mini_service.queued_prompt -> unit) ref =
  ref (fun _ _ -> ())

let pending_update_hook :
    (string -> string -> [ `Steer | `Queue | `Cancel ] -> unit) ref =
  ref (fun _ _ _ -> ())

let set_pending_hooks ~admit ~update =
  pending_admit_hook := admit;
  pending_update_hook := update

(* Subagent tabs (stream-v2.subagent.ts tracker): the host lists
   the current session's child sessions with their detail
   entries and interrupts a running child (session.interrupt).
   The footer refreshes its snapshot on tick and on key steps,
   so a child that appears, settles or vanishes is reflected
   without the paint path touching the session store; an open
   inspector/menu whose tab vanished closes, exactly like the
   footer.view.tsx route effects. *)
let subagent_tabs_hook :
    (string -> (Mini_service.subagent_tab * Mini.entry list) list) ref =
  ref (fun _ -> [])

let subagent_interrupt_hook : (string -> unit) ref = ref (fun _ -> ())

let set_subagent_hooks ~tabs ~interrupt =
  subagent_tabs_hook := tabs;
  subagent_interrupt_hook := interrupt

let refresh_subagents state =
  let tabs =
    !subagent_tabs_hook (Session.id state.mini.Mini.session)
  in
  let inspector =
    match state.inspector with
    | Some (session_id, scroll)
      when List.exists
             (fun (tab, _) ->
               tab.Mini_service.tab_session_id = session_id)
             tabs ->
        Some (session_id, scroll)
    | _ -> None
  in
  let panel =
    match state.panel with
    | Some panel when panel.panel_kind = Panel_subagent && tabs = [] ->
        None
    | panel -> panel
  in
  { state with subagent_tabs = tabs; inspector; panel }

let subagent_tab_list state = List.map fst state.subagent_tabs

(* Catalog slash commands (footer.prompt.tsx parseSlashCommand ->
   stream-v2.transport.ts admitPrompt session.command): a typed
   name in the location command list (init/review/automation,
   config/markdown commands, MCP prompts, plugin transform)
   executes server-side and the prompt text it admits drives the
   turn / steer / queue exactly like a typed prompt. The host
   installs the hook; [None] = not a catalog command (the typed
   text is an ordinary prompt, like the original), [Ok (Some
   text)] = admitted prompt text, [Ok None] = admitted elsewhere
   (subagent command), [Error message] = command failed. The
   mini builtins (editor/settings/new/compact/exit) stay local
   and never reach the hook; a config command named goal does,
   replacing the goal plugin as in the main TUI. *)
let server_command_hook :
    (session:Session.t ->
     name:string ->
     args:string ->
     (string option, string) result option)
    ref =
  ref (fun ~session:_ ~name:_ ~args:_ -> None)

let set_server_command_hook hook = server_command_hook := hook

(* prompt/parse.ts parseSlashHead: no trim, the name runs to the
   first space/tab/newline and arguments are verbatim after that
   one separator character. *)
let parse_slash_head text =
  if String.length text < 2 || text.[0] <> '/' then None
  else
    let body = String.sub text 1 (String.length text - 1) in
    let rec find i =
      if i >= String.length body then None
      else if body.[i] = ' ' || body.[i] = '\t' || body.[i] = '\n'
      then Some i
      else find (i + 1)
    in
    match find 0 with
    | Some 0 -> None
    | Some i ->
        Some
          ( String.sub body 0 i,
            String.sub body (i + 1) (String.length body - i - 1) )
    | None -> Some (body, "")

let is_running state = state.mini.Mini.phase = Mini.Running
let pending_count state = List.length state.pending

(* footer three-way: prompt | permission | form, permission
   first (session-data.ts pickBlockerView). *)
type blocker = Prompt_blocker | Permission_blocker | Form_blocker

let footer_view state =
  if state.permission <> None then Permission_blocker
  else if state.form <> None || state.form_view <> None then Form_blocker
  else Prompt_blocker

let awaiting_blocker state = footer_view state <> Prompt_blocker

let model_ref state =
  {
    Message.id = state.mini.Mini.model;
    providerID = state.mini.Mini.provider;
    variant = state.mini.Mini.variant;
  }

let request_of_prompt state (prompt : Mini_service.prompt) =
  {
    session_id = Session.id state.mini.Mini.session;
    session = state.mini.Mini.session;
    prompt = prompt.text;
    files = prompt.files;
    shell = prompt.shell;
    agent = state.mini.Mini.agent;
    model = model_ref state;
    delivery = Option.value prompt.delivery ~default:Mini_service.Steer;
  }

(* --- live scrollback entries from the in-progress turn --- *)

let tool_entry_text name state =
  match state with
  | Message.Streaming _ -> name
  | Message.Running _ -> name
  | Message.Completed { content; _ } ->
      let text =
        content
        |> List.filter_map (function
             | Message.ToolText { text } -> Some text
             | Message.ToolFile { name; uri; _ } ->
                 Some (Option.value name ~default:uri))
        |> String.concat "\n"
      in
      if String.trim text = "" then name else name ^ "\n" ^ text
  | Message.Error { error; _ } -> name ^ ": " ^ error.Message.message

let entries_of_content options content =
  let has_tools =
    List.exists (function Message.Tool _ -> true | _ -> false) content
  in
  content
  |> List.filter_map (function
       | Message.Text { text; _ } ->
           if text = "" || (has_tools && not options.Mini.tools_show) then None
           else Some { Mini.kind = Mini.Assistant; text; detail = "" }
       | Message.Reasoning { text; _ } ->
           if String.trim text = "" || not options.Mini.thinking_show then None
           else
             Some
               {
                 Mini.kind = Mini.Reasoning;
                 text =
                   (if
                      String.length text >= 9
                      && String.sub text 0 9 = "Thinking:"
                    then text
                    else "Thinking: " ^ text);
                 detail = "";
               }
       | Message.Tool { name; state; _ } ->
           if options.Mini.tools_show then
             Some { Mini.kind = Mini.Tool; text = tool_entry_text name state; detail = Mini.tool_detail state }
           else None
       | Message.Compaction_part _ -> None)

let live_entries state =
  match state.turn with
  | None -> []
  | Some turn -> entries_of_content state.mini.Mini.options (Turn.content turn)

let live_message state =
  match state.turn with
  | None -> None
  | Some turn ->
      Some
        (Message.assistant ~agent:state.mini.Mini.agent
           ~model:(model_ref state)
           ~time_completed:(Message.now_ms ()) (Turn.content turn))

(* --- turn lifecycle --- *)

(* Start [prompt] as the active turn: the user entry lands in
   scrollback and in the session exactly once (Mini.submit), the
   footer status becomes the drain status, phase flips to Running. *)
let begin_prompt ?(now = Unix.gettimeofday ()) state
    (prompt : Mini_service.prompt) =
  let mini =
    {
      state.mini with
      Mini.input = prompt.text;
      attachments = prompt.files;
      draft_mentions = prompt.Mini_service.mentions;
      cursor = List.length (Mini.codepoints prompt.text);
      mode = (if prompt.shell then Mini.Shell else Mini.Normal);
    }
  in
  let mini, _ =
    Mini.submit ?message_id:prompt.Mini_service.message_id
      ?admitted_at:prompt.Mini_service.admitted_at
      ~mentions:prompt.Mini_service.mentions mini
  in
  let mini =
    {
      mini with
      Mini.phase = Mini.Running;
      status = Mini_service.drain_status prompt;
      notice = "";
      interrupt_armed = false;
    }
  in
  {
    state with
    mini;
    queue = { state.queue with active = Some prompt };
    turn = Some (Turn.empty ());
    frame = 0;
    started_at = Some now;
    last_error = None;
  }

let on_turn_event state event =
  (match state.turn with
   | None -> ()
   | Some turn -> ignore (Turn.reduce turn event));
  state

(* runtime.queue.ts: Locale.duration(Math.max(0, Date.now() - start))
   -- util/duration.ts tiers (850ms / 12.4s / 3m 5s / 2h 10m / 1d 4h,
   toFixed(1) tie up), shared with Tui_message.duration_ms. *)
let format_duration seconds =
  Tui_message.duration_ms (int_of_float (seconds *. 1000.))

(* turn_summary (default show): "agent \xc2\xb7 model \xc2\xb7 duration"
   appended after a model turn settles; shell turns never get one. *)
let format_tokens (t : Message.tokens) =
  Printf.sprintf "in %d · out %d · reasoning %d · cache %d/%d"
    (int_of_float t.input) (int_of_float t.output)
    (int_of_float t.reasoning) (int_of_float t.cache_read)
    (int_of_float t.cache_write)

let turn_summary_entry ?tokens state ~now =
  let shell =
    match state.queue.active with
    | Some prompt -> prompt.Mini_service.shell
    | None -> false
  in
  if shell || not state.mini.Mini.options.Mini.turn_summary_show then []
  else
    let separator =
      if state.mini.Mini.options.Mini.mono then " - " else " \xc2\xb7 "
    in
    let duration =
      match state.started_at with
      | Some started -> format_duration (max 0. (now -. started))
      | None -> format_duration 0.
    in
    let parts =
      [ Mini.display_label state.mini.Mini.agent ]
      @ (if state.mini.Mini.model = "" then []
         else [ Mini.display_label state.mini.Mini.model ])
      @ [ duration ]
      @ (match tokens with
         | Some t when state.mini.Mini.options.Mini.show_tokens ->
             [ format_tokens t ]
         | _ -> [])
    in
    [ { Mini.kind = Mini.Summary; text = String.concat separator parts; detail = "" } ]

let settle ?(now = Unix.gettimeofday ()) state ?error ?tokens ?cost () =
  (* session.step.ended: the settled measurement replaces the
     statusline usage, percent against the current model's
     context limit (shell.rs apply_usage_percent) *)
  let state =
    match tokens with
    | None -> state
    | Some tokens ->
        {
          state with
          usage =
            Mini.usage_step state.usage ~tokens ~cost
              ~limit:(!context_limit_hook state.mini);
        }
  in
  let structured =
    match error with Some text -> take_structured_error text | None -> None
  in
  (* Steers promoted at a step boundary are already history
     rows: their user entry lands ahead of the settled assistant
     entries and they leave the pending list, so promote_next
     does not drive them a second time. Queued prompts (not in
     history) stay pending for their own turn. *)
  let promoted, pending =
    List.partition
      (fun (queued : Mini_service.queued_prompt) ->
        Session.history state.mini.Mini.session
        |> List.exists (fun message ->
               Message.id message = queued.message_id))
      state.pending
  in
  let state = { state with pending } in
  let entries =
    List.map
      (fun (queued : Mini_service.queued_prompt) ->
        { Mini.kind = Mini.User; text = queued.text; detail = "" })
      promoted
    @ live_entries state
  in
  let entries =
    match (entries, error) with
    | [], Some message -> [ { Mini.kind = Mini.Error_entry; text = message; detail = "" } ]
    | _ -> entries
  in
  (match live_message state with
   | Some message ->
       let message =
         let message =
           match (message, tokens) with
           | Message.Assistant m, Some t ->
               Message.Assistant { m with tokens = Some t }
           | message, _ -> message
         in
         match error with
         | None -> message
         | Some text -> (
             match message with
             | Message.Assistant m ->
                 Message.Assistant
                   {
                     m with
                     error =
                       Some
                         (match structured with
                          | Some error -> error
                          | None -> Message.error_of_message text);
                     content = Message.fail_unsettled_tools m.content;
                   }
             | other -> other)
       in
       ignore (Session.add_message state.mini.Mini.session message)
   | None -> ());
  {
    state with
    mini =
      {
        state.mini with
        Mini.phase = Mini.Idle;
        status = "";
        (* the esc-interrupt notice is transient: once the turn
           settles it must not stick in the footer forever *)
        notice =
          (if state.mini.Mini.notice = "interrupting" then ""
           else state.mini.Mini.notice);
        interrupt_armed = false;
        entries =
          state.mini.Mini.entries @ entries
          @ turn_summary_entry ?tokens state ~now;
      };
    queue = Mini_service.finish_active state.queue;
    turn = None;
    permission = None;
    started_at = None;
    last_error = error;
  }

(* After a turn settles, promote the next work: durable admitted
   prompts first (they were admitted ahead of local FIFO items),
   then the local queue (shell/new/compact). Returns the prompt the
   caller should run next, if any. Local commands (/new, /compact)
   are applied in place and draining continues past them. *)
let rec promote_next_locals state =
  match state.pending with
  | next :: rest ->
      let prompt =
        Mini_service.prompt ~delivery:next.Mini_service.delivery
          ~files:next.Mini_service.files
          ~mentions:next.Mini_service.mentions
          ~message_id:next.Mini_service.message_id
          ~admitted_at:next.Mini_service.admitted_at next.text
      in
      let state = { state with pending = rest } in
      (begin_prompt state prompt, Some prompt, [])
  | [] -> (
      let queue, drained = Mini_service.drain_next state.queue in
      match drained with
      | None -> ({ state with queue }, None, [])
      | Some (prompt, _status) ->
          let state = { state with queue } in
          if (not prompt.shell) && Mini_service.is_local_command prompt.text
          then
            let mini =
              { state.mini with Mini.input = prompt.text; cursor = 0 }
            in
            let mini, _ = Mini.submit mini in
            let state =
              {
                state with
                mini;
                queue = Mini_service.finish_active state.queue;
              }
            in
            let state, next, locals = promote_next_locals state in
            (state, next, prompt.text :: locals)
          else (begin_prompt state prompt, Some prompt, []))

let promote_next state =
  let state, next, _locals = promote_next_locals state in
  (state, next)

(* Stream ended: the fold must carry a terminal finish, exactly as
   the runner requires; a finish error settles with that error. *)
let finish_turn state =
  match state.turn with
  | None -> (state, None, None)
  | Some turn -> (
      match Turn.complete turn with
      | Error message ->
          let state = settle state ~error:message () in
          let state, next = promote_next state in
          (state, next, Some message)
      | Ok result ->
          let error =
            if result.Turn.finish.reason = Turn.Error then
              Some
                (Option.value result.Turn.finish.detail
                   ~default:"The model returned an error.")
            else None
          in
          let state =
            settle state ?error ~tokens:result.Turn.tokens
              ?cost:
                (Option.bind result.Turn.usage (fun usage ->
                     usage.Turn.cost_usd))
              ()
          in
          let state, next = promote_next state in
          (state, next, error))

let fail_turn state message =
  if state.turn = None then
    ({ state with last_error = Some message }, None, Some message)
  else
    let state = settle state ~error:message () in
    let state, next = promote_next state in
    (state, next, Some message)

(* session.interrupt: partial content settles with the original
   "Step interrupted" error entry. *)
let interrupt_turn state =
  if state.turn = None then (state, None)
  else
    let state = settle state ~error:"Step interrupted" () in
    promote_next state

(* --- submit / queue --- *)

(* settings panel opener, installed below once the panel state
   machine is defined (submit_text precedes it) *)
let open_settings_panel : (state -> state) ref = ref (fun state -> state)

let submit_text state ?delivery ?(shell = false) ?files text =
  let files =
    match files with
    | Some files -> files
    | None ->
        if shell then []
        else Mini.sync_attachments text state.mini.Mini.attachments
  in
  let mentions = if shell then [] else state.mentions in
  let state =
    {
      state with
      mentions = [];
      completion = None;
      mini =
        { state.mini with Mini.attachments = []; draft_mentions = [] };
    }
  in
  (* /settings and /editor are local footer actions, never model
     prompts (footer.prompt.tsx slash actions). *)
  if
    (not shell)
    && (Mini.is_settings_command text || Mini.is_editor_command text)
  then
    let mini =
      { state.mini with Mini.input = text; cursor = 0; mode = Mini.Normal }
    in
    let mini, _ = Mini.submit mini in
    let state = { state with mini } in
    if Mini.is_settings_command text then
      (!open_settings_panel state, Settings)
    else (state, Editor)
  else
  (* Catalog slash execution happens at admission, before the
     queue decision, so a mid-turn command admits its expanded
     prompt text to the inbox (session.command delivery), never
     the literal "/name args". *)
  let expansion =
    if
      (not shell)
      && (!catalog_hook state.mini).commands = None
      && (match parse_slash_head text with
          | Some (name, _) ->
              not
                (List.mem name
                   [ "editor"; "settings"; "new"; "compact"; "exit";
                     "quit"; "q"; "memory"; "fps" ])
          | None -> false)
    then
      (* parseSlashCommand pending: catalog not loaded yet *)
      `Handled
        ( {
            state with
            mini =
              {
                state.mini with
                Mini.input = text;
                cursor = List.length (Mini.codepoints text);
                notice = "loading commands";
              };
          },
          Status "loading commands" )
    else if
      shell || Mini.is_new_command text || Mini.is_compact_command text
      || Mini.is_exit_command text
      || Mini.memory_command_args text <> None
      || Mini.fps_command_args text <> None
    then `Text (state, text)
    else
      match parse_slash_head text with
      | None -> `Text (state, text)
      | Some (name, args) -> (
          let session = state.mini.Mini.session in
          let before_agent = session.Session.agent in
          let before_model = session.Session.model in
          match !server_command_hook ~session ~name ~args with
          | None -> `Text (state, text)
          | Some (Ok (Some expanded)) ->
              (* command agent/model override (config command
                 agent/model): execution stamps it on the session;
                 sync the footer selection so the transport does
                 not switch back to the pre-command choice *)
              let mini = state.mini in
              let mini =
                match session.Session.agent with
                | Some agent when session.Session.agent <> before_agent ->
                    { mini with Mini.agent }
                | _ -> mini
              in
              let mini =
                match session.Session.model with
                | Some model when session.Session.model <> before_model ->
                    {
                      mini with
                      Mini.provider = model.Message.providerID;
                      model = model.Message.id;
                      variant = model.Message.variant;
                    }
                | _ -> mini
              in
              `Text ({ state with mini }, expanded)
          | Some (Ok None) -> `Handled (state, Continue)
          | Some (Error message) ->
              (* submitPrompt onSubmit false restores the draft;
                 the failure lands as an error row, never as a
                 model prompt *)
              let mini =
                {
                  state.mini with
                  Mini.input = text;
                  cursor = List.length (Mini.codepoints text);
                  notice = message;
                  entries =
                    state.mini.Mini.entries
                    @ [
                        {
                          Mini.kind = Mini.Error_entry;
                          text = message;
                          detail = "";
                        };
                      ];
                }
              in
              `Handled ({ state with mini }, Status message))
  in
  match expansion with
  | `Handled result -> result
  | `Text (state, text) ->
  let prompt = Mini_service.prompt ~shell ~files ~mentions ?delivery text in
  match Mini_service.submit_decision state.queue prompt with
  | Mini_service.Ignore ->
      let message =
        if state.queue.closed then "session closed"
        else if is_running state then "waiting for current response"
        else "empty prompt ignored"
      in
      ( { state with mini = { state.mini with Mini.notice = message } },
        Status message )
  | Mini_service.Close ->
      let queue, _abort_shell = Mini_service.close_queue state.queue in
      ({ state with queue; pending = [] }, Exit)
  | Mini_service.Admit delivery ->
      let queued =
        {
          Mini_service.message_id = Message.create_id ();
          text;
          delivery;
          admitted_at = Message.now_ms ();
          files;
          mentions;
        }
      in
      !pending_admit_hook
        (Session.id state.mini.Mini.session)
        queued;
      ( {
          state with
          pending = state.pending @ [ queued ];
          next_id = state.next_id + 1;
        },
        Queued delivery )
  | Mini_service.Enqueue ->
      let queue, _ = Mini_service.submit state.queue prompt in
      let state = { state with queue } in
      if is_running state then
        let notice =
          if Mini_service.can_queue prompt then state.mini.Mini.notice
          else Mini_service.cannot_queue_status
        in
        ( { state with mini = { state.mini with Mini.notice = notice } },
          Enqueued )
      else
        let state, next = promote_next state in
        (match next with
         | Some started ->
             ( state,
               if started.shell then Shell_submit started.text
               else Submit started.text )
         | None ->
             (* Only local commands were queued and applied. *)
             if Mini.is_new_command text then (state, New_session)
             else if Mini.is_compact_command text then (state, Compact)
             else (state, Continue))

let steer_pending state message_id =
  !pending_update_hook
    (Session.id state.mini.Mini.session)
    message_id `Steer;
  {
    state with
    pending =
      Mini_service.queued_action state.pending Mini_service.Steer_prompt
        message_id;
  }

let queue_pending state message_id =
  !pending_update_hook
    (Session.id state.mini.Mini.session)
    message_id `Queue;
  {
    state with
    pending =
      Mini_service.queued_action state.pending Mini_service.Queue_prompt
        message_id;
  }

let cancel_pending state message_id =
  !pending_update_hook
    (Session.id state.mini.Mini.session)
    message_id `Cancel;
  {
    state with
    pending =
      Mini_service.queued_action state.pending Mini_service.Cancel_prompt
        message_id;
  }

let close state =
  let queue, abort_shell = Mini_service.close_queue state.queue in
  ({ state with queue; pending = [] }, abort_shell)

(* --- blockers --- *)

let request_permission state request =
  {
    state with
    permission = Some (request, Mini_service.permission_create request);
  }

let record_permission_decision ?(actor = "user") ?decision_label state
    (request : Permission.request) (reply : Permission.reply) message =
  {
    state with
    permission_decisions =
      state.permission_decisions
      @ [
          {
            request_id = request.id;
            action = request.action;
            resources = request.resources;
            decision =
              Option.value decision_label
                ~default:(Permission.reply_to_string reply);
            actor;
            message;
          };
        ];
  }

let request_form state form =
  match Mini_service.form_unsupported form with
  | Some message ->
      ( { state with mini = { state.mini with Mini.notice = message } },
        Some message )
  | None ->
      ( { state with form = Some (form, Mini_service.form_create form) },
        None )

let permission_lines ~width state =
  match state.permission with
  | None -> []
  | Some (request, footer) ->
      let pad_line line = Mini.pad width (Mini.truncate width line) in
      let title =
        Printf.sprintf "Permission required: %s" request.Permission.action
      in
      let resources =
        List.map (fun resource -> pad_line ("  " ^ resource)) request.resources
      in
      let message_lines =
        match request.message with
        | Some message when String.trim message <> "" ->
            [ pad_line ("  " ^ message) ]
        | _ -> []
      in
      let body =
        match footer.stage with
        | Mini_service.Always ->
            Mini_service.permission_always_lines ~action:request.action
              ~save:(Option.value request.save ~default:[ "*" ])
            |> List.map (fun line -> pad_line ("  " ^ line))
        | Mini_service.Reject_stage -> [ pad_line ("  " ^ footer.message) ]
        | Mini_service.Permission -> []
      in
      let options = Mini_service.permission_options_of_state footer in
      let options_line =
        if options = [] then []
        else
          [
            pad_line
              ("  "
              ^ String.concat "  "
                  (List.mapi
                     (fun index option ->
                       let label =
                         string_of_int (index + 1) ^ ". "
                         ^ Mini_service.permission_label option
                       in
                       if option = footer.selected then "› " ^ label
                       else "  " ^ label)
                     options));
          ]
      in
      pad_line title :: resources @ message_lines @ body @ options_line

let form_lines ~width state =
  match state.form with
  | None -> []
  | Some (form, footer) ->
      let pad_line line = Mini.pad width (Mini.truncate width line) in
      let title =
        match Mini_service.form_current form footer with
        | Some field -> Mini_service.form_label field
        | None -> "Confirm"
      in
      let rows =
        match Mini_service.form_current form footer with
        | None -> []
        | Some field ->
            Mini_service.form_rows (Some field)
            |> List.mapi (fun index row ->
                   let marker = if index = footer.selected then "› " else "  " in
                   pad_line (marker ^ row.Mini_service.label))
      in
      let draft =
        if footer.editing && state.mini.Mini.input <> "" then
          [ pad_line ("┃ " ^ state.mini.Mini.input) ]
        else []
      in
      let error =
        if footer.error = "" then [] else [ pad_line footer.error ]
      in
      pad_line title :: rows @ draft @ error

(* Footer integration: a blocker replaces the prompt footer
   (pickBlockerView); otherwise the prompt footer renders with the
   pending-queue label taking the status slot. *)
(* Form_present view in the mini footer (mini footers/form.rs):
   title row with counter, question/option rows or the textual
   input, review rows on the confirm tab, hints row. *)
(* mini footers/form.rs unsupported/single over the production
   Form_present fields: mini cannot show empty, unknown-type,
   conditional (when) or pattern-constrained forms, and a lone
   boolean/number/integer/external/string field submits at once
   (a lone multiselect still reviews). The session form
   (Form_present) supports when/pattern and only singles a lone
   boolean or string-with-options, so production mini must gate
   on these before delegating keys/rendering to it. *)
let mini_form_unsupported (view : Form_present.view) =
  if view.view_fields = [] then Some "This form has no supported fields."
  else
    List.find_map
      (fun (field : Form_present.field) ->
        if
          not
            (List.mem field.type_
               [ "string"; "number"; "integer"; "boolean"; "multiselect";
                 "external" ])
        then
          (* footers/form.rs unsupported: an unknown field whose
             type is not a string reads "unknown field", not an
             empty type name in the unsupported wording *)
          Some
            (if field.type_ = "" then "This form uses an unknown field."
             else
               Printf.sprintf "Field type %s is not supported in Mini yet."
                 field.type_)
        else if field.when_ <> [] then
          Some "Conditional forms are not supported in Mini yet."
        else if field.type_ = "string" && field.pattern <> None then
          Some "Pattern-constrained forms are not supported in Mini yet."
        else None)
      view.view_fields

let mini_form_single (view : Form_present.view) =
  match view.view_fields with
  | [ field ] ->
      List.mem field.Form_present.type_
        [ "boolean"; "number"; "integer"; "external"; "string" ]
  | _ -> false

(* mini footers/form.rs paint(): title row "◆ <title> <n/total>"
   ("*" in mono, "Review" on the confirm tab, no counter for a
   single field or an unsupported form), no field tabs, the
   question is description-or-label with "(required)" /
   "(select all that apply)" suffixes, option rows are
   "<n>. [x] label * description" (description wraps under the
   label when it does not fit inline), external/review wording
   is mini's own, and a hints row closes the footer (compact
   below 56 columns or 12 body rows: enter/esc/pgup items).
   Plain lines keep a "› " selection marker where the original
   paints the focused row background, and "┃ " for the answer
   textarea. The body is rows-1 of min(17, terminal) rows, so
   compact is width < 56 or terminal height < 13; non-compact
   pads left 2 with a blank row top/bottom and between blocks. *)
(* footer.form.tsx: the content sits in a scrollbox inside the
   min(17, terminal)-row footer (statusline takes one row), so
   a long choice list windows to the rows between the title
   and the hints instead of growing the footer past the
   screen; pgup/pgdn page it (scrollBy viewport) and a
   selection/field change reveals the selected row
   (revealChoice). Returns the painted lines plus the
   viewport height, content length and the selected row's
   content range for the key step. *)
let form_view_paint ?(scroll = 0) ~width ~height ~mono
    (view : Form_present.view) =
  let unsupported = mini_form_unsupported view in
  let single = mini_form_single view in
  let field = Form_present.current_field view in
  let confirm = unsupported = None && field = None in
  let body_height = max 0 (min 17 height - 1) in
  let compact = width < 56 || body_height < 12 in
  let blank = Mini.pad width "" in
  let gap = if compact then [] else [ blank ] in
  let left = if compact then "" else "  " in
  let pad_line line = Mini.pad width (Mini.truncate width (left ^ line)) in
  let join_blocks blocks =
    let rec go = function
      | [] -> []
      | [ block ] -> block
      | block :: rest -> block @ gap @ go rest
    in
    go (List.filter (fun block -> block <> []) blocks)
  in
  (* selected choice row's (start, height) within the content
     block, for revealChoice; set by the choice branch below *)
  let selected_range = ref None in
  let title_line =
    let counter =
      if unsupported <> None || single then None
      else if confirm then Some "Review"
      else
        Some
          (Printf.sprintf "%d/%d"
             (min (view.tab + 1) (List.length view.view_fields))
             (List.length view.view_fields))
    in
    let marker = if mono then "*" else "◆" in
    let suffix =
      match counter with Some counter -> " " ^ counter | None -> ""
    in
    if view.view_title = "" then pad_line (marker ^ suffix)
    else
      let available =
        max 0
          (width - Mini.text_width left - Mini.text_width marker - 1
         - Mini.text_width suffix)
      in
      let title = Mini.truncate available view.view_title in
      pad_line
        (if title = "" then marker ^ suffix
         else marker ^ " " ^ title ^ suffix)
  in
  let acknowledged (field : Form_present.field) =
    Form_present.answer_of view field.key = Some (Json.Bool true)
  in
  (* form.rs action(): what Enter does, for the hint row *)
  let action =
    if confirm then "submit"
    else
      match field with
      | Some field when Form_present.textual field || view.editing -> "save"
      | Some field when field.type_ = "external" ->
          if acknowledged field then if single then "submit" else "next"
          else if List.mem field.key view.external_ready then
            if width < 24 then "done" else "acknowledge"
          else "open URL"
      | _ -> "choose"
  in
  (* mini footers/form.rs paint(): choices are the configured
     rows only (ui/form.rs rows). The session form's rows() grows
     extra rows for multiselect answers outside the options;
     mini never shows them, so the custom row's ordinal and the
     compact select hint count configured rows alone. *)
  let choices =
    match field with
    | Some field -> Form_present.rows field
    | None -> []
  in
  let editing =
    unsupported = None && not confirm
    &&
    match field with
    | Some field ->
        field.type_ <> "external"
        && (Form_present.textual field || view.editing)
    | None -> false
  in
  let message_block =
    (* mini footers/form.rs paint(): a metadata message that is
       a string adds its line even when empty, as the session
       form's does *)
    match view.view_message with
    | Some message -> [ pad_line message ]
    | None -> []
  in
  let body_block =
    match unsupported with
    | Some reason ->
        join_blocks
          [
            [ pad_line reason ];
            [ pad_line "This request remains pending until you dismiss it." ];
          ]
    | None -> (
        match field with
        | None ->
            (* confirm review: "label: value", external
               acknowledged/required, empty "(not answered)" *)
            List.map
              (fun (field : Form_present.field) ->
                let value =
                  if field.type_ = "external" then
                    if acknowledged field then "acknowledged" else "required"
                  else
                    let shown =
                      match Form_present.answer_of view field.key with
                      | None -> ""
                      | Some (Json.Array []) -> ""
                      | Some (Json.Array values) ->
                          String.concat ", "
                            (List.map
                               (fun value ->
                                 match
                                   List.find_opt
                                     (fun (row_value, _, _) ->
                                       row_value = value)
                                     (Form_present.rows field)
                                 with
                                 | Some (_, label, _) -> label
                                 | None -> Form_present.scalar_text value)
                               values)
                      | Some value -> (
                          match
                            List.find_opt
                              (fun (row_value, _, _) -> row_value = value)
                              (Form_present.rows field)
                          with
                          | Some (_, label, _) -> label
                          | None -> Form_present.scalar_text value)
                    in
                    if shown = "" then "(not answered)" else shown
                in
                pad_line (Form_present.field_label field ^ ": " ^ value))
              view.view_fields
        | Some field ->
            if field.type_ = "external" then
              join_blocks
                [
                  [
                    pad_line
                      (match field.description with
                       | Some description -> description
                       | None -> Form_present.field_label field);
                  ];
                  [ pad_line (Option.value field.url ~default:"") ];
                  [
                    pad_line
                      (if acknowledged field then "Acknowledged"
                       else if List.mem field.key view.external_ready then
                         "Press enter to acknowledge completion"
                       else "Press enter to open the URL");
                  ];
                ]
            else
              let question =
                (match field.description with
                 | Some description -> description
                 | None -> Form_present.field_label field)
                ^ (if field.required then " (required)" else "")
                ^
                if field.type_ = "multiselect" then
                  " (select all that apply)"
                else ""
              in
              if editing then [ pad_line question ]
              else
                let checked value =
                  match Form_present.answer_of view field.key with
                  | Some (Json.Array values) -> List.mem value values
                  | Some answer -> answer = value
                  | None -> false
                in
                (* footer.form.tsx ordinal: mono folds the
                   marker into the ordinal (">1." / " 1.", label
                   one gap after it); the plain non-mono lines
                   keep the "› " selection marker where the
                   original paints the focused row background *)
                let marker index =
                  if mono then
                    if index = view.selected then ">" else " "
                  else if index = view.selected then "› "
                  else "  "
                in
                let rows_lines =
                    (List.mapi
                       (fun index (value, row_label, description) ->
                         let multiple = field.type_ = "multiselect" in
                         let picked = checked value in
                         let ordinal = string_of_int (index + 1) ^ "." in
                         let box =
                           if multiple then
                             if picked then "[x] " else "[ ] "
                           else ""
                         in
                         let head =
                           marker index ^ ordinal ^ " " ^ box ^ row_label
                           ^ if (not multiple) && picked then " *" else ""
                         in
                         match description with
                         | Some description ->
                             (* inline only when ordinal + label +
                                box/picked + description fit the
                                content column (form.rs) *)
                             let fits =
                               Mini.text_width ordinal
                               + (if mono then 1 else 0) + 2
                               + Mini.text_width row_label
                               + (if multiple then 4
                                  else if picked then 2
                                  else 0)
                               + Mini.text_width description
                               <= width
                                  - (if compact then 0 else 5)
                                  - if mono then 0 else 1
                             in
                             if fits then
                               [ pad_line (head ^ " " ^ description) ]
                             else
                               [
                                 pad_line head;
                                 pad_line
                                   (String.make
                                      ((if mono then 1 else 2)
                                      + Mini.text_width ordinal + 1)
                                      ' '
                                   ^ description);
                               ]
                         | _ -> [ pad_line head ])
                       choices)
                in
                let row_lines = List.concat rows_lines in
                (* content offset: message block (+ gap), then
                   the question block (+ gap), then the rows
                   before the selected one *)
                let content_offset =
                  List.length message_block
                  + (if message_block = [] then 0 else List.length gap)
                  + 1 + List.length gap
                in
                let before_selected =
                  List.fold_left
                    (fun acc (index, lines) ->
                      if index < view.selected then
                        acc + List.length lines
                      else acc)
                    0
                    (List.mapi (fun i lines -> (i, lines)) rows_lines)
                in
                (match List.nth_opt rows_lines view.selected with
                 | Some lines ->
                     selected_range :=
                       Some
                         ( content_offset + before_selected,
                           List.length lines )
                 | None ->
                     if
                       view.selected = List.length choices
                       && Form_present.has_custom field
                     then
                       selected_range :=
                         Some
                           ( content_offset + List.length row_lines,
                             1 ));
                let custom =
                  if not (Form_present.has_custom field) then []
                  else
                    [
                      pad_line
                        (marker (List.length choices)
                        ^ string_of_int (List.length choices + 1)
                        ^ ". Type your own answer");
                    ]
                in
                join_blocks [ [ pad_line question ]; row_lines @ custom ])
  in
  let error_long =
    view.error <> ""
    && (String.contains view.error '\n' || Mini.text_width view.error > width)
  in
  let content =
    join_blocks
      [
        message_block;
        body_block;
        (if error_long then
           List.map pad_line (String.split_on_char '\n' view.error)
         else []);
      ]
  in
  let textarea =
    if not editing then []
    else
      match field with
      | None -> []
      | Some field ->
          (* form.rs placeholder(): a string field's own
             placeholder or "Type your answer", anything else
             (number/integer, a multiselect custom edit)
             "Enter a number" *)
          let placeholder =
            if field.type_ = "string" then
              Option.value field.placeholder ~default:"Type your answer"
            else "Enter a number"
          in
          gap
          @ [
              pad_line
                ("┃ " ^ if view.text = "" then placeholder else view.text);
            ]
  in
  let hints =
    if compact then
      let items =
        (if unsupported = None then [ "enter " ^ action ] else [])
        @ [ "esc dismiss" ]
        @
        if body_height >= 10 then
          let select = width >= 56 && choices <> [] && not view.editing in
          [
            (if select then "up/down select  tab next  " else "")
            ^ "pgup/pgdn scroll";
          ]
        else []
      in
      (* flex-wrap row, column gap 1 *)
      let limit = max 1 (width - Mini.text_width left) in
      let rec wrap lines current = function
        | [] -> List.rev (if current = "" then lines else current :: lines)
        | item :: rest ->
            if current = "" then
              if Mini.text_width item <= limit then wrap lines item rest
              else
                let head = Mini.truncate limit item in
                let tail =
                  String.sub item (String.length head)
                    (String.length item - String.length head)
                  |> String.trim
                in
                wrap (head :: lines) "" (if tail = "" then rest else tail :: rest)
            else if Mini.text_width current + 1 + Mini.text_width item <= limit
            then wrap lines (current ^ " " ^ item) rest
            else wrap (current :: lines) "" (item :: rest)
      in
      List.map pad_line (wrap [] "" items)
    else
      let hint =
        if unsupported <> None then "esc dismiss"
        else if confirm then "enter submit   esc dismiss"
        else if editing then "enter save   esc dismiss"
        else
          match field with
          | Some field when field.type_ = "external" ->
              "enter " ^ action ^ "   esc dismiss"
          | _ ->
              if mono then
                "up/down select   enter choose   tab next   esc dismiss"
              else "↑↓ select   enter choose   tab next   esc dismiss"
      in
      (* footer.form.tsx: the error rides the right end of the
         hint row (truncated) even when a long error also shows
         wrapped in the content above *)
      if view.error = "" then [ pad_line hint ]
      else
        let available =
          width - Mini.text_width left - Mini.text_width hint - 1
        in
        if available <= 0 then [ pad_line hint; pad_line view.error ]
        else
          let error = Mini.truncate available view.error in
          [
            pad_line
              (hint
              ^ String.make
                  (max 1
                     (width - Mini.text_width left - Mini.text_width hint
                    - Mini.text_width error))
                  ' '
              ^ error);
          ]
  in
  (* footer.form.tsx compact: the truncated error row shows
     whenever an error is set, long ones included (they also
     show wrapped in the content) *)
  let compact_error =
    if compact && view.error <> "" then [ pad_line view.error ] else []
  in
  let fixed =
    List.length gap + 1 + List.length gap + List.length textarea
    + List.length compact_error + List.length hints + List.length gap
  in
  let viewport = max 0 (body_height - fixed) in
  let content_len = List.length content in
  let content =
    if content_len <= viewport then content
    else
      let offset =
        max 0 (min scroll (content_len - viewport))
      in
      List.filteri
        (fun i _ -> i >= offset && i < offset + viewport)
        content
  in
  ( gap @ [ title_line ] @ gap @ content @ textarea @ compact_error
    @ hints @ gap,
    viewport,
    content_len,
    !selected_range )

let form_view_lines ?(scroll = 0) ~width ~height ~mono view =
  let lines, _, _, _ = form_view_paint ~scroll ~width ~height ~mono view in
  lines
let blocker_status = function
  | Permission_blocker -> "awaiting permission"
  | Form_blocker -> "awaiting form"
  | Prompt_blocker -> ""

(* footer.menu.tsx tones over the mini theme *)
let style_menu_line state (tone, line) =
  let mini = state.mini in
  let theme =
    if mini.Mini.options.mono then
      Mini_service.mono_theme Tui_theme.Dark
    else Mini_service.default_theme
  in
  let enabled = Mini.color_enabled mini in
  match tone with
  | Mini_service.Menu_active ->
      Tui_theme.style ~enabled ~fg:theme.action_focused_text
        ~bg:theme.action_focused_bg ~bold:true line
  | Mini_service.Menu_header ->
      Tui_theme.style ~enabled ~fg:theme.muted ~bold:true line
  | Mini_service.Menu_title ->
      Tui_theme.style ~enabled ~fg:theme.text ~bold:true line
  | Mini_service.Menu_search ->
      Tui_theme.style ~enabled ~fg:theme.formfield_focused_text line
  | Mini_service.Menu_empty ->
      Tui_theme.style ~enabled ~fg:theme.muted line
  | Mini_service.Menu_border ->
      Tui_theme.style ~enabled ~fg:theme.shade line
  | Mini_service.Menu_normal ->
      Tui_theme.style ~enabled ~fg:theme.formfield_text line

let panel_title = function
  | Panel_command -> "Commands"
  | Panel_agent -> "Select agent"
  | Panel_model -> "Select model"
  | Panel_variant -> "Select variant"
  | Panel_settings -> "Settings"
  | Panel_queued -> "Pending prompts"
  | Panel_subagent -> "Select subagent"

let panel_limit = function
  | Panel_queued | Panel_subagent -> Mini_service.subagent_list_rows
  | _ -> Mini_service.panel_list_rows

let panel_empty state = function
  | Panel_command -> "No results found"
  | Panel_agent -> "No agents found"
  | Panel_model ->
      Mini_service.model_menu_empty
        ~loaded:((!catalog_hook state.mini).providers <> None)
  | Panel_variant -> "No results found"
  | Panel_settings -> "No settings found"
  | Panel_queued ->
      ignore state;
      "No pending prompts"
  | Panel_subagent -> "No subagents found"

let panel_grouped panel =
  match panel.panel_kind with
  | Panel_command | Panel_model | Panel_settings ->
      Form_present.rust_trim panel.panel_query = ""
  | Panel_agent | Panel_variant | Panel_queued | Panel_subagent -> false

(* footer.menu.tsx groupOffset effect: runs while grouped, on
   every selection/items change; ungrouped it leaves the state
   (and its previous selection) untouched. *)
let sync_panel_group ?limit panel =
  if not (panel_grouped panel) then panel
  else
    {
      panel with
      panel_group =
        Mini_service.group_follow
          ~limit:(Option.value limit ~default:(panel_limit panel.panel_kind))
          (List.map
             (fun (entry : Mini_service.panel_entry) -> entry.item)
             panel.panel_entries)
          panel.panel_menu.selected panel.panel_group;
    }

let panel_footer_lines ~width ~height state panel =
  let mono = state.mini.Mini.options.mono in
  let grouped = panel_grouped panel in
  let count_visible =
    match panel.panel_kind with
    | Panel_command | Panel_settings -> false
    | _ -> true
  in
  let hint =
    match panel.panel_kind with
    | Panel_settings -> Some "left/right change"
    | Panel_subagent ->
        Some
          ("tab show "
          ^ if state.subagent_active then "inactive" else "active")
    | Panel_queued ->
        let selected =
          List.nth_opt panel.panel_entries panel.panel_menu.selected
        in
        let enter =
          match selected with
          | Some entry when entry.item.footer = Some "steering" ->
              "enter queue"
          | _ -> "enter steer"
        in
        Some (enter ^ " · ctrl+d delete · ctrl+u undo")
    | _ -> None
  in
  let entries =
    if panel.panel_kind = Panel_model then
      (* RunModelSelectBody: the provider-name footer override
         also fires in a compact panel spanning providers, not
         only while searching *)
      let compact, _frame, _limit =
        Mini_service.panel_layout ~height
          ~limit:Mini_service.panel_list_rows ()
      in
      Mini_service.model_panel_footer_entries
        ~query:panel.panel_query ~compact panel.panel_entries
    else panel.panel_entries
  in
  let rows =
    match panel.panel_kind with
    | Panel_queued | Panel_subagent ->
        Mini_service.menu_rows panel.panel_menu
          (List.length panel.panel_entries)
    | _ -> panel_limit panel.panel_kind
  in
  let lines, _limit, _search_row =
    Mini_service.panel_lines
      ?group_start:
        (if grouped then Some panel.panel_group.group_offset else None)
      (* footers/mod.rs open_route specs: only the model panel
         has background=false (no shade, no half-block bottom) *)
      ~background:(panel.panel_kind <> Panel_model)
      ~width ~height ~mono
      ~title:(panel_title panel.panel_kind) ~count_visible
      ~query:panel.panel_query
      ~count:(List.length panel.panel_entries) ~total:panel.panel_total
      ~placeholder:"Search" ~hint ~grouped
      ~empty:(panel_empty state panel.panel_kind)
      ~selected:panel.panel_menu.selected
      ~offset:panel.panel_menu.offset
      ~limit:(panel_limit panel.panel_kind) ~rows entries
  in
  List.map (style_menu_line state) lines

let completion_footer_lines ~width ~height state completion =
  let mono = state.mini.Mini.options.mono in
  let menu_width =
    max 0 (width - if width < Mini_service.footer_compact_width then 2 else 4)
  in
  let items =
    List.map
      (fun option ->
        let display =
          match option with
          | Mini_service.Mention_option candidate
            when candidate.kind = Mini_service.Mention_file ->
              Mini_service.file_display ~width:menu_width candidate
          | _ -> Mini_service.completion_display option
        in
        Mini_service.menu_item ~display ~value:""
          ?description:(Mini_service.completion_description option) ())
      completion.options
  in
  let _padding, _textarea, menu_rows =
    Mini_service.footer_prompt_layout ~height ~lines:1
      ~options:(max 1 (List.length items)) ~status_rows:1
  in
  Mini_service.menu_lines ~width ~mono ~grouped:false
    ~empty:"No matching items" ~selected:completion.menu.selected
    ~offset:completion.menu.offset ~rows:menu_rows items
  |> List.map (style_menu_line state)

(* footer.subagent.tsx RunFooterSubagentBody: a 14-row inspector
   under one blank row, left rail, header with the running
   spinner (aged like the statusline's) or the status icon,
   title + muted label subtitle, "ctrl+d interrupt" and
   "i of n" header controls when they fit, the detail transcript
   sticky to the bottom, and the esc/tab/pgup hint row when the
   header controls do not fit. Compact below 56 cells or a
   12-row body: no padding, one-row header. *)
let inspector_rows = 14

let inspector_lines ~width ~height state =
  match state.inspector with
  | None -> []
  | Some (session_id, scroll) -> (
      match
        List.find_opt
          (fun (tab, _) -> tab.Mini_service.tab_session_id = session_id)
          state.subagent_tabs
      with
      | None -> []
      | Some (tab, entries) ->
          let mono = state.mini.Mini.options.mono in
          let total_rows =
            max 3 (min (1 + inspector_rows) (max 3 (height - 1)))
          in
          let body_rows = total_rows - 1 in
          let compact = width < 56 || body_rows < 12 in
          let rail = if mono then "|" else "\u{2503}" in
          let pad_left = if compact then 0 else 1 in
          let pad_right = if compact then 0 else 3 in
          let inner = max 1 (width - 1 - pad_left - pad_right) in
          let blank = Mini.pad width "" in
          let line text =
            Mini.pad width
              (rail ^ String.make pad_left ' ' ^ Mini.truncate inner text)
          in
          let title = Mini_service.subagent_tab_title tab in
          let subtitle = Mini_service.subagent_tab_subtitle tab in
          let index =
            let rec find i = function
              | [] -> 0
              | (item, _) :: _
                when item.Mini_service.tab_session_id = session_id ->
                  i + 1
              | _ :: rest -> find (i + 1) rest
            in
            find 0 state.subagent_tabs
          in
          let total = List.length state.subagent_tabs in
          let running = tab.Mini_service.tab_status = Mini_service.Subagent_running in
          let interrupt_hint =
            if running then Some "ctrl+d interrupt" else None
          in
          let count =
            if total > 1 && index > 0 then
              Some (string_of_int index ^ " of " ^ string_of_int total)
            else None
          in
          let controls_width =
            (match interrupt_hint with
             | Some hint -> Mini.text_width hint + 1
             | None -> 0)
            + match count with
              | Some count -> Mini.text_width count + 1
              | None -> 0
          in
          let header_controls =
            (not compact)
            && Mini.text_width title + 2 + controls_width <= width - 4
          in
          let icon =
            if running then
              let elapsed_ms =
                match state.started_at with
                | Some started ->
                    (Unix.gettimeofday () -. started) *. 1000.
                | None -> float_of_int (state.frame * 100)
              in
              if mono then
                Mini.work_spinner_glyph ~name:"" ~mono:true ~elapsed_ms
              else
                (* SPINNER_FRAMES at 80ms (component/spinner-frames) *)
                let frames =
                  [ "\u{280b}"; "\u{2819}"; "\u{2839}"; "\u{2838}";
                    "\u{283c}"; "\u{2834}"; "\u{2826}"; "\u{2827}";
                    "\u{2807}"; "\u{280f}" ]
                in
                List.nth frames
                  (int_of_float (elapsed_ms /. 80.) mod List.length frames)
            else Mini_service.subagent_status_icon ~mono tab.tab_status
          in
          let title_width =
            max 1
              (width - (if compact then 2 else 6)
              - if header_controls then controls_width else 0)
          in
          let header_text =
            let shown = Mini.truncate title_width title in
            match subtitle with
            | Some subtitle
              when title_width
                   >= Mini.text_width title + Mini.text_width subtitle + 2 ->
                shown ^ "  " ^ subtitle
            | _ -> shown
          in
          let header =
            line
              (icon ^ " " ^ header_text
              ^ if header_controls then
                  let controls =
                    List.filter_map Fun.id [ interrupt_hint; count ]
                  in
                  let text = String.concat " " controls in
                  let gap =
                    inner - Mini.text_width icon - 1
                    - Mini.text_width header_text - Mini.text_width text
                  in
                  if text = "" then ""
                  else String.make (max 1 gap) ' ' ^ text
                else "")
          in
          let hint_row =
            if header_controls then []
            else
              let parts =
                [ "esc back" ]
                @ (match interrupt_hint with
                   | Some _ ->
                       [
                         "ctrl+d "
                         ^ if width >= 16 then "interrupt" else "stop";
                       ]
                   | None -> [])
                @ (if width >= 56 then
                     [ "pgup/pgdn scroll" ]
                     @ if total > 1 && index > 0 then
                         [
                           "tab next " ^ string_of_int index ^ "/"
                           ^ string_of_int total;
                         ]
                       else []
                   else [])
              in
              [ line (String.concat " " parts) ]
          in
          let header_rows = if compact then 1 else 2 in
          let detail_rows =
            max 0 (body_rows - header_rows - List.length hint_row)
          in
          let detail =
            List.concat_map
              (Mini.entry_lines ~width:inner ~mono)
              entries
          in
          let detail =
            if detail = [] then [ "No subagent activity yet" ]
            else detail
          in
          let scroll =
            max 0 (min scroll (max 0 (List.length detail - detail_rows)))
          in
          let window =
            detail
            |> List.filteri (fun i _ ->
                   i < List.length detail - scroll)
            |> Mini.take_last detail_rows
          in
          let fill =
            List.init
              (detail_rows - List.length window)
              (fun _ -> line "")
          in
          [ blank; header ]
          @ (if compact then [] else [ line "" ])
          @ List.map line window @ fill @ hint_row)

(* The busy spinner glyph, aged from the turn start exactly
   like footer.view.tsx OneCellSpinner age (performance.now -
   started); the frame counter is the fallback clock. *)
let spinner_glyph state =
  let elapsed_ms =
    match state.started_at with
    | Some started -> (Unix.gettimeofday () -. started) *. 1000.
    | None -> float_of_int (state.frame * 100)
  in
  Mini.work_spinner_glyph ~name:state.mini.Mini.options.work_spinner
    ~mono:state.mini.Mini.options.mono ~elapsed_ms

let footer_lines ~width ~height state =
  let statusline_with status =
    Mini.statusline_lines ~spinner_glyph:(spinner_glyph state) ~width
      { state.mini with Mini.notice = status; status = "" }
  in
  match footer_view state with
  | Permission_blocker ->
      permission_lines ~width state
      @ statusline_with (blocker_status Permission_blocker)
  | Form_blocker ->
      let lines =
        match state.form_view with
        | Some view ->
            form_view_lines ~scroll:state.form_scroll ~width ~height
              ~mono:state.mini.Mini.options.mono view
        | None -> form_lines ~width state
      in
      lines @ statusline_with (blocker_status Form_blocker)
  | Prompt_blocker -> (
      match state.panel with
      | Some panel -> panel_footer_lines ~width ~height state panel
      | None when state.inspector <> None ->
          inspector_lines ~width ~height state
      | None -> (
          match state.completion with
          | Some completion ->
              (* menu replaces the statusline (footer.view.tsx) *)
              Mini.prompt_lines ~width ~height state.mini
              @ completion_footer_lines ~width ~height state completion
          | None ->
              (* footer.view.tsx contextHintCandidates: pending
                 prompts are the queued work group (ctrl+x q
                 "N pending") admitted by the statusline policy,
                 not a notice takeover hiding agent/model/menu *)
              Mini.footer_lines ~queued:(List.length state.pending)
                ~subagents:
                  (Mini_service.subagent_running_count
                     (subagent_tab_list state))
                ~spinner_glyph:(spinner_glyph state)
                ?context:
                  (Option.bind state.usage.Mini.tracker_last
                     Mini.usage_context_pair)
                ?cost:
                  (Option.bind state.usage.Mini.tracker_last
                     Mini.usage_cost_text)
                ~width ~height state.mini))

(* (row, col) of the insertion point within footer_lines, when
   the footer has a text input (prompt, panel search, textual/
   custom form). *)
let footer_cursor ~width ~height state =
  match footer_view state with
  | Prompt_blocker when state.panel = None && state.inspector <> None ->
      None
  | Prompt_blocker -> (
      match state.panel with
      | Some panel ->
          let compact, _frame, _limit =
            Mini_service.panel_layout ~height
              ~limit:(panel_limit panel.panel_kind) ()
          in
          let pad =
            if width < Mini_service.footer_compact_width
               || state.mini.Mini.options.mono
            then 1
            else 2
          in
          Some
            ( (if compact then 1 else 3),
              pad + Mini.text_width panel.panel_query )
      | None -> Some (Mini.prompt_cursor ~width ~height state.mini))
  | Permission_blocker -> None
  | Form_blocker -> (
      match state.form_view with
      | Some view -> (
          match Form_present.current_field view with
          | Some field
            when Form_present.textual field || view.editing ->
              let lines =
                form_view_lines ~scroll:state.form_scroll ~width ~height
                  ~mono:state.mini.Mini.options.mono view
              in
              (* the textarea line carries the left padding *)
              let rec find index = function
                | [] -> None
                | line :: rest ->
                    let rec search i =
                      i + 4 <= String.length line
                      && (String.sub line i 4 = "┃ " || search (i + 1))
                    in
                    let rec at i =
                      if String.sub line i 4 = "┃ " then i else at (i + 1)
                    in
                    if search 0 then
                      Some
                        ( index,
                          Mini.text_width (String.sub line 0 (at 0)) + 2
                          + Mini.text_width view.text )
                    else find (index + 1) rest
              in
              find 0 lines
          | _ -> None)
      | None -> None)

let scrollback_lines ~width state =
  Mini.scrollback_lines ~width state.mini
  @ List.concat_map
      (Mini.entry_lines ~width ~mono:state.mini.Mini.options.mono)
      (live_entries state)

let render_lines ~width ~height state =
  let width = max 1 width and height = max 1 height in
  let footer = footer_lines ~width ~height state in
  let body_height = max 0 (height - List.length footer) in
  let body = Mini.take_last body_height (scrollback_lines ~width state) in
  let blanks =
    List.init (body_height - List.length body) (fun _ -> Mini.pad width "")
  in
  blanks @ body @ footer

let render ~width ~height state =
  String.concat "\r\n" (render_lines ~width ~height state)

let tick state =
  if is_running state then
    refresh_subagents { state with frame = state.frame + 1 }
  else state

(* --- key step --- *)

let step_permission state key =
  match state.permission with
  | None -> (state, Continue)
  | Some (request, footer) ->
      let with_footer footer =
        { state with permission = Some (request, footer) }
      in
      let reply reply =
        ( record_permission_decision
            { state with permission = None }
            request reply.Mini_service.decision reply.Mini_service.message,
          Permission_reply reply )
      in
      (match key with
       | Mini.Ctrl_c -> (
           match Mini_service.permission_reject footer with
           | Some r -> reply r
           | None -> (state, Continue))
       | Mini.Escape ->
           (with_footer (Mini_service.permission_escape footer), Continue)
       | Mini.Left ->
           (with_footer (Mini_service.permission_shift footer (-1)), Continue)
       | Mini.Right ->
           (with_footer (Mini_service.permission_shift footer 1), Continue)
       | Mini.Enter -> (
           match footer.stage with
           | Mini_service.Reject_stage -> (
               match Mini_service.permission_reject footer with
               | Some r -> reply r
               | None -> (state, Continue))
           | _ -> (
               let footer, decided =
                 Mini_service.permission_run footer footer.selected
               in
               match decided with
               | Some r -> reply r
               | None -> (with_footer footer, Continue)))
       | Mini.Char digit
         when footer.stage <> Mini_service.Reject_stage
              && String.length digit = 1
              && digit.[0] >= '1' && digit.[0] <= '9' -> (
           let options = Mini_service.permission_options_of_state footer in
           match
             List.nth_opt options (Char.code digit.[0] - Char.code '1')
           with
           | None -> (state, Continue)
           | Some option -> (
               let footer, decided =
                 Mini_service.permission_run footer option
               in
               match decided with
               | Some r -> reply r
               | None -> (with_footer footer, Continue)))
       | Mini.Backspace when footer.stage = Mini_service.Reject_stage ->
           let message = footer.message in
           let chars = Mini.codepoints message in
           let kept =
             List.filteri (fun i _ -> i < List.length chars - 1) chars
           in
           ( with_footer { footer with message = String.concat "" kept },
             Continue )
       | Mini.Char text when footer.stage = Mini_service.Reject_stage ->
           (with_footer { footer with message = footer.message ^ text }, Continue)
       | _ -> (state, Continue))

let step_form state key =
  match state.form with
  | None -> (state, Continue)
  | Some (form, footer) ->
      let with_footer footer = { state with form = Some (form, footer) } in
      let maybe_reply state =
        match state.form with
        | Some (form, footer)
          when Mini_service.form_confirm form footer
               || Mini_service.form_single form -> (
            match Mini_service.form_reply form footer with
            | Some reply -> ({ state with form = None }, Form_reply reply)
            | None -> (state, Continue))
        | _ -> (state, Continue)
      in
      (match key with
       | Mini.Escape -> ({ state with form = None }, Form_cancelled)
       | Mini.Up -> (with_footer (Mini_service.form_move footer form (-1)), Continue)
       | Mini.Down -> (with_footer (Mini_service.form_move footer form 1), Continue)
       | Mini.Enter ->
           let footer =
             if footer.editing && state.mini.Mini.input <> "" then
               Mini_service.form_commit_input footer form state.mini.Mini.input
             else Mini_service.form_pick footer form
           in
           let state =
             {
               (with_footer footer) with
               mini = { state.mini with Mini.input = ""; cursor = 0 };
             }
           in
           maybe_reply state
       | Mini.Char text when footer.editing ->
           ( {
               state with
               mini =
                 {
                   state.mini with
                   Mini.input = state.mini.Mini.input ^ text;
                   cursor = state.mini.Mini.cursor + 1;
                 };
             },
             Continue )
       | Mini.Backspace when footer.editing ->
           let chars = Mini.codepoints state.mini.Mini.input in
           let kept =
             List.filteri (fun i _ -> i < List.length chars - 1) chars
           in
           ( {
               state with
               mini =
                 {
                   state.mini with
                   Mini.input = String.concat "" kept;
                   cursor = max 0 (state.mini.Mini.cursor - 1);
                 };
             },
             Continue )
       | _ -> (state, Continue))

let rec step_form_view_inner state key =
  match state.form_view with
  | None -> (state, Continue)
  | Some view -> (
      (* mini footers/mod.rs form_key: escape dismisses/cancels
         first, even while editing a custom answer (the session
         form only leaves the edit); an unsupported form takes
         no other key *)
      if key = Mini.Escape then
        ({ state with form_view = None; form_scroll = 0 }, Form_outcome Form_present.Cancelled)
      else if mini_form_unsupported view <> None then (state, Continue)
      else
        let current = Form_present.current_field view in
        let is_textual =
          match current with
          | Some field -> Form_present.textual field
          | None -> false
        in
        (* mini footers/form.rs commit: a multiselect custom
           commit validates the resulting selections
           (required/min/max items) and a failure stays in the
           edit with the error; the session form's commit_input
           deliberately does not validate a multiselect, so
           mini checks the candidate before delegating. The
           live-typed answer already carries the untrimmed
           custom text, so replacing it with the trimmed text
           is the candidate; an empty result is validated as
           [] even on an optional field (set_answer would drop
           it and hide a min_items failure). *)
        let multi_commit_problem =
          if key = Mini.Enter && view.editing then
            match current with
            | Some field when field.type_ = "multiselect" ->
                let candidate =
                  Form_present.set_multiselect_custom view field
                    (Form_present.rust_trim view.text)
                in
                let candidate =
                  match Form_present.answer_of candidate field.key with
                  | Some _ -> candidate
                  | None ->
                      {
                        candidate with
                        Form_present.answers =
                          (field.key, Json.Array [])
                          :: candidate.Form_present.answers;
                      }
                in
                Form_present.validate_field candidate field
            | _ -> None
          else None
        in
        (* mini footer.form.tsx submit + form.shared.ts
           formValidate (cli-rs invalid()): submitting from the
           review tab prefixes the field label to the error and
           reads "Acknowledge <label>" for an external field,
           where the session form's submit reports the bare
           error / its external-acknowledgement wording, so
           validate here before delegating the Enter *)
        let review_problem =
          if key = Mini.Enter && (not view.editing) && current = None
          then
            List.find_map
              (fun (field : Form_present.field) ->
                if field.type_ = "external" then
                  if
                    Form_present.answer_of view field.key
                    = Some (Json.Bool true)
                  then None
                  else
                    Some
                      ("Acknowledge "
                      ^ Form_present.field_label field)
                else
                  Option.map
                    (fun problem ->
                      Form_present.field_label field ^ ": " ^ problem)
                    (Form_present.validate_field view field))
              view.view_fields
          else None
        in
        if
          (* mini footer.form.tsx keyboard: while editing (a
             textual field, whose state.editing form.shared.ts
             sets from formTextual, or the custom-answer edit)
             the handler returns after escape/pgup/pgdn and the
             textarea submits on Enter only, so Tab/Shift-Tab
             neither commit nor move fields (cli-rs footers/
             mod.rs form_key: editing handles "return" alone).
             Delegating them reached the session form's
             submitInput, which commits and moves. *)
          (key = Mini.Tab || key = Mini.Shift_tab)
          && (view.editing || is_textual)
        then (state, Continue)
        else if review_problem <> None then
          ( {
              state with
              form_view =
                Some
                  {
                    view with
                    error = Option.value review_problem ~default:"";
                  };
            },
            Continue )
        else if multi_commit_problem <> None then
          ( {
              state with
              form_view =
                Some
                  {
                    view with
                    error = Option.value multi_commit_problem ~default:"";
                  };
            },
            Continue )
        else if
          (* mini commit (footers/mod.rs form_key): a committed
             multiselect custom answer advances to the next field
             (a lone multiselect stays for review), and an empty
             optional result is stored as [] (see pick). The
             session commit stays on the field and drops []. *)
          key = Mini.Enter && view.editing
          && match current with
             | Some field -> field.type_ = "multiselect"
             | None -> false
        then
          let field = Option.get current in
          let state, action = step_form_view_step state view key in
          (match state.form_view with
           | Some committed
             when (not committed.editing) && committed.error = "" ->
               let committed =
                 match Form_present.answer_of committed field.key with
                 | Some _ -> committed
                 | None ->
                     {
                       committed with
                       answers =
                         (field.key, Json.Array []) :: committed.answers;
                     }
               in
               let committed =
                 if mini_form_single committed then committed
                 else Form_present.focus_tab committed (committed.tab + 1)
               in
               ({ state with form_view = Some committed }, action)
           | _ -> (state, action))
        else if
          (* mini external has no copy key: enter opens, then
             acknowledges (the session form's c copies the URL) *)
          key = Mini.Char "c"
          && match current with
             | Some field -> field.type_ = "external"
             | None -> false
        then (state, Continue)
        else if
          (* mini tab/right/l validates the current field before
             moving forward; shift-tab/left/h never does *)
          (key = Mini.Tab || key = Mini.Right || key = Mini.Char "l")
          && (not view.editing) && not is_textual
          && current <> None
        then
          let problem =
            match current with
            | Some field when field.type_ = "external" ->
                if
                  Form_present.answer_of view field.key
                  = Some (Json.Bool true)
                then None
                else
                  Some
                    ("Acknowledge " ^ Form_present.field_label field)
            | Some field -> Form_present.validate_field view field
            | None -> None
          in
          match problem with
          | Some problem ->
              ( { state with form_view = Some { view with error = problem } },
                Continue )
          | None ->
              (* mini tab wraps over fields+review even for a
                 single field; Form_present.single pins tab 0 *)
              if mini_form_single view && Form_present.single view then
                ( {
                    state with
                    form_view = Some { view with tab = 1; error = "" };
                  },
                  Continue )
              else step_form_view_step state view key
        else if
          (key = Mini.Shift_tab || key = Mini.Left || key = Mini.Char "h")
          && (not view.editing) && not is_textual
          && mini_form_single view && Form_present.single view
        then
          ( {
              state with
              form_view =
                Some
                  { view with tab = (if view.tab = 0 then 1 else 0);
                    error = "" };
            },
            Continue )
        else if (not view.editing) && not is_textual then
          (* mini footers/{form,mod}.rs form_key/pick/step over a
             choice field (or the review): rows are the configured
             options only -- the session form's extra multiselect
             rows neither show nor take selection -- moving and
             picking clear the error, the custom row always opens
             the edit (a picked custom value is not toggled off),
             a pick answers without validating (validation runs
             on tab-forward/submit, label-prefixed), and space /
             typing / paste pick nothing. Up/down/j/k on the
             review step over no rows instead of scrolling it;
             pgup/pgdn scroll the body. *)
          let stay view = ({ state with form_view = Some view }, Continue) in
          let pick (field : Form_present.field) selected =
            let rows = Form_present.rows field in
            if
              selected = List.length rows
              && Form_present.has_custom field
            then
              stay
                {
                  view with
                  selected;
                  editing = true;
                  text = Form_present.custom_input view field;
                  error = "";
                }
            else
              match List.nth_opt rows selected with
              | None -> stay { view with selected; error = "" }
              | Some (value, _, _) ->
                  if field.type_ = "multiselect" then
                    (* mini pick/commit store the selections as
                       an array even when empty on an optional
                       field (formAnswer then carries []); the
                       session form's set_answer drops it to
                       undefined, so restore the empty array. *)
                    let toggled =
                      Form_present.toggle_multi
                        { view with selected }
                        field value
                    in
                    stay
                      (match Form_present.answer_of toggled field.key with
                       | Some _ -> toggled
                       | None ->
                           {
                             toggled with
                             answers =
                               (field.key, Json.Array [])
                               :: toggled.answers;
                           })
                  else
                    let candidate =
                      Form_present.set_answer
                        { view with selected }
                        field.key value
                    in
                    if mini_form_single view then
                      match Form_present.validate candidate with
                      | Some problem ->
                          stay
                            {
                              candidate with
                              error =
                                Form_present.field_label field ^ ": "
                                ^ problem;
                            }
                      | None ->
                          ( { state with form_view = None; form_scroll = 0 },
                            Form_outcome
                              (Form_present.Answered
                                 (Form_present.reply_answers candidate)) )
                    else
                      stay
                        (Form_present.focus_tab candidate (view.tab + 1))
          in
          (match (key, current) with
           | (Mini.Up | Mini.Down | Mini.Char ("j" | "k")), None ->
               (state, Continue)
           | (Mini.Up | Mini.Down | Mini.Char ("j" | "k")), Some field
             when field.type_ <> "external" ->
               let total =
                 List.length (Form_present.rows field)
                 + if Form_present.has_custom field then 1 else 0
               in
               if total = 0 then (state, Continue)
               else
                 let delta =
                   match key with Mini.Up | Mini.Char "k" -> -1 | _ -> 1
                 in
                 stay
                   {
                     view with
                     selected =
                       ((view.selected + delta) mod total + total)
                       mod total;
                     error = "";
                   }
           | Mini.Enter, Some field when field.type_ <> "external" ->
               pick field view.selected
           | Mini.Char digit, Some field
             when field.type_ <> "external"
                  && String.length digit = 1
                  && digit.[0] >= '1' && digit.[0] <= '9' ->
               let index = Char.code digit.[0] - Char.code '1' in
               let total =
                 List.length (Form_present.rows field)
                 + if Form_present.has_custom field then 1 else 0
               in
               if index < total then pick field index
               else (state, Continue)
           | (Mini.Char text, Some field)
             when field.type_ <> "external"
                  && text <> "l" && text <> "h" ->
               (state, Continue)
           | Mini.Char text, None when text <> "l" && text <> "h" ->
               (state, Continue)
           | Mini.Paste _, _ -> (state, Continue)
           | _ -> step_form_view_step state view key)
        else step_form_view_step state view key)

and step_form_view_step state view key =
      (* mini h/l are tab navigation even on the custom row
         (footers/mod.rs form_key); the session form's typing
         interceptor would eat them as custom input, so a
         non-editing, non-textual h/l delegates as an arrow.
         While editing or on a textual field they are text. *)
      let key =
        if view.editing then key
        else
          match Form_present.current_field view with
          | Some field when Form_present.textual field -> key
          | _ -> (
              match key with
              | Mini.Char "h" -> Mini.Left
              | Mini.Char "l" -> Mini.Right
              | k -> k)
      in
      let view_key =
        match key with
        | Mini.Tab -> Some Form_present.Tab_key
        | Mini.Shift_tab -> Some Form_present.Shift_tab_key
        | Mini.Up -> Some Form_present.Up_key
        | Mini.Down -> Some Form_present.Down_key
        | Mini.Enter -> Some Form_present.Enter_key
        | Mini.Escape -> Some Form_present.Escape_key
        | Mini.Ctrl_c -> Some Form_present.Ctrl_c_key
        | Mini.Ctrl_d -> Some Form_present.Ctrl_d_key
        | Mini.Left -> Some Form_present.Left_key
        | Mini.Right -> Some Form_present.Right_key
        | Mini.Backspace -> Some Form_present.Backspace_key
        | Mini.Char " " -> Some Form_present.Space_key
        | Mini.Char text -> Some (Form_present.Char_key text)
        | Mini.Paste text -> Some (Form_present.Char_key text)
        | _ -> None
      in
      (match view_key with
       | None -> (state, Continue)
       | Some view_key -> (
           let view, outcome = Form_present.step_view view view_key in
           let view =
             match view.effect with
             | None -> view
             | Some (`Open_external url) ->
                 let key =
                   match Form_present.external_field view with
                   | Some field -> field.key
                   | None -> ""
                 in
                 if Tui_effects.open_url url then
                   Form_present.external_opened view key
                 else
                   (* mini external(): ready is marked even when
                      opening fails, so the next enter
                      acknowledges instead of retrying the open *)
                   {
                     (Form_present.external_opened view key) with
                     error =
                       "Could not open the URL. Open it manually, then \
                        press enter.";
                   }
             | Some (`Copy_external url) ->
                 let key =
                   match Form_present.external_field view with
                   | Some field -> field.key
                   | None -> ""
                 in
                 if Tui_effects.copy_to_clipboard url then
                   Form_present.external_copied view key
                 else { view with effect = None }
           in
           (* mini single: a lone textual/external field submits
              on the enter that commits/acknowledges it, with no
              review tab in between (Form_present only singles
              boolean/string-with-options, so it advanced to
              review instead) *)
           let outcome =
             match outcome with
             | Some _ -> outcome
             | None
               when key = Mini.Enter && mini_form_single view
                    && view.tab >= 1 && view.error = "" -> (
                 match Form_present.validate view with
                 | Some _ -> None
                 | None ->
                     Some
                       (Form_present.Answered
                          (Form_present.reply_answers view)))
             | None -> None
           in
           match outcome with
           | Some outcome ->
               ({ state with form_view = None; form_scroll = 0 }, Form_outcome outcome)
           | None -> ({ state with form_view = Some view }, Continue)))

(* footer.form.tsx keyboard: escape first, then pgup/pgdn page
   the content scrollbox by its viewport (even while editing
   or unsupported), then the rest; a digit whose row is
   offscreen only selects and reveals it (choose), and any
   field/selection change reveals the selected row
   (revealChoice). *)
let step_form_view ?(width = 80) ?(height = 24) state key =
  match state.form_view with
  | None -> step_form_view_inner state key
  | Some view ->
      let mono = state.mini.Mini.options.mono in
      let paint view = form_view_paint ~width ~height ~mono view in
      let clamp_scroll viewport content_len scroll =
        max 0 (min scroll (max 0 (content_len - viewport)))
      in
      let reveal state view =
        if view.Form_present.editing then state
        else
          let _, viewport, content_len, range = paint view in
          match range with
          | None -> state
          | Some (start, row_height) ->
              let scroll =
                if start < state.form_scroll then start
                else state.form_scroll
              in
              let shown = min row_height viewport in
              let scroll =
                if viewport > 0 && start + shown > scroll + viewport
                then start + shown - viewport
                else scroll
              in
              {
                state with
                form_scroll = clamp_scroll viewport content_len scroll;
              }
      in
      if key = Mini.Page_up || key = Mini.Page_down then
        let _, viewport, content_len, _ = paint view in
        let delta = if key = Mini.Page_up then -viewport else viewport in
        ( {
            state with
            form_scroll =
              clamp_scroll viewport content_len
                (state.form_scroll + delta);
          },
          Continue )
      else
        let digit_index =
          match key with
          | Mini.Char digit
            when String.length digit = 1 && digit.[0] >= '1'
                 && digit.[0] <= '9' ->
              Some (Char.code digit.[0] - Char.code '1')
          | _ -> None
        in
        let offscreen_digit =
          match (digit_index, Form_present.current_field view) with
          | Some index, Some field
            when (not view.editing)
                 && mini_form_unsupported view = None
                 && field.type_ <> "external"
                 && not (Form_present.textual field) ->
              let total =
                List.length (Form_present.rows field)
                + if Form_present.has_custom field then 1 else 0
              in
              if index >= total then None
              else
                let _, viewport, _, range =
                  paint { view with Form_present.selected = index }
                in
                (match range with
                 | Some (start, _)
                   when start < state.form_scroll
                        || start >= state.form_scroll + viewport ->
                     Some index
                 | _ -> None)
          | _ -> None
        in
        (match offscreen_digit with
         | Some index ->
             let view =
               { view with Form_present.selected = index; error = "" }
             in
             (reveal { state with form_view = Some view } view, Continue)
         | None ->
             let state, action = step_form_view_inner state key in
             (match state.form_view with
              | Some next
                when next.Form_present.tab <> view.tab
                     || next.selected <> view.selected ->
                  (reveal state next, action)
              | _ -> (state, action)))

(* [async]: the turn runs on another thread, so Interrupt only
   signals (the engine interrupts the session and the turn thread
   settles); the synchronous loop settles in place. *)
(* --- prompt completion + command palette panels --- *)

let byte_cursor (mini : Mini.state) =
  Mini.codepoints mini.input
  |> List.filteri (fun i _ -> i < mini.cursor)
  |> List.fold_left (fun acc char -> acc + String.length char) 0

let codepoint_cursor text byte =
  List.length (Mini.codepoints (String.sub text 0 byte))

(* footer.prompt.tsx refresh(): slash trigger wins; a live slash
   menu follows its trigger or hides; a live mention menu hides
   when the cursor leaves the span or whitespace enters it;
   otherwise a mention trigger opens the menu. Selection resets
   when mode/at/query changes (query effect), else reconciles. *)
let refresh_completion state =
  if not !completion_enabled then { state with completion = None }
  else
  let mini = state.mini in
  let cursor = byte_cursor mini in
  let catalog = !catalog_hook mini in
  let open_menu mode at query options =
    let menu =
      match state.completion with
      | Some current
        when current.completion_mode = mode && current.at = at
             && current.query = query ->
          Mini_service.menu_reconcile current.menu (List.length options)
      | _ -> Mini_service.menu_create ()
    in
    {
      state with
      completion =
        Some { completion_mode = mode; at; query; options; menu };
    }
  in
  let slash = Mini_service.slash_query mini.input cursor in
  match (state.completion, slash) with
  | Some { completion_mode = `Slash; _ }, None ->
      { state with completion = None }
  | _, Some (at, query) ->
      open_menu `Slash at query
        (Mini_service.slash_candidates ~query catalog.commands)
  | Some { completion_mode = `Mention; at; _ }, None ->
      let span =
        if cursor > at then
          String.sub mini.input at (cursor - at)
        else ""
      in
      if cursor <= at || Tui_input.has_whitespace span
      then { state with completion = None }
      else
        let query = String.sub span 1 (String.length span - 1) in
        open_menu `Mention at query
          (Mini_service.mention_options ~width:1000 ~query ~agents:catalog.agents
             ~files:
               (catalog.find_files
                  (Tui_util.strip_file_line_range query))
             ~references:catalog.references)
  | None, None -> (
      match Mini_service.mention_query mini.input cursor with
      | None -> state
      | Some (at, query) ->
          open_menu `Mention at query
            (Mini_service.mention_options ~width:1000 ~query ~agents:catalog.agents
               ~files:
                 (catalog.find_files
                    (Tui_util.strip_file_line_range query))
               ~references:catalog.references))

(* cancelAutocomplete: deletes the trigger span, hides the menu *)
let cancel_completion state =
  match state.completion with
  | None -> state
  | Some completion ->
      let mini = state.mini in
      let cursor = byte_cursor mini in
      let input =
        String.sub mini.input 0 completion.at
        ^ String.sub mini.input cursor (String.length mini.input - cursor)
      in
      {
        state with
        completion = None;
        mini =
          {
            mini with
            Mini.input;
            cursor = codepoint_cursor input completion.at;
          };
      }

let completion_move state dir =
  match state.completion with
  | None -> state
  | Some completion ->
      {
        state with
        completion =
          Some
            {
              completion with
              menu =
                Mini_service.menu_move completion.menu
                  (List.length completion.options) dir;
            };
      }

(* select() for a mention: replace @query with @value plus a
   trailing space unless one follows; the part rides in
   [mentions] (file/reference/agent), replacing a prior file
   part with the same url. *)
let select_mention state completion (candidate : Mini_service.mention_candidate) =
  let mini = state.mini in
  let cursor = byte_cursor mini in
  let after =
    String.sub mini.input cursor (String.length mini.input - cursor)
  in
  let append =
    "@" ^ candidate.value
    ^ if String.length after > 0 && after.[0] = ' ' then "" else " "
  in
  let input =
    String.sub mini.input 0 completion.at ^ append ^ after
  in
  let start = codepoint_cursor input completion.at in
  let text = "@" ^ candidate.value in
  let mention : Tui_input.mention =
    {
      kind =
        (match candidate.kind with
         | Mini_service.Mention_agent -> Tui_input.Agent
         | Mini_service.Mention_file -> Tui_input.File
         | Mini_service.Mention_reference -> Tui_input.Reference);
      name = candidate.value;
      start;
      stop = start + List.length (Mini.codepoints text);
      text;
      path = candidate.path;
    }
  in
  let mentions =
    List.filter
      (fun (existing : Tui_input.mention) ->
        not
          (existing.kind = mention.kind && existing.name = mention.name
          && existing.path = mention.path))
      state.mentions
    @ [ mention ]
  in
  {
    state with
    completion = None;
    mentions;
    mini =
      {
        mini with
        Mini.input;
        cursor = start + List.length (Mini.codepoints append);
      };
  }

(* expand(): tab on a directory mention completes the path and
   reopens the menu on it *)
let expand_mention state completion (candidate : Mini_service.mention_candidate) =
  let mini = state.mini in
  let cursor = byte_cursor mini in
  let input =
    String.sub mini.input 0 completion.at
    ^ "@" ^ candidate.value
    ^ String.sub mini.input cursor (String.length mini.input - cursor)
  in
  let state =
    {
      state with
      mini =
        {
          mini with
          Mini.input;
          cursor =
            codepoint_cursor input
              (completion.at + 1 + String.length candidate.value);
        };
    }
  in
  refresh_completion state

let panel_all_entries state kind =
  let catalog = !catalog_hook state.mini in
  let entry_of_item action (item : Mini_service.menu_item) =
    { Mini_service.item; action }
  in
  match kind with
  | Panel_command ->
      Mini_service.command_panel_entries
        ~subagents:
          (Mini_service.subagent_command_row (subagent_tab_list state))
        ~queued_count:(List.length state.pending)
        ~queued_keywords:
          (String.concat " "
             (List.map
                (fun (queued : Mini_service.queued_prompt) -> queued.text)
                state.pending))
        ~variants:catalog.variants ~variant_cycle:"ctrl+t"
        ~clear_shortcut:(Some "ctrl+l")
  | Panel_agent ->
      Mini_service.agent_menu ~current:(Some state.mini.Mini.agent)
        catalog.agents
      |> List.map (entry_of_item "agent.select")
  | Panel_model ->
      let current =
        if state.mini.Mini.model = "" then None
        else
          Some
            {
              Model_ref.provider_id = state.mini.Mini.provider;
              model_id = state.mini.Mini.model;
              variant = state.mini.Mini.variant;
            }
      in
      Mini_service.model_menu ~current
        (Option.value catalog.providers ~default:[])
      |> List.map (entry_of_item "model.select")
  | Panel_variant ->
      Mini_service.variant_menu ~current:state.mini.Mini.variant
        catalog.variants
      |> List.map (entry_of_item "variant.select")
  | Panel_settings ->
      Mini_service.settings_panel_entries state.mini.Mini.options
  | Panel_queued -> Mini_service.queued_panel_entries state.pending
  | Panel_subagent ->
      Mini_service.subagent_panel_entries ~active:state.subagent_active
        ~current:(Option.map fst state.inspector)
        (subagent_tab_list state)

let open_panel state kind =
  let entries = panel_all_entries state kind in
  let menu = Mini_service.menu_create ~limit:(panel_limit kind) () in
  (* isCurrent reveal for agent/model/variant *)
  let menu =
    match kind with
    | Panel_agent | Panel_model | Panel_variant -> (
        match
          let rec find index = function
            | [] -> None
            | (entry : Mini_service.panel_entry) :: _
              when entry.item.current ->
                Some index
            | _ :: rest -> find (index + 1) rest
          in
          find 0 entries
        with
        | Some index ->
            Mini_service.menu_reveal menu (List.length entries) index
        | None -> menu)
    | _ -> menu
  in
  {
    state with
    completion = None;
    panel =
      Some
        (sync_panel_group
           {
             panel_kind = kind;
             panel_query = "";
             panel_menu = menu;
             panel_group = Mini_service.empty_group_state;
             panel_entries = entries;
             panel_total = List.length entries;
           });
  }

let () =
  open_settings_panel := fun state -> open_panel state Panel_settings

let refresh_panel ?limit state =
  match state.panel with
  | None -> state
  | Some panel ->
      let all = panel_all_entries state panel.panel_kind in
      let entries = Mini_service.match_panel panel.panel_query all in
      {
        state with
        panel =
          Some
            (sync_panel_group ?limit
               {
                 panel with
                 panel_entries = entries;
                 panel_total = List.length all;
                 panel_menu =
                   Mini_service.menu_reconcile panel.panel_menu
                     (List.length entries);
               });
      }

let close_panel state = { state with panel = None }

(* footerStatus (footer.view.tsx / shell.rs summary): running/
   idle, agent, model [variant], context usage, cache hit, cost,
   pending count *)
let footer_status state =
  let mini = state.mini in
  let separator = if mini.Mini.options.mono then " - " else " · " in
  let details =
    [
      (if is_running state then "running" else "idle");
      "agent " ^ mini.Mini.agent;
    ]
    @ (if mini.Mini.model <> "" then
         [
           mini.Mini.model
           ^ match mini.Mini.variant with
             (* footer.view.tsx: variant ? "model variant" --
                an empty variant is falsy, no trailing space *)
             | Some variant when variant <> "" -> " " ^ variant
             | _ -> "";
         ]
       else [])
    @ (match state.usage.Mini.tracker_last with
       | None -> []
       | Some usage ->
           (if usage.Mini.usage_tokens > 0 then
              [
                Mini.context_usage_text usage.Mini.usage_tokens
                  usage.Mini.usage_percent;
              ]
            else [])
           @ (match usage.Mini.usage_cache_hit with
              | Some hit -> [ hit ^ "% cache" ]
              | None -> [])
           @
           match Mini.usage_cost_text usage with
           | Some cost -> [ cost ]
           | None -> [])
    @ (if state.pending <> [] then
         [ string_of_int (List.length state.pending) ^ " pending" ]
       else [])
    @
    let active =
      Mini_service.subagent_running_count (subagent_tab_list state)
    in
    if active > 0 then
      [
        string_of_int active ^ " subagent"
        ^ if active = 1 then "" else "s";
      ]
    else []
  in
  String.concat separator details

(* select() slash branch + submitPrompt: editor/settings are
   local actions; new/exit replace the whole draft; other slash
   commands replace the head and submit at once (shell mode only
   inserts). *)
let select_completion state ~delivery =
  match state.completion with
  | None -> (state, Continue)
  | Some completion -> (
      match List.nth_opt completion.options completion.menu.selected with
      | None -> (state, Continue)
      | Some (Mini_service.Mention_option candidate) ->
          (select_mention state completion candidate, Continue)
      | Some (Slash_option { name; action; _ }) -> (
          let mini = state.mini in
          match action with
          | Some `Editor ->
              (* resolveEditorSlashValue: draft becomes the
                 /editor arguments *)
              let arguments =
                match parse_slash_head mini.Mini.input with
                | Some (head, arguments)
                  when String.lowercase_ascii head = "editor" ->
                    arguments
                | _ -> mini.Mini.input
              in
              ( {
                  state with
                  completion = None;
                  mini =
                    {
                      mini with
                      Mini.input = arguments;
                      cursor = List.length (Mini.codepoints arguments);
                    };
                },
                Editor )
          | Some `Settings when mini.Mini.mode <> Mini.Shell ->
              (open_panel (cancel_completion state) Panel_settings, Settings)
          | _ ->
              let shell = mini.Mini.mode = Mini.Shell in
              let head = parse_slash_head mini.Mini.input in
              let local =
                (not shell)
                && (name = "new" || Mini.is_exit_command ("/" ^ name))
              in
              let separator =
                if
                  (not shell) && not local && head <> None
                  &&
                  let text = mini.Mini.input in
                  match head with
                  | Some (head_name, _) ->
                      let at = 1 + String.length head_name in
                      at < String.length text
                      && (text.[at] = ' ' || text.[at] = '\t'
                         || text.[at] = '\n' || text.[at] = '\r')
                  | None -> false
                then ""
                else " "
              in
              let inserted = "/" ^ name ^ separator in
              let cursor = byte_cursor mini in
              let delete_to =
                if shell || head = None then cursor
                else if local then String.length mini.Mini.input
                else
                  match head with
                  | Some (head_name, _) -> 1 + String.length head_name
                  | None -> cursor
              in
              let input =
                inserted
                ^ String.sub mini.Mini.input delete_to
                    (String.length mini.Mini.input - delete_to)
              in
              let state =
                {
                  state with
                  completion = None;
                  leader = false;
                  mini =
                    {
                      mini with
                      Mini.input;
                      cursor = List.length (Mini.codepoints inserted);
                    };
                }
              in
              if shell then (state, Continue)
              else
                let state =
                  {
                    state with
                    mini =
                      {
                        state.mini with
                        Mini.input = "";
                        cursor = 0;
                        mode = Mini.Normal;
                        notice = "";
                      };
                  }
                in
                submit_text state ~delivery input))

(* tab complete: directory mention expands, anything else selects;
   an empty slash menu just hides (autocomplete.complete) *)
let complete_completion state ~delivery =
  match state.completion with
  | None -> (state, Continue)
  | Some completion -> (
      match List.nth_opt completion.options completion.menu.selected with
      | Some (Mini_service.Mention_option candidate)
        when candidate.directory ->
          (expand_mention state completion candidate, Continue)
      | None when completion.completion_mode = `Slash ->
          ({ state with completion = None }, Continue)
      | _ -> select_completion state ~delivery)

let panel_select state entry =
  let mini = state.mini in
  match entry.Mini_service.action with
  | "agent" -> (open_panel state Panel_agent, Continue)
  | "model" -> (open_panel state Panel_model, Continue)
  | "variant.list" -> (open_panel state Panel_variant, Continue)
  | "settings" -> (!open_settings_panel state, Settings)
  | "queued" -> (open_panel state Panel_queued, Continue)
  | "subagent" ->
      ( open_panel { state with subagent_active = true } Panel_subagent,
        Continue )
  | "subagent.select" ->
      (* openTab: the inspector replaces the composer; the
         detail sticks to the bottom until scrolled *)
      ( {
          (close_panel state) with
          inspector = Some (entry.item.value, 0);
        },
        Continue )
  | "editor" -> (close_panel state, Editor)
  | "status" ->
      ( {
          (close_panel state) with
          mini = { mini with Mini.notice = footer_status state };
        },
        Status (footer_status state) )
  | "variant.cycle" ->
      let catalog = !catalog_hook mini in
      let variant =
        Mini_service.cycle_variant mini.Mini.variant catalog.variants
      in
      ( {
          (close_panel state) with
          mini = { mini with Mini.variant };
        },
        Variant_select variant )
  | "clear" -> (close_panel state, Clear_screen)
  | "exit" ->
      let state, _ = close (close_panel state) in
      (state, Exit)
  | "slash" ->
      (* onCommand/onNew submitText("/name") *)
      let text = "/" ^ entry.item.value in
      let state =
        {
          (close_panel state) with
          mini =
            { mini with Mini.input = ""; cursor = 0; notice = "" };
        }
      in
      submit_text state text
  | "agent.select" ->
      ( {
          (close_panel state) with
          mini = { mini with Mini.agent = entry.item.value };
        },
        Agent_select entry.item.value )
  | "model.select" -> (
      match String.index_opt entry.item.value '/' with
      | None -> (close_panel state, Continue)
      | Some split ->
          let provider = String.sub entry.item.value 0 split in
          let model =
            String.sub entry.item.value (split + 1)
              (String.length entry.item.value - split - 1)
          in
          ( {
              (close_panel state) with
              mini =
                { mini with Mini.provider; model; variant = None };
            },
            Model_select (provider, model) ))
  | "variant.select" ->
      let variant =
        if entry.item.value = "" then None else Some entry.item.value
      in
      ( {
          (close_panel state) with
          mini = { mini with Mini.variant };
        },
        Variant_select variant )
  | "queued.select" ->
      (* enter toggles steer <-> queue *)
      let queued =
        List.find_opt
          (fun (item : Mini_service.queued_prompt) ->
            item.message_id = entry.item.value)
          state.pending
      in
      (match queued with
       | None -> (refresh_panel state, Continue)
       | Some queued ->
           let state =
             match queued.delivery with
             | Mini_service.Queue -> steer_pending state queued.message_id
             | Mini_service.Steer -> queue_pending state queued.message_id
           in
           (close_panel state, Queued queued.delivery))
  | action when String.length action > 8 && String.sub action 0 8 = "setting:" ->
      let key = String.sub action 8 (String.length action - 8) in
      let options =
        Mini_service.apply_setting mini.Mini.options key 1
      in
      ( refresh_panel
          {
            state with
            mini =
              { mini with Mini.options; notice = "settings updated" };
          },
        Setting_changed key )
  | _ -> (close_panel state, Continue)

(* createSearchablePanelController keyboard + per-panel onKey.
   footers/panel.rs key(): step/page/reveal all read
   layout(height, spec.rows).limit, which a short terminal
   shrinks below the panel's full row count, so the effective
   limit (and the page step) follow the terminal height. *)
let step_panel ?height state panel key =
  let count = List.length panel.panel_entries in
  let limit =
    match height with
    | None -> panel_limit panel.panel_kind
    | Some height ->
        let _, _, limit =
          Mini_service.panel_layout ~height
            ~limit:(panel_limit panel.panel_kind) ()
        in
        limit
  in
  let menu = { panel.panel_menu with Mini_service.limit } in
  let with_menu menu =
    {
      state with
      panel =
        Some (sync_panel_group ~limit { panel with panel_menu = menu });
    }
  in
  let move dir =
    (with_menu (Mini_service.menu_move menu count dir), Continue)
  in
  let reveal index =
    (with_menu (Mini_service.menu_reveal menu count index), Continue)
  in
  let set_query query =
    let state =
      {
        state with
        panel =
          Some
            {
              panel with
              panel_query = query;
              panel_menu = Mini_service.menu_create ~limit ();
            };
      }
    in
    (refresh_panel ~limit state, Continue)
  in
  match key with
  | Mini.Tab when panel.panel_kind = Panel_subagent ->
      (* RunSubagentSelectBody onKey: tab toggles active/inactive *)
      ( refresh_panel ~limit
          { state with subagent_active = not state.subagent_active },
        Continue )
  | (Mini.Up | Mini.Ctrl_p)
    when panel.panel_kind = Panel_subagent
         && panel.panel_menu.selected = 0 ->
      (* closeOnFirstUp: moving up from the first subagent
         returns to the composer (the down that opened it) *)
      (close_panel state, Continue)
  | Mini.Escape | Mini.Ctrl_c -> (close_panel state, Continue)
  | Mini.Up | Mini.Ctrl_p -> move (-1)
  | Mini.Down | Mini.Ctrl_n -> move 1
  | Mini.Page_up ->
      reveal (panel.panel_menu.selected - max 1 (limit - 1))
  | Mini.Page_down ->
      reveal (panel.panel_menu.selected + max 1 (limit - 1))
  | Mini.Home -> reveal 0
  | Mini.End -> reveal max_int
  | Mini.Enter -> (
      match
        List.nth_opt panel.panel_entries panel.panel_menu.selected
      with
      | Some entry -> panel_select state entry
      | None -> (state, Continue))
  | Mini.Left when panel.panel_kind = Panel_settings -> (
      match
        List.nth_opt panel.panel_entries panel.panel_menu.selected
      with
      | Some entry
        when String.length entry.action > 8
             && String.sub entry.action 0 8 = "setting:" ->
          let key =
            String.sub entry.action 8 (String.length entry.action - 8)
          in
          let options =
            Mini_service.apply_setting state.mini.Mini.options key (-1)
          in
          ( refresh_panel ~limit
              {
                state with
                mini =
                  {
                    state.mini with
                    Mini.options;
                    notice = "settings updated";
                  };
              },
            Setting_changed key )
      | _ -> (state, Continue))
  | Mini.Right when panel.panel_kind = Panel_settings -> (
      match
        List.nth_opt panel.panel_entries panel.panel_menu.selected
      with
      | Some entry -> panel_select state entry
      | None -> (state, Continue))
  | Mini.Ctrl_u when panel.panel_kind = Panel_queued -> (
      (* queued_prompt.undo: cancel + restore into the composer *)
      match
        List.nth_opt panel.panel_entries panel.panel_menu.selected
      with
      | None -> (state, Continue)
      | Some entry -> (
          match
            List.find_opt
              (fun (item : Mini_service.queued_prompt) ->
                item.message_id = entry.item.value)
              state.pending
          with
          | None -> (state, Continue)
          | Some queued ->
              if
                state.mini.Mini.mode = Mini.Shell
                && state.mini.Mini.input <> ""
              then
                ( {
                    state with
                    mini =
                      {
                        state.mini with
                        Mini.notice =
                          Mini_service.undo_queued_shell_status;
                      };
                  },
                  Status Mini_service.undo_queued_shell_status )
              else
                let state = cancel_pending state queued.message_id in
                (* prompt.shared.ts promptAppend + footer.prompt.tsx
                   restore: the queued prompt is appended after the
                   draft with a blank line, its part ranges shift by
                   the draft-plus-separator offset (codepoint offsets
                   here), file parts ride along with the mentions,
                   and the result carries no mode -- an empty shell
                   draft (the only shell shape the guard above lets
                   through) restores as a normal prompt.  An absent
                   mention/chip (empty text at 0,0) has no range to
                   shift, as in Tui_input.append_entry. *)
                let offset =
                  if state.mini.Mini.input = "" then 0
                  else List.length (Mini.codepoints state.mini.Mini.input) + 2
                in
                let shift_mention (m : Tui_input.mention) =
                  if m.text = "" && m.start = 0 && m.stop = 0 then m
                  else
                    { m with start = m.start + offset; stop = m.stop + offset }
                in
                let shift_file (f : Tui_input.file_chip) =
                  if f.label = "" && f.start = 0 && f.stop = 0 then f
                  else
                    { f with start = f.start + offset; stop = f.stop + offset }
                in
                let input =
                  if state.mini.Mini.input = "" then queued.text
                  else state.mini.Mini.input ^ "\n\n" ^ queued.text
                in
                ( refresh_completion
                    {
                      (close_panel state) with
                      mentions =
                        state.mentions @ List.map shift_mention queued.mentions;
                      mini =
                        {
                          state.mini with
                          Mini.input;
                          mode = Mini.Normal;
                          attachments =
                            state.mini.Mini.attachments
                            @ List.map shift_file queued.files;
                          cursor =
                            List.length (Mini.codepoints input);
                        };
                    },
                  Queued queued.delivery )))
  | Mini.Ctrl_d when panel.panel_kind = Panel_queued -> (
      match
        List.nth_opt panel.panel_entries panel.panel_menu.selected
      with
      | None -> (state, Continue)
      | Some entry ->
          ( refresh_panel ~limit (cancel_pending state entry.item.value),
            Continue ))
  | Mini.Ctrl_u -> set_query ""
  | Mini.Backspace ->
      let query = panel.panel_query in
      if query = "" then (state, Continue)
      else
        let chars = Mini.codepoints query in
        set_query
          (String.concat ""
             (List.filteri (fun i _ -> i < List.length chars - 1) chars))
  | Mini.Char text -> set_query (panel.panel_query ^ text)
  | Mini.Paste text ->
      let text =
        String.map (fun c -> if c = '\n' || c = '\r' then ' ' else c) text
      in
      set_query (panel.panel_query ^ text)
  | _ -> (state, Continue)

(* footer.subagent.tsx keyboard + footer.view.tsx cycleTab /
   composer.subagent.interrupt (ctrl+d, running tabs only):
   esc back to the composer, tab cycles to the next tab
   (wrapping), up/k and down/j scroll one line, pgup/pgdn a
   viewport. Every other key is the inspector's to ignore --
   the composer underneath does not see it. *)
let step_inspector ?height state key =
  match state.inspector with
  | None -> (state, Continue)
  | Some (session_id, scroll) ->
      let viewport =
        match height with
        | Some height -> max 1 (min inspector_rows (height - 3))
        | None -> inspector_rows
      in
      let with_scroll scroll =
        ({ state with inspector = Some (session_id, max 0 scroll) }, Continue)
      in
      (match key with
       | Mini.Escape -> ({ state with inspector = None }, Continue)
       | Mini.Tab -> (
           match state.subagent_tabs with
           | [] -> ({ state with inspector = None }, Continue)
           | tabs ->
               let ids =
                 List.map
                   (fun (tab, _) -> tab.Mini_service.tab_session_id)
                   tabs
               in
               let rec index i = function
                 | [] -> -1
                 | id :: _ when id = session_id -> i
                 | _ :: rest -> index (i + 1) rest
               in
               let next =
                 List.nth ids
                   ((index 0 ids + 1) mod List.length ids)
               in
               ({ state with inspector = Some (next, 0) }, Continue))
       | Mini.Ctrl_d -> (
           match
             List.find_opt
               (fun (tab, _) ->
                 tab.Mini_service.tab_session_id = session_id)
               state.subagent_tabs
           with
           | Some (tab, _)
             when tab.Mini_service.tab_status
                  = Mini_service.Subagent_running ->
               !subagent_interrupt_hook session_id;
               (state, Subagent_interrupt session_id)
           | _ -> (state, Continue))
       | Mini.Up | Mini.Char "k" -> with_scroll (scroll + 1)
       | Mini.Down | Mini.Char "j" -> with_scroll (scroll - 1)
       | Mini.Page_up -> with_scroll (scroll + viewport)
       | Mini.Page_down -> with_scroll (scroll - viewport)
       | _ -> (state, Continue))

let step_key ?(async = false) ?width ?height state key =
  let state = refresh_subagents state in
  let state =
    match state.panel with
    | Some panel when panel.panel_kind = Panel_subagent ->
        refresh_panel state
    | _ -> state
  in
  match footer_view state with
  | Permission_blocker -> step_permission state key
  | Form_blocker ->
      if state.form_view <> None then step_form_view ?width ?height state key
      else step_form state key
  | Prompt_blocker -> (
      match state.panel with
      | Some panel -> step_panel ?height state panel key
      | None when state.inspector <> None ->
          step_inspector ?height state key
      | None -> (
          let delivery =
            if state.leader then Mini_service.Queue
            else Mini_service.Steer
          in
          match (state.completion, key) with
          | Some _, (Mini.Up | Mini.Ctrl_p) ->
              (completion_move state (-1), Continue)
          | Some _, (Mini.Down | Mini.Ctrl_n) ->
              (completion_move state 1, Continue)
          | Some _, Mini.Escape -> (cancel_completion state, Continue)
          | Some _, Mini.Enter ->
              if state.leader then
                select_completion { state with leader = false }
                  ~delivery:Mini_service.Queue
              else select_completion state ~delivery
          | Some _, Mini.Tab ->
              complete_completion { state with leader = false }
                ~delivery
          | _ -> (
              match key with
              | Mini.Char "q" when state.leader && state.pending <> [] ->
                  (* session.queued_prompts (<leader>q): the
                     pending menu the statusline advertises;
                     the layer is disabled with nothing pending,
                     so leader+q then types like any leader miss *)
                  ( open_panel { state with leader = false } Panel_queued,
                    Continue )
              | Mini.Down
                when state.completion = None && state.subagent_tabs <> [] ->
                  (* session.child.first (down): the subagent
                     picker, enabled only while tabs exist *)
                  ( open_panel
                      { state with leader = false; subagent_active = true }
                      Panel_subagent,
                    Continue )
              | Mini.Ctrl_x ->
                  (* leader pending shows nothing in the original
                     mini footer; it only arms the next key *)
                  ({ state with leader = true }, Continue)
              | Mini.Ctrl_p when !completion_enabled ->
                  (* command.palette.show *)
                  (open_panel { state with leader = false } Panel_command,
                   Command_palette)
              | Mini.Enter
                when String.trim state.mini.Mini.input <> "" ->
                  (* Enter steers by default; leader+return queues *)
                  let text = state.mini.Mini.input in
                  let shell = state.mini.Mini.mode = Mini.Shell in
                  let state =
                    {
                      state with
                      leader = false;
                      completion = None;
                      mini =
                        {
                          state.mini with
                          Mini.input = "";
                          cursor = 0;
                          mode = Mini.Normal;
                          notice = "";
                        };
                    }
                  in
                  submit_text state ~delivery ~shell text
              | Mini.Enter
                when state.mini.Mini.input = "" && is_running state
                     && state.pending <> [] ->
                  (* empty Enter while running steers the first queued *)
                  let first = List.hd state.pending in
                  let state =
                    steer_pending { state with leader = false }
                      first.message_id
                  in
                  ( {
                      state with
                      mini =
                        {
                          state.mini with
                          Mini.notice = "steering queued prompt";
                        };
                    },
                    Queued Mini_service.Steer )
              | _ ->
                  let state = { state with leader = false } in
                  (* history recall restores the draft's mentions
                     (and the stash on the way back): sync the live
                     list in before the step, adopt it after *)
                  let mini =
                    { state.mini with Mini.draft_mentions = state.mentions }
                  in
                  let mini, action = Mini.step mini key in
                  let state =
                    { state with mini; mentions = mini.Mini.draft_mentions }
                  in
                  (match action with
                   | Mini.Continue ->
                       (refresh_completion state, Continue)
                   | Mini.Exit ->
                       let state, _ = close state in
                       (state, Exit)
                   | Mini.Submit text -> (state, Submit text)
                   | Mini.Shell_submit text -> (state, Shell_submit text)
                   | Mini.New_session -> (state, New_session)
                   | Mini.Compact -> (state, Compact)
                   | Mini.Memory args -> (state, Memory args)
                   | Mini.Fps args -> (state, Fps args)
                   | Mini.Settings ->
                       (!open_settings_panel state, Settings)
                   | Mini.Editor -> (state, Editor)
                   | Mini.Interrupt ->
                       if async then (state, Interrupt)
                       else
                         let state, _next = interrupt_turn state in
                         (state, Interrupt)
                   | Mini.Clear_screen -> (state, Clear_screen)
                   | Mini.Command_palette ->
                       (open_panel state Panel_command, Command_palette)
                   | Mini.Agent_cycle -> (state, Agent_cycle)
                   | Mini.Variant_cycle ->
                       (* variant.cycle ctrl+t *)
                       let catalog = !catalog_hook state.mini in
                       let variant =
                         Mini_service.cycle_variant
                           state.mini.Mini.variant catalog.variants
                       in
                       ( {
                           state with
                           mini = { state.mini with Mini.variant };
                         },
                         Variant_select variant )
                   | Mini.Status message -> (state, Status message)))))

(* --- synchronous run loop (mock transport in tests) --- *)

let default_ask _request =
  (Permission.Reject, Some Permission.permission_rejected_feedback)

(* Submit [text] and run turns until the queue drains. [on_frame]
   observes every intermediate state (each streamed event, blocker
   up/down) so a terminal loop can repaint the footer and append
   settled scrollback; tests capture frames to assert the streaming
   scrollback. Permission requests raised by the transport put the
   blocker footer up before [ask] answers. *)
let run ?(ask = default_ask) ?(on_frame = fun _ -> ())
    ?(on_settle = fun _ -> ()) state transport text =
  let state = ref state in
  let emit event =
    state := on_turn_event !state event;
    on_frame !state
  in
  let ask_with_footer request =
    state := request_permission !state request;
    on_frame !state;
    let reply = ask request in
    state :=
      record_permission_decision
        { !state with permission = None }
        request (fst reply) (snd reply);
    on_frame !state;
    reply
  in
  let rec run_prompt prompt =
    let request = request_of_prompt !state prompt in
    on_frame !state;
    match transport request emit ask_with_footer with
    | Ok () -> (
        let next_state, next, _error = finish_turn !state in
        state := next_state;
        on_frame !state;
        on_settle request.session;
        match next with Some prompt -> run_prompt prompt | None -> ())
    | Error message -> (
        let next_state, next, _error = fail_turn !state message in
        state := next_state;
        on_frame !state;
        on_settle request.session;
        match next with Some prompt -> run_prompt prompt | None -> ())
  in
  let submitted, action = submit_text !state text in
  state := submitted;
  (match (!state).queue.active with
   | Some prompt when is_running !state -> run_prompt prompt
   | _ -> ());
  (!state, action)

(* --- shell execution ---
   stdout and stderr are drained by concurrent reader threads:
   reading one to EOF before the other deadlocks once the child
   fills the unread pipe. The child runs in its own session /
   process group so interrupt kills the whole tree. *)
type shell_result = { output : string; exit_code : int }

let run_shell_command ~directory ?(register_kill = fun _ -> ())
    ?output_path command =
  let out_r, out_w = Unix.pipe ~cloexec:true () in
  let err_r, err_w = Unix.pipe ~cloexec:true () in
  (* Windows resolves like the shell tool (shell/select.ts):
     pwsh, then powershell (-NoLogo -NoProfile -NonInteractive
     -Command), then gitbash, COMSPEC/cmd.exe last.  Unix keeps
     the historical /bin/sh -c exactly. *)
  let shell, argv =
    if Platform.is_windows then
      let shell = Platform.Shell.environment ~compatible_only:true () in
      (shell, Array.of_list (shell :: Platform.Shell.args shell command))
    else ("/bin/sh", [| "/bin/sh"; "-c"; command |])
  in
  let devnull = Unix.openfile Platform.Process.devnull_path [ Unix.O_RDONLY ] 0 in
  (* The old fork child reported a chdir failure on stderr and
     ran the command anyway; Spawn ~cwd_optional keeps the
     run-anyway half and this parent-side access check keeps
     the message half (prepended to the stderr text below). *)
  let chdir_message =
    match Unix.access directory [ Unix.X_OK ] with
    | () -> ""
    | exception Unix.Unix_error (error, _, _) ->
        Unix.error_message error ^ "\n"
  in
  match
    Platform.Process.spawn ~setsid:true ~cwd:directory ~cwd_optional:true
      ~prog:shell ~argv
      ~stdin:devnull ~stdout:out_w ~stderr:err_w ()
  with
  | exception Unix.Unix_error (error, _, _) ->
      (* Windows CreateProcess failure folds into the Unix
         child-exit-127 shape, message on the output. *)
      Unix.close devnull;
      Unix.close out_w;
      Unix.close err_w;
      Unix.close out_r;
      Unix.close err_r;
      {
        output = chdir_message ^ Unix.error_message error ^ "\n";
        exit_code = 127;
      }
  | pid ->
      Unix.close devnull;
      Unix.close out_w;
      Unix.close err_w;
      let killed = ref false in
      register_kill (fun () ->
          if not !killed then begin
            killed := true;
            Platform.Process.kill_tree pid Platform.Process.Term;
            ignore
              (Thread.create
                 (fun () ->
                   Thread.delay 1.0;
                   Platform.Process.kill_tree pid Platform.Process.Kill)
                 ())
          end);
      (* Live tee: the TUI ShellMessage polls this file by
         shell ID while the command runs (ShellDisplay
         shell.output); the settled output below is unchanged. *)
      let tee =
        match output_path with
        | Some path -> (
            try
              Some
                ( open_out_gen
                    [ Open_wronly; Open_creat; Open_trunc; Open_binary ]
                    0o600 path,
                  Mutex.create () )
            with _ -> None)
        | None -> None
      in
      let read_all fd =
        let buf = Buffer.create 4096 in
        let chunk = Bytes.create 4096 in
        let rec go () =
          match Unix.read fd chunk 0 (Bytes.length chunk) with
          | 0 -> ()
          | got ->
              Buffer.add_subbytes buf chunk 0 got;
              (match tee with
               | Some (channel, mutex) ->
                   Mutex.lock mutex;
                   (try
                      output channel chunk 0 got;
                      flush channel
                    with _ -> ());
                   Mutex.unlock mutex
               | None -> ());
              go ()
          | exception Unix.Unix_error (Unix.EINTR, _, _) -> go ()
        in
        go ();
        Unix.close fd;
        Buffer.contents buf
      in
      let out_text = ref "" and err_text = ref "" in
      let out_thread =
        Thread.create (fun () -> out_text := read_all out_r) ()
      in
      let err_thread =
        Thread.create (fun () -> err_text := read_all err_r) ()
      in
      let rec wait () =
        match Unix.waitpid [] pid with
        | _, Unix.WEXITED code -> code
        | _, Unix.WSIGNALED signal -> 128 + signal
        | _, Unix.WSTOPPED signal -> 128 + signal
        | exception Unix.Unix_error (Unix.EINTR, _, _) -> wait ()
      in
      let exit_code = wait () in
      Thread.join out_thread;
      Thread.join err_thread;
      (match tee with
       | Some (channel, _) -> (try close_out channel with _ -> ())
       | None -> ());
      { output = !out_text ^ chdir_message ^ !err_text; exit_code }

(* --- async engine ---
   The turn (model stream or shell) runs on its own thread; the
   main thread keeps reading keys, so the footer stays editable
   while a turn runs: typing, steer/queue admits, esc interrupt,
   permission/form replies. Shared state is one immutable [state]
   swapped under a mutex; every swap bumps [seq] and reports
   (seq, snapshot) to [on_frame] outside the lock, so paint can
   drop out-of-order frames. Permission/form asks block the turn
   thread on a condition until the main thread's footer reply. *)

type shell_runner =
  register_kill:((unit -> unit) -> unit) -> state -> string -> shell_result

type permission_waiter = {
  p_request : Permission.request;
  p_reply : (Permission.reply * string option) option ref;
}

type form_waiter = {
  f_view : Form_present.view;
  f_outcome : Form_present.outcome option ref;
}

type engine = {
  mutex : Mutex.t;
  cond : Condition.t;
  mutable engine_state : state;
  mutable seq : int;
  transport : transport;
  shell : shell_runner;
  on_settle : Session.t -> unit;
  on_frame : int -> state -> unit;
  mutable thread_active : bool;
  mutable interrupt_requested : bool;
  mutable shell_kill : (unit -> unit) option;
  mutable permission_waiters : permission_waiter list;
  mutable form_waiters : form_waiter list;
  mutable events : action list;
  mutable closed : bool;
}

let default_shell_runner ~register_kill state command =
  run_shell_command
    ~directory:state.mini.Mini.session.Session.location.Session.directory
    ~register_kill command

let create_engine ?(on_frame = fun _ _ -> ()) ?(shell = default_shell_runner)
    ?(on_settle = fun _ -> ()) transport state =
  {
    mutex = Mutex.create ();
    cond = Condition.create ();
    engine_state = state;
    seq = 0;
    transport;
    shell;
    on_settle;
    on_frame;
    thread_active = false;
    interrupt_requested = false;
    shell_kill = None;
    permission_waiters = [];
    form_waiters = [];
    events = [];
    closed = false;
  }

let engine_snapshot engine =
  Mutex.lock engine.mutex;
  let snapshot = (engine.seq, engine.engine_state) in
  Mutex.unlock engine.mutex;
  snapshot

let engine_state engine = snd (engine_snapshot engine)

let engine_drain_events engine =
  Mutex.lock engine.mutex;
  let events = engine.events in
  engine.events <- [];
  Mutex.unlock engine.mutex;
  events

let engine_wait_idle engine ~timeout =
  let deadline = Unix.gettimeofday () +. timeout in
  let rec go () =
    Mutex.lock engine.mutex;
    let idle = not engine.thread_active in
    Mutex.unlock engine.mutex;
    if idle then true
    else if Unix.gettimeofday () >= deadline then false
    else begin
      Thread.delay 0.01;
      go ()
    end
  in
  go ()

(* Swap state under the lock, then paint the snapshot unlocked. *)
let engine_mutate engine f =
  Mutex.lock engine.mutex;
  let state, result = f engine.engine_state in
  engine.engine_state <- state;
  engine.seq <- engine.seq + 1;
  let seq = engine.seq in
  Mutex.unlock engine.mutex;
  engine.on_frame seq state;
  result

let engine_update engine f = engine_mutate engine (fun state -> (f state, ()))

let engine_tick engine =
  if is_running (engine_state engine) then
    engine_update engine tick

(* Cancel every blocked ask (interrupt / exit): permission
   rejects, forms cancel, the turn thread wakes and settles. *)
let cancel_waiters_locked engine =
  List.iter
    (fun waiter ->
      if !(waiter.p_reply) = None then begin
        waiter.p_reply :=
          Some (Permission.Reject, Some Permission.permission_rejected_feedback);
        engine.engine_state <-
          record_permission_decision ~decision_label:"cancel"
            engine.engine_state waiter.p_request Permission.Reject
            (Some Permission.permission_rejected_feedback)
      end)
    engine.permission_waiters;
  List.iter
    (fun waiter ->
      if !(waiter.f_outcome) = None then
        waiter.f_outcome := Some Form_present.Cancelled)
    engine.form_waiters;
  engine.permission_waiters <- [];
  engine.form_waiters <- [];
  Condition.broadcast engine.cond

let engine_interrupt engine =
  Mutex.lock engine.mutex;
  let running = is_running engine.engine_state in
  if running then engine.interrupt_requested <- true;
  let kill = engine.shell_kill in
  let session_id = Session.id engine.engine_state.mini.Mini.session in
  cancel_waiters_locked engine;
  engine.engine_state <-
    { engine.engine_state with permission = None; form_view = None; form_scroll = 0 };
  engine.seq <- engine.seq + 1;
  let seq = engine.seq and state = engine.engine_state in
  Mutex.unlock engine.mutex;
  if running then begin
    ignore (Session_execution.interrupt session_id);
    Option.iter (fun kill -> kill ()) kill
  end;
  engine.on_frame seq state;
  running

let engine_close engine =
  Mutex.lock engine.mutex;
  let already = engine.closed in
  engine.closed <- true;
  let kill = engine.shell_kill in
  cancel_waiters_locked engine;
  Mutex.unlock engine.mutex;
  if not already then Option.iter (fun kill -> kill ()) kill

let engine_ask engine request =
  Mutex.lock engine.mutex;
  if engine.closed then begin
    Mutex.unlock engine.mutex;
    (Permission.Reject, Some Permission.permission_rejected_feedback)
  end
  else begin
    let waiter = { p_request = request; p_reply = ref None } in
    let head = engine.permission_waiters = [] in
    engine.permission_waiters <- engine.permission_waiters @ [ waiter ];
    if head then
      engine.engine_state <- request_permission engine.engine_state request;
    engine.seq <- engine.seq + 1;
    let seq = engine.seq and state = engine.engine_state in
    Mutex.unlock engine.mutex;
    engine.on_frame seq state;
    Mutex.lock engine.mutex;
    while !(waiter.p_reply) = None do
      Condition.wait engine.cond engine.mutex
    done;
    let reply = Option.get !(waiter.p_reply) in
    Mutex.unlock engine.mutex;
    reply
  end

let engine_present_form engine ~session_id:_ ~title ~message ~fields ~timeout_ms =
  Mutex.lock engine.mutex;
  if engine.closed then begin
    Mutex.unlock engine.mutex;
    Some Form_present.Cancelled
  end
  else begin
    let waiter =
      {
        f_view =
          {
            (Form_present.create_view ~title ~fields) with
            Form_present.view_message = message;
          };
        f_outcome = ref None;
      }
    in
    let head = engine.form_waiters = [] in
    engine.form_waiters <- engine.form_waiters @ [ waiter ];
    if head then
      engine.engine_state <-
        { engine.engine_state with form_view = Some waiter.f_view; form_scroll = 0 };
    engine.seq <- engine.seq + 1;
    let seq = engine.seq and state = engine.engine_state in
    Mutex.unlock engine.mutex;
    engine.on_frame seq state;
    (match timeout_ms with
     | Some ms when ms > 0 ->
         ignore
           (Thread.create
              (fun () ->
                Thread.delay (float_of_int ms /. 1000.);
                Mutex.lock engine.mutex;
                if !(waiter.f_outcome) = None then begin
                  waiter.f_outcome := Some Form_present.Cancelled;
                  let was_head =
                    match engine.form_waiters with
                    | first :: _ -> first == waiter
                    | [] -> false
                  in
                  engine.form_waiters <-
                    List.filter (fun w -> w != waiter) engine.form_waiters;
                  if was_head then
                    engine.engine_state <-
                      {
                        engine.engine_state with
                        form_view =
                          (match engine.form_waiters with
                           | next :: _ -> Some next.f_view
                           | [] -> None);
                      };
                  engine.seq <- engine.seq + 1;
                  let seq = engine.seq and state = engine.engine_state in
                  Condition.broadcast engine.cond;
                  Mutex.unlock engine.mutex;
                  engine.on_frame seq state
                end
                else Mutex.unlock engine.mutex)
              ())
     | _ -> ());
    Mutex.lock engine.mutex;
    while !(waiter.f_outcome) = None do
      Condition.wait engine.cond engine.mutex
    done;
    let outcome = Option.get !(waiter.f_outcome) in
    Mutex.unlock engine.mutex;
    Some outcome
  end

let rec engine_run_loop engine (prompt : Mini_service.prompt) =
  let state = engine_state engine in
  let request = request_of_prompt state prompt in
  let emit event =
    engine_update engine (fun state -> on_turn_event state event)
  in
  let register_kill kill =
    Mutex.lock engine.mutex;
    engine.shell_kill <- Some kill;
    let interrupted = engine.interrupt_requested in
    Mutex.unlock engine.mutex;
    if interrupted then kill ()
  in
  let owned =
    if prompt.shell then false
    else Session_execution.begin_drain request.session_id
  in
  let result =
    try
      if prompt.shell then
        Ok (engine.shell ~register_kill state prompt.text)
      else
        match engine.transport request emit (engine_ask engine) with
        | Ok () -> Ok { output = ""; exit_code = 0 }
        | Error message -> Error message
    with exn -> Error (Printexc.to_string exn)
  in
  if owned then Session_execution.finish_drain request.session_id;
  Mutex.lock engine.mutex;
  let interrupted = engine.interrupt_requested in
  let state = engine.engine_state in
  let state =
    if prompt.shell then
      let output =
        match result with Ok shell -> shell.output | Error _ -> ""
      in
      let entries =
        if
          state.mini.Mini.options.Mini.shell_output_show
          && String.trim output <> ""
        then
          state.mini.Mini.entries
          @ [ { Mini.kind = Mini.System; text = String.trim output; detail = "" } ]
        else state.mini.Mini.entries
      in
      {
        state with
        mini =
          {
            state.mini with
            Mini.phase = Mini.Idle;
            status = "";
            interrupt_armed = false;
            entries;
          };
        queue = Mini_service.finish_active state.queue;
        turn = None;
        permission = None;
        started_at = None;
        last_error = None;
      }
    else if interrupted then settle state ~error:"Step interrupted" ()
    else
      match result with
      | Error message -> settle state ~error:message ()
      | Ok _ -> (
          match state.turn with
          | None -> state
          | Some turn -> (
              match Turn.complete turn with
              | Error message -> settle state ~error:message ()
              | Ok turn_result ->
                  let error =
                    if turn_result.Turn.finish.reason = Turn.Error then
                      Some
                        (Option.value turn_result.Turn.finish.detail
                           ~default:"The model returned an error.")
                    else None
                  in
                  settle state ?error ~tokens:turn_result.Turn.tokens
                    ?cost:
                      (Option.bind turn_result.Turn.usage (fun usage ->
                           usage.Turn.cost_usd))
                    ()))
  in
  let state, next, locals = promote_next_locals state in
  List.iter
    (fun text ->
      engine.events <-
        engine.events
        @ [
            (if Mini.is_compact_command text then Compact else New_session);
          ])
    locals;
  engine.shell_kill <- None;
  engine.interrupt_requested <- false;
  (match next with None -> engine.thread_active <- false | Some _ -> ());
  engine.engine_state <- state;
  engine.seq <- engine.seq + 1;
  let seq = engine.seq in
  Mutex.unlock engine.mutex;
  (* paint the settled frame first, then persist: a slow save
     must not freeze the completed answer *)
  engine.on_frame seq state;
  if not prompt.shell then engine.on_settle request.session;
  match next with
  | Some prompt -> engine_run_loop engine prompt
  | None -> ()

(* Start the turn thread for a Submit/Shell_submit action when
   no loop is running; a running loop promotes queued work
   itself after settle. *)
let engine_maybe_start engine action =
  match action with
  | Submit _ | Shell_submit _ ->
      Mutex.lock engine.mutex;
      let prompt =
        if engine.thread_active then None
        else
          match engine.engine_state.queue.active with
          | Some prompt ->
              engine.thread_active <- true;
              engine.interrupt_requested <- false;
              Some prompt
          | None -> None
      in
      Mutex.unlock engine.mutex;
      Option.iter
        (fun prompt ->
          ignore (Thread.create (engine_run_loop engine) prompt))
        prompt
  | _ -> ()

let engine_submit engine ?delivery ?(shell = false) text =
  let action =
    engine_mutate engine (fun state -> submit_text state ?delivery ~shell text)
  in
  engine_maybe_start engine action;
  action

let engine_step_key engine key =
  Mutex.lock engine.mutex;
  let width, height = Mini.terminal_size () in
  let state, action =
    step_key ~async:true ~width ~height engine.engine_state key
  in
  let state =
    match action with
    | Permission_reply reply -> (
        match engine.permission_waiters with
        | waiter :: rest ->
            waiter.p_reply := Some (reply.decision, reply.message);
            engine.permission_waiters <- rest;
            Condition.broadcast engine.cond;
            (match rest with
             | next :: _ -> request_permission state next.p_request
             | [] -> state)
        | [] -> state)
    | Form_outcome outcome -> (
        match engine.form_waiters with
        | waiter :: rest ->
            waiter.f_outcome := Some outcome;
            engine.form_waiters <- rest;
            Condition.broadcast engine.cond;
            (match rest with
             | next :: _ -> { state with form_view = Some next.f_view; form_scroll = 0 }
             | [] -> state)
        | [] -> state)
    | _ -> state
  in
  engine.engine_state <- state;
  engine.seq <- engine.seq + 1;
  let seq = engine.seq in
  Mutex.unlock engine.mutex;
  engine.on_frame seq state;
  (match action with
   | Interrupt -> ignore (engine_interrupt engine)
   | Exit -> engine_close engine
   | _ -> ());
  engine_maybe_start engine action;
  action

(* Adapt Runner_routing (catalog/auth resolution, package protocol
   routing + real streaming transport) to the mini transport shape.
   History is read from the session at call time, so the
   just-submitted user message and all
   settled turns are included, as the runner expects. *)
let transport_of_runner ~config ~agent ?(system = []) () : transport =
 fun request emit _ask ->
  let runner_request : Session_runner.request =
    {
      session_id = request.session_id;
      agent;
      model = request.model;
      step = 1;
      attempt = 1;
      last_step = false;
      system;
      history = Session.history request.session;
    }
  in
  match Runner_routing.stream ~on_event:emit config runner_request with
  | Ok _events -> Ok ()
  | Error error ->
      set_structured_error (Some (Message.normalize_error error.Session_runner.error));
      Error error.Session_runner.error.Message.message

(* Mini service wiring logic mirroring opencode's mini frontend
   transport layer. See docs/MINI.md. Original evidence (read as plain
   text only): packages/cli/src/mini.ts (runMini, resolveMiniTarget),
   packages/cli/src/session-target.ts (resolveSessionTarget),
   packages/tui/src/mini/runtime.queue.ts (prompt queue),
   permission.shared.ts / form.shared.ts (footer blockers),
   footer.command.tsx (agent/model/variant menus), footer.prompt.tsx
   (@ mention autocomplete), catalog.shared.ts, variant.shared.ts,
   session.shared.ts, session-data.ts and theme.ts (RunTheme mapping).
   Everything here is pure data/state so the terminal loop and the
   HTTP client can be wired on top without changing semantics. *)

(* cli-rs mini trims with Rust str::trim (Unicode
   Pattern_White_Space: U+0085/U+00A0/U+3000 count, U+FEFF
   does not), not ASCII-only String.trim: permission reject
   message (footers/permission.rs reply), panel query
   (footers/panel.rs match/count/grouped). *)
let trim = Form_present.rust_trim
let lower = String.lowercase_ascii

let take_last limit list =
  let len = List.length list in
  if len <= limit then list
  else List.filteri (fun i _ -> i >= len - limit) list

(* ---------- session target (continue / session / fork) ---------- *)

(* Subset of SessionInfo the mini target resolution reads. *)
type session_info = {
  id : string;
  title : string option;
  directory : string;
  parent_id : string option;
  archived : bool;
  agent : string option;
  model : Model_ref.t option;
  time_updated : int64;
}

type target = {
  (* [Some id] resumes (or forks) that session; [None] creates a new
     session, reusing [create_id] when the user named one that does
     not exist yet (session-target.ts passes id to session.create). *)
  session_id : string option;
  create_id : string option;
  fork_from : string option;
  resume : bool;
  directory : string;
  model : Model_ref.t option;
  agent : string option;
  title : string option;
}

(* session-target.ts selectSession + resolveSessionTarget, with the
   mini prepare step (mini.ts prepareTarget): requested agent wins,
   model is requested ?? selected session model. *)
let resolve_target ~sessions ~directory ?(continue_ = false) ?session_id
    ?(fork = false) ?model ?agent () =
  let find id = List.find_opt (fun (s : session_info) -> s.id = id) sessions in
  let of_selected (selected : session_info) =
    {
      session_id = Some selected.id;
      create_id = None;
      fork_from = (if fork then Some selected.id else None);
      resume = true;
      directory = selected.directory;
      model = (match model with Some _ -> model | None -> selected.model);
      agent = (match agent with Some _ -> agent | None -> selected.agent);
      title = selected.title;
    }
  in
  let create ?create_id () =
    {
      session_id = None;
      create_id;
      fork_from = None;
      resume = false;
      directory;
      model;
      agent;
      title = None;
    }
  in
  match session_id with
  | Some id -> (
      match find id with
      | Some selected -> Ok (of_selected selected)
      | None ->
          (* Explicit id not found: fork is an input error
             ("Session not found", mini.ts MiniInputError), otherwise
             a fresh session is created under that id. *)
          if fork then Error "Session not found"
          else Ok (create ~create_id:id ()))
  | None ->
      if not continue_ then Ok (create ())
      else
        (* latestSession: root, unarchived, same directory, newest
           first (list order desc, page limit 50 server-side). *)
        let candidates =
          List.filter
            (fun (s : session_info) ->
              s.parent_id = None && not s.archived
              && s.directory = directory)
            sessions
        in
        let sorted =
          List.sort
            (fun a b -> Int64.compare b.time_updated a.time_updated)
            candidates
        in
        match sorted with
        | selected :: _ -> Ok (of_selected selected)
        | [] -> Ok (create ())

(* ---------- replay / resume data ---------- *)

type replay_data = {
  first : bool;
  entries : Mini.entry list;
  history : string list;
  model : Model_ref.t option;
  variant : string option;
}

(* session.shared.ts resolveCurrentSession + sessionHistory (limit
   200) and the mini replay rule: newest replay-limit messages into
   scrollback, prompt history ring always built from user messages. *)
let replay_data ~options session =
  let model =
    match session.Session.model with
    | Some ref ->
        Some
          (Model_ref.make ~provider_id:ref.Message.providerID
             ~model_id:ref.Message.id ?variant:ref.Message.variant ())
    | None -> None
  in
  {
    first = Session.count session = 0;
    entries = Mini.replay_entries options session;
    history = Mini.prompt_history_of_session session;
    model;
    variant =
      (match model with Some ref -> ref.Model_ref.variant | None -> None);
  }

(* ---------- queued prompts (runtime.queue.ts) ---------- *)

type delivery = Queue | Steer

let delivery_to_string = function Queue -> "queue" | Steer -> "steer"

type prompt = {
  text : string;
  shell : bool;
  has_file : bool;
  (* Prompt file attachments (RunPrompt parts file entries),
     carried through queue/admit so promotion sends them once. *)
  files : Tui_input.file_chip list;
  mentions : Tui_input.mention list;
  delivery : delivery option;
  skill_command : bool;
  (* Durable admission identity (runtime.queue Admit): the user
     message is created at admit time in the original, so a
     promoted prompt keeps its admitted id + time.created instead
     of being re-stamped at promotion. *)
  message_id : string option;
  admitted_at : int64 option;
}

let prompt ?(shell = false) ?has_file ?(files = []) ?(mentions = [])
    ?delivery ?(skill_command = false) ?message_id ?admitted_at text =
  {
    text;
    shell;
    has_file =
      Option.value has_file ~default:(files <> [] || mentions <> []);
    files;
    mentions;
    delivery;
    skill_command;
    message_id;
    admitted_at;
  }

type queue_state = {
  active : prompt option;
  queued : prompt list; (* local FIFO, chronological *)
  closed : bool;
}

let empty_queue = { active = None; queued = []; closed = false }

type submit_decision =
  | Ignore (* closed, or empty without a file part *)
  | Close (* exit command *)
  | Admit of delivery (* durable server queue while a turn runs *)
  | Enqueue (* local FIFO *)

let is_local_command text =
  Mini.is_new_command text || Mini.is_compact_command text

(* runtime.queue.ts submit(): Enter admits with delivery=steer by
   default (leader+return queues); ordinary prompts during an
   ordinary active turn are admitted to the durable queue, unless
   they are shell/new/compact/skill or a local command is already
   queued ahead of them. *)
let submit_decision state prompt =
  if
    state.closed
    || (Fuzzy.trim_rust prompt.text = ""
        && (prompt.shell || not prompt.has_file))
  then Ignore
  else if (not prompt.shell) && Mini.is_exit_command prompt.text then Close
  else
    match state.active with
    | Some active
      when (not active.shell) && not prompt.shell
           && not prompt.skill_command
           && not (is_local_command prompt.text)
           && not
                (List.exists
                   (fun item ->
                     (not item.shell) && is_local_command item.text)
                   state.queued) ->
        Admit (Option.value prompt.delivery ~default:Steer)
    | _ -> Enqueue

let submit state prompt =
  match submit_decision state prompt with
  | Enqueue -> ({ state with queued = state.queued @ [ prompt ] }, Enqueue)
  | decision -> (state, decision)

(* Shell/new/compact/exit/settings cannot be queued behind a running
   turn (footer status wording from docs/MINI.md). *)
let can_queue prompt =
  (not prompt.shell)
  && not (is_local_command prompt.text)
  && not (Mini.is_exit_command prompt.text)
  && not (Mini.is_settings_command prompt.text)

let cannot_queue_status = "this prompt cannot be queued"

(* drain(): status emitted while a queued prompt starts. *)
let drain_status prompt =
  if (not prompt.shell) && Mini.is_new_command prompt.text then
    "starting new session"
  else if (not prompt.shell) && Mini.is_compact_command prompt.text then
    "compacting session"
  else "sending prompt"

let drain_next state =
  if state.closed then (state, None)
  else
    match state.queued with
    | [] -> (state, None)
    | next :: rest ->
        ( { state with queued = rest; active = Some next },
          Some (next, drain_status next) )

let finish_active state = { state with active = None }

(* close(): queue dropped; only a shell turn is aborted, an ordinary
   turn is detached (session.interrupt is not sent on exit). *)
let close_queue state =
  let abort_shell =
    match state.active with Some active -> active.shell | None -> false
  in
  ({ state with queued = []; closed = true }, abort_shell)

(* Durable queued prompts shown in the footer (footer.view.tsx):
   "N pending", steer/queue/cancel actions by message id. *)
type queued_prompt = {
  message_id : string;
  text : string;
  delivery : delivery;
  admitted_at : int64;
  files : Tui_input.file_chip list;
  mentions : Tui_input.mention list;
}

let pending_label queued =
  match queued with
  | [] -> None
  | _ -> Some (Printf.sprintf "%d pending" (List.length queued))

type queued_action = Steer_prompt | Queue_prompt | Cancel_prompt

let queued_action queued action message_id =
  match action with
  | Cancel_prompt ->
      List.filter (fun item -> item.message_id <> message_id) queued
  | Steer_prompt | Queue_prompt ->
      let delivery = if action = Steer_prompt then Steer else Queue in
      List.map
        (fun item ->
          if item.message_id = message_id then { item with delivery }
          else item)
        queued

let undo_queued_shell_status =
  "leave shell mode before undoing a queued prompt"

(* ---------- permission footer (permission.shared.ts) ---------- *)

type permission_stage = Permission | Always | Reject_stage

type permission_option =
  | Once
  | Always_option
  | Reject_option
  | Confirm
  | Cancel
  | View_option

type permission_state = {
  request_id : string;
  session_id : string;
  stage : permission_stage;
  selected : permission_option;
  message : string;
  submitting : bool;
  can_always : bool;
}

let permission_create (request : Permission.request) =
  {
    request_id = request.id;
    session_id = request.session_id;
    stage = Permission;
    selected = Once;
    message = "";
    submitting = false;
    can_always =
      (match request.save with Some (_ :: _) -> true | _ -> false);
  }

let permission_options = function
  | Permission -> [ Once; Always_option; Reject_option ]
  | Always -> [ Confirm; Cancel ]
  | Reject_stage -> []

(* footer.permission.tsx: Always only when save is non-empty. *)
let permission_options_of_state state =
  match state.stage with
  | Permission ->
      Once
      :: ((if state.can_always then [ Always_option ] else [])
         @ [ Reject_option ])
  | Always -> [ Confirm; Cancel ]
  | Reject_stage -> []

(* util/permission.ts permissionOptionLabel *)
let permission_label = function
  | Once -> "Allow once"
  | Always_option -> "Always allow"
  | Reject_option -> "Reject"
  | Confirm -> "Confirm"
  | Cancel -> "Cancel"
  | View_option -> "View"

(* util/permission.ts permissionAlwaysLines *)
let permission_always_lines ~action ~save =
  match save with
  | [ "*" ] ->
      [ Printf.sprintf "This will always allow %s for this project." action ]
  | _ ->
      "This will always allow the following patterns for this project."
      :: List.map (fun item -> "- " ^ item) save

let permission_shift state dir =
  let options = permission_options_of_state state in
  match options with
  | [] -> state
  | _ ->
      let rec index i = function
        | [] -> 0
        | option :: _ when option = state.selected -> i
        | _ :: rest -> index (i + 1) rest
      in
      let len = List.length options in
      let next = List.nth options ((index 0 options + dir + len) mod len) in
      { state with selected = next }

type permission_reply = {
  session_id : string;
  request_id : string;
  decision : Permission.reply;
  message : string option;
}

let make_reply (state : permission_state) decision message =
  {
    session_id = state.session_id;
    request_id = state.request_id;
    decision;
    message =
      (match message with
       | Some text when trim text <> "" -> Some (trim text)
       | _ -> None);
  }

(* permissionRun: always/reject first move to their confirm stages. *)
let permission_run state option =
  if state.submitting then (state, None)
  else
    match state.stage with
    | Permission -> (
        match option with
        | Always_option ->
            ({ state with stage = Always; selected = Confirm }, None)
        | Reject_option ->
            ({ state with stage = Reject_stage; selected = Reject_option }, None)
        | View_option -> (state, None)
        | _ -> (state, Some (make_reply state Permission.Once None)))
    | Always -> (
        match option with
        | Cancel ->
            ({ state with stage = Permission; selected = Always_option }, None)
        | _ -> (state, Some (make_reply state Permission.Always None)))
    | Reject_stage -> (state, None)

let permission_reject state =
  if state.submitting then None
  else Some (make_reply state Permission.Reject (Some state.message))

let permission_cancel state =
  { state with stage = Permission; selected = Reject_option }

let permission_escape state =
  match state.stage with
  | Always -> { state with stage = Permission; selected = Always_option }
  | _ -> { state with stage = Reject_stage; selected = Reject_option }

(* ---------- form footer (form.shared.ts + util/form.ts) ---------- *)

type form_value =
  | Str of string
  | Num of float
  | Bool of bool
  | Str_list of string list

type form_field_type =
  | F_string
  | F_number
  | F_integer
  | F_boolean
  | F_multiselect
  | F_external
  | F_unknown of string

type form_option = { value : string; label : string; description : string option }

type form_field = {
  key : string;
  title : string option;
  field_type : form_field_type;
  required : bool;
  default : form_value option;
  options : form_option list option;
  custom : bool;
  placeholder : string option;
  min_length : int option;
  max_length : int option;
  pattern : string option;
  format : string option; (* email|uri|date|date-time *)
  minimum : float option;
  maximum : float option;
  min_items : int option;
  max_items : int option;
  url : string option;
  conditional : bool;
}

let form_field ?title ?(required = false) ?default ?options ?(custom = false)
    ?placeholder ?min_length ?max_length ?pattern ?format ?minimum ?maximum
    ?min_items ?max_items ?url ?(conditional = false) ~key field_type =
  {
    key;
    title;
    field_type;
    required;
    default;
    options;
    custom;
    placeholder;
    min_length;
    max_length;
    pattern;
    format;
    minimum;
    maximum;
    min_items;
    max_items;
    url;
    conditional;
  }

type form = { id : string; session_id : string; fields : form_field list }

let form_label field =
  match field.title with
  | Some title -> title
  | None -> (
      match (field.field_type, field.url) with
      | F_external, Some url -> url
      | _ -> field.key)

let form_textual = function
  | None -> false
  | Some field -> (
      match field.field_type with
      | F_number | F_integer -> true
      | F_string -> field.options = None
      | _ -> false)

let form_custom = function
  | None -> false
  | Some field -> (
      match field.field_type with
      | F_string when field.options <> None -> field.custom
      | F_multiselect -> field.custom
      | _ -> false)

type form_row = { value : form_value; label : string; description : string option }

let form_rows = function
  | None -> []
  | Some field -> (
      match field.field_type with
      | F_boolean ->
          [
            { value = Bool true; label = "Yes"; description = None };
            { value = Bool false; label = "No"; description = None };
          ]
      | F_string | F_multiselect -> (
          match field.options with
          | None -> []
          | Some options ->
              List.map
                (fun (option : form_option) ->
                  {
                    value = Str option.value;
                    label = option.label;
                    description = option.description;
                  })
                options)
      | _ -> [])

let form_selected field value =
  match (field, value) with
  | None, _ | _, None | _, Some (Str_list _) -> 0
  | Some field, Some value ->
      let rows = form_rows (Some field) in
      let rec find i = function
        | [] -> None
        | row :: _ when row.value = value -> Some i
        | _ :: rest -> find (i + 1) rest
      in
      (match find 0 rows with
       | Some index -> index
       | None -> (
           match value with
           | Str _ when form_custom (Some field) -> List.length rows
           | _ -> 0))

type form_state = {
  form_id : string;
  field : int;
  answers : (string * form_value) list;
  custom_text : (string * string) list;
  selected : int;
  editing : bool;
  external_ready : string list;
  submitting : bool;
  error : string;
}

let assoc_set key value list =
  (key, value) :: List.filter (fun (k, _) -> k <> key) list

(* Object.fromEntries (formInitialValues, formAnswer): a
   repeated field key keeps its first position and takes the
   last value, and integer-like keys order numerically before
   string keys. *)
let form_from_entries entries =
  Model_preference.js_order
    (List.fold_left
       (fun acc (key, value) ->
         if List.mem_assoc key acc then
           List.map
             (fun (other, existing) ->
               if other = key then (other, value) else (other, existing))
             acc
         else acc @ [ (key, value) ])
       [] entries)

let form_create (form : form) =
  let answers =
    form_from_entries
      (List.filter_map
         (fun field ->
           (* ui/form.rs initial_values: external and unknown
              fields carry no initial answer *)
           if
             field.field_type = F_external
             || (match field.field_type with F_unknown _ -> true | _ -> false)
           then None
           else
             match field.default with
             | Some value -> Some (field.key, value)
             | None -> None)
         form.fields)
  in
  let custom_text =
    form_from_entries
      (List.filter_map
         (fun field ->
           match
             (field.field_type, field.options, field.custom, field.default)
           with
           | F_string, Some options, true, Some (Str value)
             when not
                    (List.exists
                       (fun (o : form_option) -> o.value = value)
                       options) ->
               Some (field.key, value)
           | _ -> None)
         form.fields)
  in
  let first = match form.fields with field :: _ -> Some field | [] -> None in
  {
    form_id = form.id;
    field = 0;
    answers;
    custom_text;
    selected =
      form_selected first
        (match first with
         | Some field -> List.assoc_opt field.key answers
         | None -> None);
    editing = form_textual first;
    external_ready = [];
    submitting = false;
    error = "";
  }

let form_sync state form =
  if state.form_id = form.id then state else form_create form

(* formUnsupported: exact mini wording. *)
let form_unsupported (form : form) =
  if form.fields = [] then Some "This form has no supported fields."
  else
    List.find_map
      (fun field ->
        (* mini footers/form.rs unsupported: per field, unknown
           type first, then when, then a string pattern *)
        match field.field_type with
        | F_unknown "" -> Some "This form uses an unknown field."
        | F_unknown name ->
            Some (Printf.sprintf "Field type %s is not supported in Mini yet." name)
        | _ ->
            if field.conditional then
              Some "Conditional forms are not supported in Mini yet."
            else if field.field_type = F_string && field.pattern <> None then
              Some "Pattern-constrained forms are not supported in Mini yet."
            else None)
      form.fields

let form_current form state =
  if state.field < 0 then None else List.nth_opt form.fields state.field
let form_confirm form state = state.field >= List.length form.fields

let form_single form =
  match form.fields with
  | [ field ] -> (
      match field.field_type with
      | F_boolean | F_number | F_integer | F_external | F_string -> true
      | _ -> false)
  | _ -> false

let form_placeholder = function
  | Some field when field.field_type = F_string ->
      Option.value field.placeholder ~default:"Type your answer"
  | _ -> "Enter a number"

let form_move state form dir =
  let field = form_current form state in
  let total =
    List.length (form_rows field) + if form_custom field then 1 else 0
  in
  if total = 0 then state
  else
    {
      state with
      selected = ((state.selected + dir) mod total + total) mod total;
      error = "";
    }

let form_set_field state form index =
  let bounded = max 0 (min (List.length form.fields) index) in
  let field = List.nth_opt form.fields bounded in
  {
    state with
    field = bounded;
    selected =
      form_selected field
        (match field with
         | Some field -> List.assoc_opt field.key state.answers
         | None -> None);
    editing = form_textual field;
    error = "";
  }

let toggle_multiselect current value =
  let values = match current with Some (Str_list values) -> values | _ -> [] in
  (* util/form.ts formToggleMultiselect: toSpliced(index, 1)
     removes the first occurrence only, so a duplicated default
     keeps its other copy *)
  let rec remove_first = function
    | [] -> []
    | v :: rest -> if v = value then rest else v :: remove_first rest
  in
  if List.mem value values then remove_first values else values @ [ value ]

(* util/form.ts formSetMultiselectCustom: replace the previous
   custom value (first occurrence only; an empty/absent previous
   removes nothing) with [next], never duplicating it; an empty
   [next] just removes the previous custom value. *)
let set_multiselect_custom current previous next =
  let values = match current with Some (Str_list values) -> values | _ -> [] in
  let rec remove_first target = function
    | [] -> []
    | v :: rest -> if v = target then rest else v :: remove_first target rest
  in
  let values =
    match previous with
    | Some previous when previous <> "" -> remove_first previous values
    | _ -> values
  in
  if next <> "" && not (List.mem next values) then values @ [ next ]
  else values

let form_pick state form =
  match form_current form state with
  | None -> state
  | Some field
    when field.field_type = F_external || form_textual (Some field) ->
      state
  | Some field ->
      let rows = form_rows (Some field) in
      if state.selected = List.length rows && form_custom (Some field) then
        { state with editing = true; error = "" }
      else
        (match
           (if state.selected < 0 then None
            else List.nth_opt rows state.selected)
         with
         | None -> state
         | Some row -> (
             match field.field_type with
             | F_multiselect ->
                 let value =
                   match row.value with Str value -> value | _ -> ""
                 in
                 {
                   state with
                   answers =
                     assoc_set field.key
                       (Str_list
                          (toggle_multiselect
                             (List.assoc_opt field.key state.answers)
                             value))
                       state.answers;
                   error = "";
                 }
             | _ ->
                 let next =
                   {
                     state with
                     answers = assoc_set field.key row.value state.answers;
                     error = "";
                   }
                 in
                 form_set_field next form
                   (if form_single form then state.field else state.field + 1)))

(* util/form.ts formValidateValue, wording and check order
   verbatim, over the full constraint set (mini re-exports it
   from form.shared.ts, so the mini footer validates exactly
   like the session form). *)
let form_validate_value field value =
  match value with
  | None -> if field.required then Some "Answer required" else None
  | Some value ->
      if field.required && (value = Str "" || value = Str_list []) then
        Some
          (if field.field_type = F_multiselect then
             "Select at least one option"
           else "Answer required")
      else
        (match (field.field_type, value) with
         | F_string, Str text ->
             if
               match field.min_length with
               | Some min -> Auth_login.utf16_length text < min
               | None -> false
             then
               Some
                 (Printf.sprintf "Must be at least %d characters"
                    (Option.get field.min_length))
             else if
               match field.max_length with
               | Some max -> Auth_login.utf16_length text > max
               | None -> false
             then
               Some
                 (Printf.sprintf "Must be at most %d characters"
                    (Option.get field.max_length))
             else if
               match field.pattern with
               | Some pattern ->
                   Auth_login.form_pattern_match pattern text <> Some true
               | None -> false
             then
               let pattern = Option.get field.pattern in
               Some
                 (match Auth_login.form_pattern_match pattern text with
                  | None -> "Invalid pattern: " ^ pattern
                  | _ -> "Must match pattern: " ^ pattern)
             else if
               field.format = Some "email"
               && not (Auth_login.valid_email text)
             then Some "Expected an email address"
             else if
               field.format = Some "uri"
               && Auth_login.form_url_error text <> None
             then Auth_login.form_url_error text
             else if
               field.format = Some "date"
               && not (Auth_login.valid_date text)
             then Some "Expected a date (YYYY-MM-DD)"
             else if
               field.format = Some "date-time"
               && not (Auth_login.form_valid_date_time text)
             then Some "Expected a date and time"
             else if
               (* field.options is truthy even when empty, so an
                  empty option list rejects every answer *)
               match field.options with
               | Some options when not field.custom ->
                   not
                     (List.exists
                        (fun (o : form_option) -> o.value = text)
                        options)
               | _ -> false
             then Some "Select an available option"
             else None
         | F_string, _ -> Some "Expected text"
         | (F_number | F_integer), Num number ->
             if not (Float.is_finite number) then Some "Expected a number"
             else if
               field.field_type = F_integer
               && not (Float.is_integer number)
             then Some "Expected an integer"
             else if
               match field.minimum with
               | Some minimum -> number < minimum
               | None -> false
             then
               Some
                 ("Must be at least "
                 ^ Json.js_number_text (Option.get field.minimum))
             else if
               match field.maximum with
               | Some maximum -> number > maximum
               | None -> false
             then
               Some
                 ("Must be at most "
                 ^ Json.js_number_text (Option.get field.maximum))
             else None
         | (F_number | F_integer), _ -> Some "Expected a number"
         | F_boolean, Bool _ -> None
         | F_boolean, _ -> Some "Expected yes or no"
         | F_multiselect, Str_list values ->
             if
               match field.min_items with
               | Some min -> List.length values < min
               | None -> false
             then
               Some
                 (Printf.sprintf "Select at least %d"
                    (Option.get field.min_items))
             else if
               match field.max_items with
               | Some max -> List.length values > max
               | None -> false
             then
               Some
                 (Printf.sprintf "Select at most %d"
                    (Option.get field.max_items))
             else if
               (not field.custom)
               && (match field.options with
                   | Some options ->
                       List.exists
                         (fun item ->
                           not
                             (List.exists
                                (fun (o : form_option) -> o.value = item)
                                options))
                         values
                   | None -> false)
             then Some "Select only available options"
             else None
         | F_multiselect, _ -> Some "Expected selections"
         | _ -> None)

let form_validate form state =
  match form_unsupported form with
  | Some _ as unsupported -> unsupported
  | None ->
      List.find_map
        (fun field ->
          if field.field_type = F_external then
            if List.assoc_opt field.key state.answers = Some (Bool true) then
              None
            else Some ("Acknowledge " ^ form_label field)
          else
            match
              form_validate_value field (List.assoc_opt field.key state.answers)
            with
            | Some invalid -> Some (form_label field ^ ": " ^ invalid)
            | None -> None)
        form.fields

let form_answer form state =
  if form_validate form state <> None then None
  else
    Some
      (form_from_entries
         (List.filter_map
            (fun field ->
              match List.assoc_opt field.key state.answers with
              | Some value -> Some (field.key, value)
              | None -> None)
            form.fields))

type form_reply = {
  session_id : string;
  form_id : string;
  answer : (string * form_value) list;
}

let form_reply form state =
  match form_answer form state with
  | None -> None
  | Some answer ->
      Some { session_id = form.session_id; form_id = form.id; answer }

let form_commit_input state form text =
  match form_current form state with
  | None -> state
  | Some field
    when field.field_type = F_external || field.field_type = F_boolean ->
      state
  | Some field ->
      (* cli-rs mini footers/form.rs commit: Rust str::trim, and a
         number parse failure is NaN (validated to "Expected a
         number"), never a cleared answer *)
      let input = Form_present.rust_trim text in
      if field.field_type = F_multiselect then
        (* form.shared.ts formCommitInput: custom text replaces
           the previous custom entry (formSetMultiselectCustom),
           it does not toggle it *)
        let values =
          set_multiselect_custom
            (List.assoc_opt field.key state.answers)
            (List.assoc_opt field.key state.custom_text)
            input
        in
        (match form_validate_value field (Some (Str_list values)) with
         | Some invalid -> { state with error = invalid; submitting = false }
         | None ->
             {
               state with
               answers = assoc_set field.key (Str_list values) state.answers;
               custom_text = assoc_set field.key input state.custom_text;
               editing = false;
               error = "";
             })
      else
        let value =
          if input = "" then None
          else
            match field.field_type with
            | F_number | F_integer ->
                Some
                  (Num
                     (Option.value (Form_present.parse_rust_float input)
                        ~default:Float.nan))
            | _ -> Some (Str input)
        in
        (match form_validate_value field value with
         | Some invalid -> { state with error = invalid; submitting = false }
         | None ->
             {
               state with
               answers =
                 (match value with
                  | Some value -> assoc_set field.key value state.answers
                  | None ->
                      List.filter (fun (k, _) -> k <> field.key) state.answers);
               custom_text = assoc_set field.key input state.custom_text;
               editing = false;
               error = "";
             })

let form_acknowledge state form =
  match form_current form state with
  | Some field
    when field.field_type = F_external
         && List.mem field.key state.external_ready ->
      let next =
        {
          state with
          answers = assoc_set field.key (Bool true) state.answers;
          error = "";
        }
      in
      form_set_field next form
        (if form_single form then state.field else state.field + 1)
  | _ -> state

(* session-data.ts pickBlockerView / blockerStatus: permission wins
   over form, both replace the prompt footer. *)
type footer_view =
  | Prompt_view
  | Permission_view of permission_state
  | Form_view of form_state

let pick_blocker_view ?permission ?form () =
  match (permission, form) with
  | Some state, _ -> Permission_view state
  | None, Some state -> Form_view state
  | None, None -> Prompt_view

let blocker_status = function
  | Permission_view _ -> "awaiting permission"
  | Form_view _ -> "awaiting form"
  | Prompt_view -> ""

(* ---------- model / agent / variant menus ---------- *)

(* footer.menu.tsx footerTone *)
type footer_tone = Tone_selection | Tone_running | Tone_error | Tone_success

type menu_item = {
  display : string;
  description : string option;
  category : string;
  footer : string option;
  footer_tone : footer_tone option;
  current : bool;
  keywords : string;
  value : string;
}

let menu_item ?description ?(category = "") ?footer ?footer_tone
    ?(current = false) ?(keywords = "") ~display ~value () =
  {
    display;
    description;
    category;
    footer;
    footer_tone;
    current;
    keywords;
    value;
  }

(* footer.command.tsx RunAgentSelectBody: primary/all, not hidden,
   display is the agent id, current footer. *)
let agent_menu ~current agents =
  List.filter_map
    (fun (agent : Agent.info) ->
      if agent.mode = Agent.Subagent || agent.hidden then None
      else
        Some
          (menu_item ~display:agent.id ~value:agent.id
             ?description:agent.description
             ?footer:(if current = Some agent.id then Some "current" else None)
             ~footer_tone:Tone_selection ~current:(current = Some agent.id)
             ~keywords:
               (agent.id ^ " " ^ agent.name ^ " "
               ^ Option.value agent.description ~default:"")
             ()))
    agents

type catalog_model = {
  id : string;
  name : string;
  cost_input : float option;
  status : string;
  variants : string list;
}

type catalog_provider = {
  id : string;
  name : string;
  models : catalog_model list;
}

(* catalog.shared.ts runProviders grouping is the caller's job; the
   menu (RunModelSelectBody) drops deprecated models, sorts the
   opencode provider first then provider name then model display,
   footer is current / Free (opencode zero-cost) / model id. *)
let model_menu ~current providers =
  let entries =
    List.concat_map
      (fun (provider : catalog_provider) ->
        List.filter_map
          (fun (model : catalog_model) ->
            if model.status = "deprecated" then None
            else
              let is_current =
                match current with
                | Some (ref : Model_ref.t) ->
                    ref.provider_id = provider.id && ref.model_id = model.id
                | None -> false
              in
              let footer =
                if is_current then Some "current"
                else if model.cost_input = Some 0. && provider.id = "opencode"
                then Some "Free"
                else if model.name <> model.id then Some model.id
                else None
              in
              Some
                ( provider,
                  menu_item ~display:model.name
                    ~value:(provider.id ^ "/" ^ model.id)
                    ~category:provider.name ?footer
                    ?footer_tone:
                      (if is_current then Some Tone_selection else None)
                    ~current:is_current
                    ~keywords:
                      (provider.id ^ " " ^ provider.name ^ " " ^ model.id
                     ^ " " ^ model.name ^ " "
                      ^ Option.value footer ~default:"")
                    () ))
          provider.models)
      providers
  in
  List.sort
    (fun ((a : catalog_provider), (x : menu_item))
         ((b : catalog_provider), (y : menu_item)) ->
      let rank (p : catalog_provider) = if p.id = "opencode" then 0 else 1 in
      match compare (rank a) (rank b) with
      | 0 -> (
          (* footer.command.tsx RunModelSelectBody sort:
             providerName.localeCompare, then
             display.localeCompare -- ICU order, not byte
             order, so "apple" precedes "Zebra" at both
             levels (the slashOptions order par473 fixed) *)
          match Fuzzy.locale_compare a.name b.name with
          | 0 -> Fuzzy.locale_compare x.display y.display
          | other -> other)
      | other -> other)
    entries
  |> List.map snd

let model_menu_empty ~loaded =
  if loaded then "No results found" else "Models loading"

(* RunVariantSelectBody: Default row first, then named variants. *)
let variant_menu ~current variants =
  menu_item ~display:"Default" ~value:""
    ?footer:(if current = None then Some "current" else None)
    ~footer_tone:Tone_selection ~current:(current = None)
    ~keywords:"default" ()
  :: List.map
       (fun variant ->
         menu_item ~display:variant ~value:variant
           ?footer:(if current = Some variant then Some "current" else None)
           ~footer_tone:Tone_selection ~current:(current = Some variant)
           ~keywords:variant ())
       variants

(* model-preference.ts normalize/cycle + variant.shared.ts resolve:
   CLI flag wins; session then saved, dropped when not offered. *)
let normalize_variant = function Some "default" -> None | other -> other

let cycle_variant current variants =
  let named = List.filter (fun variant -> variant <> "default") variants in
  match named with
  | [] -> None
  | first :: _ -> (
      match normalize_variant current with
      | None -> Some first
      | Some value ->
          let rec next = function
            | [] -> None
            | [ last ] when last = value -> None
            | item :: (following :: _ as rest) ->
                if item = value then Some following else next rest
            | _ -> None
          in
          next named)

let resolve_variant ~input ~session ~saved ~variants =
  match input with
  | Some _ -> normalize_variant input
  | None ->
      let fit value =
        (* variant.shared.ts fitVariant: the normalized value is
           tested for truthiness, so an empty session/saved
           variant never fits (unlike a CLI input, which passes
           through normalizeModelVariant alone) *)
        match normalize_variant value with
        | Some value
          when value <> "" && (variants = [] || List.mem value variants) ->
            Some value
        | _ -> None
      in
      (match fit session with Some _ as found -> found | None -> fit saved)

(* variant.shared.ts formatModelLabel: "model · provider · variant",
   names fall back to ids. *)
let format_model_label ~providers (ref : Model_ref.t) variant =
  let provider =
    List.find_opt (fun (p : catalog_provider) -> p.id = ref.provider_id) providers
  in
  let provider_name =
    match provider with Some p -> p.name | None -> ref.provider_id
  in
  let model_name =
    match provider with
    | Some p -> (
        match List.find_opt (fun (m : catalog_model) -> m.id = ref.model_id) p.models with
        | Some model -> model.name
        | None -> ref.model_id)
    | None -> ref.model_id
  in
  model_name ^ " · " ^ provider_name
  ^ match variant with
    (* variant.shared.ts: variant ? " · variant" -- empty is falsy *)
    | Some variant when variant <> "" -> " · " ^ variant
    | _ -> ""

(* footer.menu.tsx menu state: 8 rows, selection clamps (no wrap). *)
let footer_menu_rows = 8
let footer_compact_width = 40

type menu_state = { selected : int; offset : int; limit : int }

let menu_create ?(limit = footer_menu_rows) () =
  { selected = 0; offset = 0; limit = max 1 limit }

(* ui/select-controller.ts reconcileSelection/revealSelectionOffset:
   selection clamps into count, offset reveals it with the window
   capped at count-limit. *)
let menu_reconcile state count =
  let selected =
    if count <= 0 then 0 else max 0 (min (count - 1) state.selected)
  in
  let max_offset = max 0 (count - state.limit) in
  let offset =
    if selected < state.offset then min max_offset selected
    else if selected >= state.offset + state.limit then
      min max_offset (selected - state.limit + 1)
    else max 0 (min max_offset state.offset)
  in
  { state with selected; offset }

(* moveSelection clamp + moveSelectionOffset: a margin of up to two
   rows is kept between the selection and the window edge. *)
let menu_move state count dir =
  if count <= 0 then menu_reconcile state 0
  else
    let selected =
      max 0 (min (count - 1) (state.selected + if dir < 0 then -1 else 1))
    in
    let max_offset = max 0 (count - state.limit) in
    let margin = max 0 (min 2 ((state.limit - 1) / 2)) in
    let offset =
      if dir < 0 && selected < state.offset + margin then
        max 0 (min max_offset (selected - margin))
      else if dir > 0 && selected > state.offset + state.limit - margin - 1
      then min max_offset (selected - state.limit + margin + 1)
      else max 0 (min max_offset state.offset)
    in
    { state with selected; offset }

(* createFooterMenuState.reveal (panel page/home/end/isCurrent) *)
let menu_reveal state count index =
  menu_reconcile { state with selected = index } count

let menu_rows state count = max 1 (min state.limit count)

let menu_visible state items =
  items
  |> List.filteri (fun i _ -> i >= state.offset && i < state.offset + state.limit)

(* ---------- @file completion (footer.prompt.tsx) ---------- *)

(* prompt/display.ts mentionTriggerIndex: last @ before the cursor,
   preceded by start/whitespace, query contains no whitespace.
   The \s set is the JS one (NBSP/U+3000/U+FEFF count, NEL does
   not), as in Tui_input.mention_trigger. *)
let mention_query text cursor =
  let before = String.sub text 0 (min cursor (String.length text)) in
  let rec last_at i =
    if i < 0 then None
    else if before.[i] = '@' then Some i
    else last_at (i - 1)
  in
  match last_at (String.length before - 1) with
  | None -> None
  | Some index ->
      let query = String.sub before index (String.length before - index) in
      if
        Tui_input.before_is_whitespace before index
        && not (Tui_input.has_whitespace query)
      then Some (index, String.sub query 1 (String.length query - 1))
      else None

type mention_kind = Mention_agent | Mention_file | Mention_reference

type mention_candidate = {
  kind : mention_kind;
  display : string;
  value : string;
  description : string option;
  directory : bool;
  mime : string option;
  (* reference root path (file part url); files resolve [value]
     against the session directory at select time *)
  path : string option;
}

(* Agents: not hidden, mode is not primary (subagents are mentionable);
   display "@name", value is the agent id. *)
let agent_mentions agents =
  List.filter_map
    (fun (agent : Agent.info) ->
      if agent.hidden || agent.mode = Agent.Primary then None
      else
        Some
          {
            kind = Mention_agent;
            display = "@" ^ agent.name;
            value = agent.id;
            (* footer.prompt.tsx agents carry no description *)
            description = None;
            directory = false;
            mime = None;
            path = None;
          })
    agents

(* Files come from findFiles(query) server-side; a trailing slash is
   a directory (mime application/x-directory, else text/plain). *)
let file_mentions files =
  List.map
    (fun path ->
      let directory =
        String.length path > 0 && path.[String.length path - 1] = '/'
      in
      {
        kind = Mention_file;
        display = "@" ^ path;
        value = path;
        description = None;
        directory;
        mime =
          Some (if directory then "application/x-directory" else "text/plain");
        path = None;
      })
    files

type reference = {
  name : string;
  description : string option;
  source : string;
  path : string;
}

let reference_mentions references =
  List.map
    (fun (reference : reference) ->
      {
        kind = Mention_reference;
        display = "@" ^ reference.name;
        value = reference.name;
        description =
          Some (Option.value reference.description ~default:reference.source);
        (* footer.prompt.tsx references: directory flag is unset
           (tab selects, never expands) *)
        directory = false;
        mime = Some "application/x-directory";
        path = Some reference.path;
      })
    references

(* mentionOptions order is agents, files, references. With a query,
   agents/references are fuzzy-filtered on the query with its
   #line-range stripped (footer.prompt.tsx options memo:
   stripFileLineRange(query) feeds both fuzzysort.go calls), while
   files are already the findFiles result for that query and stay
   unfiltered. *)
let fuzzy_match query text = Option.is_some (Fuzzy.single_score query text)

(* mini/footer.prompt.tsx: agents and references each fuzzysort.go
   over value/display/description, files stay in findFiles order. *)
let fuzzy_rank query items =
  let arr = Array.of_list items in
  Fuzzy.go
    ~keys:(fun item -> [ Some item.value; Some item.display; item.description ])
    ~score_fn:(fun _scores combined _index -> combined)
    query items
  |> List.map (fun i -> arr.(i))

let mention_candidates ~query ~agents ~files ~references =
  let agent_items = agent_mentions agents in
  let file_items = file_mentions files in
  let reference_items = reference_mentions references in
  if query = "" then agent_items @ file_items @ reference_items
  else
    let search = Tui_util.strip_file_line_range query in
    fuzzy_rank search agent_items @ file_items
    @ fuzzy_rank search reference_items

(* Selecting a candidate replaces the @query span with @value. *)
let apply_mention text cursor candidate =
  match mention_query text cursor with
  | None -> (text, cursor)
  | Some (index, _) ->
      let inserted = "@" ^ candidate.value in
      let after =
        String.sub text cursor (String.length text - cursor)
      in
      ( String.sub text 0 index ^ inserted ^ after,
        index + String.length inserted )

(* ---------- slash completion (footer.prompt.tsx slashOptions) ---------- *)

type slash_command = {
  name : string;
  description : string option;
  source : string option;
}

type completion_option =
  | Mention_option of mention_candidate
  | Slash_option of {
      name : string;
      display : string;
      description : string option;
      action : [ `Editor | `Settings ] option;
    }

let completion_display = function
  | Mention_option candidate -> candidate.display
  | Slash_option { display; _ } -> display

let completion_description = function
  | Mention_option candidate -> candidate.description
  | Slash_option { description; _ } -> description

(* prompt/display.ts slashTriggerIndex: scan slashes from the end;
   the first whose preceding char is start/whitespace decides, and
   a query holding whitespace or another slash hides the menu.
   Byte offsets (the caller converts the codepoint cursor). *)
let slash_query text cursor =
  let before = String.sub text 0 (min cursor (String.length text)) in
  let rec find index =
    if index < 0 then None
    else if before.[index] <> '/' then find (index - 1)
    else if not (Tui_input.before_is_whitespace before index) then
      find (index - 1)
    else
      let query =
        String.sub before index (String.length before - index)
      in
      if
        Tui_input.has_whitespace query
        || String.contains
             (String.sub query 1 (String.length query - 1))
             '/'
      then None
      else Some (index, String.sub query 1 (String.length query - 1))
  in
  find (String.length before - 1)

(* slashOptions: server commands (minus the builtins they would
   shadow, mcp source suffixed in the display) plus the builtins,
   sorted by display with localeCompare (footer.prompt.tsx
   .sort((a, b) => a.display.localeCompare(b.display)): case and
   punctuation order by ICU, not byte order, so "/apple" precedes
   "/Zebra" and "/a-b" precedes "/ab"). [None] commands = catalog
   not loaded yet: builtins only, and a typed slash submit waits
   with "loading commands". *)
let slash_options commands =
  let builtin name description action =
    Slash_option
      { name; display = "/" ^ name; description = Some description; action }
  in
  let builtins =
    [
      builtin "editor" "compose in your external editor" (Some `Editor);
      builtin "settings" "configure Mini transcript output"
        (Some `Settings);
      builtin "new" "start a new session" None;
      builtin "compact" "compact older session context to free space" None;
    ]
    @ List.map
        (fun name -> builtin name "close OpenCode" None)
        [ "exit"; "quit"; "q" ]
  in
  let hidden =
    List.map
      (function Slash_option { name; _ } -> name | Mention_option _ -> "")
      builtins
  in
  let server =
    Option.value commands ~default:[]
    |> List.filter (fun command -> not (List.mem command.name hidden))
    |> List.map (fun command ->
           Slash_option
             {
               name = command.name;
               display =
                 "/" ^ command.name
                 ^ if command.source = Some "mcp" then ":mcp" else "";
               description = command.description;
               action = None;
             })
  in
  List.sort
    (fun a b ->
      Fuzzy.locale_compare (completion_display a) (completion_display b))
    (server @ builtins)

(* options memo, slash mode: fuzzysort over name (trimEnd) /
   display / description with the #line-range stripped from the
   query; no limit, threshold 0. *)
let slash_candidates ~query commands =
  let all = slash_options commands in
  if query = "" then all
  else
    let search = Tui_util.strip_file_line_range query in
    let arr = Array.of_list all in
    Fuzzy.go
      ~keys:(fun option ->
        [
          Some
            (match option with
             | Slash_option { name; _ } -> Tui_input.trim_end name
             | Mention_option candidate -> candidate.value);
          Some (completion_display option);
          completion_description option;
        ])
      ~score_fn:(fun _scores combined _index -> combined)
      search all
    |> List.map (fun i -> arr.(i))

(* files memo: a file display is the shortest @path suffix that
   fits the menu width.  For a directory, parts.slice(0, -1) only
   limits how many suffixes there are; each suffix still joins the
   full parts from its index, trailing empty segment included, so
   a directory display keeps its trailing slash ("@src/",
   "@components/") and that slash counts toward the width. *)
let file_display ~width candidate =
  let parts = String.split_on_char '/' candidate.value in
  let count =
    if candidate.directory then List.length parts - 1 else List.length parts
  in
  let rec drop n = function
    | [] -> []
    | _ :: rest when n > 0 -> drop (n - 1) rest
    | all -> all
  in
  let paths =
    List.init (max 0 count) (fun index ->
        "@" ^ String.concat "/" (drop index parts))
  in
  match
    List.find_opt (fun path -> Tui_util.string_width path <= width) paths
  with
  | Some path -> path
  | None -> (
      match List.rev paths with
      | last :: _ -> last
      | [] -> candidate.display)

let mention_options ~width ~query ~agents ~files ~references =
  let candidates = mention_candidates ~query ~agents ~files ~references in
  List.map
    (fun candidate ->
      let candidate =
        match candidate.kind with
        | Mention_file ->
            { candidate with display = file_display ~width candidate }
        | _ -> candidate
      in
      Mention_option candidate)
    candidates

(* footer.prompt.tsx footerPromptLayout: padding rows when the
   terminal is tall enough, the menu takes what the textarea
   leaves (at least one row while options show). Returns
   (padding, textarea_rows, menu_rows). *)
let footer_prompt_layout ~height ~lines ~options ~status_rows =
  let padding = if height >= Mini.textarea_max_rows + footer_menu_rows + 4 then 1 else 0 in
  let available = max 1 (height - 1 - status_rows - (padding * 2)) in
  let textarea =
    max 1
      (min Mini.textarea_max_rows (available - if options > 0 then 1 else 0))
  in
  let rows = min textarea (max 1 lines) in
  let menu =
    if options > 0 then
      max 1 (min footer_menu_rows (min options (available - rows)))
    else 0
  in
  (padding, textarea, menu)

(* ---------- command palette panels (footer.command.tsx) ---------- *)

let panel_list_rows = 10
let panel_frame_rows = 6
let subagent_list_rows = 12

(* footerPanelLayout: compact below limit+frame available rows *)
let panel_layout ~height ?(limit = panel_list_rows) () =
  let available = max 3 (height - 1) in
  let compact = available < limit + panel_frame_rows in
  let frame = if compact then 2 else panel_frame_rows in
  (compact, frame, max 1 (min limit (available - frame)))

type panel_entry = { item : menu_item; action : string }

let panel_entry ?description ?category ?footer ?footer_tone ?current
    ?keywords ~display ~value ~action () =
  {
    item =
      menu_item ?description ?category ?footer ?footer_tone ?current
        ?keywords ~display ~value ();
    action;
  }

(* RunModelSelectBody items override: while searching, or in a
   compact panel (footerPanelLayout) whose filtered items span
   more than one provider, every row's footer becomes the
   provider name with no footer tone -- the grouped provider
   headers are suppressed there, so the row itself must say
   whose model it is. The query test is JS trim (query.trim()),
   so a lone U+FEFF is no search. Provider identity is the
   value's providerID prefix (model_menu encodes
   "provider/model"); the category carries the display name
   the footer shows. *)
let model_panel_footer_entries ~query ~compact entries =
  let provider_id (entry : panel_entry) =
    match String.index_opt entry.item.value '/' with
    | Some index -> String.sub entry.item.value 0 index
    | None -> entry.item.value
  in
  let distinct =
    List.fold_left
      (fun acc entry ->
        let id = provider_id entry in
        if List.mem id acc then acc else id :: acc)
      [] entries
  in
  if
    Tui_util.trim_js query <> ""
    || (compact && List.length distinct > 1)
  then
    List.map
      (fun (entry : panel_entry) ->
        {
          entry with
          item =
            {
              entry.item with
              footer = Some entry.item.category;
              footer_tone = None;
            };
        })
      entries
  else entries


(* RunCommandMenuBody entries: Session, Agent, System groups; the
   subagent/queued rows appear only with live items, variant.list
   only with variants. *)
let command_panel_entries ~subagents ~queued_count ~queued_keywords
    ~variants ~variant_cycle ~clear_shortcut =
  let session =
    [
      panel_entry ~category:"Session" ~display:"Open editor" ~value:""
        ~footer:"/editor" ~keywords:"editor compose draft external editor"
        ~action:"editor" ();
      panel_entry ~category:"Session" ~display:"Show status" ~value:""
        ~keywords:"status activity model context usage footer"
        ~action:"status" ();
    ]
    @ (match subagents with
       | Some (footer, keywords) ->
           [
             panel_entry ~category:"Session" ~display:"View subagents"
               ~value:"" ~footer ~keywords ~action:"subagent" ();
           ]
       | None -> [])
    @ [
        panel_entry ~category:"Session" ~display:"Compact session"
          ~value:"compact" ~footer:"/compact"
          ~keywords:"compact session context" ~action:"slash" ();
        panel_entry ~category:"Session" ~display:"New session" ~value:"new"
          ~footer:"/new" ~keywords:"new session clear" ~action:"slash" ();
      ]
  in
  let agent =
    [
      panel_entry ~category:"Agent" ~display:"Switch agent" ~value:""
        ~action:"agent" ();
      panel_entry ~category:"Agent" ~display:"Switch model" ~value:""
        ~action:"model" ();
    ]
    @ (if queued_count > 0 then
         [
           panel_entry ~category:"Agent" ~display:"View pending prompts"
             ~value:""
             ~footer:(string_of_int queued_count ^ " pending")
             ~keywords:queued_keywords ~action:"queued" ();
         ]
       else [])
    @ [
        panel_entry ~category:"Agent" ~display:"Variant cycle" ~value:""
          ~footer:variant_cycle ~keywords:"variant cycle"
          ~action:"variant.cycle" ();
      ]
    @
    if variants <> [] then
      [
        panel_entry ~category:"Agent" ~display:"Switch model variant"
          ~value:""
          ~keywords:("variant variants " ^ String.concat " " variants)
          ~action:"variant.list" ();
      ]
    else []
  in
  session @ agent
  @ [
      panel_entry ~category:"System" ~display:"Clear screen" ~value:""
        ?footer:clear_shortcut ~keywords:"clear screen cls redraw"
        ~action:"clear" ();
      panel_entry ~category:"System" ~display:"Settings" ~value:""
        ~footer:"/settings"
        ~keywords:"/settings settings preferences configuration"
        ~action:"settings" ();
      panel_entry ~category:"System" ~display:"Exit" ~value:""
        ~footer:"/exit" ~keywords:"/exit exit" ~action:"exit" ();
    ]

(* verbosity.ts presets over the five transcript knobs *)
type verbosity = Quiet | Default_verbosity | Everything | Custom_verbosity

let verbosity_label = function
  | Quiet -> "Quiet"
  | Default_verbosity -> "Default"
  | Everything -> "Everything"
  | Custom_verbosity -> "Custom"

let verbosity_knobs (options : Mini.options) =
  [
    options.thinking_show;
    options.tools_show;
    options.shell_output_show;
    options.turn_summary_show;
    options.footer_show;
  ]

let verbosity_preset = function
  | Quiet -> [ false; false; false; false; false ]
  | Default_verbosity -> [ true; false; false; true; true ]
  | Everything -> [ true; true; true; true; true ]
  | Custom_verbosity -> []

let match_verbosity options =
  let knobs = verbosity_knobs options in
  match
    List.find_opt
      (fun level -> verbosity_preset level = knobs)
      [ Quiet; Default_verbosity; Everything ]
  with
  | Some level -> level
  | None -> Custom_verbosity

let apply_verbosity options level =
  match verbosity_preset level with
  | [ thinking; tools; shell; summary; footer ] ->
      {
        options with
        Mini.thinking_show = thinking;
        tools_show = tools;
        shell_output_show = shell;
        turn_summary_show = summary;
        footer_show = footer;
      }
  | _ -> options

(* cycleMiniVerbosity: custom starts from the nearest preset,
   clamped at both ends; verbosityChange is None when the cycle
   lands back on the matched level. *)
let cycle_verbosity options direction =
  let levels = [ Quiet; Default_verbosity; Everything ] in
  let current = match_verbosity options in
  let index =
    match current with
    | Custom_verbosity ->
        let knobs = verbosity_knobs options in
        let distance level =
          List.fold_left2
            (fun acc a b -> if a = b then acc else acc + 1)
            0 knobs (verbosity_preset level)
        in
        let best =
          List.fold_left
            (fun (best_index, best_distance) (index, level) ->
              let d = distance level in
              if d < best_distance then (index, d)
              else (best_index, best_distance))
            (0, max_int)
            (List.mapi (fun i level -> (i, level)) levels)
        in
        fst best
    | _ ->
        let rec find i = function
          | [] -> 0
          | level :: _ when level = current -> i
          | _ :: rest -> find (i + 1) rest
        in
        find 0 levels
  in
  let next = index + direction in
  if next < 0 then Quiet
  else if next >= List.length levels then Everything
  else List.nth levels next

let verbosity_change options direction =
  let value = cycle_verbosity options direction in
  if match_verbosity options = value then None else Some value

(* RunSettingsBody entries; [work_spinner] is the configured
   spinner id (footer drops the block- prefix, dashes to spaces).
   Saving state is the caller's (the change applies locally). *)
let settings_panel_entries (options : Mini.options) =
  let show value = if value then "show" else "hide" in
  let entry category display footer keywords key =
    panel_entry ~category ~display ~value:key ~footer
      ~footer_tone:Tone_selection ~keywords ~action:("setting:" ^ key) ()
  in
  [
    entry "Transcript" "Verbosity"
      (verbosity_label (match_verbosity options))
      ("verbosity quiet default everything custom noise "
      ^ verbosity_label (match_verbosity options))
      "verbosity";
    entry "Transcript" "Thinking" (show options.thinking_show)
      ("thinking reasoning " ^ show options.thinking_show) "thinking";
    entry "Transcript" "Tools" (show options.tools_show)
      ("tools files skills activity work steps intermediate "
      ^ show options.tools_show)
      "tools";
    entry "Transcript" "Shell" (show options.shell_output_show)
      ("shell tool command output " ^ show options.shell_output_show)
      "shell_output";
    entry "Transcript" "Turn summary" (show options.turn_summary_show)
      ("turn summary agent model duration "
      ^ show options.turn_summary_show)
      "turn_summary";
    entry "Terminal" "Footer details" (show options.footer_show)
      ("footer status activity model context usage "
      ^ show options.footer_show)
      "footer";
    entry "Terminal" "Splash" (show options.splash_show)
      ("splash entry exit banner " ^ show options.splash_show) "splash";
    entry "Terminal" "Monochrome UI"
      (if options.mono then "on" else "off")
      ("mono monochrome ascii legacy compat terminal "
      ^ if options.mono then "on" else "off")
      "mono";
    entry "Terminal" "Work spinner"
      (let spinner = options.work_spinner in
       (* footer.command.tsx / footers/mod.rs:
          work_spinner.replace("block-", "").replaceAll("-", " ")
          -- the first "block-" anywhere goes, not only a prefix,
          and a bare "block-" leaves the empty footer *)
       let name =
         let needle = "block-" in
         let nlen = String.length needle in
         let rec find i =
           if i + nlen > String.length spinner then None
           else if String.sub spinner i nlen = needle then Some i
           else find (i + 1)
         in
         match find 0 with
         | None -> spinner
         | Some i ->
             String.sub spinner 0 i
             ^ String.sub spinner (i + nlen)
                 (String.length spinner - i - nlen)
       in
       String.map (fun c -> if c = '-' then ' ' else c) name)
      ("work spinner animation " ^ options.work_spinner) "work_spinner";
  ]

(* applyMiniSettingChange for one settings row; direction only
   matters for verbosity/work_spinner (left/right), the show/hide
   rows toggle, mono flips. [spinners] is the spinner id list. *)
let apply_setting (options : Mini.options) key direction =
  match key with
  | "verbosity" -> (
      match verbosity_change options direction with
      | Some level -> apply_verbosity options level
      | None -> options)
  | "work_spinner" ->
      let spinners = Mini.work_spinners in
      let count = List.length spinners in
      let rec find index = function
        | [] -> 0
        | name :: _ when name = options.work_spinner -> index
        | _ :: rest -> find (index + 1) rest
      in
      let index = find 0 spinners in
      {
        options with
        Mini.work_spinner =
          List.nth spinners ((index + direction + count) mod count);
      }
  | "mono" -> { options with Mini.mono = not options.mono }
  | "thinking" ->
      { options with Mini.thinking_show = not options.thinking_show }
  | "tools" -> { options with Mini.tools_show = not options.tools_show }
  | "shell_output" ->
      { options with Mini.shell_output_show = not options.shell_output_show }
  | "turn_summary" ->
      { options with Mini.turn_summary_show = not options.turn_summary_show }
  | "footer" -> { options with Mini.footer_show = not options.footer_show }
  | "splash" -> { options with Mini.splash_show = not options.splash_show }
  | _ -> options

(* RunQueuedPromptSelectBody entries *)
let queued_panel_entries (queued : queued_prompt list) =
  List.map
    (fun prompt ->
      panel_entry
        ~display:
          (String.map (fun c -> if c = '\n' then ' ' else c) prompt.text)
        ~value:prompt.message_id
        ~footer:
          (match prompt.delivery with Queue -> "queued" | Steer -> "steering")
        ~keywords:prompt.text ~action:"queued.select" ())
    queued

(* ---------- subagent tabs (types.ts FooterSubagentTab,
   footer.command.tsx RunSubagentSelectBody, footer.subagent.tsx
   inspector header) ---------- *)

type subagent_status =
  | Subagent_running
  | Subagent_completed
  | Subagent_cancelled
  | Subagent_error

type subagent_tab = {
  tab_session_id : string;
  tab_label : string; (* Locale.titlecase(agent), else "Subagent" *)
  tab_description : string;
  tab_status : subagent_status;
  tab_title : string option;
}

let subagent_status_of_string = function
  | "completed" -> Subagent_completed
  | "cancelled" -> Subagent_cancelled
  | "error" -> Subagent_error
  | _ -> Subagent_running

let subagent_status_name = function
  | Subagent_running -> "running"
  | Subagent_completed -> "completed"
  | Subagent_cancelled -> "cancelled"
  | Subagent_error -> "error"

(* footer.command.tsx subagentStatusLabel *)
let subagent_status_label = function
  | Subagent_completed -> "done"
  | Subagent_cancelled -> "cancelled"
  | Subagent_error -> "error"
  | Subagent_running -> "running"

(* footer.subagent.tsx statusIcon (running shows the spinner) *)
let subagent_status_icon ~mono = function
  | Subagent_completed -> if mono then "*" else "\u{25cf}"
  | Subagent_cancelled -> if mono then "-" else "\u{25cb}"
  | Subagent_error -> if mono then "!" else "\u{25cd}"
  | Subagent_running -> if mono then "." else "\u{25d4}"

(* RunSubagentSelectBody / inspector title: description, else
   session title, else the agent label; the label rides as the
   description/subtitle only when it is not already the title.
   The tab description the tracker publishes already folds the
   title in (description || title || ""), so an empty one falls
   through to the title here exactly like the components. *)
let subagent_tab_title tab =
  if tab.tab_description <> "" then tab.tab_description
  else
    match tab.tab_title with
    | Some title when title <> "" -> title
    | _ -> tab.tab_label

let subagent_tab_subtitle tab =
  if subagent_tab_title tab = tab.tab_label then None
  else Some tab.tab_label

(* RunSubagentSelectBody entries: active (running) or inactive
   tabs, tab toggles; footer tone running/error/success, a
   cancelled tab carries no tone. *)
let subagent_panel_entries ~active ~current tabs =
  tabs
  |> List.filter (fun tab ->
         if active then tab.tab_status = Subagent_running
         else tab.tab_status <> Subagent_running)
  |> List.map (fun tab ->
         let title = subagent_tab_title tab in
         panel_entry ~display:title ~value:tab.tab_session_id
           ?description:(subagent_tab_subtitle tab)
           ~footer:(subagent_status_label tab.tab_status)
           ?footer_tone:
             (match tab.tab_status with
              | Subagent_running -> Some Tone_running
              | Subagent_error -> Some Tone_error
              | Subagent_completed -> Some Tone_success
              | Subagent_cancelled -> None)
           ~current:(current = Some tab.tab_session_id)
           ~keywords:
             (tab.tab_label ^ " " ^ tab.tab_description ^ " "
             ^ Option.value tab.tab_title ~default:""
             ^ " " ^ subagent_status_name tab.tab_status)
           ~action:"subagent.select" ())

(* RunCommandMenuBody View subagents row: footer counts active
   tabs, else the recent total; keywords carry every tab's
   label/description/title. None when there are no tabs. *)
let subagent_command_row tabs =
  match tabs with
  | [] -> None
  | _ ->
      let active =
        List.length
          (List.filter
             (fun tab -> tab.tab_status = Subagent_running)
             tabs)
      in
      let footer =
        if active > 0 then string_of_int active ^ " active"
        else string_of_int (List.length tabs) ^ " recent"
      in
      let keywords =
        String.concat " "
          (List.map
             (fun tab ->
               tab.tab_label ^ " " ^ tab.tab_description ^ " "
               ^ Option.value tab.tab_title ~default:"")
             tabs)
      in
      Some (footer, keywords)

let subagent_running_count tabs =
  List.length
    (List.filter (fun tab -> tab.tab_status = Subagent_running) tabs)

(* footer.command.tsx match(): trimmed empty query keeps order,
   otherwise fuzzysort over display/category/description/keywords *)
let match_panel query entries =
  let text = trim query in
  if text = "" then entries
  else
    let arr = Array.of_list entries in
    Fuzzy.go
      ~keys:(fun entry ->
        [
          Some entry.item.display;
          Some entry.item.category;
          entry.item.description;
          Some entry.item.keywords;
        ])
      ~score_fn:(fun _scores combined _index -> combined)
      text entries
    |> List.map (fun i -> arr.(i))

(* ---------- footer menu / panel rendering (footer.menu.tsx) ---------- *)

(* footerMenuText: truncateWidth, three dots in mono *)
let footer_menu_text ~mono text width =
  if Tui_util.string_width text <= width then text
  else if mono then
    let suffix = String.make (min 3 (max 0 width)) '.' in
    Tui_util.take_width text (width - String.length suffix) ^ suffix
  else Tui_util.truncate_width text width

type menu_tone =
  | Menu_header
  | Menu_active
  | Menu_normal
  | Menu_empty
  | Menu_title
  | Menu_search
  | Menu_border

(* footer.menu.tsx groupedRows / footers/menu.rs grouped_rows:
   a category change inserts a spacer (except before the first
   row) and a header; an empty category never starts a group.
   In a compact panel (short terminal, footers/panel.rs passes
   layout.compact as the menu look) neither spacer nor header
   rows are inserted, though the category still tracks. *)
let menu_grouped_rows ?(compact = false) items =
  let rec build category acc index = function
    | [] -> List.rev acc
    | (item : menu_item) :: rest ->
        let acc, category =
          if item.category <> "" && item.category <> category then
            let acc =
              if acc <> [] && not compact then `Spacer :: acc else acc
            in
            let acc =
              if compact then acc else `Header item.category :: acc
            in
            (acc, item.category)
          else (acc, category)
        in
        build category (`Item (index, item) :: acc) (index + 1) rest
  in
  build "" [] 0 items

(* footer.menu.tsx groupOffset effect / footers/menu.rs Groups:
   the grouped window is stateful. A one-row move steps it with
   the moveSelectionOffset margin (up to two rows kept between
   the selection and the window edge, in grouped-row space,
   headers/spacers included); any other selection change only
   reveals the selected row. [group_previous] is the last
   selected item index the effect saw. *)
type group_state = { group_offset : int; group_previous : int option }

let empty_group_state = { group_offset = 0; group_previous = None }

let group_follow ?(compact = false) ~limit items selected state =
  let limit = max 1 limit in
  let rows = menu_grouped_rows ~compact items in
  let count = List.length rows in
  let rec find index = function
    | [] -> None
    | `Item (item_index, _) :: _ when item_index = selected -> Some index
    | _ :: rest -> find (index + 1) rest
  in
  match find 0 rows with
  | None -> { group_offset = 0; group_previous = Some selected }
  | Some row ->
      let max_offset = max 0 (count - limit) in
      let offset = max 0 (min max_offset state.group_offset) in
      let step =
        match state.group_previous with
        | Some previous when selected = previous + 1 -> Some 1
        | Some previous when previous > 0 && selected = previous - 1 ->
            Some (-1)
        | _ -> None
      in
      let group_offset =
        match step with
        | Some dir ->
            let margin = max 0 (min 2 ((limit - 1) / 2)) in
            if dir < 0 && row < offset + margin then
              max 0 (min max_offset (row - margin))
            else if dir > 0 && row > offset + limit - margin - 1 then
              min max_offset (row - limit + margin + 1)
            else offset
        | None ->
            if row < offset then min max_offset row
            else if row >= offset + limit then
              min max_offset (row - limit + 1)
            else offset
      in
      { group_offset; group_previous = Some selected }

(* RunFooterMenu rows (border=false): grouped headers/spacers
   when [grouped], description column aligned past the widest
   described display, footer right-aligned when it fits. Rows
   are (tone, plain line) padded to [width]; the caller styles.
   [rows] is the window height; the grouped window starts at
   [group_start] (the groupOffset effect's state) when given,
   else reveals the selected item from [offset]. *)
let menu_lines ?group_start ?(compact = false) ?pad ~width ~mono ~grouped
    ~empty ~selected ~offset ~rows items =
  (* prompt/menu.rs show: the completion menu pads 2 (1 below 40
     columns) even in mono; footers/panel.rs paint passes its own
     pad as the menu look's, which is 1 in mono at any width, so
     a panel's rows line up with its header/search indent *)
  let pad =
    Option.value pad
      ~default:(if width < footer_compact_width then 1 else 2)
  in
  let available = max 0 (width - (pad * 2)) in
  let indent = String.make pad ' ' in
  let line tone text =
    (tone, Mini.pad width (indent ^ footer_menu_text ~mono text available))
  in
  if items = [] then
    [ line Menu_empty empty ]
    @ List.init (max 0 (rows - 1)) (fun _ -> (Menu_normal, Mini.pad width ""))
  else
    let description_column =
      (* footers/menu.rs paint: the column is the widest
         described display + 2 whenever any item carries a
         description, even an empty display (column 2); no
         described item at all leaves it 0 *)
      let widest =
        List.fold_left
          (fun acc (item : menu_item) ->
            match item.description with
            | Some _ ->
                Some
                  (max (Option.value acc ~default:0)
                     (Tui_util.string_width item.display))
            | None -> acc)
          None items
      in
      match widest with None -> 0 | Some widest -> widest + 2
    in
    let item_line index (item : menu_item) =
      let active = index = selected in
      let footer =
        match item.footer with
        | None -> None
        | Some footer ->
            let title = Tui_util.string_width item.display in
            (* footer.menu.tsx: primary only with a footerTone,
               and not for the current row's selection tone; a
               toneless footer ("/editor", "Free", provider name)
               needs the full title width to show *)
            let primary =
              match item.footer_tone with
              | None -> false
              | Some Tone_selection when item.current -> false
              | Some _ -> true
            in
            let head = if primary then min 8 title else title in
            if head + 1 + Tui_util.string_width footer <= available then
              Some footer
            else None
      in
      let footer_width =
        match footer with
        | Some footer -> Tui_util.string_width footer + 1
        | None -> 0
      in
      let display =
        footer_menu_text ~mono item.display (available - footer_width)
      in
      let description =
        match item.description with
        | None -> None
        | Some description ->
            let remaining = available - description_column - footer_width in
            if remaining < min 12 (Tui_util.string_width description) then
              None
            else Some (footer_menu_text ~mono description remaining)
      in
      let left =
        display
        ^
        match description with
        | None -> ""
        | Some description ->
            String.make
              (max 1
                 (description_column - Tui_util.string_width item.display))
              ' '
            ^ description
      in
      let text =
        match footer with
        | None -> left
        | Some footer ->
            let gap =
              available - Tui_util.string_width left
              - Tui_util.string_width footer
            in
            if gap < 1 then
              footer_menu_text ~mono left (available - footer_width)
              ^ " " ^ footer
            else left ^ String.make gap ' ' ^ footer
      in
      ( (if active then Menu_active else Menu_normal),
        Mini.pad width (indent ^ text) )
    in
    let all_rows =
      if not grouped then
        List.mapi (fun index item -> `Item (index, item)) items
      else menu_grouped_rows ~compact items
    in
    let start =
      if grouped then
        let selected_row =
          let rec find index = function
            | [] -> 0
            | `Item (item_index, _) :: _ when item_index = selected -> index
            | _ :: rest -> find (index + 1) rest
          in
          find 0 all_rows
        in
        let max_start = max 0 (List.length all_rows - rows) in
        (* the groupOffset state already stepped with the margin;
           only clamp it to this window and keep the selection
           visible when the window shrank below the follow limit *)
        let base = Option.value group_start ~default:offset in
        let base = max 0 (min max_start base) in
        if selected_row < base then min max_start selected_row
        else if selected_row >= base + rows then
          min max_start (selected_row - rows + 1)
        else base
      else
        (* ungrouped: the offset was stepped against the full
           panel limit, so in a short terminal (rows shrunk by
           panel_layout) it can leave the selection below the
           window; clamp/reveal like the grouped branch *)
        let max_start = max 0 (List.length all_rows - rows) in
        let base = max 0 (min max_start offset) in
        if selected < base then min max_start selected
        else if selected >= base + rows then
          min max_start (selected - rows + 1)
        else base
    in
    let visible =
      all_rows
      |> List.filteri (fun i _ -> i >= start && i < start + rows)
      |> List.map (function
           | `Spacer -> (Menu_normal, Mini.pad width "")
           | `Header label -> line Menu_header label
           | `Item (index, item) -> item_line index item)
    in
    visible
    @ List.init
        (max 0 (rows - List.length visible))
        (fun _ -> (Menu_normal, Mini.pad width ""))

(* PanelShell: blank, title+count+hint/esc header, blank, search
   input, blank, menu rows, half-block bottom border (omitted in
   compact/mono). The search field shows the query or the
   placeholder; the caller parks the cursor on it. *)
let panel_lines ?group_start ?(background = true) ~width ~height ~mono
    ~title ~count_visible ~query ~count ~total ~placeholder ~hint ~grouped
    ~empty ~selected ~offset ?(limit = panel_list_rows) ?rows entries =
  let compact, frame, limit = panel_layout ~height ~limit () in
  (* footers/panel.rs paint: fixed panels take layout.limit rows
     and non-fixed take Selection::rows(len, layout.limit), so
     the menu window never exceeds the layout limit a short
     terminal shrinks it to, whatever rows the caller asks for *)
  let rows = min limit (Option.value rows ~default:limit) in
  let pad = if width < footer_compact_width || mono then 1 else 2 in
  let indent = String.make pad ' ' in
  let count_label =
    if trim query = "" then string_of_int total
    else string_of_int count ^ "/" ^ string_of_int total
  in
  let header_width = max 0 (width - (pad * 2) - 4) in
  let show_count =
    count_visible
    && Tui_util.string_width title + Tui_util.string_width count_label + 1
       <= header_width
  in
  let left =
    footer_menu_text ~mono title header_width
    ^ if show_count then " " ^ count_label else ""
  in
  let right =
    (* footers/panel.rs paint(): the hint filter reads the full
       title width (plus the shown count), not the fitted title
       in [left], so a title wider than the room drops the hint
       even though its fitted form would leave space *)
    let hint_text =
      match hint with
      | Some hint
        when Tui_util.string_width title
             + (if show_count then Tui_util.string_width count_label + 1
                else 0)
             + Tui_util.string_width hint + 3
             <= header_width ->
          hint ^ (if mono then " - " else " · ")
      | _ -> ""
    in
    hint_text ^ "esc"
  in
  let header =
    let gap =
      width - (pad * 2) - Tui_util.string_width left
      - Tui_util.string_width right
    in
    Mini.pad width
      (indent ^ left ^ String.make (max 1 gap) ' ' ^ right)
  in
  let search =
    Mini.pad width
      (indent ^ if query = "" then placeholder else query)
  in
  let blank = Mini.pad width "" in
  let menu =
    (* compact panels suppress the group headers/spacers, so the
       grouped window offset (counted with them) does not apply;
       the selection offset is already in item-row space *)
    menu_lines
      ?group_start:(if compact then None else group_start)
      ~compact ~pad ~width ~mono ~grouped ~empty ~selected ~offset ~rows
      (List.map (fun entry -> entry.item) entries)
  in
  let top =
    if compact then [ (Menu_title, header); (Menu_search, search) ]
    else
      [
        (Menu_normal, blank);
        (Menu_title, header);
        (Menu_normal, blank);
        (Menu_search, search);
        (Menu_normal, blank);
      ]
  in
  let bottom =
    (* footers/panel.rs: the bottom row is the half-block only
       for a background panel (the model panel has none); mono
       and background-less panels keep a blank row *)
    if compact then []
    else if mono || not background then [ (Menu_normal, blank) ]
    else
      [
        ( Menu_border,
          String.concat "" (List.init width (fun _ -> "\u{2580}")) );
      ]
  in
  ignore frame;
  (top @ menu @ bottom, limit, if compact then 1 else 3)

(* ---------- theme application (mini/theme.ts map) ---------- *)

type mini_theme = {
  background : Tui_theme.color;
  (* footer *)
  action_secondary_text : Tui_theme.color;
  action_focused_bg : Tui_theme.color;
  action_focused_text : Tui_theme.color;
  formfield_text : Tui_theme.color;
  formfield_focused_bg : Tui_theme.color;
  formfield_focused_text : Tui_theme.color;
  selection : Tui_theme.color;
  running : Tui_theme.color;
  question : Tui_theme.color;
  permission_color : Tui_theme.color;
  success : Tui_theme.color;
  link : Tui_theme.color;
  categorical : Tui_theme.color list;
  warning : Tui_theme.color;
  error_color : Tui_theme.color;
  muted : Tui_theme.color;
  text : Tui_theme.color;
  shade : Tui_theme.color;
  surface : Tui_theme.color;
  pane : Tui_theme.color;
  border : Tui_theme.color;
  line : Tui_theme.color;
  (* scrollback entries *)
  entry_system : Tui_theme.color;
  entry_user : Tui_theme.color;
  entry_assistant : Tui_theme.color;
  entry_reasoning : Tui_theme.color;
  entry_tool : Tui_theme.color;
  entry_error : Tui_theme.color;
  (* splash *)
  splash_left : Tui_theme.color;
  splash_right : Tui_theme.color;
  splash_left_shadow : Tui_theme.color;
}

(* theme.ts map(): footer/entry/splash tones from resolved tokens.
   Scrollback colors are quantized to the terminal palette in the
   original; here the exact token colors are kept and quantization
   stays a terminal-layer concern. *)
let theme_of_tui (theme : Tui_theme.t) =
  let focused stateful = Tui_theme.stateful_get stateful Tui_theme.Focused in
  let base stateful = Tui_theme.stateful_get stateful Tui_theme.Base in
  let categorical =
    List.fold_left
      (fun acc scale ->
        let color = Tui_theme.hue_get scale 400 in
        if List.mem color acc then acc else acc @ [ color ])
      [] theme.categorical
  in
  {
    background = theme.background_base;
    action_secondary_text = base theme.text_action_secondary;
    action_focused_bg = focused theme.background_action_primary;
    action_focused_text = focused theme.text_action_primary;
    formfield_text = base theme.text_formfield;
    formfield_focused_bg = focused theme.background_formfield;
    formfield_focused_text = focused theme.text_formfield;
    selection = theme.text_selection;
    running = Tui_theme.hue_get theme.hue.interactive 400;
    question = Tui_theme.hue_get theme.hue.accent 400;
    permission_color = Tui_theme.hue_get theme.hue.accent 400;
    success = theme.text_feedback_success.base;
    link = theme.markdown.link;
    categorical;
    warning = theme.text_feedback_warning.base;
    error_color = theme.text_feedback_error.base;
    muted = theme.text_muted;
    text = theme.text_base;
    shade = theme.background_raised_base;
    surface = theme.background_raised_base;
    pane = theme.background_raised_high;
    border = theme.border_base;
    line = theme.background_raised_high;
    entry_system = theme.text_muted;
    entry_user = theme.text_base;
    entry_assistant = theme.markdown.text;
    entry_reasoning = theme.text_muted;
    entry_tool = theme.text_muted;
    entry_error = theme.text_feedback_error.base;
    splash_left = theme.text_muted;
    splash_right = theme.text_base;
    splash_left_shadow = theme.background_raised_base;
  }

(* theme.ts monoTheme: foreground/background only. *)
let mono_theme mode =
  let foreground, background =
    match mode with
    | Tui_theme.Light -> (Tui_theme.rgb 0 0 0, Tui_theme.rgb 255 255 255)
    | Tui_theme.Dark -> (Tui_theme.rgb 255 255 255, Tui_theme.rgb 0 0 0)
  in
  {
    background;
    action_secondary_text = foreground;
    action_focused_bg = background;
    action_focused_text = foreground;
    formfield_text = foreground;
    formfield_focused_bg = background;
    formfield_focused_text = foreground;
    selection = foreground;
    running = foreground;
    question = foreground;
    permission_color = foreground;
    success = foreground;
    link = foreground;
    categorical = [ foreground ];
    warning = foreground;
    error_color = foreground;
    muted = foreground;
    text = foreground;
    shade = background;
    surface = background;
    pane = background;
    border = foreground;
    line = background;
    entry_system = foreground;
    entry_user = foreground;
    entry_assistant = foreground;
    entry_reasoning = foreground;
    entry_tool = foreground;
    entry_error = foreground;
    splash_left = foreground;
    splash_right = foreground;
    splash_left_shadow = background;
  }

let default_theme = theme_of_tui Tui_theme.default

let entry_color theme = function
  | Mini.User -> theme.entry_user
  | Mini.Assistant -> theme.entry_assistant
  | Mini.Reasoning -> theme.entry_reasoning
  | Mini.Tool -> theme.entry_tool
  | Mini.System | Mini.Summary -> theme.entry_system
  | Mini.Error_entry -> theme.entry_error

(* Color application helpers over the plain-text mini rendering:
   entry lines in their tone, menu rows with the focused action
   colors (footer.menu.tsx), statusline muted with the running /
   permission / error accents. [enabled:false] returns plain text. *)
let paint_entry ?(enabled = true) theme (entry : Mini.entry) line =
  (* scrollback.shared.ts entryLook: error entries and failed
     tool commits (entryFailed) are feedback.error + BOLD *)
  let failed = Mini.entry_failed entry in
  Tui_theme.style ~enabled
    ~fg:(if failed then theme.entry_error else entry_color theme entry.kind)
    ~bold:(failed || entry.kind = Mini.Error_entry) line

let paint_menu_item ?(enabled = true) theme ~selected line =
  if selected then
    Tui_theme.style ~enabled ~fg:theme.action_focused_text
      ~bg:theme.action_focused_bg ~bold:true line
  else Tui_theme.style ~enabled ~fg:theme.formfield_text line

let paint_status ?(enabled = true) theme view line =
  let fg =
    match view with
    | Permission_view _ -> theme.permission_color
    | Form_view _ -> theme.question
    | Prompt_view -> theme.muted
  in
  Tui_theme.style ~enabled ~fg line

let paint_prompt_rail ?(enabled = true) theme rail =
  Tui_theme.style ~enabled ~fg:theme.border rail

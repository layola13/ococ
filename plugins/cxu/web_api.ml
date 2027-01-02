(* cxu front-end adapter (stage 2, user 2026-12-30): the
   copied cxu web front-end (plugins/cxu/web) speaks root
   paths (/api/session, /api/providers, /ws envelope RPC)
   that are not opencode's protocol. This module is the
   translation layer only: HTTP boot surface + WS envelope
   RPC + ococ event -> cxu notification projection, all
   backed by the host's own handlers through [dispatch]
   (Web_host.dispatch: HTTP to the host serve /api with
   the registration secret; this module never touches the
   system prompt --
   dynamicTools/developerInstructions from the front-end
   are swallowed, free-model prompt shape is a red line).
   Gating (enabled + cxu credential) is the caller's job;
   with the plugin off or no credential, native opencode
   behavior is untouched, including GET /api/session.
   Panel surfaces without a true ococ backing return empty
   shapes here and are listed as stubs in docs/CXU-WEB.md;
   no fake data is invented. *)

type dispatch =
  method_:string ->
  path:string ->
  query:(string * string) list ->
  body:string ->
  (int * Json.t) option

(* --- small json helpers --- *)

let starts_with prefix text =
  String.length text >= String.length prefix
  && String.sub text 0 (String.length prefix) = prefix

let str_field name json =
  match Json.find name json with
  | Some (Json.String value) -> Some value
  | _ -> None

let int_field name json =
  match Json.find name json with
  | Some value -> Json.as_int value
  | None -> None

let str_field_default name default json =
  Option.value (str_field name json) ~default

let num value = Json.Number (Printf.sprintf "%.0f" value)
let now_s () = Unix.gettimeofday ()
let obj fields = Json.Object fields
let s value = Json.String value

let opt_field name = function
  | Some value -> [ (name, value) ]
  | None -> []

let opt_str name = function
  | Some value -> [ (name, Json.String value) ]
  | None -> []

(* --- credential gate --- *)

(* The cxu credential is the state-file token: exchanged
   for the serve cookie at /cxu-web?token= entry, set as
   the cxu_web_token cookie on the shell, returned by
   GET /api/session, then carried by the front-end as the
   x-codex-ui-token header (HTTP) and ?token= (WS). Any of
   those three presentations counts; a plain native API
   client carries none and keeps native behavior. *)
let credential_ok ~headers ~query =
  match Web_backend.token () with
  | None -> false
  | Some expected ->
      let matches candidate =
        Web_backend.ct_equal candidate expected
      in
      (match List.assoc_opt "x-codex-ui-token" headers with
       | Some value -> matches value
       | None -> false)
      || (match List.assoc_opt "token" query with
          | Some value -> matches value
          | None -> false)
      || (match List.assoc_opt "cookie" headers with
          | Some cookie ->
              String.split_on_char ';' cookie
              |> List.exists (fun part ->
                     let part =
                       let rec trim_left i =
                         if
                           i < String.length part
                           && (part.[i] = ' ' || part.[i] = '\t')
                         then trim_left (i + 1)
                         else i
                       in
                       let start = trim_left 0 in
                       String.sub part start
                         (String.length part - start)
                     in
                     match String.index_opt part '=' with
                     | Some i ->
                         String.sub part 0 i = "cxu_web_token"
                         && matches
                              (String.sub part (i + 1)
                                 (String.length part - i - 1))
                     | None -> false)
          | None -> false)

(* --- dispatch helpers --- *)

let call dispatch ~method_ ~path ?(query = []) ?(body = Json.Null) () =
  let body_text =
    match body with Json.Null -> "" | _ -> Json.to_string body
  in
  match dispatch ~method_ ~path ~query ~body:body_text with
  | None -> Error ("no ococ route for " ^ method_ ^ " " ^ path)
  | Some (status, json) ->
      if status >= 200 && status < 300 then
        Ok
          (match Json.find "data" json with
           | Some data -> data
           | None -> json)
      else
        let message =
          match str_field "message" json with
          | Some message -> message
          | None -> (
              match str_field "error" json with
              | Some message -> message
              | None ->
                  Printf.sprintf "ococ %s %s failed (%d)" method_
                    path status)
        in
        Error message

let version_of dispatch =
  match call dispatch ~method_:"GET" ~path:"/api/info" () with
  | Ok info -> str_field_default "version" "2.6.6" info
  | Error _ -> "2.6.6"

(* --- working directory (user 2027-01-01: cxu-web composer
   directory chip must really switch the work directory).
   The copied front-end already carries cwd on thread/start,
   turn/start and PATCH/PUT /api/thread-runtime (workspace
   picker confirm), but the adapter dropped it on turn/start
   and thread-runtime, so tools kept running in the session's
   original location.directory while the chip showed the new
   folder. Session location is the truth tools execute in
   (bash/read/write resolve against it, TUI shows it), so a
   cwd change is a session.move, validated the same way
   session.move validates: the directory must exist. *)

let cwd_expand_home path =
  if path = "~" then
    Option.value (Sys.getenv_opt "HOME") ~default:path
  else if
    String.length path >= 2 && String.sub path 0 2 = "~/"
  then
    match Sys.getenv_opt "HOME" with
    | Some home ->
        Filename.concat home
          (String.sub path 2 (String.length path - 2))
    | None -> path
  else path

(* lexical absolute normalization: expand ~, absolutize
   against the serve cwd, collapse "." / ".." / duplicate
   separators and any trailing slash (root stays "/") *)
let normalize_cwd raw =
  let trimmed = String.trim raw in
  if trimmed = "" then ""
  else
    let expanded = cwd_expand_home trimmed in
    let absolute =
      if Filename.is_relative expanded then
        Filename.concat (Sys.getcwd ()) expanded
      else expanded
    in
    let parts =
      String.split_on_char '/' absolute
      |> List.fold_left
           (fun acc part ->
             match part with
             | "" | "." -> acc
             | ".." -> (
                 match acc with _ :: rest -> rest | [] -> [])
             | part -> part :: acc)
           []
      |> List.rev
    in
    "/" ^ String.concat "/" parts

let validate_cwd raw =
  let directory = normalize_cwd raw in
  if directory = "" then Error "Missing workspace path"
  else if not (Sys.file_exists directory) then
    Error ("Directory does not exist: " ^ directory)
  else if
    try not (Sys.is_directory directory) with Sys_error _ -> true
  then Error ("Not a directory: " ^ directory)
  else Ok directory

let session_directory dispatch thread_id =
  match
    call dispatch ~method_:"GET"
      ~path:("/api/session/" ^ thread_id) ()
  with
  | Ok session -> (
      match Json.find "location" session with
      | Some location -> str_field "directory" location
      | None -> None)
  | Error _ -> None

(* Move the session to [raw_cwd] when it differs from the
   session's current directory. Idle sessions apply now,
   active ones take the move inbox handoff (session.move
   semantics), so the next step's tools run in the new
   directory. Same-directory is a no-op: a move would
   cancel pending moves and fire session.moved (closing
   browser attachments) for nothing. *)
let ensure_session_cwd dispatch thread_id raw_cwd =
  match validate_cwd raw_cwd with
  | Error message -> Error message
  | Ok directory -> (
      match session_directory dispatch thread_id with
      | Some current when normalize_cwd current = directory ->
          Ok ()
      | _ -> (
          match
            call dispatch ~method_:"POST"
              ~path:("/api/session/" ^ thread_id ^ "/move")
              ~body:(obj [ ("directory", s directory) ]) ()
          with
          | Ok _ -> Ok ()
          | Error message -> Error message))

(* SSH workspaces carry their cwd on the remote host; the
   local session must not be moved to a path that only
   exists over there. *)
let params_is_ssh params =
  match Json.find "workspace" params with
  | Some workspace -> str_field "type" workspace = Some "ssh"
  | None -> false

(* --- thread projection --- *)

let ms_to_s json =
  match json with
  | Some (Json.Number text) -> (
      match float_of_string_opt text with
      | Some ms -> Some (num (ms /. 1000.))
      | None -> None)
  | _ -> None

(* Decode a cxu sync provider entry id back to the relay
   provider/group the composer selects (cxu_common.entry_id:
   cxu-<len>-<provider>-<group>; auto entry cxu-auto-<len>-
   <provider>). Session model truth carries the entry id;
   without decoding, reopening a thread cannot restore its
   relay/group selection and the composer falls back to the
   default relay (user 2026-12-31 composer sync). *)
let decode_relay_entry provider_id =
  let parse_len text start =
    match String.index_from_opt text start '-' with
    | Some dash -> (
        match
          int_of_string_opt
            (String.sub text start (dash - start))
        with
        | Some len when len > 0 && dash + 1 + len <= String.length text ->
            Some (len, dash + 1)
        | _ -> None)
    | None -> None
  in
  let starts prefix =
    String.length provider_id > String.length prefix
    && String.sub provider_id 0 (String.length prefix) = prefix
  in
  if starts "cxu-auto-" then
    match parse_len provider_id 9 with
    | Some (len, start)
      when start + len = String.length provider_id ->
        Some (String.sub provider_id start len, None)
    | _ -> None
  else if starts "cxu-" then
    match parse_len provider_id 4 with
    | Some (len, start)
      when start + len < String.length provider_id
           && provider_id.[start + len] = '-' ->
        Some
          ( String.sub provider_id start len,
            Some
              (String.sub provider_id (start + len + 1)
                 (String.length provider_id - start - len - 1)) )
    | _ -> None
  else None

(* Backends whose sessions live in ococ's own store: mini
   and freehand are embedded web front-ends, opencode /
   opencode-v2 are this binary. Every other CLI tab is an
   external program; its history list scans that CLI's own
   on-disk session store read-only (ext_list_json below). *)
let ococ_owned_backend = function
  | "mini" | "freehand" | "opencode" | "opencode-v2" -> true
  | _ -> false

(* [backend_label] is the cliBackend stamped on the thread:
   [Some label] for list/start (the history sidebar filters
   on it), [None] for read/resume so the front-end merge
   keeps the label the list already gave the thread instead
   of relabeling an OpenCode-tab thread as mini on open. *)
let thread_of_session ?(backend_label = Some "mini") session =
  let id = str_field_default "id" "" session in
  let title = str_field "title" session in
  let directory =
    match Json.find "location" session with
    | Some location -> str_field "directory" location
    | None -> None
  in
  let time = Json.find "time" session in
  let created =
    Option.bind time (fun t -> ms_to_s (Json.find "created" t))
  in
  let updated =
    Option.bind time (fun t -> ms_to_s (Json.find "updated" t))
  in
  let archived =
    match time with
    | Some t -> Json.find "archived" t <> None
    | None -> false
  in
  let model, model_provider, variant =
    match Json.find "model" session with
    | Some model ->
        ( str_field "id" model,
          str_field "providerID" model,
          str_field "variant" model )
    | None -> (None, None, None)
  in
  let relay_provider, relay_group =
    match model_provider with
    | Some provider_id -> (
        match decode_relay_entry provider_id with
        | Some (provider, group) -> (Some provider, group)
        | None -> (None, None))
    | None -> (None, None)
  in
  (* ococ sessions live in the same store the TUI/mini use;
     the front-end history filter drops threads whose
     cliBackend does not match the selected CLI tab, so the
     label must follow the tab the list was scoped to:
     mini and opencode are the same ococ store, and labeling
     every thread mini made the OpenCode tab read "No
     sessions for this CLI" right after a conversation *)
  let cli_backend = backend_label in
  obj
    ([ ("id", s id);
       ("status", s (if archived then "archived" else "idle"));
       ("historyMode", s "legacy") ]
    @ opt_str "name" title
    @ opt_str "title" title
    @ opt_str "preview" title
    @ opt_str "cwd" directory
    @ opt_field "createdAt" created
    @ opt_field "updatedAt" updated
    @ opt_field "recencyAt" updated
    @ opt_str "model" model
    @ opt_str "modelProvider" model_provider
    @ opt_str "providerId" relay_provider
    @ opt_str "groupId" relay_group
    @ opt_str "reasoningEffort" variant
    @ opt_str "cliBackend" cli_backend
    @ opt_str "parentThreadId" (str_field "parentID" session))

(* --- model resolution --- *)

(* Relay group -> ococ provider entry id, mirroring the cxu
   plugin sync naming (cxu_common.entry_id): length-prefixed
   so provider/group splits cannot collide. *)
let relay_entry_id provider_id group_id =
  Printf.sprintf "cxu-%d-%s-%s" (String.length provider_id)
    provider_id group_id

let relay_auto_entry_id provider_id =
  Printf.sprintf "cxu-auto-%d-%s" (String.length provider_id)
    provider_id

(* Relay provider ids from the same cxu.json the TUI edits;
   a composer providerId outside this set is an opencode
   catalog provider (free/connected) and routes directly. *)
let relay_provider_ids () =
  match Web_backend.providers_json_public () with
  | Json.Array providers ->
      List.filter_map (str_field "id") providers
  | _ -> []

(* Resolve the front-end's providerId/groupId/model/
   modelProvider/effort selection to an ococ model ref
   {id, providerID, variant?}. None means "leave the
   session default" rather than guessing a channel. *)
let resolve_model dispatch params =
  let model = str_field "model" params in
  let provider_id = str_field "providerId" params in
  let group_id = str_field "groupId" params in
  let model_provider = str_field "modelProvider" params in
  let effort =
    match str_field "effort" params with
    | Some _ as value -> value
    | None -> str_field "reasoningEffort" params
  in
  let ref_of provider model_id =
    obj
      ([ ("id", s model_id); ("providerID", s provider) ]
      @ opt_str "variant" effort)
  in
  match (provider_id, group_id, model) with
  | Some provider, Some group, Some model_id
    when provider <> "" && group <> "" && model_id <> "" ->
      if List.mem provider (relay_provider_ids ()) then
        Some
          (ref_of
             (if group = "auto" then relay_auto_entry_id provider
              else relay_entry_id provider group)
             model_id)
      else
        (* catalog provider (opencode free / connected in
           the TUI): the provider id is the route itself *)
        Some (ref_of provider model_id)
  | _, _, Some model_id when model_id <> "" -> (
      match String.index_opt model_id '/' with
      | Some i when i > 0 && i + 1 < String.length model_id ->
          Some
            (ref_of
               (String.sub model_id 0 i)
               (String.sub model_id (i + 1)
                  (String.length model_id - i - 1)))
      | _ -> (
          match model_provider with
          | Some provider when provider <> "" ->
              Some (ref_of provider model_id)
          | _ -> (
              (* bare model name: first catalog entry with
                 that id wins; unknown names leave the
                 session default instead of failing *)
              match
                call dispatch ~method_:"GET" ~path:"/api/model" ()
              with
              | Ok (Json.Array models) -> (
                  match
                    List.find_opt
                      (fun entry ->
                        str_field "id" entry = Some model_id)
                      models
                  with
                  | Some entry -> (
                      match str_field "providerID" entry with
                      | Some provider ->
                          Some (ref_of provider model_id)
                      | None -> None)
                  | None -> None)
              | _ -> None)))
  | _ -> None

(* --- message -> turn/item projection (history) --- *)

(* cxu waterfall item types (front-end contract, copied
   front-end unchanged): todowrite is the plan card the
   todo panel reads (payload.plan [{step,status}]), the
   subagent/task tool is a collabAgentToolCall card whose
   receiverThreadIds/agentThreadId open the child thread.
   Generic toolCall for either loses both surfaces. *)
let tool_item_type name =
  match name with
  | "bash" | "shell" -> "commandExecution"
  | "edit" | "write" | "apply_patch" | "patch" -> "fileChange"
  | "todowrite" -> "plan"
  | "subagent" | "task" -> "collabAgentToolCall"
  | _ -> "toolCall"

let plan_status = function
  | "in_progress" | "inProgress" | "running" -> "inProgress"
  | "completed" | "complete" | "done" -> "completed"
  | _ -> "pending"

(* todowrite input todos list -> cxu plan
   array + rendered checklist text (history plan items are
   re-parsed from text by the front-end when payload.plan
   is absent, so both forms must agree). *)
let plan_fields input =
  let todos =
    match Option.bind input (Json.find "todos") with
    | Some (Json.Array items) -> items
    | _ -> []
  in
  let steps =
    List.filter_map
      (fun todo ->
        match str_field "content" todo with
        | Some content when content <> "" ->
            Some
              ( content,
                plan_status
                  (str_field_default "status" "pending" todo) )
        | _ -> None)
      todos
  in
  let plan =
    Json.Array
      (List.map
         (fun (content, status) ->
           obj [ ("step", s content); ("status", s status) ])
         steps)
  in
  let text =
    steps
    |> List.map (fun (content, status) ->
           match status with
           | "completed" -> "- [x] " ^ content
           | "inProgress" -> "- [ ] " ^ content ^ " _(in progress)_"
           | _ -> "- [ ] " ^ content)
    |> String.concat "\n"
  in
  (plan, text)

(* subagent/task input (agent or subagent_type, description,
   prompt,sessionID?} + tool metadata {sessionID} (child
   session) -> collabAgentToolCall fields, same shape the
   cxu original back-end emits for Agent groups. *)
let collab_fields ~thread_id ~status ~input ~metadata ~output =
  let child =
    let from json name = Option.bind json (str_field name) in
    match from metadata "sessionID" with
    | Some _ as value -> value
    | None -> (
        match from metadata "sessionId" with
        | Some _ as value -> value
        | None -> (
            match from input "sessionID" with
            | Some _ as value -> value
            | None -> from input "session_id"))
  in
  let agent =
    match Option.bind input (str_field "agent") with
    | Some _ as value -> value
    | None -> Option.bind input (str_field "subagent_type")
  in
  let agent_status =
    match status with
    | "completed" -> "completed"
    | "failed" -> "failed"
    | _ -> "running"
  in
  let message =
    match Option.bind input (str_field "description") with
    | Some description when description <> "" -> description
    | _ -> if output <> "" then output else agent_status
  in
  opt_str "prompt" (Option.bind input (str_field "prompt"))
  @ [ ("senderThreadId", s thread_id) ]
  @ (match child with
     | Some child when child <> "" ->
         (* no top-level agentId/agentThreadId: the front-end
            main-conversation filter drops items carrying
            them (they belong to the agent view); the collab
            card itself stays in the main waterfall and the
            child is reached via receiverThreadIds *)
         [ ("receiverThreadIds", Json.Array [ s child ]);
           ( "agentsStates",
             obj
               [ ( child,
                   obj
                     [ ("status", s agent_status);
                       ("message", s message) ] ) ] ) ]
     | _ -> [])
  @ opt_str "agentName" agent
  @ opt_str "agentRole" agent
  @ [ ("agentStatus", s agent_status) ]

(* One userMessage item shape for live echo and history:
   id is the user message id (the turn id turn/start
   mints), so the pending composer row reconciles against
   it and history merge dedupes by id. *)
(* Chat-history search panel (user 2027-01-01): user
   attachments live on the message [files] array
   ({data,mime,source,name?} after prompt normalization,
   or {uri,filename?} raw); history projection used to
   drop them, so neither the waterfall nor search could
   see images/videos/files. Project them onto the item
   as [images]/[files] in the front-end WorkbenchItem
   shape. Data URIs are capped: an oversized blob keeps
   its name/mime (honest row, no thumbnail) instead of
   bloating every history payload. *)
let attachment_media files =
  let cap = 8_000_000 in
  let images = ref [] in
  let entries = ref [] in
  List.iter
    (fun file ->
      let mime =
        match str_field "mime" file with
        | Some _ as value -> value
        | None -> str_field "mediaType" file
      in
      let name =
        match str_field "name" file with
        | Some _ as value -> value
        | None -> (
            match str_field "filename" file with
            | Some _ as value -> value
            | None -> str_field "fileName" file)
      in
      let url =
        match str_field "url" file with
        | Some _ as value -> value
        | None -> (
            match str_field "uri" file with
            | Some _ as value -> value
            | None -> (
                match (str_field "data" file, mime) with
                | Some data, Some mime
                  when String.length data <= cap ->
                    Some
                      (if starts_with "data:" data then data
                       else "data:" ^ mime ^ ";base64," ^ data)
                | _ -> None))
      in
      let path = str_field "path" file in
      entries :=
        obj
          (opt_str "name"
             (match name with
              | Some _ as value -> value
              | None -> Some "attachment")
          @ opt_str "mediaType" mime
          @ opt_str "url" url
          @ opt_str "path" path)
        :: !entries;
      match (mime, url) with
      | Some mime, Some url when starts_with "image/" mime ->
          images :=
            obj ([ ("url", s url) ] @ opt_str "name" name)
            :: !images
      | _ -> ())
    files;
  (List.rev !images, List.rev !entries)

let media_fields files =
  match files with
  | [] -> []
  | _ ->
      let images, entries = attachment_media files in
      (if images = [] then []
       else [ ("images", Json.Array images) ])
      @ [ ("files", Json.Array entries) ]

let user_item ~files ~id ~turn_id ~thread_id ~text
    ~started_at =
  obj
    ([ ("id", s id);
       ("type", s "userMessage");
       ("turnId", s turn_id);
       ("threadId", s thread_id);
       ("role", s "user");
       ("status", s "completed");
       ("text", s text);
       ( "content",
         Json.Array
           [ obj
               [ ("type", s "text");
                 ("text", s text);
                 ("text_elements", Json.Array []) ] ] ) ]
    @ media_fields files
    @ opt_field "startedAt" started_at)

let tool_output_text content =
  match content with
  | Some (Json.Array items) ->
      items
      |> List.filter_map (fun item ->
             match str_field "type" item with
             | Some "text" -> str_field "text" item
             | _ -> None)
      |> String.concat "\n"
  | _ -> ""

let item_of_content ~thread_id ~message_id ~index content =
  let fallback_id =
    Printf.sprintf "%s:%d" message_id index
  in
  match str_field "type" content with
  | Some "text" ->
      Some
        (obj
           [ ("id", s fallback_id);
             ("type", s "agentMessage");
             ("status", s "completed");
             ("text", s (str_field_default "text" "" content)) ])
  | Some "reasoning" ->
      Some
        (obj
           [ ("id", s fallback_id);
             ("type", s "reasoning");
             ("status", s "completed");
             ("text", s (str_field_default "text" "" content)) ])
  | Some "tool" ->
      let name = str_field_default "name" "tool" content in
      let state = Json.find "state" content in
      let status =
        match Option.bind state (str_field "status") with
        | Some "completed" -> "completed"
        | Some "error" -> "failed"
        | _ -> "inProgress"
      in
      let input =
        Option.bind state (Json.find "input")
      in
      let output =
        tool_output_text
          (Option.bind state (Json.find "content"))
      in
      let metadata = Option.bind state (Json.find "metadata") in
      let special =
        match tool_item_type name with
        | "plan" ->
            let plan, text = plan_fields input in
            [ ("plan", plan); ("text", s text) ]
        | "collabAgentToolCall" ->
            collab_fields ~thread_id ~status ~input ~metadata
              ~output
        | _ -> []
      in
      Some
        (obj
           ([ ("id", s (str_field_default "id" fallback_id content));
              ("type", s (tool_item_type name));
              ("status", s status);
              ("tool", s name);
              ("name", s name) ]
           @ special
           @ opt_field "arguments" input
           @ (match input with
              | Some input -> (
                  match str_field "command" input with
                  | Some command -> [ ("command", s command) ]
                  | None -> [])
              | None -> [])
           @ (if output <> "" then
                [ ("output", s output);
                  ("aggregatedOutput", s output) ]
              else [])
           @ media_fields
               (match
                  Option.bind state (Json.find "content")
                with
                | Some (Json.Array items) ->
                    List.filter
                      (fun item ->
                        str_field "mime" item <> None
                        || str_field "mediaType" item <> None
                        ||
                        match str_field "type" item with
                        | Some ("file" | "image" | "video") ->
                            true
                        | _ -> false)
                      items
                | _ -> [])
           @ (match
                Option.bind state (Json.find "error")
              with
              | Some error ->
                  [ ( "error",
                      obj
                        [ ( "message",
                            s
                              (str_field_default "message"
                                 "tool failed" error) ) ] ) ]
              | None -> [])))
  | Some "compaction" ->
      Some
        (obj
           [ ("id", s fallback_id);
             ("type", s "contextCompaction");
             ("status", s "completed") ])
  | _ -> None

(* One user message opens a turn; following assistant
   messages' content items belong to it, in message order
   (the waterfall renders turn items in array order and
   turns by startedAt: user, assistant, user, assistant).
   Turn id is the user message id, the same id turn/start
   returns and the live userMessage echo carries, so live
   notifications and history agree. completedAt comes from
   the last assistant message; without it the front-end
   snapshot merge refuses to settle a live turn and the
   composer row stays "waiting" (user 2026-12-31). A turn
   whose assistant has no completed time yet is honestly
   inProgress, not completed. *)
let turns_of_messages ~thread_id messages =
  let turns = ref [] in
  let current = ref None in
  let flush () =
    match !current with
    | Some (id, started, completed, items) ->
        turns :=
          obj
            ([ ("id", s id);
               ("threadId", s thread_id);
               ( "status",
                 s
                   (if completed <> None then "completed"
                    else "inProgress") );
               ("items", Json.Array (List.rev items)) ]
            @ opt_field "startedAt" started
            @ opt_field "completedAt" completed)
          :: !turns;
        current := None
    | None -> ()
  in
  List.iter
    (fun message ->
      let id = str_field_default "id" "" message in
      let time = Json.find "time" message in
      let created =
        Option.bind time (fun t -> ms_to_s (Json.find "created" t))
      in
      match str_field "type" message with
      | Some "user" ->
          flush ();
          let files =
            match Json.find "files" message with
            | Some (Json.Array files) -> files
            | _ -> []
          in
          let item =
            user_item ~files ~id ~turn_id:id ~thread_id
              ~text:(str_field_default "text" "" message)
              ~started_at:created
          in
          current := Some (id, created, None, [ item ])
      | Some "assistant" ->
          let items =
            match Json.find "content" message with
            | Some (Json.Array contents) ->
                List.filter_map
                  (fun (index, content) ->
                    item_of_content ~thread_id ~message_id:id
                      ~index content)
                  (List.mapi (fun i c -> (i, c)) contents)
            | _ -> []
          in
          let completed =
            match
              Option.bind time (fun t ->
                  ms_to_s (Json.find "completed" t))
            with
            | Some _ as value -> value
            | None ->
                (* settled without a completed stamp (error /
                   interrupt paths): finish marks the end *)
                if Json.find "finish" message <> None then created
                else None
          in
          (match !current with
           | Some (turn_id, started, _, existing) ->
               current :=
                 Some
                   ( turn_id,
                     started,
                     completed,
                     List.rev items @ existing )
           | None ->
               current :=
                 Some (id, created, completed, List.rev items))
      | Some "compaction" ->
          let item =
            obj
              [ ("id", s id);
                ("type", s "contextCompaction");
                ( "status",
                  s
                    (match str_field "status" message with
                     | Some "running" -> "inProgress"
                     | _ -> "completed") ) ]
          in
          (match !current with
           | Some (turn_id, started, completed, existing) ->
               current :=
                 Some (turn_id, started, completed, item :: existing)
           | None -> current := Some (id, created, created, [ item ]))
      | _ -> ())
    messages;
  flush ();
  List.rev !turns

let fetch_messages dispatch session_id =
  (* message list caps limit at 200; walk the next cursor
     for longer histories (bounded, history view only) *)
  let rec go cursor acc pages =
    if pages <= 0 then Ok (List.rev acc)
    else
      let query =
        [ ("limit", "200"); ("order", "asc") ]
        @ (match cursor with
           | Some cursor -> [ ("cursor", cursor) ]
           | None -> [])
      in
      match
        dispatch ~method_:"GET"
          ~path:("/api/session/" ^ session_id ^ "/message")
          ~query ~body:""
      with
      | Some (status, json) when status >= 200 && status < 300 -> (
          let data =
            match Json.find "data" json with
            | Some (Json.Array items) -> items
            | _ -> []
          in
          let next =
            match Json.find "cursor" json with
            | Some cursor -> str_field "next" cursor
            | None -> None
          in
          let acc = List.rev data @ acc in
          match next with
          | Some next when data <> [] && List.length data >= 200 ->
              go (Some next) acc (pages - 1)
          | _ -> Ok (List.rev acc))
      | Some (status, json) ->
          Error
            (Printf.sprintf "message list failed (%d): %s" status
               (str_field_default "message" "" json))
      | None -> Error "no ococ route for message list"
  in
  go None [] 25

(* --- external CLI session stores (user 2027-01-01: cxu-web
   history tabs for external CLIs were honestly empty; scan
   the CLIs' own on-disk session stores read-only so the
   tab lists real history). Only formats we can parse
   without guessing are backed: claude/codebuddy
   (~/.claude/projects/<slug>/<id>.jsonl), codex
   (~/.codex/sessions|archived_sessions/**/rollout-*.jsonl),
   pi (~/.pi/agent/sessions/<slug>/*.jsonl), copilot
   (~/.copilot/session-state/<id>/events.jsonl), agy/gemini
   (~/.gemini/tmp/<hash>/chats/session-*.json). Other tabs
   (grok/kiro/auggie/cline/command-code/muse/kilo) have no
   documented plain-text store we can read, so they stay
   honestly empty. Nothing here writes to a store; thread
   ids are ext:<backend>:<raw id> and are only ever matched
   against scanned records, never turned into a path. *)

type ext_record = {
  ext_backend : string;
  ext_raw_id : string;
  ext_path : string;
  ext_title : string option;
  ext_cwd : string option;
  ext_model : string option;
  ext_created : float;
  ext_updated : float;
  ext_messages : (string * string * float option) list;
}

let ext_home () =
  match Sys.getenv_opt "HOME" with
  | Some home when home <> "" -> Some home
  | _ -> Sys.getenv_opt "USERPROFILE"

let ext_join parts =
  List.fold_left Filename.concat (List.hd parts) (List.tl parts)

let ext_store_roots backend archived =
  match ext_home () with
  | None -> []
  | Some home -> (
      let env_dir name fallback =
        match Sys.getenv_opt name with
        | Some dir when dir <> "" -> dir
        | _ -> ext_join (home :: fallback)
      in
      match backend with
      | "claude" ->
          [ Filename.concat
              (env_dir "CLAUDE_CONFIG_DIR" [ ".claude" ])
              "projects" ]
      | "codebuddy" -> [ ext_join [ home; ".codebuddy"; "projects" ] ]
      | "codex" ->
          [ Filename.concat (env_dir "CODEX_HOME" [ ".codex" ])
              (if archived then "archived_sessions" else "sessions") ]
      | "pi" when not archived ->
          [ ext_join [ home; ".pi"; "agent"; "sessions" ] ]
      | "copilot" when not archived ->
          [ ext_join [ home; ".copilot"; "session-state" ] ]
      | "agy" when not archived ->
          [ ext_join [ home; ".gemini"; "tmp" ] ]
      | _ -> [])

let ext_supported backend =
  List.mem backend
    [ "claude"; "codebuddy"; "codex"; "pi"; "copilot"; "agy" ]

(* ISO-8601 UTC (2026-12-31T12:00:00.123Z) -> epoch seconds;
   offsets other than Z are ignored (stores write UTC). *)
let ext_parse_iso text =
  let int_at start len =
    if start + len <= String.length text then
      int_of_string_opt (String.sub text start len)
    else None
  in
  match
    ( int_at 0 4, int_at 5 2, int_at 8 2, int_at 11 2,
      int_at 14 2, int_at 17 2 )
  with
  | Some y, Some mo, Some d, Some h, Some mi, Some sec
    when String.length text >= 19 && text.[4] = '-'
         && text.[10] = 'T' ->
      let days =
        let y = if mo <= 2 then y - 1 else y in
        let era = (if y >= 0 then y else y - 399) / 400 in
        let yoe = y - (era * 400) in
        let mp = (mo + 9) mod 12 in
        let doy = ((153 * mp) + 2) / 5 + d - 1 in
        let doe = (yoe * 365) + (yoe / 4) - (yoe / 100) + doy in
        (era * 146097) + doe - 719468
      in
      Some
        (float_of_int
           ((days * 86400) + (h * 3600) + (mi * 60) + sec))
  | _ -> None

let ext_ts json =
  match Json.find "timestamp" json with
  | Some (Json.String text) -> ext_parse_iso text
  | Some (Json.Number text) -> (
      match float_of_string_opt text with
      | Some value when value > 1e12 -> Some (value /. 1000.)
      | Some value -> Some value
      | None -> None)
  | _ -> None

let ext_text_of_content = function
  | Some (Json.String text) -> text
  | Some (Json.Array blocks) ->
      blocks
      |> List.filter_map (fun block ->
             match str_field "type" block with
             | Some ("text" | "input_text" | "output_text") ->
                 str_field "text" block
             | _ -> None)
      |> String.concat "\n"
  | _ -> ""

let ext_clean_title text =
  let text =
    text |> String.split_on_char '\n'
    |> List.map String.trim
    |> List.filter (fun line -> line <> "")
    |> String.concat " "
  in
  if String.length text <= 80 then text
  else
    let rec cut i =
      if i <= 0 then 0
      else if Char.code text.[i] land 0xC0 = 0x80 then cut (i - 1)
      else i
    in
    String.sub text 0 (cut 80) ^ "…"

let ext_injected_context text =
  let trimmed = String.trim text in
  starts_with "<environment_context>" trimmed
  || starts_with "# AGENTS.md instructions" trimmed
  || starts_with "<user_instructions>" trimmed

(* Collect candidate store files under [root], bounded:
   depth 4, at most 2000 files, newest first by mtime so
   the list cap keeps recent history. *)
let ext_collect_files backend root =
  let suffix_ok name =
    if backend = "agy" then Filename.check_suffix name ".json"
    else Filename.check_suffix name ".jsonl"
  in
  let acc = ref [] in
  let rec walk depth dir =
    if depth <= 4 && List.length !acc < 4000 then
      match Sys.readdir dir with
      | exception Sys_error _ -> ()
      | names ->
          Array.iter
            (fun name ->
              let path = Filename.concat dir name in
              match
                (try Some (Unix.stat path) with _ -> None)
              with
              | Some st when st.Unix.st_kind = Unix.S_DIR ->
                  walk (depth + 1) path
              | Some st when suffix_ok name ->
                  acc :=
                    (path, st.Unix.st_mtime, st.Unix.st_size)
                    :: !acc
              | _ -> ())
            names
  in
  walk 0 root;
  !acc
  |> List.sort (fun (_, a, _) (_, b, _) -> compare b a)
  |> List.filteri (fun i _ -> i < 2000)

let ext_read_lines path cap =
  match open_in_bin path with
  | exception Sys_error _ -> []
  | ic ->
      let lines = ref [] in
      let bytes = ref 0 in
      (try
         while !bytes < cap do
           let line = input_line ic in
           bytes := !bytes + String.length line + 1;
           lines := line :: !lines
         done
       with End_of_file -> ());
      close_in_noerr ic;
      List.rev !lines

let ext_parse_file backend path mtime ~full =
  let cap = if full then 16 * 1024 * 1024 else 512 * 1024 in
  let entries =
    if backend = "agy" then
      (* gemini chat file: one JSON object with a messages
         array (or, in some versions, JSONL lines) *)
      let text =
        String.concat "\n" (ext_read_lines path cap)
      in
      match Json.parse text with
      | Ok json -> (
          match Json.find "messages" json with
          | Some (Json.Array messages) -> json :: messages
          | _ -> [ json ])
      | Error _ ->
          ext_read_lines path cap
          |> List.filter_map (fun line ->
                 match Json.parse line with
                 | Ok json -> Some json
                 | Error _ -> None)
    else
      ext_read_lines path cap
      |> List.filter_map (fun line ->
             if String.trim line = "" then None
             else
               match Json.parse line with
               | Ok json -> Some json
               | Error _ -> None)
  in
  let raw_id = ref None in
  let cwd = ref None in
  let model = ref None in
  let title = ref None in
  let created = ref None in
  let messages = ref [] in
  let set_once slot value =
    match (!slot, value) with
    | None, Some _ -> slot := value
    | _ -> ()
  in
  let push role text ts =
    let text = String.trim text in
    if text <> "" && not (ext_injected_context text) then
      messages := (role, text, ts) :: !messages
  in
  List.iter
    (fun entry ->
      let ts = ext_ts entry in
      set_once created ts;
      set_once cwd (str_field "cwd" entry);
      set_once raw_id (str_field "sessionId" entry);
      match (backend, str_field "type" entry) with
      | ("claude" | "codebuddy"), Some "summary" ->
          set_once title (str_field "summary" entry)
      | ("claude" | "codebuddy"), Some "ai-title" ->
          set_once title (str_field "aiTitle" entry)
      | ("claude" | "codebuddy"), Some ("user" | "assistant") ->
          if Json.find "isMeta" entry <> Some (Json.Bool true)
          then (
            match Json.find "message" entry with
            | Some message ->
                set_once model (str_field "model" message);
                let role =
                  str_field_default "role" "user" message
                in
                if role = "user" || role = "assistant" then
                  push role
                    (ext_text_of_content
                       (Json.find "content" message))
                    ts
            | None -> ())
      | "codex", Some "session_meta" -> (
          match Json.find "payload" entry with
          | Some payload ->
              set_once raw_id (str_field "id" payload);
              set_once cwd (str_field "cwd" payload);
              set_once created (ext_ts payload)
          | None -> ())
      | "codex", Some "turn_context" -> (
          match Json.find "payload" entry with
          | Some payload ->
              set_once cwd (str_field "cwd" payload);
              set_once model (str_field "model" payload)
          | None -> ())
      | "codex", Some "response_item" -> (
          match Json.find "payload" entry with
          | Some payload
            when str_field "type" payload = Some "message" ->
              let role = str_field_default "role" "" payload in
              if role = "user" || role = "assistant" then
                push role
                  (ext_text_of_content
                     (Json.find "content" payload))
                  ts
          | _ -> ())
      | "pi", Some "session" ->
          set_once raw_id (str_field "id" entry);
          set_once cwd (str_field "cwd" entry)
      | "pi", Some "model_change" ->
          set_once model (str_field "modelId" entry)
      | "pi", Some "message" -> (
          match Json.find "message" entry with
          | Some message ->
              let role = str_field_default "role" "" message in
              if role = "user" || role = "assistant" then
                push role
                  (ext_text_of_content
                     (Json.find "content" message))
                  (match ext_ts message with
                   | Some _ as value -> value
                   | None -> ts)
          | None -> ())
      | "copilot", Some "session.start" -> (
          match Json.find "data" entry with
          | Some data ->
              set_once raw_id (str_field "sessionId" data);
              (match Json.find "context" data with
               | Some context ->
                   set_once cwd (str_field "cwd" context)
               | None -> ())
          | None -> ())
      | "copilot", Some ("user.message" | "assistant.message") -> (
          match Json.find "data" entry with
          | Some data ->
              let role =
                if str_field "type" entry = Some "user.message"
                then "user"
                else "assistant"
              in
              push role
                (str_field_default "content" "" data)
                ts
          | None -> ())
      | "agy", Some ("user" | "gemini" | "model") ->
          let role =
            if str_field "type" entry = Some "user" then "user"
            else "assistant"
          in
          let text =
            match Json.find "content" entry with
            | Some (Json.String text) -> text
            | Some (Json.Array parts) ->
                parts
                |> List.filter_map (fun part ->
                       match part with
                       | Json.String text -> Some text
                       | _ -> str_field "text" part)
                |> String.concat "\n"
            | _ -> ""
          in
          push role text ts
      | _ -> ())
    entries;
  let messages = List.rev !messages in
  let raw_id =
    match !raw_id with
    | Some id when id <> "" -> id
    | _ ->
        let base = Filename.basename path in
        let base =
          try Filename.chop_extension base with _ -> base
        in
        if backend = "copilot" then
          Filename.basename (Filename.dirname path)
        else base
  in
  let title =
    match !title with
    | Some text when String.trim text <> "" ->
        Some (ext_clean_title text)
    | _ ->
        messages
        |> List.find_map (fun (role, text, _) ->
               if role = "user" then Some (ext_clean_title text)
               else None)
  in
  { ext_backend = backend;
    ext_raw_id = raw_id;
    ext_path = path;
    ext_title = title;
    ext_cwd = !cwd;
    ext_model = !model;
    ext_created = Option.value !created ~default:mtime;
    ext_updated = mtime;
    ext_messages = messages }

(* List scans are cached briefly: the history tab refetches
   on every open/search keystroke and a store can hold
   hundreds of files. 5s keeps new sessions appearing
   promptly without rescanning per keystroke. *)
let ext_list_cache :
    (string, float * ext_record list) Hashtbl.t =
  Hashtbl.create 8

let ext_scan backend archived =
  let key = backend ^ if archived then ":archived" else "" in
  let now = now_s () in
  match Hashtbl.find_opt ext_list_cache key with
  | Some (at, records) when now -. at < 5. -> records
  | _ ->
      let records =
        ext_store_roots backend archived
        |> List.concat_map (ext_collect_files backend)
        |> List.map (fun (path, mtime, _size) ->
               ext_parse_file backend path mtime ~full:false)
        |> List.filter (fun record ->
               record.ext_messages <> [])
        |> List.sort (fun a b ->
               compare b.ext_updated a.ext_updated)
      in
      Hashtbl.replace ext_list_cache key (now, records);
      records

let ext_thread_id record =
  "ext:" ^ record.ext_backend ^ ":" ^ record.ext_raw_id

let ext_parse_thread_id thread_id =
  match String.split_on_char ':' thread_id with
  | "ext" :: backend :: rest when rest <> [] ->
      Some (backend, String.concat ":" rest)
  | _ -> None

let ext_find thread_id =
  match ext_parse_thread_id thread_id with
  | Some (backend, raw_id) when ext_supported backend ->
      let matches record =
        record.ext_raw_id = raw_id
        || Filename.basename record.ext_path = raw_id
      in
      (match
         List.find_opt matches (ext_scan backend false)
       with
       | Some _ as found -> found
       | None -> List.find_opt matches (ext_scan backend true))
      |> Option.map (fun record ->
             (* re-parse the one file in full for the read *)
             let mtime =
               try (Unix.stat record.ext_path).Unix.st_mtime
               with _ -> record.ext_updated
             in
             ext_parse_file backend record.ext_path mtime
               ~full:true)
  | _ -> None

let ext_thread_json record =
  obj
    ([ ("id", s (ext_thread_id record));
       ("status", s "idle");
       ("historyMode", s "legacy");
       ("cliBackend", s record.ext_backend);
       ("source", s "external-store") ]
    @ opt_str "name" record.ext_title
    @ opt_str "title" record.ext_title
    @ opt_str "preview" record.ext_title
    @ opt_str "cwd" record.ext_cwd
    @ [ ("createdAt", num record.ext_created);
        ("updatedAt", num record.ext_updated);
        ("recencyAt", num record.ext_updated) ]
    @ opt_str "model" record.ext_model)

let ext_turns record =
  let thread_id = ext_thread_id record in
  let turns = ref [] in
  let current = ref None in
  let counter = ref 0 in
  let flush () =
    match !current with
    | Some (id, started, items) ->
        turns :=
          obj
            ([ ("id", s id);
               ("threadId", s thread_id);
               ("status", s "completed");
               ("items", Json.Array (List.rev items)) ]
            @ opt_field "startedAt"
                (Option.map num started)
            @ opt_field "completedAt"
                (Option.map num started))
          :: !turns;
        current := None
    | None -> ()
  in
  List.iter
    (fun (role, text, ts) ->
      incr counter;
      let item_id =
        Printf.sprintf "%s:%d" thread_id !counter
      in
      if role = "user" then (
        flush ();
        let item =
          user_item ~files:[] ~id:item_id ~turn_id:item_id ~thread_id
            ~text ~started_at:(Option.map num ts)
        in
        current := Some (item_id, ts, [ item ]))
      else
        let item =
          obj
            [ ("id", s item_id);
              ("type", s "agentMessage");
              ("status", s "completed");
              ("text", s text) ]
        in
        match !current with
        | Some (id, started, items) ->
            current := Some (id, started, item :: items)
        | None -> current := Some (item_id, ts, [ item ]))
    record.ext_messages;
  flush ();
  List.rev !turns

let ext_list_json backend params =
  let limit =
    match Json.find "limit" params with
    | Some value -> (
        match Json.as_int value with
        | Some n when n > 0 -> min n 200
        | _ -> 50)
    | None -> 50
  in
  let archived =
    match Json.find "archived" params with
    | Some (Json.Bool value) -> value
    | _ -> false
  in
  let search =
    match str_field "searchTerm" params with
    | Some term when String.trim term <> "" ->
        Some (String.lowercase_ascii (String.trim term))
    | _ -> None
  in
  let contains_ci haystack needle =
    let haystack = String.lowercase_ascii haystack in
    let lh = String.length haystack
    and ln = String.length needle in
    let rec go i =
      i + ln <= lh
      && (String.sub haystack i ln = needle || go (i + 1))
    in
    ln = 0 || go 0
  in
  let records =
    if ext_supported backend then ext_scan backend archived
    else []
  in
  let records =
    match search with
    | None -> records
    | Some needle ->
        List.filter
          (fun record ->
            contains_ci
              (Option.value record.ext_title ~default:"")
              needle
            || contains_ci
                 (Option.value record.ext_cwd ~default:"")
                 needle)
          records
  in
  let page = List.filteri (fun i _ -> i < limit) records in
  obj
    [ ("data", Json.Array (List.map ext_thread_json page));
      ("nextCursor", Json.Null) ]

(* Resume argv for opening the external session in its own
   CLI TUI (thread/tui/start). Unknown CLIs stay fresh. *)
let ext_resume_args record =
  match record.ext_backend with
  | "claude" | "codebuddy" | "copilot" ->
      [ "--resume"; record.ext_raw_id ]
  | "codex" -> [ "resume"; record.ext_raw_id ]
  | "pi" -> [ "--session"; record.ext_path ]
  | _ -> []

(* --- RPC --- *)

(* Turn ids are user message ids. The adapter mints the
   prompt id itself so the turn id is known (and registered
   for event translation) before admission. *)
let mint_turn_id () =
  Printf.sprintf "msg_cxu%013.0f%04d" (now_s () *. 1000.)
    (Random.int 10000)

type conn_state = {
  watched : (string, unit) Hashtbl.t;
  (* session id -> current turn id *)
  turns : (string, string) Hashtbl.t;
  (* item id -> accumulated streamed text *)
  item_text : (string, Buffer.t) Hashtbl.t;
  (* tool item id -> tool name (only tool.input.started
     carries it; called/success/failed do not) *)
  tool_names : (string, string) Hashtbl.t;
  (* tool item id -> called input (plan/collab fields are
     built from it again at completion) *)
  tool_inputs : (string, Json.t) Hashtbl.t;
  (* notifications minted inside an RPC (the userMessage
     echo), flushed by handle_ws_message around the result
     in the original back-end's emit order *)
  mutable pending_notifications : Json.t list;
  (* notifications flushed after the rpc.result (slash
     command turn/completed: sent before the result, the
     front-end creates the running turn from the result and
     never settles it) *)
  mutable post_notifications : Json.t list;
  mutable heartbeat_seq : int;
  mutable last_heartbeat : float;
  (* terminal subscriptions: this connection's identity and
     its envelope sink, set by handle_ws_message so PTY
     output can push terminal/data outside an RPC *)
  conn_id : int;
  mutable send_envelope : (Json.t -> unit) option;
  (* permission request id -> session id, recorded when a
     permission.asked event is projected to this connection
     as a codex.serverRequest approval card, so the
     serverResponse reply can reach the ococ permission
     reply route for the right session *)
  pending_permissions : (string, string) Hashtbl.t;
  (* session id -> last permission preset key applied from
     turn/thread approvalPolicy+sandbox, so the session
     rules PATCH only fires on an actual preset change *)
  applied_presets : (string, string) Hashtbl.t;
}

let next_conn_id = ref 0

let make_conn_state () =
  incr next_conn_id;
  { watched = Hashtbl.create 8;
    turns = Hashtbl.create 8;
    item_text = Hashtbl.create 16;
    tool_names = Hashtbl.create 16;
    tool_inputs = Hashtbl.create 16;
    pending_notifications = [];
    post_notifications = [];
    heartbeat_seq = 0;
    last_heartbeat = 0.;
    conn_id = !next_conn_id;
    send_envelope = None;
    pending_permissions = Hashtbl.create 8;
    applied_presets = Hashtbl.create 8 }

let notification method_ params =
  obj
    [ ("type", s "codex.notification");
      ("message", obj [ ("method", s method_); ("params", params) ]) ]

(* Live WS connections, for server-initiated notifications
   that are not tied to one RPC (setting-assistant receipt /
   openPreview, original notifySettingAssistantReceipt /
   notifySettingAssistantPreview broadcast to the owner's
   clients; ococ web is single-owner). Registered on the
   first envelope, dropped on conn_closed. *)
let ws_conns : (int, Json.t -> unit) Hashtbl.t = Hashtbl.create 8
let ws_conns_mutex = Mutex.create ()

let ws_register state send =
  Mutex.lock ws_conns_mutex;
  Hashtbl.replace ws_conns state.conn_id send;
  Mutex.unlock ws_conns_mutex

let ws_unregister state =
  Mutex.lock ws_conns_mutex;
  Hashtbl.remove ws_conns state.conn_id;
  Mutex.unlock ws_conns_mutex

(* Returns how many live clients the envelope went to. *)
let broadcast_notification method_ params =
  let envelope = notification method_ params in
  Mutex.lock ws_conns_mutex;
  let sends =
    Hashtbl.fold (fun _ send acc -> send :: acc) ws_conns []
  in
  Mutex.unlock ws_conns_mutex;
  List.fold_left
    (fun count send ->
      try
        send envelope;
        count + 1
      with _ -> count)
    0 sends

(* Original notifyCommandCenterGroupChanged: member
   add/update/remove, message creation and delivery-state
   changes push thread/commandCenter/groupUpdated
   {ownerId, at} to the owner's clients, coalesced with a
   300ms trailing throttle (a burst collapses into one
   notification 300ms after the last change). ococ web is
   single-owner, so ownerId is "local". The front-end
   (useSocketPipeline / useCommandCenterGroup) refetches
   the group snapshot on this event. *)
let group_notify_mutex = Mutex.create ()
let group_notify_deadline = ref 0.
let group_notify_pending = ref false

let notify_group_changed () =
  Mutex.lock group_notify_mutex;
  group_notify_deadline := now_s () +. 0.3;
  let spawn = not !group_notify_pending in
  if spawn then group_notify_pending := true;
  Mutex.unlock group_notify_mutex;
  if spawn then
    ignore
      (Thread.create
         (fun () ->
           let rec wait () =
             Mutex.lock group_notify_mutex;
             let remaining = !group_notify_deadline -. now_s () in
             if remaining <= 0. then begin
               group_notify_pending := false;
               Mutex.unlock group_notify_mutex
             end
             else begin
               Mutex.unlock group_notify_mutex;
               Thread.delay (min remaining 0.05);
               wait ()
             end
           in
           wait ();
           ignore
             (broadcast_notification
                "thread/commandCenter/groupUpdated"
                (obj
                   [ ("ownerId", s "local");
                     ("at", num (now_s () *. 1000.)) ])))
         ())

(* --- permission presets + approval cards (cxu 节4) ---

   The copied front-end sends a permission preset on every
   thread/start (sandbox + approvalPolicy) and turn/start
   (sandboxPolicy + approvalPolicy), from shared
   permissionPresets: readonlyAsk / workspaceAsk / fullAsk
   are approvalPolicy "on-request" with read-only /
   workspace-write / danger-full-access sandboxes,
   dangerBypass is "never" + danger-full-access. ococ has
   no per-turn approval policy; the same semantics live in
   session permission rules (PATCH /api/session/:id
   permissions, last match wins over agent/config rules),
   mapped exactly like the TUI /cxu-access presets so web
   and TUI agree on what asks. Without this mapping the
   web preset was decorative: ococ defaults allow-all, so
   no permission.asked ever fired and no approval card
   could appear. dangerBypass allows the managed actions
   explicitly (the user confirmed the bypass in the web
   UI); savm-safe and other managed-tool safeguards still
   block underneath, as the preset description promises. *)
let preset_rule action effect =
  obj
    [ ("action", s action); ("resource", s "*");
      ("effect", s effect) ]

let permission_preset_of_params params =
  match str_field "approvalPolicy" params with
  | None -> None
  | Some approval ->
      let sandbox =
        match str_field "sandbox" params with
        | Some sandbox -> sandbox
        | None -> (
            match Json.find "sandboxPolicy" params with
            | Some policy -> (
                match str_field "type" policy with
                | Some "readOnly" -> "read-only"
                | Some "workspaceWrite" -> "workspace-write"
                | Some "dangerFullAccess" -> "danger-full-access"
                | _ -> "")
            | None -> "")
      in
      let key = approval ^ "/" ^ sandbox in
      let rules =
        match (approval, sandbox) with
        | "never", _ ->
            List.map
              (fun action -> preset_rule action "allow")
              [ "read"; "grep"; "glob"; "edit"; "shell";
                "external_directory"; "webfetch" ]
        | "on-request", "read-only" ->
            [ preset_rule "*" "ask"; preset_rule "read" "allow";
              preset_rule "grep" "allow";
              preset_rule "glob" "allow";
              preset_rule "edit" "deny";
              preset_rule "shell" "deny";
              preset_rule "external_directory" "deny" ]
        | "on-request", "danger-full-access" ->
            [ preset_rule "edit" "ask";
              preset_rule "shell" "ask";
              preset_rule "external_directory" "allow";
              preset_rule "webfetch" "ask" ]
        | "on-request", _ ->
            (* workspace-write, and the safe default for an
               unrecognized sandbox under on-request *)
            [ preset_rule "edit" "allow";
              preset_rule "shell" "ask";
              preset_rule "external_directory" "ask";
              preset_rule "webfetch" "ask" ]
        | _ -> []
      in
      if rules = [] then None else Some (key, rules)

let apply_permission_preset dispatch state ~thread_id params =
  match permission_preset_of_params params with
  | None -> ()
  | Some (key, rules) ->
      if Hashtbl.find_opt state.applied_presets thread_id
         <> Some key
      then begin
        Hashtbl.replace state.applied_presets thread_id key;
        ignore
          (call dispatch ~method_:"PATCH"
             ~path:("/api/session/" ^ thread_id)
             ~body:
               (obj [ ("permissions", Json.Array rules) ])
             ())
      end

(* Approval card decision -> ococ permission reply. The
   front-end answers a codex.serverRequest with a
   serverResponse envelope whose result is built by
   buildServerRequestDecisionResponse: {decision:
   accept|acceptForSession|decline|cancel} for the
   command/file-change methods this adapter issues (legacy
   approved/approved_for_session/denied/abort and the
   permissions {permissions, scope} shape are accepted
   too, so a card from any surface settles). accept is a
   one-time allow, acceptForSession saves the ask's
   patterns (always), decline/cancel reject with the same
   feedback the TUI rejection carries. An error result
   rejects. Returns true when a reply was dispatched. *)
let permission_decision_of_result result =
  match str_field "decision" result with
  | Some ("accept" | "approved") -> Some "once"
  | Some ("acceptForSession" | "approved_for_session") ->
      Some "always"
  | Some ("decline" | "cancel" | "denied" | "abort") ->
      Some "reject"
  | _ -> (
      match str_field "scope" result with
      | Some "session" -> Some "always"
      | Some "turn" -> (
          match Json.find "permissions" result with
          | Some (Json.Object (_ :: _)) -> Some "once"
          | _ -> Some "reject")
      | _ -> None)

let handle_server_response dispatch state envelope =
  let request_id =
    match Json.find "requestId" envelope with
    | Some (Json.String id) -> id
    | Some (Json.Number n) -> n
    | _ -> ""
  in
  if request_id = "" then false
  else
    let session_id =
      match Hashtbl.find_opt state.pending_permissions request_id with
      | Some session_id -> Some session_id
      | None ->
          (* reconnect / another tab answered: find the
             pending ask in the host list instead of
             dropping the decision on the floor *)
          (match
             call dispatch ~method_:"GET"
               ~path:"/api/permission/request" ()
           with
           | Ok json ->
               (* call unwraps the data envelope *)
               let asks =
                 match json with
                 | Json.Array items -> items
                 | _ -> (
                     match Json.find "data" json with
                     | Some (Json.Array items) -> items
                     | _ -> [])
               in
               List.find_map
                 (fun ask ->
                   if str_field "id" ask = Some request_id then
                     str_field "sessionID" ask
                   else None)
                 asks
           | Error _ -> None)
    in
    match session_id with
    | None -> false
    | Some session_id ->
        Hashtbl.remove state.pending_permissions request_id;
        let decision =
          if Json.find "error" envelope <> None
             && Json.find "error" envelope <> Some Json.Null
          then "reject"
          else
            match Json.find "result" envelope with
            | Some result -> (
                match permission_decision_of_result result with
                | Some decision -> decision
                | None -> "reject")
            | None -> "reject"
        in
        let body =
          obj
            ([ ("decision", s decision) ]
            @
            if decision = "reject" then
              [ ( "message",
                  s
                    "The user rejected permission to use this \
                     specific tool call." ) ]
            else [])
        in
        (match
           call dispatch ~method_:"POST"
             ~path:
               ("/api/session/" ^ session_id ^ "/permission/"
              ^ request_id ^ "/reply")
             ~body ()
         with
         | Ok _ -> true
         | Error _ -> false)

let input_text_and_files params =
  let texts = ref [] in
  let files = ref [] in
  (match Json.find "input" params with
   | Some (Json.Array items) ->
       List.iter
         (fun item ->
           match str_field "type" item with
           | Some "text" -> (
               match str_field "text" item with
               | Some text -> texts := text :: !texts
               | None -> ())
           | Some "localImage" -> (
               match str_field "path" item with
               | Some path ->
                   files :=
                     obj
                       [ ("uri", s ("file://" ^ path));
                         ("name", s (Filename.basename path)) ]
                     :: !files
               | None -> ())
           | Some "mention" -> (
               match str_field "path" item with
               | Some path -> texts := ("@" ^ path) :: !texts
               | None -> ())
           (* skill elements are not mapped onto prompt
              skills: an unknown skill id fails the whole
              prompt in ococ, and the front-end already
              carries the mention in text. Documented stub. *)
           | _ -> ())
         items
   | _ -> ());
  (String.concat "\n" (List.rev !texts), List.rev !files)

let thread_id_of params =
  match str_field "threadId" params with
  | Some id when id <> "" -> Ok id
  | _ -> (
      match str_field "thread_id" params with
      | Some id when id <> "" -> Ok id
      | _ -> Error "threadId is required")

let ( let* ) = Result.bind

(* --- composer slash commands (user 2027-01-01: cxu-web
   composer supports every existing /slash command) ---

   The copied cxu front-end parses its own codex-flavoured
   slash set; every other /name used to fall through as a
   plain prompt, so /models, /undo, /cxu-replay ... were
   sent to the model as text. The adapter now intercepts
   slash text on turn/start and dispatches it here, against
   the same ococ handlers the TUI drives:

   - Exec: truly executed through dispatch (model/agent/
     variant switch, compact, rename, fork, undo/redo,
     cd, diff, export, sessions, usage, kill-currentsession)
   - Server: opencode server commands (goal/init/review/
     automation + config/custom/MCP commands) through
     POST /api/session/:id/command, the session.command
     route the TUI uses; unknown names try this route too
     and only then report unknown, never reaching the model
   - Tui: panel-only commands answer with where the web
     equivalent lives or that the TUI panel is required;
     never fake-executed, never silently swallowed

   The result renders as one completed turn (user echo +
   agentMessage + turn/completed), like a TUI toast: the
   command turn itself is not persisted into history, its
   effects are. *)

type slash_kind = Slash_exec | Slash_server | Slash_tui of string

type slash_command = {
  slash_name : string;
  slash_aliases : string list;
  slash_usage : string;
  slash_description : string;
  slash_kind : slash_kind;
}

let slash_cmd ?(aliases = []) ?(usage = "") ~kind name description =
  { slash_name = name;
    slash_aliases = aliases;
    slash_usage = usage;
    slash_description = description;
    slash_kind = kind }

let tui_only where = Slash_tui where

let slash_catalog =
  [
    slash_cmd ~kind:Slash_exec ~usage:"[command]" "help"
      "List slash commands";
    slash_cmd ~kind:Slash_exec ~aliases:[ "model" ]
      ~usage:"[provider/model]" "models" "Switch model";
    slash_cmd ~kind:Slash_exec ~aliases:[ "agent" ]
      ~usage:"[name]" "agents" "Switch agent";
    slash_cmd ~kind:Slash_exec
      ~aliases:[ "variant"; "thinking"; "effort" ]
      ~usage:"[name|default]" "variants" "Switch model variant";
    slash_cmd ~kind:Slash_exec
      ~aliases:[ "session"; "resume"; "continue" ] "sessions"
      "List sessions";
    slash_cmd ~kind:Slash_exec "new" "New session";
    slash_cmd ~kind:Slash_exec "clear" "Clear session (new session)";
    slash_cmd ~kind:Slash_exec "compact" "Compact session";
    slash_cmd ~kind:Slash_exec ~usage:"<title>" "rename"
      "Rename session";
    slash_cmd ~kind:Slash_exec "fork" "Fork session";
    slash_cmd ~kind:Slash_exec "undo" "Undo previous message";
    slash_cmd ~kind:Slash_exec "redo" "Redo (clear staged undo)";
    slash_cmd ~kind:Slash_exec ~usage:"<directory>" "cd"
      "Change working directory";
    slash_cmd ~kind:Slash_exec "diff" "Show session diff";
    slash_cmd ~kind:Slash_exec "export" "Export session transcript";
    slash_cmd ~kind:Slash_exec "usage" "View usage";
    slash_cmd ~kind:Slash_exec "stats" "Usage statistics";
    slash_cmd ~kind:Slash_exec "status" "View status";
    slash_cmd ~kind:Slash_exec "kill-currentsession"
      "Stop the other terminal driving this session";
    slash_cmd ~kind:Slash_server
      ~usage:"[objective|pause|resume|clear]" "goal"
      "Keep working until an objective is met";
    slash_cmd ~kind:Slash_server "init" "Guided AGENTS.md setup";
    slash_cmd ~kind:Slash_server
      ~usage:"[commit|branch|pr]" "review" "Review changes";
    slash_cmd ~kind:Slash_server ~usage:"[args]" "automation"
      "Create/list/update automations";
    slash_cmd
      ~kind:
        (tui_only
           "Connect providers in the TUI with /connect, or add \
            a relay in Settings > Relay here.")
      ~aliases:[ "login"; "auth" ] "connect"
      "Connect an integration";
    slash_cmd
      ~kind:
        (tui_only
           "MCP servers are managed in the TUI (/mcps); this web \
            build has no MCP panel yet.")
      ~aliases:[ "mcp" ] "mcps" "MCP servers";
    slash_cmd
      ~kind:(tui_only "Skills are listed in the TUI (/skills).")
      "skills" "Skills";
    slash_cmd
      ~kind:
        (tui_only
           "Plugins are toggled in the TUI (/plugins); installed \
            plugin commands still run from here by name where \
            they are server commands.")
      "plugins" "Plugins";
    slash_cmd
      ~kind:
        (tui_only
           "Themes switch in the TUI (/themes); the web theme \
            follows Settings here.")
      ~aliases:[ "theme" ] "themes" "Switch theme";
    slash_cmd
      ~kind:
        (tui_only
           "Web settings live under Settings (Relay / Gateway \
            Stats / About); full settings are in the TUI \
            (/settings).")
      "settings" "Open settings";
    slash_cmd
      ~kind:
        (tui_only
           "The external editor is a TUI surface (/editor); type \
            directly in the composer here.")
      "editor" "Open editor";
    slash_cmd
      ~kind:
        (tui_only
           "Jump-to-message is in the TUI (/timeline); scroll the \
            waterfall here.")
      "timeline" "Jump to message";
    slash_cmd
      ~kind:
        (tui_only
           "Find-in-session is in the TUI (/find); use the \
            browser find here.")
      "find" "Find in session";
    slash_cmd
      ~kind:
        (tui_only
           "Use the copy button on the message here; /copy is \
            the TUI form.")
      "copy" "Copy last assistant message";
    slash_cmd
      ~kind:
        (tui_only
           "Use the terminal tab / Switch to TUI here; /terminal \
            opens one in the TUI.")
      "terminal" "New terminal";
    slash_cmd
      ~kind:
        (tui_only
           "Workspaces are managed in the TUI (/worktrees); \
            change directory with /cd here.")
      ~aliases:[ "worktree" ] "worktrees" "Manage workspaces";
    slash_cmd
      ~kind:
        (tui_only
           "Open another session from Conversations here; \
            /open is the TUI picker.")
      ~aliases:[ "projects"; "project" ] "open"
      "Open session or project";
    slash_cmd
      ~kind:
        (tui_only
           "The automations dialog is in the TUI (/automations); \
            /automation runs the server command here.")
      "automations" "Automations";
    slash_cmd
      ~kind:(tui_only "Release highlights show in the TUI.")
      "highlights" "Show release highlights";
    slash_cmd
      ~kind:
        (tui_only
           "Update from the TUI (/update) or reinstall; the web \
            cannot replace the binary.")
      "update" "Update OpenCode";
    slash_cmd
      ~kind:
        (tui_only
           "Device pairing is in the TUI (/pair); you are already \
            in the web UI.")
      ~aliases:[ "web" ] "pair" "Pair device";
    slash_cmd
      ~kind:(tui_only "Restart the service from the TUI (/restart).")
      "restart" "Restart service";
    slash_cmd
      ~kind:
        (tui_only
           "Reload configuration from the TUI (/reload); relay \
            edits here hot-sync on save.")
      "reload" "Reload configuration";
    slash_cmd
      ~kind:(tui_only "Debug info is in the TUI (/debug).")
      "debug" "View debug info";
    slash_cmd
      ~kind:
        (tui_only
           "Close the browser tab; /exit quits the TUI.")
      ~aliases:[ "quit"; "q" ] "exit" "Exit the app";
    slash_cmd
      ~kind:
        (tui_only
           "Global memory toggles in the TUI (/memory on|off|status).")
      ~usage:"on|off|status" "memory" "Global memory";
    slash_cmd
      ~kind:(tui_only "The FPS counter is a TUI surface (/fps).")
      ~usage:"on|off|status" "fps" "Show FPS";
    slash_cmd
      ~kind:
        (tui_only
           "Info-bar icon meanings are explained in the TUI \
            (/icon-mean).")
      "icon-mean" "Icon meanings";
    slash_cmd
      ~kind:
        (tui_only
           "File preview opens from file paths in the waterfall \
            here; /files is the TUI picker.")
      ~usage:"[path]" "files" "Preview file";
    slash_cmd
      ~kind:
        (tui_only
           "Ask side questions in the side chat here (/btw opens \
            it); the TUI form answers inline.")
      ~usage:"<question>" "btw" "Ask a side question";
    (* cxu plugin panels: web equivalents where they exist *)
    slash_cmd
      ~kind:
        (tui_only
           "Relays are edited in Settings > Relay here (same \
            cxu.json, hot-synced); /cxu-replay is the TUI panel.")
      "cxu-replay" "CxU relay panel";
    slash_cmd
      ~kind:(tui_only "The git panel is in the TUI (/cxu-git).")
      "cxu-git" "CxU git panel";
    slash_cmd
      ~kind:
        (tui_only
           "Use the explorer workspace tab here; /cxu-explorer \
            is the TUI panel.")
      "cxu-explorer" "CxU explorer panel";
    slash_cmd
      ~kind:
        (tui_only
           "CxU themes apply in the TUI (/cxu-theme); web theme \
            follows Settings here.")
      "cxu-theme" "CxU theme panel";
    slash_cmd
      ~kind:
        (tui_only
           "Language switches in the TUI (/cxu-lang); the web \
            language selector is in the top bar.")
      "cxu-lang" "CxU language panel";
    slash_cmd
      ~kind:
        (tui_only
           "Permission presets are set in the TUI (/cxu-access).")
      "cxu-access" "CxU permission presets";
    slash_cmd
      ~kind:
        (tui_only
           "You are already in cxu-web; /cxu-web toggles it from \
            the TUI.")
      "cxu-web" "CxU web UI";
    slash_cmd
      ~kind:
        (tui_only
           "Cheap-model compaction is configured in the TUI \
            (/cxu-save); /compact here uses the session model.")
      "cxu-save" "CxU cheap compaction";
    slash_cmd
      ~kind:
        (tui_only
           "Relay sharing import/export lives in Settings > \
            Relay here; /cxu-share is the TUI form.")
      "cxu-share" "CxU relay share";
    slash_cmd
      ~kind:
        (tui_only
           "Split view is a TUI layout (/cxu-splitview); open a \
            second tab here.")
      "cxu-splitview" "CxU split view";
    slash_cmd
      ~kind:(tui_only "The logo badge is set in the TUI (/cxu-logo).")
      "cxu-logo" "CxU logo";
    slash_cmd
      ~kind:(tui_only "Tips are a TUI surface (/cxu-tips).")
      "cxu-tips" "CxU tips";
    slash_cmd
      ~kind:
        (tui_only
           "External-CLI relay toggles are in the TUI \
            (/cxu-relay-<cli> on|off|status, /cxu-relay-setall, \
            /cxu-relay-restart).")
      ~usage:"<cli> on|off|status" "cxu-relay" "CxU relay for CLIs";
    slash_cmd
      ~kind:
        (tui_only
           "Swarm runs from the TUI (/swarm); the web shows \
            subagent cards in the waterfall.")
      ~usage:"<task>" "swarm" "Swarm multi-agent";
    slash_cmd
      ~kind:(tui_only "Swarm concurrency is set in the TUI (/swarm-threads).")
      "swarm-threads" "Swarm threads";
    slash_cmd
      ~kind:(tui_only "savmtool runs in the TUI (/savmtool).")
      "savmtool" "AST tool";
    slash_cmd
      ~kind:(tui_only "The safety shield toggles in the TUI (/savm-safe).")
      "savm-safe" "Safety shield";
    slash_cmd
      ~kind:(tui_only "Shield rules are configured in the TUI (/savm-safe-config).")
      "savm-safe-config" "Safety shield config";
    slash_cmd
      ~kind:
        (tui_only
           "Auto-followup is configured in the TUI (/priten-rule).")
      "priten-rule" "Auto follow-up";
    slash_cmd
      ~kind:
        (tui_only
           "You are in the web front-end; /opencode returns to \
            the TUI front-end in the terminal.")
      "opencode" "Back to opencode TUI";
    slash_cmd
      ~kind:(tui_only "Mini is a terminal front-end; this is the web UI.")
      "mini" "Mini front-end";
    slash_cmd
      ~kind:
        (tui_only
           "Sharing a session link is in the TUI (/share); relay \
            sharing is Settings > Relay here.")
      "share" "Share session";
  ]

let resolve_slash name =
  List.find_opt
    (fun c -> c.slash_name = name || List.mem name c.slash_aliases)
    slash_catalog

(* "/name args" / "//name args" (the TUI //cd deviation);
   a name is [a-z][a-z0-9-]* and args containing another
   slash only count for known commands, so a pasted path
   like /mnt/e/projects stays a plain prompt. *)
let parse_slash text =
  let text = String.trim text in
  let len = String.length text in
  if len < 2 || text.[0] <> '/' then None
  else
    let start = if len > 2 && text.[1] = '/' then 2 else 1 in
    let rec scan i =
      if i < len then
        let c = text.[i] in
        if
          (c >= 'a' && c <= 'z')
          || (c >= '0' && c <= '9')
          || c = '-'
        then scan (i + 1)
        else i
      else i
    in
    let stop = scan start in
    if stop = start || not (text.[start] >= 'a' && text.[start] <= 'z')
    then None
    else
      let name = String.sub text start (stop - start) in
      let args =
        if stop >= len then ""
        else if text.[stop] = ' ' || text.[stop] = '\t'
                || text.[stop] = '\n'
        then String.trim (String.sub text stop (len - stop))
        else "\000not-a-command"
      in
      if args = "\000not-a-command" then None
      else if
        resolve_slash name = None && String.contains args '/'
      then None
      else Some (name, args)

let slash_help_text only =
  let line c =
    Printf.sprintf "- `/%s%s` — %s%s" c.slash_name
      (if c.slash_usage = "" then "" else " " ^ c.slash_usage)
      c.slash_description
      (match c.slash_kind with
       | Slash_exec -> ""
       | Slash_server -> " (server command)"
       | Slash_tui _ -> " (TUI panel)")
  in
  match only with
  | Some name -> (
      match resolve_slash name with
      | Some c ->
          line c
          ^ (match c.slash_kind with
             | Slash_tui where -> "\n\n" ^ where
             | _ -> "")
      | None ->
          Printf.sprintf
            "Unknown command `/%s`. Type `/help` for the list; \
             config/custom commands also run by name."
            name)
  | None ->
      "Slash commands (all existing ococ commands; panel-only \
       ones say where they live):\n\n"
      ^ String.concat "\n" (List.map line slash_catalog)
      ^ "\n\nConfig/custom/MCP commands run by name too."

let session_info dispatch thread_id =
  call dispatch ~method_:"GET" ~path:("/api/session/" ^ thread_id) ()

let slash_result_text dispatch ~thread_id name args =
  let ok text = text in
  let err message = "⚠ /" ^ name ^ ": " ^ message in
  let of_call result f =
    match result with Ok value -> f value | Error m -> err m
  in
  match name with
  | "help" ->
      ok (slash_help_text (if args = "" then None else Some args))
  | "compact" ->
      of_call
        (call dispatch ~method_:"POST"
           ~path:("/api/session/" ^ thread_id ^ "/compact")
           ~body:(obj []) ())
        (fun _ -> "Compaction started for this session.")
  | "rename" ->
      if args = "" then err "usage: /rename <title>"
      else
        of_call
          (call dispatch ~method_:"PATCH"
             ~path:("/api/session/" ^ thread_id)
             ~body:(obj [ ("title", s args) ]) ())
          (fun _ -> "Renamed to “" ^ args ^ "”.")
  | "fork" ->
      of_call
        (call dispatch ~method_:"POST"
           ~path:("/api/session/" ^ thread_id ^ "/fork")
           ~body:(obj []) ())
        (fun forked ->
          Printf.sprintf
            "Forked to session `%s` — open it from Conversations."
            (str_field_default "id" "?" forked))
  | "new" | "clear" ->
      of_call
        (call dispatch ~method_:"POST" ~path:"/api/session"
           ~body:(obj []) ())
        (fun created ->
          Printf.sprintf
            "New session `%s` created — open it from \
             Conversations (the New Chat button switches \
             directly)."
            (str_field_default "id" "?" created))
  | "cd" ->
      if args = "" then
        of_call (session_info dispatch thread_id) (fun info ->
            let dir =
              match Json.find "location" info with
              | Some location ->
                  str_field_default "directory" "?" location
              | None -> "?"
            in
            "Working directory: `" ^ dir
            ^ "` — /cd <directory> to change.")
      else
        of_call
          (call dispatch ~method_:"POST"
             ~path:("/api/session/" ^ thread_id ^ "/move")
             ~body:(obj [ ("directory", s args) ]) ())
          (fun _ -> "Working directory: `" ^ args ^ "`.")
  | "undo" -> (
      match fetch_messages dispatch thread_id with
      | Error m -> err m
      | Ok messages -> (
          let last_user =
            List.fold_left
              (fun acc message ->
                if str_field "type" message = Some "user" then
                  Some message
                else acc)
              None messages
          in
          match last_user with
          | None -> err "nothing to undo"
          | Some message ->
              let message_id = str_field_default "id" "" message in
              of_call
                (call dispatch ~method_:"POST"
                   ~path:
                     ("/api/session/" ^ thread_id ^ "/revert/stage")
                   ~body:(obj [ ("messageID", s message_id) ]) ())
                (fun _ ->
                  "Undid the last message (staged revert, files \
                   included). /redo restores it. Undone text:\n\n> "
                  ^ str_field_default "text" "" message)))
  | "redo" ->
      of_call
        (call dispatch ~method_:"DELETE"
           ~path:("/api/session/" ^ thread_id ^ "/revert") ())
        (fun _ -> "Redo done — staged undo cleared.")
  | "models" | "model" ->
      if args = "" then
        let current =
          match session_info dispatch thread_id with
          | Ok info -> (
              match Json.find "model" info with
              | Some model ->
                  Printf.sprintf "%s/%s"
                    (str_field_default "providerID" "?" model)
                    (str_field_default "id" "?" model)
              | None -> "(session default)")
          | Error _ -> "(unknown)"
        in
        let listed =
          match
            call dispatch ~method_:"GET" ~path:"/api/model" ()
          with
          | Ok (Json.Array models) ->
              models
              |> List.filter_map (fun entry ->
                     match
                       ( str_field "providerID" entry,
                         str_field "id" entry )
                     with
                     | Some provider, Some id ->
                         Some (provider ^ "/" ^ id)
                     | _ -> None)
              |> List.filteri (fun i _ -> i < 30)
              |> List.map (fun m -> "- `" ^ m ^ "`")
              |> String.concat "\n"
          | _ -> "(model list unavailable)"
        in
        ok
          ("Current model: `" ^ current
         ^ "`\n\n/model <provider/model> to switch, or use the \
            composer model selector. Available (first 30):\n"
         ^ listed)
      else
        let provider, model_id =
          match String.index_opt args '/' with
          | Some i when i > 0 ->
              ( String.sub args 0 i,
                String.sub args (i + 1)
                  (String.length args - i - 1) )
          | _ -> (
              match
                call dispatch ~method_:"GET" ~path:"/api/model" ()
              with
              | Ok (Json.Array models) -> (
                  match
                    List.find_opt
                      (fun entry -> str_field "id" entry = Some args)
                      models
                  with
                  | Some entry ->
                      ( str_field_default "providerID" "" entry,
                        args )
                  | None -> ("", args))
              | _ -> ("", args))
        in
        if provider = "" then
          err ("model not found: " ^ args ^ " (/models lists them)")
        else
          of_call
            (call dispatch ~method_:"POST"
               ~path:("/api/session/" ^ thread_id ^ "/model")
               ~body:
                 (obj
                    [ ( "model",
                        obj
                          [ ("id", s model_id);
                            ("providerID", s provider) ] ) ])
               ())
            (fun _ ->
              "Model switched to `" ^ provider ^ "/" ^ model_id
              ^ "` for this session.")
  | "agents" | "agent" ->
      if args = "" then
        let listed =
          match
            call dispatch ~method_:"GET" ~path:"/api/agent" ()
          with
          | Ok (Json.Array agents) ->
              agents
              |> List.filter_map (fun entry ->
                     match str_field "id" entry with
                     | Some _ as id -> id
                     | None -> str_field "name" entry)
              |> List.map (fun a -> "- `" ^ a ^ "`")
              |> String.concat "\n"
          | _ -> "(agent list unavailable)"
        in
        ok ("Agents (/agent <name> to switch):\n" ^ listed)
      else
        of_call
          (call dispatch ~method_:"POST"
             ~path:("/api/session/" ^ thread_id ^ "/agent")
             ~body:(obj [ ("agent", s args) ]) ())
          (fun _ -> "Agent switched to `" ^ args ^ "`.")
  | "variants" | "variant" | "thinking" | "effort" -> (
      match session_info dispatch thread_id with
      | Error m -> err m
      | Ok info -> (
          match Json.find "model" info with
          | None ->
              err
                "no model set on this session yet; pick one with \
                 /model first"
          | Some model ->
              let provider =
                str_field_default "providerID" "" model
              in
              let model_id = str_field_default "id" "" model in
              let current =
                Option.value (str_field "variant" model)
                  ~default:"default"
              in
              if args = "" then
                ok
                  (Printf.sprintf
                     "Variant: `%s` on `%s/%s`. /variants \
                      <name|default> to switch (e.g. low, \
                      medium, high, xhigh, max — depends on the \
                      model)."
                     current provider model_id)
              else
                let variant =
                  if args = "default" || args = "none" then []
                  else [ ("variant", s args) ]
                in
                of_call
                  (call dispatch ~method_:"POST"
                     ~path:("/api/session/" ^ thread_id ^ "/model")
                     ~body:
                       (obj
                          [ ( "model",
                              obj
                                ([ ("id", s model_id);
                                   ("providerID", s provider) ]
                                @ variant) ) ])
                     ())
                  (fun _ -> "Variant switched to `" ^ args ^ "`.")))
  | "sessions" | "session" | "resume" | "continue" ->
      of_call
        (dispatch ~method_:"GET" ~path:"/api/session"
           ~query:[ ("limit", "20"); ("order", "desc") ] ~body:""
         |> function
         | Some (status, json) when status >= 200 && status < 300 ->
             Ok json
         | Some (status, json) ->
             Error
               (Printf.sprintf "session list failed (%d): %s" status
                  (str_field_default "message" "" json))
         | None -> Error "no ococ route for session list")
        (fun json ->
          let rows =
            match Json.find "data" json with
            | Some (Json.Array sessions) ->
                sessions
                |> List.map (fun session ->
                       Printf.sprintf "- `%s` %s"
                         (str_field_default "id" "?" session)
                         (str_field_default "title" "(untitled)"
                            session))
                |> String.concat "\n"
            | _ -> "(none)"
          in
          "Recent sessions (open from Conversations):\n" ^ rows)
  | "diff" ->
      of_call
        (call dispatch ~method_:"GET"
           ~path:("/api/session/" ^ thread_id ^ "/diff") ())
        (fun diffs ->
          match diffs with
          | Json.Array [] -> "No file changes in this session yet."
          | Json.Array files ->
              "Session diff:\n"
              ^ String.concat "\n"
                  (List.map
                     (fun file ->
                       Printf.sprintf "- `%s` +%s -%s (%s)"
                         (str_field_default "file" "?" file)
                         (match Json.find "additions" file with
                          | Some (Json.Number n) -> n
                          | _ -> "0")
                         (match Json.find "deletions" file with
                          | Some (Json.Number n) -> n
                          | _ -> "0")
                         (str_field_default "status" "" file))
                     files)
          | _ -> "Diff unavailable.")
  | "export" ->
      of_call
        (call dispatch ~method_:"GET"
           ~path:
             ("/api/experimental/session/" ^ thread_id ^ "/export")
           ())
        (fun exported ->
          let count =
            match Json.find "messages" exported with
            | Some (Json.Array messages) -> List.length messages
            | _ -> 0
          in
          let text = Json.to_string exported in
          let preview =
            if String.length text > 6000 then
              String.sub text 0 6000 ^ "\n… (truncated)"
            else text
          in
          Printf.sprintf
            "Exported %d messages (JSON preview; full export \
             via the TUI /export or the serve API):\n\n```json\n%s\n```"
            count preview)
  | "usage" | "stats" | "status" ->
      of_call (session_info dispatch thread_id) (fun info ->
          let model =
            match Json.find "model" info with
            | Some model ->
                Printf.sprintf "%s/%s"
                  (str_field_default "providerID" "?" model)
                  (str_field_default "id" "?" model)
            | None -> "(default)"
          in
          let dir =
            match Json.find "location" info with
            | Some location ->
                str_field_default "directory" "?" location
            | None -> "?"
          in
          Printf.sprintf
            "Session `%s`\n- Title: %s\n- Model: `%s`\n- \
             Directory: `%s`\n\nToken/cost detail: Settings > \
             Gateway Stats here, or the TUI sidebar."
            thread_id
            (str_field_default "title" "(untitled)" info)
            model dir)
  | "kill-currentsession" -> (
      (* host owns the session claim lock; ask it through the
         generic plugin-web query instead of linking core *)
      match
        dispatch ~method_:"POST"
          ~path:"/__plugin-web/session/kill-foreign" ~query:[]
          ~body:
            (Json.to_string (obj [ ("sessionID", s thread_id) ]))
      with
      | Some (200, json) -> (
          let pid =
            match Json.find "pid" json with
            | Some (Json.Number n) -> int_of_float (float_of_string n)
            | _ -> 0
          in
          match str_field_default "outcome" "" json with
          | "none" -> "No other terminal is driving this session."
          | "self" ->
              "This web backend itself drives the session; use \
               the stop button to interrupt the turn."
          | "cooperative" ->
              Printf.sprintf
                "Stopped the other terminal (pid %d); this \
                 session can continue here."
                pid
          | "term" ->
              Printf.sprintf
                "Stopped the other terminal (pid %d, needed \
                 TERM); this session can continue here."
                pid
          | outcome
            when String.length outcome > 7
                 && String.sub outcome 0 7 = "failed:" ->
              err (String.sub outcome 7 (String.length outcome - 7))
          | _ -> err "kill-currentsession: unexpected host reply")
      | Some (status, _) ->
          err
            (Printf.sprintf "kill-currentsession: host %d" status)
      | None -> err "kill-currentsession: no host route")
  | _ -> err ("no web execution for /" ^ name)

(* Server commands + unknown names: session.command route.
   CommandNotFound is the only "unknown" verdict; other
   failures surface verbatim. *)
let slash_server_text dispatch ~thread_id name args =
  match
    dispatch ~method_:"POST"
      ~path:("/api/session/" ^ thread_id ^ "/command")
      ~query:[]
      ~body:
        (Json.to_string
           (obj
              [ ("name", s name); ("text", s args);
                ("delivery", s "steer") ]))
  with
  | Some (status, _) when status >= 200 && status < 300 ->
      Some
        (Printf.sprintf
           "`/%s` accepted — it runs as a server command turn \
            in this session."
           name)
  | Some (_, json) ->
      let message = str_field_default "message" "" json in
      let kind = str_field_default "name" "" json in
      if
        kind = "CommandNotFoundError"
        || String.length message >= 18
           && String.sub message 0 18 = "Command not found:"
      then None
      else Some ("⚠ /" ^ name ^ ": " ^ message)
  | None -> None

let slash_dispatch dispatch ~thread_id name args =
  match resolve_slash name with
  | Some { slash_kind = Slash_exec; slash_name; _ } ->
      slash_result_text dispatch ~thread_id slash_name args
  | Some { slash_kind = Slash_tui where; slash_name; _ } ->
      Printf.sprintf "`/%s` is a TUI panel command. %s" slash_name
        where
  | Some { slash_kind = Slash_server; slash_name; _ } -> (
      match slash_server_text dispatch ~thread_id slash_name args with
      | Some text -> text
      | None ->
          Printf.sprintf
            "⚠ /%s: server command not available in this \
             session."
            slash_name)
  | None -> (
      (* cxu-relay-<cli> family + config/custom/MCP commands *)
      if
        String.length name > 10
        && String.sub name 0 10 = "cxu-relay-"
      then
        Printf.sprintf
          "`/%s` is a TUI panel command. External-CLI relay \
           toggles are in the TUI (/cxu-relay-<cli> \
           on|off|status, /cxu-relay-setall, \
           /cxu-relay-restart)."
          name
      else
        match slash_server_text dispatch ~thread_id name args with
        | Some text -> text
        | None ->
            Printf.sprintf
              "⚠ Unknown command `/%s`. Type `/help` for all \
               commands. (Not sent to the model.)"
              name)

(* --- terminals (thread/tui + terminal rpc) ---
   The copied front-end renders native TUIs and plain
   shells in xterm.js over server PTYs (ThreadTuiView /
   ThreadTerminalView / right-panel terminals). Protocol
   copied from the front-end contract: thread/tui/start
   dedupes per thread+backend and returns {id,...};
   terminal create/list/write/resize/read/kill/forget;
   output pushes as terminal/data {terminalId,chunkBase64}
   and terminal/exit {terminalId,exitCode} notifications.
   PTYs are resident across unmounts (the front-end
   reattaches); when the last subscribed connection goes
   away the PTY is reaped after a grace window so a page
   close leaves no orphan while a brief WS reconnect
   keeps its terminal. The WS itself is already
   credential-gated by the caller (cxu-web enabled +
   token + site check), so no unauthenticated client can
   open a PTY through here. *)

type term = {
  id : string;
  pty_id : string;
  thread_id : string option;
  backend : string option;
  label : string option;
  cwd : string;
  mutable cols : int;
  mutable rows : int;
  created_ms : float;
  mutable exited : int option;
  tail : Buffer.t;
  mutable mouse_modes : string list;
  subscribers : (int, Json.t -> unit) Hashtbl.t;
  mutable detached_since : float option;
}

let term_registry =
  lazy (Web_pty.make_registry ~directory:(Sys.getcwd ()) ())

let terms : (string, term) Hashtbl.t = Hashtbl.create 8
let term_mutex = Mutex.create ()

let term_grace_s () =
  match Sys.getenv_opt "OCOC_CXUWEB_TERM_GRACE_S" with
  | Some text -> (
      match float_of_string_opt text with
      | Some value when value >= 0. -> value
      | _ -> 30.)
  | None -> 30.

let base64_encode data =
  let alphabet =
    "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
  in
  let len = String.length data in
  let out = Buffer.create ((len + 2) / 3 * 4) in
  let rec go i =
    if i < len then begin
      let a = Char.code data.[i] in
      let b = if i + 1 < len then Char.code data.[i + 1] else 0 in
      let c = if i + 2 < len then Char.code data.[i + 2] else 0 in
      Buffer.add_char out alphabet.[a lsr 2];
      Buffer.add_char out alphabet.[((a land 3) lsl 4) lor (b lsr 4)];
      Buffer.add_char out
        (if i + 1 < len then
           alphabet.[((b land 15) lsl 2) lor (c lsr 6)]
         else '=');
      Buffer.add_char out
        (if i + 2 < len then alphabet.[c land 63] else '=');
      go (i + 3)
    end
  in
  go 0;
  Buffer.contents out

(* Track CSI ? ... h/l mouse-reporting modes over the whole
   stream (the front-end restores them on reattach; the
   64KB tail alone may have cut the startup sequence). *)
let scan_mouse_modes term chunk =
  let len = String.length chunk in
  let rec go i =
    if i + 2 < len then
      if chunk.[i] = '\027' && chunk.[i + 1] = '[' && chunk.[i + 2] = '?'
      then begin
        let j = ref (i + 3) in
        while
          !j < len
          && ((chunk.[!j] >= '0' && chunk.[!j] <= '9')
             || chunk.[!j] = ';')
        do
          incr j
        done;
        if !j < len && (chunk.[!j] = 'h' || chunk.[!j] = 'l') then begin
          let ids =
            String.sub chunk (i + 3) (!j - i - 3)
            |> String.split_on_char ';'
            |> List.filter (fun id ->
                   List.mem id
                     [ "1000"; "1002"; "1003"; "1005"; "1006"; "1015" ])
          in
          List.iter
            (fun id ->
              if chunk.[!j] = 'h' then begin
                if not (List.mem id term.mouse_modes) then
                  term.mouse_modes <- id :: term.mouse_modes
              end
              else
                term.mouse_modes <-
                  List.filter (fun mode -> mode <> id) term.mouse_modes)
            ids;
          go (!j + 1)
        end
        else go (i + 1)
      end
      else go (i + 1)
  in
  go 0

let term_broadcast term envelope =
  Hashtbl.iter
    (fun _ send -> try send envelope with _ -> ())
    term.subscribers

let term_append term chunk =
  Buffer.add_string term.tail chunk;
  (* retain the last 256KB; terminal/read serves <=64KB *)
  let cap = 256 * 1024 in
  let len = Buffer.length term.tail in
  if len > cap then begin
    let kept = Buffer.sub term.tail (len - cap) cap in
    Buffer.clear term.tail;
    Buffer.add_string term.tail kept
  end;
  scan_mouse_modes term chunk

let term_on_data term chunk =
  term_append term chunk;
  term_broadcast term
    (notification "terminal/data"
       (obj
          [ ("terminalId", s term.id);
            ("chunkBase64", s (base64_encode chunk)) ]))

(* Terminal exit -> host session-cache refresh. The TUI
   child is another process writing the same store; without
   this, Switch to WEB reloads the serve process's pre-TUI
   snapshot and TUI turns vanish from the waterfall
   (bench-caught). Since the backend moved into this plugin
   process (0.1.253) the refresh rides the generic host
   query POST /__plugin-web/session/refresh: the host drops
   (or merge-reloads) its cached copy, so the next WEB read
   reloads from the backend. Bounded wait: exit handling
   runs under the terminal mutex / inside thread/tui/stop,
   so a hung host must not stall it; a failed notice is
   logged, never silently counted as refreshed. The hook
   ref stays as a test seam. *)
let notify_host_session_refresh thread_id =
  match
    Web_host.dispatch_bounded ~recv_timeout_s:5. ~method_:"POST"
      ~path:"/__plugin-web/session/refresh" ~query:[]
      ~body:(Json.to_string (obj [ ("sessionID", s thread_id) ]))
  with
  | Some (200, _) -> ()
  | Some (status, _) ->
      Printf.eprintf
        "cxu-web: session refresh for %s: host answered %d\n%!"
        thread_id status
  | None ->
      Printf.eprintf
        "cxu-web: session refresh for %s: no host route\n%!"
        thread_id

let session_refresh_hook : (string -> unit) option ref =
  ref (Some notify_host_session_refresh)

let term_on_exit term code =
  if term.exited = None then begin
    term.exited <- Some code;
    (match (term.thread_id, !session_refresh_hook) with
     | Some thread_id, Some refresh ->
         (try refresh thread_id with _ -> ())
     | _ -> ());
    term_broadcast term
      (notification "terminal/exit"
         (obj
            [ ("terminalId", s term.id);
              ("exitCode", Json.Number (string_of_int code)) ]))
  end

let term_subscribe state term =
  match state.send_envelope with
  | Some send ->
      Hashtbl.replace term.subscribers state.conn_id send;
      term.detached_since <- None
  | None -> ()

let term_kill term =
  if term.exited = None then begin
    ignore (Web_pty.remove (Lazy.force term_registry) term.pty_id);
    term_on_exit term 0
  end

(* Poll PTY masters (fires data/exit broadcasts) and reap
   terminals whose last connection left past the grace
   window. Called from the WS tick and before terminal
   RPCs; never blocks. *)
let poll_terminals () =
  Mutex.lock term_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock term_mutex)
    (fun () ->
      (try Web_pty.poll (Lazy.force term_registry) with _ -> ());
      let now = now_s () in
      let grace = term_grace_s () in
      let reap =
        Hashtbl.fold
          (fun _ term acc ->
            match term.detached_since with
            | Some since
              when Hashtbl.length term.subscribers = 0
                   && now -. since >= grace ->
                term :: acc
            | _ -> acc)
          terms []
      in
      List.iter
        (fun term ->
          term_kill term;
          Hashtbl.remove terms term.id)
        reap)

(* WS disconnect: drop this connection's subscriptions;
   terminals left with none start their grace window. *)
let conn_closed state =
  ws_unregister state;
  Mutex.lock term_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock term_mutex)
    (fun () ->
      Hashtbl.iter
        (fun _ term ->
          if Hashtbl.mem term.subscribers state.conn_id then begin
            Hashtbl.remove term.subscribers state.conn_id;
            if Hashtbl.length term.subscribers = 0 then
              term.detached_since <- Some (now_s ())
          end)
        terms)

let mint_term_id () =
  Printf.sprintf "term_cxu%013.0f%04d" (now_s () *. 1000.)
    (Random.int 10000)

let spawn_term ~thread_id ~backend ~label ~command ~args ~cwd ~cols
    ~rows ~env =
  let registry = Lazy.force term_registry in
  match
    Web_pty.create registry
      { Web_pty.command; args; cwd = Some cwd; title = label; env }
  with
  | Error message -> Error message
  | Ok info ->
      ignore
        (Web_pty.update registry info.Web_pty.id ~title:None
           ~size:(Some (cols, rows)));
      let term =
        { id = mint_term_id ();
          pty_id = info.Web_pty.id;
          thread_id;
          backend;
          label;
          cwd;
          cols;
          rows;
          created_ms = now_s () *. 1000.;
          exited = None;
          tail = Buffer.create 4096;
          mouse_modes = [];
          subscribers = Hashtbl.create 4;
          detached_since = Some (now_s ()) }
      in
      Hashtbl.replace terms term.id term;
      (match
         Web_pty.attach registry info.Web_pty.id ~cursor:None
           ~on_data:(fun chunk _cursor -> term_on_data term chunk)
           ~on_end:(fun code ->
             term_on_exit term (Option.value code ~default:0))
       with
       | Ok attachment ->
           if attachment.Web_pty.replay <> "" then
             term_append term attachment.Web_pty.replay;
           attachment.Web_pty.activate ()
       | Error `Exited ->
           (* Already dead at attach: run the same exit path
              (session-cache refresh + broadcast) as a polled
              exit, not a bare flag flip. *)
           term_on_exit term
             (Option.value info.Web_pty.exit_code ~default:0)
       | Error `Not_found -> term_on_exit term 0);
      Ok term

let term_json term =
  obj
    ([ ("id", s term.id);
       ("cwd", s term.cwd);
       ("cols", Json.Number (string_of_int term.cols));
       ("rows", Json.Number (string_of_int term.rows));
       ("createdAt", num term.created_ms);
       ( "status",
         s (if term.exited = None then "running" else "exited") ) ]
    @ opt_str "threadId" term.thread_id
    @ opt_str "commandBackend" term.backend
    @ opt_str "commandLabel" term.label
    @
    match term.exited with
    | Some code ->
        [ ("exitCode", Json.Number (string_of_int code)) ]
    | None -> [])

let find_term params =
  match str_field "terminalId" params with
  | Some id -> Hashtbl.find_opt terms id
  | None -> None

let int_field_default name default params =
  match Json.find name params with
  | Some value -> (
      match Json.as_int value with
      | Some n when n > 0 -> n
      | _ -> default)
  | None -> default

(* Lossy UTF-8 for the tail string: invalid bytes become
   U+FFFD (the live path is base64 and stays exact). *)
let sanitize_utf8 text =
  let len = String.length text in
  let out = Buffer.create len in
  let rec go i =
    if i < len then begin
      let c = Char.code text.[i] in
      if c < 0x80 then begin
        Buffer.add_char out text.[i];
        go (i + 1)
      end
      else
        let width =
          if c >= 0xc2 && c <= 0xdf then 2
          else if c >= 0xe0 && c <= 0xef then 3
          else if c >= 0xf0 && c <= 0xf4 then 4
          else 0
        in
        let valid =
          width > 0 && i + width <= len
          &&
          let rec cont j =
            j >= width
            || (Char.code text.[i + j] land 0xc0 = 0x80 && cont (j + 1))
          in
          cont 1
        in
        if valid then begin
          Buffer.add_substring out text i width;
          go (i + width)
        end
        else begin
          Buffer.add_string out "\239\191\189";
          go (i + 1)
        end
    end
  in
  go 0;
  Buffer.contents out

(* External CLI binary names, mirroring cli_kinds below. *)
let external_cli_binaries = function
  | "codex" -> Some [ "codex" ]
  | "claude" -> Some [ "claude" ]
  | "codebuddy" -> Some [ "codebuddy" ]
  | "agy" -> Some [ "agy" ]
  | "auggie" -> Some [ "auggie" ]
  | "cline" -> Some [ "cline" ]
  | "command-code" -> Some [ "command-code"; "commandcode" ]
  | "grok" -> Some [ "grok" ]
  | "muse" -> Some [ "muse" ]
  | "pi" -> Some [ "pi" ]
  | "kilo" -> Some [ "kilo" ]
  | "kiro" -> Some [ "kiro" ]
  | "copilot" -> Some [ "copilot" ]
  | _ -> None

let find_binary names =
  let dirs =
    match Sys.getenv_opt "PATH" with
    | Some path ->
        String.split_on_char (if Sys.win32 then ';' else ':') path
        |> List.filter (fun dir -> dir <> "")
    | None -> []
  in
  List.find_map
    (fun name ->
      List.find_map
        (fun dir ->
          let candidate = Filename.concat dir name in
          try
            Unix.access candidate [ Unix.X_OK ];
            if Sys.is_directory candidate then None else Some candidate
          with _ -> None)
        dirs)
    names

let terminal_rpc dispatch state ~method_ ~params =
  poll_terminals ();
  match method_ with
  | "terminal/list" ->
      let entries =
        Hashtbl.fold (fun _ term acc -> term_json term :: acc) terms []
      in
      Ok (Json.Array entries)
  | "terminal/create" -> (
      let cwd =
        match str_field "cwd" params with
        | Some dir when dir <> "" -> dir
        | _ -> Sys.getcwd ()
      in
      let cols = int_field_default "cols" 120 params in
      let rows = int_field_default "rows" 36 params in
      let command, args =
        match Json.find "command" params with
        | Some (Json.Array (Json.String head :: rest)) ->
            ( Some head,
              List.filter_map Json.as_string rest )
        | _ -> (None, [])
      in
      (* SSH workspace PTY: the local PTY runs the ssh
         client with -tt; the remote side lands in the
         workspace cwd (login shell, or the requested
         argv). The copied front-end does not yet send
         workspace metadata on terminal/create, so this
         activates when it does; command/exec is the
         front-end's current SSH terminal track. *)
      let spawn =
        match Web_ssh.workspace_of_params params with
        | Some (ssh_command, ssh_cwd) -> (
            match Web_ssh.parse_command ssh_command with
            | Error message -> Error message
            | Ok target ->
                let remote_cwd =
                  if ssh_cwd <> "" then ssh_cwd else cwd
                in
                let script =
                  Web_ssh.cd_prefix remote_cwd
                  ^ (match command with
                     | Some head ->
                         "exec "
                         ^ Web_ssh.argv_expr (head :: args)
                     | None -> "exec \"${SHELL:-/bin/sh}\" -l")
                in
                (match Web_ssh.pty_argv target (Some script) with
                 | program :: rest ->
                     spawn_term
                       ~thread_id:(str_field "threadId" params)
                       ~backend:None ~label:None
                       ~command:(Some program) ~args:rest
                       ~cwd:remote_cwd ~cols ~rows ~env:[]
                 | [] -> Error "SSH command is required"))
        | None ->
            spawn_term
              ~thread_id:(str_field "threadId" params)
              ~backend:None ~label:None ~command ~args ~cwd ~cols
              ~rows ~env:[]
      in
      match spawn with
      | Error message -> Error message
      | Ok term ->
          term_subscribe state term;
          Ok (term_json term))
  | "terminal/write" -> (
      match find_term params with
      | None -> Ok (obj [])
      | Some term ->
          term_subscribe state term;
          (match str_field "data" params with
           | Some data when term.exited = None ->
               ignore
                 (Web_pty.write (Lazy.force term_registry) term.pty_id
                    data)
           | _ -> ());
          Ok (obj []))
  | "terminal/resize" -> (
      match find_term params with
      | None -> Ok (obj [])
      | Some term ->
          let cols = int_field_default "cols" term.cols params in
          let rows = int_field_default "rows" term.rows params in
          term.cols <- cols;
          term.rows <- rows;
          if term.exited = None then
            ignore
              (Web_pty.update (Lazy.force term_registry) term.pty_id
                 ~title:None ~size:(Some (cols, rows)));
          Ok (obj []))
  | "terminal/read" -> (
      match find_term params with
      | None -> Error "terminal not found"
      | Some term ->
          term_subscribe state term;
          let limit = int_field_default "limitBytes" 65536 params in
          let whole = Buffer.contents term.tail in
          let tail =
            if String.length whole <= limit then whole
            else
              String.sub whole (String.length whole - limit) limit
          in
          Ok
            (obj
               [ ("tail", s (sanitize_utf8 tail));
                 ( "mouseMode",
                   match term.mouse_modes with
                   | [] -> Json.Null
                   | modes ->
                       s
                         (String.concat ";"
                            (List.sort compare modes)) ) ]))
  | "terminal/kill" -> (
      match find_term params with
      | None -> Ok (obj [])
      | Some term ->
          term_kill term;
          Ok (obj []))
  | "terminal/forget" -> (
      match find_term params with
      | None -> Ok (obj [])
      | Some term ->
          term_kill term;
          Hashtbl.remove terms term.id;
          Ok (obj []))
  | "thread/tui/start" -> (
      let* thread_id = thread_id_of params in
      let backend =
        match str_field "cliBackend" params with
        | Some backend when backend <> "" -> backend
        | _ -> "opencode"
      in
      let cwd =
        match str_field "cwd" params with
        | Some dir when dir <> "" -> dir
        | _ -> Sys.getcwd ()
      in
      let cols = int_field_default "cols" 120 params in
      let rows = int_field_default "rows" 36 params in
      (match str_field "restartTerminalId" params with
       | Some id -> (
           match Hashtbl.find_opt terms id with
           | Some old ->
               term_kill old;
               Hashtbl.remove terms old.id
           | None -> ())
       | None -> ());
      let existing =
        Hashtbl.fold
          (fun _ term acc ->
            match acc with
            | Some _ -> acc
            | None ->
                if
                  term.thread_id = Some thread_id
                  && term.backend = Some backend
                  && term.exited = None
                then Some term
                else None)
          terms None
      in
      match existing with
      | Some term ->
          term_subscribe state term;
          Ok
            (obj
               [ ("id", s term.id);
                 ("status", s "running");
                 ("tuiMode", s "attached");
                 ("cliBackend", s backend);
                 ( "commandLabel",
                   s (Option.value term.label ~default:"") );
                 ("tuiFeatures", Json.Bool false) ])
      | None ->
          if ococ_owned_backend backend then
            (* resume the same ococ session in this binary *)
            let session_ok =
              match
                call dispatch ~method_:"GET"
                  ~path:("/api/session/" ^ thread_id) ()
              with
              | Ok _ -> true
              | Error _ -> false
            in
            if not session_ok then
              if Json.find "resumeOnly" params = Some (Json.Bool true)
              then Ok (obj [ ("resumeUnavailable", Json.Bool true) ])
              else
                Error
                  ("session " ^ thread_id
                 ^ " was not found on this server; open it from \
                    history or start a new chat")
            else
              (* the session carries its model; the ococ TUI
                 has no --model flag (bench caught
                 "Unrecognized flag: --model"), and its
                 auto-approve flag is --auto *)
              let permission_args =
                if str_field "permission" params = Some "dangerBypass"
                then [ "--auto" ]
                else []
              in
              (match
                 spawn_term ~thread_id:(Some thread_id)
                   ~backend:(Some backend)
                   ~label:(Some "opencode")
                   ~command:
                    (Some
                       (match Sys.getenv_opt "OCOC_BIN" with
                        | Some bin when bin <> "" -> bin
                        | _ -> Sys.executable_name))
                   ~args:
                     ([ "--session"; thread_id ] @ permission_args)
                   ~cwd ~cols ~rows ~env:[]
               with
               | Error message -> Error message
               | Ok term ->
                   term_subscribe state term;
                   Ok
                     (obj
                        ([ ("id", s term.id);
                          ( "status",
                            s
                              (if term.exited = None then "running"
                               else "exited") );
                          ("tuiMode", s "resumed");
                          ("cliBackend", s backend);
                          ("commandLabel", s "opencode");
                          ("tuiFeatures", Json.Bool false) ]
                        @
                        (match term.exited with
                         | Some code ->
                             [ ( "exitCode",
                                 Json.Number (string_of_int code) ) ]
                         | None -> []))))
          else
            (match external_cli_binaries backend with
             | None ->
                 Error
                   ("unknown CLI backend " ^ backend
                  ^ "; pick OpenCode or an installed CLI")
             | Some names -> (
                 match find_binary names with
                 | None ->
                     Error
                       (backend
                      ^ " CLI is not installed on this machine; \
                         install it or switch back to WEB")
                 | Some binary -> (
                     (* an external-store history thread resumes
                        in its own CLI (claude --resume, codex
                        resume, pi --session); a plain thread id
                        starts fresh as before *)
                     let resume_record =
                       match ext_parse_thread_id thread_id with
                       | Some (ext_backend, _)
                         when ext_backend = backend ->
                           ext_find thread_id
                       | _ -> None
                     in
                     let args, cwd, tui_mode =
                       match resume_record with
                       | Some record ->
                           ( ext_resume_args record,
                             Option.value record.ext_cwd
                               ~default:cwd,
                             if ext_resume_args record = []
                             then "fresh"
                             else "resumed" )
                       | None -> ([], cwd, "fresh")
                     in
                     match
                       spawn_term ~thread_id:(Some thread_id)
                         ~backend:(Some backend)
                         ~label:(Some backend)
                         ~command:(Some binary) ~args ~cwd ~cols
                         ~rows ~env:[]
                     with
                     | Error message -> Error message
                     | Ok term ->
                         term_subscribe state term;
                         Ok
                           (obj
                              ([ ("id", s term.id);
                                ( "status",
                                  s
                                    (if term.exited = None then
                                       "running"
                                     else "exited") );
                                ("tuiMode", s tui_mode);
                                ("cliBackend", s backend);
                                ("commandLabel", s backend);
                                ("tuiFeatures", Json.Bool false) ]
                              @
                              (match term.exited with
                               | Some code ->
                                   [ ( "exitCode",
                                       Json.Number
                                         (string_of_int code) ) ]
                               | None -> [])))))))
  | "thread/tui/stop" -> (
      match find_term params with
      | None -> Ok (obj [])
      | Some term ->
          term_kill term;
          Hashtbl.remove terms term.id;
          (* give the CLI a beat to flush its transcript
             before the front-end reloads web history *)
          Thread.delay 0.3;
          Ok (obj []))
  | "thread/tui/features" ->
      (* agy/kiro model-alias mapping is not backed; the
         front-end treats a null mapping as "no mapping" *)
      Ok (obj [ ("mapping", Json.Null) ])
  | _ -> Error ("unsupported terminal rpc method: " ^ method_)

let rpc dispatch state ~method_ ~params =
  (* dynamicTools / developerInstructions / vmPolicy /
     collaborationMode are deliberately never read here:
     they must not reach the ococ system prompt. *)
  match method_ with
  | "config/read" ->
      let config =
        match
          call dispatch ~method_:"GET" ~path:"/api/config" ()
        with
        | Ok (Json.Object _ as entries) -> entries
        | _ -> obj []
      in
      let model = str_field "model" config in
      Ok
        (obj
           [ ( "config",
               obj (opt_str "model" model) ) ])
  | "account/read" -> Ok Json.Null
  | "model/list" -> (
      match call dispatch ~method_:"GET" ~path:"/api/model" () with
      | Ok (Json.Array models) ->
          let projected =
            List.filter_map
              (fun entry ->
                match
                  (str_field "id" entry, str_field "providerID" entry)
                with
                | Some id, Some provider ->
                    let full = provider ^ "/" ^ id in
                    Some
                      (obj
                         [ ("id", s full);
                           ("model", s full);
                           ("modelID", s id);
                           ("providerID", s provider);
                           ( "displayName",
                             s
                               (str_field_default "name" id entry) );
                           ("hidden", Json.Bool false) ])
                | _ -> None)
              models
          in
          Ok (obj [ ("data", Json.Array projected) ])
      | Ok _ -> Ok (obj [ ("data", Json.Array []) ])
      | Error message -> Error message)
  | "thread/list" -> (
      (* Lazy per-CLI history: the front-end scopes the list
         to the selected tab. ococ-owned tabs list the ococ
         store labeled with that tab; an external CLI tab
         lists that CLI's own on-disk session store scanned
         read-only (ext_list_json), honestly empty when the
         CLI is not installed or its store format is not one
         we can parse. *)
      match str_field "cliBackend" params with
      | Some backend when not (ococ_owned_backend backend) ->
          Ok (ext_list_json backend params)
      | scoped ->
          let backend_label =
            match scoped with
            | Some backend -> backend
            | None -> "mini"
          in
          let limit =
        match Json.find "limit" params with
        | Some value -> (
            match Json.as_int value with
            | Some n when n > 0 -> min n 200
            | _ -> 50)
        | None -> 50
      in
      let archived =
        match Json.find "archived" params with
        | Some (Json.Bool value) -> value
        | _ -> false
      in
      let query =
        [ ("limit", string_of_int limit);
          ("order", "desc");
          ("archived", if archived then "true" else "false") ]
        @ (match str_field "searchTerm" params with
           | Some term when term <> "" -> [ ("search", term) ]
           | _ -> [])
        @ (match str_field "cursor" params with
           | Some cursor when cursor <> "" -> [ ("cursor", cursor) ]
           | _ -> [])
      in
      (match
         dispatch ~method_:"GET" ~path:"/api/session" ~query
           ~body:""
       with
       | Some (status, json) when status >= 200 && status < 300 ->
           let data =
             match Json.find "data" json with
             | Some (Json.Array sessions) ->
                 List.map
                   (thread_of_session
                      ~backend_label:(Some backend_label))
                   sessions
             | _ -> []
           in
           let next =
             match Json.find "cursor" json with
             | Some cursor -> str_field "next" cursor
             | None -> None
           in
           Ok
             (obj
                [ ("data", Json.Array data);
                  ( "nextCursor",
                    match next with
                    | Some cursor when List.length data >= limit ->
                        s cursor
                    | _ -> Json.Null ) ])
       | Some (status, json) ->
           Error
             (Printf.sprintf "thread/list failed (%d): %s" status
                (str_field_default "message" "" json))
       | None -> Error "no ococ route for session list"))
  | "thread/start" ->
      (* A chosen workspace binds the new session: validate
         it up front (a relative or ~ path resolves instead
         of being silently dropped, a missing directory is
         an explicit error, never a session quietly created
         in the serve cwd). SSH threads start through the
         remote route, not here. *)
      let cwd_result =
        match str_field "cwd" params with
        | Some dir when String.trim dir <> "" ->
            if params_is_ssh params then Ok None
            else
              (match validate_cwd dir with
               | Ok directory -> Ok (Some directory)
               | Error message -> Error message)
        | _ -> Ok None
      in
      (match cwd_result with
       | Error message -> Error message
       | Ok cwd ->
           let body =
             obj
               ((match cwd with
                 | Some dir ->
                     [ ( "location",
                         obj [ ("directory", s dir) ] ) ]
                 | None -> [])
               @ opt_field "model" (resolve_model dispatch params)
               @
               match permission_preset_of_params params with
               | Some (key, rules) ->
                   ignore key;
                   [ ("permissions", Json.Array rules) ]
               | None -> [])
           in
           (match
              call dispatch ~method_:"POST" ~path:"/api/session"
                ~body ()
            with
            | Ok session ->
                (match
                   ( permission_preset_of_params params,
                     str_field "id" session )
                 with
                 | Some (key, _), Some thread_id ->
                     Hashtbl.replace state.applied_presets
                       thread_id key
                 | _ -> ());
                Ok
                  (obj
                     [ ( "thread",
                         thread_of_session
                           ~backend_label:
                             (match str_field "cliBackend" params with
                              | Some backend
                                when ococ_owned_backend backend ->
                                  Some backend
                              | _ -> Some "mini")
                           session ) ])
            | Error message -> Error message))
  | "thread/read" | "thread/resume" -> (
      let* thread_id = thread_id_of params in
      match ext_parse_thread_id thread_id with
      | Some _ -> (
          match ext_find thread_id with
          | None ->
              Error
                "external CLI session was not found in its                  on-disk store; it may have been deleted"
          | Some record ->
              let include_turns =
                method_ = "thread/read"
                &&
                match Json.find "includeTurns" params with
                | Some (Json.Bool false) -> false
                | _ -> true
              in
              let thread =
                match ext_thread_json record with
                | Json.Object fields when include_turns ->
                    obj
                      (fields
                      @ [ ( "turns",
                            Json.Array (ext_turns record) ) ])
                | other -> other
              in
              Ok (obj [ ("thread", thread) ]))
      | None ->
      let* session =
        call dispatch ~method_:"GET"
          ~path:("/api/session/" ^ thread_id) ()
      in
      let include_turns =
        method_ = "thread/read"
        &&
        match Json.find "includeTurns" params with
        | Some (Json.Bool false) -> false
        | _ -> true
      in
      if not include_turns then
        Ok
          (obj
             [ ( "thread",
                 thread_of_session ~backend_label:None session )
             ])
      else
        let* messages = fetch_messages dispatch thread_id in
        let thread =
          match thread_of_session ~backend_label:None session with
          | Json.Object fields ->
              obj
                (fields
                @ [ ("turns", Json.Array (turns_of_messages ~thread_id messages)) ])
          | other -> other
        in
        Ok (obj [ ("thread", thread) ]))
  | "thread/turns/list" ->
      let* thread_id = thread_id_of params in
      let* turns =
        match ext_parse_thread_id thread_id with
        | Some _ -> (
            match ext_find thread_id with
            | Some record -> Ok (ext_turns record)
            | None ->
                Error
                  "external CLI session was not found in its                    on-disk store")
        | None ->
            let* messages =
              fetch_messages dispatch thread_id
            in
            Ok (turns_of_messages ~thread_id messages)
      in
      let limit =
        match Json.find "limit" params with
        | Some value -> (
            match Json.as_int value with
            | Some n when n > 0 -> n
            | _ -> 32)
        | None -> 32
      in
      let page =
        let total = List.length turns in
        if total <= limit then turns
        else
          List.filteri (fun i _ -> i >= total - limit) turns
      in
      Ok
        (obj
           [ ("data", Json.Array page);
             ("nextCursor", Json.Null) ])
  | "turn/start" | "turn/steer" ->
      let* thread_id = thread_id_of params in
      if ext_parse_thread_id thread_id <> None then
        (* external store history is read-only in WEB; the
           continuation path is the CLI's own TUI resume *)
        Error
          "This is an external CLI session from its on-disk            history (read-only here). Switch to TUI to resume            it in that CLI, or start a new chat."
      else
      let text, files = input_text_and_files params in
      (* the composer cwd rides every turn: a directory
         changed in the picker (or persisted thread
         runtime) must move the session before the prompt
         is admitted, or tools keep executing in the old
         directory while the chip shows the new one. An
         invalid directory fails the turn explicitly. *)
      let cwd_result =
        match str_field "cwd" params with
        | Some dir
          when String.trim dir <> "" && not (params_is_ssh params) ->
            ensure_session_cwd dispatch thread_id dir
        | _ -> Ok ()
      in
      if text = "" && files = [] then
        Error "turn input is empty"
      else if Result.is_error cwd_result then
        Error
          (match cwd_result with
           | Error message -> message
           | Ok () -> "Failed to switch workspace directory")
      else if files = [] && parse_slash text <> None then begin
        (* composer slash command (user 2027-01-01): dispatch
           here instead of sending "/models" to the model as
           text. One completed turn carries the result, like
           a TUI toast; effects persist, the command turn
           does not enter history. *)
        let name, args =
          match parse_slash text with
          | Some pair -> pair
          | None -> ("", "")
        in
        let result_text =
          slash_dispatch dispatch ~thread_id name args
        in
        let prompt_id = mint_turn_id () in
        Hashtbl.replace state.watched thread_id ();
        let user =
          user_item ~files:[] ~id:prompt_id ~turn_id:prompt_id ~thread_id
            ~text ~started_at:(Some (num (now_s ())))
        in
        let agent =
          obj
            [ ("id", s (prompt_id ^ ":slash"));
              ("type", s "agentMessage");
              ("turnId", s prompt_id);
              ("threadId", s thread_id);
              ("status", s "completed");
              ("text", s result_text) ]
        in
        state.pending_notifications <-
          state.pending_notifications
          @ [ notification "turn/started"
                (obj
                   [ ("threadId", s thread_id);
                     ( "turn",
                       obj
                         [ ("id", s prompt_id);
                           ("threadId", s thread_id);
                           ("status", s "inProgress");
                           ("startedAt", num (now_s ())) ] ) ]);
              notification "item/completed"
                (obj
                   [ ("threadId", s thread_id);
                     ("turnId", s prompt_id);
                     ("item", user) ]) ];
        state.post_notifications <-
          state.post_notifications
          @ [ notification "item/completed"
                (obj
                   [ ("threadId", s thread_id);
                     ("turnId", s prompt_id);
                     ("item", agent) ]);
              notification "turn/completed"
                (obj
                   [ ("threadId", s thread_id);
                     ( "turn",
                       obj
                         [ ("id", s prompt_id);
                           ("threadId", s thread_id);
                           ("status", s "completed");
                           ("startedAt", num (now_s ()));
                           ("completedAt", num (now_s ())) ] ) ]) ];
        Ok
          (obj
             [ ( "turn",
                 obj
                   [ ("id", s prompt_id);
                     ("threadId", s thread_id);
                     ("status", s "inProgress");
                     ("startedAt", num (now_s ()));
                     ("items", Json.Array [ user; agent ]) ] ) ])
      end
      else begin
        (* permission preset rides the turn; apply before
           admission so this turn's tool calls ask (or not)
           under the preset the composer shows *)
        apply_permission_preset dispatch state ~thread_id params;
        (* model selection may ride the turn; switch first
           so this turn runs on the chosen channel *)
        (match resolve_model dispatch params with
         | Some model ->
             ignore
               (call dispatch ~method_:"POST"
                  ~path:("/api/session/" ^ thread_id ^ "/model")
                  ~body:(obj [ ("model", model) ]) ())
         | None -> ());
        (* The prompt id is the user message id. For
           turn/start it is also the turn id; a steer joins
           the running turn (expectedTurnId), so it must not
           replace the session's turn mapping or every later
           item lands in a phantom turn. *)
        let prompt_id = mint_turn_id () in
        let turn_id =
          if method_ = "turn/steer" then
            match str_field "expectedTurnId" params with
            | Some expected when expected <> "" -> expected
            | _ -> (
                match Hashtbl.find_opt state.turns thread_id with
                | Some current -> current
                | None -> prompt_id)
          else prompt_id
        in
        Hashtbl.replace state.turns thread_id turn_id;
        Hashtbl.replace state.watched thread_id ();
        let body =
          obj
            ([ ("id", s prompt_id); ("text", s text);
               ( "delivery",
                 s (if method_ = "turn/steer" then "steer" else "steer") )
             ]
            @ (if files = [] then []
               else [ ("files", Json.Array files) ]))
        in
        (match
           call dispatch ~method_:"POST"
             ~path:("/api/session/" ^ thread_id ^ "/prompt")
             ~body ()
         with
         | Ok _ ->
             (* cxu original back-end echo: item/completed
                userMessage right after admission, before any
                assistant item. Without it the only user row
                is the composer's optimistic "waiting" row,
                appended after every persisted assistant row
                (AAAA---BBBB instead of A-B-A-B, user
                2026-12-31). *)
             let item =
               user_item ~files ~id:prompt_id ~turn_id ~thread_id ~text
                 ~started_at:(Some (num (now_s ())))
             in
             state.pending_notifications <-
               state.pending_notifications
               @ [ notification "item/completed"
                     (obj
                        [ ("threadId", s thread_id);
                          ("turnId", s turn_id);
                          ("item", item) ]) ];
             Ok
               (obj
                  [ ( "turn",
                      obj
                        [ ("id", s turn_id);
                          ("threadId", s thread_id);
                          ("status", s "inProgress");
                          ("startedAt", num (now_s ()));
                          ("items", Json.Array [ item ]) ] ) ])
         | Error message ->
             if method_ <> "turn/steer" then
               Hashtbl.remove state.turns thread_id;
             Error message)
      end
  | "turn/interrupt" ->
      let* thread_id = thread_id_of params in
      (match
         call dispatch ~method_:"POST"
           ~path:("/api/session/" ^ thread_id ^ "/interrupt")
           ~body:(obj []) ()
       with
       | Ok _ -> Ok (obj [])
       | Error message -> Error message)
  | "thread/archive" ->
      let* thread_id = thread_id_of params in
      if ext_parse_thread_id thread_id <> None then
        Error
          "external CLI history is read-only here; manage            it in that CLI"
      else
      (match
         call dispatch ~method_:"PATCH"
           ~path:("/api/session/" ^ thread_id)
           ~body:(obj [ ("archived", Json.Bool true) ]) ()
       with
       | Ok _ -> Ok (obj [])
       | Error message -> Error message)
  | "thread/delete" ->
      let* thread_id = thread_id_of params in
      if ext_parse_thread_id thread_id <> None then
        Error
          "external CLI history is read-only here; manage            it in that CLI"
      else
      (match
         call dispatch ~method_:"DELETE"
           ~path:("/api/session/" ^ thread_id) ()
       with
       | Ok _ -> Ok (obj [])
       | Error message -> Error message)
  | "thread/name/set" ->
      let* thread_id = thread_id_of params in
      if ext_parse_thread_id thread_id <> None then
        Error
          "external CLI history is read-only here; manage            it in that CLI"
      else
      let name =
        match str_field "name" params with
        | Some name -> name
        | None -> str_field_default "title" "" params
      in
      (match
         call dispatch ~method_:"PATCH"
           ~path:("/api/session/" ^ thread_id)
           ~body:(obj [ ("title", s name) ]) ()
       with
       | Ok _ -> Ok (obj [])
       | Error message -> Error message)
  | "thread/compact/start" ->
      let* thread_id = thread_id_of params in
      if ext_parse_thread_id thread_id <> None then
        Error
          "external CLI history is read-only here; manage            it in that CLI"
      else
      (match
         call dispatch ~method_:"POST"
           ~path:("/api/session/" ^ thread_id ^ "/compact")
           ~body:(obj []) ()
       with
       | Ok _ -> Ok (obj [])
       | Error message -> Error message)
  | "terminal/list" | "terminal/create" | "terminal/write"
  | "terminal/resize" | "terminal/read" | "terminal/kill"
  | "terminal/forget" | "thread/tui/start" | "thread/tui/stop"
  | "thread/tui/features" ->
      terminal_rpc dispatch state ~method_ ~params
  | method_
    when starts_with "ui/git/" method_ ->
      Web_panel.git_rpc ~method_ ~params
  | "fs/readFile" | "fs/writeFile" -> (
      match Web_panel.fs_rpc ~method_ ~params with
      | Some result -> result
      | None -> Error ("unsupported cxu rpc method: " ^ method_))
  | "command/exec" ->
      Web_panel.command_exec ~params
        ~notify:(fun process_id text ->
          state.pending_notifications <-
            state.pending_notifications
            @ [ notification "command/exec/outputDelta"
                  (obj
                     [ ("processId", s process_id);
                       ( "deltaBase64",
                         s (Web_panel.base64_encode text) ) ]) ])
  | "command/exec/write" ->
      Web_panel.command_exec_write ~params
  | "command/exec/terminate" ->
      Web_panel.command_exec_terminate ~params
  | "command/exec/resize" ->
      (* transcript track has no tty to resize; the size is
         front-end state only *)
      Ok (obj [])
  (* tooling six: empty shapes, panels render empty rather
     than erroring (stub list in docs/CXU-WEB.md) *)
  | "mcpServerStatus/list" | "app/list" ->
      Ok (obj [ ("data", Json.Array []) ])
  | "skills/list" ->
      let cwds =
        match Json.find "cwds" params with
        | Some (Json.Array items) ->
            List.filter_map Json.as_string items
        | _ -> [ Sys.getcwd () ]
      in
      Ok
        (obj
           [ ( "data",
               Json.Array
                 (List.map
                    (fun cwd ->
                      obj
                        [ ("cwd", s cwd);
                          ("skills", Json.Array []);
                          ("errors", Json.Array []) ])
                    cwds) ) ])
  | "hooks/list" ->
      let cwds =
        match Json.find "cwds" params with
        | Some (Json.Array items) ->
            List.filter_map Json.as_string items
        | _ -> [ Sys.getcwd () ]
      in
      Ok
        (obj
           [ ( "data",
               Json.Array
                 (List.map
                    (fun cwd ->
                      obj
                        [ ("cwd", s cwd);
                          ("hooks", Json.Array []);
                          ("warnings", Json.Array []);
                          ("errors", Json.Array []) ])
                    cwds) ) ])
  | "plugin/list" ->
      Ok
        (obj
           [ ("marketplaces", Json.Array []);
             ("data", Json.Array []) ])
  | "plugin/installed" ->
      Ok (obj [ ("data", Json.Array []) ])
  | _ ->
      Error
        ("unsupported cxu rpc method: " ^ method_
       ^ " (ococ cxu-web adapter stage 2)")

(* --- HTTP boot + panel stub surface --- *)

let settings_slugs =
  [ "codex-cli"; "claude-cli"; "codebuddy-cli"; "agy-cli";
    "auggie-cli"; "cline-cli"; "command-code-cli"; "grok-cli";
    "muse-cli"; "pi-cli"; "opencode-cli"; "opencode-v2-cli";
    "kilo-cli"; "kiro-cli"; "copilot-cli" ]

let ends_with_suffix text suffix =
  String.length text >= String.length suffix
  && String.sub text
       (String.length text - String.length suffix)
       (String.length suffix)
     = suffix

(* Root paths the cxu front-end owns. Anything else falls
   through to native routing untouched. *)
let is_cxu_http_path ~method_ ~path =
  Web_ssh.is_ssh_http_path ~method_ ~path
  ||
  match (method_, path) with
  | "GET", "/api/session" -> true
  | "POST", "/api/engine/start" -> true
  | "POST", "/api/attachments/upload" -> true
  | "GET", "/api/providers" -> true
  | ("GET" | "PATCH"), "/api/preferences" -> true
  | ("GET" | "POST"), "/api/composer/entries" -> true
  | "GET", "/api/workspace/roots" -> true
  | "GET", "/api/system/metrics" -> true
  | "GET", "/api/version" -> true
  | "GET", "/api/about" -> true
  | ("GET" | "PUT" | "PATCH"), "/api/thread-runtime" -> true
  | "GET", "/api/auth/config" -> true
  | "POST", ("/api/login" | "/api/login/2fa" | "/api/register") ->
      true
  | "GET", "/api/codex/capabilities" -> true
  | "GET", "/api/cli/installations" -> true
  | "GET", "/api/codex/cli-update/status" -> true
  | "POST", "/api/workspace/git" -> true
  | "POST",
      ( "/api/workspace/code-workspace/read"
      | "/api/workspace/code-workspace/write"
      | "/api/workspace/ensure-agents"
      | "/api/workspace/list-directory"
      | "/api/workspace/read-file"
      | "/api/workspace/write-file"
      | "/api/workspace/create-file"
      | "/api/workspace/create-directory"
      | "/api/workspace/delete-path"
      | "/api/workspace/rename-path"
      | "/api/workspace/copy-path"
      | "/api/workspace/search"
      | "/api/workspace/pdf" ) ->
      true
  | "POST",
      ( "/api/codex/orchestration/board"
      | "/api/codex/setting-assistant/chat"
      | "/api/codex/command-center/group/members"
      | "/api/codex/command-center/group/messages" ) ->
      true
  | ("PATCH" | "DELETE"), path
    when starts_with "/api/codex/command-center/group/members/"
           path ->
      true
  | "GET", "/api/codex/relays" -> true
  | "GET", "/api/projects" -> true
  | "GET", "/api/members" -> true
  | "POST", "/api/workspace/sa-vm-skill" -> true
  | "GET", "/api/workspace/sa-vm-status" -> true
  | ("GET" | "PATCH"), path
    when starts_with "/api/codex/settings/" path ->
      true
  | "GET", path
    when starts_with "/api/usage" path
         || starts_with "/api/gateway" path
         || starts_with "/api/admin/" path
         || starts_with "/api/totp/" path
         || starts_with "/api/codex/egress" path
         || starts_with "/api/codex/forward-settings" path
         || starts_with "/api/codex/relay-settings" path
         || starts_with "/api/codex/connectors" path
         || starts_with "/api/launch-adapters" path
         || starts_with "/api/scheduled-tasks" path
         || starts_with "/api/service-accounts" path
         || starts_with "/api/plugins" path
         || starts_with "/api/audit/" path
         || starts_with "/api/pricing" path
         || starts_with "/api/image-history" path
         || starts_with "/api/thread-usage" path
         || starts_with "/api/project-usage" path
         || starts_with "/api/codex/free-model-access" path
         || starts_with "/api/codex/freebuff" path
         || starts_with "/api/codex/cline" path
         || starts_with "/api/codex/orchestration" path
         || starts_with "/api/codex/command-center" path ->
      true
  | "POST", "/api/codex/relay-settings" -> true
  | "POST",
      ( "/api/provider/fetch-models" | "/api/provider/test"
      | "/api/provider/test-chat" | "/api/provider/catalog/preview"
      | "/api/provider/catalog/import"
      | "/api/codex/relay-settings/free-ollama/import"
      | "/api/codex/relay-settings/omniroute-free/import"
      | "/api/codex/relay-settings/d2api/import" ) ->
      true
  | ("GET" | "PUT"), path
    when starts_with "/api/codex/relay-settings/" path ->
      true
  | "GET", "/api/provider/details" -> true
  | "GET",
      ( "/api/profile/export" | "/api/relay-config/export"
      | "/api/relay-backup/export" ) ->
      true
  | "POST",
      ( "/api/profile/import" | "/api/relay-config/import"
      | "/api/relay-backup/import" | "/api/gateway/reset" ) ->
      true
  | _ -> false

let relays_directory_json () =
  (* composer relay selector projection of the same store *)
  match Web_backend.providers_json_public () with
  | Json.Array providers ->
      Json.Array
        (List.filter_map
           (fun provider ->
             match str_field "id" provider with
             | None -> None
             | Some provider_id ->
                 let groups =
                   match Json.find "groups" provider with
                   | Some (Json.Array groups) ->
                       List.map
                         (fun group ->
                           obj
                             [ ( "groupId",
                                 s (str_field_default "id" "" group) );
                               ( "groupName",
                                 s
                                   (str_field_default "name"
                                      (str_field_default "id" ""
                                         group)
                                      group) );
                               ("kind", s "text");
                               ("enabled", Json.Bool true);
                               ( "groupRatio",
                                 Option.value
                                   (Json.find "groupRatio" group)
                                   ~default:(Json.Number "1") );
                               ( "models",
                                 Option.value
                                   (Json.find "models" group)
                                   ~default:(Json.Array []) );
                               ( "supportedEndpointTypes",
                                 Json.Array [] );
                               ( "responseProtocol",
                                 s
                                   (str_field_default
                                      "responseProtocol"
                                      "openai-response" group) );
                               ( "responseProtocolMode",
                                 s "auto" ) ])
                         groups
                   | _ -> []
                 in
                 Some
                   (obj
                      [ ("providerId", s provider_id);
                        ( "providerName",
                          s
                            (str_field_default "name" provider_id
                               provider) );
                        ( "providerKind",
                          s
                            (str_field_default "kind"
                               "responsesRelay" provider) );
                        ( "defaultModel",
                          match str_field "defaultModel" provider with
                          | Some model -> s model
                          | None -> Json.Null );
                        ( "models",
                          Option.value
                            (Json.find "nativeModels" provider)
                            ~default:(Json.Array []) );
                        ("groups", Json.Array groups) ]))
           providers)
  | _ -> Json.Array []

(* Local single-user admin (user 2026-12-30: Member login
   email/password screen with admin@example.com rejected).
   ococ serve is the user's own machine; there is no member
   database. Session always carries the full admin AuthUser
   shape so the front-end never falls into member login. *)
let admin_user () =
  obj
    [ ("id", s "admin");
      ("email", s "admin@localhost");
      ("username", s "admin");
      ("role", s "admin");
      ("status", s "active");
      ("balance", Json.Number "0");
      ("concurrency", Json.Number "0");
      ("totpEnabled", Json.Bool false);
      ("allowedProviderIds", Json.Array []);
      ("maxPermission", s "dangerBypass");
      ("allowWrite", Json.Bool true);
      ("allowNetwork", Json.Bool true);
      ("allowDangerBypass", Json.Bool true);
      ("workspaceRoot", s (Sys.getcwd ())) ]

let session_json () =
  let token =
    Option.value (Web_backend.ensure_token ()) ~default:""
  in
  obj
    [ ("authenticated", Json.Bool true);
      ("token", s token);
      ("user", admin_user ());
      ("loginRequired", Json.Bool false);
      ( "websocket",
        obj
          [ ("profile", s "ococ");
            ("path", s "/cxu-web/ws");
            ("heartbeatIntervalMs", Json.Number "15000");
            ("heartbeatTimeoutMs", Json.Number "45000");
            ("handshakeTimeoutMs", Json.Number "10000");
            ("reconnectBaseDelayMs", Json.Number "1000");
            ("reconnectMaxDelayMs", Json.Number "15000") ] );
      ( "legalConsent",
        obj
          [ ("required", Json.Bool false);
            ("version", s "");
            ("minReadSeconds", Json.Number "0") ] );
      ("desktopTrustedLocal", Json.Bool true) ]

(* --- workspace file routes (Create Full Auto Chat flow,
   user 2026-12-31 real-device 404): the copied front-end
   writes <cwd>/cxu.code-workspace, ensures AGENTS.md and
   browses directories through root /api/workspace/* paths.
   Semantics copied from the cxu original server
   (codeWorkspace.ts / workspaceAgents.ts / index.ts
   workspace cases): .code-workspace only, folders array
   of relative paths, other document keys preserved,
   existing-directory validation, {error} 400 shape.
   Local single-user admin: no member workspace root
   restriction, same as the original admin path. *)

let ws_error message = (400, obj [ ("error", s message) ])

let ws_body body =
  match Json.parse body with
  | Ok (Json.Object _ as json) -> json
  | _ -> obj []

let ws_expand_home path =
  if path = "~" then
    Option.value (Sys.getenv_opt "HOME") ~default:path
  else if starts_with "~/" path then
    match Sys.getenv_opt "HOME" with
    | Some home ->
        Filename.concat home
          (String.sub path 2 (String.length path - 2))
    | None -> path
  else path

(* lexical absolute normalization (node path.resolve):
   collapse "." and ".." without touching the disk, so a
   not-yet-existing workspace file path still resolves *)
let ws_normalize path =
  let absolute = starts_with "/" path in
  let parts =
    String.split_on_char '/' path
    |> List.fold_left
         (fun acc part ->
           match part with
           | "" | "." -> acc
           | ".." -> (
               match acc with
               | [] -> if absolute then [] else [ ".." ]
               | ".." :: _ -> ".." :: acc
               | _ :: rest -> rest)
           | part -> part :: acc)
         []
    |> List.rev
  in
  let joined = String.concat "/" parts in
  if absolute then "/" ^ joined
  else if joined = "" then "."
  else joined

let ws_resolve ?cwd path =
  let trimmed = String.trim path in
  if trimmed = "" then Error "Missing workspace path"
  else
    let expanded = ws_expand_home trimmed in
    let absolute =
      if starts_with "/" expanded then expanded
      else
        let base =
          match cwd with
          | Some cwd when String.trim cwd <> "" ->
              ws_expand_home (String.trim cwd)
          | _ -> Sys.getcwd ()
        in
        let base =
          if starts_with "/" base then base
          else Filename.concat (Sys.getcwd ()) base
        in
        Filename.concat base expanded
    in
    Ok (ws_normalize absolute)

let ws_is_dir path =
  try (Unix.stat path).Unix.st_kind = Unix.S_DIR
  with Unix.Unix_error _ -> false

let ws_is_file path =
  try (Unix.stat path).Unix.st_kind = Unix.S_REG
  with Unix.Unix_error _ -> false

let ws_read_file path =
  let ic = open_in_bin path in
  let length = in_channel_length ic in
  let contents = really_input_string ic length in
  close_in ic;
  contents

let ws_write_file path contents =
  let oc = open_out_bin path in
  output_string oc contents;
  close_out oc

let rec ws_mkdir_p path =
  if path = "" || path = "/" || path = "." then ()
  else if ws_is_dir path then ()
  else begin
    ws_mkdir_p (Filename.dirname path);
    try Unix.mkdir path 0o755
    with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
  end

let ws_unique paths =
  let seen = Hashtbl.create 16 in
  List.filter
    (fun path ->
      if Hashtbl.mem seen path then false
      else begin
        Hashtbl.add seen path ();
        true
      end)
    paths

(* node path.relative for absolute paths *)
let ws_relative ~from_dir path =
  let split p =
    String.split_on_char '/' p |> List.filter (fun x -> x <> "")
  in
  let from_parts = split from_dir and to_parts = split path in
  let rec common a b =
    match (a, b) with
    | x :: xs, y :: ys when x = y -> common xs ys
    | _ -> (a, b)
  in
  let from_rest, to_rest = common from_parts to_parts in
  let ups = List.map (fun _ -> "..") from_rest in
  match ups @ to_rest with
  | [] -> "."
  | parts -> String.concat "/" parts

let ws_is_code_workspace path =
  ends_with_suffix (String.lowercase_ascii (String.trim path))
    ".code-workspace"

let ws_parse_document contents =
  match Json.parse contents with
  | Ok (Json.Object fields) -> Ok fields
  | _ ->
      Error
        "The .code-workspace file is not valid JSON with comments"

let ws_code_workspace_read body =
  let json = ws_body body in
  match ws_resolve (str_field_default "path" "" json) with
  | Error message -> ws_error message
  | Ok resolved ->
      if not (ws_is_code_workspace resolved) then
        ws_error "Only .code-workspace files can be opened"
      else if not (ws_is_file resolved) then
        ws_error
          (if Sys.file_exists resolved then
             "Workspace file is not a file"
           else
             Printf.sprintf "ENOENT: no such file or directory, stat '%s'"
               resolved)
      else if (Unix.stat resolved).Unix.st_size > 1024 * 1024 then
        ws_error "Workspace file exceeds the 1 MiB limit"
      else
        match ws_parse_document (ws_read_file resolved) with
        | Error message -> ws_error message
        | Ok fields -> (
            match List.assoc_opt "folders" fields with
            | Some (Json.Array folders) ->
                let dir = Filename.dirname resolved in
                let roots =
                  folders
                  |> List.filter_map (fun folder ->
                         match str_field "path" folder with
                         | Some path when String.trim path <> "" ->
                             Some
                               (ws_normalize
                                  (if starts_with "/" (String.trim path)
                                   then String.trim path
                                   else
                                     Filename.concat dir
                                       (String.trim path)))
                         | _ -> None)
                  |> ws_unique
                in
                (match roots with
                 | [] ->
                     ws_error
                       "The .code-workspace file does not contain any folder paths"
                 | cwd :: additional -> (
                     match
                       List.find_opt
                         (fun root -> not (ws_is_dir root))
                         roots
                     with
                     | Some root ->
                         ws_error
                           (Printf.sprintf
                              "Workspace folder is not a directory: %s"
                              root)
                     | None ->
                         ( 200,
                           obj
                             [ ( "data",
                                 obj
                                   [ ("path", s resolved);
                                     ("cwd", s cwd);
                                     ( "additionalRoots",
                                       Json.Array
                                         (List.map s additional) )
                                   ] )
                             ] )))
            | _ ->
                ws_error
                  "The .code-workspace file must define a folders array")

let ws_code_workspace_write body =
  let json = ws_body body in
  let additional =
    match Json.find "additionalRoots" json with
    | None -> Some []
    | Some (Json.Array items) ->
        let strings =
          List.filter_map
            (function Json.String value -> Some value | _ -> None)
            items
        in
        if
          List.length strings = List.length items
          && List.length items <= 128
          && List.for_all
               (fun value -> String.length value <= 4096)
               strings
        then Some strings
        else None
    | Some _ -> None
  in
  match additional with
  | None -> ws_error "Additional workspace folders are invalid"
  | Some additional -> (
      match
        ( ws_resolve (str_field_default "path" "" json),
          ws_resolve (str_field_default "cwd" "" json) )
      with
      | Error message, _ | _, Error message -> ws_error message
      | Ok resolved_path, Ok resolved_cwd ->
          if not (ws_is_code_workspace resolved_path) then
            ws_error "Only .code-workspace files can be written"
          else
            let resolved_roots =
              List.filter_map
                (fun root ->
                  match ws_resolve root with
                  | Ok resolved -> Some resolved
                  | Error _ -> None)
                additional
            in
            if
              (not (ws_is_dir resolved_cwd))
              || List.exists
                   (fun root -> not (ws_is_dir root))
                   resolved_roots
            then
              ws_error
                "Every workspace folder must be an existing directory"
            else
              let existing =
                if Sys.file_exists resolved_path then
                  Some (ws_read_file resolved_path)
                else None
              in
              let document =
                match existing with
                | Some contents when String.trim contents <> "" ->
                    ws_parse_document contents
                | _ -> Ok []
              in
              (match document with
               | Error message -> ws_error message
               | Ok fields ->
                   let dir = Filename.dirname resolved_path in
                   let folders =
                     ws_unique (resolved_cwd :: resolved_roots)
                     |> List.map (fun folder ->
                            obj
                              [ ( "path",
                                  s (ws_relative ~from_dir:dir folder)
                                ) ])
                   in
                   let fields =
                     if List.mem_assoc "folders" fields then
                       List.map
                         (fun (key, value) ->
                           if key = "folders" then
                             (key, Json.Array folders)
                           else (key, value))
                         fields
                     else fields @ [ ("folders", Json.Array folders) ]
                   in
                   (try
                      ws_mkdir_p dir;
                      ws_write_file resolved_path
                        (Json.to_string_pretty (obj fields) ^ "\n");
                      ( 200,
                        obj
                          [ ( "data",
                              obj [ ("path", s resolved_path) ] )
                          ] )
                    with Unix.Unix_error (error, _, _) ->
                      ws_error (Unix.error_message error))))

(* workspaceAgents.ts merge semantics *)
let ws_agents_rule = Web_ssh.agents_rule

let ws_ensure_agents body =
  let json = ws_body body in
  match ws_resolve (str_field_default "path" "" json) with
  | Error message -> ws_error message
  | Ok resolved ->
      if not (ws_is_dir resolved) then
        ws_error "Workspace path is not a directory"
      else
        let path = Filename.concat resolved "AGENTS.md" in
        let existing =
          if Sys.file_exists path then Some (ws_read_file path)
          else None
        in
        let first_line =
          "在 Windows PowerShell 环境中处理包含中文的文件时，必须显式使用 UTF-8 编码。"
        in
        let contains text needle =
          let lt = String.length text and ln = String.length needle in
          let rec go i =
            i + ln <= lt
            && (String.sub text i ln = needle || go (i + 1))
          in
          ln = 0 || go 0
        in
        let content, created, updated =
          match existing with
          | None -> (ws_agents_rule ^ "\n", true, false)
          | Some "" -> (ws_agents_rule ^ "\n", false, true)
          | Some text when contains text first_line ->
              (text, false, false)
          | Some text ->
              let trimmed =
                let rec cut i =
                  if
                    i > 0
                    && (text.[i - 1] = ' ' || text.[i - 1] = '\t'
                       || text.[i - 1] = '\n' || text.[i - 1] = '\r')
                  then cut (i - 1)
                  else i
                in
                String.sub text 0 (cut (String.length text))
              in
              (trimmed ^ "\n\n" ^ ws_agents_rule ^ "\n", false, true)
        in
        (try
           if created || updated then ws_write_file path content;
           ( 200,
             obj
               [ ( "data",
                   obj
                     [ ("path", s path);
                       ("created", Json.Bool created);
                       ("updated", Json.Bool updated) ] )
               ] )
         with Unix.Unix_error (error, _, _) ->
           ws_error (Unix.error_message error))

let ws_list_directory body =
  let json = ws_body body in
  let path = str_field_default "path" "" json in
  let cwd = str_field "cwd" json in
  let target =
    if String.trim path = "" then Option.value cwd ~default:""
    else path
  in
  match ws_resolve ?cwd target with
  | Error message -> ws_error message
  | Ok resolved -> (
      try
        let names = Sys.readdir resolved in
        let entries =
          Array.to_list names
          |> List.map (fun name ->
                 let full = Filename.concat resolved name in
                 obj
                   [ ("fileName", s name);
                     ("isDirectory", Json.Bool (ws_is_dir full));
                     ("isFile", Json.Bool (ws_is_file full)) ])
        in
        (200, obj [ ("entries", Json.Array entries) ])
      with
      | Sys_error message -> ws_error message
      | Unix.Unix_error (error, _, _) ->
          ws_error (Unix.error_message error))

(* Composer provider list = relay channels (cxu.json, same
   store as the TUI) + opencode catalog providers available
   in this serve (free models and providers connected in
   the TUI, same /api/model caliber as /model). Catalog
   entries are projected to the ProviderConfig shape with
   one keyless group; only id/name cross over -- catalog
   settings (apiKey/baseURL) never leave the serve. Relay
   sync entries are excluded: the relay channel
   itself already represents them. *)
let catalog_providers dispatch =
  let relay_ids = relay_provider_ids () in
  let provider_names =
    match call dispatch ~method_:"GET" ~path:"/api/provider" () with
    | Ok (Json.Array providers) ->
        List.filter_map
          (fun provider ->
            match (str_field "id" provider, str_field "name" provider) with
            | Some id, Some name -> Some (id, name)
            | _ -> None)
          providers
    | _ -> []
  in
  match call dispatch ~method_:"GET" ~path:"/api/model" () with
  | Ok (Json.Array models) ->
      (* linear dedup: the catalog carries ~10k models and
         exists+append per model made /api/providers
         quadratic per provider (user 2026-12-31 list
         loading slow) *)
      let order = ref [] in
      let by_provider = Hashtbl.create 16 in
      let seen = Hashtbl.create 1024 in
      let relay_set = Hashtbl.create 16 in
      List.iter (fun id -> Hashtbl.replace relay_set id ()) relay_ids;
      List.iter
        (fun entry ->
          match (str_field "id" entry, str_field "providerID" entry) with
          | Some model_id, Some provider_id
            when model_id <> "" && provider_id <> ""
                 && not (Hashtbl.mem relay_set provider_id)
                 && decode_relay_entry provider_id = None ->
              let key = provider_id ^ "\000" ^ model_id in
              if not (Hashtbl.mem seen key) then begin
                Hashtbl.replace seen key ();
                let existing =
                  match Hashtbl.find_opt by_provider provider_id with
                  | Some models -> models
                  | None ->
                      order := provider_id :: !order;
                      []
                in
                Hashtbl.replace by_provider provider_id
                  (( model_id,
                     str_field_default "name" model_id entry )
                  :: existing)
              end
          | _ -> ())
        models;
      List.rev !order
      |> List.map (fun provider_id ->
             let models =
               List.rev
                 (Option.value
                    (Hashtbl.find_opt by_provider provider_id)
                    ~default:[])
             in
             let model_ids = List.map fst models in
             obj
               [ ("id", s provider_id);
                 ("kind", s "openai");
                 ( "name",
                   s
                     (Option.value
                        (List.assoc_opt provider_id provider_names)
                        ~default:provider_id) );
                 ( "defaultModel",
                   s (Option.value (List.nth_opt model_ids 0) ~default:"") );
                 ( "nativeModels",
                   Json.Array (List.map s model_ids) );
                 ("modelAliases", Json.Array []);
                 ( "modelDisplayNames",
                   obj (List.map (fun (id, name) -> (id, s name)) models) );
                 ( "groups",
                   Json.Array
                     [ obj
                         [ ("id", s provider_id);
                           ("name", s provider_id);
                           ("kind", s "text");
                           ("status", s "enabled");
                           ("groupRatio", Json.Number "1");
                           ( "models",
                             Json.Array (List.map s model_ids) );
                           ("keys", Json.Array []);
                           ("authType", s "none");
                           ("credentialMode", s "provider") ] ] );
                 ("createdAt", Json.Number "0");
                 ("updatedAt", Json.Number "0") ])
  | _ -> []

(* --- CLI installation detection ---
   The Conversations tab row lists every CLI the original
   cxu supports; showing icons for CLIs this machine does
   not have is noise (user 2026-12-31: filter uninstalled).
   A CLI counts as installed when its binary is on PATH,
   its config directory exists, or cxu-relay has it enabled
   (cxu-relay-clients.json entry; off removes the entry).
   OpenCode is this binary and always present. Shape is
   the front-end's CliInstallationsStatus contract:
   per kind {installations, preferredPath, effectivePath};
   an empty installations list means not installed. *)
let cli_kinds =
  (* kind, binary names, config dirs under HOME, relay id *)
  [ ("codex", [ "codex" ], [ ".codex" ], Some "codex");
    ("claude", [ "claude" ], [ ".claude" ], Some "claude");
    ( "codebuddy",
      [ "codebuddy" ],
      [ ".codebuddy" ],
      Some "codebuddy" );
    ("agy", [ "agy" ], [ ".gemini"; ".antigravity" ], Some "agy");
    ("auggie", [ "auggie" ], [ ".augment" ], Some "auggie");
    ("cline", [ "cline" ], [ ".cline" ], Some "cline");
    ( "command-code",
      [ "command-code"; "commandcode" ],
      [ ".commandcode" ],
      Some "command-code" );
    ("grok", [ "grok" ], [ ".grok" ], Some "grok");
    ("muse", [ "muse" ], [ ".muse" ], Some "meta");
    ("pi", [ "pi" ], [ ".pi" ], Some "pi");
    ( "opencode",
      [ "opencode"; "ococ"; "opencode-fast" ],
      [ ".config/opencode" ],
      None );
    ("opencode-v2", [ "opencode-v2" ], [], None);
    ("kilo", [ "kilo" ], [ ".config/kilo" ], Some "kilo");
    ("kiro", [ "kiro" ], [ ".kiro" ], Some "kiro");
    ("copilot", [ "copilot" ], [ ".copilot" ], Some "copilot") ]

let find_on_path names =
  let path_dirs =
    match Sys.getenv_opt "PATH" with
    | Some path ->
        String.split_on_char
          (if Sys.win32 then ';' else ':')
          path
        |> List.filter (fun dir -> dir <> "")
    | None -> []
  in
  let suffixes =
    if Sys.win32 then [ ".exe"; ".cmd"; ".bat"; "" ] else [ "" ]
  in
  let executable path =
    try
      Unix.access path [ Unix.X_OK ];
      not (Sys.is_directory path)
    with Unix.Unix_error _ | Sys_error _ -> false
  in
  List.find_map
    (fun name ->
      List.find_map
        (fun dir ->
          List.find_map
            (fun suffix ->
              let candidate =
                Filename.concat dir (name ^ suffix)
              in
              if executable candidate then Some candidate
              else None)
            suffixes)
        path_dirs)
    names

let relay_enabled_ids () =
  let path =
    Filename.concat (Web_backend.config_dir ())
      "cxu-relay-clients.json"
  in
  match Web_backend.read_file path with
  | None -> []
  | Some text -> (
      match Json.parse text with
      | Ok (Json.Object fields) -> List.map fst fields
      | _ -> [])

let cli_installations_json ?kinds () =
  let home =
    match Sys.getenv_opt "HOME" with
    | Some home when home <> "" -> Some home
    | _ -> Sys.getenv_opt "USERPROFILE"
  in
  let relay_ids = relay_enabled_ids () in
  let status_of (kind, binaries, config_dirs, relay_id) =
    let installation path source embedded =
      obj
        ([ ("path", s path);
           ("version", Json.Null);
           ("source", s source) ]
        @
        if embedded then [ ("embedded", Json.Bool true) ]
        else [])
    in
    let found =
      if kind = "opencode" then
        (* this binary is OpenCode; always installed *)
        Some
          (installation Sys.executable_name "embedded" true)
      else
        match find_on_path binaries with
        | Some path -> Some (installation path "path" false)
        | None -> (
            let config_hit =
              match home with
              | None -> None
              | Some home ->
                  List.find_map
                    (fun dir ->
                      let candidate =
                        List.fold_left Filename.concat home
                          (String.split_on_char '/' dir)
                      in
                      if Sys.file_exists candidate then
                        Some candidate
                      else None)
                    config_dirs
            in
            match config_hit with
            | Some path ->
                Some (installation path "config" false)
            | None -> (
                match relay_id with
                | Some id when List.mem id relay_ids ->
                    Some
                      (installation
                         (Filename.concat
                            (Web_backend.config_dir ())
                            "cxu-relay-clients.json")
                         "relay" false)
                | _ -> None))
    in
    let installations =
      match found with Some entry -> [ entry ] | None -> []
    in
    let effective =
      match found with
      | Some entry -> str_field_default "path" "" entry
      | None -> ""
    in
    obj
      ([ ("installations", Json.Array installations);
         ( "preferredPath",
           if effective = "" then Json.Null else s effective );
         ("effectivePath", s effective) ]
      @
      if kind = "opencode" then
        [ ("embedded", Json.Bool true) ]
      else [])
  in
  let selected =
    match kinds with
    | None -> cli_kinds
    | Some wanted ->
        List.filter
          (fun (kind, _, _, _) -> List.mem kind wanted)
          cli_kinds
  in
  obj
    (List.map
       (fun ((kind, _, _, _) as entry) ->
         (kind, status_of entry))
       selected)
(* Per-session usage records cache keyed by the session's
   time.updated: /api/usage/* used to re-fetch and re-scan
   every message of every session per request (N+1, user
   2026-12-31 list loading slow). A session whose updated
   stamp is unchanged cannot have new usage records; a
   price-book reload (store identity change) clears it. *)
let usage_records_cache :
    (Web_price.store
    * (string, float * (float * Json.t) list) Hashtbl.t)
    option
    ref =
  ref None

(* --- Command Center setting assistant (user 2027-01-01:
   Command Center is the focus, understand then do).

   Original contract: POST /api/codex/setting-assistant/chat
   {messages, providerId?, model?} ->
   {data:{reply, actions:[{action,status,detail|error}],
   providerId, model}}. The model only emits structured
   actions (JSON reply); the back-end executes them
   against real ococ surfaces: session create/prompt
   (dispatch fan-out, race, split), relay store, CLI
   settings, preferences/theme, orchestration board/
   inbox/gates, global memory file. External CLI
   backends (codex/claude/agy/...) run for real via
   Web_panel.dispatch_external (cxu-relay launcher when
   relay is on, bare binary otherwise; not installed
   is an explicit action error, never a fake success).
   mini/opencode/opencode-v2/freehand run on the ococ
   store. *)

let assistant_backends =
  [ "mini"; "freehand"; "opencode"; "opencode-v2" ]

let assistant_all_backends =
  assistant_backends
  @ [ "codex"; "claude"; "codebuddy"; "agy"; "auggie";
      "cline"; "command-code"; "grok"; "muse"; "pi"; "kilo";
      "kiro"; "copilot" ]

let provider_models provider =
  let native =
    match Json.find "nativeModels" provider with
    | Some (Json.Array models) ->
        List.filter_map Json.as_string models
    | _ -> []
  in
  let group_models =
    match Json.find "groups" provider with
    | Some (Json.Array groups) ->
        List.concat_map
          (fun group ->
            match Json.find "models" group with
            | Some (Json.Array models) ->
                List.filter_map Json.as_string models
            | _ -> [])
          groups
    | _ -> []
  in
  native @ group_models

let provider_base_url provider model =
  let groups =
    match Json.find "groups" provider with
    | Some (Json.Array groups) -> groups
    | _ -> []
  in
  let group =
    List.find_opt
      (fun group ->
        match Json.find "models" group with
        | Some (Json.Array models) ->
            List.mem model
              (List.filter_map Json.as_string models)
        | _ -> false)
      groups
  in
  let from_group =
    Option.bind group (fun group -> str_field "baseUrl" group)
  in
  match from_group with
  | Some url when url <> "" -> Some (url, group)
  | _ -> (
      match str_field "baseUrl" provider with
      | Some url when url <> "" -> Some (url, group)
      | _ -> None)

let provider_key provider group =
  let group_key =
    Option.bind group (fun group ->
        match Json.find "keys" group with
        | Some (Json.Array keys) ->
            List.find_opt
              (fun key -> String.trim key <> "")
              (List.filter_map Json.as_string keys)
        | _ -> None)
  in
  match group_key with
  | Some key -> Some (String.trim key)
  | None -> (
      match str_field "apiKey" provider with
      | Some key when String.trim key <> "" ->
          Some (String.trim key)
      | _ -> None)

let trim_slash url =
  let length = String.length url in
  if length > 0 && url.[length - 1] = '/' then
    String.sub url 0 (length - 1)
  else url

let chat_completions ~base_url ~api_key ~model ~messages =
  let body =
    obj
      [ ("model", s model);
        ("messages", Json.Array messages);
        ("temperature", Json.Number "0.2");
        ("max_tokens", Json.Number "8192");
        ("stream", Json.Bool false) ]
    |> Json.to_string
  in
  let url = trim_slash base_url ^ "/chat/completions" in
  (* key goes in a 0600 curl config, never argv *)
  let config_path =
    Filename.temp_file "cxu-assistant" ".curlrc"
  in
  let cleanup () = try Sys.remove config_path with _ -> () in
  let result =
    try
      let channel = open_out_bin config_path in
      (try Unix.chmod config_path 0o600 with _ -> ());
      output_string channel "silent\nshow-error\nmax-time = 90\n";
      output_string channel
        "header = \"Content-Type: application/json\"\n";
      (match api_key with
       | Some key ->
           output_string channel
             (Printf.sprintf "header = \"Authorization: Bearer %s\"\n"
                key)
       | None -> ());
      close_out channel;
      Web_panel.run_in ~cwd:(Sys.getcwd ()) ~timeout:100.
        ~stdin_data:body
        [ "curl"; "-K"; config_path; "--data-binary"; "@-"; url ]
    with error ->
      cleanup ();
      raise error
  in
  cleanup ();
  match Json.parse result.Web_panel.stdout with
  | Ok json -> (
      match Json.find "choices" json with
      | Some (Json.Array (choice :: _)) -> (
          let message =
            Option.value (Json.find "message" choice)
              ~default:(obj [])
          in
          match str_field "content" message with
          | Some text when String.trim text <> "" -> Ok text
          | _ -> (
              match str_field "reasoning_content" message with
              | Some text when String.trim text <> "" -> Ok text
              | _ ->
                  Error
                    "Setting assistant upstream returned empty \
                     reply"))
      | _ ->
          let detail =
            match Json.find "error" json with
            | Some error ->
                str_field_default "message"
                  (Json.to_string error) error
            | None -> result.Web_panel.stderr
          in
          Error ("Setting assistant upstream failed: " ^ detail))
  | Error _ ->
      Error
        ("Setting assistant upstream failed: "
        ^ (if result.Web_panel.stderr <> "" then
             result.Web_panel.stderr
           else result.Web_panel.stdout))

let parse_assistant_reply text =
  let candidates =
    let first = String.index_opt text '{' in
    let last =
      let rec find index =
        if index < 0 then None
        else if text.[index] = '}' then Some index
        else find (index - 1)
      in
      find (String.length text - 1)
    in
    match (first, last) with
    | Some first, Some last when last > first ->
        [ text; String.sub text first (last - first + 1) ]
    | _ -> [ text ]
  in
  let rec try_parse = function
    | [] -> (text, [])
    | candidate :: rest -> (
        match Json.parse candidate with
        | Ok (Json.Object _ as json) ->
            let reply = str_field_default "reply" "" json in
            let actions =
              match Json.find "actions" json with
              | Some (Json.Array items) ->
                  List.filter
                    (fun item -> str_field "action" item <> None)
                    items
              | _ -> []
            in
            if reply <> "" || actions <> [] then (reply, actions)
            else try_parse rest
        | _ -> try_parse rest)
  in
  try_parse candidates

(* Text of the current turn: a turn's assistant output can
   span several assistant messages (steps), and the last
   one may carry no text part, so aggregate every assistant
   message after the last user message. *)
let turn_text messages =
  let indexed =
    List.mapi (fun index message -> (index, message)) messages
  in
  let last_user_index =
    List.fold_left
      (fun acc (index, message) ->
        if str_field "type" message = Some "user" then index
        else acc)
      (-1) indexed
  in
  indexed
  |> List.filter (fun (index, message) ->
         index > last_user_index
         && str_field "type" message = Some "assistant")
  |> List.concat_map (fun (_, message) ->
         match Json.find "content" message with
         | Some (Json.Array contents) ->
             List.filter_map
               (fun content ->
                 if str_field "type" content = Some "text" then
                   str_field "text" content
                 else None)
               contents
         | _ -> [])
  |> String.concat "\n"

let session_last_text dispatch thread_id =
  match fetch_messages dispatch thread_id with
  | Error _ -> ("unknown", "")
  | Ok messages ->
      let assistants =
        List.filter
          (fun message ->
            str_field "type" message = Some "assistant")
          messages
      in
      (match List.rev assistants with
       | [] -> ("running", "")
       | last :: _ ->
           let completed =
             match Json.find "time" last with
             | Some time -> Json.find "completed" time <> None
             | None -> Json.find "finish" last <> None
           in
           ((if completed then "completed" else "running"),
            turn_text messages))

let wait_thread dispatch thread_id timeout_sec =
  let deadline =
    Unix.gettimeofday () +. float_of_int timeout_sec
  in
  let rec loop () =
    let status, text = session_last_text dispatch thread_id in
    if status = "completed" then (true, text)
    else if Unix.gettimeofday () > deadline then (false, text)
    else begin
      Thread.delay 1.;
      loop ()
    end
  in
  loop ()

(* One dispatch, either an ococ session (mini/opencode
   family) or a real external CLI process
   (codex/claude/agy/... via Web_panel.dispatch_external,
   cxu-relay launcher when relay is on). [wait] blocks up
   to the timeout for race/split; create returns at once
   and the result lands in inbox+board either way. *)
type dispatched = {
  thread_id : string;
  dispatch_id : string;
  wait : int -> bool * string;
}

let dispatch_thread dispatch ~kind action =
  let backend =
    str_field_default "cliBackend" "mini" action
  in
  let prompt = str_field_default "prompt" "" action in
  if String.trim prompt = "" then Error "prompt is required"
  else if Web_panel.is_external_cli backend then
    match
      Web_panel.dispatch_external ~backend
        ~model:(str_field "model" action)
        ~cwd:(str_field "cwd" action) ~prompt ~kind ()
    with
    | Error message -> Error message
    | Ok (thread_id, dispatch_id) ->
        Ok
          { thread_id; dispatch_id;
            wait =
              (fun timeout ->
                Web_panel.wait_external thread_id timeout) }
  else if not (List.mem backend assistant_backends) then
    Error
      (Printf.sprintf
         "unknown CLI backend %s; use mini/opencode or an \
          installed external CLI (codex/claude/agy/...)"
         backend)
  else
      let cwd = str_field "cwd" action in
      let body =
        obj
          ((match cwd with
            | Some dir when dir <> "" && dir.[0] = '/' ->
                [ ("location", obj [ ("directory", s dir) ]) ]
            | _ -> [])
          @ opt_field "model" (resolve_model dispatch action))
      in
      match
        call dispatch ~method_:"POST" ~path:"/api/session" ~body ()
      with
      | Error message -> Error message
      | Ok session -> (
          let thread_id = str_field_default "id" "" session in
          let dispatch_id =
            Web_panel.begin_dispatch ~thread_id:(Some thread_id)
              ~cli_backend:backend
              ~model:(str_field "model" action) ~kind
          in
          match
            call dispatch ~method_:"POST"
              ~path:("/api/session/" ^ thread_id ^ "/prompt")
              ~body:
                (obj
                   [ ("text", s prompt);
                     ("delivery", s "steer") ])
              ()
          with
          | Error message ->
              Web_panel.finish_dispatch ~id:dispatch_id
                ~status:"failed" ~body:message;
              Error message
          | Ok _ ->
              ignore
                (Thread.create
                   (fun () ->
                     let done_, text =
                       wait_thread dispatch thread_id 1800
                     in
                     let status =
                       if done_ then "completed" else "failed"
                     in
                     Web_panel.finish_dispatch ~id:dispatch_id
                       ~status
                       ~body:
                         (Printf.sprintf "thread=%s %s" thread_id
                            (Web_panel.truncate_text 4000 text));
                     ignore
                       (Web_panel.append_board
                          ~thread_id:(Some thread_id)
                          ~author_backend:backend
                          ~kind:
                            (if done_ then "result" else "error")
                          ~title:
                            (Printf.sprintf "%s dispatch %s %s"
                               backend dispatch_id status)
                          ~body:
                            (Web_panel.truncate_text 4000 text)))
                   ());
              Ok
                { thread_id; dispatch_id;
                  wait =
                    (fun timeout ->
                      wait_thread dispatch thread_id timeout) })

(* Status of any dispatched thread: external CLI runs
   live in the Web_panel registry, ococ sessions in the
   store. *)
let thread_status dispatch thread_id =
  match Web_panel.external_status thread_id with
  | Some (status, text) -> (status, text)
  | None -> session_last_text dispatch thread_id

(* Follow-up prompt to a dispatched thread. External:
   a fresh headless run on the same thread id/backend/
   model/cwd (no CLI session resume -- the previous
   output is not replayed; explicit in the result).
   ococ: steer prompt as before. *)
let send_to_thread dispatch ~thread_id ~prompt =
  match Web_panel.external_run_info thread_id with
  | Some (backend, model, cwd, _status, _output) -> (
      match
        Web_panel.dispatch_external ~thread_id ~backend ~model
          ~cwd:(Some cwd) ~prompt ~kind:"send" ()
      with
      | Error message -> Error message
      | Ok (thread_id, dispatch_id) ->
          Ok
            { thread_id; dispatch_id;
              wait =
                (fun timeout ->
                  Web_panel.wait_external thread_id timeout) })
  | None -> (
      match
        call dispatch ~method_:"POST"
          ~path:("/api/session/" ^ thread_id ^ "/prompt")
          ~body:
            (obj
               [ ("text", s prompt); ("delivery", s "steer") ])
          ()
      with
      | Error message -> Error message
      | Ok _ ->
          Ok
            { thread_id; dispatch_id = "";
              wait =
                (fun timeout ->
                  wait_thread dispatch thread_id timeout) })

let memory_path () =
  Filename.concat (Web_backend.config_dir ()) "global-memory.md"

(* --- Command Center watches + schedules (cxu-web section 3,
   user 2027-01-01: schedule_task / cancel_schedule /
   chain_threads / open_preview / cancel_watch for real).

   Original contract (cxu apps/server/src/settingAssistant.ts
   + commandWatch.ts + taskScheduler.ts):
   - watch_thread: in-memory nudge watch, interval 30..3600
     (default 300), maxChecks 1..200 (default 20); running =
     silent progress, idle = nudge to continue, two stalls
     after a nudge = stop and report stalled.
   - cancel_watch {threadId}: stops every watch mode on the
     thread; detail "watch cancelled for <id>" /
     "no active watch for <id>" (both status ok).
   - chain_threads {fromThreadId,toThreadId,promptTemplate?}:
     one-shot receipt watch (15s poll, 240 checks); when the
     source finishes a new turn, its last output is delivered
     to the target with {output} substituted (default
     template), a failed source is never chained. Detail
     "<watchId> chain <from> -> <to>".
   - schedule_task {name,prompt,everySec|cron|atMs|at,
     threadId?,route?}: persistent timed task (survives
     restart), everySec >= 60, at most 20 tasks; detail
     "scheduleTask=<id> nextRunAt=<ISO>". Fired turns run in
     a fresh isolated thread; results land in run history
     and a receipt. everySeconds/delaySeconds/maxRuns/
     timeoutMs (control-plane spellings) are accepted too.
   - cancel_schedule {taskId|id}: deletes the task; detail
     "schedule cancelled: <id>" / "schedule not found: <id>".
   - open_preview {path}: .md/.markdown/.pdf only, pushes
     thread/settingAssistant/openPreview {path} to live web
     clients; detail is the path. With no live client the
     preview cannot open, so that is an explicit error
     instead of the original's silent fire-and-forget.
   Receipts (watch progress/nudge/stall, chain delivery,
   schedule completion) go out as
   thread/settingAssistant/receipt {threadId,kind,detail}
   plus a board entry, the original's two surfaces.
   Deviations, explicit: cron is server-local time only (a
   non-local timezone field is an error, no tz database in
   the plugin); a route naming an external CLI backend is
   rejected at create time (no execution path in the web
   surface, same rule as create_thread); an incomplete
   route is an error instead of a silent fallback. *)

let float_field name json =
  match Json.find name json with
  | Some value -> Json.as_float value
  | None -> None

let replace_all text needle replacement =
  let ln = String.length needle in
  if ln = 0 then text
  else begin
    let buffer = Buffer.create (String.length text) in
    let rec go index =
      if index + ln <= String.length text
         && String.sub text index ln = needle then begin
        Buffer.add_string buffer replacement;
        go (index + ln)
      end
      else if index < String.length text then begin
        Buffer.add_char buffer text.[index];
        go (index + 1)
      end
    in
    go 0;
    Buffer.contents buffer
  end

let excerpt_of text limit =
  if String.length text > limit then String.sub text 0 limit
  else text

let receipt ~thread_id ~kind ~detail =
  ignore
    (broadcast_notification "thread/settingAssistant/receipt"
       (obj
          [ ("threadId", s thread_id); ("kind", s kind);
            ("detail", s detail) ]));
  ignore
    (Web_panel.append_board ~thread_id:(Some thread_id)
       ~author_backend:"setting-assistant" ~kind
       ~title:("receipt: " ^ kind) ~body:detail)

(* Thread status for watches: running / last assistant turn
   id / last output excerpt / failed terminal state. A user
   message with no assistant reply yet counts as running. *)
let thread_status_detail dispatch thread_id =
  match fetch_messages dispatch thread_id with
  | Error message -> Error message
  | Ok messages ->
      let assistants =
        List.filter
          (fun message ->
            str_field "type" message = Some "assistant")
          messages
      in
      let last_user_index =
        List.fold_left
          (fun acc (index, message) ->
            if str_field "type" message = Some "user" then index
            else acc)
          (-1)
          (List.mapi (fun index message -> (index, message)) messages)
      in
      let last_assistant_index =
        List.fold_left
          (fun acc (index, message) ->
            if str_field "type" message = Some "assistant" then
              index
            else acc)
          (-1)
          (List.mapi (fun index message -> (index, message)) messages)
      in
      (match List.rev assistants with
       | [] ->
           Ok
             ( last_user_index >= 0,
               None,
               "",
               false )
       | last :: _ ->
           let completed =
             match Json.find "time" last with
             | Some time -> Json.find "completed" time <> None
             | None -> Json.find "finish" last <> None
           in
           let failed =
             (match Json.find "error" last with
              | Some Json.Null | None -> false
              | Some _ -> true)
             ||
             match str_field "finish" last with
             | Some ("error" | "failed" | "interrupted"
                    | "cancelled" | "canceled") ->
                 true
             | _ -> false
           in
           let text = turn_text messages in
           Ok
             ( (not completed) || last_user_index > last_assistant_index,
               str_field "id" last,
               excerpt_of text 1500,
               failed ))

let send_prompt dispatch thread_id prompt =
  call dispatch ~method_:"POST"
    ~path:("/api/session/" ^ thread_id ^ "/prompt")
    ~body:
      (obj [ ("text", s prompt); ("delivery", s "steer") ])
    ()

(* --- watch registry (nudge + receipt, one per mode) --- *)

type watch = {
  watch_id : string;
  thread_id : string;
  mode : [ `Nudge | `Receipt ];
  interval_sec : int;
  prompt : string;
  max_checks : int;
  mutable checks : int;
  mutable cancelled : bool;
  mutable last_nudged_turn : string option;
  mutable nudged : bool;
  mutable stall_count : int;
  mutable seen_running : bool;
  mutable baseline : string option option;
  chain_target : string option;
  chain_template : string option;
}

let watches : (string, watch) Hashtbl.t = Hashtbl.create 8
let watches_mutex = Mutex.create ()
let watch_counter = ref 0

let watch_key thread_id mode =
  thread_id
  ^ "\000"
  ^ (match mode with `Nudge -> "nudge" | `Receipt -> "receipt")

let default_nudge_prompt =
  "继续完成未完成的任务：你刚才停在了当前进度，请接着上一步继续执行，不要重复已完成的部分；如果全部任务已经完成，请明确回复完成并做简短总结。"

let watch_stop watch =
  Mutex.lock watches_mutex;
  watch.cancelled <- true;
  let key = watch_key watch.thread_id watch.mode in
  (match Hashtbl.find_opt watches key with
   | Some current when current == watch ->
       Hashtbl.remove watches key
   | _ -> ());
  Mutex.unlock watches_mutex

let watch_tick dispatch watch =
  watch.checks <- watch.checks + 1;
  match thread_status_detail dispatch watch.thread_id with
  | Error message ->
      (* transient read errors must not kill the watch on
         the first miss; three in a row reports and stops
         (original readErrorCount rule, folded into
         stall_count which is unused on this path) *)
      watch.stall_count <- watch.stall_count + 1;
      if watch.stall_count >= 3 then begin
        receipt ~thread_id:watch.thread_id ~kind:"error"
          ~detail:
            (Printf.sprintf
               "巡检读取状态失败（连续 %d 次）：%s"
               watch.stall_count message);
        watch_stop watch
      end
  | Ok (running, last_turn, excerpt, failed) -> (
      if watch.cancelled then ()
      else
        match watch.mode with
        | `Receipt ->
            if watch.checks >= watch.max_checks then begin
              receipt ~thread_id:watch.thread_id ~kind:"stopped"
                ~detail:
                  (Printf.sprintf
                     "回执巡检达到上限 %d 次仍未完成，自动停止。最后输出：%s"
                     watch.max_checks excerpt);
              watch_stop watch
            end
            else if running then watch.seen_running <- true
            else if watch.baseline = None then ()
            else begin
              let baseline =
                Option.value watch.baseline ~default:None
              in
              let new_turn =
                match last_turn with
                | Some id -> Some id <> baseline
                | None -> false
              in
              let completed =
                (watch.seen_running
                 && (new_turn || last_turn = baseline))
                || (new_turn && String.trim excerpt <> "")
              in
              if completed then begin
                if failed then
                  receipt ~thread_id:watch.thread_id
                    ~kind:"error"
                    ~detail:
                      (Printf.sprintf
                         "对话失败（巡检回执）。最后输出：%s"
                         excerpt)
                else begin
                  receipt ~thread_id:watch.thread_id
                    ~kind:"completed"
                    ~detail:
                      (Printf.sprintf
                         "对话已完成（巡检回执）。最后输出：%s"
                         excerpt);
                  match watch.chain_target with
                  | None -> ()
                  | Some target ->
                      let template =
                        match watch.chain_template with
                        | Some template
                          when String.trim template <> "" ->
                            template
                        | _ ->
                            "上游任务已完成，其最后输出如下，请基于此继续你的任务：\n{output}"
                      in
                      let prompt =
                        excerpt_of
                          (replace_all template "{output}"
                             excerpt)
                          4000
                      in
                      (match send_prompt dispatch target prompt with
                       | Ok _ ->
                           receipt ~thread_id:target
                             ~kind:"chained"
                             ~detail:
                               (Printf.sprintf
                                  "已将对话 %s 的输出串联投递至本对话。来源输出：%s"
                                  watch.thread_id excerpt)
                       | Error message ->
                           receipt ~thread_id:target
                             ~kind:"error"
                             ~detail:
                               ("串联投递失败：" ^ message))
                end;
                watch_stop watch
              end
            end
        | `Nudge ->
            if running then begin
              watch.stall_count <- 0;
              watch.nudged <- false;
              if watch.checks = 1 || watch.checks mod 5 = 0
              then
                receipt ~thread_id:watch.thread_id
                  ~kind:"running"
                  ~detail:
                    (Printf.sprintf
                       "巡检第 %d 次：仍在运行。%s" watch.checks
                       excerpt)
            end
            else if watch.nudged
                    && last_turn = watch.last_nudged_turn
            then begin
              watch.stall_count <- watch.stall_count + 1;
              if watch.stall_count >= 2 then begin
                receipt ~thread_id:watch.thread_id
                  ~kind:"stalled"
                  ~detail:
                    (Printf.sprintf
                       "巡检第 %d 次：已催促仍无新回合，判定停滞并停止巡检。最后输出：%s"
                       watch.checks excerpt);
                watch_stop watch
              end
            end
            else begin
              match
                send_prompt dispatch watch.thread_id watch.prompt
              with
              | Error message ->
                  receipt ~thread_id:watch.thread_id
                    ~kind:"error"
                    ~detail:("巡检催促发送失败：" ^ message);
                  watch_stop watch
              | Ok _ ->
                  watch.last_nudged_turn <- last_turn;
                  watch.nudged <- true;
                  watch.stall_count <- 0;
                  receipt ~thread_id:watch.thread_id
                    ~kind:"nudged"
                    ~detail:
                      (Printf.sprintf
                         "巡检第 %d 次：检测到已停，已发送催促继续执行。停点输出：%s"
                         watch.checks excerpt)
            end;
            if (not watch.cancelled)
               && watch.checks >= watch.max_checks
            then begin
              receipt ~thread_id:watch.thread_id ~kind:"stopped"
                ~detail:
                  (Printf.sprintf
                     "巡检达到上限 %d 次，自动停止。"
                     watch.max_checks);
              watch_stop watch
            end)

let watch_register dispatch watch =
  Mutex.lock watches_mutex;
  let key = watch_key watch.thread_id watch.mode in
  (match Hashtbl.find_opt watches key with
   | Some existing -> existing.cancelled <- true
   | None -> ());
  Hashtbl.replace watches key watch;
  Mutex.unlock watches_mutex;
  if watch.mode = `Receipt then
    ignore
      (Thread.create
         (fun () ->
           watch.baseline <-
             Some
               (match thread_status_detail dispatch watch.thread_id with
                | Ok (_, last_turn, _, _) -> last_turn
                | Error _ -> None))
         ());
  ignore
    (Thread.create
       (fun () ->
         while not watch.cancelled do
           let deadline =
             now_s () +. float_of_int watch.interval_sec
           in
           while (not watch.cancelled) && now_s () < deadline do
             Thread.delay 0.25
           done;
           if not watch.cancelled then
             try watch_tick dispatch watch with _ -> ()
         done)
       ());
  watch

let watch_mint_id () =
  Mutex.lock watches_mutex;
  incr watch_counter;
  let id = Printf.sprintf "watch-%d" !watch_counter in
  Mutex.unlock watches_mutex;
  id

let start_nudge_watch dispatch ~thread_id ~interval_sec ~prompt
    ~max_checks =
  let interval_sec =
    Option.value interval_sec ~default:300 |> max 30 |> min 3600
  in
  let max_checks =
    Option.value max_checks ~default:20 |> max 1 |> min 200
  in
  let prompt =
    match prompt with
    | Some prompt when String.trim prompt <> "" ->
        excerpt_of (String.trim prompt) 2000
    | _ -> default_nudge_prompt
  in
  watch_register dispatch
    { watch_id = watch_mint_id ();
      thread_id;
      mode = `Nudge;
      interval_sec;
      prompt;
      max_checks;
      checks = 0;
      cancelled = false;
      last_nudged_turn = None;
      nudged = false;
      stall_count = 0;
      seen_running = false;
      baseline = None;
      chain_target = None;
      chain_template = None }

let start_chain_watch dispatch ~from_thread_id ~to_thread_id
    ~prompt_template ~interval_sec =
  let interval_sec =
    Option.value interval_sec ~default:15 |> max 10 |> min 3600
  in
  watch_register dispatch
    { watch_id = watch_mint_id ();
      thread_id = from_thread_id;
      mode = `Receipt;
      interval_sec;
      prompt = default_nudge_prompt;
      max_checks = 240;
      checks = 0;
      cancelled = false;
      last_nudged_turn = None;
      nudged = false;
      stall_count = 0;
      seen_running = false;
      baseline = None;
      chain_target = Some to_thread_id;
      chain_template = prompt_template }

let cancel_watches thread_id =
  Mutex.lock watches_mutex;
  let found =
    List.filter_map
      (fun mode ->
        Hashtbl.find_opt watches (watch_key thread_id mode))
      [ `Nudge; `Receipt ]
  in
  List.iter
    (fun watch ->
      watch.cancelled <- true;
      Hashtbl.remove watches
        (watch_key watch.thread_id watch.mode))
    found;
  Mutex.unlock watches_mutex;
  List.iter
    (fun watch ->
      receipt ~thread_id ~kind:"stopped"
        ~detail:
          (Printf.sprintf "巡检 %s 已取消（共检查 %d 次）"
             watch.watch_id watch.checks))
    found;
  found <> []

let watches_summary () =
  Mutex.lock watches_mutex;
  let lines =
    Hashtbl.fold
      (fun _ watch acc ->
        Printf.sprintf "%s thread=%s mode=%s every=%ds checks=%d/%d"
          watch.watch_id watch.thread_id
          (match watch.mode with
           | `Nudge -> "nudge"
           | `Receipt -> "receipt")
          watch.interval_sec watch.checks watch.max_checks
        :: acc)
      watches []
  in
  Mutex.unlock watches_mutex;
  lines

(* --- cron (5-field, server-local, original semantics) --- *)

let cron_month_names =
  [ "JAN"; "FEB"; "MAR"; "APR"; "MAY"; "JUN"; "JUL"; "AUG";
    "SEP"; "OCT"; "NOV"; "DEC" ]

let cron_weekday_names =
  [ "SUN"; "MON"; "TUE"; "WED"; "THU"; "FRI"; "SAT" ]

let cron_normalize_field index field =
  let upper = String.uppercase_ascii field in
  let names =
    if index = 3 then
      List.mapi
        (fun i name -> (name, string_of_int (i + 1)))
        cron_month_names
    else if index = 4 then
      List.mapi
        (fun i name -> (name, string_of_int i))
        cron_weekday_names
    else []
  in
  List.fold_left
    (fun acc (name, value) -> replace_all acc name value)
    upper names

let cron_field_values ~index ~min_v ~max_v field =
  let field = cron_normalize_field index field in
  if field = "?" && (index = 2 || index = 4) then
    Ok (List.init (max_v - min_v + 1) (fun i -> min_v + i))
  else
    let segments = String.split_on_char ',' field in
    let values = ref [] in
    let error = ref None in
    List.iter
      (fun segment ->
        if !error = None then
          if segment = "" then
            error :=
              Some
                (Printf.sprintf "Invalid cron field %d: %s"
                   (index + 1) field)
          else
            let base, step =
              match String.split_on_char '/' segment with
              | [ base ] -> (base, 1)
              | [ base; step_text ] -> (
                  match int_of_string_opt step_text with
                  | Some step when step >= 1 -> (base, step)
                  | _ ->
                      error :=
                        Some
                          (Printf.sprintf
                             "Invalid cron step in field %d: %s"
                             (index + 1) field);
                      (base, 1))
              | _ ->
                  error :=
                    Some
                      (Printf.sprintf "Invalid cron field %d: %s"
                         (index + 1) field);
                  (segment, 1)
            in
            if !error = None then begin
              let range =
                if base = "*" || base = "?" then
                  Some (min_v, max_v)
                else if String.contains base '-' then
                  match String.split_on_char '-' base with
                  | [ lo; hi ] -> (
                      match
                        (int_of_string_opt lo, int_of_string_opt hi)
                      with
                      | Some lo, Some hi
                        when lo >= min_v && hi <= max_v
                             && lo <= hi ->
                          Some (lo, hi)
                      | _ ->
                          error :=
                            Some
                              (Printf.sprintf
                                 "Cron field %d out of range: %s"
                                 (index + 1) base);
                          None)
                  | _ ->
                      error :=
                        Some
                          (Printf.sprintf
                             "Invalid cron range in field %d: %s"
                             (index + 1) field);
                      None
                else
                  match int_of_string_opt base with
                  | Some value when value >= min_v && value <= max_v ->
                      Some
                        ( value,
                          if String.contains segment '/' then
                            max_v
                          else value )
                  | _ ->
                      error :=
                        Some
                          (Printf.sprintf
                             "Cron field %d out of range: %s"
                             (index + 1) base);
                      None
              in
              match range with
              | Some (lo, hi) ->
                  let value = ref lo in
                  while !value <= hi do
                    if not (List.mem !value !values) then
                      values := !value :: !values;
                    value := !value + step
                  done
              | None -> ()
            end)
      segments;
    match !error with
    | Some message -> Error message
    | None -> Ok (List.sort compare !values)

let cron_unrestricted field =
  let field = String.trim field in
  field = "*" || field = "?" || field = "*/1"

(* Next fire epoch seconds strictly after [from_s]. *)
let cron_next expression from_s =
  let fields =
    String.split_on_char ' ' (String.trim expression)
    |> List.filter (fun field -> field <> "")
  in
  match fields with
  | [ minute_f; hour_f; dom_f; month_f; dow_f ] -> (
      let ranges =
        [ (0, minute_f, 0, 59); (1, hour_f, 0, 23);
          (2, dom_f, 1, 31); (3, month_f, 1, 12);
          (4, dow_f, 0, 7) ]
      in
      let parsed =
        List.map
          (fun (index, field, min_v, max_v) ->
            cron_field_values ~index ~min_v ~max_v field)
          ranges
      in
      match parsed with
      | [ Ok minutes; Ok hours; Ok doms; Ok months; Ok dows ] ->
          let dows =
            List.map (fun day -> if day = 7 then 0 else day) dows
          in
          let dom_restricted = not (cron_unrestricted dom_f) in
          let dow_restricted = not (cron_unrestricted dow_f) in
          let start = Unix.localtime (from_s +. 60.) in
          let rec search day_offset =
            if day_offset > 366 * 5 + 2 then
              Error "No matching cron time found in 5 years"
            else begin
              (* noon anchor: DST-safe day stepping *)
              let anchor =
                Unix.mktime
                  { start with
                    Unix.tm_hour = 12;
                    tm_min = 0;
                    tm_sec = 0;
                    tm_mday = start.Unix.tm_mday + day_offset }
                |> fst
              in
              let day = Unix.localtime anchor in
              let month = day.Unix.tm_mon + 1 in
              let day_match =
                if not (List.mem month months) then false
                else
                  let dom_match =
                    List.mem day.Unix.tm_mday doms
                  in
                  let dow_match = List.mem day.Unix.tm_wday dows in
                  if dom_restricted && dow_restricted then
                    dom_match || dow_match
                  else dom_match && dow_match
              in
              if not day_match then search (day_offset + 1)
              else
                let candidate =
                  List.fold_left
                    (fun found hour ->
                      match found with
                      | Some _ -> found
                      | None ->
                          List.fold_left
                            (fun found minute ->
                              match found with
                              | Some _ -> found
                              | None ->
                                  let epoch =
                                    Unix.mktime
                                      { day with
                                        Unix.tm_hour = hour;
                                        tm_min = minute;
                                        tm_sec = 0 }
                                    |> fst
                                  in
                                  if epoch > from_s then
                                    Some epoch
                                  else None)
                            None minutes)
                    None hours
                in
                match candidate with
                | Some epoch -> Ok epoch
                | None -> search (day_offset + 1)
            end
          in
          search 0
      | _ ->
          let message =
            List.fold_left
              (fun acc result ->
                match (acc, result) with
                | Some _, _ -> acc
                | None, Error message -> Some message
                | None, Ok _ -> None)
              None parsed
          in
          Error (Option.value message ~default:"invalid cron"))
  | _ ->
      Error
        "cron must be a 5-field expression: minute hour day \
         month weekday"

(* ISO-8601 subset for schedule at: YYYY-MM-DD[T ]HH:MM[:SS]
   with optional fractional seconds and Z / +-HH:MM offset;
   no offset means server-local (Date.parse parity for the
   forms the model emits). *)
let parse_iso_ms text =
  let text = String.trim text in
  let digits start length =
    if start + length <= String.length text then
      int_of_string_opt (String.sub text start length)
    else None
  in
  try
    if String.length text < 16 then None
    else
      match
        ( digits 0 4,
          digits 5 2,
          digits 8 2,
          digits 11 2,
          digits 14 2 )
      with
      | Some year, Some month, Some day, Some hour, Some minute
        when text.[4] = '-' && text.[7] = '-'
             && (text.[10] = 'T' || text.[10] = ' ') ->
          let second, rest =
            if String.length text > 18 && text.[16] = ':' then
              ( Option.value (digits 17 2) ~default:0,
                String.sub text 19 (String.length text - 19) )
            else
              ( 0,
                String.sub text 16 (String.length text - 16) )
          in
          let rest =
            if String.length rest > 0 && rest.[0] = '.' then
              let rec skip index =
                if index < String.length rest
                   && rest.[index] >= '0' && rest.[index] <= '9'
                then skip (index + 1)
                else index
              in
              let index = skip 1 in
              String.sub rest index (String.length rest - index)
            else rest
          in
          let base_tm =
            { Unix.tm_sec = second;
              tm_min = minute;
              tm_hour = hour;
              tm_mday = day;
              tm_mon = month - 1;
              tm_year = year - 1900;
              tm_wday = 0;
              tm_yday = 0;
              tm_isdst = false }
          in
          (* days-from-civil (Hinnant): exact UTC epoch
             without mktime offset guessing *)
          let utc_epoch_s =
            let y = if month <= 2 then year - 1 else year in
            let era = (if y >= 0 then y else y - 399) / 400 in
            let yoe = y - (era * 400) in
            let mp = (month + 9) mod 12 in
            let doy = ((153 * mp) + 2) / 5 + day - 1 in
            let doe =
              (yoe * 365) + (yoe / 4) - (yoe / 100) + doy
            in
            let days = (era * 146097) + doe - 719468 in
            float_of_int
              ((days * 86400) + (hour * 3600) + (minute * 60)
             + second)
          in
          if rest = "" then
            Some (fst (Unix.mktime base_tm) *. 1000.)
          else if rest = "Z" || rest = "z" then
            Some (utc_epoch_s *. 1000.)
          else if
            String.length rest >= 3
            && (rest.[0] = '+' || rest.[0] = '-')
          then
            let sign = if rest.[0] = '-' then -1. else 1. in
            let body =
              replace_all
                (String.sub rest 1 (String.length rest - 1))
                ":" ""
            in
            match int_of_string_opt body with
            | Some value ->
                let offset_s =
                  sign
                  *. float_of_int
                       ((value / 100 * 3600) + (value mod 100 * 60))
                in
                Some ((utc_epoch_s -. offset_s) *. 1000.)
            | None -> None
          else None
      | _ -> None
  with _ -> None

let iso_of_ms ms =
  let tm = Unix.gmtime (ms /. 1000.) in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02d.000Z"
    (tm.Unix.tm_year + 1900) (tm.Unix.tm_mon + 1) tm.Unix.tm_mday
    tm.Unix.tm_hour tm.Unix.tm_min tm.Unix.tm_sec

(* --- persistent schedule store + engine --- *)

let schedule_store_name = "command-schedules.json"
let schedule_mutex = Mutex.create ()
let schedule_generations : (string, int) Hashtbl.t =
  Hashtbl.create 8

let schedule_store_path () =
  Filename.concat (Web_backend.config_dir ()) schedule_store_name

let schedule_load () =
  let path = schedule_store_path () in
  if Sys.file_exists path then
    match Json.parse (Web_panel.read_file_bytes path) with
    | Ok (Json.Object _ as json) -> json
    | _ -> obj []
  else obj []

let schedule_save store =
  let path = schedule_store_path () in
  let tmp = path ^ ".tmp" in
  Web_panel.write_file_bytes tmp (Json.to_string store);
  Sys.rename tmp path

let schedule_tasks store =
  match Json.find "tasks" store with
  | Some (Json.Array tasks) -> tasks
  | _ -> []

let schedule_set_tasks store tasks =
  match store with
  | Json.Object fields ->
      obj
        (("tasks", Json.Array tasks)
        :: List.filter (fun (key, _) -> key <> "tasks") fields)
  | _ -> obj [ ("tasks", Json.Array tasks) ]

let schedule_set_field name value task =
  match task with
  | Json.Object fields ->
      obj
        ((name, value)
        :: List.filter (fun (key, _) -> key <> name) fields)
  | _ -> obj [ (name, value) ]

let schedule_next_ms schedule from_ms =
  match str_field "kind" schedule with
  | Some "every" ->
      let seconds =
        Option.value (float_field "seconds" schedule) ~default:3600.
      in
      Ok (from_ms +. (seconds *. 1000.))
  | Some "at" ->
      Ok (Option.value (float_field "atMs" schedule) ~default:from_ms)
  | Some "cron" -> (
      match str_field "expression" schedule with
      | Some expression -> (
          match cron_next expression (from_ms /. 1000.) with
          | Ok epoch -> Ok (epoch *. 1000.)
          | Error message -> Error message)
      | None -> Error "cron expression is required")
  | _ -> Error "unknown schedule kind"

let schedule_fire dispatch task =
  let task_id = str_field_default "id" "" task in
  let name = str_field_default "name" "Scheduled task" task in
  let prompt = str_field_default "prompt" "" task in
  let route =
    Option.value (Json.find "route" task) ~default:(obj [])
  in
  let action =
    obj
      ([ ("prompt", s prompt);
         ( "cliBackend",
           s (str_field_default "cliBackend" "mini" route) ) ]
      @ opt_str "providerId" (str_field "providerId" route)
      @ opt_str "modelProvider" (str_field "providerId" route)
      @ opt_str "groupId" (str_field "groupId" route)
      @ opt_str "model" (str_field "model" route)
      @ opt_str "cwd" (str_field "cwd" route))
  in
  let timeout_sec =
    match float_field "timeoutMs" task with
    | Some ms -> int_of_float (ms /. 1000.) |> max 10 |> min 3600
    | None -> 1800
  in
  let finish status detail =
    Mutex.lock schedule_mutex;
    let store = schedule_load () in
    let tasks =
      List.map
        (fun entry ->
          if str_field "id" entry = Some task_id then
            entry
            |> schedule_set_field "lastStatus" (s status)
            |> schedule_set_field "lastError"
                 (if status = "failed" then s detail
                  else Json.Null)
          else entry)
        (schedule_tasks store)
    in
    let runs =
      match Json.find "runs" store with
      | Some (Json.Array runs) -> runs
      | _ -> []
    in
    let runs =
      List.map
        (fun run ->
          if str_field "taskId" run = Some task_id
             && str_field "status" run = Some "running"
          then
            run
            |> schedule_set_field "status" (s status)
            |> schedule_set_field "finishedAt"
                 (num (now_s () *. 1000.))
            |> schedule_set_field "result"
                 (s (excerpt_of detail 2000))
          else run)
        runs
    in
    let store = schedule_set_tasks store tasks in
    let store =
      match store with
      | Json.Object fields ->
          obj
            (("runs", Json.Array runs)
            :: List.filter (fun (key, _) -> key <> "runs") fields)
      | _ -> store
    in
    (try schedule_save store with _ -> ());
    Mutex.unlock schedule_mutex;
    receipt ~thread_id:task_id
      ~kind:
        (if status = "success" then "completed" else "error")
      ~detail:
        (Printf.sprintf "定时任务「%s」%s。%s" name
           (if status = "success" then "已执行" else "执行失败")
           (excerpt_of detail 1000))
  in
  match dispatch_thread dispatch ~kind:"schedule" action with
  | Error message -> finish "failed" message
  | Ok dispatched ->
      let thread_id = dispatched.thread_id in
      let done_, text = dispatched.wait timeout_sec in
      if done_ then
        finish "success"
          (Printf.sprintf "thread=%s %s" thread_id text)
      else
        finish "failed"
          (Printf.sprintf "thread=%s timeout after %ds %s"
             thread_id timeout_sec text)

(* Claim one due slot under the store mutex (advance
   nextRunAt / runCount / enabled first, original CAS
   semantics folded into the single owning process), then
   fire outside the lock. Returns the task to fire. *)
let schedule_claim task_id =
  Mutex.lock schedule_mutex;
  let store = schedule_load () in
  let now_ms = now_s () *. 1000. in
  let claimed = ref None in
  let tasks =
    List.map
      (fun task ->
        if str_field "id" task <> Some task_id then task
        else
          let enabled =
            match Json.find "enabled" task with
            | Some (Json.Bool value) -> value
            | _ -> true
          in
          let next_run =
            Option.value (float_field "nextRunAt" task)
              ~default:0.
          in
          if (not enabled) || next_run > now_ms then task
          else begin
            let schedule =
              Option.value (Json.find "schedule" task)
                ~default:(obj [])
            in
            let run_count =
              Option.value (int_field "runCount" task) ~default:0
            in
            let max_runs = int_field "maxRuns" task in
            let exhausted =
              str_field "kind" schedule = Some "at"
              || (match max_runs with
                  | Some limit -> run_count + 1 >= limit
                  | None -> false)
            in
            let next_ms =
              if exhausted then next_run
              else
                match str_field "kind" schedule with
                | Some "every" ->
                    let seconds =
                      Option.value
                        (float_field "seconds" schedule)
                        ~default:3600.
                    in
                    max next_run now_ms +. (seconds *. 1000.)
                | _ -> (
                    match schedule_next_ms schedule now_ms with
                    | Ok next -> next
                    | Error _ -> now_ms +. 3600_000.)
            in
            claimed := Some task;
            task
            |> schedule_set_field "lastRunAt" (num now_ms)
            |> schedule_set_field "runCount"
                 (num (float_of_int (run_count + 1)))
            |> schedule_set_field "nextRunAt" (num next_ms)
            |> schedule_set_field "enabled"
                 (Json.Bool (not exhausted))
          end)
      (schedule_tasks store)
  in
  (match !claimed with
   | Some task ->
       let runs =
         match Json.find "runs" store with
         | Some (Json.Array runs) -> runs
         | _ -> []
       in
       let run =
         obj
           [ ("id", s (Web_panel.mint_id "run"));
             ("taskId", s task_id);
             ("startedAt", num now_ms);
             ("finishedAt", Json.Null);
             ("status", s "running"); ("result", Json.Null) ]
       in
       let runs =
         run :: List.filteri (fun index _ -> index < 199) runs
       in
       let store = schedule_set_tasks store tasks in
       let store =
         match store with
         | Json.Object fields ->
             obj
               (("runs", Json.Array runs)
               :: List.filter (fun (key, _) -> key <> "runs")
                    fields)
         | _ -> store
       in
       ignore task;
       (try schedule_save store with _ -> ())
   | None -> ());
  Mutex.unlock schedule_mutex;
  !claimed

let schedule_arm dispatch task_id =
  Mutex.lock schedule_mutex;
  let generation =
    Option.value
      (Hashtbl.find_opt schedule_generations task_id)
      ~default:0
    + 1
  in
  Hashtbl.replace schedule_generations task_id generation;
  let store = schedule_load () in
  let task =
    List.find_opt
      (fun task -> str_field "id" task = Some task_id)
      (schedule_tasks store)
  in
  Mutex.unlock schedule_mutex;
  match task with
  | None -> ()
  | Some task ->
      let enabled =
        match Json.find "enabled" task with
        | Some (Json.Bool value) -> value
        | _ -> true
      in
      if enabled then
        ignore
          (Thread.create
             (fun () ->
               let rec loop () =
                 let current_generation =
                   Mutex.lock schedule_mutex;
                   let value =
                     Hashtbl.find_opt schedule_generations
                       task_id
                   in
                   Mutex.unlock schedule_mutex;
                   value
                 in
                 if current_generation <> Some generation then ()
                 else begin
                   Mutex.lock schedule_mutex;
                   let store = schedule_load () in
                   let task =
                     List.find_opt
                       (fun task ->
                         str_field "id" task = Some task_id)
                       (schedule_tasks store)
                   in
                   Mutex.unlock schedule_mutex;
                   match task with
                   | None -> ()
                   | Some task ->
                       let enabled =
                         match Json.find "enabled" task with
                         | Some (Json.Bool value) -> value
                         | _ -> true
                       in
                       let next_run =
                         Option.value
                           (float_field "nextRunAt" task)
                           ~default:0.
                       in
                       if not enabled then ()
                       else if next_run <= now_s () *. 1000. then
                         match schedule_claim task_id with
                         | Some claimed ->
                             (try
                                schedule_fire dispatch claimed
                              with _ -> ());
                             loop ()
                         | None ->
                             Thread.delay 1.;
                             loop ()
                       else begin
                         Thread.delay
                           (min 5.
                              (max 0.25
                                 ((next_run /. 1000.)
                                  -. now_s ())));
                         loop ()
                       end
                 end
               in
               loop ())
             ())

let schedule_started = ref false

(* Re-arm persisted tasks at boot: overdue by more than the
   original 60s grace reschedules interval/cron tasks from
   now instead of catch-up firing; an overdue one-shot
   still fires (original start() semantics). *)
let start_schedules dispatch =
  Mutex.lock schedule_mutex;
  let already = !schedule_started in
  schedule_started := true;
  Mutex.unlock schedule_mutex;
  if not already then begin
    Mutex.lock schedule_mutex;
    let store = schedule_load () in
    let now_ms = now_s () *. 1000. in
    let tasks =
      List.map
        (fun task ->
          let enabled =
            match Json.find "enabled" task with
            | Some (Json.Bool value) -> value
            | _ -> true
          in
          let next_run =
            Option.value (float_field "nextRunAt" task)
              ~default:0.
          in
          let schedule =
            Option.value (Json.find "schedule" task)
              ~default:(obj [])
          in
          if enabled && next_run < now_ms -. 60_000.
             && str_field "kind" schedule <> Some "at"
          then
            match schedule_next_ms schedule now_ms with
            | Ok next ->
                schedule_set_field "nextRunAt" (num next) task
            | Error _ -> task
          else task)
        (schedule_tasks store)
    in
    (try schedule_save (schedule_set_tasks store tasks)
     with _ -> ());
    let ids =
      List.filter_map (str_field "id") tasks
    in
    Mutex.unlock schedule_mutex;
    (* The web back-end can boot before the host serve
       accepts dispatch; an overdue one-shot armed into
       that window would fire, fail with no route, and be
       consumed. Wait for the host (bounded) before arming
       persisted tasks; tasks created through the assistant
       arm directly, the host is demonstrably up then. *)
    ignore
      (Thread.create
         (fun () ->
           let deadline = now_s () +. 120. in
           let rec wait_host () =
             match
               dispatch ~method_:"GET" ~path:"/api/info"
                 ~query:[] ~body:""
             with
             | Some (status, _) when status >= 200 && status < 300 ->
                 ()
             | _ ->
                 if now_s () < deadline then begin
                   Thread.delay 1.;
                   wait_host ()
                 end
           in
           wait_host ();
           List.iter (schedule_arm dispatch) ids)
         ())
  end

let schedule_create dispatch action =
  start_schedules dispatch;
  let name =
    let name = String.trim (str_field_default "name" "" action) in
    if name = "" then "Scheduled task" else name
  in
  let prompt = String.trim (str_field_default "prompt" "" action) in
  if prompt = "" then Error "prompt is required"
  else if String.length name > 200 then
    Error "name must be at most 200 characters"
  else if String.length prompt > 20_000 then
    Error "prompt must be at most 20000 characters"
  else
    let timezone = str_field "timezone" action in
    if
      match timezone with
      | Some zone ->
          String.trim zone <> ""
          && String.lowercase_ascii (String.trim zone) <> "local"
      | None -> false
    then
      Error
        (Printf.sprintf
           "timezone %s is not supported yet; cron runs in \
            server local time"
           (Option.value timezone ~default:""))
    else
      let schedule_result =
        match float_field "everySec" action with
        | Some seconds ->
            if seconds < 60. then
              Error "everySec must be at least 60"
            else if seconds > 2592000. then
              Error "everySec must be at most 2592000 (30 days)"
            else
              Ok
                (obj
                   [ ("kind", s "every");
                     ("seconds", num (float_of_int (int_of_float seconds))) ])
        | None -> (
            match str_field "cron" action with
            | Some expression when String.trim expression <> "" ->
                Ok
                  (obj
                     [ ("kind", s "cron");
                       ("expression", s (String.trim expression)) ])
            | _ -> (
                match float_field "atMs" action with
                | Some at_ms ->
                    Ok
                      (obj
                         [ ("kind", s "at"); ("atMs", num at_ms) ])
                | None -> (
                    match str_field "at" action with
                    | Some at -> (
                        match parse_iso_ms at with
                        | Some at_ms ->
                            Ok
                              (obj
                                 [ ("kind", s "at");
                                   ("atMs", num at_ms) ])
                        | None ->
                            Error
                              "at must be an epoch-ms number or \
                               ISO date string")
                    | None -> (
                        match float_field "everySeconds" action with
                        | Some seconds ->
                            if seconds < 30. || seconds > 2592000.
                            then
                              Error
                                "everySeconds must be between 30 \
                                 and 2592000 (30 days)"
                            else
                              Ok
                                (obj
                                   [ ("kind", s "every");
                                     ( "seconds",
                                       num
                                         (float_of_int
                                            (int_of_float seconds)) )
                                   ])
                        | None -> (
                            match
                              float_field "delaySeconds" action
                            with
                            | Some delay ->
                                if delay < 1. || delay > 2592000.
                                then
                                  Error
                                    "delaySeconds must be between \
                                     1 and 2592000 (30 days)"
                                else
                                  Ok
                                    (obj
                                       [ ("kind", s "at");
                                         ( "atMs",
                                           num
                                             ((now_s ()
                                               +. float_of_int
                                                    (int_of_float
                                                       delay))
                                              *. 1000.) ) ])
                            | None ->
                                Error
                                  "Provide either everySec, cron, \
                                   atMs/at, everySeconds, or \
                                   delaySeconds")))))
      in
      match schedule_result with
      | Error message -> Error message
      | Ok schedule -> (
          let now_ms = now_s () *. 1000. in
          match schedule_next_ms schedule now_ms with
          | Error message -> Error message
          | Ok next_ms -> (
              let thread_id = str_field "threadId" action in
              let thread_check =
                match thread_id with
                | Some id when id <> "" -> (
                    match
                      call dispatch ~method_:"GET"
                        ~path:("/api/session/" ^ id) ()
                    with
                    | Ok session -> Ok (Some session)
                    | Error _ ->
                        Error ("thread not found: " ^ id))
                | _ -> Ok None
              in
              match thread_check with
              | Error message -> Error message
              | Ok session -> (
                  let route_input =
                    Option.value (Json.find "route" action)
                      ~default:Json.Null
                  in
                  let route_result =
                    match route_input with
                    | Json.Object _ ->
                        let backend =
                          str_field "cliBackend" route_input
                        in
                        let provider =
                          str_field "providerId" route_input
                        in
                        let model = str_field "model" route_input in
                        (match (backend, provider, model) with
                         | Some backend, Some provider, Some model
                           when backend <> "" && provider <> ""
                                && model <> "" ->
                             if
                               not
                                 (List.mem backend
                                    assistant_backends)
                             then
                               Error
                                 (Printf.sprintf
                                    "CLI backend %s has no \
                                     execution path in the ococ \
                                     web surface yet; use \
                                     mini/opencode"
                                    backend)
                             else
                               Ok
                                 (Some
                                    (obj
                                       ([ ("cliBackend", s backend);
                                          ("providerId", s provider);
                                          ("model", s model) ]
                                       @ opt_str "groupId"
                                           (str_field "groupId"
                                              route_input)
                                       @ opt_str "cwd"
                                           (str_field "cwd"
                                              route_input))))
                         | _ ->
                             Error
                               "route is incomplete: cliBackend, \
                                providerId and model are required")
                    | _ -> (
                        match session with
                        | Some session -> (
                            match Json.find "model" session with
                            | Some model -> (
                                match
                                  ( str_field "providerID" model,
                                    str_field "id" model )
                                with
                                | Some provider, Some model_id ->
                                    Ok
                                      (Some
                                         (obj
                                            [ ("cliBackend", s "mini");
                                              ("providerId", s provider);
                                              ("model", s model_id) ]))
                                | _ -> Ok None)
                            | None -> Ok None)
                        | None -> Ok None)
                  in
                  match route_result with
                  | Error message -> Error message
                  | Ok route ->
                      let max_runs = int_field "maxRuns" action in
                      let timeout_ms =
                        float_field "timeoutMs" action
                      in
                      if
                        match max_runs with
                        | Some limit -> limit < 1 || limit > 10_000
                        | None -> false
                      then
                        Error
                          "maxRuns must be an integer between 1 \
                           and 10000"
                      else if
                        match timeout_ms with
                        | Some ms -> ms < 1000. || ms > 3600000.
                        | None -> false
                      then
                        Error
                          "timeoutMs must be between 1000 and \
                           3600000"
                      else begin
                        Mutex.lock schedule_mutex;
                        let store = schedule_load () in
                        let tasks = schedule_tasks store in
                        if List.length tasks >= 20 then begin
                          Mutex.unlock schedule_mutex;
                          Error
                            "scheduled task limit reached (20 per \
                             owner)"
                        end
                        else begin
                          let task_id =
                            Web_panel.mint_id "schedule"
                          in
                          let task =
                            obj
                              ([ ("id", s task_id);
                                 ("name", s name);
                                 ("prompt", s prompt);
                                 ("schedule", schedule);
                                 ( "threadId",
                                   match thread_id with
                                   | Some id when id <> "" -> s id
                                   | _ -> Json.Null );
                                 ( "route",
                                   match route with
                                   | Some route -> route
                                   | None -> Json.Null );
                                 ("enabled", Json.Bool true);
                                 ("nextRunAt", num next_ms);
                                 ("lastRunAt", Json.Null);
                                 ("runCount", num 0.);
                                 ("createdAt", num now_ms);
                                 ("updatedAt", num now_ms);
                                 ("lastStatus", Json.Null);
                                 ("lastError", Json.Null) ]
                              @ (match max_runs with
                                 | Some limit ->
                                     [ ( "maxRuns",
                                         num
                                           (float_of_int limit) ) ]
                                 | None -> [])
                              @ (match timeout_ms with
                                 | Some ms ->
                                     [ ("timeoutMs", num ms) ]
                                 | None -> []))
                          in
                          let save_result =
                            try
                              schedule_save
                                (schedule_set_tasks store
                                   (tasks @ [ task ]));
                              Ok ()
                            with error ->
                              Error (Printexc.to_string error)
                          in
                          Mutex.unlock schedule_mutex;
                          match save_result with
                          | Error message -> Error message
                          | Ok () ->
                              schedule_arm dispatch task_id;
                              Ok
                                (Printf.sprintf
                                   "scheduleTask=%s nextRunAt=%s"
                                   task_id (iso_of_ms next_ms))
                        end
                      end)))

let schedule_cancel task_id =
  Mutex.lock schedule_mutex;
  let store = schedule_load () in
  let tasks = schedule_tasks store in
  let kept =
    List.filter
      (fun task -> str_field "id" task <> Some task_id)
      tasks
  in
  let removed = List.length kept <> List.length tasks in
  if removed then begin
    Hashtbl.replace schedule_generations task_id
      (Option.value
         (Hashtbl.find_opt schedule_generations task_id)
         ~default:0
      + 1);
    (try schedule_save (schedule_set_tasks store kept)
     with _ -> ())
  end;
  Mutex.unlock schedule_mutex;
  removed

let schedules_summary () =
  Mutex.lock schedule_mutex;
  let store = schedule_load () in
  let lines =
    List.map
      (fun task ->
        Printf.sprintf "%s [%s] %s nextRunAt=%s runs=%d"
          (str_field_default "id" "?" task)
          (match Json.find "enabled" task with
           | Some (Json.Bool false) -> "disabled"
           | _ -> "enabled")
          (str_field_default "name" "" task)
          (iso_of_ms
             (Option.value (float_field "nextRunAt" task)
                ~default:0.))
          (Option.value (int_field "runCount" task) ~default:0))
      (schedule_tasks store)
  in
  Mutex.unlock schedule_mutex;
  lines

(* Wait for a turn newer than [baseline] to complete:
   send_thread into an idle thread otherwise returns the
   previous turn's completion before the new turn even
   registers (live-bench caught). *)
let wait_new_turn dispatch thread_id baseline timeout_sec =
  let deadline =
    Unix.gettimeofday () +. float_of_int timeout_sec
  in
  let rec loop () =
    match thread_status_detail dispatch thread_id with
    | Ok (false, Some turn_id, text, _)
      when Some turn_id <> baseline ->
        (true, text)
    | _ ->
        if Unix.gettimeofday () > deadline then
          (false, snd (session_last_text dispatch thread_id))
        else begin
          Thread.delay 1.;
          loop ()
        end
  in
  loop ()

let execute_assistant_action dispatch action =
  let name = str_field_default "action" "" action in
  let ok detail =
    obj
      [ ("action", s name); ("status", s "ok");
        ("detail", s detail) ]
  in
  let fail message =
    obj
      [ ("action", s name); ("status", s "error");
        ("error", s message) ]
  in
  try
    match name with
    | "create_thread" -> (
        match dispatch_thread dispatch ~kind:"create" action with
        | Ok dispatched ->
            ok
              (Printf.sprintf "thread=%s dispatch=%s"
                 dispatched.thread_id dispatched.dispatch_id)
        | Error message -> fail message)
    | "race_threads" ->
        let prompt = str_field_default "prompt" "" action in
        let candidates =
          match Json.find "candidates" action with
          | Some (Json.Array items) -> items
          | _ -> []
        in
        if candidates = [] then fail "candidates is required"
        else
          let started =
            candidates
            |> List.filteri (fun index _ -> index < 4)
            |> List.map (fun candidate ->
                   let merged =
                     match candidate with
                     | Json.Object fields ->
                         obj
                           (fields
                           @ [ ("prompt", s prompt) ])
                     | _ -> candidate
                   in
                   dispatch_thread dispatch ~kind:"race" merged)
          in
          let timeout =
            Option.value (int_field "timeoutSec" action)
              ~default:600
            |> max 10 |> min 1800
          in
          let deadline =
            Unix.gettimeofday () +. float_of_int timeout
          in
          let results =
            started
            |> List.map (function
                 | Ok dispatched ->
                     let remaining =
                       max 0
                         (int_of_float
                            (deadline -. Unix.gettimeofday ()))
                     in
                     let done_, text =
                       dispatched.wait remaining
                     in
                     Printf.sprintf "%s thread=%s dispatch=%s %s"
                       (if done_ then "completed" else "timeout")
                       dispatched.thread_id dispatched.dispatch_id
                       (Web_panel.truncate_text 300 text)
                 | Error message -> "failed: " ^ message)
          in
          ok (String.concat "\n" results)
    | "split_threads" ->
        let parts =
          match Json.find "parts" action with
          | Some (Json.Array items) -> items
          | _ -> []
        in
        if parts = [] then fail "parts is required"
        else
          let started =
            parts
            |> List.filteri (fun index _ -> index < 4)
            |> List.map (dispatch_thread dispatch ~kind:"split")
          in
          let timeout =
            Option.value (int_field "timeoutSec" action)
              ~default:600
            |> max 10 |> min 1800
          in
          let deadline =
            Unix.gettimeofday () +. float_of_int timeout
          in
          let results =
            started
            |> List.map (function
                 | Ok dispatched ->
                     let remaining =
                       max 0
                         (int_of_float
                            (deadline -. Unix.gettimeofday ()))
                     in
                     let done_, text =
                       dispatched.wait remaining
                     in
                     Printf.sprintf "%s thread=%s dispatch=%s %s"
                       (if done_ then "completed" else "timeout")
                       dispatched.thread_id dispatched.dispatch_id
                       (Web_panel.truncate_text 300 text)
                 | Error message -> "failed: " ^ message)
          in
          ok (String.concat "\n" results)
    | "send_thread" -> (
        let thread_id = str_field_default "threadId" "" action in
        let prompt = str_field_default "prompt" "" action in
        if thread_id = "" || prompt = "" then
          fail "threadId and prompt are required"
        else
          match send_to_thread dispatch ~thread_id ~prompt with
          | Error message -> fail message
          | Ok dispatched ->
              let timeout =
                Option.value (int_field "timeoutSec" action)
                  ~default:180
                |> max 10 |> min 600
              in
              let done_, text = dispatched.wait timeout in
              ok
                (Printf.sprintf "%s thread=%s %s"
                   (if done_ then "completed" else "timeout")
                   thread_id
                   (Web_panel.truncate_text 1000 text)))
    | "read_thread" ->
        let thread_id = str_field_default "threadId" "" action in
        let status, text = thread_status dispatch thread_id in
        ok
          (Printf.sprintf "thread=%s status=%s %s" thread_id
             status (Web_panel.truncate_text 1000 text))
    | "list_threads" -> (
        let limit =
          Option.value (int_field "limit" action) ~default:30
        in
        match
          dispatch ~method_:"GET" ~path:"/api/session"
            ~query:[ ("limit", string_of_int limit) ] ~body:""
        with
        | Some (status, json)
          when status >= 200 && status < 300 ->
            let sessions =
              match Json.find "data" json with
              | Some (Json.Array items) -> items
              | _ -> []
            in
            ok
              (sessions
              |> List.map (fun session ->
                     Printf.sprintf "%s model=%s title=%s"
                       (str_field_default "id" "?" session)
                       (match Json.find "model" session with
                        | Some model ->
                            str_field_default "id" "?" model
                        | None -> "?")
                       (str_field_default "title" "" session))
              |> String.concat "\n")
        | _ -> fail "thread list failed")
    | "list_tasks" ->
        ok
          (Json.to_string (Web_panel.orchestration_status ())
          ^ "\nschedules:\n"
          ^ (match schedules_summary () with
             | [] -> "(none)"
             | lines -> String.concat "\n" lines)
          ^ "\nwatches:\n"
          ^ (match watches_summary () with
             | [] -> "(none)"
             | lines -> String.concat "\n" lines))
    | "check_inbox" ->
        ok
          (Web_panel.inbox_text
             ~peek:
               (match Json.find "peek" action with
                | Some (Json.Bool value) -> value
                | _ -> false)
             ~limit:
               (Option.value (int_field "limit" action)
                  ~default:20))
    | "ack_inbox" ->
        ok
          (Printf.sprintf "acked=%d"
             (Web_panel.ack_inbox
                (str_field_default "deliveryId" "" action)))
    | "board_write" ->
        let entry =
          Web_panel.append_board ~thread_id:None
            ~author_backend:"setting-assistant"
            ~kind:(str_field_default "kind" "decision" action)
            ~title:(str_field_default "title" "" action)
            ~body:(str_field_default "body" "" action)
        in
        ok (str_field_default "id" "" entry)
    | "create_gate" ->
        let options =
          match Json.find "options" action with
          | Some (Json.Array items) ->
              List.filter_map Json.as_string items
          | _ -> []
        in
        ok
          (Web_panel.create_gate
             ~question:(str_field_default "question" "" action)
             ~options)
    | "resolve_gate" -> (
        match
          Web_panel.resolve_gate
            ~id:(str_field_default "gateId" "" action)
            ~resolution:
              (str_field_default "resolution" "" action)
        with
        | Ok id -> ok id
        | Error message -> fail message)
    | "toggle_cli" ->
        let backend = str_field_default "backend" "" action in
        let enabled =
          match Json.find "enabled" action with
          | Some (Json.Bool value) -> value
          | _ -> false
        in
        if not (List.mem backend assistant_all_backends) then
          fail ("unknown backend: " ^ backend)
        else begin
          let slug =
            if backend = "claude" then "claude-compatible-cli"
            else backend ^ "-cli"
          in
          let patch =
            obj
              [ ( "cliSettings",
                  obj
                    [ ( slug,
                        obj
                          [ ("enabled", Json.Bool enabled) ] )
                    ] ) ]
          in
          ignore
            (Web_backend.patch_preferences (Json.to_string patch));
          ok
            (Printf.sprintf "%s=%s" backend
               (if enabled then "on" else "off"))
        end
    | "add_relay" -> (
        let base_url = str_field_default "baseUrl" "" action in
        if base_url = "" then fail "baseUrl is required"
        else
          match
            Web_backend.build_relay_provider ~body:action
              ~existing:None
          with
          | Error message -> fail message
          | Ok provider -> (
              match
                Web_backend.save_provider ~provider
                  ~api_key:(str_field "apiKey" action)
                  ~merge_into:
                    (str_field "mergeIntoProviderId" action)
              with
              | Error message -> fail message
              | Ok saved -> (
                  match Web_backend.sync_relays () with
                  | Error message -> fail message
                  | Ok () ->
                      ok (str_field_default "id" "" saved))))
    | "set_setting_assistant" ->
        let patch =
          obj
            ([ ( "settingAssistantProviderId",
                 s (str_field_default "providerId" "" action) ) ]
            @ opt_str "settingAssistantModel"
                (str_field "model" action))
        in
        ignore
          (Web_backend.patch_preferences (Json.to_string patch));
        ok "setting assistant updated"
    | "set_preference" ->
        let key = str_field_default "key" "" action in
        let allowed =
          [ "externalCliWebModeEnabled"; "leftPanelVisible";
            "showAssistantUsageDetails";
            "includeAutomationHistory"; "petDockEnabled" ]
        in
        if not (List.mem key allowed) then
          fail ("preference not allowed: " ^ key)
        else begin
          let value =
            Option.value (Json.find "value" action)
              ~default:Json.Null
          in
          ignore
            (Web_backend.patch_preferences
               (Json.to_string (obj [ (key, value) ])));
          ok (key ^ " updated")
        end
    | "set_theme" ->
        let theme =
          match str_field "themeMode" action with
          | Some theme -> theme
          | None -> (
              match str_field "mood" action with
              | Some mood
                when Web_panel.starts_with "开心" mood
                     || Web_panel.starts_with "happy" mood ->
                  "sakura-pink"
              | Some _ -> "claude-warm"
              | None -> "system")
        in
        ignore
          (Web_backend.patch_preferences
             (Json.to_string
                (obj [ ("themeMode", s theme) ])));
        ok ("themeMode=" ^ theme)
    | "remember" ->
        let content = str_field_default "content" "" action in
        if content = "" then fail "content is required"
        else begin
          let path = memory_path () in
          let existing =
            if Sys.file_exists path then
              Web_panel.read_file_bytes path
            else ""
          in
          Web_panel.write_file_bytes path
            (existing ^ "- " ^ content ^ "\n");
          ok "remembered"
        end
    | "watch_thread" ->
        let thread_id = str_field_default "threadId" "" action in
        if thread_id = "" then fail "threadId is required"
        else
          let watch =
            start_nudge_watch dispatch ~thread_id
              ~interval_sec:(int_field "intervalSec" action)
              ~prompt:(str_field "prompt" action)
              ~max_checks:(int_field "maxChecks" action)
          in
          ok
            (Printf.sprintf "%s thread=%s every=%ds maxChecks=%d"
               watch.watch_id watch.thread_id watch.interval_sec
               watch.max_checks)
    | "cancel_watch" ->
        let thread_id = str_field_default "threadId" "" action in
        if thread_id = "" then fail "threadId is required"
        else if cancel_watches thread_id then
          ok ("watch cancelled for " ^ thread_id)
        else ok ("no active watch for " ^ thread_id)
    | "schedule_task" -> (
        match schedule_create dispatch action with
        | Ok detail -> ok detail
        | Error message -> fail message)
    | "cancel_schedule" ->
        let task_id =
          match str_field "taskId" action with
          | Some id when id <> "" -> id
          | _ -> str_field_default "id" "" action
        in
        if task_id = "" then fail "taskId is required"
        else if schedule_cancel task_id then
          ok ("schedule cancelled: " ^ task_id)
        else ok ("schedule not found: " ^ task_id)
    | "chain_threads" ->
        let from_thread_id =
          str_field_default "fromThreadId" "" action
        in
        let to_thread_id =
          str_field_default "toThreadId" "" action
        in
        if from_thread_id = "" || to_thread_id = "" then
          fail "fromThreadId and toThreadId are required"
        else
          let watch =
            start_chain_watch dispatch
              ~from_thread_id ~to_thread_id
              ~prompt_template:(str_field "promptTemplate" action)
              ~interval_sec:(int_field "intervalSec" action)
          in
          ok
            (Printf.sprintf "%s chain %s -> %s" watch.watch_id
               from_thread_id to_thread_id)
    | "open_preview" ->
        let path = str_field_default "path" "" action in
        if path = "" then fail "path is required"
        else
          let lower = String.lowercase_ascii path in
          let has_suffix suffix =
            String.length lower >= String.length suffix
            && String.sub lower
                 (String.length lower - String.length suffix)
                 (String.length suffix)
               = suffix
          in
          if
            not
              (has_suffix ".md" || has_suffix ".markdown"
             || has_suffix ".pdf")
          then
            fail
              (Printf.sprintf
                 "unsupported preview format: %s (only                   .md/.markdown/.pdf)"
                 path)
          else
            let delivered =
              broadcast_notification
                "thread/settingAssistant/openPreview"
                (obj [ ("path", s path) ])
            in
            if delivered = 0 then
              fail
                "no live web client connected; preview was not                  opened"
            else ok path
    | _ -> fail ("unknown action: " ^ name)
  with error -> fail (Printexc.to_string error)

let setting_assistant_chat dispatch body =
  let json = ws_body body in
  let messages =
    match Json.find "messages" json with
    | Some (Json.Array items) ->
        items
        |> List.filter_map (fun item ->
               match
                 (str_field "role" item, str_field "content" item)
               with
               | Some role, Some content
                 when role <> "" && content <> "" ->
                   Some
                     (obj
                        [ ("role", s role);
                          ( "content",
                            s
                              (if String.length content > 4000
                               then String.sub content 0 4000
                               else content) ) ])
               | _ -> None)
    | _ -> []
  in
  if messages = [] then
    (400, obj [ ("error", s "messages is required") ])
  else
    let prefs = Web_backend.preferences_json () in
    let providers =
      match Web_backend.providers_json () with
      | Json.Array items -> items
      | _ -> []
    in
    let requested_provider =
      match str_field "providerId" json with
      | Some id when id <> "" -> Some id
      | _ -> str_field "settingAssistantProviderId" prefs
    in
    let provider =
      match requested_provider with
      | Some id ->
          List.find_opt
            (fun provider -> str_field "id" provider = Some id)
            providers
      | None -> None
    in
    let provider =
      match provider with
      | Some _ as found -> found
      | None ->
          List.find_opt
            (fun provider ->
              provider_models provider <> []
              && provider_base_url provider
                   (List.hd (provider_models provider))
                 <> None)
            providers
    in
    match provider with
    | None ->
        ( 400,
          obj
            [ ( "error",
                s
                  "Setting assistant provider is not \
                   configured: add a relay channel first" ) ] )
    | Some provider -> (
        let provider_id = str_field_default "id" "" provider in
        let models = provider_models provider in
        let requested_model =
          match str_field "model" json with
          | Some model when model <> "" -> Some model
          | _ -> str_field "settingAssistantModel" prefs
        in
        let model =
          match requested_model with
          | Some model when List.mem model models -> model
          | _ -> (
              match str_field "defaultModel" provider with
              | Some model when model <> "" -> model
              | _ -> (
                  match models with
                  | first :: _ -> first
                  | [] -> ""))
        in
        if model = "" then
          ( 400,
            obj
              [ ( "error",
                  s "Setting assistant model is not configured" )
              ] )
        else
          match provider_base_url provider model with
          | None ->
              ( 400,
                obj
                  [ ( "error",
                      s
                        "Setting assistant provider has no \
                         baseUrl" ) ] )
          | Some (base_url, group) ->
              let provider_view =
                providers
                |> List.map (fun provider ->
                       obj
                         [ ( "id",
                             s
                               (str_field_default "id" ""
                                  provider) );
                           ( "name",
                             s
                               (str_field_default "name" ""
                                  provider) );
                           ( "models",
                             Json.Array
                               (provider_models provider
                               |> List.filteri
                                    (fun index _ -> index < 20)
                               |> List.map s) );
                           ( "groups",
                             Json.Array
                               (match Json.find "groups" provider with
                                | Some (Json.Array groups) ->
                                    List.map
                                      (fun group ->
                                        obj
                                          [ ( "id",
                                              s
                                                (str_field_default
                                                   "id" "" group) );
                                            ( "name",
                                              s
                                                (str_field_default
                                                   "name" "" group)
                                            );
                                            ( "models",
                                              Json.Array
                                                (match
                                                   Json.find
                                                     "models" group
                                                 with
                                                 | Some
                                                     (Json.Array
                                                        models) ->
                                                     List.filter_map
                                                       Json.as_string
                                                       models
                                                     |> List.map s
                                                 | _ -> []) ) ])
                                      groups
                                | _ -> []) ) ])
              in
              let memories =
                let path = memory_path () in
                if Sys.file_exists path then
                  Web_panel.read_file_bytes path
                else ""
              in
              let system_prompt =
                String.concat "\n"
                  [ "你是 Codex Ultra 的设置助手（指挥中心）。只能通过结构化 actions 调用系统 API，没有其它工具，不要编造已执行的结果。";
                    "回复格式固定为 JSON（不要输出 JSON 之外的文字）：{\"reply\":\"对用户的简短回复（中文）\",\"actions\":[{\"action\":\"...\"}]}";
                    "不需要动作时 actions 为空数组。";
                    "支持的 actions：create_thread{cliBackend,providerId,groupId,model,reasoningEffort,cwd,prompt} 新建对话派发（一次最多3条，并行多条）；race_threads{prompt,candidates[{cliBackend,providerId,groupId,model,cwd}],timeoutSec} 赛马；split_threads{parts[{prompt,cliBackend,providerId,groupId,model,cwd}],timeoutSec} 分工；send_thread{threadId,prompt,timeoutSec}；read_thread{threadId}；list_threads{limit}；list_tasks；check_inbox{peek,limit}；ack_inbox{deliveryId}；board_write{title,body,kind}；create_gate{question,options}；resolve_gate{gateId,resolution}；toggle_cli{backend,enabled}；add_relay{providerId,providerName,baseUrl,apiKey,models,groupName}；set_setting_assistant{providerId,model}；set_preference{key,value}；set_theme{themeMode|mood}；remember{content}；watch_thread{threadId,intervalSec,prompt,maxChecks} 定时巡检（停了催促继续，intervalSec 30-3600 缺省300，maxChecks缺省20）；cancel_watch{threadId} 取消巡检；schedule_task{name,prompt,everySec} 或 {cron:\"0 9 * * *\"} 或 {atMs:<毫秒时间戳>}，可选 threadId 与 route{cliBackend,providerId,groupId,model}，持久化定时任务重启不丢，everySec 至少60；cancel_schedule{taskId} 取消定时任务；chain_threads{fromThreadId,toThreadId,promptTemplate} A完成后把输出自动投递给B（模板 {output} 占位）；open_preview{path} 在右侧预览页签打开 .md/.markdown/.pdf 文档。口语映射：盯着它→watch_thread、A完了给B→chain_threads、打开报告→open_preview。";
                    "cliBackend 可以是 mini/freehand/opencode/opencode-v2（ococ 后端），也可以是状态快照 installedExternalClis 里已装的外部 CLI（codex/claude/agy 等，真跑 headless 派工，结果回流 board/inbox；cxu-relay 开着的 CLI 走 relay 路由，model 用 relay 分组模型名）。未装的外部 CLI 派工会明示报错，不要派。providerId/groupId/model 必须从状态快照真实项选。用户没给 cwd 时用 state.currentCwd 并在 reply 说明。派发后不要声称已完成。";
                    "选型：简单/量小优先便宜或免费模型，复杂代码优先强模型；reply 里一句话说明选型理由。";
                    "当前状态（不含密钥）："
                    ^ Json.to_string
                        (obj
                           [ ("providers", Json.Array provider_view);
                             ( "settingAssistantProviderId",
                               s provider_id );
                             ("settingAssistantModel", s model);
                             ( "currentCwd",
                               s (Sys.getcwd ()) );
                             ( "installedExternalClis",
                               Json.Array
                                 (assistant_all_backends
                                  |> List.filter
                                       Web_panel
                                       .external_cli_installed
                                  |> List.map s) );
                             ( "orchestration",
                               s
                                 (Web_panel
                                  .orchestration_summary ()) );
                             ( "board",
                               s (Web_panel.board_digest ()) );
                             ("memories", s memories) ]) ]
              in
              let upstream_messages =
                obj
                  [ ("role", s "system");
                    ("content", s system_prompt) ]
                :: messages
              in
              match
                chat_completions ~base_url
                  ~api_key:(provider_key provider group) ~model
                  ~messages:upstream_messages
              with
              | Error message ->
                  (502, obj [ ("error", s message) ])
              | Ok reply_text ->
                  let reply, actions =
                    parse_assistant_reply reply_text
                  in
                  let actions =
                    List.filteri
                      (fun index _ -> index < 8)
                      actions
                  in
                  let results =
                    List.map
                      (execute_assistant_action dispatch)
                      actions
                  in
                  ( 200,
                    obj
                      [ ( "data",
                          obj
                            [ ("reply", s reply);
                              ( "actions",
                                Json.Array results );
                              ("providerId", s provider_id);
                              ("model", s model) ] ) ] ))


let handle_raw ~method_ ~path ~body =
  match (method_, path) with
  | "POST", "/api/workspace/pdf" ->
      let json = ws_body body in
      let path = str_field_default "path" "" json in
      if path = "" || not (Sys.file_exists path) then
        Some (404, "application/json", "{\"error\":\"file not found\"}")
      else
        Some
          (200, "application/pdf", Web_panel.read_file_bytes path)
  | _ -> None

(* --- Command Center group message addressing ---
   Original index.ts group/messages semantics: @all /
   broadcast and @steer / steer are explicit broadcast,
   @name mentions (case-insensitive, all/steer excluded)
   target members, unknown @names are a 400 outside
   broadcast, and canBroadcast gates who may address the
   whole group. *)

let group_is_word_char c =
  (c >= 'a' && c <= 'z')
  || (c >= 'A' && c <= 'Z')
  || (c >= '0' && c <= '9')
  || c = '_'

(* Does [text] contain "@word" (case-insensitive) ending
   on a word boundary, the original /@word\b/i test? *)
let group_contains_at_word text word =
  let lower = String.lowercase_ascii text in
  let needle = "@" ^ String.lowercase_ascii word in
  let text_len = String.length lower in
  let needle_len = String.length needle in
  let rec go index =
    if index + needle_len > text_len then false
    else if
      String.sub lower index needle_len = needle
      && (index + needle_len = text_len
         || not (group_is_word_char lower.[index + needle_len]))
    then true
    else go (index + 1)
  in
  go 0

(* Delivery text drops the @all marker (original
   outgoingText); the stored message keeps the original. *)
let group_strip_at_all text =
  let lower = String.lowercase_ascii text in
  let text_len = String.length text in
  let buffer = Buffer.create text_len in
  let rec go index =
    if index < text_len then
      if
        index + 4 <= text_len
        && String.sub lower index 4 = "@all"
        && (index + 4 = text_len
           || not (group_is_word_char text.[index + 4]))
      then go (index + 4)
      else begin
        Buffer.add_char buffer text.[index];
        go (index + 1)
      end
  in
  go 0;
  String.trim (Buffer.contents buffer)

(* UTF-8 codepoint count, for the original 1-20000 text
   limit (JS string length counts UTF-16 units; codepoints
   are the closest server-side reading). *)
let group_text_length text =
  let count = ref 0 in
  String.iter
    (fun c ->
      let code = Char.code c in
      if code < 0x80 || code >= 0xc0 then incr count)
    text;
  !count

let group_member_name member =
  String.trim (str_field_default "name" "" member)

let group_member_can_broadcast member =
  Json.find "canBroadcast" member = Some (Json.Bool true)

(* Members mentioned by @name in [text]: case-insensitive
   "@name" ending on a word boundary (a following CJK
   character is a boundary, so @甲你好 still targets 甲). *)
let group_mentioned_members members text =
  List.filter
    (fun member ->
      let name = group_member_name member in
      name <> "" && group_contains_at_word text name)
    members

(* An @token that is neither @all/@steer nor a member
   name. A token starting with a member name at a word
   boundary (CJK names written without a following space,
   names containing spaces) counts as that mention. *)
let group_has_unknown_mention members text =
  let lower = String.lowercase_ascii text in
  let text_len = String.length text in
  let member_match_at index =
    List.exists
      (fun member ->
        let name =
          String.lowercase_ascii (group_member_name member)
        in
        name <> ""
        && index + 1 + String.length name <= text_len
        && String.sub lower (index + 1) (String.length name)
           = name
        && (index + 1 + String.length name = text_len
           || not
                (group_is_word_char
                   text.[index + 1 + String.length name])))
      members
  in
  let strip_trailing_punct token =
    let suffixes =
      [ "."; ","; "!"; "?"; ";"; ":"; ")"; "]"; "}"; ">";
        "\""; "'"; "。"; "，"; "！"; "？"; "；"; "："; "、";
        "）"; "】"; "」" ]
    in
    let rec go token =
      match
        List.find_opt
          (fun suffix ->
            String.length token > String.length suffix
            && String.sub token
                 (String.length token - String.length suffix)
                 (String.length suffix)
               = suffix)
          suffixes
      with
      | Some suffix ->
          go
            (String.sub token 0
               (String.length token - String.length suffix))
      | None -> token
    in
    go token
  in
  let rec go index =
    if index >= text_len then false
    else if
      text.[index] = '@'
      && (index = 0 || not (group_is_word_char text.[index - 1]))
      && not (member_match_at index)
    then begin
      let stop = ref (index + 1) in
      while
        !stop < text_len
        && (match text.[!stop] with
            | ' ' | '\t' | '\n' | '\r' | '@' -> false
            | _ -> true)
      do
        incr stop
      done;
      let token =
        strip_trailing_punct
          (String.sub text (index + 1) (!stop - index - 1))
      in
      let lowered = String.lowercase_ascii token in
      if token = "" || lowered = "all" || lowered = "steer"
      then go !stop
      else true
    end
    else go (index + 1)
  in
  go 0

let handle_http dispatch ~headers ~method_ ~path ~query ~body =
  let data value = obj [ ("data", value) ] in
  match Web_ssh.handle_http ~method_ ~path ~body with
  | Some _ as ssh_result -> ssh_result
  | None ->
  match (method_, path) with
  | "POST", "/api/attachments/upload" ->
      (* composer/side-chat/terminal attachment upload:
         multipart file part -> controlled upload dir ->
         {path, mediaType, size}; the path is what
         turn/start (localImage/mention) and the terminal
         bracketed paste reference *)
      let content_type =
        Option.value
          (List.assoc_opt "content-type" headers)
          ~default:""
      in
      Some
        (Web_backend.attachments_upload_json ~content_type ~body)
  | "GET", "/api/session" -> Some (200, session_json ())
  | "POST", ("/api/login" | "/api/login/2fa") ->
      (* local single-user: any login attempt lands in the
         admin session; no member password exists to check *)
      Some (200, session_json ())
  | "POST", "/api/register" -> Some (200, data (admin_user ()))
  | "GET", "/api/members" ->
      Some (200, data (Json.Array [ admin_user () ]))
  | "POST", "/api/engine/start" ->
      Some
        ( 200,
          obj
            [ ("phase", s "ready");
              ("transport", s "ococ");
              ("codexVersion", s (version_of dispatch)) ] )
  | "GET", "/api/providers" ->
      let relay =
        match Web_backend.providers_json_public () with
        | Json.Array providers -> providers
        | _ -> []
      in
      Some
        (200, data (Json.Array (relay @ catalog_providers dispatch)))
  | "GET", "/api/composer/entries" ->
      Some (200, data (Web_backend.composer_entries_json ()))
  | "POST", "/api/composer/entries" ->
      let status, json = Web_backend.composer_entry_set body in
      Some (status, if status = 200 then data json else json)
  | "GET", "/api/preferences" ->
      Some (200, data (Web_backend.preferences_json ()))
  | "PATCH", "/api/preferences" ->
      let status, json = Web_backend.patch_preferences body in
      Some (status, if status = 200 then data json else json)
  | "GET", "/api/workspace/roots" ->
      let cwd = Sys.getcwd () in
      let home =
        Option.value (Sys.getenv_opt "HOME") ~default:cwd
      in
      Some
        ( 200,
          obj
            [ ("platform", s Sys.os_type);
              ("home", s home);
              ("cwd", s cwd);
              ( "roots",
                Json.Array
                  [ obj
                      [ ("path", s cwd);
                        ("label", s (Filename.basename cwd)) ] ] )
            ] )
  | "GET", "/api/system/metrics" ->
      Some (200, Web_backend.system_metrics_json ())
  | "GET", "/api/version" ->
      Some (200, obj [ ("version", s (version_of dispatch)) ])
  | "GET", "/api/about" ->
      (* ococ identity for Settings > About (user
         2026-12-31): internal build version is the same
         truth stale-serve detection uses, upstream is the
         aligned opencode version; never cxu branding *)
      Some
        ( 200,
          data
            (obj
               [ ("name", s "ococ (opencode-fast)");
                 ("internalVersion", s (Web_backend.internal_version ()));
                 ("upstreamVersion", s (version_of dispatch));
                 ( "description",
                   s
                     "OCaml 1:1 replica of opencode (TUI, slash \
                      commands, providers, serve API), lightweight \
                      for low-spec machines. This web UI is the \
                      cxu plugin surface served by ococ; relay \
                      channels and gateway statistics share the \
                      same store as the TUI." );
                 ( "repository",
                   s "https://github.com/layola13/ococ" ) ]) )
  | "GET", "/api/thread-runtime" -> (
      match List.assoc_opt "threadId" query with
      | Some thread_id ->
          (* session model truth wins over the web-persisted
             selection: switching model in the TUI must show
             in the web composer on reopen, and vice versa
             the web switch already wrote the session *)
          let persisted =
            match Web_backend.thread_runtime_get thread_id with
            | Some (Json.Object fields) -> fields
            | _ -> []
          in
          let session_fields =
            match
              call dispatch ~method_:"GET"
                ~path:("/api/session/" ^ thread_id) ()
            with
            | Ok session ->
                (* session directory truth wins over the
                   web-persisted cwd the same way model does:
                   a /cd or move in the TUI must show on the
                   composer chip after reopen. An SSH thread's
                   persisted remote cwd (no local
                   code-workspace file) is left alone. *)
                let directory_fields =
                  match Json.find "location" session with
                  | Some location -> (
                      match str_field "directory" location with
                      | Some directory ->
                          let persisted_cwd =
                            match List.assoc_opt "cwd" persisted with
                            | Some (Json.String value) -> value
                            | _ -> ""
                          in
                          let workspace_file =
                            match
                              List.assoc_opt "workspaceFilePath"
                                persisted
                            with
                            | Some (Json.String value) -> value
                            | _ -> ""
                          in
                          if
                            persisted_cwd = ""
                            || String.trim workspace_file <> ""
                            || normalize_cwd persisted_cwd
                               = normalize_cwd directory
                          then [ ("cwd", s directory) ]
                          else []
                      | None -> [])
                  | None -> []
                in
                directory_fields
                @ (match Json.find "model" session with
                | Some model -> (
                    match
                      ( str_field "id" model,
                        str_field "providerID" model )
                    with
                    | Some model_id, Some provider_id ->
                        let provider, group =
                          match decode_relay_entry provider_id with
                          | Some (provider, group) -> (provider, group)
                          | None -> (provider_id, Some provider_id)
                        in
                        [ ("providerId", s provider);
                          ("model", s model_id) ]
                        @ opt_str "groupId" group
                        @ opt_str "reasoningEffort"
                            (str_field "variant" model)
                    | _ -> [])
                | None -> [])
            | Error _ -> []
          in
          if persisted = [] && session_fields = [] then
            Some (200, data Json.Null)
          else
            Some
              ( 200,
                data
                  (obj
                     (List.filter
                        (fun (name, _) ->
                          not (List.mem_assoc name session_fields))
                        persisted
                     @ session_fields
                     @ [ ("threadId", s thread_id) ])) )
      | None -> Some (200, data Json.Null))
  | ("PUT" | "PATCH"), "/api/thread-runtime" -> (
      (* Workspace picker confirm persists cwd here: move
         the session now so the directory chip, the TUI
         session location and the next turn's tool cwd all
         agree, instead of only the web-persisted selection
         changing. A cwd that exists locally always moves;
         a missing one with a local code-workspace file is
         an explicit 400 (no fake success, nothing
         persisted); a missing one without it is an SSH
         remote path and passes through untouched. *)
      let json = ws_body body in
      (* PATCH is the workspace-metadata write (picker
         confirm): it moves the session. PUT is the full
         runtime-selection persist (model/permission/...):
         its cwd is a possibly-stale snapshot of the
         selection, and moving on it would undo a picker
         switch the moment the next selection persist
         lands. PUT therefore never moves; a stale cwd is
         rewritten to the session directory truth before
         persisting so it cannot resurrect the old folder
         on the next turn either. *)
      let move_result =
        if method_ = "PUT" then Ok ()
        else
          match
            (str_field "threadId" json, str_field "cwd" json)
          with
          | Some thread_id, Some dir
            when thread_id <> "" && String.trim dir <> "" -> (
              match validate_cwd dir with
              | Ok _ -> ensure_session_cwd dispatch thread_id dir
              | Error message ->
                  let workspace_file =
                    str_field_default "workspaceFilePath" "" json
                  in
                  if String.trim workspace_file <> "" then
                    Error message
                  else Ok ())
          | _ -> Ok ()
      in
      match move_result with
      | Error message ->
          Some (400, obj [ ("error", s message) ])
      | Ok () ->
          let body =
            if method_ <> "PUT" then body
            else
              match
                ( str_field "threadId" json,
                  str_field "cwd" json )
              with
              | Some thread_id, Some dir
                when thread_id <> ""
                     && String.trim dir <> "" -> (
                  match session_directory dispatch thread_id with
                  | Some current
                    when normalize_cwd current
                         <> normalize_cwd dir
                         && String.trim
                              (str_field_default
                                 "workspaceFilePath" "" json)
                            <> "" ->
                      let fields =
                        match json with
                        | Json.Object fields -> fields
                        | _ -> []
                      in
                      Json.to_string
                        (obj
                           (List.map
                              (fun (name, value) ->
                                match name with
                                | "cwd" -> (name, s current)
                                | "workspaceFilePath" ->
                                    ( name,
                                      s
                                        (Filename.concat current
                                           "cxu.code-workspace")
                                    )
                                | _ -> (name, value))
                              fields))
                  | _ -> body)
              | _ -> body
          in
          let status, json =
            Web_backend.thread_runtime_put
              ~merge:(method_ = "PATCH") body
          in
          Some (status, if status = 200 then data json else json))
  | "GET", "/api/auth/config" ->
      Some
        ( 200,
          obj
            [ ("registrationEnabled", Json.Bool false);
              ("captchaEnabled", Json.Bool false);
              ("totpEnabled", Json.Bool false) ] )
  | "GET", "/api/codex/capabilities" ->
      Some
        ( 200,
          data
            (obj
               [ ("version", s (version_of dispatch));
                 ("transport", s "ococ");
                 ("miniVersion", s (version_of dispatch)) ]) )
  | "GET", "/api/codex/relays" ->
      Some (200, data (relays_directory_json ()))
  | "POST", "/api/workspace/sa-vm-skill" ->
      Some
        ( 200,
          data
            (obj
               [ ("path", Json.Null);
                 ("enabled", Json.Bool false) ]) )
  | "GET", "/api/workspace/sa-vm-status" ->
      Some
        ( 200,
          data
            (obj
               [ ("hasSkill", Json.Bool false);
                 ("skillPath", Json.Null) ]) )
  | "GET", path when starts_with "/api/codex/settings/" path ->
      let slug =
        String.sub path
          (String.length "/api/codex/settings/")
          (String.length path
          - String.length "/api/codex/settings/")
      in
      let prefs = Web_backend.preferences_json () in
      let stored =
        match Json.find "cliSettings" prefs with
        | Some settings -> (
            match Json.find slug settings with
            | Some entry -> (
                match Json.find "enabled" entry with
                | Some (Json.Bool value) -> Some value
                | _ -> None)
            | None -> None)
        | None -> None
      in
      let enabled =
        match stored with
        | Some value -> value
        | None -> slug = "opencode-cli" || slug = "opencode-v2-cli"
      in
      Some
        ( 200,
          data
            (obj
               [ ( "settings",
                   obj [ ("enabled", Json.Bool enabled) ] ) ]) )
  | "PATCH", path when starts_with "/api/codex/settings/" path ->
      let slug =
        String.sub path
          (String.length "/api/codex/settings/")
          (String.length path
          - String.length "/api/codex/settings/")
      in
      let json = ws_body body in
      let enabled =
        match Json.find "enabled" json with
        | Some (Json.Bool value) -> value
        | _ -> false
      in
      ignore
        (Web_backend.patch_preferences
           (Json.to_string
              (obj
                 [ ( "cliSettings",
                     obj
                       [ ( slug,
                           obj
                             [ ( "enabled",
                                 Json.Bool enabled ) ] ) ] ) ])));
      Some
        ( 200,
          data
            (obj
               [ ( "settings",
                   obj [ ("enabled", Json.Bool enabled) ] ) ]) )
  | "GET", "/api/cli/installations" ->
      let kinds =
        match List.assoc_opt "kinds" query with
        | Some value when value <> "" ->
            Some (String.split_on_char ',' value)
        | _ -> None
      in
      Some (200, data (cli_installations_json ?kinds ()))
  | "GET", "/api/codex/cli-update/status" ->
      Some
        ( 200,
          data
            (obj
               [ ("currentVersion", Json.Null);
                 ("latestVersion", Json.Null);
                 ("updateAvailable", Json.Bool false);
                 ("installCommand", s "");
                 ("checkedAt", Json.Number "0") ]) )
  | "POST", "/api/workspace/git" -> (
      let json = ws_body body in
      let method_ = str_field_default "method" "" json in
      let params =
        match Json.find "params" json with
        | Some (Json.Object _ as value) -> value
        | _ -> obj []
      in
      match Web_panel.git_rpc ~method_ ~params with
      | Ok result -> Some (200, data result)
      | Error message ->
          Some (400, obj [ ("error", s message) ]))
  | "POST", path
    when List.mem path
           [ "/api/workspace/read-file";
             "/api/workspace/write-file";
             "/api/workspace/create-file";
             "/api/workspace/create-directory";
             "/api/workspace/delete-path";
             "/api/workspace/rename-path";
             "/api/workspace/copy-path";
             "/api/workspace/search" ] ->
      Web_panel.fs_route ~path ~body
  | "GET", "/api/codex/orchestration/status" ->
      Some (200, data (Web_panel.orchestration_status ()))
  | "POST", "/api/codex/orchestration/board" ->
      let json = ws_body body in
      let entry =
        Web_panel.append_board
          ~thread_id:(str_field "threadId" json)
          ~author_backend:
            (str_field_default "authorBackend" "指挥中心" json)
          ~kind:(str_field_default "kind" "note" json)
          ~title:(str_field_default "title" "" json)
          ~body:(str_field_default "body" "" json)
      in
      Some (200, data entry)
  | "POST", "/api/workspace/code-workspace/read" ->
      Some (ws_code_workspace_read body)
  | "POST", "/api/workspace/code-workspace/write" ->
      Some (ws_code_workspace_write body)
  | "POST", "/api/workspace/ensure-agents" ->
      Some (ws_ensure_agents body)
  | "POST", "/api/workspace/list-directory" ->
      Some (ws_list_directory body)
  | "GET", "/api/codex/command-center/group" ->
      let int_query name =
        match List.assoc_opt name query with
        | Some value -> int_of_string_opt value
        | None -> None
      in
      Some
        ( 200,
          data
            (Web_panel.group_snapshot
               ~before:(int_query "before")
               ~after:(int_query "afterSequence")
               ~limit:
                 (Option.value (int_query "limit") ~default:100)) )
  | "POST", "/api/codex/command-center/group/members" -> (
      let json = ws_body body in
      match
        Web_panel.group_add_member
          ~thread_id:(str_field_default "threadId" "" json)
          ~name:(str_field_default "name" "成员" json)
          ~cli_backend:(str_field_default "cliBackend" "mini" json)
          ~provider_id:(str_field "providerId" json)
          ~group_id:(str_field "groupId" json)
          ~model:(str_field_default "model" "" json)
          ~cwd:(str_field_default "cwd" "" json)
      with
      | Ok member ->
          notify_group_changed ();
          Some (200, data member)
      | Error message -> Some (400, obj [ ("error", s message) ]))
  | "PATCH", path
    when starts_with "/api/codex/command-center/group/members/"
           path -> (
      let member_id =
        String.sub path
          (String.length
             "/api/codex/command-center/group/members/")
          (String.length path
          - String.length
              "/api/codex/command-center/group/members/")
      in
      match
        let json = ws_body body in
        Web_panel.group_update_member ~id:member_id
          ~name:(str_field "name" json)
          ~can_broadcast:
            (match Json.find "canBroadcast" json with
             | Some (Json.Bool value) -> Some value
             | _ -> None)
      with
      | Ok member ->
          notify_group_changed ();
          Some (200, data member)
      | Error message -> Some (404, obj [ ("error", s message) ]))
  | "DELETE", path
    when starts_with "/api/codex/command-center/group/members/"
           path ->
      let member_id =
        String.sub path
          (String.length
             "/api/codex/command-center/group/members/")
          (String.length path
          - String.length
              "/api/codex/command-center/group/members/")
      in
      let removed =
        Web_panel.group_remove_member ~id:member_id
      in
      if removed then notify_group_changed ();
      Some
        (200, data (obj [ ("removed", Json.Bool removed) ]))
  | "POST", "/api/codex/command-center/group/messages" -> (
      let json = ws_body body in
      let text = str_field_default "text" "" json in
      let members = Web_panel.group_members () in
      let sender_member_id =
        match str_field "senderMemberId" json with
        | Some id when String.trim id <> "" ->
            Some (String.trim id)
        | _ -> None
      in
      let sender_member =
        Option.bind sender_member_id (fun id ->
            List.find_opt
              (fun member -> str_field "id" member = Some id)
              members)
      in
      let explicit_broadcast =
        Json.find "broadcast" json = Some (Json.Bool true)
        || group_contains_at_word text "all"
      in
      let explicit_steer =
        Json.find "steer" json = Some (Json.Bool true)
        || group_contains_at_word text "steer"
      in
      let mentioned = group_mentioned_members members text in
      (* Original index.ts order: text shape, empty group,
         sender membership, canBroadcast gates, then unknown
         @names outside broadcast. No senderMemberId is the
         coordinator (the human at the panel; single-owner
         ococ treats them as administrator). *)
      if String.trim text = "" then
        Some (400, obj [ ("error", s "text is required") ])
      else if group_text_length text > 20000 then
        Some
          ( 400,
            obj
              [ ( "error",
                  s "text must be at most 20000 characters" )
              ] )
      else if members = [] then
        Some
          ( 409,
            obj
              [ ( "error",
                  s
                    "Add at least one CLI conversation to the \
                     group first" ) ] )
      else if
        sender_member_id <> None && sender_member = None
      then
        Some
          ( 404,
            obj
              [ ("error", s "Sender is not a group member") ] )
      else if
        (explicit_broadcast || explicit_steer)
        && (match sender_member with
            | Some member ->
                not (group_member_can_broadcast member)
            | None -> false)
      then
        Some
          ( 403,
            obj
              [ ( "error",
                  s
                    "This sender is not allowed to broadcast \
                     with @all/@steer" ) ] )
      else if
        (match sender_member with
         | Some member ->
             not (group_member_can_broadcast member)
         | None -> false)
        && not explicit_broadcast && mentioned = []
      then
        Some
          ( 403,
            obj
              [ ( "error",
                  s
                    "This member is not allowed to address \
                     the whole group; mention a member by \
                     name or ask an administrator for @all \
                     permission" ) ] )
      else if
        (not explicit_broadcast) && (not explicit_steer)
        && group_has_unknown_mention members text
      then
        Some
          ( 400,
            obj
              [ ( "error",
                  s "One or more @names are not group members" )
              ] )
      else begin
        let sender_name =
          match sender_member with
          | Some member ->
              let name = group_member_name member in
              if name = "" then "指挥中心" else name
          | None -> "指挥中心"
        in
        (* delivery targets first: explicit broadcast/steer
           or no mention reaches every member, @name targets
           the mentioned members; the sender never receives
           their own message. Targets seed the message's
           deliveries (queued per recipient). *)
        let targets =
          (if
             explicit_broadcast || explicit_steer
             || mentioned = []
           then members
           else mentioned)
          |> List.filter (fun member ->
                 match sender_member_id with
                 | Some id -> str_field "id" member <> Some id
                 | None -> true)
        in
        (* requestId idempotency: replay returns the
           existing message (with its deliveries) without
           delivering again *)
        let message, created =
          Web_panel.group_append_message_idempotent
            ?id:(str_field "requestId" json)
            ~delivery_member_ids:
              (List.filter_map (str_field "id") targets)
            ~sender_type:"coordinator"
            ~sender_member_id ~sender_name ~thread_id:None
            ~text ()
        in
        if created then begin
          notify_group_changed ();
          let outgoing_text = group_strip_at_all text in
          let message_id =
            str_field_default "id" "" message
          in
          List.iter
            (fun member ->
              let thread_id =
                str_field_default "threadId" "" member
              in
              let backend =
                str_field_default "cliBackend" "mini" member
              in
              let member_name =
                str_field_default "name" "成员" member
              in
              let member_id =
                str_field_default "id" "" member
              in
              let set_delivery ~status ~thread_id ~error =
                ignore
                  (Web_panel.group_update_delivery
                     ~message_id ~member_id ~status
                     ~turn_id:
                       (if thread_id = "" then None
                        else Some thread_id)
                     ~error);
                notify_group_changed ()
              in
              (* member reply lands in the timeline and
                 settles this recipient's delivery:
                 completed on a real reply, failed with the
                 error text on dispatch/delivery failure *)
              let reply_to_group ~status ~error ~thread_id
                  text =
                if String.trim text <> "" then
                  ignore
                    (Web_panel.group_append_message
                       ~sender_type:"member"
                       ~sender_member_id:(str_field "id" member)
                       ~sender_name:member_name
                       ~thread_id:
                         (if thread_id = "" then None
                          else Some thread_id)
                       ~text);
                set_delivery ~status ~thread_id ~error
              in
              ignore
                (Thread.create
                   (fun () ->
                     set_delivery ~status:"running" ~thread_id
                       ~error:None;
                     if Web_panel.is_external_cli backend then
                       (* external member: real headless CLI run
                          (cxu-relay launcher when relay on);
                          result also lands in board/inbox via
                          the dispatch engine; not-installed /
                          failure is explicit in the timeline *)
                       match
                         Web_panel.dispatch_external
                           ?thread_id:
                             (if thread_id = "" then None
                              else Some thread_id)
                           ~backend
                           ~model:
                             (match str_field "model" member with
                              | Some model when model <> "" ->
                                  Some model
                              | _ -> None)
                           ~cwd:
                             (match str_field "cwd" member with
                              | Some dir when dir <> "" -> Some dir
                              | _ -> None)
                           ~prompt:("[指挥中心群聊] " ^ outgoing_text)
                           ~kind:"group" ()
                       with
                       | Error message ->
                           reply_to_group ~status:"failed"
                             ~error:(Some message) ~thread_id
                             (Printf.sprintf "[%s 派工失败] %s"
                                backend message)
                       | Ok (ext_thread_id, _dispatch_id) ->
                           let done_, reply =
                             Web_panel.wait_external ext_thread_id
                               1800
                           in
                           if done_ then
                             reply_to_group ~status:"completed"
                               ~error:None
                               ~thread_id:ext_thread_id reply
                           else
                             reply_to_group ~status:"failed"
                               ~error:
                                 (Some
                                    (if String.trim reply = ""
                                     then
                                       backend
                                       ^ " run did not complete"
                                     else reply))
                               ~thread_id:ext_thread_id reply
                     else if thread_id = "" then
                       reply_to_group ~status:"failed"
                         ~error:
                           (Some
                              (Printf.sprintf
                                 "成员 %s 没有 threadId"
                                 member_name))
                         ~thread_id
                         (Printf.sprintf
                            "[投递失败] 成员 %s 没有 threadId"
                            member_name)
                     else
                       match
                         call dispatch ~method_:"POST"
                           ~path:
                             ("/api/session/" ^ thread_id
                            ^ "/prompt")
                           ~body:
                             (obj
                                [ ( "text",
                                    s ("[指挥中心群聊] " ^ outgoing_text) );
                                  ("delivery", s "steer") ])
                           ()
                       with
                       | Error message ->
                           reply_to_group ~status:"failed"
                             ~error:(Some message) ~thread_id
                             ("[投递失败] " ^ message)
                       | Ok _ ->
                           let done_, reply =
                             wait_thread dispatch thread_id 1800
                           in
                           if done_ then
                             reply_to_group ~status:"completed"
                               ~error:None ~thread_id reply
                           else
                             reply_to_group ~status:"failed"
                               ~error:
                                 (Some
                                    "thread did not complete \
                                     within 1800s")
                               ~thread_id reply)
                   ()))
            targets
        end;
        Some (200, data (obj [ ("message", message) ]))
      end)
  | "POST", "/api/codex/setting-assistant/chat" ->
      Some (setting_assistant_chat dispatch body)
  | "GET", "/api/codex/relay-settings" ->
      Some
        ( 200,
          data
            (Json.Array (Web_backend.relay_settings_list ~trashed:false)) )
  | "GET", "/api/codex/relay-settings/trashed" ->
      Some
        ( 200,
          data
            (Json.Array (Web_backend.relay_settings_list ~trashed:true)) )
  | "POST", "/api/codex/relay-settings" -> (
      let json = ws_body body in
      let requested_id =
        match str_field "providerId" json with
        | Some id -> String.trim id
        | None -> String.trim (str_field_default "id" "" json)
      in
      if
        requested_id <> ""
        && Web_backend.find_provider requested_id <> None
      then
        Some
          ( 409,
            obj
              [ ( "error",
                  s ("Relay already exists: " ^ requested_id) ) ] )
      else
        match Web_backend.build_relay_provider ~body:json ~existing:None with
        | Error message -> Some (400, obj [ ("error", s message) ])
        | Ok provider -> (
            match
              Web_backend.save_provider ~provider
                ~api_key:(str_field "apiKey" json) ~merge_into:None
            with
            | Error message -> Some (400, obj [ ("error", s message) ])
            | Ok saved -> (
                match Web_backend.sync_relays () with
                | Error message ->
                    Some (400, obj [ ("error", s message) ])
                | Ok () ->
                    Some
                      (201, data (Web_backend.relay_settings_view saved)))))
  | ("GET" | "PUT"), path
    when starts_with "/api/codex/relay-settings/" path -> (
      let provider_id =
        String.sub path
          (String.length "/api/codex/relay-settings/")
          (String.length path
          - String.length "/api/codex/relay-settings/")
      in
      match Web_backend.find_provider provider_id with
      | None -> Some (404, obj [ ("error", s "Relay not found") ])
      | Some existing ->
          if method_ = "GET" then
            Some (200, data (Web_backend.relay_settings_view existing))
          else
            let json = ws_body body in
            let body_id = str_field_default "providerId" "" json in
            if body_id <> "" && body_id <> provider_id then
              Some
                ( 400,
                  obj
                    [ ("error", s "providerId cannot be changed") ] )
            else
              match
                Web_backend.build_relay_provider ~body:json
                  ~existing:(Some existing)
              with
              | Error message ->
                  Some (400, obj [ ("error", s message) ])
              | Ok provider -> (
                  match
                    Web_backend.save_provider ~provider
                      ~api_key:(str_field "apiKey" json) ~merge_into:None
                  with
                  | Error message ->
                      Some (400, obj [ ("error", s message) ])
                  | Ok saved -> (
                      match Web_backend.sync_relays () with
                      | Error message ->
                          Some (400, obj [ ("error", s message) ])
                      | Ok () ->
                          Some
                            ( 200,
                              data (Web_backend.relay_settings_view saved) ))))
  | "POST", "/api/provider/fetch-models" ->
      Some (Web_backend.relay_fetch_models (ws_body body))
  | "POST", ("/api/provider/test" | "/api/provider/test-chat") ->
      Some (Web_backend.relay_test (ws_body body))
  | "POST", "/api/provider/catalog/preview" ->
      Some (Web_backend.relay_catalog_preview (ws_body body))
  | "POST", "/api/provider/catalog/import" ->
      Some (Web_backend.relay_catalog_import (ws_body body))
  | "POST", "/api/codex/relay-settings/free-ollama/import" ->
      Some (Web_backend.free_ollama_import (ws_body body))
  | "POST", "/api/codex/relay-settings/omniroute-free/import" ->
      (* refreshes a stored omniroute-free relay or imports
         an explicit groups/upstream definition; with neither
         it answers an explicit 501 naming the missing
         upstream definition (never a fake import) *)
      Some (Web_backend.omniroute_import (ws_body body))
  | "POST", "/api/codex/relay-settings/d2api/import" ->
      Some (Web_backend.d2api_import (ws_body body))
  | "GET", "/api/provider/details" -> (
      match List.assoc_opt "providerId" query with
      | None | Some "" ->
          Some (400, obj [ ("error", s "providerId is required") ])
      | Some provider_id -> (
          match Web_backend.find_provider provider_id with
          | None -> Some (404, obj [ ("error", s "Relay not found") ])
          | Some provider ->
              (* original admin-only full ProviderConfig:
                 edit prefill + share export need the keys;
                 list projections stay masked *)
              Some
                (200, data (Web_backend.provider_details_json provider))))
  | "GET", "/api/profile/export" ->
      Some
        ( 200,
          Web_backend.export_bundle
            ~schema:"codex-react-ui.profile.v1"
            ~includes_secrets:false ~profile:true )
  | "GET", "/api/relay-config/export" ->
      Some
        ( 200,
          Web_backend.export_bundle
            ~schema:"codex-react-ui.relay-config.v1"
            ~includes_secrets:true ~profile:false )
  | "GET", "/api/relay-backup/export" ->
      Some
        ( 200,
          Web_backend.export_bundle
            ~schema:"codex-react-ui.relay-backup.v1"
            ~includes_secrets:true ~profile:false )
  | "POST",
      ("/api/profile/import" | "/api/relay-config/import"
      | "/api/relay-backup/import") -> (
      let schema, require_secrets =
        if path = "/api/profile/import" then
          ("codex-react-ui.profile.v1", false)
        else if path = "/api/relay-config/import" then
          ("codex-react-ui.relay-config.v1", true)
        else ("codex-react-ui.relay-backup.v1", true)
      in
      match
        Web_backend.import_bundle ~schema ~require_secrets body
      with
      | Error message -> Some (400, obj [ ("error", s message) ])
      | Ok result -> (
          match Web_backend.sync_relays () with
          | Error message -> Some (400, obj [ ("error", s message) ])
          | Ok () -> Some (200, result)))
  | "GET", path
    when starts_with "/api/gateway/" path
         || starts_with "/api/usage/" path
         || path = "/api/thread-usage"
         || path = "/api/project-usage" -> (
      let query_int name default =
        match List.assoc_opt name query with
        | Some text -> (
            match int_of_string_opt text with
            | Some value -> max 1 (min 366 value)
            | None -> default)
        | None -> default
      in
      let query_str name = List.assoc_opt name query in
      (* session-history usage records: same messages the
         TUI sidebar aggregates, price book applied per
         step (manual > OpenRouter > catalog cost) *)
      let session_records session_id =
        match
          call dispatch ~method_:"GET"
            ~path:("/api/session/" ^ session_id ^ "/message") ()
        with
        | Error _ -> []
        | Ok json ->
            let messages =
              match json with
              | Json.Array items -> items
              | _ -> (
                  match Json.find "data" json with
                  | Some (Json.Array items) -> items
                  | _ -> [])
            in
            let prices = Web_price.load_cached () in
            List.filter_map
              (fun message ->
                if str_field "type" message <> Some "assistant" then
                  None
                else
                  match Json.find "tokens" message with
                  | None -> None
                  | Some tokens ->
                      let num name json =
                        Option.value
                          (Option.bind (Json.find name json)
                             Json.as_float)
                          ~default:0.
                      in
                      let cache =
                        Option.value (Json.find "cache" tokens)
                          ~default:(obj [])
                      in
                      let input = num "input" tokens in
                      let output = num "output" tokens in
                      let reasoning = num "reasoning" tokens in
                      let cache_read = num "read" cache in
                      let cache_write = num "write" cache in
                      let model =
                        Option.value (Json.find "model" message)
                          ~default:(obj [])
                      in
                      let provider_id =
                        str_field_default "providerID" "" model
                      in
                      let model_id = str_field_default "id" "" model in
                      let key = provider_id ^ "/" ^ model_id in
                      let catalog_cost = num "cost" message in
                      (* priced only when the price book hits or
                         the catalog recorded a positive cost;
                         unpriced steps omit costUsd instead of
                         faking $0 (251 gateway caliber), and a
                         CNY price never renders as USD 0 *)
                      let currency, amount, breakdown =
                        match Web_price.find_for_model prices key with
                        | Some price ->
                            let a, b, c, d =
                              Web_price.step_cost_parts price ~input
                                ~output ~reasoning ~cache_read
                                ~cache_write
                            in
                            ( price.Web_price.currency,
                              a +. b +. c +. d,
                              Some (a, b, c, d) )
                        | None -> (Web_price.USD, catalog_cost, None)
                      in
                      let priced =
                        breakdown <> None || catalog_cost > 0.
                      in
                      let num_json value =
                        Json.Number (Printf.sprintf "%g" value)
                      in
                      let created =
                        match Json.find "time" message with
                        | Some time -> num "created" time
                        | None -> 0.
                      in
                      Some
                        ( created,
                          obj
                            ([ ("ownerId", s "admin");
                              ("threadId", s session_id);
                              ( "turnId",
                                s
                                  (match
                                     str_field "parentID" message
                                   with
                                   | Some parent when parent <> "" ->
                                       parent
                                   | _ ->
                                       str_field_default "id" ""
                                         message) );
                              ( "requestId",
                                s (str_field_default "id" "" message) );
                              ("source", s "session");
                              ("providerId", s provider_id);
                              ("model", s model_id);
                              ( "usage",
                                obj
                                  [ ( "inputTokens",
                                      Json.Number
                                        (Printf.sprintf "%g"
                                           (input +. cache_read
                                           +. cache_write)) );
                                    ( "cachedInputTokens",
                                      Json.Number
                                        (Printf.sprintf "%g" cache_read) );
                                    ( "cacheWriteInputTokens",
                                      Json.Number
                                        (Printf.sprintf "%g" cache_write) );
                                    ( "outputTokens",
                                      Json.Number
                                        (Printf.sprintf "%g"
                                           (output +. reasoning)) );
                                    ( "reasoningOutputTokens",
                                      Json.Number
                                        (Printf.sprintf "%g" reasoning) );
                                    ( "totalTokens",
                                      Json.Number
                                        (Printf.sprintf "%g"
                                           (input +. cache_read
                                           +. cache_write +. output
                                           +. reasoning)) ) ] );
                              ("priced", Json.Bool priced) ]
                            @ (if priced
                                 && currency = Web_price.USD
                               then
                                 [ ("costUsd", num_json amount) ]
                               else [])
                            @ (match breakdown with
                               | Some (a, b, c, d)
                                 when currency = Web_price.USD ->
                                   [ ( "costBreakdownUsd",
                                       obj
                                         [ ("input", num_json a);
                                           ("cachedInput", num_json b);
                                           ("cacheWrite", num_json c);
                                           ("output", num_json d) ] )
                                   ]
                               | _ -> [])
                            @ [ ( "cost",
                                  Json.Number
                                    (Printf.sprintf "%g" amount) );
                              ( "currency",
                                s (Web_price.currency_code currency) );
                              ( "createdAt",
                                Json.Number
                                  (Printf.sprintf "%g" created) );
                              ( "updatedAt",
                                Json.Number
                                  (Printf.sprintf "%g" created) ) ]) ))
              messages
      in
      let all_records () =
        match call dispatch ~method_:"GET" ~path:"/api/session" () with
        | Error _ -> []
        | Ok json ->
            let sessions =
              match json with
              | Json.Array items -> items
              | _ -> (
                  match Json.find "data" json with
                  | Some (Json.Array items) -> items
                  | _ -> [])
            in
            let prices = Web_price.load_cached () in
            let table =
              match !usage_records_cache with
              | Some (store, table) when store == prices -> table
              | _ ->
                  let table = Hashtbl.create 64 in
                  usage_records_cache := Some (prices, table);
                  table
            in
            sessions
            |> List.concat_map (fun session ->
                   match str_field "id" session with
                   | None -> []
                   | Some id -> (
                       let updated =
                         match Json.find "time" session with
                         | Some time ->
                             Option.bind
                               (Json.find "updated" time)
                               Json.as_float
                         | None -> None
                       in
                       match updated with
                       | Some stamp -> (
                           match Hashtbl.find_opt table id with
                           | Some (cached_stamp, records)
                             when cached_stamp = stamp ->
                               records
                           | _ ->
                               let records = session_records id in
                               Hashtbl.replace table id
                                 (stamp, records);
                               records)
                       | None -> session_records id))
            |> List.sort (fun (a, _) (b, _) -> compare a b)
      in

      (* Session Status aggregate (user 2027-01-01): turn /
         thread / project layers from the same session-history
         records the sidebar aggregates, detailed input /
         output / reasoning / cache read / cache write plus
         per-component cost. Unpriced steps are counted, never
         folded in as $0. *)
      let aggregate_records records =
        let get name json =
          Option.value
            (Option.bind (Json.find name json) Json.as_float)
            ~default:0.
        in
        let usage_field name record =
          match Json.find "usage" record with
          | Some usage -> get name usage
          | None -> 0.
        in
        let sum f =
          List.fold_left (fun acc (_, r) -> acc +. f r) 0. records
        in
        let turns =
          records
          |> List.filter_map (fun (_, r) -> str_field "turnId" r)
          |> List.sort_uniq compare
        in
        let priced_records =
          List.filter
            (fun (_, r) -> Json.find "costUsd" r <> None)
            records
        in
        let breakdown_sum name =
          sum (fun r ->
              match Json.find "costBreakdownUsd" r with
              | Some b -> get name b
              | None -> 0.)
        in
        let has_breakdown =
          List.exists
            (fun (_, r) -> Json.find "costBreakdownUsd" r <> None)
            records
        in
        let num_json value = Json.Number (Printf.sprintf "%g" value) in
        obj
          ([ ( "totalTokens",
               num_json (sum (usage_field "totalTokens")) );
             ("inputTokens", num_json (sum (usage_field "inputTokens")));
             ( "cachedInputTokens",
               num_json (sum (usage_field "cachedInputTokens")) );
             ( "cacheWriteInputTokens",
               num_json (sum (usage_field "cacheWriteInputTokens")) );
             ("outputTokens", num_json (sum (usage_field "outputTokens")));
             ( "reasoningOutputTokens",
               num_json (sum (usage_field "reasoningOutputTokens")) );
             ("steps", num_json (float_of_int (List.length records)));
             ("turns", num_json (float_of_int (List.length turns)));
             ( "unpricedCount",
               num_json
                 (float_of_int
                    (List.length records
                    - List.length priced_records)) ) ]
          @ (if priced_records = [] then []
             else
               [ ( "estimatedCostUsd",
                   num_json (sum (fun r -> get "costUsd" r)) ) ])
          @
          if has_breakdown then
            [ ( "costBreakdownUsd",
                obj
                  [ ("input", num_json (breakdown_sum "input"));
                    ( "cachedInput",
                      num_json (breakdown_sum "cachedInput") );
                    ( "cacheWrite",
                      num_json (breakdown_sum "cacheWrite") );
                    ("output", num_json (breakdown_sum "output")) ] )
            ]
          else [])
      in
      let project_usage_json thread_id =
        let sessions =
          match call dispatch ~method_:"GET" ~path:"/api/session" () with
          | Error _ -> []
          | Ok json -> (
              match json with
              | Json.Array items -> items
              | _ -> (
                  match Json.find "data" json with
                  | Some (Json.Array items) -> items
                  | _ -> []))
        in
        let project_key session =
          match str_field "projectID" session with
          | Some key when key <> "" -> key
          | _ -> (
              match Json.find "location" session with
              | Some location ->
                  str_field_default "directory" "" location
              | None -> str_field_default "directory" "" session)
        in
        let mine =
          List.find_opt
            (fun s -> str_field "id" s = Some thread_id)
            sessions
        in
        let key = Option.map project_key mine in
        let project_ids =
          sessions
          |> List.filter (fun s ->
                 match key with
                 | Some k -> project_key s = k
                 | None -> str_field "id" s = Some thread_id)
          |> List.filter_map (fun s -> str_field "id" s)
        in
        let project_ids =
          if List.mem thread_id project_ids then project_ids
          else thread_id :: project_ids
        in
        let records_by_thread =
          List.map
            (fun id -> (id, session_records id))
            project_ids
        in
        let thread_records =
          Option.value
            (List.assoc_opt thread_id records_by_thread)
            ~default:[]
        in
        let last_turn_records =
          match List.rev thread_records with
          | [] -> []
          | (_, last) :: _ ->
              let turn = str_field "turnId" last in
              List.filter
                (fun (_, r) -> str_field "turnId" r = turn)
                thread_records
        in
        obj
          [ ("threadId", s thread_id);
            ("projectThreads", Json.Number (string_of_int (List.length project_ids)));
            ( "project",
              aggregate_records
                (List.concat_map snd records_by_thread) );
            ("thread", aggregate_records thread_records);
            ( "lastTurn",
              if last_turn_records = [] then Json.Null
              else aggregate_records last_turn_records ) ]
      in
      match path with
      | "/api/gateway/overview" ->
          Some
            (200, data (Web_backend.gateway_overview ~days:(query_int "days" 30)))
      | "/api/gateway/by" ->
          Some
            ( 200,
              data
                (Json.Array
                   (Web_backend.gateway_by
                      ~dimension:
                        (Option.value (query_str "dimension")
                           ~default:"provider")
                      ~days:(query_int "days" 30)
                      ~limit:(query_int "limit" 10))) )
      | "/api/gateway/by-status" ->
          Some
            ( 200,
              data
                (Json.Array
                   (Web_backend.gateway_by_status
                      ~days:(query_int "days" 30)
                      ~limit:(query_int "limit" 20))) )
      | "/api/gateway/health" ->
          Some
            ( 200,
              data
                (Json.Array
                   (Web_backend.gateway_health ~days:(query_int "days" 7)
                      ~limit:(query_int "limit" 50))) )
      | "/api/gateway/performance" ->
          Some
            ( 200,
              data
                (Json.Array
                   (Web_backend.gateway_performance
                      ~dimension:
                        (Option.value (query_str "dimension")
                           ~default:"model")
                      ~days:(query_int "days" 30)
                      ~limit:(query_int "limit" 5))) )
      | "/api/gateway/requests" ->
          Some
            ( 200,
              data
                (Web_backend.gateway_requests
                   ~limit:(query_int "limit" 50)
                   ~offset:
                     (match query_str "cursor" with
                      | Some text ->
                          Option.value (int_of_string_opt text)
                            ~default:0
                      | None -> 0)
                   ~provider_id:(query_str "providerId")
                   ~group_id:(query_str "groupId")
                   ~model:(query_str "model")
                   ~ok:
                     (match query_str "ok" with
                      | Some "true" -> Some true
                      | Some "false" -> Some false
                      | _ -> None)
                   ~status:(query_str "status")) )
      | "/api/gateway/tokens/summary" ->
          Some (200, data (Web_backend.gateway_tokens_summary ()))
      | "/api/gateway/tokens/daily" ->
          Some
            ( 200,
              data
                (Json.Array
                   (Web_backend.gateway_tokens_daily
                      ~days:(query_int "days" 30))) )
      | "/api/gateway/tokens/by" ->
          Some
            ( 200,
              data
                (Json.Array
                   (Web_backend.gateway_tokens_by
                      ~dimension:
                        (Option.value (query_str "dimension")
                           ~default:"provider")
                      ~days:(query_int "days" 30)
                      ~limit:(query_int "limit" 10))) )
      | "/api/gateway/analytics" ->
          let parse_day text end_of_day =
            match text with
            | Some text when String.length text = 10 -> (
                match
                  ( int_of_string_opt (String.sub text 0 4),
                    int_of_string_opt (String.sub text 5 2),
                    int_of_string_opt (String.sub text 8 2) )
                with
                | Some year, Some month, Some day ->
                    let tm =
                      { Unix.tm_sec = (if end_of_day then 59 else 0);
                        tm_min = (if end_of_day then 59 else 0);
                        tm_hour = (if end_of_day then 23 else 0);
                        tm_mday = day; tm_mon = month - 1;
                        tm_year = year - 1900; tm_wday = 0; tm_yday = 0;
                        tm_isdst = false }
                    in
                    fst (Unix.mktime tm) *. 1000.
                    +. if end_of_day then 999. else 0.
                | _ -> Unix.gettimeofday () *. 1000.)
            | _ -> Unix.gettimeofday () *. 1000.
          in
          let now_ms = Unix.gettimeofday () *. 1000. in
          let end_ms =
            match query_str "endDate" with
            | Some _ as text -> parse_day text true
            | None -> now_ms
          in
          let start_ms =
            match query_str "startDate" with
            | Some _ as text -> parse_day text false
            | None -> now_ms -. (29. *. 86_400_000.)
          in
          Some
            ( 200,
              data
                (Web_backend.gateway_analytics
                   ~mode:
                     (Option.value (query_str "mode")
                        ~default:"overview")
                   ~dimension:
                     (Option.value (query_str "dimension")
                        ~default:"provider")
                   ~start_ms ~end_ms
                   ~provider_id:(query_str "providerId")
                   ~group_id:(query_str "groupId")
                   ~model:(query_str "model")
                   ~limit:(query_int "limit" 10)) )
      | "/api/thread-usage" -> (
          match query_str "threadId" with
          | None | Some "" ->
              Some (400, obj [ ("error", s "threadId is required") ])
          | Some thread_id ->
              Some
                ( 200,
                  data
                    (Json.Array
                       (List.map snd (session_records thread_id))) ))
      | "/api/project-usage" -> (
          match query_str "threadId" with
          | None | Some "" ->
              Some (400, obj [ ("error", s "threadId is required") ])
          | Some thread_id ->
              Some (200, data (project_usage_json thread_id)))
      | "/api/usage/summary" ->
          let days = query_int "days" 7 in
          let records = all_records () in
          let cutoff =
            Unix.gettimeofday () *. 1000.
            -. (float_of_int days *. 86_400_000.)
          in
          let window =
            List.filter (fun (at, _) -> at >= cutoff) records
          in
          let debit_of record =
            Option.value
              (Option.bind (Json.find "costUsd" record) Json.as_float)
              ~default:0.
          in
          let total_debit =
            List.fold_left
              (fun acc (_, record) -> acc +. debit_of record)
              0. window
          in
          let today_start = Web_backend.day_start_ms 0 in
          let today_debit =
            List.fold_left
              (fun acc (at, record) ->
                if at >= today_start then acc +. debit_of record
                else acc)
              0. window
          in
          let daily =
            List.init days (fun index ->
                let offset = days - 1 - index in
                let start = Web_backend.day_start_ms offset in
                let stop = Web_backend.day_start_ms (offset - 1) in
                let debit =
                  List.fold_left
                    (fun acc (at, record) ->
                      if at >= start && at < stop then
                        acc +. debit_of record
                      else acc)
                    0. records
                in
                obj
                  [ ("date", s (Web_backend.date_of_ms start));
                    ("debit", Json.Number (Printf.sprintf "%g" debit));
                    ("credit", Json.Number "0") ])
          in
          let by_operation =
            let table = Hashtbl.create 8 in
            List.iter
              (fun (_, record) ->
                let operation =
                  str_field_default "model" "unknown" record
                in
                let count, total =
                  Option.value (Hashtbl.find_opt table operation)
                    ~default:(0, 0.)
                in
                Hashtbl.replace table operation
                  (count + 1, total +. debit_of record))
              window;
            Hashtbl.fold
              (fun operation (count, total) acc ->
                obj
                  [ ("operation", s operation);
                    ("count", Json.Number (string_of_int count));
                    ("total", Json.Number (Printf.sprintf "%g" total)) ]
                :: acc)
              table []
          in
          Some
            ( 200,
              data
                (obj
                   [ ("balance", Json.Null);
                     ( "totalDebit",
                       Json.Number (Printf.sprintf "%g" total_debit) );
                     ("totalCredit", Json.Number "0");
                     ( "turnCount",
                       Json.Number (string_of_int (List.length window)) );
                     ( "todayDebit",
                       Json.Number (Printf.sprintf "%g" today_debit) );
                     ("daily", Json.Array daily);
                     ("byOperation", Json.Array by_operation);
                     ("topUsers", Json.Array []) ]) )
      | "/api/usage/ledger" ->
          let limit = query_int "limit" 80 in
          let records = List.rev (all_records ()) in
          Some
            ( 200,
              data
                (Json.Array
                   (records
                   |> List.filteri (fun index _ -> index < limit)
                   |> List.map (fun (at, record) ->
                          obj
                            [ ( "id",
                                s (str_field_default "requestId" "" record) );
                              ("userId", s "admin");
                              ("operation", s "model");
                              ( "amount",
                                Json.Number
                                  (Printf.sprintf "%g"
                                     (-.
                                       Option.value
                                         (Option.bind
                                            (Json.find "costUsd" record)
                                            Json.as_float)
                                         ~default:0.)) );
                              ( "model",
                                s (str_field_default "model" "" record) );
                              ( "createdAt",
                                Json.Number (Printf.sprintf "%g" at) ) ]))) )
      | _ -> Some (404, obj [ ("error", s "unknown stats route") ]))
  | "POST", "/api/gateway/reset" ->
      let json = ws_body body in
      if str_field "confirm" json <> Some "RESET" then
        Some (400, obj [ ("error", s "confirm RESET is required") ])
      else Some (200, data (Web_backend.gateway_reset ()))
  | "GET", _ ->
      (* panel stubs: empty shapes, never 500 (docs list) *)
      Some (200, data (Json.Array []))
  | _ -> None

(* --- ococ event -> cxu notification translation --- *)

let turn_id_for state session_id =
  match Hashtbl.find_opt state.turns session_id with
  | Some turn_id -> turn_id
  | None ->
      let turn_id =
        Printf.sprintf "turn-%s-%.0f" session_id (now_s () *. 1000.)
      in
      Hashtbl.replace state.turns session_id turn_id;
      turn_id

let accumulate state item_id delta =
  let buffer =
    match Hashtbl.find_opt state.item_text item_id with
    | Some buffer -> buffer
    | None ->
        let buffer = Buffer.create 256 in
        Hashtbl.replace state.item_text item_id buffer;
        buffer
  in
  Buffer.add_string buffer delta;
  Buffer.contents buffer

let take_accumulated state item_id fallback =
  match Hashtbl.find_opt state.item_text item_id with
  | Some buffer ->
      Hashtbl.remove state.item_text item_id;
      let text = Buffer.contents buffer in
      (* the ended event carries the full text; deltas are
         only a fallback when it does not *)
      if fallback <> "" then fallback else text
  | None -> fallback

(* Returns envelope objects to send. Unknown event types
   are dropped (the front-end reducer ignores them too). *)
let translate_event state event =
  let type_ = str_field_default "type" "" event in
  let data =
    Option.value (Json.find "data" event) ~default:(obj [])
  in
  let session_id = str_field_default "sessionID" "" data in
  if session_id = "" then []
  else
    let turn_id () = turn_id_for state session_id in
    let base_params extra =
      obj
        ([ ("threadId", s session_id) ] @ extra)
    in
    match type_ with
    | "session.execution.started" ->
        [ notification "turn/started"
            (base_params
               [ ( "turn",
                   obj
                     [ ("id", s (turn_id ()));
                       ("threadId", s session_id);
                       ("status", s "inProgress");
                       ("startedAt", num (now_s ())) ] ) ]) ]
    | "session.execution.succeeded" ->
        let id = turn_id () in
        Hashtbl.remove state.turns session_id;
        [ notification "turn/completed"
            (base_params
               [ ( "turn",
                   obj
                     [ ("id", s id);
                       ("threadId", s session_id);
                       ("status", s "completed");
                       ("completedAt", num (now_s ())) ] ) ]) ]
    | "session.execution.failed" ->
        let id = turn_id () in
        Hashtbl.remove state.turns session_id;
        let message =
          match Json.find "error" data with
          | Some error ->
              str_field_default "message" "turn failed" error
          | None -> "turn failed"
        in
        [ notification "error"
            (base_params
               [ ("turnId", s id);
                 ( "error",
                   obj [ ("message", s message) ] );
                 ("willRetry", Json.Bool false) ]);
          notification "turn/completed"
            (base_params
               [ ( "turn",
                   obj
                     [ ("id", s id);
                       ("threadId", s session_id);
                       ("status", s "failed");
                       ("completedAt", num (now_s ()));
                       ( "error",
                         obj [ ("message", s message) ] ) ] ) ]) ]
    | "session.execution.interrupted" ->
        let id = turn_id () in
        Hashtbl.remove state.turns session_id;
        [ notification "turn/interrupted"
            (base_params
               [ ( "turn",
                   obj
                     [ ("id", s id);
                       ("threadId", s session_id);
                       ("status", s "interrupted");
                       ("completedAt", num (now_s ())) ] ) ]) ]
    | "session.text.started" | "session.text.delta"
    | "session.text.ended" | "session.reasoning.started"
    | "session.reasoning.delta" | "session.reasoning.ended" ->
        let reasoning =
          starts_with "session.reasoning" type_
        in
        let message_id =
          str_field_default "assistantMessageID" "" data
        in
        let ordinal =
          match Json.find "ordinal" data with
          | Some value -> (
              match Json.as_int value with
              | Some n -> n
              | None -> 0)
          | None -> 0
        in
        let item_id =
          Printf.sprintf "%s:%s:%d" message_id
            (if reasoning then "reasoning" else "text")
            ordinal
        in
        let item_type =
          if reasoning then "reasoning" else "agentMessage"
        in
        if ends_with_suffix type_ ".started" then
          [ notification "item/started"
              (base_params
                 [ ("turnId", s (turn_id ()));
                   ( "item",
                     obj
                       [ ("id", s item_id);
                         ("type", s item_type);
                         ("status", s "inProgress");
                         ("text", s "") ] ) ]) ]
        else if ends_with_suffix type_ ".delta" then
          let delta = str_field_default "delta" "" data in
          ignore (accumulate state item_id delta);
          [ notification
              (if reasoning then
                 "item/reasoning/summaryTextDelta"
               else "item/agentMessage/delta")
              (base_params
                 [ ("turnId", s (turn_id ()));
                   ("itemId", s item_id);
                   ("delta", s delta) ]) ]
        else
          let text =
            take_accumulated state item_id
              (str_field_default "text" "" data)
          in
          [ notification "item/completed"
              (base_params
                 [ ("turnId", s (turn_id ()));
                   ( "item",
                     obj
                       [ ("id", s item_id);
                         ("type", s item_type);
                         ("status", s "completed");
                         ("text", s text) ] ) ]) ]
    | "session.tool.input.started" | "session.tool.called"
    | "session.tool.progress" | "session.tool.success"
    | "session.tool.failed" ->
        let item_id = str_field_default "id" "" data in
        (* only input.started carries the tool name; called /
           success / failed must reuse it or todowrite and
           subagent degrade to a generic "tool" card *)
        let name =
          match str_field "name" data with
          | Some name ->
              Hashtbl.replace state.tool_names item_id name;
              name
          | None -> (
              match Hashtbl.find_opt state.tool_names item_id with
              | Some name -> name
              | None -> "tool")
        in
        let item_type = tool_item_type name in
        let special_item ~status ~input ~metadata ~output =
          obj
            ([ ("id", s item_id);
               ("type", s item_type);
               ("status", s status);
               ("tool", s name);
               ("name", s name) ]
            @ (match item_type with
               | "plan" ->
                   let plan, text = plan_fields input in
                   [ ("plan", plan); ("text", s text) ]
               | "collabAgentToolCall" ->
                   collab_fields ~thread_id:session_id ~status
                     ~input ~metadata ~output
               | _ -> [])
            @ opt_field "arguments" input
            @ (match Option.bind input (str_field "command") with
               | Some command -> [ ("command", s command) ]
               | None -> [])
            @ (if output <> "" then
                 [ ("output", s output);
                   ("aggregatedOutput", s output) ]
               else []))
        in
        let plan_updated input =
          let plan, _ = plan_fields input in
          notification "turn/plan/updated"
            (base_params
               [ ("turnId", s (turn_id ())); ("plan", plan) ])
        in
        if type_ = "session.tool.input.started" then
          (* plan/collab cards need the called input (todo
             list / brief); emitting an empty card first
             would flash a blank plan / agent row *)
          if item_type = "plan" || item_type = "collabAgentToolCall"
          then []
          else
            [ notification "item/started"
                (base_params
                   [ ("turnId", s (turn_id ()));
                     ( "item",
                       special_item ~status:"inProgress" ~input:None
                         ~metadata:None ~output:"" ) ]) ]
        else if type_ = "session.tool.called" then
          let input = Json.find "input" data in
          (match input with
           | Some input ->
               Hashtbl.replace state.tool_inputs item_id input
           | None -> ());
          [ notification "item/started"
              (base_params
                 [ ("turnId", s (turn_id ()));
                   ( "item",
                     special_item ~status:"inProgress" ~input
                       ~metadata:None ~output:"" ) ]) ]
          @ (if item_type = "plan" then [ plan_updated input ]
             else [])
        else if type_ = "session.tool.progress" then
          (* subagent progress carries metadata.sessionID:
             refresh the collab card so the child thread is
             openable while it runs *)
          let metadata = Json.find "metadata" data in
          if item_type = "collabAgentToolCall" then
            [ notification "item/started"
                (base_params
                   [ ("turnId", s (turn_id ()));
                     ( "item",
                       special_item ~status:"inProgress"
                         ~input:
                           (Hashtbl.find_opt state.tool_inputs
                              item_id)
                         ~metadata ~output:"" ) ]) ]
          else []
        else
          let failed = type_ = "session.tool.failed" in
          let status = if failed then "failed" else "completed" in
          let output =
            tool_output_text (Json.find "content" data)
          in
          let input = Hashtbl.find_opt state.tool_inputs item_id in
          let metadata = Json.find "metadata" data in
          Hashtbl.remove state.tool_names item_id;
          Hashtbl.remove state.tool_inputs item_id;
          [ notification "item/completed"
              (base_params
                 [ ("turnId", s (turn_id ()));
                   ( "item",
                     match
                       special_item ~status ~input ~metadata
                         ~output
                     with
                     | Json.Object fields ->
                         obj
                           (fields
                           @ (match Json.find "error" data with
                              | Some error ->
                                  [ ( "error",
                                      obj
                                        [ ( "message",
                                            s
                                              (str_field_default
                                                 "message"
                                                 "tool failed"
                                                 error) ) ] ) ]
                              | None -> []))
                     | other -> other ) ]) ]
          @ (if item_type = "plan" && not failed then
               [ plan_updated input ]
             else [])
    | "permission.asked" ->
        (* Project the ococ ask onto the cxu approval card:
           a codex.serverRequest the front-end renders as
           Allow / Allow session / Decline / Cancel
           (PendingServerRequestsPanel). Shell asks are
           command approvals, edit asks file-change
           approvals, everything else a command approval
           naming the action, because the permissions
           method's decline and accept-turn replies are
           indistinguishable ({permissions:{},scope:"turn"}).
           The request id is the ococ permission id, so the
           serverResponse maps straight back onto the reply
           route. *)
        let request_id = str_field_default "id" "" data in
        if request_id = "" then []
        else begin
          Hashtbl.replace state.pending_permissions request_id
            session_id;
          let action = str_field_default "action" "" data in
          let resources =
            match Json.find "resources" data with
            | Some (Json.Array items) ->
                List.filter_map Json.as_string items
            | _ -> []
          in
          let method_ =
            match action with
            | "edit" | "write" | "apply_patch" | "patch" ->
                "item/fileChange/requestApproval"
            | _ -> "item/commandExecution/requestApproval"
          in
          let command =
            match (action, resources) with
            | ("shell" | "bash"), _ :: _ ->
                String.concat " " resources
            | _, [] -> action
            | _, _ -> action ^ ": " ^ String.concat ", " resources
          in
          [ obj
              [ ("type", s "codex.serverRequest");
                ( "message",
                  obj
                    [ ("id", s request_id);
                      ("method", s method_);
                      ( "params",
                        obj
                          ([ ("threadId", s session_id);
                             ("turnId", s (turn_id ()));
                             ("itemId", s request_id);
                             ("command", s command);
                             ("action", s action);
                             ( "resources",
                               Json.Array
                                 (List.map s resources) ) ]
                          @ opt_str "reason"
                              (str_field "message" data)
                          @ opt_field "source"
                              (Json.find "source" data)) ) ] ) ]
          ]
        end
    | "permission.replied" ->
        (* settled elsewhere (TUI, another tab, timeout):
           clear the card everywhere *)
        let request_id =
          str_field_default "requestID" "" data
        in
        Hashtbl.remove state.pending_permissions request_id;
        [ notification "serverRequest/resolved"
            (base_params [ ("requestId", s request_id) ]) ]
    | "session.created" ->
        (* child (subagent) sessions announce their parent
           and agent so the front-end nests them under the
           collab card instead of the main history *)
        [ notification "thread/started"
            (obj
               [ ( "thread",
                   obj
                     ([ ("id", s session_id);
                        ("status", s "idle");
                        ("historyMode", s "legacy");
                        ("cliBackend", s "mini") ]
                     @ opt_str "parentThreadId"
                         (str_field "parentID" data)
                     @ opt_str "agentNickname"
                         (str_field "agent" data)
                     @ opt_str "agentRole"
                         (str_field "agent" data)
                     @ opt_str "preview" (str_field "title" data)
                     @ opt_str "name" (str_field "title" data)) ) ]) ]
    | "session.renamed" ->
        [ notification "thread/name/updated"
            (base_params
               [ ( "name",
                   s (str_field_default "title" "" data) ) ]) ]
    | "session.archived" ->
        [ notification "thread/archived" (base_params []) ]
    | "session.deleted" ->
        [ notification "thread/deleted" (base_params []) ]
    | "session.usage.updated" ->
        [ notification "thread/tokenUsage/updated"
            (base_params
               [ ( "tokenUsage",
                   obj
                     (opt_field "tokens" (Json.find "tokens" data)
                     @ opt_field "cost" (Json.find "cost" data)) )
               ]) ]
    | "session.compaction.started" ->
        [ notification "item/started"
            (base_params
               [ ("turnId", s (turn_id ()));
                 ( "item",
                   obj
                     [ ("id", s ("compaction-" ^ session_id));
                       ("type", s "contextCompaction");
                       ("status", s "inProgress") ] ) ]) ]
    | "session.compaction.ended" ->
        [ notification "item/completed"
            (base_params
               [ ("turnId", s (turn_id ()));
                 ( "item",
                   obj
                     [ ("id", s ("compaction-" ^ session_id));
                       ("type", s "contextCompaction");
                       ("status", s "completed") ] ) ]) ]
    | "session.retry.scheduled" ->
        [ notification "error"
            (base_params
               [ ("turnId", s (turn_id ()));
                 ( "error",
                   obj
                     [ ("message", s "retrying after upstream error") ]
                 );
                 ("willRetry", Json.Bool true) ]) ]
    | _ -> []

(* --- WS envelope --- *)

let engine_status_envelope () =
  obj
    [ ("type", s "engine.status");
      ( "status",
        obj [ ("phase", s "ready"); ("transport", s "ococ") ] ) ]

(* Handle one client envelope; [send] queues one envelope
   object back. RPC errors are rpc.error, never a dropped
   connection. *)
let handle_ws_message dispatch state ~send text =
  state.send_envelope <- Some send;
  ws_register state send;
  match Json.parse text with
  | Error _ ->
      send
        (obj
           [ ("type", s "server.error");
             ("error", obj [ ("message", s "invalid JSON envelope") ]) ])
  | Ok envelope -> (
      match str_field "type" envelope with
      | Some "rpc" ->
          let id =
            Option.value (Json.find "id" envelope) ~default:Json.Null
          in
          let method_ = str_field_default "method" "" envelope in
          let params =
            Option.value (Json.find "params" envelope)
              ~default:(obj [])
          in
          (match rpc dispatch state ~method_ ~params with
           | Ok result ->
               (* notifications minted during the RPC go out
                  before the result, the original back-end's
                  emit order (turn/started, userMessage echo,
                  then the turn/start reply) *)
               let pending = state.pending_notifications in
               state.pending_notifications <- [];
               List.iter send pending;
               send
                 (obj
                    [ ("type", s "rpc.result");
                      ("id", id);
                      ("result", result) ]);
               let post = state.post_notifications in
               state.post_notifications <- [];
               (* let the front-end register the turn from
                  the result first; a turn/completed that
                  lands before that is dropped and the
                  composer stays Running forever *)
               if post <> [] then Thread.delay 0.3;
               List.iter send post;
               if method_ = "thread/start" then
                 (match Json.find "thread" result with
                  | Some thread ->
                      send
                        (notification "thread/started"
                           (obj [ ("thread", thread) ]))
                  | None -> ())
           | Error message ->
               state.pending_notifications <- [];
               state.post_notifications <- [];
               send
                 (obj
                    [ ("type", s "rpc.error");
                      ("id", id);
                      ( "error",
                        obj
                          [ ("code", Json.Number "-32000");
                            ("message", s message) ] ) ]))
      | Some "thread.watch" -> (
          match str_field "threadId" envelope with
          | Some thread_id ->
              Hashtbl.replace state.watched thread_id ()
          | None -> ())
      | Some "thread.unwatch" -> (
          match str_field "threadId" envelope with
          | Some thread_id -> Hashtbl.remove state.watched thread_id
          | None -> ())
      | Some
          ( "provider.save" | "provider.delete" | "provider.trash"
          | "provider.restore" as kind ) ->
          let id =
            Option.value (Json.find "id" envelope) ~default:Json.Null
          in
          let fail message =
            send
              (obj
                 [ ("type", s "server.error"); ("id", id);
                   ("message", s message) ])
          in
          let synced reply =
            match Web_backend.sync_relays () with
            | Ok () -> send reply
            | Error message -> fail message
          in
          (match kind with
           | "provider.save" -> (
               let provider =
                 Option.value (Json.find "provider" envelope)
                   ~default:(obj [])
               in
               match
                 Web_backend.save_provider ~provider
                   ~api_key:(str_field "apiKey" envelope)
                   ~merge_into:(str_field "mergeIntoProviderId" envelope)
               with
               | Error message -> fail message
               | Ok saved ->
                   synced
                     (obj
                        [ ("type", s "provider.saved"); ("id", id);
                          ( "provider",
                            Web_backend.project_provider_public saved ) ]))
           | "provider.delete" -> (
               let provider_id =
                 str_field_default "providerId" "" envelope
               in
               match Web_backend.delete_provider provider_id with
               | Error message -> fail message
               | Ok () ->
                   synced
                     (obj
                        [ ("type", s "provider.deleted"); ("id", id);
                          ("providerId", s provider_id) ]))
           | "provider.trash" -> (
               let provider_id =
                 str_field_default "providerId" "" envelope
               in
               match Web_backend.trash_provider provider_id with
               | Error message -> fail message
               | Ok _ ->
                   synced
                     (obj
                        [ ("type", s "provider.trashed"); ("id", id);
                          ("providerId", s provider_id) ]))
           | _ -> (
               let provider_id =
                 str_field_default "providerId" "" envelope
               in
               match Web_backend.restore_provider provider_id with
               | Error message -> fail message
               | Ok restored ->
                   synced
                     (obj
                        [ ("type", s "provider.restored"); ("id", id);
                          ( "provider",
                            Web_backend.project_provider_public restored ) ])))
      | Some "provider.activate" ->
          let id =
            Option.value (Json.find "id" envelope) ~default:Json.Null
          in
          let provider_id =
            str_field_default "providerId" "" envelope
          in
          send
            (obj
               [ ("type", s "provider.activated");
                 ("id", id);
                 ( "activation",
                   obj
                     ([ ("providerId", s provider_id);
                        ("modelProvider", s provider_id);
                        ("restartedAt", num (now_s ())) ]
                     @ opt_str "model"
                         (str_field "model" envelope)
                     @ opt_str "groupId"
                         (str_field "groupId" envelope)) ) ])
      | Some "heartbeat.ping" ->
          send
            (obj
               [ ("type", s "heartbeat.pong");
                 ( "id",
                   Option.value (Json.find "id" envelope)
                     ~default:Json.Null );
                 ( "sentAt",
                   Option.value (Json.find "sentAt" envelope)
                     ~default:Json.Null );
                 ("receivedAt", num (now_s () *. 1000.)) ])
      | Some "heartbeat.pong" -> ()
      | Some "serverResponse" ->
          (* approval card answer: dispatch the ococ
             permission reply; the permission.replied event
             then clears the card on every connection.
             Unknown ids (already settled) drop quietly. *)
          ignore (handle_server_response dispatch state envelope)
      | Some other ->
          send
            (obj
               [ ("type", s "server.error");
                 ( "id",
                   Option.value (Json.find "id" envelope)
                     ~default:Json.Null );
                 ("message", s ("unsupported envelope type: " ^ other));
                 ( "error",
                   obj
                     [ ( "message",
                         s ("unsupported envelope type: " ^ other) )
                     ] ) ])
      | None ->
          send
            (obj
               [ ("type", s "server.error");
                 ( "error",
                   obj [ ("message", s "envelope type is required") ] )
               ]))

let heartbeat_envelope state =
  state.heartbeat_seq <- state.heartbeat_seq + 1;
  obj
    [ ("type", s "heartbeat.ping");
      ("id", Json.Number (string_of_int state.heartbeat_seq));
      ("sentAt", num (now_s () *. 1000.)) ]

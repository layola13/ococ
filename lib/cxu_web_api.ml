(* cxu front-end adapter (stage 2, user 2026-12-30): the
   copied cxu web front-end (plugins/cxu/web) speaks root
   paths (/api/session, /api/providers, /ws envelope RPC)
   that are not opencode's protocol. This module is the
   translation layer only: HTTP boot surface + WS envelope
   RPC + ococ event -> cxu notification projection, all
   backed by ococ's own handlers through [dispatch] (the
   caller supplies it; this module never opens HTTP to
   itself and never touches the system prompt --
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

let str_field name json =
  match Json.find name json with
  | Some (Json.String value) -> Some value
  | _ -> None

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
  match Cxu_web.token () with
  | None -> false
  | Some expected ->
      let matches candidate =
        Server_auth.ct_equal candidate expected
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

(* --- thread projection --- *)

let ms_to_s json =
  match json with
  | Some (Json.Number text) -> (
      match float_of_string_opt text with
      | Some ms -> Some (num (ms /. 1000.))
      | None -> None)
  | _ -> None

let thread_of_session ?cli_backend session =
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
  let model, model_provider =
    match Json.find "model" session with
    | Some model ->
        (str_field "id" model, str_field "providerID" model)
    | None -> (None, None)
  in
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
    @ opt_str "cliBackend" cli_backend
    @ opt_str "parentThreadId" (str_field "parentID" session))

(* --- model resolution --- *)

(* Relay group -> ococ provider entry id, mirroring the cxu
   plugin sync naming (cxu_common.entry_id): length-prefixed
   so provider/group splits cannot collide. *)
let relay_entry_id provider_id group_id =
  Printf.sprintf "cxu-%d-%s-%s" (String.length provider_id)
    provider_id group_id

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
      Some (ref_of (relay_entry_id provider group) model_id)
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

let tool_item_type name =
  match name with
  | "bash" | "shell" -> "commandExecution"
  | "edit" | "write" | "apply_patch" | "patch" -> "fileChange"
  | _ -> "toolCall"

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

let item_of_content ~message_id ~index content =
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
      Some
        (obj
           ([ ("id", s (str_field_default "id" fallback_id content));
              ("type", s (tool_item_type name));
              ("status", s status);
              ("tool", s name);
              ("name", s name) ]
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
   messages' content items belong to it. Turn id is the
   user message id, the same id turn/start returns, so
   live notifications and history agree. *)
let turns_of_messages messages =
  let turns = ref [] in
  let current = ref None in
  let flush () =
    match !current with
    | Some (id, started, items) ->
        turns :=
          obj
            ([ ("id", s id); ("status", s "completed");
               ("items", Json.Array (List.rev items)) ]
            @ opt_field "startedAt" started)
          :: !turns;
        current := None
    | None -> ()
  in
  List.iter
    (fun message ->
      let id = str_field_default "id" "" message in
      let created =
        match Json.find "time" message with
        | Some time -> ms_to_s (Json.find "created" time)
        | None -> None
      in
      match str_field "type" message with
      | Some "user" ->
          flush ();
          let item =
            obj
              [ ("id", s id);
                ("type", s "userMessage");
                ("status", s "completed");
                ("text", s (str_field_default "text" "" message));
                ( "content",
                  Json.Array
                    [ obj
                        [ ("type", s "text");
                          ( "text",
                            s (str_field_default "text" "" message) )
                        ] ] ) ]
          in
          current := Some (id, created, [ item ])
      | Some "assistant" ->
          let items =
            match Json.find "content" message with
            | Some (Json.Array contents) ->
                List.filter_map
                  (fun (index, content) ->
                    item_of_content ~message_id:id ~index content)
                  (List.mapi (fun i c -> (i, c)) contents)
            | _ -> []
          in
          (match !current with
           | Some (turn_id, started, existing) ->
               current :=
                 Some (turn_id, started, List.rev items @ existing)
           | None ->
               current := Some (id, created, List.rev items))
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
  mutable heartbeat_seq : int;
  mutable last_heartbeat : float;
}

let make_conn_state () =
  { watched = Hashtbl.create 8;
    turns = Hashtbl.create 8;
    item_text = Hashtbl.create 16;
    heartbeat_seq = 0;
    last_heartbeat = 0. }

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
  | "thread/list" ->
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
                 List.map (thread_of_session) sessions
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
       | None -> Error "no ococ route for session list")
  | "thread/start" ->
      let cwd = str_field "cwd" params in
      let body =
        obj
          ((match cwd with
            | Some dir
              when dir <> "" && dir.[0] = '/' ->
                [ ( "location",
                    obj [ ("directory", s dir) ] ) ]
            | _ -> [])
          @ opt_field "model" (resolve_model dispatch params))
      in
      (match
         call dispatch ~method_:"POST" ~path:"/api/session" ~body ()
       with
       | Ok session ->
           Ok
             (obj
                [ ( "thread",
                    thread_of_session
                      ?cli_backend:(str_field "cliBackend" params)
                      session ) ])
       | Error message -> Error message)
  | "thread/read" | "thread/resume" ->
      let* thread_id = thread_id_of params in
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
        Ok (obj [ ("thread", thread_of_session session) ])
      else
        let* messages = fetch_messages dispatch thread_id in
        let thread =
          match thread_of_session session with
          | Json.Object fields ->
              obj
                (fields
                @ [ ("turns", Json.Array (turns_of_messages messages)) ])
          | other -> other
        in
        Ok (obj [ ("thread", thread) ])
  | "thread/turns/list" ->
      let* thread_id = thread_id_of params in
      let* messages = fetch_messages dispatch thread_id in
      let turns = turns_of_messages messages in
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
      let text, files = input_text_and_files params in
      if text = "" && files = [] then
        Error "turn input is empty"
      else begin
        (* model selection may ride the turn; switch first
           so this turn runs on the chosen channel *)
        (match resolve_model dispatch params with
         | Some model ->
             ignore
               (call dispatch ~method_:"POST"
                  ~path:("/api/session/" ^ thread_id ^ "/model")
                  ~body:(obj [ ("model", model) ]) ())
         | None -> ());
        let turn_id = mint_turn_id () in
        Hashtbl.replace state.turns thread_id turn_id;
        Hashtbl.replace state.watched thread_id ();
        let body =
          obj
            ([ ("id", s turn_id); ("text", s text);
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
             Ok
               (obj
                  [ ( "turn",
                      obj
                        [ ("id", s turn_id);
                          ("threadId", s thread_id);
                          ("status", s "inProgress");
                          ("startedAt", num (now_s ())) ] ) ])
         | Error message ->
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
      (match
         call dispatch ~method_:"PATCH"
           ~path:("/api/session/" ^ thread_id)
           ~body:(obj [ ("archived", Json.Bool true) ]) ()
       with
       | Ok _ -> Ok (obj [])
       | Error message -> Error message)
  | "thread/delete" ->
      let* thread_id = thread_id_of params in
      (match
         call dispatch ~method_:"DELETE"
           ~path:("/api/session/" ^ thread_id) ()
       with
       | Ok _ -> Ok (obj [])
       | Error message -> Error message)
  | "thread/name/set" ->
      let* thread_id = thread_id_of params in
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
      (match
         call dispatch ~method_:"POST"
           ~path:("/api/session/" ^ thread_id ^ "/compact")
           ~body:(obj []) ()
       with
       | Ok _ -> Ok (obj [])
       | Error message -> Error message)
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

let starts_with prefix text =
  String.length text >= String.length prefix
  && String.sub text 0 (String.length prefix) = prefix

let ends_with_suffix text suffix =
  String.length text >= String.length suffix
  && String.sub text
       (String.length text - String.length suffix)
       (String.length suffix)
     = suffix

(* Root paths the cxu front-end owns. Anything else falls
   through to native routing untouched. *)
let is_cxu_http_path ~method_ ~path =
  match (method_, path) with
  | "GET", "/api/session" -> true
  | "POST", "/api/engine/start" -> true
  | "GET", "/api/providers" -> true
  | ("GET" | "PATCH"), "/api/preferences" -> true
  | "GET", "/api/workspace/roots" -> true
  | "GET", "/api/system/metrics" -> true
  | "GET", "/api/version" -> true
  | ("GET" | "PUT" | "PATCH"), "/api/thread-runtime" -> true
  | "GET", "/api/auth/config" -> true
  | "POST", ("/api/login" | "/api/login/2fa" | "/api/register") ->
      true
  | "GET", "/api/codex/capabilities" -> true
  | "GET", "/api/cli/installations" -> true
  | "GET", "/api/codex/cli-update/status" -> true
  | "POST", "/api/workspace/git" -> true
  | "POST", "/api/workspace/code-workspace/read" -> true
  | "GET", "/api/codex/relays" -> true
  | "GET", "/api/projects" -> true
  | "GET", "/api/members" -> true
  | "POST", "/api/workspace/sa-vm-skill" -> true
  | "GET", "/api/workspace/sa-vm-status" -> true
  | "GET", path when starts_with "/api/codex/settings/" path ->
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
         || starts_with "/api/codex/free-model-access" path
         || starts_with "/api/codex/freebuff" path
         || starts_with "/api/codex/cline" path
         || starts_with "/api/codex/orchestration" path
         || starts_with "/api/codex/command-center" path ->
      true
  | _ -> false

let relays_directory_json () =
  (* composer relay selector projection of the same store *)
  match Cxu_web.providers_json () with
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
    Option.value (Cxu_web.ensure_token ()) ~default:""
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

let handle_http dispatch ~method_ ~path ~query ~body =
  let data value = obj [ ("data", value) ] in
  match (method_, path) with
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
      Some (200, data (Cxu_web.providers_json ()))
  | "GET", "/api/preferences" ->
      Some (200, data (Cxu_web.preferences_json ()))
  | "PATCH", "/api/preferences" ->
      let status, json = Cxu_web.patch_preferences body in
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
      Some (200, Cxu_web.system_metrics_json ())
  | "GET", "/api/version" ->
      Some (200, obj [ ("version", s (version_of dispatch)) ])
  | "GET", "/api/thread-runtime" -> (
      match List.assoc_opt "threadId" query with
      | Some thread_id -> (
          match Cxu_web.thread_runtime_get thread_id with
          | Some entry -> Some (200, data entry)
          | None -> Some (200, data Json.Null))
      | None -> Some (200, data Json.Null))
  | "PUT", "/api/thread-runtime" ->
      let status, json =
        Cxu_web.thread_runtime_put ~merge:false body
      in
      Some (status, if status = 200 then data json else json)
  | "PATCH", "/api/thread-runtime" ->
      let status, json =
        Cxu_web.thread_runtime_put ~merge:true body
      in
      Some (status, if status = 200 then data json else json)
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
      (* only the host backend is real; every external CLI
         backend is disabled in the web surface (stub) *)
      Some
        ( 200,
          data
            (obj
               [ ( "settings",
                   obj
                     [ ( "enabled",
                         Json.Bool (slug = "opencode-cli") ) ] ) ]) )
  | "GET", "/api/cli/installations" ->
      let kind =
        obj
          [ ("installations", Json.Array []);
            ("preferredPath", Json.Null);
            ("effectivePath", s "") ]
      in
      Some
        ( 200,
          data
            (obj
               [ ("codex", kind); ("claude", kind);
                 ("opencode", kind) ]) )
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
  | "POST", "/api/workspace/git" ->
      Some (200, data (obj []))
  | "POST", "/api/workspace/code-workspace/read" ->
      Some
        ( 200,
          data
            (obj
               [ ("path", s ""); ("cwd", s (Sys.getcwd ()));
                 ("additionalRoots", Json.Array []) ]) )
  | "GET", "/api/codex/command-center/group" ->
      (* boot shape (user 2026-12-30 browser crash): the
         front-end reconciles snapshot.messages/members on
         mount; a bare [] made messages undefined and the
         whole workbench died in render (.map of undefined) *)
      Some
        ( 200,
          data
            (obj
               [ ("members", Json.Array []);
                 ("messages", Json.Array []);
                 ("latestSequence", Json.Number "0");
                 ("latestUpdatedAt", Json.Number "0");
                 ("oldestSequence", Json.Number "0");
                 ("hasMore", Json.Bool false) ]) )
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

let notification method_ params =
  obj
    [ ("type", s "codex.notification");
      ("message", obj [ ("method", s method_); ("params", params) ]) ]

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
    | "session.tool.success" | "session.tool.failed" ->
        let item_id = str_field_default "id" "" data in
        let name = str_field_default "name" "tool" data in
        if type_ = "session.tool.input.started" then
          [ notification "item/started"
              (base_params
                 [ ("turnId", s (turn_id ()));
                   ( "item",
                     obj
                       [ ("id", s item_id);
                         ("type", s (tool_item_type name));
                         ("status", s "inProgress");
                         ("tool", s name);
                         ("name", s name) ] ) ]) ]
        else if type_ = "session.tool.called" then
          let input = Json.find "input" data in
          [ notification "item/started"
              (base_params
                 [ ("turnId", s (turn_id ()));
                   ( "item",
                     obj
                       ([ ("id", s item_id);
                          ("type", s (tool_item_type name));
                          ("status", s "inProgress");
                          ("tool", s name);
                          ("name", s name) ]
                       @ opt_field "arguments" input
                       @ (match
                            Option.bind input
                              (str_field "command")
                          with
                          | Some command ->
                              [ ("command", s command) ]
                          | None -> [])) ) ]) ]
        else
          let failed = type_ = "session.tool.failed" in
          let output =
            tool_output_text (Json.find "content" data)
          in
          [ notification "item/completed"
              (base_params
                 [ ("turnId", s (turn_id ()));
                   ( "item",
                     obj
                       ([ ("id", s item_id);
                          ("type", s (tool_item_type name));
                          ( "status",
                            s
                              (if failed then "failed"
                               else "completed") );
                          ("tool", s name);
                          ("name", s name) ]
                       @ (if output <> "" then
                            [ ("output", s output);
                              ("aggregatedOutput", s output) ]
                          else [])
                       @ (match Json.find "error" data with
                          | Some error ->
                              [ ( "error",
                                  obj
                                    [ ( "message",
                                        s
                                          (str_field_default
                                             "message"
                                             "tool failed" error) )
                                    ] ) ]
                          | None -> [])) ) ]) ]
    | "session.created" ->
        [ notification "thread/started"
            (obj
               [ ( "thread",
                   obj
                     [ ("id", s session_id);
                       ("status", s "idle");
                       ("historyMode", s "legacy") ] ) ]) ]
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
               send
                 (obj
                    [ ("type", s "rpc.result");
                      ("id", id);
                      ("result", result) ]);
               if method_ = "thread/start" then
                 (match Json.find "thread" result with
                  | Some thread ->
                      send
                        (notification "thread/started"
                           (obj [ ("thread", thread) ]))
                  | None -> ())
           | Error message ->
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
          (* permission/form server requests are not issued
             by this stage; accept and drop *)
          ()
      | Some other ->
          send
            (obj
               [ ("type", s "server.error");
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

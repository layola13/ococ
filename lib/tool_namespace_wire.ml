(* Host handler for the namespace tools (tool/plugin/{opencode,
   cross-session,session-search,session-interrupt,artifact,
   mcp-resource,mcp-events,machine,automation}.ts), composed by the
   CLI from the location's real services: session store + deep
   inbox/location state, worktree service, model catalog, the
   server-gap artifact/automation/machine collections and registry,
   and the MCP wiring. Tool_loop dispatch validates the leaf first
   (Tool_namespace.validate), then calls [handler] with the
   qualified path; a handler returns model content, structured
   output and metadata, or the model-facing failure message with
   the original wording. *)

type env = {
  session_id : string;
  store : Session_store.t;
  deep : Session_deep.state;
  agents : Agent.registry;
  catalog : Models_catalog.catalog;
  project_id : string;
  directory : string;
  home : string;
  gates : Tool_namespace.gates;
  persist : Session.t -> unit;
  (* sessions.prompt: admit into the target inbox with the
     sessionOrigin metadata and wake it (steer) or leave it queued. *)
  deliver_prompt :
    session_id:string ->
    text:string ->
    delivery:string ->
    origin:string ->
    unit;
  (* jobs.cancelSession + sessions.interrupt for one session; the
     recursive child walk lives in [handler]. *)
  interrupt_session : string -> unit;
  worktree : unit -> Worktree.service * Worktree.project;
  mcp : unit -> Lite_stub.Mcp_wiring.t;
}

type outcome =
  (string * Message.json option * (string * Message.json) list option, string)
  result

(* Environment of the calling session, installed by the CLI
   wiring per call: (environment.local, environment.id is the
   local id). Registration gates and the handler recheck share
   these (move/worktree/cross-session vs machine/automation). *)
let local_environment : (bool * bool) ref = ref (true, true)

(* Skill lookup for the read_mcp_resource skill:// guard:
   skill id -> its files are virtual (skill:// path). *)
let skill_virtual : (string -> bool) ref = ref (fun _ -> false)

let ok ?output content : outcome = Ok (content, output, None)
let fail message : outcome = Error message

let fields = function Message.Object fields -> fields | _ -> []

let string_field input name =
  match List.assoc_opt name (fields input) with
  | Some (Message.String value) -> Some value
  | _ -> None

let bool_field input name =
  match List.assoc_opt name (fields input) with
  | Some (Message.Bool value) -> Some value
  | _ -> None

let int_field input name =
  match List.assoc_opt name (fields input) with
  | Some (Message.Int value) -> Some value
  | Some (Message.Float value) -> Some (int_of_float value)
  | _ -> None

let rec json_of_message : Message.json -> Json.t = function
  | Message.Null -> Json.Null
  | Message.Bool value -> Json.Bool value
  | Message.Int value -> Json.Number (string_of_int value)
  | Message.Float value -> Json.Number (Printf.sprintf "%g" value)
  | Message.String text -> Json.String text
  | Message.Array items -> Json.Array (List.map json_of_message items)
  | Message.Object fields ->
      Json.Object
        (List.map (fun (key, value) -> (key, json_of_message value)) fields)

let rec message_of_json : Json.t -> Message.json = function
  | Json.Null -> Message.Null
  | Json.Bool value -> Message.Bool value
  | Json.Number text -> (
      match int_of_string_opt text with
      | Some value -> Message.Int value
      | None -> (
          match float_of_string_opt text with
          | Some value -> Message.Float value
          | None -> Message.String text))
  | Json.String text -> Message.String text
  | Json.Array items -> Message.Array (List.map message_of_json items)
  | Json.Object fields ->
      Message.Object
        (List.map (fun (key, value) -> (key, message_of_json value)) fields)

(* Output-only tools: without content the model reads the
   stringified output (tool/runtime.ts), Code Mode reads output. *)
let output_only output =
  ok ~output:(message_of_json output) (Json.to_string output)

let iso_of_ms ms =
  let seconds = Int64.to_float ms /. 1000. in
  let tm = Unix.gmtime seconds in
  Printf.sprintf "%04d-%02d-%02dT%02d:%02d:%02d.%03dZ" (tm.Unix.tm_year + 1900)
    (tm.Unix.tm_mon + 1) tm.Unix.tm_mday tm.Unix.tm_hour tm.Unix.tm_min
    tm.Unix.tm_sec
    (Int64.to_int (Int64.rem ms 1000L))

let now_iso () = iso_of_ms (Message.now_ms ())

(* ---------- gates (plugin registration conditions) ---------- *)

(* machine: Flag machines; automation: config automations latest
   (default true); artifact: Flag artifacts; session search/read:
   Flag sqlite_fts. The CLI resolves flags/config into [gates];
   [handler] rechecks per call, as automation's caller does. *)
let gates_of ~machines ~automations ~artifacts ~session_search
    ?(browser = false) ?(console_watch = false) () : Tool_namespace.gates =
  { machines; automations; artifacts; session_search; browser; console_watch }

(* artifact_create description rendered from the active providers
   (artifact.ts renderCreateDescription). The CLI fills
   [artifact_providers] with the local provider plus any plugin
   providers (the Console provider while connected); the default
   is the registry default. *)
let artifact_local_prompt = Artifact_provider.local_prompt

let artifact_providers : Artifact_provider.registry ref =
  Artifact_provider.active

let artifact_create_description () =
  match
    Artifact_provider.render_create_description !artifact_providers
  with
  | Some description -> description
  | None ->
      Tool_namespace.artifact_create_description
        ~default_provider:
          (("local", [ "static" ], [ "local" ]), artifact_local_prompt)
        ~others:[]

(* ---------- session helpers ---------- *)

let session_not_found session_id = "Session not found: " ^ session_id

(* experimental.subagent_depth, installed by the CLI wiring
   (same pattern as search_db); default until then. *)
let depth_limit = ref Tool_task.Subagent.default_depth_limit

(* session.renamed funnel, installed by cli wiring
   (notify_title_changed: ACP + serve SSE). *)
let on_title_changed : (session_id:string -> title:string -> unit) option ref =
  ref None

let caller env =
  match Session_store.get env.store env.session_id with
  | None -> Error (session_not_found env.session_id)
  | Some session -> (
      match
        Tool_task.Subagent.depth_reached ~store:env.store
          ~limit:!depth_limit session
      with
      | Some limit -> Error (Tool_namespace.depth_limit_reached limit)
      | None -> Ok session)

let resolve_path ~base input =
  let input = String.trim input in
  let expanded = Session_deep.expand_home (Sys.getenv_opt "HOME" |> Option.value ~default:"") input in
  Session_deep.normalize_path
    (if Filename.is_relative expanded then Filename.concat base expanded
     else expanded)

let is_dir path = try Sys.is_directory path with _ -> false

(* ---------- opencode.session.rename / move ---------- *)

let rename env input =
  let session_id =
    Option.value (string_field input "sessionID") ~default:env.session_id
  in
  match Tool_namespace.rename_title input with
  | Error message -> fail message
  | Ok title -> (
      match Session_store.get env.store session_id with
      | None -> fail (Printf.sprintf "Unable to rename session %s" session_id)
      | Some session ->
          session.Session.title <- Some title;
          Session.touch session;
          env.persist session;
          (match !on_title_changed with
           | Some notify -> notify ~session_id ~title
           | None -> ());
          ok
            ~output:
              (Message.Object
                 [
                   ("sessionID", Message.String session_id);
                   ("title", Message.String title);
                 ])
            (Tool_namespace.renamed_content session_id title))

let move env input =
  let session_id =
    Option.value (string_field input "sessionID") ~default:env.session_id
  in
  let directory_input = Option.value (string_field input "directory") ~default:"" in
  match Session_store.get env.store session_id with
  | None ->
      fail (Printf.sprintf "Unable to move session to %s" directory_input)
  | Some session ->
      if session.Session.location.workspaceID <> None then
        fail
          (Printf.sprintf
             "Unable to move session %s: a session in a workspace \
              environment cannot change directories."
             session_id)
      else
        let directory =
          resolve_path ~base:session.Session.location.directory directory_input
        in
        (match
           Session_deep.resolve_destination
             ~session_directory:session.Session.location.directory
             ~home:env.home directory_input
         with
        | Error _ ->
            fail
              (Printf.sprintf "Unable to move session to %s" directory_input)
        | Ok location ->
            (* session.move delivery steer: admitted to the inbox,
               applied at the next safe boundary; an idle session
               applies now (move.ts). *)
            if Session_deep.is_active env.deep session_id then
              ignore
                (Session_deep.admit env.deep ~session_id
                   ~id:("msg_" ^ Message.Identifier.ascending ())
                   ~kind:"move" ~payload:(Session_deep.move_payload location)
                   ~delivery:"steer" ~admitted_after:0)
            else begin
              Session_deep.apply_move env.deep ~session_id location;
              session.Session.location <-
                { directory = location.directory; workspaceID = None };
              session.Session.projectID <- location.project_id;
              session.Session.subpath <- location.subpath;
              Session.touch session;
              env.persist session
            end;
            ok
              ~output:
                (Message.Object
                   [
                     ("sessionID", Message.String session_id);
                     ("directory", Message.String directory);
                   ])
              (Tool_namespace.moved_content session_id directory))

(* ---------- opencode.worktree_* ---------- *)

let worktree_create env input =
  let name = Option.value (string_field input "name") ~default:"" in
  let service, project = env.worktree () in
  match
    Worktree.create service project
      { Worktree.project_id = project.id; name = Some (String.trim name); branch = None; from = None; directory = None }
  with
  | Ok info ->
      ok
        ~output:(message_of_json (Worktree.info_to_json info))
        (Tool_namespace.worktree_created_content info.directory)
  | Error _ -> fail (Printf.sprintf "Unable to create worktree %s" name)

let worktree_list env =
  let service, project = env.worktree () in
  match Worktree.refresh service project with
  | Error _ -> fail "Unable to list worktrees"
  | Ok () ->
      output_only
        (Json.Object
           [ ("worktrees", Worktree.list_to_json (Worktree.list service project)) ])

let worktree_remove env input =
  let directory = Option.value (string_field input "directory") ~default:"" in
  let force = Option.value (bool_field input "force") ~default:false in
  let service, project = env.worktree () in
  let absolute = resolve_path ~base:env.directory directory in
  match
    Worktree.remove service project
      { Worktree.project_id = project.id; directory = absolute; force }
  with
  | Ok () ->
      ok
        ~output:
          (Message.Object
             [
               ("directory", Message.String absolute);
               ("removed", Message.Bool true);
             ])
        (Tool_namespace.worktree_removed_content absolute)
  | Error error ->
      let kind, strategy =
        match error with
        | Worktree.Directory_unavailable _ -> (`Directory_unavailable, None)
        | Worktree.Invalid_directory _ -> (`Invalid_directory, None)
        | Worktree.Strategy_unavailable id -> (`Strategy_unavailable, Some id)
        | _ when Worktree.error_force_required error = Some true ->
            (`Force_required, None)
        | _ -> (`Other, None)
      in
      fail
        (Tool_namespace.worktree_remove_failure ~directory:absolute ~kind
           ?strategy ())

(* ---------- opencode.models ---------- *)

let models env input =
  let own =
    Option.bind (Session_store.get env.store env.session_id) (fun session ->
        Option.map
          (fun (ref : Message.model_ref) -> ref.providerID)
          session.Session.model)
  in
  let type_ = Option.value (string_field input "type") ~default:"chat" in
  let entries =
    List.concat_map
      (fun (snapshot : Models_catalog.snapshot) ->
        snapshot.models
        |> List.filter (fun (model : Models_catalog.model_info) ->
               (model.type_ = type_ || (type_ = "chat" && model.type_ = "")) && model.enabled)
        |> List.map (fun (model : Models_catalog.model_info) ->
               ( {
                   Tool_namespace.provider_id = model.provider_id;
                   provider_name = snapshot.provider.name;
                   id = model.id;
                   name = model.name;
                   released = int_of_float model.released;
                   family = model.family;
                 },
                 List.map
                   (fun (variant : Models_catalog.variant) -> variant.id)
                   model.variants,
                 message_of_json
                   (Json.Array
                      (List.map Models_catalog.cost_to_json model.cost)),
                 model.status )))
      env.catalog
  in
  output_only
    (json_of_message
       (Tool_namespace.models_output_json ~own
          ~query:(string_field input "query")
          ~provider:(string_field input "provider")
          ~all:(Option.value (bool_field input "all") ~default:false)
          ~limit:(Option.value (int_field input "limit") ~default:20)
          ~offset:(Option.value (int_field input "offset") ~default:0)
          entries))

(* ---------- opencode.session.create / prompt ---------- *)

let session_create env input =
  match caller env with
  | Error message ->
      (* Depth refusal is a ToolFailure and passes through;
         anything else settles as the bare wrapper. *)
      if String.starts_with ~prefix:"Subagent depth limit reached" message
      then fail message
      else fail "Unable to create session"
  | Ok from ->
      let directory =
        resolve_path ~base:from.Session.location.directory
          (Option.value (string_field input "directory") ~default:".")
      in
      if not (is_dir directory) then
        fail (Tool_namespace.directory_missing directory)
      else
        let agent_id = string_field input "agent" in
        let agent =
          match agent_id with
          | None -> Agent.selected_default env.agents
          | Some id -> Agent.get env.agents id
        in
        (match agent with
        | Some agent when not agent.hidden && agent.mode <> Agent.Subagent ->
            let model =
              match string_field input "model" with
              | None -> Ok from.Session.model
              | Some text -> (
                  match Model_ref.parse text with
                  | Ok ref ->
                      Ok
                        (Some
                           {
                             Message.id = ref.model_id;
                             providerID = ref.provider_id;
                             variant = ref.variant;
                           })
                  | Error message -> Error message)
            in
            (match model with
            | Error message -> fail message
            | Ok model -> (
                match
                  Session_store.create env.store
                    ~projectID:(Project_id.resolve directory) ~agent:agent.id
                    ?model ?title:(string_field input "title")
                    ~location:{ directory; workspaceID = None }
                    ?permissions:from.Session.permissions ()
                with
                | Error (Session_store.Not_found _) ->
                    fail "Unable to create session"
                | Ok session ->
                    env.persist session;
                    let prompt = string_field input "prompt" in
                    Option.iter
                      (fun text ->
                        env.deliver_prompt ~session_id:session.Session.id
                          ~text ~delivery:"steer" ~origin:from.Session.id)
                      prompt;
                    ok
                      ~output:
                        (Message.Object
                           [
                             ("sessionID", Message.String session.Session.id);
                             ("directory", Message.String directory);
                           ])
                      (Tool_namespace.session_created_content session.Session.id
                         directory ~prompt:(prompt <> None))))
        | _ ->
            fail
              (Tool_namespace.agent_cannot_run
                 (Option.value agent_id ~default:"default")))

let session_prompt env input =
  let session_id = Option.value (string_field input "sessionID") ~default:"" in
  match caller env with
  | Error message ->
      if String.starts_with ~prefix:"Subagent depth limit reached" message
      then fail message
      else fail (Printf.sprintf "Unable to prompt session %s" session_id)
  | Ok from -> (
      match Session_store.get env.store session_id with
      | None ->
          fail (Printf.sprintf "Unable to prompt session %s" session_id)
      | Some target ->
          env.deliver_prompt ~session_id:target.Session.id
            ~text:(Option.value (string_field input "text") ~default:"")
            ~delivery:
              (if Option.value (bool_field input "queue") ~default:false
               then "queue"
               else "steer")
            ~origin:from.Session.id;
          ok
            ~output:(Message.Object [ ("delivered", Message.Bool true) ])
            (Tool_namespace.prompt_delivered_content target.Session.id))

(* ---------- opencode.session.search / read ---------- *)

let session_summary (session : Session.t) =
  Json.Object
    ([
       ("sessionID", Json.String session.id);
       ("title", Json.String (Option.value session.title ~default:""));
       ("directory", Json.String session.location.directory);
       ("created", Json.String (iso_of_ms session.time_created));
       ("updated", Json.String (iso_of_ms session.time_updated));
     ]
    @
    match session.parentID with
    | Some parent -> [ ("parentID", Json.String parent) ]
    | None -> [])

let message_text (message : Message.t) =
  match message with
  | Message.Compaction { status = Message.Compaction_completed { summary; _ }; _ } ->
      summary
  | Message.Compaction _ -> ""
  | _ -> Message.text_of message

let message_id (message : Message.t) = Message.id message
let message_time (message : Message.t) = Message.time_created message

let contains_ci haystack needle =
  let haystack = String.lowercase_ascii haystack in
  let needle = String.lowercase_ascii needle in
  let rec go i =
    i + String.length needle <= String.length haystack
    && (String.sub haystack i (String.length needle) = needle || go (i + 1))
  in
  needle = "" || go 0

let snippet text terms =
  let lower = String.lowercase_ascii text in
  let index =
    List.fold_left
      (fun acc term ->
        let term = String.lowercase_ascii term in
        let rec find i =
          if i + String.length term > String.length lower then None
          else if String.sub lower i (String.length term) = term then Some i
          else find (i + 1)
        in
        match (acc, find 0) with
        | Some a, Some b -> Some (min a b)
        | Some _ as a, None -> a
        | None, found -> found)
      None terms
    |> Option.value ~default:0
  in
  let start = max 0 (index - 120) in
  let length = min (String.length text - start) 240 in
  String.sub text start length

(* The wired database, when the CLI has one: session search then
   runs over the FTS5 index (session/search.ts), building it first
   if needed. Without a database the in-memory scan below answers. *)
let search_db : Sqlite_store.t option ref = ref None

let session_search_fts env input =
  match !search_db with
  | None -> None
  | Some db -> (
      match Session_search.build_all db with
      | Error message -> Some (fail message)
      | Ok () -> (
          let scope_all = string_field input "scope" = Some "all" in
          match
            Session_search.search db
              {
                Session_search.query = string_field input "query";
                project_id =
                  (if scope_all then None else Some env.project_id);
                session_id = string_field input "sessionID";
                directory = string_field input "directory";
                subagents = bool_field input "subagents";
                limit = int_field input "limit";
                offset = int_field input "offset";
              }
          with
          | Ok output -> Some (output_only output)
          | Error message -> Some (fail message)))

(* SessionSearch over the in-memory store when no database is wired:
   same output shape, ranking by matching messages then recency. *)
let session_search_memory env input =
  let query = string_field input "query" in
  let scope_all = string_field input "scope" = Some "all" in
  let only_session = string_field input "sessionID" in
  let directory = string_field input "directory" in
  let subagents = bool_field input "subagents" in
  let offset = max 0 (Option.value (int_field input "offset") ~default:0) in
  let sessions =
    Session_store.list env.store ~limit:max_int ()
    |> List.filter (fun (session : Session.t) ->
           (match only_session with
           | Some id -> session.id = id
           | None -> scope_all || session.projectID = env.project_id)
           &&
           match directory with
           | None -> true
           | Some directory ->
               session.location.directory = directory
               || String.starts_with
                    ~prefix:(directory ^ "/")
                    session.location.directory)
  in
  match query with
  | None | Some "" ->
      let sessions =
        if Option.value subagents ~default:false then sessions
        else
          List.filter
            (fun (session : Session.t) -> session.parentID = None)
            sessions
      in
      let limit =
        let limit = Option.value (int_field input "limit") ~default:20 in
        max 1 (min 100 limit)
      in
      let page =
        sessions |> List.filteri (fun i _ -> i >= offset && i < offset + limit)
      in
      let next =
        if offset + limit < List.length sessions then
          Json.Number (string_of_int (offset + limit))
        else Json.Null
      in
      output_only
        (Json.Object
           [
             ("next", next);
             ("sessions", Json.Array (List.map session_summary page));
           ])
  | Some query ->
      let terms =
        query |> String.split_on_char ' '
        |> List.filter (fun term -> term <> "")
      in
      let results =
        sessions
        |> List.filter_map (fun (session : Session.t) ->
               let title_match =
                 Option.fold ~none:false
                   ~some:(fun title ->
                     List.exists (contains_ci title) terms)
                   session.title
               in
               let matches =
                 (* listed may be metadata; scan history uncached *)
                 (match
                    Session_store.load_uncached env.store session.Session.id
                  with
                  | Some full -> Session.history full
                  | None -> Session.history session)
                 |> List.filter (fun message ->
                        let text = message_text message in
                        text <> ""
                        && List.exists (contains_ci text) terms)
                 |> List.map (fun message ->
                        Json.Object
                          [
                            ("messageID", Json.String (message_id message));
                            ("type", Json.String (Message.type_name message));
                            ( "time",
                              Json.String (iso_of_ms (message_time message)) );
                            ( "snippet",
                              Json.String (snippet (message_text message) terms)
                            );
                          ])
               in
               let matches =
                 if title_match && matches = [] then
                   [
                     Json.Object
                       [
                         ("type", Json.String "title");
                         ( "time",
                           Json.String (iso_of_ms session.time_updated) );
                         ( "snippet",
                           Json.String (Option.value session.title ~default:"")
                         );
                       ];
                   ]
                 else matches
               in
               if matches = [] then None
               else
                 Some
                   ( List.length matches,
                     session,
                     List.filteri (fun i _ -> i < 3) matches ))
        |> List.sort (fun (a_count, a, _) (b_count, b, _) ->
               match compare b_count a_count with
               | 0 -> Int64.compare b.Session.time_updated a.Session.time_updated
               | order -> order)
      in
      let limit =
        let limit = Option.value (int_field input "limit") ~default:5 in
        max 1 (min 20 limit)
      in
      let page = List.filteri (fun i _ -> i < limit) results in
      output_only
        (Json.Object
           [
             ( "results",
               Json.Array
                 (List.map
                    (fun (_, session, matches) ->
                      match session_summary session with
                      | Json.Object fields ->
                          Json.Object (fields @ [ ("matches", Json.Array matches) ])
                      | other -> other)
                    page) );
           ])

let call_summary ~full (part : Message.assistant_content) =
  match part with
  | Message.Tool { name; state; _ } ->
      let input_json =
        match state with
        | Message.Streaming { input } -> Json.String input
        | Message.Running { input; _ }
        | Message.Completed { input; _ }
        | Message.Error { input; _ } ->
            json_of_message (Message.Object input)
      in
      if not full then
        let input = Json.to_string input_json in
        let input =
          if String.length input > 120 then String.sub input 0 120 else input
        in
        Some (Json.String (name ^ " " ^ input))
      else
        let status = Message.tool_state_status state in
        let output, error =
          match state with
          | Message.Completed { content; _ } ->
              ( Some
                  (String.concat "\n"
                     (List.filter_map
                        (function
                          | Message.ToolText { text } -> Some text
                          | Message.ToolFile _ -> None)
                        content)),
                None )
          | Message.Error { error; _ } -> (None, Some error.Message.message)
          | _ -> (None, None)
        in
        Some
          (Json.Object
             ([
                ("name", Json.String name);
                ("status", Json.String status);
                ("input", Json.String (Json.to_string input_json));
              ]
             @ (match output with
               | Some output -> [ ("output", Json.String output) ]
               | None -> [])
             @
             match error with
             | Some error -> [ ("error", Json.String error) ]
             | None -> []))
  | _ -> None

let session_read env input =
  let session_id = Option.value (string_field input "sessionID") ~default:"" in
  match Session_store.get env.store session_id with
  | None -> fail (session_not_found session_id)
  | Some session ->
      let full = Option.value (bool_field input "full") ~default:false in
      let visible =
        Session.history session
        |> List.filter (fun message ->
               match Message.type_name message with
               | "user" | "assistant" | "compaction" | "shell" | "synthetic"
               | "skill" ->
                   true
               | "system" -> full
               | _ -> false)
      in
      let limit =
        let limit = Option.value (int_field input "limit") ~default:7 in
        max 1 (min 50 limit)
      in
      let direction =
        Option.value (string_field input "direction") ~default:"around"
      in
      let anchor = string_field input "messageID" in
      let index_of id =
        let rec go i = function
          | [] -> None
          | message :: rest ->
              if message_id message = id then Some i else go (i + 1) rest
        in
        go 0 visible
      in
      (match anchor with
      | Some id when index_of id = None ->
          fail
            (Printf.sprintf "Message %s not found in session %s" id session_id)
      | _ ->
          let total = List.length visible in
          let start, count =
            match (anchor, direction) with
            | None, "after" -> (0, min limit total)
            | None, _ -> (max 0 (total - limit), min limit total)
            | Some id, "before" ->
                let index = Option.value (index_of id) ~default:0 in
                (max 0 (index - limit), min limit index)
            | Some id, "after" ->
                let index = Option.value (index_of id) ~default:0 in
                (index + 1, min limit (total - index - 1))
            | Some id, _ ->
                let index = Option.value (index_of id) ~default:0 in
                let start = max 0 (index - (limit / 2)) in
                let start = min start (max 0 (total - limit)) in
                (start, min limit (total - start))
          in
          let page =
            visible |> List.filteri (fun i _ -> i >= start && i < start + count)
          in
          let older =
            if start > 0 then
              Some (message_id (List.nth visible (start - 1)))
            else None
          in
          let newer =
            if start + count < total then
              Some (message_id (List.nth visible (start + count)))
            else None
          in
          let render message =
            let text = message_text message in
            let calls =
              match message with
              | Message.Assistant { content; _ } ->
                  List.filter_map (call_summary ~full) content
              | _ -> []
            in
            Json.Object
              ([
                 ("messageID", Json.String (message_id message));
                 ("type", Json.String (Message.type_name message));
                 ("time", Json.String (iso_of_ms (message_time message)));
               ]
              @ (if text = "" then [] else [ ("text", Json.String text) ])
              @ if calls = [] then [] else [ ("calls", Json.Array calls) ])
          in
          output_only
            (Json.Object
               ([ ("session", session_summary session) ]
               @ (match older with
                 | Some id -> [ ("older", Json.String id) ]
                 | None -> [])
               @ (match newer with
                 | Some id -> [ ("newer", Json.String id) ]
                 | None -> [])
               @ [ ("messages", Json.Array (List.map render page)) ])))

(* ---------- opencode.session.interrupt ---------- *)

let session_interrupt env input =
  let session_id = Option.value (string_field input "sessionID") ~default:"" in
  match Session_store.get env.store session_id with
  | None ->
      fail (Printf.sprintf "Unable to interrupt session %s" session_id)
  | Some _ ->
      let rec ancestor id =
        if id = session_id then true
        else
          match Session_store.get env.store id with
          | Some session -> (
              match session.parentID with
              | Some parent -> ancestor parent
              | None -> false)
          | None -> false
      in
      if ancestor env.session_id then
        fail Tool_namespace.interrupt_self_error
      else begin
        let rec stop id =
          env.interrupt_session id;
          Session_store.children env.store id
          |> List.iter (fun (child : Session.t) -> stop child.id)
        in
        stop session_id;
        let content = Tool_namespace.interrupted_content session_id in
        ok ~output:(Message.String content) content
      end

(* ---------- artifact / automation (lite: not included) ---------- *)

(* Tool definitions, descriptions and gates are unchanged; only
   execution answers lite unavailable. artifact_create_description
   above still renders from the retained local provider so the
   model-facing description keeps its exact wording. *)
let artifact _env _path _input =
  fail (Lite_stub.unavailable "artifacts")

let automation _env _path _input =
  fail (Lite_stub.unavailable "automations")

(* ---------- machine ---------- *)

let split_machine_path path =
  match Tool_namespace.machine_of_path path with
  | Some machine ->
      let rest =
        String.sub path (String.length machine + 1)
          (String.length path - String.length machine - 1)
      in
      (Some machine, rest)
  | None ->
      let rest =
        if String.starts_with ~prefix:"local:" path then
          String.sub path 6 (String.length path - 6)
        else path
      in
      (None, rest)

(* Resolved resource: relative inside the working directory,
   absolute outside, machine:<absolute> on a machine. *)
let machine_resource env machine absolute =
  match machine with
  | Some name -> name ^ ":" ^ absolute
  | None ->
      if Tool_read.contains ~root:env.directory absolute then
        if absolute = env.directory then "."
        else
          String.sub absolute
            (String.length env.directory + 1)
            (String.length absolute - String.length env.directory - 1)
      else absolute

let read_side env machine path =
  match machine with
  | None ->
      let absolute = resolve_path ~base:env.directory path in
      let resource = machine_resource env None absolute in
      if not (Sys.file_exists absolute) then
        (* Missing source is the outer wrapper, not a refusal. *)
        Error (false, resource)
      else if is_dir absolute then
        Error
          (true, Printf.sprintf "Source %s is a directory, not a file." resource)
      else
        let ic = open_in_bin absolute in
        let content = really_input_string ic (in_channel_length ic) in
        close_in ic;
        Ok (absolute, resource, content)
  | Some _name -> Error (true, Lite_stub.unavailable "remote machines")

let write_side env machine path content =
  match machine with
  | None ->
      let absolute = resolve_path ~base:env.directory path in
      let resource = machine_resource env None absolute in
      let directory = Filename.dirname absolute in
      if not (is_dir directory) then
        Error
          ( true,
            Printf.sprintf "Destination directory for %s does not exist."
              resource )
      else if is_dir absolute then
        Error
          ( true,
            Printf.sprintf "Destination %s is a directory, not a file."
              resource )
      else
        let temporary =
          Filename.concat directory
            (".opencode-copy-" ^ Message.Identifier.ascending () ^ ".tmp")
        in
        let oc = open_out_bin temporary in
        output_string oc content;
        close_out oc;
        Unix.rename temporary absolute;
        Ok (absolute, resource)
  | Some _name -> Error (true, Lite_stub.unavailable "remote machines")

let remove_side _env machine absolute =
  match machine with
  | None -> (try Sys.remove absolute with _ -> ())
  | Some _name -> ()

let machine_transfer env ~move input =
  let from = Option.value (string_field input "from") ~default:"" in
  let to_ = Option.value (string_field input "to") ~default:"" in
  match Tool_namespace.transfer_check ~from ~to_ with
  | Error message -> fail message
  | Ok () -> (
      let source_machine, source_path = split_machine_path from in
      let target_machine, target_path = split_machine_path to_ in
      let wrapper =
        Printf.sprintf "Unable to %s %s to %s"
          (if move then "move" else "copy")
          from to_
      in
      match read_side env source_machine source_path with
      | Error (true, message) -> fail message
      | Error (false, _) -> fail wrapper
      | Ok (source_absolute, source_resource, content) -> (
          match write_side env target_machine target_path content with
          | Error (true, message) -> fail message
          | Error (false, _) -> fail wrapper
          | Ok (_, target_resource) ->
              if move then remove_side env source_machine source_absolute;
              ok
                ~output:
                  (Message.Object
                     [
                       ("from", Message.String source_resource);
                       ("to", Message.String target_resource);
                     ])
                (Tool_namespace.transfer_content ~move
                   ~from:source_resource ~to_:target_resource)))

let machine env path input =
  match path with
  | "machine.list" | "machine.forward" | "machine.unforward" ->
      fail (Lite_stub.unavailable "machines")
  | "machine.copy" -> machine_transfer env ~move:false input
  | "machine.move" -> machine_transfer env ~move:true input
  | _ -> fail ("Unknown machine tool: " ^ path)

(* ---------- MCP resources / events ---------- *)

let mcp env path input =
  let _registry = env.mcp () in
  let assert_leaf action resources save metadata =
    Permission.assert_leaf
      { Permission.action; resources; save; metadata }
  in
  match path with
  | "opencode.list_mcp_resources" -> (
      let servers =
        match string_field input "server" with
        | Some server -> [ server ]
        | None -> []
      in
      match
        assert_leaf "opencode_list_mcp_resources" servers (Some servers) []
      with
      | Error message -> fail message
      | Ok () -> (
          match string_field input "server" with
          | None ->
              output_only
                (Json.Object
                   [
                     ("resources", Json.Array []);
                     ("templates", Json.Array []);
                   ])
          | Some server -> fail (Tool_namespace.mcp_not_connected server)))
  | "opencode.read_mcp_resource" -> (
      let server = Option.value (string_field input "server") ~default:"" in
      let uri = Option.value (string_field input "uri") ~default:"" in
      (* skill:// guard runs before the permission assert. *)
      let skill_guard =
        if String.starts_with ~prefix:"skill://" uri then
          let rest = String.sub uri 8 (String.length uri - 8) in
          match String.index_opt rest '/' with
          | Some slash when slash > 0 ->
              let id = String.sub rest 0 slash in
              if !skill_virtual id then
                Some
                  (Printf.sprintf
                     "%s is a file of skill %s, not an MCP resource. Read \
                      it with the read tool at that exact path."
                     uri id)
              else None
          | _ -> None
        else None
      in
      match skill_guard with
      | Some message -> fail message
      | None -> (
          match
            assert_leaf "opencode_read_mcp_resource"
              [ server ^ ":" ^ uri ]
              (Some [ server ^ ":*" ])
              [
                ("server", Message.String server);
                ("uri", Message.String uri);
              ]
          with
          | Error message -> fail message
          | Ok () -> fail (Tool_namespace.mcp_not_connected server)))
  | "opencode.list_mcp_events" ->
      let server = Option.value (string_field input "server") ~default:"" in
      (match
         assert_leaf "opencode_list_mcp_events" [ server ] (Some [ server ])
           []
       with
       | Error message -> fail message
       | Ok () -> fail (Tool_namespace.mcp_events_not_connected server))
  | _ -> fail ("Unknown MCP tool: " ^ path)

(* ---------- dispatch ---------- *)

let handler env path input : outcome =
  match Tool_namespace.find_path path with
  | Some definition
    when not
           (Tool_namespace.enabled ~local:(fst !local_environment)
              ~local_id:(snd !local_environment) env.gates definition) ->
      fail (Tool_namespace.unavailable definition)
  | _ -> (
      match path with
      | "opencode.session.rename" -> rename env input
      | "opencode.session.move" -> move env input
      | "opencode.worktree_create" -> worktree_create env input
      | "opencode.worktree_list" -> worktree_list env
      | "opencode.worktree_remove" -> worktree_remove env input
      | "opencode.models" -> models env input
      | "opencode.session.create" -> session_create env input
      | "opencode.session.prompt" -> session_prompt env input
      | "opencode.session.search" -> (
          match session_search_fts env input with
          | Some outcome -> outcome
          | None -> session_search_memory env input)
      | "opencode.session.read" -> session_read env input
      | "opencode.session.interrupt" -> session_interrupt env input
      | "opencode.artifact_create" | "opencode.artifact_read"
      | "opencode.artifact_update" | "opencode.artifact_delete" ->
          artifact env path input
      | "opencode.list_mcp_resources" | "opencode.read_mcp_resource"
      | "opencode.list_mcp_events" ->
          mcp env path input
      | _ when String.starts_with ~prefix:"browser." path ->
          Error (Lite_stub.unavailable "browser tools")
      | _ when String.starts_with ~prefix:"console_watch." path ->
          Error (Lite_stub.unavailable "console_watch tools")
      | _ when String.starts_with ~prefix:"machine." path ->
          machine env path input
      | _ when String.starts_with ~prefix:"automation." path ->
          automation env path input
      | _ -> fail ("Unknown namespace tool: " ^ path))

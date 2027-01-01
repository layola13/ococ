(* Session deep handlers state and semantics, 1:1 semantic replica
   of opencode: fork (core/src/session.ts Session.fork +
   session/projector.ts fork projection), move (session/move.ts),
   compact + inbox (session/inbox.ts admission, session/session.ts
   compact/cancelInbox/steerInbox/queueInbox), revert
   (session/revert.ts + projector staged/cleared/committed) and
   form (core/src/form.ts + schema/src/form.ts).

   With [attach_db], pending inbox rows persist in [session_inbox]
   and location/fork/revert persist in the [session_v2] columns
   (project_id/directory/workspace_id/path, fork_session_id/
   fork_boundary, revert), reloaded on attach. Forms stay in
   memory, as in the original (core/src/form.ts Cache + Deferred,
   no table). Active flags are process-local execution ownership,
   as in the original. With [attach_snapshot], revert stage/clear
   capture, restore and diff through the snapshot service
   (session/revert.ts); without it a staged revert carries
   files = [] and no snapshot id, as when the original snapshot
   service is unavailable. The restore plan comes from assistant
   messages after the boundary (snapshot.start/files, first wins). *)

type location = {
  directory : string;
  workspace_id : string option;
  project_id : string;
  subpath : string option;
}

type inbox_item = {
  id : string;
  session_id : string;
  kind : string; (* user | synthetic | compaction | move *)
  payload : Json.t;
  mutable delivery : string; (* steer | queue *)
  time_created : int64;
  admitted_after : int; (* session history length at admission *)
  enqueued_seq : int; (* session_inbox.enqueued_seq *)
  mutable wake_on_restart : bool;
}

type revert = {
  message_id : string;
  snapshot : string option;
  files : Json.t list;
}

type form_entry = {
  form_id : string;
  session_id : string;
  title : string;
  metadata : Json.t option;
  fields : Json.t list;
  mutable state : Json.t;
}

type state = {
  db : Sqlite_store.t option ref;
  next_seq : int ref;
  inbox : inbox_item list ref;
  forms : (string, form_entry) Hashtbl.t;
  form_order : string list ref;
  locations : (string, location) Hashtbl.t;
  forks : (string, string * string * string) Hashtbl.t;
  reverts : (string, revert) Hashtbl.t;
  active : (string, bool) Hashtbl.t;
  snapshot : Snapshot.t option ref;
  inbox_mutex : Mutex.t;
}

let db_of state = !(state.db)

let all_states : state list ref = ref []

let make_state () =
  let state = {
    db = ref None;
    next_seq = ref 0;
    inbox = ref [];
    forms = Hashtbl.create 16;
    form_order = ref [];
    locations = Hashtbl.create 16;
    forks = Hashtbl.create 16;
    reverts = Hashtbl.create 16;
    active = Hashtbl.create 16;
    snapshot = ref None;
    inbox_mutex = Mutex.create ();
  } in
  all_states := state :: !all_states;
  state

let attach_snapshot state snapshot = state.snapshot := Some snapshot

let snapshot_of state = !(state.snapshot)

(* codemode repl.ts projector wiring: forget drops warm bindings
   (host registry lives in cli, registered through this hook);
   fork/releaseFrom operate on the persisted rows here. *)
let repl_forget_hook : (string -> unit) ref = ref (fun _ -> ())
let repl_cancel_hook : (string -> unit) ref = ref (fun _ -> ())
let repl_cancel session_id = !repl_cancel_hook session_id

let repl_forget session_id = !repl_forget_hook session_id

let repl_delete_persisted db session_id =
  ignore
    (Sqlite_store.exec db
       ("DELETE FROM codemode_repl_session WHERE session_id = "
       ^ Sqlite_store.sql_text session_id ^ ";"));
  ignore
    (Sqlite_store.exec db
       ("DELETE FROM codemode_repl_blob_ref WHERE session_id = "
       ^ Sqlite_store.sql_text session_id ^ ";"));
  ignore
    (Sqlite_store.exec db
       "DELETE FROM codemode_repl_blob WHERE hash NOT IN (SELECT hash FROM codemode_repl_blob_ref);")

let repl_fork_sql db ~source_id ~target_id ~through_seq =
  repl_forget target_id;
  if source_id <> target_id then
    match
      Sqlite_store.query_one db [ "visible_seq" ]
        ("FROM codemode_repl_session WHERE session_id = "
        ^ Sqlite_store.sql_text source_id)
    with
    | Ok (Some [ Some visible ]) -> (
        match int_of_string_opt visible with
        | Some visible when visible <= through_seq ->
            repl_delete_persisted db target_id;
            ignore
              (Sqlite_store.exec db
                 (Printf.sprintf
                    "INSERT INTO codemode_repl_session (session_id, visible_seq, root_blob, bytes, metadata, time_updated) SELECT %s, visible_seq, root_blob, bytes, metadata, time_updated FROM codemode_repl_session WHERE session_id = %s ON CONFLICT(session_id) DO UPDATE SET visible_seq = excluded.visible_seq, root_blob = excluded.root_blob, bytes = excluded.bytes, metadata = excluded.metadata, time_updated = excluded.time_updated;"
                    (Sqlite_store.sql_text target_id)
                    (Sqlite_store.sql_text source_id)));
            ignore
              (Sqlite_store.exec db
                 (Printf.sprintf
                    "INSERT OR IGNORE INTO codemode_repl_blob_ref (session_id, hash) SELECT %s, hash FROM codemode_repl_blob_ref WHERE session_id = %s;"
                    (Sqlite_store.sql_text target_id)
                    (Sqlite_store.sql_text source_id)))
        | _ -> ())
    | _ -> ()

let repl_release_from_sql db ~session_id ~seq =
  repl_forget session_id;
  match
    Sqlite_store.query_one db [ "visible_seq" ]
      ("FROM codemode_repl_session WHERE session_id = "
      ^ Sqlite_store.sql_text session_id)
  with
  | Ok (Some [ Some visible ]) -> (
      match int_of_string_opt visible with
      | Some visible when visible >= seq ->
          repl_delete_persisted db session_id
      | _ -> ())
  | _ -> ()

(* projector.ts repl.fork for the fork paths that do not go
   through Session_deep.fork (run/mini, ACP): share the snapshot
   only when forked at or after its latest cell; an empty fork
   (through_seq None) is a no-op. *)
let repl_fork db ~source_id ~target_id ~through_seq =
  match through_seq with
  | None -> ()
  | Some through_seq -> repl_fork_sql db ~source_id ~target_id ~through_seq

(* Execution ownership seam: the runner marks a session active
   while it drains; revert stage/clear/commit reject busy
   sessions and move takes the inbox handoff for active ones. *)
let mark_active state session_id value =
  if value then Hashtbl.replace state.active session_id true
  else Hashtbl.remove state.active session_id

let is_active state session_id = Hashtbl.mem state.active session_id

let active_sessions state =
  Hashtbl.fold (fun id _ acc -> id :: acc) state.active []
  |> List.sort String.compare


(* --- persistence (session_inbox + session_v2 columns) --- *)

let persist_inbox_insert state (item : inbox_item) =
  match !(state.db) with
  | None -> ()
  | Some db ->
      ignore
        (Sqlite_store.exec db
           ("INSERT OR IGNORE INTO session_inbox (id, session_id, type, \
             payload, delivery, wake_on_restart, enqueued_seq, \
             time_created) VALUES ("
           ^ String.concat ", "
               [
                 Sqlite_store.sql_text item.id;
                 Sqlite_store.sql_text item.session_id;
                 Sqlite_store.sql_text item.kind;
                 Sqlite_store.sql_text (Json.to_string item.payload);
                 Sqlite_store.sql_text item.delivery;
                 (if item.wake_on_restart then "1" else "0");
                 string_of_int item.enqueued_seq;
                 Int64.to_string item.time_created;
               ]
           ^ ");"))

let persist_inbox_delete state id =
  match !(state.db) with
  | None -> ()
  | Some db ->
      ignore
        (Sqlite_store.exec db
           ("DELETE FROM session_inbox WHERE id = "
           ^ Sqlite_store.sql_text id ^ ";"))

let persist_inbox_delivery state (item : inbox_item) =
  match !(state.db) with
  | None -> ()
  | Some db ->
      ignore
        (Sqlite_store.exec db
           ("UPDATE session_inbox SET delivery = "
           ^ Sqlite_store.sql_text item.delivery
           ^ " WHERE id = " ^ Sqlite_store.sql_text item.id ^ ";"))

let persist_location state session_id (location : location) =
  match !(state.db) with
  | None -> ()
  | Some db ->
      ignore
        (Sqlite_store.exec db
           ("UPDATE session_v2 SET project_id = "
           ^ Sqlite_store.sql_text location.project_id
           ^ ", directory = " ^ Sqlite_store.sql_text location.directory
           ^ ", workspace_id = "
           ^ Sqlite_store.sql_text_opt location.workspace_id
           ^ ", path = " ^ Sqlite_store.sql_text_opt location.subpath
           ^ " WHERE id = " ^ Sqlite_store.sql_text session_id ^ ";"))

let persist_revert state session_id revert =
  match !(state.db) with
  | None -> ()
  | Some db ->
      let value =
        match revert with
        | None -> "NULL"
        | Some revert ->
            Sqlite_store.sql_text
              (Json.to_string
                 (Json.Object
                    [
                      ("messageID", Json.String revert.message_id);
                      ( "snapshot",
                        match revert.snapshot with
                        | Some id -> Json.String id
                        | None -> Json.Null );
                      ("files", Json.Array revert.files);
                    ]))
      in
      ignore
        (Sqlite_store.exec db
           ("UPDATE session_v2 SET revert = " ^ value ^ " WHERE id = "
           ^ Sqlite_store.sql_text session_id ^ ";"))

let persist_fork state session_id (parent_id, boundary_type, boundary_id) =
  match !(state.db) with
  | None -> ()
  | Some db ->
      ignore
        (Sqlite_store.exec db
           ("UPDATE session_v2 SET fork_session_id = "
           ^ Sqlite_store.sql_text parent_id
           ^ ", fork_boundary = "
           ^ Sqlite_store.sql_text
               (Json.to_string
                  (Json.Object
                     [
                       ("type", Json.String boundary_type);
                       ("messageID", Json.String boundary_id);
                     ]))
           ^ " WHERE id = " ^ Sqlite_store.sql_text session_id ^ ";"))

(* Load durable inbox/location/fork/revert state; write-through
   starts for every later mutation. *)
let attach_db state db =
  state.db := Some db;
  (match
     Sqlite_store.query db
       [ "id"; "session_id"; "type"; "payload"; "delivery"; "enqueued_seq";
         "time_created"; "wake_on_restart" ]
       "FROM session_inbox ORDER BY enqueued_seq ASC"
   with
   | Ok rows ->
       List.iter
         (function
           | [ Some id; Some session_id; Some kind; Some payload;
               Some delivery; Some seq; Some created; wake ] ->
               let enqueued_seq =
                 Option.value (int_of_string_opt seq) ~default:0
               in
               if enqueued_seq >= !(state.next_seq) then
                 state.next_seq := enqueued_seq + 1;
               if
                 not
                   (List.exists
                      (fun (item : inbox_item) -> item.id = id)
                      !(state.inbox))
               then
                 state.inbox :=
                   !(state.inbox)
                   @ [
                       {
                         id;
                         session_id;
                         kind;
                         payload =
                           (match Json.parse payload with
                            | Ok json -> json
                            | Error _ -> Json.Null);
                         delivery;
                         time_created =
                           Option.value (Int64.of_string_opt created)
                             ~default:0L;
                         admitted_after = 0;
                         enqueued_seq;
                         wake_on_restart = wake = Some "1";
                       };
                     ]
           | _ -> ())
         rows
   | Error _ -> ());
  match
    Sqlite_store.query db
      [ "id"; "project_id"; "directory"; "workspace_id"; "path";
        "fork_session_id"; "fork_boundary"; "revert" ]
      "FROM session_v2"
  with
  | Ok rows ->
      List.iter
        (function
          | [ Some id; Some project_id; Some directory; workspace_id;
              subpath; fork_session_id; fork_boundary; revert ] ->
              Hashtbl.replace state.locations id
                { directory; workspace_id; project_id; subpath };
              (match (fork_session_id, fork_boundary) with
               | Some parent_id, Some boundary -> (
                   match Json.parse boundary with
                   | Ok (Json.Object fields) -> (
                       match
                         ( List.assoc_opt "type" fields,
                           List.assoc_opt "messageID" fields )
                       with
                       | Some (Json.String t), Some (Json.String m) ->
                           Hashtbl.replace state.forks id (parent_id, t, m)
                       | _ -> ())
                   | _ -> ())
               | _ -> ());
              (match revert with
               | Some text -> (
                   match Json.parse text with
                   | Ok (Json.Object fields) -> (
                       match List.assoc_opt "messageID" fields with
                       | Some (Json.String message_id) ->
                           let files =
                             match List.assoc_opt "files" fields with
                             | Some (Json.Array files) -> files
                             | _ -> []
                           in
                           let snapshot =
                             match List.assoc_opt "snapshot" fields with
                             | Some (Json.String id) -> Some id
                             | _ -> None
                           in
                           Hashtbl.replace state.reverts id
                             { message_id; snapshot; files }
                       | _ -> ())
                   | _ -> ())
               | None -> ())
          | _ -> ())
        rows
  | Error _ -> ()

(* --- location / fork / revert accessors --- *)

let location_of state session_id = Hashtbl.find_opt state.locations session_id

let set_location state session_id location =
  Hashtbl.replace state.locations session_id location

let fork_of state session_id = Hashtbl.find_opt state.forks session_id
let revert_of state session_id = Hashtbl.find_opt state.reverts session_id

let revert_json revert =
  Json.Object
    ([
       ("messageID", Json.String revert.message_id);
       ("files", Json.Array revert.files);
     ]
    @
    match revert.snapshot with
    | Some id -> [ ("snapshot", Json.String id) ]
    | None -> [])

(* --- inbox (session/inbox.ts) --- *)

let inbox_item_json item =
  Json.Object
    [
      ("id", Json.String item.id);
      ("sessionID", Json.String item.session_id);
      ( "time",
        Json.Object
          [ ("created", Json.Number (Int64.to_string item.time_created)) ] );
      ("type", Json.String item.kind);
      ("payload", item.payload);
      ("delivery", Json.String item.delivery);
    ]

(* PublicInboxInfo (protocol/src/groups/session.ts) is
   SessionInbox.User | Synthetic | Compaction | PublicMove
   (schema/src/session-inbox.ts): only move has a Public variant
   (payload.location is Location.PublicRef, the stored
   Location.Ref minus workspaceID), but every payload is a
   closed Struct, so the session.inbox.list response rebuilds
   each payload in schema shape and drops excess a foreign
   writer stored (attach_db loads payloads verbatim):
   move { location: { directory }, projectID, subpath? };
   user = Prompt.fields { text, files?, agents?, skills? }
   (schema/src/prompt.ts) plus metadata?; synthetic
   { text, description?, metadata? }; compaction {}.
   metadata is Record String Unknown: opaque, kept verbatim.
   Nested user attachments shape likewise (FileAttachment /
   media variant fields, FileSource, Agent/SkillAttachment,
   PromptMention). inbox_item_json stays the full encoding for
   the session.inbox.enqueued event item (SessionInbox.Item)
   and persistence; the stored payload is not mutated. A
   payload too malformed to shape (move without string
   directory/projectID, user/synthetic without string text)
   rides verbatim except a move location still loses
   workspaceID; nothing is invented and the list never fails
   on one bad row. *)
let public_inbox_item_json item =
  let field fields name = List.assoc_opt name fields in
  let string_field fields name =
    match field fields name with
    | Some (Json.String value) -> Some value
    | _ -> None
  in
  let opt_string fields name =
    match string_field fields name with
    | Some value -> [ (name, Json.String value) ]
    | None -> []
  in
  let opt_metadata fields =
    match field fields "metadata" with
    | Some (Json.Object _ as metadata) -> [ ("metadata", metadata) ]
    | _ -> []
  in
  let shape_mention value =
    match value with
    | Json.Object fields -> (
        match
          (field fields "start", field fields "end", string_field fields "text")
        with
        | Some (Json.Number _ as start), Some (Json.Number _ as end_),
          Some text ->
            Json.Object
              [
                ("start", start);
                ("end", end_);
                ("text", Json.String text);
              ]
        | _ -> value)
    | other -> other
  in
  let opt_mention fields =
    match field fields "mention" with
    | Some mention -> [ ("mention", shape_mention mention) ]
    | None -> []
  in
  let shape_source value =
    match value with
    | Json.Object fields -> (
        match string_field fields "type" with
        | Some "inline" -> Json.Object [ ("type", Json.String "inline") ]
        | Some "uri" ->
            Json.Object
              ([ ("type", Json.String "uri") ] @ opt_string fields "uri")
        | _ -> value)
    | other -> other
  in
  let shape_file value =
    match value with
    | Json.Object fields ->
        Json.Object
          (opt_string fields "data" @ opt_string fields "mime"
          @ (match field fields "source" with
             | Some source -> [ ("source", shape_source source) ]
             | None -> [])
          @ opt_string fields "name" @ opt_string fields "description"
          @ opt_mention fields
          (* MediaFileAttachment variant fields, kept when a
             stored row carries them instead of inline data. *)
          @ opt_string fields "uri"
          @ (match field fields "bytes" with
             | Some (Json.Number _ as bytes) -> [ ("bytes", bytes) ]
             | _ -> [])
          @ (match field fields "width" with
             | Some (Json.Number _ as width) -> [ ("width", width) ]
             | _ -> [])
          @ match field fields "height" with
            | Some (Json.Number _ as height) -> [ ("height", height) ]
            | _ -> [])
    | other -> other
  in
  let shape_agent value =
    match value with
    | Json.Object fields ->
        Json.Object (opt_string fields "name" @ opt_mention fields)
    | other -> other
  in
  let shape_skill value =
    match value with
    | Json.Object fields ->
        Json.Object
          (opt_string fields "id" @ opt_string fields "name"
         @ opt_string fields "text" @ opt_mention fields)
    | other -> other
  in
  let opt_array fields name shape =
    match field fields name with
    | Some (Json.Array items) ->
        [ (name, Json.Array (List.map shape items)) ]
    | _ -> []
  in
  let payload =
    match (item.kind, item.payload) with
    | "move", Json.Object fields -> (
        let directory =
          match field fields "location" with
          | Some (Json.Object location) -> string_field location "directory"
          | _ -> None
        in
        match (directory, string_field fields "projectID") with
        | Some directory, Some project_id ->
            Json.Object
              ([
                 ( "location",
                   Json.Object [ ("directory", Json.String directory) ] );
                 ("projectID", Json.String project_id);
               ]
              @ opt_string fields "subpath")
        | _ ->
            Json.Object
              (List.map
                 (fun (name, value) ->
                   match (name, value) with
                   | "location", Json.Object location ->
                       ( name,
                         Json.Object
                           (List.filter
                              (fun (key, _) -> key <> "workspaceID")
                              location) )
                   | _ -> (name, value))
                 fields))
    | "user", Json.Object fields -> (
        match string_field fields "text" with
        | Some text ->
            Json.Object
              ([ ("text", Json.String text) ]
              @ opt_array fields "files" shape_file
              @ opt_array fields "agents" shape_agent
              @ opt_array fields "skills" shape_skill
              @ opt_metadata fields)
        | None -> item.payload)
    | "synthetic", Json.Object fields -> (
        match string_field fields "text" with
        | Some text ->
            Json.Object
              ([ ("text", Json.String text) ]
              @ opt_string fields "description" @ opt_metadata fields)
        | None -> item.payload)
    | "compaction", Json.Object _ -> Json.Object []
    | _ -> item.payload
  in
  inbox_item_json { item with payload }

let inbox_list state session_id =
  List.filter (fun (item : inbox_item) -> item.session_id = session_id) !(state.inbox)

let find_inbox state id =
  List.find_opt (fun item -> item.id = id) !(state.inbox)

let remove_inbox state id =
  state.inbox := List.filter (fun item -> item.id <> id) !(state.inbox);
  persist_inbox_delete state id

let rec message_json_of_json = function
  | Json.Null -> Message.Null
  | Json.Bool value -> Message.Bool value
  | Json.Number raw -> (
      match int_of_string_opt raw with
      | Some value -> Message.Int value
      | None -> (
          match float_of_string_opt raw with
          | Some value -> Message.Float value
          | None -> Message.String raw))
  | Json.String value -> Message.String value
  | Json.Array values -> Message.Array (List.map message_json_of_json values)
  | Json.Object fields ->
      Message.Object
        (List.map
           (fun (name, value) -> (name, message_json_of_json value))
           fields)

(* Promote admitted user/synthetic inbox items into the session
   history, in enqueue order, idempotent by message id. Admission
   alone is not delivery: background-result notices, resume:false
   prompts and command-child prompts sat in the inbox forever
   while history loads never read it, so the model never saw the
   result it was promised. Compaction/move controls stay queued
   for their own boundary consumers. Returns how many landed. *)
(* session/inbox.ts plan: a step boundary ([`Steer]) promotes
   steers only -- queued prompts stay parked; the idle boundary
   ([`Input]) also promotes one queued prompt when no steers
   are waiting. *)
(* Cross-process inbox visibility (user 2026-12-31: steer felt
   like queue): the original's execution lives in one shared
   server, so a steer admitted from any terminal is in the one
   inbox the runner promotes from. Here each terminal process
   holds its own in-memory inbox loaded once at attach_db; a
   steer admitted by a second terminal persisted to
   session_inbox but the driving process never re-read it, so
   promotion at step boundaries missed it and it only ran as a
   fresh turn after the owner settled -- a fake steer. Reload
   this session's durable rows before promoting: merge rows
   admitted by other processes and take their delivery changes.
   Memory-only rows (admitted before attach) stay. *)
let reload_inbox_locked state session_id =
  match !(state.db) with
  | None -> ()
  | Some db -> (
      match
        Sqlite_store.query db
          [ "id"; "session_id"; "type"; "payload"; "delivery";
            "enqueued_seq"; "time_created"; "wake_on_restart" ]
          ("FROM session_inbox WHERE session_id = "
          ^ Sqlite_store.sql_text session_id
          ^ " ORDER BY enqueued_seq ASC")
      with
      | Error _ -> ()
      | Ok rows ->
          List.iter
            (function
              | [ Some id; Some sid; Some kind; Some payload;
                  Some delivery; Some seq; Some created; wake ] ->
                  let enqueued_seq =
                    Option.value (int_of_string_opt seq) ~default:0
                  in
                  if enqueued_seq >= !(state.next_seq) then
                    state.next_seq := enqueued_seq + 1;
                  (match
                     List.find_opt
                       (fun (item : inbox_item) -> item.id = id)
                       !(state.inbox)
                   with
                  | Some existing -> existing.delivery <- delivery
                  | None ->
                      state.inbox :=
                        !(state.inbox)
                        @ [
                            {
                              id;
                              session_id = sid;
                              kind;
                              payload =
                                (match Json.parse payload with
                                | Ok json -> json
                                | Error _ -> Json.Null);
                              delivery;
                              time_created =
                                Option.value
                                  (Int64.of_string_opt created)
                                  ~default:0L;
                              admitted_after = 0;
                              enqueued_seq;
                              wake_on_restart = wake = Some "1";
                            };
                          ])
              | _ -> ())
            rows)

let promote_inbox_locked ?(reach = `Steer) state (session : Session.t) =
  reload_inbox_locked state session.Session.id;
  let pending =
    inbox_list state session.Session.id
    |> List.filter (fun item ->
           item.kind = "user" || item.kind = "synthetic")
    |> List.sort (fun a b -> compare a.enqueued_seq b.enqueued_seq)
  in
  let steers =
    List.filter (fun item -> item.delivery = "steer") pending
  in
  let items =
    if steers <> [] then steers
    else
      match reach with
      | `Steer -> []
      | `Input -> (
          match
            List.find_opt (fun item -> item.delivery = "queue") pending
          with
          | Some item -> [ item ]
          | None -> [])
  in
  let promoted = ref 0 in
  List.iter
    (fun item ->
      let text =
        match Json.find "text" item.payload with
        | Some (Json.String text) -> Some text
        | _ -> None
      in
      (match text with
       | None -> ()
       | Some text ->
           let already =
             Session.history session
             |> List.exists (fun message -> Message.id message = item.id)
           in
           if not already then begin
             let metadata =
               match Json.find "metadata" item.payload with
               | Some (Json.Object fields) ->
                   Some
                     (List.map
                        (fun (name, value) ->
                          (name, message_json_of_json value))
                        fields)
               | _ -> None
             in
             let extra =
               match item.payload with
               | Json.Object fields ->
                   fields
                   |> List.filter (fun (name, _) ->
                          not
                            (List.mem name
                               [
                                 "text";
                                 "metadata";
                                 "description";
                                 "files";
                                 "agents";
                                 "skills";
                               ]))
                   |> List.map (fun (name, value) ->
                          (name, message_json_of_json value))
               | _ -> []
             in
             let base =
               {
                 Message.id = item.id;
                 metadata;
                 time_created = item.time_created;
                 extra;
               }
             in
             let message =
               if item.kind = "synthetic" then
                 Message.Synthetic
                   {
                     base;
                     text;
                     description =
                       (match Json.find "description" item.payload with
                        | Some (Json.String description) -> Some description
                        | _ -> None);
                   }
               else
                 Message.User
                   {
                     base;
                     text;
                     files =
                       (match Json.find "files" item.payload with
                        | Some (Json.Array files) when files <> [] ->
                            Some (List.map message_json_of_json files)
                        | _ -> None);
                     agents =
                       (match Json.find "agents" item.payload with
                        | Some (Json.Array agents) when agents <> [] ->
                            Some (List.map message_json_of_json agents)
                        | _ -> None);
                     skills =
                       (match Json.find "skills" item.payload with
                        | Some (Json.Array skills) when skills <> [] ->
                            Some (List.map message_json_of_json skills)
                        | _ -> None);
                   }
             in
             ignore (Session.add_message session message);
             incr promoted
           end);
      remove_inbox state item.id)
    items;
  !promoted

let admit_locked ?(wake_on_restart = false) state ~time_created ~session_id ~id ~kind ~payload ~delivery
    ~admitted_after =
  (* Idempotent by id: a prompt parked by queue_submitted and
     re-admitted by a second drain/ask path must not land in
     the inbox twice and replay as a duplicate user message. *)
  match
    List.find_opt (fun (item : inbox_item) -> item.id = id) !(state.inbox)
  with
  | Some existing -> existing
  | None ->
  (* enqueued_seq is unique per session in the durable table;
     two terminal processes starting from the same next_seq
     would collide and INSERT OR IGNORE would silently drop
     the second admission (the steer never lands). Allocate
     past the durable maximum for this session. *)
  let durable_max =
    match !(state.db) with
    | None -> 0
    | Some db -> (
        match
          Sqlite_store.query db [ "COALESCE(MAX(enqueued_seq), 0)" ]
            ("FROM session_inbox WHERE session_id = "
            ^ Sqlite_store.sql_text session_id)
        with
        | Ok ([ Some value ] :: _) ->
            Option.value (int_of_string_opt value) ~default:0
        | _ -> 0)
  in
  let enqueued_seq = max !(state.next_seq) (durable_max + 1) in
  state.next_seq := enqueued_seq + 1;
  let item =
    {
      id;
      session_id;
      kind;
      payload;
      delivery;
      time_created;
      admitted_after;
      enqueued_seq;
      wake_on_restart;
    }
  in
  state.inbox := !(state.inbox) @ [ item ];
  persist_inbox_insert state item;
  item

(* inbox.ts serialized: admit/promote/cancel/change are atomic
   per session; a global lock is the conservative equivalent. *)
let with_inbox_lock state f =
  Mutex.lock state.inbox_mutex;
  match f () with
  | result -> Mutex.unlock state.inbox_mutex; result
  | exception exn -> Mutex.unlock state.inbox_mutex; raise exn

let promote_inbox ?reach state session =
  with_inbox_lock state (fun () -> promote_inbox_locked ?reach state session)

(* Execution drain: user/synthetic input still waiting for a
   boundary (steer or queue) after a turn settles. *)
let has_pending_input state session_id =
  with_inbox_lock state (fun () ->
      reload_inbox_locked state session_id;
      inbox_list state session_id
      |> List.exists (fun item ->
             item.kind = "user" || item.kind = "synthetic"))

(* session.hook("prompt") subscribers (the Console watches
   streak reset), installed by the CLI wiring. *)
let prompt_hook : (string -> unit) ref = ref (fun _ -> ())

let admit ?wake_on_restart state ~session_id ~id ~kind ~payload ~delivery
    ~admitted_after =
  let item =
    with_inbox_lock state (fun () ->
        admit_locked ?wake_on_restart state
          ~time_created:(Message.now_ms ()) ~session_id ~id ~kind ~payload
          ~delivery ~admitted_after)
  in
  if kind = "user" then (try !prompt_hook session_id with _ -> ());
  item

(* synthetic.ts: after admit, mark wake_on_restart so a wake lost
   to shutdown/crash replays on next boot until delivered. *)
let set_wake_on_restart state ~session_id ~id =
  match find_inbox state id with
  | Some item when item.session_id = session_id && item.kind = "synthetic" ->
      item.wake_on_restart <- true;
      (match !(state.db) with
       | None -> ()
       | Some db ->
           ignore
             (Sqlite_store.exec db
                ("UPDATE session_inbox SET wake_on_restart = 1 WHERE id = "
                ^ Sqlite_store.sql_text id ^ " AND session_id = "
                ^ Sqlite_store.sql_text session_id
                ^ " AND type = 'synthetic';")))
  | _ -> ()

(* TUI pending admission already stamped the entry; the inbox item
   carries that same admit time so promote/dequeue agree. *)
let admit_at state ~time_created ~session_id ~id ~kind ~payload ~delivery
    ~admitted_after =
  with_inbox_lock state (fun () ->
      admit_locked state ~time_created ~session_id ~id ~kind ~payload
        ~delivery ~admitted_after)

(* Cancel: unavailable items are a no-op (the handler swallows
   InboxConflictError); only an own pending item is removed. *)
let cancel_inbox state ~session_id ~inbox_id =
  match find_inbox state inbox_id with
  | Some item when item.session_id = session_id -> remove_inbox state inbox_id
  | _ -> ()

(* Delivery change only applies from the opposite mode
   (projectDeliveryChanged); same-mode or unavailable items
   conflict. *)
let change_delivery state ~session_id ~inbox_id ~delivery =
  match find_inbox state inbox_id with
  | Some item when item.session_id = session_id && item.delivery <> delivery ->
      item.delivery <- delivery;
      persist_inbox_delivery state item;
      Ok ()
  | _ -> Error ()

(* --- fork (Session.fork + projector) --- *)

(* projector.ts forkTitle *)
let fork_title = function
  | None -> None
  | Some title -> (
      let suffix = " (fork #" in
      let rec find i =
        if i + String.length suffix > String.length title then None
        else if String.sub title i (String.length suffix) = suffix then
          Some i
        else find (i + 1)
      in
      match find 0 with
      | Some i
        when String.length title > i + String.length suffix
             && title.[String.length title - 1] = ')' ->
          let digits =
            String.sub title
              (i + String.length suffix)
              (String.length title - i - String.length suffix - 1)
          in
          if
            digits <> ""
            && String.for_all (fun c -> c >= '0' && c <= '9') digits
          then
            Some
              (String.sub title 0 i
              ^ " (fork #"
              ^ string_of_int (int_of_string digits + 1)
              ^ ")")
          else Some (title ^ " (fork #1)")
      | _ -> Some (title ^ " (fork #1)"))

(* Forks copy only settled history: assistant messages need
   time.completed (shell/compaction running variants are not
   modelled in Message.t yet). *)
let is_settled = function
  | Message.Assistant m -> m.time_completed <> None
  | _ -> true

(* projector.ts fork copy: row.data verbatim (unknown fields
   included, via base.extra + the sqlite merge of the source
   row), except a compaction's metadata loses subagents/
   background (the fork owns neither) and its keepID remaps to
   the copied message's new id. [id_map] maps copied source ids
   to their fork ids. *)
let copy_message ?(id_map = []) new_id message =
  let base (b : Message.base) =
    let b = { b with Message.id = new_id } in
    match message with
    | Message.Compaction _ -> (
        match b.metadata with
        | None -> b
        | Some fields ->
            let fields =
              List.filter_map
                (fun (name, value) ->
                  if name = "subagents" || name = "background" then None
                  else if name = "keepID" then
                    match value with
                    | Message.String keep_id -> (
                        match List.assoc_opt keep_id id_map with
                        | Some forked ->
                            Some (name, Message.String forked)
                        | None -> Some (name, value))
                    | _ -> Some (name, value)
                  else Some (name, value))
                fields
            in
            {
              b with
              metadata = (if fields = [] then None else Some fields);
            })
    | _ -> b
  in
  match message with
  | Message.User m -> Message.User { m with base = base m.base }
  | Message.Assistant m -> Message.Assistant { m with base = base m.base }
  | Message.System m -> Message.System { m with base = base m.base }
  | Message.Synthetic m -> Message.Synthetic { m with base = base m.base }
  | Message.AgentSelected m ->
      Message.AgentSelected { m with base = base m.base }
  | Message.ModelSelected m ->
      Message.ModelSelected { m with base = base m.base }
  | Message.Idle m -> Message.Idle { m with base = base m.base }
  | Message.Compaction m -> Message.Compaction { m with base = base m.base }
  | Message.LocationSwitched m ->
      Message.LocationSwitched { m with base = base m.base }
  | Message.Skill m -> Message.Skill { m with base = base m.base }
  | Message.Shell m -> Message.Shell { m with base = base m.base }

type fork_error =
  | Fork_message_not_found of string
  | Fork_empty

(* Create the fork session in [store]: parentID stays null, the
   fork boundary is recorded, agent/model/title/location inherit
   from the source, copied messages get fresh ids
   msg_<ascending>_<seq> like the projector's forkedID. *)
let fork state store ~session_id ~before ~default_location =
  match Session_store.get store session_id with
  | None -> Error `Session_not_found
  | Some parent -> (
      let history = Session.history parent in
      let boundary =
        match before with
        | Some message_id ->
            List.find_opt
              (fun message -> Message.id message = message_id)
              history
            |> Option.map (fun message -> (message, "before"))
        | None ->
            (match List.rev history with
             | last :: _ -> Some (last, "through")
             | [] -> None)
      in
      match (boundary, before) with
      | None, Some message_id -> Error (`Fork (Fork_message_not_found message_id))
      | None, None -> Error (`Fork Fork_empty)
      | Some (boundary_message, boundary_type), _ ->
          let boundary_id = Message.id boundary_message in
          let copied =
            let rec take acc = function
              | [] -> List.rev acc
              | message :: rest ->
                  if Message.id message = boundary_id then
                    if boundary_type = "through" then
                      List.rev (message :: acc)
                    else List.rev acc
                  else take (message :: acc) rest
            in
            take [] history |> List.filter is_settled
          in
          let forked =
            Session.create_new ?agent:parent.Session.agent
              ?model:parent.Session.model
              ?title:(fork_title parent.Session.title) ()
          in
          let event_id = Message.create_id () in
          (* projector.ts forkedID(row.seq): the suffix is the
             parent message's durable seq, gaps included, not the
             copy index. Fall back to the index only when the
             parent row is not persisted (in-memory sessions). *)
          let forked_ids =
            List.mapi
              (fun index message ->
                (* Original seq is 1-based; our stored seq is
                   0-based, so the forkedID suffix is seq+1
                   (dual-serve v2.5.1, par136). *)
                let seq =
                  (match !(state.db) with
                   | Some db -> (
                       match
                         Sqlite_store.message_seq db session_id
                           (Message.id message)
                       with
                       | Some seq -> seq
                       | None -> index)
                   | None -> index)
                  + 1
                in
                (Message.id message, Printf.sprintf "%s_%d" event_id seq))
              copied
          in
          List.iter2
            (fun message (_, new_id) ->
              (match !(state.db) with
               | Some db ->
                   Sqlite_store.note_fork_copy db ~new_id
                     ~source_session_id:session_id
                     ~source_message_id:(Message.id message)
               | None -> ());
              ignore
                (Session.add_message forked
                   (copy_message ~id_map:forked_ids new_id message)))
            copied forked_ids;
          (* Fork creation time is now, not the last copied
             message's touch. *)
          Session.touch forked;
          forked.Session.fork <-
            Some
              {
                Session.sessionID = session_id;
                boundary_type;
                boundary_messageID = boundary_id;
              };
          forked.Session.projectID <- parent.Session.projectID;
          forked.Session.location <- parent.Session.location;
          forked.Session.subpath <- parent.Session.subpath;
          forked.Session.metadata <- parent.Session.metadata;
          (* projector.ts projectFork: permission inherits too. *)
          forked.Session.permissions <- parent.Session.permissions;
          ignore (Session_store.put store forked);
          Hashtbl.replace state.forks (Session.id forked)
            (session_id, boundary_type, boundary_id);
          persist_fork state (Session.id forked)
            (session_id, boundary_type, boundary_id);
          (match !(state.db) with
           | Some db ->
               (* copiedSeq is the durable seq of the last copied
                  message (projector.ts), not a count: settled
                  filtering and seq gaps make them differ. *)
               let copied_seq =
                 match List.rev copied with
                 | last :: _ -> (
                     match
                       Sqlite_store.message_seq db session_id
                         (Message.id last)
                     with
                     | Some seq -> seq
                     | None -> List.length copied - 1)
                 | [] -> -1
               in
               Sqlite_store.instruction_fork_seed db ~parent_id:session_id
                 ~child_id:(Session.id forked) ~copied_seq;
               repl_fork_sql db ~source_id:session_id
                 ~target_id:(Session.id forked) ~through_seq:copied_seq
           | None -> ());
          let location =
            Option.value (location_of state session_id)
              ~default:
                {
                  directory = parent.Session.location.directory;
                  workspace_id = parent.Session.location.workspaceID;
                  project_id = parent.Session.projectID;
                  subpath = parent.Session.subpath;
                }
          in
          ignore default_location;
          set_location state (Session.id forked) location;
          persist_location state (Session.id forked) location;
          Ok forked)

(* --- move (session/move.ts) --- *)

type move_error =
  | Destination_not_found of string
  | Destination_not_directory of string

let expand_home home input =
  if input = "~" then home
  else if String.length input >= 2 && String.sub input 0 2 = "~/" then
    Filename.concat home (String.sub input 2 (String.length input - 2))
  else input

let normalize_path path =
  let absolute =
    if Filename.is_relative path then Filename.concat (Sys.getcwd ()) path
    else path
  in
  let parts = String.split_on_char '/' absolute in
  let rec go acc = function
    | [] -> List.rev acc
    | ("" | ".") :: rest -> go acc rest
    | ".." :: rest -> go (match acc with _ :: tail -> tail | [] -> []) rest
    | part :: rest -> go (part :: acc) rest
  in
  "/" ^ String.concat "/" (go [] parts)

let rec find_git_root directory =
  if Sys.file_exists (Filename.concat directory ".git") then Some directory
  else
    let parent = Filename.dirname directory in
    if parent = directory then None else find_git_root parent

(* session.ts create / transfer.ts import: subpath is the location
   directory relative to the project (git root) directory, "" at
   the root itself. Info omits the empty subpath; the created
   event carries it. *)
let subpath_of_directory directory =
  let directory = normalize_path directory in
  (* A scratch folder is its own project root even when the
     data directory sits inside a git checkout. *)
  let project_directory =
    if Project_id.scratch_id directory <> None then directory
    else Option.value (find_git_root directory) ~default:directory
  in
  if directory = project_directory then ""
  else
    String.sub directory
      (String.length project_directory + 1)
      (String.length directory - String.length project_directory - 1)

(* resolveDestination: trim, ~ expansion, relative against the
   session directory, stat checks, project + subpath resolve. *)
let resolve_destination ~session_directory ~home input =
  let input = String.trim input in
  let expanded = expand_home home input in
  let directory =
    normalize_path
      (if Filename.is_relative expanded then
         Filename.concat session_directory expanded
       else expanded)
  in
  if not (Sys.file_exists directory) then
    Error (Destination_not_found directory)
  else if not (Sys.is_directory directory) then
    Error (Destination_not_directory directory)
  else
    let project_directory =
      if Project_id.scratch_id directory <> None then directory
      else Option.value (find_git_root directory) ~default:directory
    in
    let subpath =
      if directory = project_directory then None
      else
        Some
          (String.sub directory
             (String.length project_directory + 1)
             (String.length directory - String.length project_directory - 1))
    in
    Ok
      {
        directory;
        workspace_id = None;
        project_id = Project_id.resolve directory;
        subpath;
      }

let move_payload location =
  Json.Object
    [
      ( "location",
        Json.Object [ ("directory", Json.String location.directory) ] );
      ("projectID", Json.String location.project_id);
    ]
    |> fun fields ->
    match location.subpath with
    | Some subpath ->
        (match fields with
         | Json.Object fields ->
             Json.Object (fields @ [ ("subpath", Json.String subpath) ])
         | other -> other)
    | None -> fields

(* session.moved subscribers (the browser attachment close),
   installed by the CLI wiring. *)
let moved_hook : (string -> unit) ref = ref (fun _ -> ())

(* Apply a move now (idle session or unavailable source): pending
   move items are cancelled first, as in move.ts. *)
let apply_move state ~session_id location =
  List.iter
    (fun (item : inbox_item) ->
      if item.session_id = session_id && item.kind = "move" then
        persist_inbox_delete state item.id)
    !(state.inbox);
  state.inbox :=
    List.filter
      (fun (item : inbox_item) -> not (item.session_id = session_id && item.kind = "move"))
      !(state.inbox);
  set_location state session_id location;
  persist_location state session_id location;
  Session_execution.notify_moved session_id;
  (try !moved_hook session_id with _ -> ())

(* --- revert (session/revert.ts + projector) --- *)

type revert_error = Revert_busy | Revert_message_not_found of string

let stage_revert state store ~session_id ~message_id ?(files = true) () =
  if is_active state session_id then Error Revert_busy
  else
    match Session_store.get store session_id with
    | None -> Error (Revert_message_not_found message_id)
    | Some session ->
        let history = Session.history session in
        let boundary =
          let rec find i = function
            | [] -> None
            | message :: rest ->
                if Message.id message = message_id then Some i
                else find (i + 1) rest
          in
          find 0 history
        in
        (match boundary with
        | None -> Error (Revert_message_not_found message_id)
        | Some boundary ->
            (* revert.ts plan: assistant messages after the boundary,
               first snapshot.start per file wins *)
            let plan =
              List.filteri (fun i _ -> i > boundary) history
              |> List.fold_left
                   (fun acc message ->
                     match message with
                     | Message.Assistant
                         {
                           snapshot =
                             Some { Message.start = Some start; files; _ };
                           _;
                         } ->
                         List.fold_left
                           (fun acc file ->
                             if List.mem_assoc file acc then acc
                             else acc @ [ (file, start) ])
                           acc
                           (Option.value files ~default:[])
                     | _ -> acc)
                   []
            in
            let snapshot_service = !(state.snapshot) in
            let original =
              match session.Session.revert with
              | Some { Session.snapshot = Some _ as staged; _ } -> staged
              | _ -> (
                  match snapshot_service with
                  | Some service -> Snapshot.capture service
                  | None -> None)
            in
            let restore =
              let previous =
                match (original, session.Session.revert) with
                | Some original, Some staged ->
                    Option.value staged.Session.files ~default:[]
                    |> List.filter_map (fun file ->
                           match Json.find "file" file with
                           | Some (Json.String path) -> Some (path, original)
                           | _ -> None)
                | _ -> []
              in
              if files then
                List.fold_left
                  (fun acc (path, tree) ->
                    (path, tree) :: List.remove_assoc path acc)
                  previous plan
              else previous
            in
            (match snapshot_service with
            | Some service when restore <> [] ->
                ignore (Snapshot.restore service restore)
            | _ -> ());
            let paths = if files then List.map fst plan else [] in
            let files_json =
              match (snapshot_service, original) with
              | Some service, Some original -> (
                  let current =
                    Option.value (Snapshot.capture service) ~default:original
                  in
                  match
                    Snapshot.diff service ~from:original ~to_:current
                      ~paths ()
                  with
                  | Ok diffs ->
                      List.map
                        (fun (diff : Tool_edit.file_diff) ->
                          Json.Object
                            [
                              ("file", Json.String diff.file);
                              ("patch", Json.String diff.patch);
                              ( "additions",
                                Json.Number (string_of_int diff.additions) );
                              ( "deletions",
                                Json.Number (string_of_int diff.deletions) );
                              ( "status",
                                Json.String
                                  (Tool_edit.status_to_string diff.status) );
                            ])
                        diffs
                  | Error _ -> [])
              | _ -> []
            in
            let revert =
              { message_id; snapshot = original; files = files_json }
            in
            Hashtbl.replace state.reverts session_id revert;
            persist_revert state session_id (Some revert);
            session.Session.revert <-
              Some
                {
                  Session.messageID = message_id;
                  partID = None;
                  snapshot = original;
                  files = Some files_json;
                };
            Session.touch session;
            repl_cancel session_id;
            repl_forget session_id;
            Ok revert)

let clear_revert state store ~session_id =
  if is_active state session_id then Error Revert_busy
  else begin
    (* revert.ts clear: restore staged files from the original
       snapshot before publishing Cleared. *)
    (match (!(state.snapshot), Session_store.get store session_id) with
     | Some service, Some session -> (
         match session.Session.revert with
         | Some staged -> (
             match staged.Session.snapshot with
             | Some original ->
                 let files =
                   Option.value staged.Session.files ~default:[]
                   |> List.filter_map (fun file ->
                          match Json.find "file" file with
                          | Some (Json.String path) -> Some (path, original)
                          | _ -> None)
                 in
                 if files <> [] then ignore (Snapshot.restore service files)
             | None -> ())
         | None -> ())
     | _ -> ());
    Hashtbl.remove state.reverts session_id;
    persist_revert state session_id None;
    (match Session_store.get store session_id with
     | Some session ->
         session.Session.revert <- None;
         Session.touch session
     | None -> ());
    repl_forget session_id;
    Ok ()
  end

(* Commit: delete messages at/after the boundary and inbox items
   enqueued after it, clear the staged revert. No-op when nothing
   is staged. *)
let commit_revert state store ~session_id =
  if is_active state session_id then Error Revert_busy
  else
    (* fall back to the staged revert on the session object: the
       TUI stages through a throwaway deep state, so this state's
       table may not hold it, but the boundary is recorded on the
       session and admission must still truncate there *)
    let staged =
      match revert_of state session_id with
      | Some _ as found -> found
      | None -> (
          match Session_store.get store session_id with
          | Some session -> (
              match session.Session.revert with
              | Some revert ->
                  Some
                    {
                      message_id = revert.Session.messageID;
                      snapshot = revert.Session.snapshot;
                      files =
                        Option.value revert.Session.files ~default:[];
                    }
              | None -> None)
          | None -> None)
    in
    match staged with
    | None -> Ok ()
    | Some revert -> (
        match Session_store.get store session_id with
        | None ->
            Hashtbl.remove state.reverts session_id;
            persist_revert state session_id None;
            Ok ()
        | Some session ->
            let history = Session.history session in
            let boundary_index =
              let rec find i = function
                | [] -> None
                | message :: rest ->
                    if Message.id message = revert.message_id then Some i
                    else find (i + 1) rest
              in
              find 0 history
            in
            (match boundary_index with
             | Some index ->
                 (match !(state.db) with
                  | Some db -> (
                      match
                        Sqlite_store.message_seq db session_id
                          revert.message_id
                      with
                      | Some seq ->
                          repl_release_from_sql db ~session_id ~seq
                      | None -> repl_forget session_id)
                  | None -> repl_forget session_id);
                 let kept =
                   List.filteri (fun i _ -> i < index) history
                 in
                 session.Session.messages_rev <- List.rev kept;
                 List.iter
                   (fun (item : inbox_item) ->
                     if
                       item.session_id = session_id
                       && item.admitted_after > index
                     then persist_inbox_delete state item.id)
                   !(state.inbox);
                 state.inbox :=
                   List.filter
                     (fun (item : inbox_item) ->
                       not
                         (item.session_id = session_id
                         && item.admitted_after > index))
                     !(state.inbox)
             | None -> ());
            Hashtbl.remove state.reverts session_id;
            persist_revert state session_id None;
            session.Session.revert <- None;
            Session.touch session;
            Ok ())

(* Compaction admission (session/session.ts compact over
   session/inbox.ts): a staged revert commits first, one pending
   compaction per session (a second request returns the pending
   item), the same input id is idempotent, and an id owned by
   another inbox item or a durable message conflicts. Shared by
   the session.compact handler and the goal plugin's
   ctx.session.compact, which admits exactly this item. *)
type compaction_admission =
  | Compaction_admitted of inbox_item
  | Compaction_conflict of string
  | Compaction_session_not_found

let admit_compaction state store ~session_id ?id ?(delivery = "steer") () =
  match Session_store.get store session_id with
  | None -> Compaction_session_not_found
  | Some session ->
      ignore (commit_revert state store ~session_id);
      (* A freshly generated id cannot collide with an existing
         message in practice (ascending ids); checking ownership
         scanned every cached session's history plus a guaranteed
         -empty DB lookup on the caller's thread -- the TUI
         admission froze on it in long sessions. Only a
         caller-supplied id needs the conflict check. *)
      let generated = id = None in
      let input_id = Option.value id ~default:(Message.create_id ()) in
      (match find_inbox state input_id with
       | Some item
         when item.kind = "compaction" && item.session_id = session_id ->
           Compaction_admitted item
       | Some _ -> Compaction_conflict input_id
       | None ->
           let message_owner =
             (not generated)
             && Session_store.find_message_owner store input_id <> None
           in
           if message_owner then Compaction_conflict input_id
           else
             match
               inbox_list state session_id
               |> List.find_opt (fun (item : inbox_item) ->
                      item.kind = "compaction")
             with
             | Some pending -> Compaction_admitted pending
             | None ->
                 Compaction_admitted
                   (admit state ~session_id ~id:input_id
                      ~kind:"compaction" ~payload:(Json.Object []) ~delivery
                      ~admitted_after:(Session.count session)))

(* --- form (core/src/form.ts) --- *)

let form_id_create () = "frm_" ^ Message.Identifier.ascending ()

(* Form.Field wire order (schema decode): base keys, then type,
   then variant keys; external is key/type/url/title/description. *)
let form_field_json field =
  match field with
  | Json.Object fields ->
      let base = [ "key"; "title"; "description"; "required"; "hidden"; "when" ] in
      let order =
        match List.assoc_opt "type" fields with
        | Some (Json.String "external") ->
            [ "key"; "type"; "url"; "title"; "description" ]
        | Some (Json.String "string") ->
            base
            @ [ "type"; "format"; "minLength"; "maxLength"; "pattern";
                "placeholder"; "default"; "options"; "custom" ]
        | Some (Json.String "multiselect") ->
            base @ [ "type"; "options"; "minItems"; "maxItems"; "custom"; "default" ]
        | Some (Json.String ("number" | "integer")) ->
            base @ [ "type"; "minimum"; "maximum"; "default" ]
        | Some (Json.String "boolean") -> base @ [ "type"; "default" ]
        | _ -> base @ [ "type"; "default"; "options"; "custom" ]
      in
      (* Schema decode drops keys outside the variant (par131:
         label/min/max/bogus never echo back), including nested
         option/when members. *)
      let ranked_keys keys = function
        | Json.Object member ->
            Json.Object
              (List.filter_map
                 (fun key ->
                   Option.map
                     (fun value -> (key, value))
                     (List.assoc_opt key member))
                 keys)
        | other -> other
      in
      let normalize key value =
        match (key, value) with
        | "options", Json.Array options ->
            Json.Array
              (List.map (ranked_keys [ "value"; "label"; "description" ]) options)
        | "when", Json.Array conditions ->
            Json.Array
              (List.map (ranked_keys [ "key"; "op"; "value" ]) conditions)
        | _ -> value
      in
      Json.Object
        (List.filter_map
           (fun key ->
             Option.map
               (fun value -> (key, normalize key value))
               (List.assoc_opt key fields))
           order)
  | other -> other

let form_info_json entry =
  Json.Object
    ([ ("id", Json.String entry.form_id);
       ("sessionID", Json.String entry.session_id);
       ("title", Json.String entry.title) ]
    @ (match entry.metadata with
       | Some metadata -> [ ("metadata", metadata) ]
       | None -> [])
    @ [ ("fields", Json.Array (List.map form_field_json entry.fields)) ])

let form_detail_json entry =
  match form_info_json entry with
  | Json.Object fields ->
      Json.Object (fields @ [ ("state", entry.state) ])
  | other -> other

let form_list state ?session_id () =
  List.filter_map
    (fun id ->
      match Hashtbl.find_opt state.forms id with
      | Some entry
        when Json.find "status" entry.state = Some (Json.String "pending")
             && (match session_id with
                 | None -> true
                 | Some session_id -> entry.session_id = session_id) ->
          Some entry
      | _ -> None)
    !(state.form_order)

(* The original's form store is an LRU map: any lookup (get, reply,
   cancel, duplicate create -- even a cross-session 404) moves the
   form to the end of the pending list (dual-serve par169). *)
let form_touch state id =
  if Hashtbl.mem state.forms id then
    state.form_order :=
      List.filter (fun existing -> existing <> id) !(state.form_order)
      @ [ id ]

let form_get state id =
  form_touch state id;
  Hashtbl.find_opt state.forms id

(* Bus publication seam (form.created/replied/cancelled ephemeral
   events): the serve producer registers here. *)
type form_event =
  | Form_created of form_entry
  | Form_replied of form_entry * (string * Json.t) list
  | Form_cancelled of form_entry

let form_event_hook : (form_event -> unit) ref = ref (fun _ -> ())
let set_form_event_hook hook = form_event_hook := hook
let emit_form_event event = try !form_event_hook event with _ -> ()

let field_key field =
  match Json.find "key" field with
  | Some (Json.String key) -> Some key
  | _ -> None

let field_type field =
  match Json.find "type" field with
  | Some (Json.String type_) -> Some type_
  | _ -> None

let string_field field name =
  match Json.find name field with
  | Some (Json.String value) -> Some value
  | _ -> None

let bool_field field name =
  match Json.find name field with
  | Some (Json.Bool value) -> Some value
  | _ -> None

let number_field field name =
  match Json.find name field with
  | Some value -> Json.as_float value
  | None -> None

(* validateWhen *)
let validate_when when_ target =
  let value = Json.find "value" when_ in
  match field_type target with
  | Some "boolean" ->
      (match value with
       | Some (Json.Bool _) -> None
       | _ -> Some "Form field condition value must be a boolean")
  | Some ("number" | "integer") ->
      (match value with
       | Some (Json.Number _) -> None
       | _ -> Some "Form field condition value must be a number")
  | _ -> (
      match value with
      | Some (Json.String wanted) ->
          let custom = bool_field target "custom" = Some true in
          let options =
            match Json.find "options" target with
            | Some (Json.Array options) -> Some options
            | _ -> None
          in
          let closed =
            match field_type target with
            | Some "multiselect" -> not custom
            | _ -> options <> None && not custom
          in
          if
            closed
            && not
                 (List.exists
                    (fun option ->
                      Json.find "value" option = Some (Json.String wanted))
                    (Option.value options ~default:[]))
          then
            Some "Form field condition value must be one of the field's options"
          else None
      | _ -> Some "Form field condition value must be a string")

(* validateFields *)
let validate_fields fields =
  if fields = [] then Some "Form must have at least one field"
  else
    let rec go earlier keys = function
      | [] -> None
      | field :: rest -> (
          match field_key field with
          | None -> Some "Form field key is required"
          | Some key ->
              if List.mem key keys then
                Some ("Duplicate form field key: " ^ key)
              else if field_type field = Some "external" then
                go earlier (key :: keys) rest
              else
                let whens =
                  match Json.find "when" field with
                  | Some (Json.Array whens) -> whens
                  | _ -> []
                in
                let rec check = function
                  | [] -> None
                  | when_ :: rest -> (
                      let target_key = string_field when_ "key" in
                      match
                        Option.bind target_key (fun k ->
                            List.assoc_opt k earlier)
                      with
                      | None ->
                          Some
                            (Printf.sprintf
                               "Form field condition must reference an \
                                earlier field: %s -> %s"
                               key
                               (Option.value target_key ~default:""))
                      | Some target -> (
                          match validate_when when_ target with
                          | Some invalid ->
                              Some
                                (Printf.sprintf "%s: %s -> %s" invalid key
                                   (Option.value target_key ~default:""))
                          | None -> check rest))
                in
                match check whens with
                | Some _ as invalid -> invalid
                | None -> go ((key, field) :: earlier) (key :: keys) rest)
    in
    go [] [] fields

type form_create_error =
  | Form_already_exists of string
  | Form_invalid of string

let form_create state ~id ~session_id ~title ~metadata ~fields =
  let id = Option.value id ~default:(form_id_create ()) in
  if Hashtbl.mem state.forms id then begin
    form_touch state id;
    Error (Form_already_exists id)
  end
  else
    match validate_fields fields with
    | Some invalid -> Error (Form_invalid invalid)
    | None ->
        let entry =
          {
            form_id = id;
            session_id;
            title;
            metadata;
            fields;
            state = Json.Object [ ("status", Json.String "pending") ];
          }
        in
        Hashtbl.replace state.forms id entry;
        state.form_order := !(state.form_order) @ [ id ];
        emit_form_event (Form_created entry);
        Ok entry

(* validateAnswer helpers *)

let matches_when when_ answer =
  let key = Option.value (string_field when_ "key") ~default:"" in
  let op = Option.value (string_field when_ "op") ~default:"eq" in
  match List.assoc_opt key answer with
  | None -> false
  | Some value ->
      let wanted = Json.find "value" when_ in
      (* form.ts matches: === on the parsed values, so a numeric
         condition spelled 1.0 or 1e2 hits an answer spelled 1;
         structural equality on the raw number text misses it *)
      let hit =
        match (value, wanted) with
        | Json.Array items, Some wanted ->
            List.exists (fun item -> Json.equal item wanted) items
        | _, Some wanted -> Json.equal value wanted
        | _, None -> false
      in
      if op = "eq" then hit else not hit

let is_active_field field answer =
  match Json.find "when" field with
  | Some (Json.Array whens) ->
      List.for_all (fun when_ -> matches_when when_ answer) whens
  | _ -> true

(* core/src/form.ts validateField pattern arm: new RegExp(pattern)
   with no flags, .test(value) -- the JS matcher the TUI form
   already ports (Auth_login.form_pattern_match), not grep -E,
   whose \d is a literal d, whose . is a byte, and which reads
   the value a line at a time. *)
let pattern_test pattern value =
  match Auth_login.form_pattern_match pattern value with
  | Some true -> `Match
  | Some false -> `No_match
  | None -> `Invalid

let is_email value =
  (* core/src/form.ts validateField email arm:
     /^[^\s@]+@[^\s@]+\.[^\s@]+$/ with the JS \s set (tab, NBSP
     and FEFF reject, NEL passes -- unlike the TUI copy in
     Auth_login.valid_email, which follows ui/form.rs and its
     Rust whitespace set). The domain groups are greedy but
     backtrack, so SOME dot with text on both sides suffices:
     "a@example.com." and "a@.example.com" pass, "a@example."
     and "a@.com" do not. *)
  match String.split_on_char '@' value with
  | [ local; domain ] ->
      local <> ""
      && (let len = String.length domain in
          let rec dot i =
            i < len - 1 && ((domain.[i] = '.' && i > 0) || dot (i + 1))
          in
          dot 0)
      && not
           (List.exists
              (fun (cp, _) -> Fuzzy.is_js_whitespace cp)
              (Tui_util.codepoints value))
  | _ -> false

let is_uri value =
  (* core/src/form.ts validateField uri arm: URL.canParse(value),
     the WHATWG parser -- leading/trailing C0-or-space trims,
     tab/LF/CR drop anywhere, a scheme starts with a letter, the
     special schemes need a host and a port <= 65535, a bracketed
     host is an IPv6 literal, and an opaque rest may be empty
     ("a:") or carry spaces. That is the shape half of the TUI
     form's URL check; its non-ASCII-host punycode error is a
     cli-rs deviation layered on top, so a bücher host parses
     here exactly as URL.canParse accepts it. *)
  Auth_login.form_valid_url_shape value

let is_date value =
  let digits s =
    s <> "" && String.for_all (fun c -> c >= '0' && c <= '9') s
  in
  match String.split_on_char '-' value with
  | [ year; month; day ]
    when String.length year = 4 && String.length month = 2
         && String.length day = 2 && digits year && digits month
         && digits day ->
      let month = int_of_string month and day = int_of_string day in
      let year = int_of_string year in
      let leap = year mod 4 = 0 && (year mod 100 <> 0 || year mod 400 = 0) in
      let days =
        [| 31; (if leap then 29 else 28); 31; 30; 31; 30; 31; 31; 30; 31; 30; 31 |]
      in
      month >= 1 && month <= 12 && day >= 1 && day <= days.(month - 1)
  | _ -> false

let is_date_time value =
  (* core/src/form.ts isDateTime: !isNaN(new Date(value)). The
     spec-defined Date Time String Format is YYYY[-MM[-DD]]
     with an optional time (HH:mm, optional :ss and fraction,
     optional Z or +-HH:mm zone): a bare date or an HH:mm time
     counts, out-of-range fields and trailing garbage do not,
     and 24:00 is the only hour-24 shape. A space separator is
     the fallback-parser shape the engines also accept. The
     previous check read only a 19-char date prefix, so it
     refused "2026-01-01" and "2026-01-01T12:00" yet took
     "2026-01-01T99:99:99" and any garbage suffix. *)
  let len = String.length value in
  let digit i = i < len && value.[i] >= '0' && value.[i] <= '9' in
  let number i count =
    let rec go j acc =
      if j < i + count then
        if digit j then go (j + 1) ((acc * 10) + Char.code value.[j] - 48)
        else None
      else Some acc
    in
    go i 0
  in
  let days_in year month =
    let leap = year mod 4 = 0 && (year mod 100 <> 0 || year mod 400 = 0) in
    [| 31; (if leap then 29 else 28); 31; 30; 31; 30; 31; 31; 30; 31; 30; 31 |]
      .(month - 1)
  in
  (* the time after a full date, starting at the separator *)
  let time i =
    if i >= len then true
    else if value.[i] <> 'T' && value.[i] <> 't' && value.[i] <> ' ' then
      false
    else
      match (number (i + 1) 2, number (i + 4) 2) with
      | Some hour, Some minute
        when i + 6 <= len && value.[i + 3] = ':' && hour <= 24 && minute <= 59
        ->
          let j = i + 6 in
          let second, has_second, j =
            if j < len && value.[j] = ':' then
              match number (j + 1) 2 with
              | Some second when second <= 59 -> (second, true, j + 3)
              | _ -> (-1, false, j)
            else (0, false, j)
          in
          if second < 0 then false
          else
            let fraction_zero, j =
              if j < len && value.[j] = '.' then
                if has_second then
                  let rec scan k zero =
                    if digit k then scan (k + 1) (zero && value.[k] = '0')
                    else (zero, k)
                  in
                  let zero, k = scan (j + 1) true in
                  if k = j + 1 then (false, -1) else (zero, k)
                else (false, -1)
              else (true, j)
            in
            if j < 0 then false
            else if
              hour = 24 && (minute <> 0 || second <> 0 || not fraction_zero)
            then false
            else if j >= len then true
            else if value.[j] = 'Z' || value.[j] = 'z' then j + 1 = len
            else if value.[j] = '+' || value.[j] = '-' then
              match (number (j + 1) 2, number (j + 4) 2) with
              | Some offset_hour, Some offset_minute ->
                  j + 6 = len && value.[j + 3] = ':' && offset_hour <= 23
                  && offset_minute <= 59
              | _ -> false
            else false
      | _ -> false
  in
  (* a signed year is the expanded six-digit form *)
  let year, i =
    if len > 0 && (value.[0] = '+' || value.[0] = '-') then
      match number 1 6 with
      | Some year -> ((if value.[0] = '-' then -year else year), 7)
      | None -> (0, -1)
    else
      match number 0 4 with Some year -> (year, 4) | None -> (0, -1)
  in
  if i < 0 || (i = 7 && year = 0) || abs year > 275760 then false
  else if i >= len then true
  else if value.[i] <> '-' then false
  else
    match number (i + 1) 2 with
    | Some month when month >= 1 && month <= 12 ->
        let j = i + 3 in
        if j >= len then true
        else if value.[j] <> '-' then false
        else
          (match number (j + 1) 2 with
           | Some day when day >= 1 && day <= days_in year month ->
               time (j + 3)
           | _ -> false)
    | _ -> false

(* JS string length counts UTF-16 code units; form minLength/
   maxLength compare against that, not UTF-8 bytes (par191:
   one emoji is length 2, two CJK chars are length 2). *)
let utf16_length text =
  let length = String.length text in
  let rec loop i units =
    if i >= length then units
    else
      let byte = Char.code text.[i] in
      if byte < 0x80 then loop (i + 1) (units + 1)
      else if byte < 0xe0 then loop (i + 2) (units + 1)
      else if byte < 0xf0 then loop (i + 3) (units + 1)
      else loop (i + 4) (units + 2)
  in
  loop 0 0

let validate_field field value =
  let key = Option.value (field_key field) ~default:"" in
  let required = bool_field field "required" = Some true in
  match field_type field with
  | Some "string" -> (
      match value with
      | Json.String text ->
          if required && text = "" then
            Some ("Missing required form field: " ^ key)
          else if
            match number_field field "minLength" with
            | Some min -> float_of_int (utf16_length text) < min
            | None -> false
          then Some ("Form field is too short: " ^ key)
          else if
            match number_field field "maxLength" with
            | Some max -> float_of_int (utf16_length text) > max
            | None -> false
          then Some ("Form field is too long: " ^ key)
          else
            let pattern_result =
              match string_field field "pattern" with
              | None -> None
              | Some pattern -> (
                  match pattern_test pattern text with
                  | `Match -> None
                  | `No_match ->
                      Some ("Form field does not match pattern: " ^ key)
                  | `Invalid ->
                      Some ("Form field has invalid pattern: " ^ key))
            in
            (match pattern_result with
             | Some _ as invalid -> invalid
             | None ->
                 let format = string_field field "format" in
                 if format = Some "email" && not (is_email text) then
                   Some ("Expected email for form field: " ^ key)
                 else if format = Some "uri" && not (is_uri text) then
                   Some ("Expected URI for form field: " ^ key)
                 else if format = Some "date" && not (is_date text) then
                   Some ("Expected date for form field: " ^ key)
                 else if
                   format = Some "date-time" && not (is_date_time text)
                 then Some ("Expected date-time for form field: " ^ key)
                 else
                   (match Json.find "options" field with
                    | Some (Json.Array options)
                      when bool_field field "custom" <> Some true
                           && not
                                (List.exists
                                   (fun option ->
                                     Json.find "value" option
                                     = Some (Json.String text))
                                   options) ->
                        Some ("Invalid option for form field: " ^ key)
                    | _ -> None))
      | _ -> Some ("Expected string for form field: " ^ key))
  | Some ("number" | "integer" as type_) -> (
      match Json.as_float value with
      | None -> Some ("Expected number for form field: " ^ key)
      | Some number ->
          (* form.ts: !Number.isFinite rejects before the integer
             check, so a 1e999 answer (Infinity after JSON.parse)
             is "Expected number" even for an integer field *)
          if not (Float.is_finite number) then
            Some ("Expected number for form field: " ^ key)
          else if type_ = "integer" && not (Float.is_integer number) then
            Some ("Expected integer for form field: " ^ key)
          else if
            match number_field field "minimum" with
            | Some minimum -> number < minimum
            | None -> false
          then Some ("Form field is too small: " ^ key)
          else if
            match number_field field "maximum" with
            | Some maximum -> number > maximum
            | None -> false
          then Some ("Form field is too large: " ^ key)
          else None)
  | Some "boolean" -> (
      match value with
      | Json.Bool _ -> None
      | _ -> Some ("Expected boolean for form field: " ^ key))
  | Some "multiselect" -> (
      match value with
      | Json.Array items
        when List.for_all
               (function Json.String _ -> true | _ -> false)
               items ->
          if required && items = [] then
            Some ("Missing required form field: " ^ key)
          else if
            match number_field field "minItems" with
            | Some min -> float_of_int (List.length items) < min
            | None -> false
          then Some ("Too few selections for form field: " ^ key)
          else if
            match number_field field "maxItems" with
            | Some max -> float_of_int (List.length items) > max
            | None -> false
          then Some ("Too many selections for form field: " ^ key)
          else
            let options =
              match Json.find "options" field with
              | Some (Json.Array options) -> options
              | _ -> []
            in
            if
              bool_field field "custom" <> Some true
              && List.exists
                   (fun item ->
                     not
                       (List.exists
                          (fun option -> Json.find "value" option = Some item)
                          options))
                   items
            then Some ("Invalid option for form field: " ^ key)
            else None
      | _ -> Some ("Expected string array for form field: " ^ key))
  | _ -> None

(* validateAnswer *)
let validate_answer fields answer =
  let keys = List.filter_map field_key fields in
  (* form.ts walks Object.keys(answer): canonical array-index
     keys first ascending, then insertion order, so an unknown
     "2" is reported before an unknown "a" written ahead of it *)
  match
    List.find_opt
      (fun (key, _) -> not (List.mem key keys))
      (Model_preference.js_order answer)
  with
  | Some (key, _) -> Some ("Unknown form field: " ^ key)
  | None ->
      let rec go = function
        | [] -> None
        | field :: rest -> (
            let key = Option.value (field_key field) ~default:"" in
            let value = List.assoc_opt key answer in
            if field_type field = Some "external" then
              if value <> Some (Json.Bool true) then
                Some ("External form field must be acknowledged: " ^ key)
              else go rest
            else
              let active = is_active_field field answer in
              match value with
              | None ->
                  if bool_field field "required" = Some true && active then
                    Some ("Missing required form field: " ^ key)
                  else go rest
              | Some value ->
                  if not active then
                    Some ("Form field is not active: " ^ key)
                  else
                    match validate_field field value with
                    | Some _ as invalid -> invalid
                    | None -> go rest)
      in
      go fields

type form_settle_error =
  | Form_not_found
  | Form_already_settled
  | Form_invalid_answer of string

let form_reply state ~id ~answer =
  match form_get state id with
  | None -> Error Form_not_found
  | Some entry ->
      if Json.find "status" entry.state <> Some (Json.String "pending") then
        Error Form_already_settled
      else
        match validate_answer entry.fields answer with
        | Some invalid -> Error (Form_invalid_answer invalid)
        | None ->
            entry.state <-
              Json.Object
                [
                  ("status", Json.String "answered");
                  ("answer", Json.Object answer);
                ];
            emit_form_event (Form_replied (entry, answer));
            Ok ()

let form_cancel state ~id ~message =
  match form_get state id with
  | None -> Error Form_not_found
  | Some entry ->
      if Json.find "status" entry.state <> Some (Json.String "pending") then
        Error Form_already_settled
      else begin
        entry.state <-
          Json.Object
            ([ ("status", Json.String "cancelled") ]
            @
            match message with
            | Some message -> [ ("message", Json.String message) ]
            | None -> []);
        emit_form_event (Form_cancelled entry);
        Ok ()
      end

(* Deleted settles pending forms the session owned (form.ts
   InteractionSettlement): cancel across every live form state;
   polling askers observe the cancelled terminal state. *)
let cancel_session_forms session_id =
  List.iter
    (fun state ->
      List.iter
        (fun entry ->
          ignore (form_cancel state ~id:entry.form_id ~message:None))
        (form_list state ~session_id ()))
    !all_states

let () = Session_execution.on_settle_asks cancel_session_forms

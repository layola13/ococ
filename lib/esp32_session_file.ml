(* JSONL session backend for the esp32 text host.

   One file per session under [<root>/sessions/<id>.jsonl]:
   line 1 is the session-info JSON (Session.info_json, Json.t),
   every following line is one Message JSON (Message_json,
   converted to Json.t through Runner_provider's helpers).
   This replaces the SQLite store on device: no sqlite3 child
   process, no FTS index, just append-friendly text that the
   model-visible store can load/save through the same
   [Session_store.backend] callbacks the SQLite wiring uses.

   Saves rewrite the whole file atomically (temp file + rename)
   so a power loss mid-save cannot truncate history. The in-memory
   [Session_store] cache stays the working set; this backend is
   the durable copy, loaded on demand and written on evict/save. *)

let sessions_dir root = Filename.concat root "sessions"

let session_path root session_id =
  Filename.concat (sessions_dir root) (session_id ^ ".jsonl")

let ensure_dir path =
  let rec go dir =
    if dir = "" || dir = "." || dir = "/" then ()
    else if Sys.file_exists dir then ()
    else (
      go (Filename.dirname dir);
      (try Unix.mkdir dir 0o755 with Unix.Unix_error _ -> ()))
  in
  go path

let read_lines path =
  if not (Sys.file_exists path) then []
  else
    let ic = open_in_bin path in
    Fun.protect ~finally:(fun () -> close_in_noerr ic) (fun () ->
        let collected = ref [] in
        (try
           while true do
             let line = input_line ic in
             if String.trim line <> "" then collected := line :: !collected
           done
         with End_of_file -> ());
        List.rev !collected)

let parse_json_line line =
  match Json.parse line with Ok value -> Some value | Error _ -> None

(* Message.json <-> Json.t, same conversions Runner_provider uses. *)
let json_of_msg = Runner_provider.json_of_message_json
let msg_of_json = Runner_provider.message_json_of_json

let info_json_to_session (info : Json.t) : Session.t option =
  let str key =
    match Json.find key info with
    | Some (Json.String s) -> Some s
    | _ -> None
  in
  let obj key =
    match Json.find key info with
    | Some (Json.Object fields) -> Some fields
    | _ -> None
  in
  match str "id" with
  | None -> None
  | Some id ->
      let time = obj "time" in
      let tget key =
        match time with
        | Some fields -> (
            match List.assoc_opt key fields with
            | Some (Json.Number s) ->
                (try Some (Int64.of_string s) with _ -> None)
            | _ -> None)
        | None -> None
      in
      let model =
        match obj "model" with
        | Some fields -> (
            match
              (List.assoc_opt "id" fields, List.assoc_opt "providerID" fields)
            with
            | (Some (Json.String mid), Some (Json.String pid)) ->
                let variant =
                  match List.assoc_opt "variant" fields with
                  | Some (Json.String "default") -> None
                  | Some (Json.String v) -> Some v
                  | _ -> None
                in
                Some { Message.id = mid; providerID = pid; variant }
            | _ -> None)
        | None -> None
      in
      let fork =
        match obj "fork" with
        | None -> None
        | Some fields -> (
            let boundary =
              match List.assoc_opt "boundary" fields with
              | Some (Json.Object b) -> Some b
              | _ -> None
            in
            match
              ( List.assoc_opt "sessionID" fields,
                Option.bind boundary (fun b -> List.assoc_opt "type" b),
                Option.bind boundary (fun b -> List.assoc_opt "messageID" b) )
            with
            | ( Some (Json.String sid),
                Some (Json.String btype),
                Some (Json.String bmid) ) ->
                Some
                  {
                    Session.sessionID = sid;
                    boundary_type = btype;
                    boundary_messageID = bmid;
                  }
            | _ -> None)
      in
      let tokens =
        match obj "tokens" with
        | None -> Session.zero_tokens
        | Some fields ->
            let iget key =
              match List.assoc_opt key fields with
              | Some (Json.Number s) ->
                  (try int_of_string s with _ -> 0)
              | _ -> 0
            in
            let cache =
              match List.assoc_opt "cache" fields with
              | Some (Json.Object c) -> c
              | _ -> []
            in
            {
              Session.input = iget "input";
              output = iget "output";
              reasoning = iget "reasoning";
              cache_read =
                (match List.assoc_opt "read" cache with
                 | Some (Json.Number s) ->
                     (try int_of_string s with _ -> 0)
                 | _ -> 0);
              cache_write =
                (match List.assoc_opt "write" cache with
                 | Some (Json.Number s) ->
                     (try int_of_string s with _ -> 0)
                 | _ -> 0);
            }
      in
      let location =
        match obj "location" with
        | Some fields ->
            let directory =
              match List.assoc_opt "directory" fields with
              | Some (Json.String d) -> d
              | _ -> Sys.getcwd ()
            in
            let workspaceID =
              match List.assoc_opt "workspaceID" fields with
              | Some (Json.String w) -> Some w
              | _ -> None
            in
            { Session.directory; workspaceID }
        | None ->
            { Session.directory = Sys.getcwd (); workspaceID = None }
      in
      let metadata =
        match Json.find "metadata" info with
        | Some (Json.Object fields) -> Some fields
        | _ -> None
      in
      let now = Message.now_ms () in
      Some
        {
          Session.id;
          parentID = str "parentID";
          fork;
          projectID =
            Option.value (str "projectID") ~default:Session.global_project_id;
          agent = str "agent";
          model;
          cost =
            (match Json.find "cost" info with
             | Some (Json.Number s) -> (
                 try float_of_string s with _ -> 0.)
             | _ -> 0.);
          tokens;
          outcome = str "outcome";
          title = str "title";
          location;
          subpath = str "subpath";
          metadata;
          permissions = Json.find "permissions" info;
          revert = None;
          time_created = Option.value (tget "created") ~default:now;
          time_updated = Option.value (tget "updated") ~default:now;
          time_busy = tget "busy";
          time_idle = tget "idle";
          time_viewed = tget "viewed";
          time_archived = tget "archived";
          messages_rev = [];
          history_cache = None;
        }

let session_to_info_json (session : Session.t) : Json.t =
  Session.info_json session

let load_session root session_id : Session.t option =
  let path = session_path root session_id in
  match read_lines path with
  | [] -> None
  | first :: rest -> (
      match parse_json_line first with
      | None -> None
      | Some info -> (
          match info_json_to_session info with
          | None -> None
          | Some session ->
              let messages =
                List.filter_map
                  (fun line ->
                     match parse_json_line line with
                     | None -> None
                     | Some value -> (
                         match Message_json.of_json (msg_of_json value) with
                         | Ok message -> Some message
                         | Error _ -> None))
                  rest
              in
              session.Session.messages_rev <- List.rev messages;
              session.Session.history_cache <- None;
              Some session))

let load_metadata root session_id : Session.t option =
  let path = session_path root session_id in
  match read_lines path with
  | [] -> None
  | first :: _ -> (
      match parse_json_line first with
      | None -> None
      | Some info -> info_json_to_session info)

(* Filters mirror Session_store.list's contract: parent (All /
   Root / Parent id), case-insensitive title search, directory,
   project_id, subpath, archived. Applied on metadata rows only, so
   no history is loaded. *)
let matches_filters (s : Session.t) ~parent ~search ~directory ~project_id
    ~subpath ~archived =
  let parent_ok =
    match parent with
    | Session_store.All -> true
    | Session_store.Root -> s.Session.parentID = None
    | Session_store.Parent id -> s.Session.parentID = Some id
  in
  let search_ok =
    match search with
    | None -> true
    | Some needle when needle = "" -> true
    | Some needle ->
        String.length needle = 0
        ||
        let title = Option.value s.Session.title ~default:"" in
        let tl = String.lowercase_ascii title
        and nl = String.lowercase_ascii needle in
        let n = String.length nl and m = String.length tl in
        let rec go i = i + n <= m && (String.sub tl i n = nl || go (i + 1)) in
        go 0
  in
  let directory_ok =
    match directory with
    | None -> true
    | Some dir -> s.Session.location.Session.directory = dir
  in
  let project_ok =
    match project_id with
    | None -> true
    | Some id -> s.Session.projectID = id
  in
  let subpath_ok =
    match subpath with None -> true | Some sp -> s.Session.subpath = Some sp
  in
  let archived_ok =
    match archived with
    | None -> true
    | Some true -> s.Session.time_archived <> None
    | Some false -> s.Session.time_archived = None
  in
  parent_ok && search_ok && directory_ok && project_ok && subpath_ok
  && archived_ok

let list_sessions root ~order ~parent ~search ~directory ~project_id ~subpath
    ~archived ~limit : Session.t list =
  let dir = sessions_dir root in
  let files =
    if not (Sys.file_exists dir) then []
    else
      Array.to_list (Sys.readdir dir)
      |> List.filter (fun name ->
             Filename.check_suffix name ".jsonl")
      |> List.filter_map (fun name ->
             let id =
               String.sub name 0 (String.length name - String.length ".jsonl")
             in
             load_metadata root id)
  in
  let filtered =
    List.filter
      (matches_filters ~parent ~search ~directory ~project_id ~subpath
         ~archived)
      files
  in
  let sorted =
    List.sort
      (fun a b ->
         let cmp =
           compare a.Session.time_updated b.Session.time_updated
         in
         let cmp = if cmp = 0 then compare a.Session.id b.Session.id else cmp in
         match order with Session_store.Asc -> cmp | Desc -> -cmp)
      filtered
  in
  Session_store.take limit sorted

let write_session root (session : Session.t) : bool =
  let dir = sessions_dir root in
  ensure_dir dir;
  let target = session_path root session.Session.id in
  let tmp = target ^ ".tmp" in
  let ok =
    try
      let oc = open_out_bin tmp in
      Fun.protect ~finally:(fun () -> close_out_noerr oc) (fun () ->
          output_string oc (Json.to_string (session_to_info_json session));
          output_char oc '\n';
          List.iter
            (fun message ->
               output_string oc
                 (Json.to_string (json_of_msg (Message_json.to_json message)));
               output_char oc '\n')
            (Session.history session));
      Unix.rename tmp target;
      true
    with _ ->
      (try Sys.remove tmp with Sys_error _ -> ());
      false
  in
  ok

let remove_session root session_id =
  let path = session_path root session_id in
  (try Sys.remove path with Sys_error _ -> ());
  (try Sys.remove (path ^ ".tmp") with Sys_error _ -> ())

let find_owner root message_id : (string * Message.t) option =
  let dir = sessions_dir root in
  if not (Sys.file_exists dir) then None
  else
    Array.to_list (Sys.readdir dir)
    |> List.filter (fun name -> Filename.check_suffix name ".jsonl")
    |> List.find_map (fun name ->
           let id =
             String.sub name 0 (String.length name - String.length ".jsonl")
           in
           match load_session root id with
           | None -> None
           | Some session ->
               Session.history session
               |> List.find_opt (fun m -> Message.id m = message_id)
               |> Option.map (fun m -> (id, m)))

let backend root : Session_store.backend =
  {
    Session_store.load = (fun session_id -> load_session root session_id);
    load_metadata = (fun session_id -> load_metadata root session_id);
    list =
      (fun ~order ~parent ~search ~directory ~project_id ~subpath ~archived
             ~limit ->
        list_sessions root ~order ~parent ~search ~directory ~project_id
          ~subpath ~archived ~limit);
    save = (fun session -> write_session root session);
    remove = (fun session_id -> remove_session root session_id);
    message_owner = (fun message_id -> find_owner root message_id);
  }

let install store root =
  Session_store.set_backend store (backend root)

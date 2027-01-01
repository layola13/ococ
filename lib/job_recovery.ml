(* Video background-job recovery layer (core job.ts durable
   background rows + tool/plugin/video-generate.ts track +
   session/execution/restart.ts recoverVideoJob).

   A background video job is durable from before its run forks:
   the [job] row (notification_id PK) carries the recovery record
   until the completion notice is admitted, then the row is
   deleted. A restarted server sweeps pending rows: terminal rows
   re-deliver their synthetic notice, running rows re-track the
   same video (the video service keeps polling it), and running
   rows that cannot be recovered degrade to a cancelled notice.

   Difference from the original: there is no Environment.Place
   here, so [target.base]/[target.cwd] persist only the directory
   (encoded in the original Place shape {absolute, environment:
   {id:"local"}} so rows stay readable both ways; decoding also
   accepts a bare string). messageID/callID carry the
   authorization context of the generate_video call (the step
   message id is pre-allocated before tools settle). *)

type target = {
  base_directory : string;
  cwd : string option;
  agent : string option;
  message_id : string;
  call_id : string;
  authorized_external : string list;
}

type recovery = {
  session_id : string;
  path : string;
  video_id : string;
  target : target option;
}

type status = Running | Completed | Error_status | Cancelled

let status_to_string = function
  | Running -> "running"
  | Completed -> "completed"
  | Error_status -> "error"
  | Cancelled -> "cancelled"

let status_of_string = function
  | "running" -> Some Running
  | "completed" -> Some Completed
  | "error" -> Some Error_status
  | "cancelled" -> Some Cancelled
  | _ -> None

type record = {
  notification_id : string;
  id : string; (* the video job id, = recovery.video_id *)
  session_id : string;
  title : string option;
  status : status;
  output : string option;
  error : string option;
  recovery : recovery;
  time_created : int64;
  time_updated : int64;
}

let make_record ~notification_id ~recovery ?title () =
  let now = Message.now_ms () in
  {
    notification_id;
    id = recovery.video_id;
    session_id = recovery.session_id;
    title = (match title with Some _ as t -> t | None -> Some recovery.path);
    status = Running;
    output = None;
    error = None;
    recovery;
    time_created = now;
    time_updated = now;
  }

(* ---------- recovery JSON codec ---------- *)

let place_json directory =
  Json.Object
    [
      ("absolute", Json.String directory);
      ("environment", Json.Object [ ("id", Json.String "local") ]);
    ]

let target_to_json (target : target) =
  Json.Object
    ([
       ("base", place_json target.base_directory);
     ]
    @ (match target.cwd with
       | Some cwd -> [ ("cwd", place_json cwd) ]
       | None -> [])
    @ (match target.agent with
       | Some agent -> [ ("agent", Json.String agent) ]
       | None -> [])
    @ [
        ("messageID", Json.String target.message_id);
        ("callID", Json.String target.call_id);
        ( "authorizedExternal",
          Json.Array
            (List.map (fun value -> Json.String value)
               target.authorized_external) );
      ])

let recovery_to_json (recovery : recovery) =
  Json.Object
    ([
       ("kind", Json.String "video");
       ("sessionID", Json.String recovery.session_id);
       ("path", Json.String recovery.path);
       ("videoID", Json.String recovery.video_id);
     ]
    @
    match recovery.target with
    | Some target -> [ ("target", target_to_json target) ]
    | None -> [])

let string_field json name =
  Option.bind (Json.find name json) Json.as_string

let place_of_json = function
  | Json.String directory -> Some directory
  | Json.Object _ as json -> string_field json "absolute"
  | _ -> None

let target_of_json json =
  match Option.bind (Json.find "base" json) place_of_json with
  | None -> None
  | Some base_directory ->
      let authorized_external =
        match Json.find "authorizedExternal" json with
        | Some (Json.Array items) -> List.filter_map Json.as_string items
        | _ -> []
      in
      Some
        {
          base_directory;
          cwd = Option.bind (Json.find "cwd" json) place_of_json;
          agent = string_field json "agent";
          message_id = Option.value (string_field json "messageID") ~default:"";
          call_id = Option.value (string_field json "callID") ~default:"";
          authorized_external;
        }

(* Decode failure drops the row from pendingBackground (the row
   itself is left in place, as in the original). *)
let recovery_of_json json =
  match
    ( string_field json "kind",
      string_field json "sessionID",
      string_field json "path",
      string_field json "videoID" )
  with
  | Some "video", Some session_id, Some path, Some video_id ->
      let target =
        match Json.find "target" json with
        | Some target_json -> target_of_json target_json
        | None -> None
      in
      Some { session_id; path; video_id; target }
  | _ -> None

let recovery_of_string raw =
  match Json.parse raw with
  | Ok json -> recovery_of_json json
  | Error _ -> None

(* ---------- wording (video-generate.ts / restart.ts) ---------- *)

let finished_output files =
  match files with
  | [ file ] -> "Video request finished. Saved video: " ^ file ^ "."
  | _ ->
      Printf.sprintf "Video request finished. Saved %d videos: %s."
        (List.length files) (String.concat ", " files)

let failed_output ~path message =
  Printf.sprintf "Video request failed for %s: %s" path message

let cancelled_output ~path =
  Printf.sprintf "Video request for %s was cancelled." path

type failure = Session_gone | Project_gone | Unexpected

let failure_text = function
  | Session_gone -> "its session no longer exists"
  | Project_gone -> "its project folder no longer exists"
  | Unexpected -> "an unexpected recovery error"

let unrecoverable_output ~path failure =
  Printf.sprintf
    "Video request for %s couldn't be saved after the server restarted: %s."
    path (failure_text failure)

(* restartMessage video body: a still-running row that cannot be
   recovered reports cancelled with the failure wording; terminal
   rows replay their stored output/error with the defaults. *)
let body_of_record ?failure (record : record) =
  let path = record.recovery.path in
  match record.status with
  | Running ->
      unrecoverable_output ~path
        (Option.value failure ~default:Project_gone)
  | Completed ->
      Option.value record.output
        ~default:("Video request finished. Saved video: " ^ path ^ ".")
  | Error_status ->
      Option.value record.error
        ~default:("Video request failed for " ^ path ^ ".")
  | Cancelled -> cancelled_output ~path

let state_of_record (record : record) =
  match record.status with
  | Running -> "cancelled"
  | status -> status_to_string status

let notice_text ~id ~state body =
  Printf.sprintf
    "<background-result kind=\"video\" id=\"%s\" state=\"%s\">\n%s\n</background-result>"
    id state body

(* The synthetic payload: description "Video generation", metadata
   {source:"generate_video", jobID, state, path}. *)
let synthetic_payload ~id ~state ~path body =
  Json.Object
    [
      ("text", Json.String (notice_text ~id ~state body));
      ("description", Json.String "Video generation");
      ( "metadata",
        Json.Object
          [
            ("source", Json.String "generate_video");
            ("jobID", Json.String id);
            ("state", Json.String state);
            ("path", Json.String path);
          ] );
    ]

(* ---------- persistence (job table, memory fallback) ---------- *)

(* No database attached: rows live in this process-global table so
   track/settle/delete/pending still behave within the process
   (they just do not survive a restart). *)
let memory : (string, record) Hashtbl.t = Hashtbl.create 16
let memory_mutex = Mutex.create ()

let with_memory f =
  Mutex.lock memory_mutex;
  Fun.protect ~finally:(fun () -> Mutex.unlock memory_mutex) f

let upsert_sql (record : record) =
  let recovery = Json.to_string (recovery_to_json record.recovery) in
  "INSERT INTO job (notification_id, id, session_id, child_session_id, \
   kind, title, status, output, error, recovery, time_created, \
   time_updated) VALUES ("
  ^ String.concat ", "
      [
        Sqlite_store.sql_text record.notification_id;
        Sqlite_store.sql_text record.id;
        Sqlite_store.sql_text record.session_id;
        "NULL";
        Sqlite_store.sql_text "video";
        Sqlite_store.sql_text_opt record.title;
        Sqlite_store.sql_text (status_to_string record.status);
        Sqlite_store.sql_text_opt record.output;
        Sqlite_store.sql_text_opt record.error;
        Sqlite_store.sql_text recovery;
        Sqlite_store.sql_int64 record.time_created;
        Sqlite_store.sql_int64 record.time_updated;
      ]
  ^ ") ON CONFLICT(notification_id) DO UPDATE SET status = \
     excluded.status, output = excluded.output, error = excluded.error, \
     recovery = excluded.recovery, time_updated = excluded.time_updated;"

let persist db (record : record) =
  match db with
  | None ->
      with_memory (fun () ->
          Hashtbl.replace memory record.notification_id record);
      true
  | Some db -> (
      match Sqlite_store.exec db (upsert_sql record) with
      | Ok _ -> true
      | Error _ -> false)

(* Background start: the running row is durable before the run
   forks. *)
let persist_running db (record : record) =
  persist db
    { record with status = Running; output = None; error = None }

(* Settle upserts the terminal row (completed/error only: a
   cancelled settle never persists here — caller-cancel persists
   its cancelled row through [persist_cancelled], quiet-cancel
   deletes the row, and a consumed/claimed job's row is deleted
   instead of resurrected). *)
let persist_settled db (record : record) ~status ~output ~error =
  match status with
  | Completed | Error_status ->
      persist db
        {
          record with
          status;
          output;
          error;
          time_updated = Message.now_ms ();
        }
  | Running | Cancelled -> false

let persist_cancelled db (record : record) =
  persist db
    {
      record with
      status = Cancelled;
      output = None;
      error = None;
      time_updated = Message.now_ms ();
    }

let delete db notification_id =
  match db with
  | None ->
      with_memory (fun () -> Hashtbl.remove memory notification_id);
      true
  | Some db -> (
      match
        Sqlite_store.exec db
          ("DELETE FROM job WHERE notification_id = "
          ^ Sqlite_store.sql_text notification_id ^ ";")
      with
      | Ok _ -> true
      | Error _ -> false)

let record_of_row row =
  match row with
  | [
      Some notification_id;
      Some id;
      Some session_id;
      _child_session_id;
      Some kind;
      title;
      Some status;
      output;
      error;
      Some recovery_raw;
      Some time_created;
      Some time_updated;
    ] ->
      if kind <> "video" then None
      else (
        match
          ( status_of_string status,
            recovery_of_string recovery_raw,
            Int64.of_string_opt time_created,
            Int64.of_string_opt time_updated )
        with
        | Some status, Some recovery, Some time_created, Some time_updated ->
            Some
              {
                notification_id;
                id;
                session_id;
                title;
                status;
                output;
                error;
                recovery;
                time_created;
                time_updated;
              }
        | _ -> None)
  | _ -> None

(* pendingBackground: every row, oldest first
   (time_created, notification_id); rows that do not decode as a
   video recovery are dropped from the result, not deleted. *)
let pending db =
  match db with
  | None ->
      with_memory (fun () ->
          Hashtbl.fold (fun _ record acc -> record :: acc) memory [])
      |> List.sort (fun a b ->
             match Int64.compare a.time_created b.time_created with
             | 0 -> String.compare a.notification_id b.notification_id
             | order -> order)
  | Some db -> (
      match
        Sqlite_store.query db
          [
            "notification_id";
            "id";
            "session_id";
            "child_session_id";
            "kind";
            "title";
            "status";
            "output";
            "error";
            "recovery";
            "time_created";
            "time_updated";
          ]
          "FROM job ORDER BY time_created ASC, notification_id ASC"
      with
      | Ok rows -> List.filter_map record_of_row rows
      | Error _ -> [])

(* ---------- track (video-generate.ts track) ---------- *)

type delivery = [ `Delivered | `Session_gone | `Conflict | `Failed ]

type track_ops = {
  (* videos.wait: blob refs in save order, or the failure message
     (unwrapped; track adds the "Video request failed for" text). *)
  wait : unit -> (string list, string) result;
  (* Per-file authorization re-walk (external_directory/edit) when
     the recovery carries a target; [Ok ()] without one. *)
  authorize : index:int -> target:string -> (unit, string) result;
  (* Copy one blob to its saved path. *)
  copy_blob : index:int -> target:string -> blob:string -> (unit, string) result;
  cancel : unit -> unit;
  (* Admit the synthetic notice under the notification id.
     [resume:false] must not wake an idle owner. *)
  deliver :
    record -> state:string -> body:string -> resume:bool -> delivery;
}

(* The single registration entry for a background video job,
   shared by the normal tool path and restart recovery: persist
   the running row, register the in-memory job, then fork the
   wait/copy/notice run. *)
let track ~db ~record ~model ~resume ops =
  ignore (persist_running db record);
  let recovery = record.recovery in
  let job =
    Background_jobs.register ~session_id:recovery.session_id
      ~kind:Background_jobs.Video ~id:recovery.video_id
      ~path:recovery.path ?model
      ~notification_id:record.notification_id ~cancel:ops.cancel ()
  in
  let finish_cancelled () =
    if job.Background_jobs.quiet_cancelled then
      (* Quiet cancel leaves no row and no notice. *)
      ignore (delete db record.notification_id)
    else if job.Background_jobs.claimed then
      (* Wait already returned the result inline. *)
      ignore (delete db record.notification_id)
    else begin
      ignore (persist_cancelled db record);
      let body = cancelled_output ~path:recovery.path in
      match ops.deliver record ~state:"cancelled" ~body ~resume with
      | `Delivered | `Session_gone -> ignore (delete db record.notification_id)
      | `Conflict | `Failed -> ()
    end
  in
  let finish status body =
    if job.Background_jobs.status = Background_jobs.Cancelled then
      finish_cancelled ()
    else begin
      Background_jobs.settle job
        (match status with
         | Completed -> Background_jobs.Completed
         | _ -> Background_jobs.Error_status)
        body;
      if job.Background_jobs.claimed || job.Background_jobs.quiet_cancelled
      then
        (* Consumed inline by wait: skip the notice, drop the row
           rather than persisting a terminal row for it. *)
        ignore (delete db record.notification_id)
      else begin
        ignore
          (persist_settled db record ~status
             ~output:(if status = Completed then Some body else None)
             ~error:(if status = Error_status then Some body else None));
        match
          ops.deliver record ~state:(status_to_string status) ~body ~resume
        with
        | `Delivered | `Session_gone ->
            ignore (delete db record.notification_id)
        | `Conflict | `Failed ->
            (* The terminal row stays for the next restart sweep. *)
            ()
      end
    end
  in
  let run () =
    match ops.wait () with
    | Error message ->
        finish Error_status (failed_output ~path:recovery.path message)
    | Ok blobs -> (
        let saved = ref [] in
        let failure = ref None in
        List.iteri
          (fun index blob ->
            if !failure = None then
              let target = Video_generation.video_path recovery.path index in
              match ops.authorize ~index ~target with
              | Error message -> failure := Some message
              | Ok () -> (
                  match ops.copy_blob ~index ~target ~blob with
                  | Ok () -> saved := !saved @ [ target ]
                  | Error message -> failure := Some message))
          blobs;
        match (!saved, !failure) with
        | [], Some message ->
            finish Error_status (failed_output ~path:recovery.path message)
        | [], None ->
            finish Error_status
              (failed_output ~path:recovery.path "returned no video.")
        | files, _ -> finish Completed (finished_output files))
  in
  ignore
    (Thread.create
       (fun () ->
         try run ()
         with exn ->
           finish Error_status
             (failed_output ~path:recovery.path (Printexc.to_string exn)))
       ());
  job

(* ---------- restart sweep (restart.ts recoverVideoJob) ---------- *)

type sweep_ops = {
  (* Session lookup: [Some (agent, directory)] when the session
     still exists, [None] when it was deleted. *)
  session : string -> (string option * string) option;
  directory_exists : string -> bool;
  (* Re-track a running record under the same notification id;
     [agent] is target.agent ?? session.agent ?? default. May
     raise on an unexpected recovery error. *)
  track : record -> agent:string -> unit;
  deliver :
    record -> state:string -> body:string -> resume:bool -> delivery;
}

let default_agent = "build"

let sweep ~db ops =
  let deliver_and_ack record ~state ~body =
    match ops.deliver record ~state ~body ~resume:false with
    | `Delivered | `Session_gone -> ignore (delete db record.notification_id)
    | `Conflict | `Failed ->
        (* Retain the row; the next sweep retries. *)
        ()
  in
  List.iter
    (fun record ->
      match record.status with
      | Completed | Error_status | Cancelled ->
          deliver_and_ack record ~state:(state_of_record record)
            ~body:(body_of_record record)
      | Running -> (
          match
            (try `Session (ops.session record.recovery.session_id)
             with _ -> `Unexpected)
          with
          | `Session None ->
              (* The owner is gone; the notice is owed to nobody. *)
              ignore (delete db record.notification_id)
          | `Session (Some (session_agent, directory)) ->
              if not (ops.directory_exists directory) then
                deliver_and_ack record ~state:"cancelled"
                  ~body:
                    (body_of_record ~failure:Project_gone record)
              else
                let agent =
                  match record.recovery.target with
                  | Some { agent = Some agent; _ } -> agent
                  | _ ->
                      Option.value session_agent ~default:default_agent
                in
                (try ops.track record ~agent
                 with _ ->
                   deliver_and_ack record ~state:"cancelled"
                     ~body:(body_of_record ~failure:Unexpected record))
          | `Unexpected ->
              deliver_and_ack record ~state:"cancelled"
                ~body:(body_of_record ~failure:Unexpected record)))
    (pending db)

(* ---------- shell recovery rows (job/recovery.ts Shell +
   restart.ts recoverShellJob/restartMessage) ----------

   A backgrounded shell job is durable from the moment it
   backgrounds (persistent codemode shells from start): the row
   carries {kind:"shell", sessionID, shellID, command,
   persistent?} until its completion notice is admitted. A
   restarted server reattaches a still-known shell, replays a
   terminal row's stored outcome, and reports a running row
   whose shell is gone as cancelled ("Command cancelled because
   the server restarted"). Foreground shells have no row until
   they background, exactly like job.ts markBackground. *)

type shell_recovery = {
  shell_session_id : string;
  shell_id : string;
  command : string;
  persistent : bool;
}

let shell_recovery_json (recovery : shell_recovery) =
  Json.Object
    ([
       ("kind", Json.String "shell");
       ("sessionID", Json.String recovery.shell_session_id);
       ("shellID", Json.String recovery.shell_id);
       ("command", Json.String recovery.command);
     ]
    @
    if recovery.persistent then [ ("persistent", Json.Bool true) ]
    else [])

let shell_recovery_of_json json =
  match
    ( string_field json "kind",
      string_field json "sessionID",
      string_field json "shellID",
      string_field json "command" )
  with
  | Some "shell", Some shell_session_id, Some shell_id, Some command ->
      Some
        {
          shell_session_id;
          shell_id;
          command;
          persistent =
            (match Json.find "persistent" json with
             | Some (Json.Bool true) -> true
             | _ -> false);
        }
  | _ -> None

type shell_record = {
  shell_notification_id : string;
  shell_status : status;
  shell_output : string option;
  shell_error : string option;
  shell_recovery : shell_recovery;
  shell_time_created : int64;
  shell_time_updated : int64;
}

let shell_memory : (string, shell_record) Hashtbl.t = Hashtbl.create 16

let shell_upsert_sql (record : shell_record) =
  "INSERT INTO job (notification_id, id, session_id, child_session_id, \
   kind, title, status, output, error, recovery, time_created, \
   time_updated) VALUES ("
  ^ String.concat ", "
      [
        Sqlite_store.sql_text record.shell_notification_id;
        Sqlite_store.sql_text record.shell_recovery.shell_id;
        Sqlite_store.sql_text record.shell_recovery.shell_session_id;
        "NULL";
        Sqlite_store.sql_text "shell";
        Sqlite_store.sql_text record.shell_recovery.command;
        Sqlite_store.sql_text (status_to_string record.shell_status);
        Sqlite_store.sql_text_opt record.shell_output;
        Sqlite_store.sql_text_opt record.shell_error;
        Sqlite_store.sql_text
          (Json.to_string (shell_recovery_json record.shell_recovery));
        Sqlite_store.sql_int64 record.shell_time_created;
        Sqlite_store.sql_int64 record.shell_time_updated;
      ]
  ^ ") ON CONFLICT(notification_id) DO UPDATE SET status = \
     excluded.status, output = excluded.output, error = excluded.error, \
     recovery = excluded.recovery, time_updated = excluded.time_updated;"

let persist_shell (db : Sqlite_store.t option) (record : shell_record) =
  match db with
  | None ->
      with_memory (fun () ->
          Hashtbl.replace shell_memory record.shell_notification_id
            record);
      true
  | Some db -> (
      match Sqlite_store.exec db (shell_upsert_sql record) with
      | Ok _ -> true
      | Error _ -> false)

let delete_shell (db : Sqlite_store.t option) notification_id =
  match db with
  | None ->
      with_memory (fun () -> Hashtbl.remove shell_memory notification_id);
      true
  | Some _ -> delete db notification_id

let shell_record_of_row row =
  match row with
  | [
      Some notification_id;
      Some _id;
      Some _session_id;
      _child_session_id;
      Some kind;
      _title;
      Some status;
      output;
      error;
      Some recovery_raw;
      Some time_created;
      Some time_updated;
    ] ->
      if kind <> "shell" then None
      else (
        match
          ( status_of_string status,
            (match Json.parse recovery_raw with
             | Ok json -> shell_recovery_of_json json
             | Error _ -> None),
            Int64.of_string_opt time_created,
            Int64.of_string_opt time_updated )
        with
        | Some shell_status, Some shell_recovery, Some shell_time_created,
          Some shell_time_updated ->
            Some
              {
                shell_notification_id = notification_id;
                shell_status;
                shell_output = output;
                shell_error = error;
                shell_recovery;
                shell_time_created;
                shell_time_updated;
              }
        | _ -> None)
  | _ -> None

(* pendingBackground shell rows, oldest first; undecodable rows
   drop from the result, not the table. *)
let pending_shell (db : Sqlite_store.t option) =
  match db with
  | None ->
      with_memory (fun () ->
          Hashtbl.fold (fun _ record acc -> record :: acc) shell_memory [])
      |> List.sort (fun a b ->
             match
               Int64.compare a.shell_time_created b.shell_time_created
             with
             | 0 ->
                 String.compare a.shell_notification_id
                   b.shell_notification_id
             | order -> order)
  | Some db -> (
      match
        Sqlite_store.query db
          [
            "notification_id";
            "id";
            "session_id";
            "child_session_id";
            "kind";
            "title";
            "status";
            "output";
            "error";
            "recovery";
            "time_created";
            "time_updated";
          ]
          "FROM job ORDER BY time_created ASC, notification_id ASC"
      with
      | Ok rows -> List.filter_map shell_record_of_row rows
      | Error _ -> [])

(* ---------- generic background rows (job.ts persistBackground
   for the image/codemode/subagent kinds; shell/video keep
   their typed records above) ----------

   Recovery shapes (job/recovery.ts): image {kind, sessionID,
   path, model}, codemode {kind, sessionID, jobID}, subagent
   {kind, parentSessionID, childSessionID, agent, description}
   (outstanding/afterSeq ride along when present). Row title
   is recoveryTitle: image path, "Code Mode script", subagent
   description. The conflict update touches only status /
   output / error / recovery / time_updated, as
   upsertBackground does. *)

let image_recovery_json ~session_id ~path ~model =
  Json.Object
    [ ("kind", Json.String "image");
      ("sessionID", Json.String session_id);
      ("path", Json.String path);
      ("model", Json.String model) ]

let codemode_recovery_json ~session_id ~job_id =
  Json.Object
    [ ("kind", Json.String "codemode");
      ("sessionID", Json.String session_id);
      ("jobID", Json.String job_id) ]

let subagent_recovery_json ~parent_session_id ~child_session_id ~agent
    ~description =
  Json.Object
    [ ("kind", Json.String "subagent");
      ("parentSessionID", Json.String parent_session_id);
      ("childSessionID", Json.String child_session_id);
      ("agent", Json.String agent);
      ("description", Json.String description) ]

(* No database attached: generic rows live in this table so
   persist/delete still pair up within the process. *)
let generic_memory : (string, unit) Hashtbl.t = Hashtbl.create 16

let persist_row_db (db : Sqlite_store.t option) ~notification_id ~id
    ~session_id ~child_session_id ~kind ~title ~status ~output ~error
    ~recovery ~time_created =
  match db with
  | None ->
      with_memory (fun () ->
          Hashtbl.replace generic_memory notification_id ());
      true
  | Some db -> (
      let sql =
        "INSERT INTO job (notification_id, id, session_id, \
         child_session_id, kind, title, status, output, error, \
         recovery, time_created, time_updated) VALUES ("
        ^ String.concat ", "
            [ Sqlite_store.sql_text notification_id;
              Sqlite_store.sql_text id;
              Sqlite_store.sql_text session_id;
              Sqlite_store.sql_text_opt child_session_id;
              Sqlite_store.sql_text kind;
              Sqlite_store.sql_text_opt title;
              Sqlite_store.sql_text (status_to_string status);
              Sqlite_store.sql_text_opt output;
              Sqlite_store.sql_text_opt error;
              Sqlite_store.sql_text (Json.to_string recovery);
              Sqlite_store.sql_int64 time_created;
              Sqlite_store.sql_int64 (Message.now_ms ()) ]
        ^ ") ON CONFLICT(notification_id) DO UPDATE SET status = \
           excluded.status, output = excluded.output, error = \
           excluded.error, recovery = excluded.recovery, \
           time_updated = excluded.time_updated;"
      in
      match Sqlite_store.exec db sql with
      | Ok _ -> true
      | Error _ -> false)

let delete_row_db (db : Sqlite_store.t option) notification_id =
  match db with
  | None ->
      with_memory (fun () -> Hashtbl.remove generic_memory notification_id);
      true
  | Some _ -> delete db notification_id

(* The durable row of a live backgrounded shell/image job,
   written by the Background_jobs persist hook on
   background/settle/cancel. A claimed (wait read it inline)
   or quiet-cancelled job deletes its row instead of
   resurrecting a terminal one. Video rows are written by
   [track] itself, not this hook. *)
let persist_shell_job (db : Sqlite_store.t option) (job : Background_jobs.job) =
  match (job.kind, job.notification_id, job.recovery) with
  | Background_jobs.Shell, Some notification_id, Some recovery_json -> (
      match shell_recovery_of_json recovery_json with
      | None -> ()
      | Some shell_recovery ->
          if job.claimed || job.quiet_cancelled then
            ignore (delete_shell db notification_id)
          else
            let shell_status =
              match job.status with
              | Background_jobs.Running -> Running
              | Background_jobs.Completed -> Completed
              | Background_jobs.Error_status -> Error_status
              | Background_jobs.Cancelled -> Cancelled
            in
            ignore
              (persist_shell db
                 {
                   shell_notification_id = notification_id;
                   shell_status;
                   shell_output =
                     (if shell_status = Completed then Some job.body
                      else None);
                   shell_error =
                     (if shell_status = Error_status then Some job.body
                      else None);
                   shell_recovery;
                   shell_time_created =
                     Int64.of_float (job.started_at *. 1000.);
                   shell_time_updated = Message.now_ms ();
                 }))
  | Background_jobs.Image, Some notification_id, Some recovery_json -> (
      (* image-generate.ts: background from creation, recovery
         {kind:image, sessionID, path, model}, title = path. *)
      match
        ( string_field recovery_json "kind",
          string_field recovery_json "sessionID",
          string_field recovery_json "path",
          string_field recovery_json "model" )
      with
      | Some "image", Some session_id, Some path, Some _model ->
          if job.claimed || job.quiet_cancelled then
            ignore (delete_row_db db notification_id)
          else
            let status =
              match job.status with
              | Background_jobs.Running -> Running
              | Background_jobs.Completed -> Completed
              | Background_jobs.Error_status -> Error_status
              | Background_jobs.Cancelled -> Cancelled
            in
            ignore
              (persist_row_db db ~notification_id ~id:job.id ~session_id
                 ~child_session_id:None ~kind:"image" ~title:(Some path)
                 ~status
                 ~output:
                   (if status = Completed then Some job.body else None)
                 ~error:
                   (if status = Error_status then Some job.body else None)
                 ~recovery:recovery_json
                 ~time_created:(Int64.of_float (job.started_at *. 1000.)))
      | _ -> ())
  | _ -> ()

let complete_shell_job (db : Sqlite_store.t option) (job : Background_jobs.job) =
  match (job.kind, job.notification_id) with
  | Background_jobs.Shell, Some notification_id ->
      ignore (delete_shell db notification_id)
  | Background_jobs.Image, Some notification_id ->
      ignore (delete_row_db db notification_id)
  | _ -> ()

(* Install the durable-row hooks against [db] (memory fallback
   when [None], rows then live only in this process). Idempotent;
   the host calls it once the store is wired, before shells run. *)
let attached_db : Sqlite_store.t option option ref = ref None

let attach (db : Sqlite_store.t option) =
  attached_db := Some db;
  Background_jobs.persist_hook := Some (persist_shell_job db);
  Background_jobs.complete_hook := Some (complete_shell_job db)

(* Creation-side rows for the registries that live outside
   Background_jobs (codemode_exec, the cli subagent table).
   No attach yet means no store is wired: nothing persists,
   matching the shell hook never being installed. *)
let persist_codemode_row ~notification_id ~id ~session_id ~status ~output
    ~error ~started_ms =
  match !attached_db with
  | None -> ()
  | Some db ->
      ignore
        (persist_row_db db ~notification_id ~id ~session_id
           ~child_session_id:None ~kind:"codemode"
           ~title:(Some "Code Mode script") ~status ~output ~error
           ~recovery:(codemode_recovery_json ~session_id ~job_id:id)
           ~time_created:(Int64.of_int started_ms))

let persist_subagent_row ~notification_id ~parent_session_id
    ~child_session_id ~agent ~description ~status ~output ~error
    ~started_ms =
  match !attached_db with
  | None -> ()
  | Some db ->
      ignore
        (persist_row_db db ~notification_id ~id:child_session_id
           ~session_id:parent_session_id
           ~child_session_id:(Some child_session_id) ~kind:"subagent"
           ~title:(Some description) ~status ~output ~error
           ~recovery:
             (subagent_recovery_json ~parent_session_id ~child_session_id
                ~agent ~description)
           ~time_created:(Int64.of_int started_ms))

(* completeBackground: the notice was admitted (or wait
   claimed the result inline), so the row goes. *)
let delete_row notification_id =
  match !attached_db with
  | None -> ()
  | Some db -> ignore (delete_row_db db notification_id)

(* ---------- restart sweep, generic kinds (restart.ts
   recoverToolJob / recoverCodeModeJob / recoverSubagent) ----------

   Image rows report through restartMessage: running degrades
   to cancelled, terminal rows replay stored output/error with
   defaults. Codemode rows report through CodeModeJob.notice
   (codemode/job.ts): running is cancelled "Interrupted by
   server restart.", terminal replays output ?? error ??
   state. A running codemode row first goes through
   recoverCodeModeJob's resume attempt: when the host can
   wait on the saved snapshot again (full_codemode on,
   session and execute call found, snapshot usable) the job
   resumes under its ID and row, and no notice is replayed
   here -- its settled result arrives as the normal
   background notice. Only a refused resume takes the
   failJob path (discard the saved run, notice + delete on
   admit); a job already running in this process is left
   alone. Subagent rows: an invalid child/parent
   pair deletes silently, a terminal row replays its report
   (subagent-completion.ts deliver defaults), and a running
   row is handed back for rehydration as a held job -- never
   reported cancelled (the original resumes or holds it).
   Notices admit resume:false under the notification id; the
   row is deleted only once admitted, a session-gone owner
   acknowledges, and a conflict retains the row for the next
   sweep. Undecodable recovery drops from the sweep, row
   retained (pendingBackground). *)

type generic_record = {
  g_notification_id : string;
  g_id : string;
  g_session_id : string; (* owner; the parent for subagent *)
  g_child_session_id : string option;
  g_kind : string; (* "image" | "codemode" | "subagent" *)
  g_title : string option;
  g_status : status;
  g_output : string option;
  g_error : string option;
  g_path : string option; (* image *)
  g_model : string option; (* image *)
  g_agent : string option; (* subagent *)
  g_description : string option; (* subagent *)
  g_time_created : int64;
}

let generic_record_of_row row =
  match row with
  | [
      Some notification_id;
      Some id;
      Some session_id;
      child_session_id;
      Some kind;
      title;
      Some status;
      output;
      error;
      Some recovery_raw;
      Some time_created;
      Some _time_updated;
    ] -> (
      match
        ( status_of_string status,
          Json.parse recovery_raw,
          Int64.of_string_opt time_created )
      with
      | Some g_status, Ok recovery, Some g_time_created ->
          let base =
            {
              g_notification_id = notification_id;
              g_id = id;
              g_session_id = session_id;
              g_child_session_id = child_session_id;
              g_kind = kind;
              g_title = title;
              g_status;
              g_output = output;
              g_error = error;
              g_path = None;
              g_model = None;
              g_agent = None;
              g_description = None;
              g_time_created;
            }
          in
          (match
             ( kind,
               string_field recovery "kind",
               string_field recovery "sessionID",
               string_field recovery "path",
               string_field recovery "model",
               string_field recovery "jobID",
               string_field recovery "parentSessionID",
               string_field recovery "childSessionID",
               string_field recovery "agent",
               string_field recovery "description" )
           with
          | "image", Some "image", Some _, Some path, Some model, _, _, _,
            _, _ ->
              Some { base with g_path = Some path; g_model = Some model }
          | "codemode", Some "codemode", Some _, _, _, Some _, _, _, _, _
            ->
              Some base
          | "subagent", Some "subagent", _, _, _, _, Some _,
            Some child, Some agent, Some description ->
              Some
                {
                  base with
                  g_child_session_id = Some child;
                  g_agent = Some agent;
                  g_description = Some description;
                }
          | _ -> None)
      | _ -> None)
  | _ -> None

let pending_generic (db : Sqlite_store.t option) =
  match db with
  | None -> []
  | Some db -> (
      match
        Sqlite_store.query db
          [
            "notification_id";
            "id";
            "session_id";
            "child_session_id";
            "kind";
            "title";
            "status";
            "output";
            "error";
            "recovery";
            "time_created";
            "time_updated";
          ]
          "FROM job ORDER BY time_created ASC, notification_id ASC"
      with
      | Ok rows -> List.filter_map generic_record_of_row rows
      | Error _ -> [])

let generic_state_of_record (record : generic_record) =
  match record.g_status with
  | Running -> "cancelled"
  | status -> status_to_string status

let generic_body_of_record (record : generic_record) =
  match record.g_kind with
  | "codemode" -> (
      match record.g_status with
      | Running -> "Interrupted by server restart."
      | _ ->
          Option.value
            (match record.g_output with
             | Some _ as output -> output
             | None -> record.g_error)
            ~default:(generic_state_of_record record))
  | "subagent" -> (
      match record.g_status with
      | Completed ->
          Option.value record.g_output
            ~default:"Subagent completed without a text response."
      | Error_status ->
          Option.value record.g_error ~default:"Subagent failed"
      | Cancelled ->
          Option.value
            (match record.g_output with
             | Some _ as output -> output
             | None -> record.g_error)
            ~default:"Subagent cancelled"
      | Running -> "")
  | _ ->
      (* image (restartMessage) *)
      let path = Option.value record.g_path ~default:"" in
      (match record.g_status with
       | Running ->
           Printf.sprintf
             "Image request for %s was cancelled because the server \
              restarted."
             path
       | Completed ->
           Option.value record.g_output
             ~default:
               (Printf.sprintf "Image request finished. Saved image: %s (%s)."
                  path
                  (Option.value record.g_model ~default:""))
       | Error_status ->
           Option.value record.g_error
             ~default:(Printf.sprintf "Image request failed for %s." path)
       | Cancelled ->
           Printf.sprintf "Image request for %s was cancelled." path)

type generic_sweep_ops = {
  deliver_generic :
    generic_record -> state:string -> body:string -> delivery;
  (* Child exists, belongs to the parent, parent exists
     (recoverSubagent's first check). *)
  subagent_valid : generic_record -> bool;
  (* Already running in this process: leave the row to its
     watcher (recoverCodeModeJob's first check). *)
  live_running : generic_record -> bool;
  (* Running subagent: rehydrate as a held job under its
     existing notification id; the row stays. *)
  rehydrate_subagent : generic_record -> unit;
  (* Running codemode: resume the saved snapshot as the job
     that was running it (recoverCodeModeJob); [true] when
     this boot took the run over, so the row stays and no
     interruption notice is replayed. [false] refuses the
     resume (flag off, session/call gone, no usable
     snapshot; the host discards the saved run) and the row
     takes the failJob notice path. *)
  resume_codemode : generic_record -> bool;
}

let sweep_generic ~(db : Sqlite_store.t option) ops =
  List.iter
    (fun record ->
      let deliver_and_ack () =
        match
          ops.deliver_generic record
            ~state:(generic_state_of_record record)
            ~body:(generic_body_of_record record)
        with
        | `Delivered | `Session_gone ->
            ignore (delete_row_db db record.g_notification_id)
        | `Conflict | `Failed -> ()
      in
      if record.g_kind = "subagent" then
        if not (ops.subagent_valid record) then
          ignore (delete_row_db db record.g_notification_id)
        else
          (match record.g_status with
           | Running ->
               if not (ops.live_running record) then
                 ops.rehydrate_subagent record
           | Completed | Error_status | Cancelled -> deliver_and_ack ())
      else if
        record.g_status = Running && ops.live_running record
      then ()
      else if
        record.g_kind = "codemode" && record.g_status = Running
        && ops.resume_codemode record
      then
        (* Resumed: the job owns its row again; the settled
           notice deletes it, as in CodeModeJob.resume. *)
        ()
      else deliver_and_ack ())
    (pending_generic db)

(* Reconnect (shell.ts reconnect): the notification id of the
   shell's existing durable row, if a previous server left one. *)
let shell_notification_id shell_id =
  match !attached_db with
  | None -> None
  | Some db ->
      pending_shell db
      |> List.find_opt (fun record ->
             record.shell_recovery.shell_id = shell_id)
      |> Option.map (fun record -> record.shell_notification_id)

(* restartMessage shell body/state. *)
let shell_body_of_record (record : shell_record) =
  match record.shell_status with
  | Running -> "Command cancelled because the server restarted"
  | Completed -> Option.value record.shell_output ~default:"Command completed"
  | Error_status -> Option.value record.shell_error ~default:"Command failed"
  | Cancelled -> "Command cancelled"

let shell_state_of_record (record : shell_record) =
  match record.shell_status with
  | Running -> "cancelled"
  | status -> status_to_string status

type shell_sweep_ops = {
  shell_session_exists : string -> bool;
  (* Reattach a running shell still known to the registry under
     its existing notification id; [false] when it is gone. *)
  reattach : shell_record -> bool;
  deliver_shell :
    shell_record -> state:string -> body:string -> delivery;
}

let sweep_shell ~(db : Sqlite_store.t option) ops =
  List.iter
    (fun record ->
      let deliver_and_ack () =
        match
          ops.deliver_shell record
            ~state:(shell_state_of_record record)
            ~body:(shell_body_of_record record)
        with
        | `Delivered | `Session_gone ->
            ignore (delete_shell db record.shell_notification_id)
        | `Conflict | `Failed -> ()
      in
      if not (ops.shell_session_exists record.shell_recovery.shell_session_id)
      then
        (* The owner is gone; the notice is owed to nobody. *)
        ignore (delete_shell db record.shell_notification_id)
      else
        match record.shell_status with
        | Running ->
            if ops.reattach record then
              (* Watched again; its row stays until the notice is
                 admitted. *)
              ()
            else deliver_and_ack ()
        | Completed | Error_status | Cancelled -> deliver_and_ack ())
    (pending_shell db)

(* ---------- video track authorization plan
   (video-generate.ts track + restart.ts recoverVideoJob) ----------

   The per-file re-authorization a background video copy runs,
   decided from the recovery target alone -- never from whatever
   tool call happens to be in flight when the copy settles. The
   invocation context is the original generate_video call's
   {sessionID, agent, messageID, callID} (agent resolved by the
   caller: target.agent ?? session.agent ?? default), resources
   resolve against target.base, an already-authorized external
   directory only re-checks for a deny, and the edit assert asks
   only when a sibling (index > 0) replaces an existing file. *)

type authorize_mode = Assert | Assert_not_denied

type authorize_request = {
  mode : authorize_mode;
  action : string;
  resources : string list;
  save : string list option;
}

type authorize_context = {
  session_id : string;
  agent : string;
  message_id : string;
  call_id : string;
  base_directory : string;
  cwd : string option;
}

let authorize_context ~session_id ~agent (target : target) =
  {
    session_id;
    agent;
    message_id = target.message_id;
    call_id = target.call_id;
    base_directory = target.base_directory;
    cwd = target.cwd;
  }

let authorize_plan (target : target) ~index ~file ~exists =
  let inside = Tool_read.contains ~root:target.base_directory file in
  let resource =
    if inside then
      if file = target.base_directory then "."
      else
        String.sub file
          (String.length target.base_directory + 1)
          (String.length file - String.length target.base_directory - 1)
    else file
  in
  let external_resource = Filename.dirname file ^ "/*" in
  let external_requests =
    if inside then []
    else if List.mem external_resource target.authorized_external then
      [
        {
          mode = Assert_not_denied;
          action = "external_directory";
          resources = [ external_resource ];
          save = None;
        };
      ]
    else
      [
        {
          mode = Assert;
          action = "external_directory";
          resources = [ external_resource ];
          save = Some [ external_resource ];
        };
      ]
  in
  external_requests
  @ [
      {
        mode = (if index > 0 && exists then Assert else Assert_not_denied);
        action = "edit";
        resources = [ resource ];
        save = (if index > 0 && exists then Some [ "*" ] else None);
      };
    ]

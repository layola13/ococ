(* SQLite persistence for session/message/credential, mirroring
   opencode's opencode.db (packages/core/src/database/database.ts,
   session/sql.ts, credential/sql.ts, database/schema.gen.ts).

   Backend choice (see docs/SQLITE.md): the system [sqlite3] CLI as a
   long-lived child process, so no new OCaml dependency is introduced.
   The OCaml [sqlite3] bindings (5.4.2, MIT) need conf-sqlite3 build
   headers that are not present on this machine; this module keeps the
   same API shape a bindings backend would expose, so it can be swapped
   later without changing callers.

   Table shapes are the original ones: the full schema.gen.ts
   schema (33 tables) with the original column order, defaults,
   foreign keys and index names. Assistant content lives in [session_part] rows and the
   message row keeps an empty [content] envelope, as in the original
   projector with part rows enabled; [session_message.data] omits
   [id] and [type], which are columns. *)

type error =
  | Sqlite_error of string
  | Not_found of string
  | Decode_error of string
  | Invalid of string

let error_to_string = function
  | Sqlite_error message -> message
  | Not_found id -> "not found: " ^ id
  | Decode_error message -> message
  | Invalid message -> message

let ( let* ) = Result.bind

(* Argument form for the sqlite3 CLI. Old sqlite3 releases (Debian 11
   3.34, Ubuntu 22.04 3.37) reject a [--] separator with "unknown
   option: -", so never pass one; a relative path whose first
   component starts with [-] gets a [./] prefix instead, which names
   the same file without looking like an option. Absolute paths and
   [:memory:] pass through unchanged. *)
let cli_path path =
  if path = ":memory:" || path = "" || path.[0] <> '-' then path
  else "./" ^ path

(* --- SQL literal encoding -------------------------------------------------
   Every caller string reaches SQLite as CAST(x'<hex>' AS TEXT), never
   interpolated raw, so quoting/injection is impossible by construction
   and arbitrary bytes (quotes, newlines, UTF-8) round-trip. Query
   results come back hex-encoded per column for the same reason. *)

let hex_encode s =
  let buf = Buffer.create (String.length s * 2) in
  String.iter
    (fun c -> Buffer.add_string buf (Printf.sprintf "%02x" (Char.code c)))
    s;
  Buffer.contents buf

let hex_decode s =
  let digit c =
    match c with
    | '0' .. '9' -> Char.code c - Char.code '0'
    | 'a' .. 'f' -> Char.code c - Char.code 'a' + 10
    | 'A' .. 'F' -> Char.code c - Char.code 'A' + 10
    | _ -> invalid_arg "bad hex"
  in
  if String.length s mod 2 <> 0 then invalid_arg "bad hex";
  String.init (String.length s / 2) (fun i ->
      Char.chr ((digit s.[2 * i] * 16) + digit s.[(2 * i) + 1]))

let sql_text s = "CAST(x'" ^ hex_encode s ^ "' AS TEXT)"
let sql_text_opt = function None -> "NULL" | Some s -> sql_text s
let sql_int64 v = Int64.to_string v
let sql_int v = string_of_int v
let sql_bool v = if v then "1" else "0"

(* One encoded result column: 'N' for NULL, 'V' ^ hex(text) otherwise. *)
let encoded_column expr =
  "(CASE WHEN (" ^ expr ^ ") IS NULL THEN 'N' ELSE 'V' || hex(CAST((" ^ expr
  ^ ") AS TEXT)) END)"

let select_encoded columns rest =
  "SELECT "
  ^ String.concat " || '|' || " (List.map encoded_column columns)
  ^ " " ^ rest ^ ";"

let decode_row line =
  String.split_on_char '|' line
  |> List.map (fun field ->
         if field = "N" then None
         else if String.length field > 0 && field.[0] = 'V' then
           Some (hex_decode (String.sub field 1 (String.length field - 1)))
         else invalid_arg ("bad encoded field: " ^ field))

let is_encoded_row line =
  let rec fields = function
    | [] -> true
    | "N" :: rest -> fields rest
    | field :: rest ->
        String.length field > 0
        && field.[0] = 'V'
        && (let hex = String.sub field 1 (String.length field - 1) in
            String.length hex mod 2 = 0
            && String.for_all
                 (fun c ->
                   (c >= '0' && c <= '9')
                   || (c >= 'a' && c <= 'f')
                   || (c >= 'A' && c <= 'F'))
                 hex)
        && fields rest
  in
  line <> "" && fields (String.split_on_char '|' line)

(* --- child process -------------------------------------------------------- *)

type t = {
  path : string;
  sqlite3 : string;
  schema : bool;
  mutable pid : int option;
  mutable stdin_fd : Unix.file_descr option;
  mutable stdout_fd : Unix.file_descr option;
  mutable counter : int;
  mutable media_blob : bool;
  mutable blob_dir : string option;
  mutable in_transaction : bool;
  mutable bootstrapped : bool;
  (* One sqlite3 subprocess speaks a request/response protocol on
     its pipes; scheduler/heartbeat/watch threads share the store
     with handlers, so scripts serialize here. *)
  mutex : Mutex.t;
  (* Incremental save cache: session_id -> message_id ->
     (physical message, seq) as last written/loaded. Messages
     are immutable records, so physical identity means the row
     (data, parts, assets, blob refs) is already in the DB.
     Without this every settle persist deleted and reinserted
     the whole history, freezing the UI at final on long
     sessions (0.1.57). *)
  saved_messages :
    (string, (string, Message.t * int) Hashtbl.t) Hashtbl.t;
  (* Fork copies not yet persisted: new message id -> (source
     session, source message). The original fork projection
     copies row.data raw; here the copy is a typed message, so
     its first save merges the source row under the encoding
     (merge_unknown) instead of dropping nested unknown fields.
     Entries are consumed by that save. *)
  fork_sources : (string, string * string) Hashtbl.t;
  (* Decoded-history cache (opencode 2.7: decoded session history
     is cached across steps). Key is the exact stored row
     (id, type, data, part data in ordinal order), so a new or
     edited message can never be served stale: its key differs.
     Messages are immutable, so sharing the decoded record is
     safe. Bounded FIFO: at most [decoded_cache_max_bytes] of
     key bytes and [decoded_cache_max_entries] entries; a single
     row larger than [decoded_cache_max_entry_bytes] is decoded
     fresh every time instead of pinning it. *)
  decoded_cache :
    (string * string * string * string list, Message.t) Hashtbl.t;
  decoded_cache_order :
    (string * string * string * string list) Queue.t;
  mutable decoded_cache_bytes : int;
  mutable decoded_cache_hits : int;
  mutable decoded_cache_misses : int;
  decoded_cache_mutex : Mutex.t;
  (* Whole-history cache on top of the per-message decode cache:
     (session, order, limit, type) -> (fingerprint, approx bytes,
     decoded history). The fingerprint is one aggregate query
     over the session's message+part rows (counts, max seq,
     summed data lengths, max time_updated), so an append/delete
     by any process changes it; this store's own mutations also
     invalidate explicitly (a same-length in-place edit can keep
     every aggregate). Bounded FIFO like the decode cache. *)
  history_cache :
    ( string * string * int option * string option,
      string list * int * Message.t list )
    Hashtbl.t;
  history_cache_order :
    (string * string * int option * string option) Queue.t;
  mutable history_cache_bytes : int;
  mutable history_cache_hits : int;
  mutable history_cache_misses : int;
}

let decoded_cache_max_bytes = 32 * 1024 * 1024
let decoded_cache_max_entries = 8192
let decoded_cache_max_entry_bytes = 4 * 1024 * 1024
let history_cache_max_bytes = 64 * 1024 * 1024
let history_cache_max_entries = 16

let history_cache_stats store =
  ( store.history_cache_hits,
    store.history_cache_misses,
    Hashtbl.length store.history_cache,
    store.history_cache_bytes )

(* Drop every cached history variant of [session_id] (own-store
   mutation). Decoded messages stay: their keys are exact rows. *)
let invalidate_history_cache store session_id =
  Mutex.lock store.decoded_cache_mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock store.decoded_cache_mutex)
    (fun () ->
      let doomed =
        Hashtbl.fold
          (fun ((sid, _, _, _) as key) (_, bytes, _) acc ->
            if sid = session_id then (key, bytes) :: acc else acc)
          store.history_cache []
      in
      List.iter
        (fun (key, bytes) ->
          Hashtbl.remove store.history_cache key;
          store.history_cache_bytes <- store.history_cache_bytes - bytes)
        doomed)

(* (hits, misses, entries, key bytes) for tests/diagnostics. *)
let decoded_cache_stats store =
  ( store.decoded_cache_hits,
    store.decoded_cache_misses,
    Hashtbl.length store.decoded_cache,
    store.decoded_cache_bytes )

let note_fork_copy store ~new_id ~source_session_id ~source_message_id =
  Hashtbl.replace store.fork_sources new_id
    (source_session_id, source_message_id)

(* projector session delete: repl.releaseSession per deleted
   session (parent and descendants). The cli registers the warm
   side (forget + host cache drop); persisted repl rows are
   deleted in remove_session below. *)
let repl_release_hook : (string -> unit) ref = ref (fun _ -> ())

let close_fds store =
  (match store.stdin_fd with
   | Some fd -> ( try Unix.close fd with Unix.Unix_error _ -> ())
   | None -> ());
  (match store.stdout_fd with
   | Some fd -> ( try Unix.close fd with Unix.Unix_error _ -> ())
   | None -> ());
  store.stdin_fd <- None;
  store.stdout_fd <- None

let reap store =
  match store.pid with
  | None -> ()
  | Some pid ->
      store.pid <- None;
      (try ignore (Unix.waitpid [] pid) with Unix.Unix_error _ -> ())

let mark_dead store =
  close_fds store;
  reap store;
  (* A dead connection rolls any open transaction back. *)
  store.in_transaction <- false

let spawn store =
  let in_read, in_write = Unix.pipe ~cloexec:true () in
  let out_read, out_write = Unix.pipe ~cloexec:true () in
  (* Windows: CreateProcess failure raises here instead of the
     child exiting 127; surface it on the output pipe so the
     first script reports it exactly like the Unix child did. *)
  let pid =
    try
      Platform.Process.spawn ~prog:store.sqlite3
        ~argv:
          [|
            store.sqlite3; "-batch"; "-noheader"; "-list";
            cli_path store.path;
          |]
        ~stdin:in_read ~stdout:out_write ~stderr:out_write
        ~exec_fail_message:(fun exn ->
          Printf.sprintf "sqlite3: cannot execute %s: %s" store.sqlite3
            (match exn with
             | Unix.Unix_error (error, _, _) -> Unix.error_message error
             | _ -> Printexc.to_string exn))
        ()
    with Unix.Unix_error (error, _, _) ->
      let message =
        Printf.sprintf "sqlite3: cannot execute %s: %s\n" store.sqlite3
          (Unix.error_message error)
      in
      (try
         ignore
           (Unix.write out_write (Bytes.unsafe_of_string message) 0
              (String.length message))
       with _ -> ());
      -1
  in
  Unix.close in_read;
  Unix.close out_write;
  Platform.Process.set_nonblock in_write;
  Platform.Process.set_nonblock out_read;
  store.pid <- (if pid > 0 then Some pid else None);
  store.stdin_fd <- Some in_write;
  store.stdout_fd <- Some out_read

(* Send one script and collect output lines up to a unique sentinel row.
   [.bail on] makes the CLI exit on the first SQL error; EOF before the
   sentinel is therefore the error signal, with the CLI's stderr text
   (merged into stdout) as the message. A file-backed store respawns
   lazily on the next operation; [:memory:] cannot, its data is gone. *)
let run_script_locked store script =
  match (store.stdin_fd, store.stdout_fd) with
  | Some stdin_fd, Some stdout_fd ->
      store.counter <- store.counter + 1;
      let sentinel =
        Printf.sprintf "__lion_sqlite_done_%d__" store.counter
      in
      let payload =
        script ^ "\nSELECT " ^ encoded_column (sql_text sentinel) ^ ";\n"
      in
      let deadline = Unix.gettimeofday () +. 30. in
      let written = ref 0 in
      (* Windows pipes cannot select/nonblock: write the payload
         from a thread (blocking) and only poll the read side
         through Platform.Process.select. *)
      if Platform.is_windows then begin
        written := String.length payload;
        ignore
          (Thread.create
             (fun () ->
               try
                 let rec write_all pos =
                   if pos < String.length payload then
                     write_all
                       (pos
                       + Unix.write stdin_fd
                           (Bytes.unsafe_of_string payload)
                           pos
                           (String.length payload - pos))
                 in
                 write_all 0
               with _ -> ())
             ())
      end;
      (* Partial-line chunks, newest first. A row can be MBs of
         JSON on one line; re-splitting the whole pending buffer
         per 8K chunk made pump quadratic in the row size (pure
         CPU, seconds on a large session row). Chunks without a
         newline are only consed; the join+split happens once,
         when a newline actually arrives. *)
      let pending = ref [] in
      let pending_text () = String.concat "" (List.rev !pending) in
      let lines = ref [] in
      let chunk = Bytes.create 8192 in
      let rec pump () =
        let remaining = deadline -. Unix.gettimeofday () in
        if remaining <= 0. then begin
          (match store.pid with
           | Some pid -> ( try Platform.Process.kill pid Platform.Process.Kill with _ -> ())
           | None -> ());
          mark_dead store;
          Error (Sqlite_error "sqlite3 timed out")
        end
        else
          let want_write = !written < String.length payload in
          let readable, writable, _ =
            try
              Platform.Process.select [ stdout_fd ]
                (if want_write then [ stdin_fd ] else [])
                [] remaining
            with Unix.Unix_error (Unix.EINTR, _, _) -> ([], [], [])
          in
          (if writable <> [] then
             try
               let n =
                 Unix.write stdin_fd
                   (Bytes.unsafe_of_string payload)
                   !written
                   (String.length payload - !written)
               in
               written := !written + n
             with
             | Unix.Unix_error (Unix.EAGAIN, _, _) -> ()
             | Unix.Unix_error _ -> written := String.length payload);
          if readable = [] then pump ()
          else
            match
              try Unix.read stdout_fd chunk 0 (Bytes.length chunk)
              with Unix.Unix_error (Unix.EAGAIN, _, _) -> -1
            with
            | -1 -> pump ()
            | 0 ->
                (* EOF: CLI exited (SQL error under .bail, or crash). *)
                let rest = pending_text () in
                if rest <> "" then lines := rest :: !lines;
                mark_dead store;
                let output =
                  List.rev !lines
                  |> List.filter (fun line -> line <> "")
                  |> String.concat "\n"
                in
                Error
                  (Sqlite_error
                     (if output = "" then "sqlite3 exited unexpectedly"
                      else output))
            | n ->
                let piece = Bytes.sub_string chunk 0 n in
                if not (String.contains piece '\n') then begin
                  pending := piece :: !pending;
                  pump ()
                end
                else
                let text = pending_text () ^ piece in
                let parts = String.split_on_char '\n' text in
                let complete, tail =
                  match List.rev parts with
                  | last :: rev_rest -> (List.rev rev_rest, last)
                  | [] -> ([], "")
                in
                pending := (if tail = "" then [] else [ tail ]);
                let rec scan = function
                  | [] -> pump ()
                  | line :: rest ->
                      if
                        is_encoded_row line
                        && decode_row line = [ Some sentinel ]
                      then Ok (List.rev !lines)
                      else begin
                        lines := line :: !lines;
                        scan rest
                      end
                in
                scan complete
      in
      pump ()
  | _ -> Error (Sqlite_error "sqlite3 connection is closed")

(* Full current schema, database/schema.gen.ts verbatim (33 tables
   + indexes), with IF NOT EXISTS so opening an existing database
   only fills what is missing. *)
let run_script store script =
  Mutex.lock store.mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock store.mutex)
    (fun () -> run_script_locked store script)

let full_tables =
  [ "account_state"; "account"; "control_account"; "artifact"; "automation"; "blob_v2"; "codemode_repl_blob_ref"; "codemode_repl_blob"; "codemode_repl_session"; "credential"; "env_secret"; "event_sequence"; "event"; "job"; "kv"; "machine"; "permission"; "project_directory"; "project"; "blob_ref_v2"; "instruction_blob"; "instruction_entry"; "instruction_state"; "blob_ref"; "blob"; "session_asset"; "session_inbox"; "session_message"; "session_part"; "session_v2"; "space"; "workspace"; "worktree" ]

let schema_sql =
  {|
CREATE TABLE IF NOT EXISTS `account_state` (
          `id` integer PRIMARY KEY,
          `active_account_id` text,
          `active_org_id` text,
          CONSTRAINT `fk_account_state_active_account_id_account_id_fk` FOREIGN KEY (`active_account_id`) REFERENCES `account`(`id`) ON DELETE SET NULL
        );
CREATE TABLE IF NOT EXISTS `account` (
          `id` text PRIMARY KEY,
          `email` text NOT NULL,
          `url` text NOT NULL,
          `access_token` text NOT NULL,
          `refresh_token` text NOT NULL,
          `token_expiry` integer,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `control_account` (
          `email` text NOT NULL,
          `url` text NOT NULL,
          `access_token` text NOT NULL,
          `refresh_token` text NOT NULL,
          `token_expiry` integer,
          `active` integer NOT NULL,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL,
          CONSTRAINT `control_account_pk` PRIMARY KEY(`email`, `url`)
        );
CREATE TABLE IF NOT EXISTS `artifact` (
          `id` text PRIMARY KEY,
          `project_id` text NOT NULL,
          `session_id` text,
          `directory` text NOT NULL,
          `provider` text NOT NULL,
          `title` text NOT NULL,
          `entry` text NOT NULL,
          `url` text NOT NULL,
          `visibility` text,
          `destination` text,
          `manifest` text DEFAULT '{"spa":false,"bindings":[],"crons":[]}' NOT NULL,
          `receipt` text,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `automation` (
          `id` text PRIMARY KEY,
          `project_id` text NOT NULL,
          `session_id` text,
          `directory` text NOT NULL,
          `name` text NOT NULL,
          `trigger` text NOT NULL,
          `tz` text NOT NULL,
          `action` text NOT NULL,
          `status` text DEFAULT 'active' NOT NULL,
          `next_due_at` integer,
          `expires_at` integer,
          `run_count` integer DEFAULT 0 NOT NULL,
          `failures` integer DEFAULT 0 NOT NULL,
          `last_run_at` integer,
          `last_message_id` text,
          `last_outcome` text,
          `last_output` text,
          `timeout` text,
          `retry_at` integer,
          `state` text,
          `event_position` text,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `blob_v2` (
          `id` text PRIMARY KEY,
          `session_id` text,
          `hash` text NOT NULL,
          `mime` text NOT NULL,
          `bytes` integer NOT NULL,
          `name` text,
          `width` integer,
          `height` integer,
          `duration_ms` integer,
          `metadata` text,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `codemode_repl_blob_ref` (
          `session_id` text NOT NULL,
          `hash` text NOT NULL,
          CONSTRAINT `codemode_repl_blob_ref_pk` PRIMARY KEY(`session_id`, `hash`),
          CONSTRAINT `fk_codemode_repl_blob_ref_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `codemode_repl_blob` (
          `hash` text PRIMARY KEY,
          `bytes` integer NOT NULL,
          `data` blob NOT NULL
        );
CREATE TABLE IF NOT EXISTS `codemode_repl_session` (
          `session_id` text PRIMARY KEY,
          `visible_seq` integer NOT NULL,
          `root_blob` blob NOT NULL,
          `bytes` integer NOT NULL,
          `metadata` text,
          `time_updated` integer NOT NULL,
          CONSTRAINT `fk_codemode_repl_session_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `credential` (
          `id` text PRIMARY KEY,
          `integration_id` text,
          `label` text NOT NULL,
          `value` text NOT NULL,
          `connector_id` text,
          `method_id` text,
          `active` integer,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `env_secret` (
          `id` text PRIMARY KEY,
          `name` text NOT NULL,
          `scope` text NOT NULL,
          `scope_key` text NOT NULL,
          `project_id` text,
          `value` text NOT NULL,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL,
          CONSTRAINT `fk_env_secret_project_id_project_id_fk` FOREIGN KEY (`project_id`) REFERENCES `project`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `event_sequence` (
          `aggregate_id` text PRIMARY KEY,
          `seq` integer NOT NULL,
          `owner_id` text
        );
CREATE TABLE IF NOT EXISTS `event` (
          `id` text PRIMARY KEY,
          `aggregate_id` text NOT NULL,
          `seq` integer NOT NULL,
          `created` integer DEFAULT 0 NOT NULL,
          `type` text NOT NULL,
          `data` text NOT NULL,
          CONSTRAINT `fk_event_aggregate_id_event_sequence_aggregate_id_fk` FOREIGN KEY (`aggregate_id`) REFERENCES `event_sequence`(`aggregate_id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `job` (
          `notification_id` text PRIMARY KEY,
          `id` text NOT NULL,
          `session_id` text NOT NULL,
          `child_session_id` text,
          `kind` text NOT NULL,
          `title` text,
          `status` text NOT NULL,
          `output` text,
          `error` text,
          `recovery` text NOT NULL,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `kv` (
          `key` text PRIMARY KEY,
          `value` text NOT NULL,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `machine` (
          `id` text PRIMARY KEY,
          `key` text,
          `time_created` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `permission` (
          `id` text PRIMARY KEY,
          `project_id` text NOT NULL,
          `action` text NOT NULL,
          `resource` text NOT NULL,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL,
          CONSTRAINT `fk_permission_project_id_project_id_fk` FOREIGN KEY (`project_id`) REFERENCES `project`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `project_directory` (
          `project_id` text NOT NULL,
          `directory` text NOT NULL,
          `type` text,
          `strategy` text,
          `time_created` integer NOT NULL,
          CONSTRAINT `project_directory_pk` PRIMARY KEY(`project_id`, `directory`),
          CONSTRAINT `fk_project_directory_project_id_project_id_fk` FOREIGN KEY (`project_id`) REFERENCES `project`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `project` (
          `id` text PRIMARY KEY,
          `worktree` text NOT NULL,
          `vcs` text,
          `name` text,
          `icon_url` text,
          `icon_url_override` text,
          `icon_color` text,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL,
          `time_initialized` integer,
          `time_active` integer DEFAULT 0 NOT NULL,
          `time_archived` integer,
          `sandboxes` text NOT NULL,
          `commands` text
        );
CREATE TABLE IF NOT EXISTS `blob_ref_v2` (
          `session_id` text NOT NULL,
          `message_id` text NOT NULL,
          `blob_id` text NOT NULL,
          `seq` integer NOT NULL,
          CONSTRAINT `blob_ref_v2_pk` PRIMARY KEY(`session_id`, `message_id`, `blob_id`),
          CONSTRAINT `fk_blob_ref_v2_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE,
          CONSTRAINT `fk_blob_ref_v2_blob_id_blob_v2_id_fk` FOREIGN KEY (`blob_id`) REFERENCES `blob_v2`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `instruction_blob` (
          `hash` text PRIMARY KEY,
          `value` text
        );
CREATE TABLE IF NOT EXISTS `instruction_entry` (
          `session_id` text NOT NULL,
          `key` text NOT NULL,
          `value` text,
          `removed` integer DEFAULT false NOT NULL,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL,
          CONSTRAINT `instruction_entry_pk` PRIMARY KEY(`session_id`, `key`),
          CONSTRAINT `fk_instruction_entry_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `instruction_state` (
          `session_id` text PRIMARY KEY,
          `epoch_start` integer NOT NULL,
          `through_seq` integer NOT NULL,
          `initial_values` text NOT NULL,
          `current_values` text NOT NULL,
          CONSTRAINT `fk_instruction_state_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `blob_ref` (
          `session_id` text NOT NULL,
          `message_id` text NOT NULL,
          `hash` text NOT NULL,
          `seq` integer NOT NULL,
          CONSTRAINT `blob_ref_pk` PRIMARY KEY(`session_id`, `message_id`, `hash`),
          CONSTRAINT `fk_blob_ref_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE,
          CONSTRAINT `fk_blob_ref_hash_blob_hash_fk` FOREIGN KEY (`hash`) REFERENCES `blob`(`hash`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `blob` (
          `hash` text PRIMARY KEY,
          `mime` text NOT NULL,
          `bytes` integer NOT NULL,
          `width` integer,
          `height` integer,
          `data` blob NOT NULL,
          `time_created` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `session_asset` (
          `id` text PRIMARY KEY,
          `session_id` text NOT NULL,
          `message_id` text NOT NULL,
          `seq` integer NOT NULL,
          `position` integer NOT NULL,
          `call_id` text,
          `source` text NOT NULL,
          `type` text NOT NULL,
          `mime` text NOT NULL,
          `name` text,
          `key` text NOT NULL,
          `blob_id` text,
          `path` text,
          `environment_id` text,
          `bytes` integer,
          `width` integer,
          `height` integer,
          `duration_ms` integer,
          `text` text,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL,
          CONSTRAINT `fk_session_asset_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE,
          CONSTRAINT `fk_session_asset_blob_id_blob_v2_id_fk` FOREIGN KEY (`blob_id`) REFERENCES `blob_v2`(`id`) ON DELETE SET NULL
        );
CREATE TABLE IF NOT EXISTS `session_inbox` (
          `id` text PRIMARY KEY,
          `session_id` text NOT NULL,
          `type` text NOT NULL,
          `payload` text NOT NULL,
          `delivery` text NOT NULL,
          `wake_on_restart` integer DEFAULT false NOT NULL,
          `enqueued_seq` integer NOT NULL,
          `time_created` integer NOT NULL,
          CONSTRAINT `fk_session_inbox_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `session_message` (
          `id` text PRIMARY KEY,
          `session_id` text NOT NULL,
          `type` text NOT NULL,
          `seq` integer NOT NULL,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL,
          `data` text NOT NULL,
          CONSTRAINT `fk_session_message_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `session_part` (
          `message_id` text NOT NULL,
          `session_id` text NOT NULL,
          `ordinal` integer NOT NULL,
          `type` text NOT NULL,
          `call_id` text,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL,
          `data` text NOT NULL,
          CONSTRAINT `session_part_pk` PRIMARY KEY(`message_id`, `ordinal`),
          CONSTRAINT `fk_session_part_message_id_session_message_id_fk` FOREIGN KEY (`message_id`) REFERENCES `session_message`(`id`) ON DELETE CASCADE,
          CONSTRAINT `fk_session_part_session_id_session_v2_id_fk` FOREIGN KEY (`session_id`) REFERENCES `session_v2`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `session_v2` (
          `id` text PRIMARY KEY,
          `project_id` text NOT NULL,
          `workspace_id` text,
          `parent_id` text,
          `fork_session_id` text,
          `fork_boundary` text,
          `slug` text NOT NULL,
          `directory` text NOT NULL,
          `path` text,
          `title` text,
          `version` text NOT NULL,
          `share_url` text,
          `summary_additions` integer,
          `summary_deletions` integer,
          `summary_files` integer,
          `summary_diffs` text,
          `metadata` text,
          `cost` real DEFAULT 0 NOT NULL,
          `tokens_input` integer DEFAULT 0 NOT NULL,
          `tokens_output` integer DEFAULT 0 NOT NULL,
          `tokens_reasoning` integer DEFAULT 0 NOT NULL,
          `tokens_cache_read` integer DEFAULT 0 NOT NULL,
          `tokens_cache_write` integer DEFAULT 0 NOT NULL,
          `revert` text,
          `permission` text,
          `agent` text,
          `model` text,
          `time_created` integer NOT NULL,
          `time_updated` integer NOT NULL,
          `time_busy` integer,
          `time_idle` integer,
          `time_viewed` integer,
          `idle_outcome` text,
          `time_compacting` integer,
          `time_archived` integer,
          `time_suspended` integer,
          `resume_attempts` integer DEFAULT 0 NOT NULL,
          CONSTRAINT `fk_session_v2_project_id_project_id_fk` FOREIGN KEY (`project_id`) REFERENCES `project`(`id`) ON DELETE CASCADE
        );
CREATE TABLE IF NOT EXISTS `space` (
          `space` text NOT NULL,
          `key` text NOT NULL,
          `value` text,
          `revision` integer NOT NULL,
          CONSTRAINT `space_pk` PRIMARY KEY(`space`, `key`)
        );
CREATE TABLE IF NOT EXISTS `workspace` (
          `id` text PRIMARY KEY,
          `provider` text NOT NULL,
          `binding` text,
          `created_at` integer NOT NULL,
          `last_used_at` integer NOT NULL
        );
CREATE TABLE IF NOT EXISTS `worktree` (
          `project_id` text NOT NULL,
          `directory` text NOT NULL,
          `strategy` text,
          `time_created` integer NOT NULL,
          CONSTRAINT `worktree_pk` PRIMARY KEY(`project_id`, `directory`),
          CONSTRAINT `fk_worktree_project_id_project_id_fk` FOREIGN KEY (`project_id`) REFERENCES `project`(`id`) ON DELETE CASCADE
        );
CREATE INDEX IF NOT EXISTS `artifact_project_idx` ON `artifact` (`project_id`,`time_updated`);
CREATE INDEX IF NOT EXISTS `artifact_session_idx` ON `artifact` (`session_id`);
CREATE INDEX IF NOT EXISTS `automation_project_idx` ON `automation` (`project_id`);
CREATE INDEX IF NOT EXISTS `automation_session_idx` ON `automation` (`session_id`);
CREATE INDEX IF NOT EXISTS `automation_active_idx` ON `automation` (`next_due_at`) WHERE "automation"."status" = 'active';
CREATE INDEX IF NOT EXISTS `blob_v2_hash_idx` ON `blob_v2` (`hash`);
CREATE INDEX IF NOT EXISTS `blob_v2_session_hash_idx` ON `blob_v2` (`session_id`,`hash`);
CREATE INDEX IF NOT EXISTS `blob_v2_session_idx` ON `blob_v2` (`session_id`,`time_created`) WHERE "blob_v2"."session_id" is not null;
CREATE INDEX IF NOT EXISTS `codemode_repl_blob_ref_hash_idx` ON `codemode_repl_blob_ref` (`hash`);
CREATE UNIQUE INDEX IF NOT EXISTS `env_secret_scope_key_name_idx` ON `env_secret` (`scope_key`,`name`);
CREATE UNIQUE INDEX IF NOT EXISTS `event_aggregate_seq_idx` ON `event` (`aggregate_id`,`seq`);
CREATE INDEX IF NOT EXISTS `event_aggregate_type_seq_idx` ON `event` (`aggregate_id`,`type`,`seq`);
CREATE INDEX IF NOT EXISTS `job_session_idx` ON `job` (`session_id`);
CREATE INDEX IF NOT EXISTS `job_child_session_idx` ON `job` (`child_session_id`);
CREATE INDEX IF NOT EXISTS `job_id_idx` ON `job` (`id`);
CREATE UNIQUE INDEX IF NOT EXISTS `machine_key_idx` ON `machine` (`key`);
CREATE UNIQUE INDEX IF NOT EXISTS `permission_project_action_resource_idx` ON `permission` (`project_id`,`action`,`resource`);
CREATE INDEX IF NOT EXISTS `blob_ref_v2_blob_idx` ON `blob_ref_v2` (`blob_id`);
CREATE INDEX IF NOT EXISTS `blob_ref_v2_session_seq_idx` ON `blob_ref_v2` (`session_id`,`seq`);
CREATE INDEX IF NOT EXISTS `blob_ref_hash_idx` ON `blob_ref` (`hash`);
CREATE INDEX IF NOT EXISTS `blob_ref_session_seq_idx` ON `blob_ref` (`session_id`,`seq`);
CREATE INDEX IF NOT EXISTS `session_asset_session_seq_idx` ON `session_asset` (`session_id`,`seq`,`position`);
CREATE INDEX IF NOT EXISTS `session_asset_session_key_idx` ON `session_asset` (`session_id`,`key`);
CREATE INDEX IF NOT EXISTS `session_asset_blob_idx` ON `session_asset` (`blob_id`);
CREATE INDEX IF NOT EXISTS `session_inbox_session_delivery_seq_idx` ON `session_inbox` (`session_id`,`delivery`,`enqueued_seq`);
CREATE UNIQUE INDEX IF NOT EXISTS `session_inbox_session_enqueued_seq_idx` ON `session_inbox` (`session_id`,`enqueued_seq`);
CREATE UNIQUE INDEX IF NOT EXISTS `session_message_session_seq_idx` ON `session_message` (`session_id`,`seq`);
CREATE INDEX IF NOT EXISTS `session_message_session_type_seq_idx` ON `session_message` (`session_id`,`type`,`seq`);
CREATE INDEX IF NOT EXISTS `session_message_session_time_created_id_idx` ON `session_message` (`session_id`,`time_created`,`id`);
CREATE INDEX IF NOT EXISTS `session_message_time_created_idx` ON `session_message` (`time_created`);
CREATE INDEX IF NOT EXISTS `session_part_session_message_idx` ON `session_part` (`session_id`,`message_id`,`ordinal`);
CREATE INDEX IF NOT EXISTS `session_v2_project_idx` ON `session_v2` (`project_id`);
CREATE INDEX IF NOT EXISTS `session_v2_workspace_idx` ON `session_v2` (`workspace_id`);
CREATE INDEX IF NOT EXISTS `session_v2_parent_time_updated_idx` ON `session_v2` (`parent_id`,`time_updated`);
CREATE INDEX IF NOT EXISTS `session_v2_time_suspended_idx` ON `session_v2` (`time_suspended`) WHERE "session_v2"."time_suspended" is not null;
CREATE INDEX IF NOT EXISTS `space_revision_idx` ON `space` (`space`,`revision`);
CREATE INDEX IF NOT EXISTS `space_live_idx` ON `space` (`space`,`revision`) WHERE "space"."value" is not null;
CREATE INDEX IF NOT EXISTS `space_tombstone_idx` ON `space` (`space`,`revision`,`value`) WHERE "space"."value" is null;
|}

(* database.ts pragmas, in the original order. *)
(* page cache: 64 MB in the original; the sqlite3 child is part of
   the session budget on a --mem tier (Gc_policy.tier) *)
let cache_size_pragma () =
  Printf.sprintf "PRAGMA cache_size = -%d;\n"
    (Gc_policy.by_tier ~full:64000 ~t128:8000 ~t64:2000 ~t32:512 ~t16:256 ())

let bootstrap_sql () =
  ".bail on\n.mode list\n.headers off\n"
  ^ "PRAGMA journal_mode = WAL;\n"
  ^ "PRAGMA synchronous = NORMAL;\n"
  ^ "PRAGMA busy_timeout = 5000;\n"
  ^ cache_size_pragma ()
  ^ "PRAGMA foreign_keys = ON;\n" ^ schema_sql

let mkdir_p dir =
  let rec go path =
    if path = "" || path = "." || Sys.file_exists path then ()
    else begin
      go (Filename.dirname path);
      try Unix.mkdir path 0o755 with Unix.Unix_error (Unix.EEXIST, _, _) -> ()
    end
  in
  go dir

(* database.ts restrictToOwner: create missing file 0600, chmod the
   database and any existing -wal/-shm sidecars to 0600 (non-Windows). *)
let restrict_to_owner path =
  if path <> ":memory:" then begin
    mkdir_p (Filename.dirname path);
    if not (Sys.file_exists path) then begin
      let fd = Unix.openfile path [ Unix.O_CLOEXEC; Unix.O_CREAT; Unix.O_WRONLY ] 0o600 in
      Unix.close fd
    end;
    (* The database holds credentials: a chmod failure on an
       existing file must surface, not leave it group/world
       readable in silence. Missing -wal/-shm sidecars are the
       only tolerated absence (ENOENT race included). *)
    List.iter
      (fun file ->
        if Sys.file_exists file then
          try Unix.chmod file 0o600
          with Unix.Unix_error (Unix.ENOENT, _, _) -> ())
      [ path; path ^ "-wal"; path ^ "-shm" ]
  end

let connect store =
  spawn store;
  (* Schema bootstrap only on the first connect: a respawn after
     an SQL error must not resurrect dropped/corrupt tables and
     turn the failure into an empty result (par90d). *)
  let script =
    if store.schema && not store.bootstrapped then bootstrap_sql ()
    else
      (* Pragmas only: migrations own the schema on an existing
         database, and pre-creating subset tables would collide
         with their CREATE TABLE statements. *)
      ".bail on\n.mode list\n.headers off\n"
      ^ "PRAGMA journal_mode = WAL;\n"
      ^ "PRAGMA synchronous = NORMAL;\n"
      ^ "PRAGMA busy_timeout = 5000;\n"
      ^ cache_size_pragma ()
      ^ "PRAGMA foreign_keys = ON;\n"
  in
  match run_script store script with
  | Ok _ ->
      store.bootstrapped <- true;
      restrict_to_owner store.path;
      Ok ()
  | Error error ->
      mark_dead store;
      Error error

let open_store ?(sqlite3 = "sqlite3") ?(schema = true) path =
  (try Sys.set_signal Sys.sigpipe Sys.Signal_ignore with Invalid_argument _ -> ());
  restrict_to_owner path;
  let store =
    {
      path;
      sqlite3;
      schema;
      pid = None;
      stdin_fd = None;
      stdout_fd = None;
      counter = 0;
      media_blob = false;
      blob_dir = None;
      in_transaction = false;
      bootstrapped = false;
      mutex = Mutex.create ();
      saved_messages = Hashtbl.create 16;
      fork_sources = Hashtbl.create 16;
      decoded_cache = Hashtbl.create 256;
      decoded_cache_order = Queue.create ();
      decoded_cache_bytes = 0;
      decoded_cache_hits = 0;
      decoded_cache_misses = 0;
      decoded_cache_mutex = Mutex.create ();
      history_cache = Hashtbl.create 16;
      history_cache_order = Queue.create ();
      history_cache_bytes = 0;
      history_cache_hits = 0;
      history_cache_misses = 0;
    }
  in
  match connect store with Ok () -> Ok store | Error e -> Error e

(* Platform.Paths.db already applies OPENCODE_DB / XDG rules. *)
let open_default ?sqlite3 () =
  open_store ?sqlite3 (Platform.Paths.current ()).Platform.Paths.db

let close store =
  (match store.stdin_fd with
   | Some _ -> ignore (run_script store ".quit")
   | None -> ());
  mark_dead store

let ensure_open store =
  match store.pid with
  | Some _ -> Ok ()
  | None ->
      if store.path = ":memory:" then
        Error
          (Sqlite_error
             "sqlite3 connection is closed and :memory: cannot be reopened")
      else connect store

(* Low-level escape hatch: run caller-built SQL, return raw output
   lines. Callers must not interpolate untrusted input; the typed CRUD
   below never does. *)
let exec store script =
  let* () = ensure_open store in
  run_script store script

let query store columns rest =
  let* lines = exec store (select_encoded columns rest) in
  try
    Ok
      (List.filter_map
         (fun line ->
           if is_encoded_row line then Some (decode_row line) else None)
         lines)
  with Invalid_argument message -> Error (Decode_error message)

let query_one store columns rest =
  let* rows = query store columns rest in
  Ok (match rows with row :: _ -> Some row | [] -> None)

let exists store table id =
  let* row =
    query_one store [ "1" ]
      ("FROM " ^ table ^ " WHERE id = " ^ sql_text id ^ " LIMIT 1")
  in
  Ok (Option.is_some row)

let now_ms () = Message.now_ms ()

(* session/store.ts claim/release/listSuspended: time_suspended is
   the durable execution claim. Set when execution starts (the
   null guard makes re-claiming a no-op), released by terminal
   settlement; a claim surviving to the next boot marks a turn
   whose process died or shut down mid-turn. Claim bookkeeping
   never counts as user activity: time_updated is pinned. *)
let claim_session store session_id =
  let* _ =
    exec store
      (Printf.sprintf
         "UPDATE session_v2 SET time_suspended = %Ld, time_updated = time_updated WHERE id = %s AND time_suspended IS NULL;"
         (now_ms ()) (sql_text session_id))
  in
  Ok ()

let release_session_claim store session_id =
  let* _ =
    exec store
      (Printf.sprintf
         "UPDATE session_v2 SET time_suspended = NULL, resume_attempts = 0, time_updated = time_updated WHERE id = %s;"
         (sql_text session_id))
  in
  Ok ()

(* session.view acknowledgement: advance time_viewed to the
   observed idle watermark, never regressing it and never
   touching time_updated (viewing is not activity). Row-only
   update: the caller may hold a metadata copy without history,
   so this must not go through save_session. *)
let mark_session_viewed store session_id ~viewed =
  let* _ =
    exec store
      (Printf.sprintf
         "UPDATE session_v2 SET time_viewed = CASE WHEN time_viewed IS NULL OR time_viewed < %Ld THEN %Ld ELSE time_viewed END, time_updated = time_updated WHERE id = %s;"
         viewed viewed (sql_text session_id))
  in
  Ok ()

let session_claimed store session_id =
  let* row =
    query_one store [ "1" ]
      ("FROM session_v2 WHERE id = " ^ sql_text session_id
     ^ " AND time_suspended IS NOT NULL LIMIT 1")
  in
  Ok (Option.is_some row)

let list_suspended_sessions store =
  let* rows =
    query store [ "id" ]
      "FROM session_v2 WHERE time_suspended IS NOT NULL"
  in
  Ok (List.filter_map (function [ Some id ] -> Some id | _ -> None) rows)

let count_session_resume store session_id =
  let* _ =
    exec store
      (Printf.sprintf
         "UPDATE session_v2 SET resume_attempts = resume_attempts + 1, time_updated = time_updated WHERE id = %s;"
         (sql_text session_id))
  in
  let* row =
    query_one store [ "resume_attempts" ]
      ("FROM session_v2 WHERE id = " ^ sql_text session_id ^ " LIMIT 1")
  in
  Ok
    (match row with
     | Some [ Some attempts ] -> int_of_string_opt attempts
     | _ -> None)

(* instruction-entry.ts: per-session instructions state rows
   (key -> stored value JSON text, removed flag). The codemode
   catalog delta reads/writes its core/codemode row here so a
   resumed session diffs against what the model was shown. *)
let instruction_entries store session_id =
  let* rows =
    query store [ "key"; "value"; "removed" ]
      ("FROM instruction_entry WHERE session_id = " ^ sql_text session_id)
  in
  Ok
    (List.filter_map
       (function
         | [ Some key; Some value; Some removed ] ->
             if removed = "1" || value = "" then None
             else
               (match Json.parse value with
                | Ok json -> Some (key, json)
                | Error _ -> None)
         | _ -> None)
       rows)

let instruction_entry_put store session_id key value =
  let now = now_ms () in
  let value_sql, removed =
    match value with
    | Some json -> (sql_text (Json.to_string json), "0")
    | None -> ("NULL", "1")
  in
  let* _ =
    exec store
      (Printf.sprintf
         "INSERT INTO instruction_entry (session_id, key, value, removed, time_created, time_updated) VALUES (%s, %s, %s, %s, %Ld, %Ld) ON CONFLICT(session_id, key) DO UPDATE SET value = excluded.value, removed = excluded.removed, time_updated = excluded.time_updated;"
         (sql_text session_id) (sql_text key) value_sql removed now now)
  in
  Ok ()



(* experimental.media_blob write side (session/blob.ts): when on,
   message writes externalize inline media into <blob_dir>/<hash>
   and link blob_ref_v2 rows; off keeps media inline. *)
let set_media_blob store ~enabled ~blob_dir =
  store.media_blob <- enabled;
  store.blob_dir <- blob_dir

let blob_dir_of store =
  match store.blob_dir with
  | Some dir -> dir
  | None ->
      if store.path = ":memory:" then Filename.concat (Filename.get_temp_dir_name ()) "opencode-blobs"
      else Filename.concat (Filename.dirname store.path) "blobs"

let externalize_for_store store message =
  match
    Session_blob.externalize ~enabled:store.media_blob
      ~blob_dir:(blob_dir_of store) message
  with
  | Ok (stored, blobs) -> Ok (stored, blobs)
  | Error message -> Error (Sqlite_error message)

(* SQL linking [stored] message's refs: own blob_v2 row per hash
   (reused when already referenced by this session), blob_ref_v2
   upsert with seq. Bytes were staged before the transaction. *)
let blob_refs_sql store session_id seq stored blobs =
  let now = now_ms () in
  Session_blob.refs_of stored
  |> List.concat_map (fun (hash, mime, name) ->
         let size =
           match List.find_opt (fun (b : Session_blob.blob) -> b.hash = hash) blobs with
           | Some blob -> String.length blob.bytes
           | None ->
               let path = Filename.concat (blob_dir_of store) hash in
               (try (Unix.stat path).Unix.st_size with _ -> 0)
         in
         let id = "blob_" ^ Message.Identifier.descending () in
         [
           "INSERT INTO blob_v2 (id, session_id, hash, mime, bytes, name, \
            width, height, duration_ms, metadata, time_created, \
            time_updated) SELECT "
           ^ String.concat ", "
               [ sql_text id; sql_text session_id; sql_text hash;
                 sql_text mime; sql_int size; sql_text_opt name;
                 "NULL"; "NULL"; "NULL"; "NULL"; sql_int64 now;
                 sql_int64 now ]
           ^ " WHERE NOT EXISTS (SELECT 1 FROM blob_v2 b JOIN \
              blob_ref_v2 r ON r.blob_id = b.id WHERE b.session_id = "
           ^ sql_text session_id ^ " AND b.hash = " ^ sql_text hash ^ ");";
           "INSERT INTO blob_ref_v2 (session_id, message_id, blob_id, seq) \
            SELECT " ^ sql_text session_id ^ ", "
           ^ sql_text (Message.id stored) ^ ", b.id, " ^ sql_int seq
           ^ " FROM blob_v2 b WHERE b.session_id = " ^ sql_text session_id
           ^ " AND b.hash = " ^ sql_text hash
           ^ " AND EXISTS (SELECT 1 FROM blob_ref_v2 r WHERE r.blob_id = b.id) \
              ORDER BY b.time_created ASC LIMIT 1 \
              ON CONFLICT(session_id, message_id, blob_id) DO UPDATE SET \
              seq = excluded.seq;";
           (* first link for a just-inserted row *)
           "INSERT INTO blob_ref_v2 (session_id, message_id, blob_id, seq) \
            SELECT " ^ sql_text session_id ^ ", "
           ^ sql_text (Message.id stored) ^ ", b.id, " ^ sql_int seq
           ^ " FROM blob_v2 b WHERE b.session_id = " ^ sql_text session_id
           ^ " AND b.hash = " ^ sql_text hash
           ^ " AND NOT EXISTS (SELECT 1 FROM blob_ref_v2 r WHERE \
              r.session_id = " ^ sql_text session_id
           ^ " AND r.message_id = " ^ sql_text (Message.id stored)
           ^ " AND r.blob_id = b.id) ORDER BY b.time_created DESC LIMIT 1 \
              ON CONFLICT(session_id, message_id, blob_id) DO UPDATE SET \
              seq = excluded.seq;";
         ])
  |> String.concat "\n"

(* Release refs matching [where] (session/message scope), then blob
   rows no ref names; files go after commit via release_blob_files. *)
let release_refs_sql where =
  "CREATE TEMP TABLE IF NOT EXISTS _lion_rel (blob_id TEXT);\n\
   DELETE FROM _lion_rel;\n\
   INSERT INTO _lion_rel SELECT blob_id FROM blob_ref_v2 WHERE " ^ where
  ^ ";\nDELETE FROM blob_ref_v2 WHERE " ^ where
  ^ ";\nDELETE FROM blob_v2 WHERE id IN (SELECT blob_id FROM _lion_rel) \
     AND NOT EXISTS (SELECT 1 FROM blob_ref_v2 r WHERE r.blob_id = blob_v2.id) \
     AND NOT EXISTS (SELECT 1 FROM session_asset a WHERE a.blob_id = blob_v2.id);\n\
   DELETE FROM _lion_rel;"

(* BlobStore.release/reclaim: each hash in its own write
   transaction rechecking no row names it, so a write committing
   a row with those bytes can't race the unlink. Only released
   hashes are touched, never the whole folder. *)
let release_blob_files store hashes =
  List.iter
    (fun hash ->
      if Session_blob.is_hash hash then begin
        let nested = store.in_transaction in
        if not nested then begin
          ignore (exec store "BEGIN IMMEDIATE;");
          store.in_transaction <- true
        end;
        (match
           query store [ "1" ]
             ("FROM blob_v2 WHERE hash = " ^ sql_text hash ^ " LIMIT 1")
         with
        | Ok [] ->
            let path = Filename.concat (blob_dir_of store) hash in
            (try Unix.chmod path 0o600 with _ -> ());
            (try Sys.remove path with _ -> ())
        | _ -> ());
        if not nested then begin
          ignore (exec store "COMMIT;");
          store.in_transaction <- false
        end
      end)
    hashes

let referenced_hashes store where =
  match
    query store [ "b.hash" ]
      ("FROM blob_ref_v2 r JOIN blob_v2 b ON b.id = r.blob_id WHERE " ^ where)
  with
  | Ok rows -> List.filter_map (function [ Some h ] -> Some h | _ -> None) rows
  | Error _ -> []


let int64_of_text = function
  | Some text -> (
      try Ok (Int64.of_string text)
      with Failure _ -> Error (Decode_error ("bad integer: " ^ text)))
  | None -> Error (Decode_error "missing integer")

let int_of_text value =
  let* v = int64_of_text value in
  Ok (Int64.to_int v)

(* --- project -------------------------------------------------------------- *)

type project = {
  project_id : string;
  worktree : string;
  vcs : string option;
  name : string option;
}

(* Legacy project ID adoption (upstream 2.7 #75880/#77079,
   project.ts persist): when the normalized ID for a checkout is
   persisted, rows stored under a pre-normalization ID (mixed-case
   remote hash, or the root commit a userless SCP origin used to
   fall back to) move to the normalized ID so sessions,
   automations, saved permissions and artifacts are not hidden
   behind the old ID. A fresh normalized row adopts the legacy
   row's metadata/times; the legacy row is archived, not
   deleted. Idempotent: permission duplicates left on the legacy
   ID are dropped so a revoked rule cannot resurrect. *)
let adopt_legacy_projects store ~id ~worktree ~fresh =
  let legacy_ids =
    List.filter (fun legacy -> legacy <> id) (Project_id.legacy_ids worktree)
  in
  if legacy_ids = [] || Project_id.resolve worktree <> id then Ok ()
  else
    let move_snapshot legacy =
      let data = (Platform.Paths.current ()).Platform.Paths.data in
      let real = try Unix.realpath worktree with _ -> worktree in
      let keys =
        List.sort_uniq compare
          [
            Digest.to_hex (Digest.string real);
            Digest.to_hex (Digest.string worktree);
            Project_id.sha1_hex real;
            Project_id.sha1_hex worktree;
          ]
      in
      List.iter
        (fun key ->
          let source =
            Filename.concat
              (Filename.concat (Filename.concat data "snapshot") legacy)
              key
          in
          let target =
            Filename.concat
              (Filename.concat (Filename.concat data "snapshot") id)
              key
          in
          if Sys.file_exists source && not (Sys.file_exists target) then
            try
              mkdir_p (Filename.dirname target);
              Unix.rename source target
            with _ -> ())
        keys;
      (* Project config overlay <config>/project/<id> is keyed by
         project ID too; move it whole when the normalized
         overlay does not exist yet. *)
      let config = (Platform.Paths.current ()).Platform.Paths.config in
      let source = Filename.concat (Filename.concat config "project") legacy in
      let target = Filename.concat (Filename.concat config "project") id in
      if Sys.file_exists source && not (Sys.file_exists target) then
        try
          mkdir_p (Filename.dirname target);
          Unix.rename source target
        with _ -> ()
    in
    let adopt_one legacy =
      let* legacy_row =
        query_one store
          [
            "name";
            "icon_url";
            "icon_url_override";
            "icon_color";
            "commands";
            "sandboxes";
            "time_created";
            "time_updated";
            "time_active";
          ]
          ("FROM project WHERE id = " ^ sql_text legacy)
      in
      let* () =
        match (fresh, legacy_row) with
        | true, Some row ->
            let cell index =
              match List.nth_opt row index with
              | Some value -> value
              | None -> None
            in
            let* _ =
              exec store
                (Printf.sprintf
                   "UPDATE project SET name = %s, icon_url = %s, \
                    icon_url_override = %s, icon_color = %s, commands = \
                    %s, sandboxes = %s, time_created = %s, time_updated \
                    = %s, time_active = %s WHERE id = %s;"
                   (sql_text_opt (cell 0)) (sql_text_opt (cell 1))
                   (sql_text_opt (cell 2)) (sql_text_opt (cell 3))
                   (sql_text_opt (cell 4))
                   (sql_text (Option.value (cell 5) ~default:"[]"))
                   (Option.value (cell 6) ~default:"0")
                   (Option.value (cell 7) ~default:"0")
                   (Option.value (cell 8) ~default:"0")
                   (sql_text id))
            in
            Ok ()
        | _ -> Ok ()
      in
      let now = now_ms () in
      let script =
        String.concat "\n"
          [
            Printf.sprintf
              "UPDATE session_v2 SET project_id = %s WHERE project_id = %s;"
              (sql_text id) (sql_text legacy);
            Printf.sprintf
              "UPDATE automation SET project_id = %s WHERE project_id = %s;"
              (sql_text id) (sql_text legacy);
            Printf.sprintf
              "UPDATE artifact SET project_id = %s, time_updated = \
               time_updated WHERE project_id = %s;"
              (sql_text id) (sql_text legacy);
            Printf.sprintf
              "UPDATE OR IGNORE permission SET project_id = %s WHERE \
               project_id = %s;"
              (sql_text id) (sql_text legacy);
            Printf.sprintf "DELETE FROM permission WHERE project_id = %s;"
              (sql_text legacy);
            Printf.sprintf
              "UPDATE OR IGNORE env_secret SET project_id = %s, scope_key \
               = %s WHERE project_id = %s;"
              (sql_text id)
              (sql_text ("project:" ^ id))
              (sql_text legacy);
            Printf.sprintf
              "UPDATE OR IGNORE worktree SET project_id = %s WHERE \
               project_id = %s;"
              (sql_text id) (sql_text legacy);
            Printf.sprintf "DELETE FROM worktree WHERE project_id = %s;"
              (sql_text legacy);
            Printf.sprintf
              "UPDATE OR IGNORE project_directory SET project_id = %s \
               WHERE project_id = %s;"
              (sql_text id) (sql_text legacy);
            Printf.sprintf
              "DELETE FROM project_directory WHERE project_id = %s;"
              (sql_text legacy);
            Printf.sprintf
              "UPDATE project SET time_archived = %s, time_updated = \
               time_updated WHERE id = %s AND time_archived IS NULL;"
              (sql_int64 now) (sql_text legacy);
          ]
      in
      let* _ = exec store script in
      move_snapshot legacy;
      Ok ()
    in
    List.fold_left
      (fun acc legacy ->
        let* () = acc in
        adopt_one legacy)
      (Ok ()) legacy_ids

(* project/sql.ts upsertProject: insert with sandboxes [], on conflict
   update vcs only. *)
let upsert_project store ~id ~worktree ?vcs ?name () =
  let now = now_ms () in
  let* fresh =
    match query_one store [ "id" ] ("FROM project WHERE id = " ^ sql_text id) with
    | Ok row -> Ok (row = None)
    | Error _ -> Ok false
  in
  let script =
    "INSERT INTO project (id, worktree, vcs, name, time_created, \
     time_updated, time_active, sandboxes) VALUES ("
    ^ String.concat ", "
        [
          sql_text id;
          sql_text worktree;
          sql_text_opt vcs;
          sql_text_opt name;
          sql_int64 now;
          sql_int64 now;
          sql_int64 now;
          sql_text "[]";
        ]
    ^ ") ON CONFLICT(id) DO UPDATE SET vcs = excluded.vcs;"
  in
  let* _ = exec store script in
  adopt_legacy_projects store ~id ~worktree ~fresh

let get_project store id =
  let* row =
    query_one store [ "id"; "worktree"; "vcs"; "name" ]
      ("FROM project WHERE id = " ^ sql_text id)
  in
  match row with
  | None -> Ok None
  | Some [ Some project_id; Some worktree; vcs; name ] ->
      Ok (Some { project_id; worktree; vcs; name })
  | Some _ -> Error (Decode_error "bad project row")

(* --- session -------------------------------------------------------------- *)

(* Insert-time row fields Session.Info does not carry (slug/version);
   project/directory/workspace/path mirror Session.t when present. *)
type session_location = {
  project_id : string;
  directory : string;
  slug : string;
  version : string;
  workspace_id : string option;
  path : string option;
}

let model_to_sql = function
  | None -> "NULL"
  | Some model ->
      sql_text
        (Message_json.json_to_string (Message_json.model_ref_to_json model))

let model_of_sql = function
  | None -> Ok None
  | Some text -> (
      match Message_json.json_of_string text with
      | Error message -> Error (Decode_error message)
      | Ok json -> (
          match Message_json.model_ref_of_json json with
          | Error message -> Error (Decode_error message)
          | Ok model ->
              (* session/info.ts fromRow: variant defaults to "default". *)
              let variant =
                match model.Message.variant with
                | Some _ -> model.Message.variant
                | None -> Some "default"
              in
              Ok (Some { model with Message.variant })))

let json_of_sql = function
  | None -> Ok None
  | Some text -> (
      match Json.parse text with
      | Ok json -> Ok (Some json)
      | Error e -> Error (Decode_error (Json.error_to_string e)))

let json_to_sql = function
  | None -> "NULL"
  | Some json -> sql_text (Json.to_string json)

(* metadata column: the experimental cwd key stays in the stored
   record (cwd-store.ts writeStored preserves it across metadata
   updates); Session.public_metadata strips it from Session.Info. *)
let metadata_of_sql value =
  let* json = json_of_sql value in
  match json with
  | Some (Json.Object fields) ->
      Ok (if fields = [] then None else Some fields)
  | _ -> Ok None

let metadata_to_sql = function
  | None -> "NULL"
  | Some fields -> sql_text (Json.to_string (Json.Object fields))

let revert_of_sql value =
  let* json = json_of_sql value in
  match json with
  | Some (Json.Object fields) -> (
      match List.assoc_opt "messageID" fields with
      | Some (Json.String messageID) ->
          let str name =
            match List.assoc_opt name fields with
            | Some (Json.String v) -> Some v
            | _ -> None
          in
          (* PersistedRevert legacy files carry path, current file. *)
          let files =
            match List.assoc_opt "files" fields with
            | Some (Json.Array items) ->
                Some
                  (List.map
                     (function
                       | Json.Object f when List.mem_assoc "path" f ->
                           Json.Object
                             (List.map
                                (fun (k, v) ->
                                  if k = "path" then ("file", v) else (k, v))
                                f)
                       | other -> other)
                     items)
            | _ -> None
          in
          Ok
            (Some
               {
                 Session.messageID;
                 partID = str "partID";
                 snapshot = str "snapshot";
                 files;
               })
      | _ -> Ok None)
  | _ -> Ok None

let revert_to_sql revert =
  json_to_sql (Option.map Session.revert_json revert)

let fork_boundary_of_sql = function
  | None -> None
  | Some text -> (
      match Json.parse text with
      | Ok (Json.Object fields) -> (
          match
            ( List.assoc_opt "type" fields,
              List.assoc_opt "messageID" fields )
          with
          | Some (Json.String t), Some (Json.String m) -> Some (t, m)
          | _ -> None)
      | _ -> None)

let fork_boundary_to_sql = function
  | None -> "NULL"
  | Some fork ->
      sql_text
        (Json.to_string
           (Json.Object
              [
                ("type", Json.String fork.Session.boundary_type);
                ("messageID", Json.String fork.Session.boundary_messageID);
              ]))

let opt_int64 = function
  | None -> Ok None
  | Some text ->
      let* v = int64_of_text (Some text) in
      Ok (Some v)

let opt_int64_sql = function
  | None -> "NULL"
  | Some v -> sql_int64 v

(* session/info.ts fromRow *)
let session_of_row = function
  | [
      Some id;
      Some project_id;
      workspace_id;
      parentID;
      fork_session_id;
      fork_boundary;
      _slug;
      Some directory;
      path;
      title;
      _version;
      _share_url;
      _summary_additions;
      _summary_deletions;
      _summary_files;
      _summary_diffs;
      metadata;
      cost;
      tokens_input;
      tokens_output;
      tokens_reasoning;
      tokens_cache_read;
      tokens_cache_write;
      revert;
      permission;
      agent;
      model;
      time_created;
      time_updated;
      time_busy;
      time_idle;
      time_viewed;
      idle_outcome;
      _time_compacting;
      time_archived;
      _time_suspended;
      _resume_attempts;
    ] ->
      let* model = model_of_sql model in
      let* metadata = metadata_of_sql metadata in
      let* revert = revert_of_sql revert in
      let* permissions = json_of_sql permission in
      let* time_created = int64_of_text time_created in
      let* time_updated = int64_of_text time_updated in
      let* time_busy = opt_int64 time_busy in
      let* time_idle = opt_int64 time_idle in
      let* time_viewed = opt_int64 time_viewed in
      let* time_archived = opt_int64 time_archived in
      let int_or_0 = function
        | Some text -> Option.value (int_of_string_opt text) ~default:0
        | None -> 0
      in
      let fork =
        match (fork_session_id, fork_boundary_of_sql fork_boundary) with
        | Some sessionID, Some (boundary_type, boundary_messageID) ->
            Some { Session.sessionID; boundary_type; boundary_messageID }
        | _ -> None
      in
      (* Rows written before par191 carry project_id
         "global:<directory>"; the original only ever stores the
         resolved project id, so repair on load. *)
      let project_id =
        if
          String.length project_id >= 7
          && String.sub project_id 0 7 = "global:"
        then Project_id.resolve directory
        else project_id
      in
      let session =
        Session.create ?parentID ?fork
          ~projectID:project_id ?agent ?model
          ~cost:
            (match cost with
             | Some text -> Option.value (float_of_string_opt text) ~default:0.
             | None -> 0.)
          ~tokens:
            {
              Session.input = int_or_0 tokens_input;
              output = int_or_0 tokens_output;
              reasoning = int_or_0 tokens_reasoning;
              cache_read = int_or_0 tokens_cache_read;
              cache_write = int_or_0 tokens_cache_write;
            }
          ?outcome:idle_outcome ?title
          ~location:{ Session.directory; workspaceID = workspace_id }
          ?subpath:path ?metadata ?permissions ?revert ~time_created
          ~time_updated ?time_busy ?time_idle ?time_viewed ?time_archived id
      in
      Ok session
  | _ -> Error (Decode_error "bad session row")

let session_columns =
  [
    "id"; "project_id"; "workspace_id"; "parent_id"; "fork_session_id";
    "fork_boundary"; "slug"; "directory"; "path"; "title"; "version";
    "share_url"; "summary_additions"; "summary_deletions"; "summary_files";
    "summary_diffs"; "metadata"; "cost"; "tokens_input"; "tokens_output";
    "tokens_reasoning"; "tokens_cache_read"; "tokens_cache_write"; "revert";
    "permission"; "agent"; "model"; "time_created"; "time_updated";
    "time_busy"; "time_idle"; "time_viewed"; "idle_outcome";
    "time_compacting"; "time_archived"; "time_suspended"; "resume_attempts";
  ]

let session_sets ?location (session : Session.t) =
  let project_id, directory, workspace_id, path =
    match location with
    | Some loc ->
        (loc.project_id, loc.directory, loc.workspace_id, loc.path)
    | None ->
        ( session.Session.projectID,
          session.Session.location.directory,
          session.Session.location.workspaceID,
          session.Session.subpath )
  in
  (* Without an explicit location, a default-project session must
     not overwrite the row's project/directory (FK); a loaded
     session carries its real project and updates them. *)
  let location_sets =
    if location = None && session.Session.projectID = Session.global_project_id
    then []
    else
      [
        ("project_id", sql_text project_id);
        ("workspace_id", sql_text_opt workspace_id);
        ("directory", sql_text directory);
        ("path", sql_text_opt path);
      ]
  in
  location_sets
  @ [
    ("parent_id", sql_text_opt session.Session.parentID);
    ( "fork_session_id",
      sql_text_opt
        (Option.map (fun f -> f.Session.sessionID) session.Session.fork) );
    ("fork_boundary", fork_boundary_to_sql session.Session.fork);
    ("title", sql_text_opt session.Session.title);
    ("metadata", metadata_to_sql session.Session.metadata);
    ("cost", Printf.sprintf "%g" session.Session.cost);
    ("tokens_input", sql_int session.Session.tokens.input);
    ("tokens_output", sql_int session.Session.tokens.output);
    ("tokens_reasoning", sql_int session.Session.tokens.reasoning);
    ("tokens_cache_read", sql_int session.Session.tokens.cache_read);
    ("tokens_cache_write", sql_int session.Session.tokens.cache_write);
    ("revert", revert_to_sql session.Session.revert);
    ("permission", json_to_sql session.Session.permissions);
    ("agent", sql_text_opt session.Session.agent);
    ("model", model_to_sql session.Session.model);
    ("time_updated", sql_int64 session.Session.time_updated);
    ("time_busy", opt_int64_sql session.Session.time_busy);
    ("time_idle", opt_int64_sql session.Session.time_idle);
    ("time_viewed", opt_int64_sql session.Session.time_viewed);
    ("idle_outcome", sql_text_opt session.Session.outcome);
    ("time_archived", opt_int64_sql session.Session.time_archived);
  ]

let put_session store ?location (session : Session.t) =
  let* present = exists store "session_v2" session.Session.id in
  if present then
    let extra =
      match location with
      | None -> []
      | Some loc ->
          [ ("slug", sql_text loc.slug); ("version", sql_text loc.version) ]
    in
    let script =
      "UPDATE session_v2 SET "
      ^ String.concat ", "
          (List.map
             (fun (name, value) -> name ^ " = " ^ value)
             (session_sets ?location session @ extra))
      ^ " WHERE id = " ^ sql_text session.Session.id ^ ";"
    in
    let* _ = exec store script in
    Ok session
  else
    match location with
    | None ->
        Error
          (Invalid
             "session_location is required to insert a new session row \
              (project_id, directory, slug, version are NOT NULL)")
    | Some loc ->
        let sets =
          session_sets ~location:loc session
          @ [
              ("id", sql_text session.Session.id);
              ("slug", sql_text loc.slug);
              ("version", sql_text loc.version);
              ("time_created", sql_int64 session.Session.time_created);
            ]
        in
        let script =
          "INSERT INTO session_v2 ("
          ^ String.concat ", " (List.map fst sets)
          ^ ") VALUES ("
          ^ String.concat ", " (List.map snd sets)
          ^ ");"
        in
        let* _ = exec store script in
        Ok session

(* --- message -------------------------------------------------------------- *)

(* Every field name the message/part schema knows, at any depth.
   A rewrite of a stored row (assistant/compaction update,
   save_session cache miss) re-encodes the typed message, which
   drops nested fields this build does not know (in model,
   tokens, error, a part, its state, ...). The original only
   rewrites the row an event touches and copies fork rows raw,
   so an untouched nested field is never lost there. Merging
   the old row back under the new encoding keeps unknown names
   verbatim while a known name absent from the new encoding
   stays deleted. Arrays merge by index only when they did not
   shrink, so a removed item's unknown fields cannot migrate
   onto its neighbour.

   The merge must not let stale fields cross onto a different
   entity (audit-sqlite-stale): parts and array items match the
   old row by identity (type + id, e.g. a tool call id), never
   by ordinal alone, so a new tool call replacing or reordering
   past an old one inherits nothing from it; an id-less item
   whose known scalar fields changed is a replacement, not the
   same item. Free-form records (metadata/input/native/data and
   the raw files/agents/skills lists) are data the typed layer
   already carries verbatim, so the new value wins wholesale --
   recursing into them resurrected keys the rewrite deleted.
   Unknown names present in the new encoding are likewise
   authoritative (they rode in verbatim via base.extra). *)
let known_schema_keys =
  [
    "id"; "type"; "metadata"; "time"; "created"; "completed";
    "firstToken"; "streamed"; "ran"; "text"; "files"; "agents";
    "skills"; "agent"; "model"; "providerID"; "variant";
    "credentialID"; "content"; "snapshot"; "start"; "end";
    "finish"; "rawFinish"; "native"; "cost"; "tokens"; "input";
    "output"; "reasoning"; "cache"; "read"; "write"; "error";
    "message"; "status"; "response"; "body"; "retryAfterMs";
    "retry"; "attempt"; "at"; "description"; "previous";
    "outcome"; "reason"; "summary"; "messages"; "location";
    "directory"; "workspaceID"; "projectID"; "subpath"; "skill";
    "name"; "shellID"; "command"; "exit"; "cursor"; "size";
    "truncated"; "executed"; "state"; "data"; "uri"; "mime";
    "source"; "mention"; "provider"; "encrypted"; "keepID";
    "subagents"; "background"; "recent";
  ]

(* Known keys whose value is a free-form record/list the typed
   layer carries verbatim: the new value is authoritative. *)
let opaque_record_keys =
  [ "metadata"; "input"; "native"; "data"; "files"; "agents"; "skills" ]

(* Known keys holding a nested schema object/array (or evolving
   in place, like executed): a difference here does not by
   itself make an id-less array item a different item. *)
let container_schema_keys =
  [
    "time"; "state"; "content"; "error"; "tokens"; "cache"; "model";
    "snapshot"; "retry"; "location"; "previous"; "source"; "mention";
    "provider"; "output"; "executed"; "messages";
  ]

let json_string_field name = function
  | Message.Object fields -> (
      match List.assoc_opt name fields with
      | Some (Message.String value) -> Some value
      | _ -> None)
  | _ -> None

(* Same slot, different entity: id or type both present and
   unequal. Nothing carries across. *)
let identity_mismatch old_json new_json =
  List.exists
    (fun name ->
      match
        (json_string_field name old_json, json_string_field name new_json)
      with
      | Some old_value, Some new_value -> old_value <> new_value
      | _ -> false)
    [ "id"; "type" ]

(* An id-less item whose known scalar fields changed (new
   output text, a different uri, ...) replaced the old item;
   the old item's unknown fields are not its own. *)
let replaced_item old_json new_json =
  match (old_json, new_json) with
  | Message.Object old_fields, Message.Object new_fields ->
      List.exists
        (fun (name, value) ->
          List.mem name known_schema_keys
          && (not (List.mem name container_schema_keys))
          && (not (List.mem name opaque_record_keys))
          &&
          match List.assoc_opt name old_fields with
          | Some old_value -> old_value <> value
          | None -> false)
        new_fields
  | _ -> false

(* The old array item a new item may merge unknown fields from:
   by id when it has one (reordering keeps each item's own
   fields), else the same-index item only when that item is
   also id-less and was not replaced. *)
let array_old_match old_items index new_item =
  match json_string_field "id" new_item with
  | Some id ->
      List.find_opt
        (fun old_item ->
          json_string_field "id" old_item = Some id
          && not (identity_mismatch old_item new_item))
        old_items
  | None -> (
      match List.nth_opt old_items index with
      | Some old_item
        when json_string_field "id" old_item = None
             && (not (identity_mismatch old_item new_item))
             && not (replaced_item old_item new_item) ->
          Some old_item
      | _ -> None)

let rec merge_unknown old_json new_json =
  match (old_json, new_json) with
  | Message.Object old_fields, Message.Object new_fields ->
      if identity_mismatch old_json new_json then new_json
      else
        let merged =
          List.map
            (fun (name, value) ->
              match List.assoc_opt name old_fields with
              | Some old_value
                when List.mem name known_schema_keys
                     && not (List.mem name opaque_record_keys) ->
                  (name, merge_unknown old_value value)
              | _ -> (name, value))
            new_fields
        in
        let carried =
          List.filter
            (fun (name, _) ->
              (not (List.mem_assoc name new_fields))
              && not (List.mem name known_schema_keys))
            old_fields
        in
        Message.Object (merged @ carried)
  | Message.Array old_items, Message.Array new_items
    when List.length new_items >= List.length old_items ->
      Message.Array
        (List.mapi
           (fun index item ->
             match array_old_match old_items index item with
             | Some old_item -> merge_unknown old_item item
             | None -> item)
           new_items)
  | _, new_json -> new_json

(* Merge each new part with the old part that is the same
   entity: a tool/compaction part by type + call id wherever it
   sat in the old row (each old part consumed once, so a
   duplicated id cannot stamp its fields onto two calls), an
   id-less part only with the same-ordinal, same-type,
   unreplaced old part. A new tool call at a recycled ordinal
   matches nothing and inherits nothing. *)
let merge_old_parts old_parts new_parts =
  let remaining =
    ref (List.mapi (fun ordinal part -> (ordinal, part)) old_parts)
  in
  let take predicate =
    let rec go before = function
      | [] -> None
      | ((_, part) as entry) :: rest ->
          if predicate entry then begin
            remaining := List.rev_append before rest;
            Some part
          end
          else go (entry :: before) rest
    in
    go [] !remaining
  in
  List.mapi
    (fun ordinal json ->
      let matched =
        match json_string_field "id" json with
        | Some id ->
            take (fun (_, old_part) ->
                json_string_field "id" old_part = Some id
                && not (identity_mismatch old_part json))
        | None ->
            take (fun (old_ordinal, old_part) ->
                old_ordinal = ordinal
                && json_string_field "id" old_part = None
                && (not (identity_mismatch old_part json))
                && not (replaced_item old_part json))
      in
      match matched with
      | Some old_part -> merge_unknown old_part json
      | None -> json)
    new_parts

let json_of_text_opt = function
  | Some text -> (
      match Message_json.json_of_string text with
      | Ok json -> Some json
      | Error _ -> None)
  | None -> None

(* The stored row being rewritten, for [merge_unknown]: envelope
   data plus part rows in ordinal order. *)
let old_row_json store session_id message_id =
  let read session_id message_id =
    let data =
      match
        query_one store [ "data" ]
          ("FROM session_message WHERE id = " ^ sql_text message_id
         ^ " AND session_id = " ^ sql_text session_id)
      with
      | Ok (Some [ data ]) -> json_of_text_opt data
      | _ -> None
    in
    let parts =
      match
        query store [ "data" ]
          ("FROM session_part WHERE message_id = " ^ sql_text message_id
         ^ " ORDER BY ordinal ASC")
      with
      | Ok rows ->
          List.filter_map
            (function [ data ] -> json_of_text_opt data | _ -> None)
            rows
      | Error _ -> []
    in
    (data, parts)
  in
  match read session_id message_id with
  | Some _ as data, parts -> (data, parts)
  | None, _ -> (
      (* a fork copy's first save merges its source row *)
      match Hashtbl.find_opt store.fork_sources message_id with
      | Some (source_session_id, source_message_id) ->
          Hashtbl.remove store.fork_sources message_id;
          read source_session_id source_message_id
      | None -> (None, []))

(* Stored data: encoded message without id/type (columns carry them);
   assistant content moves to session_part rows, envelope keeps
   content: [] exactly like the original projector. [old] is the
   row being rewritten, merged under the new encoding so nested
   unknown fields survive. *)
let message_data_sql ?old message =
  match Message_json.to_json message with
  | Message.Object fields ->
      let fields =
        List.filter (fun (name, _) -> name <> "id" && name <> "type") fields
      in
      let old_data, old_parts =
        match old with Some old -> old | None -> (None, [])
      in
      (* a legacy row's inline content is its parts *)
      let old_parts =
        match (old_parts, old_data) with
        | [], Some (Message.Object fields) -> (
            match List.assoc_opt "content" fields with
            | Some (Message.Array items) -> items
            | _ -> [])
        | parts, _ -> parts
      in
      let fields, parts =
        match message with
        | Message.Assistant m when m.content <> [] ->
            ( List.map
                (fun (name, value) ->
                  if name = "content" then (name, Message.Array [])
                  else (name, value))
                fields,
              merge_old_parts old_parts
                (List.map Message_json.assistant_content_to_json
                   m.content) )
        | _ -> (fields, [])
      in
      let fields =
        match old_data with
        | Some (Message.Object _ as old_json) -> (
            match merge_unknown old_json (Message.Object fields) with
            | Message.Object merged ->
                (* the envelope content split above stands: a
                   legacy inline content merged back in would
                   duplicate the part rows on the next read *)
                if parts = [] then merged
                else
                  List.map
                    (fun (name, value) ->
                      if name = "content" then
                        (name, Message.Array [])
                      else (name, value))
                    merged
            | _ -> fields)
        | _ -> fields
      in
      (Message_json.json_to_string (Message.Object fields), parts)
  | _ -> assert false

let part_insert_sql session_id message_id ordinal part_json time_created
    time_updated =
  let field name =
    match part_json with
    | Message.Object fields -> List.assoc_opt name fields
    | _ -> None
  in
  let type_ =
    match field "type" with
    | Some (Message.String type_) -> type_
    | _ -> "text"
  in
  let call_id =
    match (type_, field "id") with
    | "tool", Some (Message.String id) -> Some id
    | _ -> None
  in
  "INSERT INTO session_part (message_id, session_id, ordinal, type, \
   call_id, time_created, time_updated, data) VALUES ("
  ^ String.concat ", "
      [
        sql_text message_id;
        sql_text session_id;
        sql_int ordinal;
        sql_text type_;
        sql_text_opt call_id;
        sql_int64 time_created;
        sql_int64 time_updated;
        sql_text (Message_json.json_to_string part_json);
      ]
  ^ ");"

let message_insert_sql ?old session_id seq message =
  let data, parts = message_data_sql ?old message in
  let time_created = Message.time_created message in
  "INSERT INTO session_message (id, session_id, type, seq, \
   time_created, time_updated, data) VALUES ("
  ^ String.concat ", "
      [
        sql_text (Message.id message);
        sql_text session_id;
        sql_text (Message.type_name message);
        sql_int seq;
        sql_int64 time_created;
        sql_int64 time_created;
        sql_text data;
      ]
  ^ ");\n"
  ^ String.concat "\n"
      (List.mapi
         (fun ordinal part ->
           part_insert_sql session_id (Message.id message) ordinal part
             time_created time_created)
         parts)

(* session/asset.ts assetRows: index what one message shows.
   Drafts come from Session_asset.extract; candidate files are
   checked in the local environment (workspace sessions are
   unchecked: file drafts without bytes show nothing yet, hashed
   drafts key by sha256). A file's appearances share
   file:<environmentID>:<path>; duplicates within the message
   show once. Blob columns resolve from blob_v2 by session+hash. *)
let asset_basename path =
  let rec go i =
    if i < 0 then path
    else if path.[i] = '/' || path.[i] = '\\' then
      String.sub path (i + 1) (String.length path - i - 1)
    else go (i - 1)
  in
  go (String.length path - 1)

(* asset.ts CHECK_TIMEOUT ("10 seconds"): placement and each
   findFile candidate scan are bounded by it; a check that times
   out or fails with Environment.Failed is unchecked, never
   absent. Missing/not-a-file/refused (too long, unreadable,
   looping) names no file and the next candidate is tried. *)
let asset_check_timeout_ms = 10_000

let asset_file_check candidate =
  (* `Found (path,size) | `Absent | `Failed *)
  match Unix.stat candidate with
  | stat when stat.Unix.st_kind = Unix.S_REG ->
      `Found (candidate, stat.Unix.st_size)
  | _ -> `Absent
  | exception
      Unix.Unix_error
        ( ( Unix.ENOENT | Unix.ENOTDIR | Unix.EACCES | Unix.EPERM
          | Unix.ELOOP | Unix.ENAMETOOLONG | Unix.EINVAL ),
          _,
          _ ) ->
      `Absent
  | exception Unix.Unix_error _ -> `Failed

type asset_find =
  | Asset_found of (string * int)
  | Asset_absent
  | Asset_unchecked

(* The whole candidate scan races CHECK_TIMEOUT, as in the
   original findFile timeoutTo(CHECK_TIMEOUT, none). A scan that
   loses the race is abandoned; its result is never read. *)
let find_asset_file_with ~check ~timeout_ms candidates =
  let result = ref None in
  let _thread =
    Thread.create
      (fun () ->
        let rec go = function
          | [] -> result := Some Asset_absent
          | candidate :: rest -> (
              match check candidate with
              | `Found found -> result := Some (Asset_found found)
              | `Absent -> go rest
              | `Failed -> result := Some Asset_unchecked
              | exception _ -> result := Some Asset_unchecked)
        in
        go candidates)
      ()
  in
  let deadline = Unix.gettimeofday () +. (float_of_int timeout_ms /. 1000.) in
  let rec wait () =
    match !result with
    | Some found -> found
    | None ->
        if Unix.gettimeofday () >= deadline then Asset_unchecked
        else begin
          Thread.delay 0.005;
          wait ()
        end
  in
  wait ()

let find_asset_file candidates =
  find_asset_file_with ~check:asset_file_check
    ~timeout_ms:asset_check_timeout_ms candidates

let asset_rows_sql store session_id seq message =
  let directory, workspace_id =
    match
      query_one store [ "directory"; "workspace_id" ]
        ("FROM session_v2 WHERE id = " ^ sql_text session_id)
    with
    | Ok (Some [ Some directory; workspace_id ]) -> (directory, workspace_id)
    | _ -> (Sys.getcwd (), None)
  in
  let environment_id = Option.value workspace_id ~default:"local" in
  let local = workspace_id = None in
  let drafts =
    Session_asset.extract ?home:(Sys.getenv_opt "HOME") message directory
  in
  let keys = Hashtbl.create 8 in
  let blob_column column hash =
    "(SELECT b." ^ column ^ " FROM blob_v2 b WHERE b.session_id = "
    ^ sql_text session_id ^ " AND b.hash = " ^ sql_text hash
    ^ " ORDER BY b.time_created ASC LIMIT 1)"
  in
  drafts
  |> List.filter_map (fun (draft : Session_asset.draft) ->
         let file =
           match draft.candidates with
           | None -> Some None
           | Some candidates ->
               if not local then None (* unchecked *)
               else
                 match find_asset_file candidates with
                 | Asset_found found -> Some (Some found)
                 | Asset_absent -> Some None
                 | Asset_unchecked -> None
         in
         (* asset.ts write: an unchecked draft keeps the existing
            path row; it never falls back to a bytes-only row.
            The row is captured now because every caller deletes
            before inserting in the same script. *)
         let preserved =
           match file with
           | Some _ -> None
           | None -> (
               match
                 query_one store
                   [
                     "id"; "session_id"; "message_id"; "seq"; "position";
                     "call_id"; "source"; "type"; "mime"; "name"; "key";
                     "blob_id"; "path"; "environment_id"; "bytes"; "width";
                     "height"; "duration_ms"; "text"; "time_created";
                     "time_updated";
                   ]
                   ("FROM session_asset WHERE id = "
                   ^ sql_text (Message.id message ^ ":" ^ draft.slot)
                   ^ " AND path IS NOT NULL")
               with
               | Ok (Some values) ->
                   Some
                     ("INSERT OR REPLACE INTO session_asset (id, \
                       session_id, message_id, seq, position, call_id, \
                       source, type, mime, name, key, blob_id, path, \
                       environment_id, bytes, width, height, \
                       duration_ms, text, time_created, time_updated) \
                       VALUES ("
                     ^ String.concat ", " (List.map sql_text_opt values)
                     ^ ");")
               | _ -> None)
         in
         match (file, preserved) with
         | None, Some preserved -> Some preserved
         | None, None when draft.hash = None -> None
         | _ ->
             let file = Option.value file ~default:None in
             let key =
               match (file, draft.hash) with
               | Some (path, _), _ ->
                   Some ("file:" ^ environment_id ^ ":" ^ path)
               | None, Some hash -> Some ("sha256:" ^ hash)
               | None, None -> None
             in
             (match key with
              | None -> None
              | Some key when Hashtbl.mem keys key -> None
              | Some key ->
                  Hashtbl.add keys key ();
                  let name =
                    match draft.name with
                    | Some name when draft.source = "tool" ->
                        Some (asset_basename name)
                    | Some _ as name -> name
                    | None ->
                        Option.map
                          (fun (path, _) -> asset_basename path)
                          file
                  in
                  let blob_id, bytes, width, height, duration =
                    match draft.hash with
                    | Some hash ->
                        ( blob_column "id" hash,
                          "COALESCE(" ^ blob_column "bytes" hash ^ ", "
                          ^ (match draft.bytes with
                             | Some bytes -> sql_int bytes
                             | None -> "NULL")
                          ^ ", "
                          ^ (match file with
                             | Some (_, size) -> sql_int size
                             | None -> "NULL")
                          ^ ")",
                          blob_column "width" hash,
                          blob_column "height" hash,
                          blob_column "duration_ms" hash )
                    | None ->
                        ( "NULL",
                          (match (draft.bytes, file) with
                           | Some bytes, _ -> sql_int bytes
                           | None, Some (_, size) -> sql_int size
                           | None, None -> "NULL"),
                          "NULL", "NULL", "NULL" )
                  in
                  Some
                    ("INSERT OR REPLACE INTO session_asset (id, session_id, \
                      message_id, seq, position, call_id, source, type, \
                      mime, name, key, blob_id, path, environment_id, bytes, \
                      width, height, duration_ms, text, time_created, \
                      time_updated) VALUES ("
                    ^ String.concat ", "
                        [
                          sql_text (Message.id message ^ ":" ^ draft.slot);
                          sql_text session_id;
                          sql_text (Message.id message);
                          sql_int seq;
                          sql_int draft.position;
                          sql_text_opt draft.call_id;
                          sql_text draft.source;
                          sql_text draft.type_;
                          sql_text draft.mime;
                          sql_text_opt name;
                          sql_text key;
                          blob_id;
                          sql_text_opt (Option.map fst file);
                          (match file with
                           | Some _ -> sql_text environment_id
                           | None -> "NULL");
                          bytes;
                          width;
                          height;
                          duration;
                          sql_text_opt draft.text;
                          sql_int64 (Message.time_created message);
                          sql_int64 (Message.time_created message);
                        ]
                    ^ ");")))
  |> String.concat "\n"

(* Session asset query surface (session/asset.ts list/get): rows a
   session shows now, oldest first; a staged revert hides its
   message and everything after it (seq >= revert message seq). *)
type asset_row = {
  asset_id : string;
  asset_session_id : string;
  asset_message_id : string;
  asset_seq : int;
  asset_position : int;
  asset_call_id : string option;
  asset_source : string;
  asset_type : string;
  asset_mime : string;
  asset_name : string option;
  asset_key : string;
  asset_blob_id : string option;
  asset_path : string option;
  asset_environment_id : string option;
  asset_bytes : int option;
  asset_width : int option;
  asset_height : int option;
  asset_duration_ms : int option;
  asset_text : string option;
  asset_time_created : int64;
  asset_time_updated : int64;
}

let asset_row_of_columns = function
  | [ Some id; Some session_id; Some message_id; Some seq; Some position;
      call_id; Some source; Some type_; Some mime; name; Some key; blob_id;
      path; environment_id; bytes; width; height; duration_ms; text;
      Some created; Some updated ] ->
      let int_opt v = Option.bind v int_of_string_opt in
      (match
         ( int_of_string_opt seq,
           int_of_string_opt position,
           Int64.of_string_opt created,
           Int64.of_string_opt updated )
       with
       | Some seq, Some position, Some created, Some updated ->
           Some
             {
               asset_id = id;
               asset_session_id = session_id;
               asset_message_id = message_id;
               asset_seq = seq;
               asset_position = position;
               asset_call_id = call_id;
               asset_source = source;
               asset_type = type_;
               asset_mime = mime;
               asset_name = name;
               asset_key = key;
               asset_blob_id = blob_id;
               asset_path = path;
               asset_environment_id = environment_id;
               asset_bytes = int_opt bytes;
               asset_width = int_opt width;
               asset_height = int_opt height;
               asset_duration_ms = int_opt duration_ms;
               asset_text = text;
               asset_time_created = created;
               asset_time_updated = updated;
             }
       | _ -> None)
  | _ -> None

let list_session_assets store session_id =
  let columns =
    [
      "id"; "session_id"; "message_id"; "seq"; "position"; "call_id";
      "source"; "type"; "mime"; "name"; "key"; "blob_id"; "path";
      "environment_id"; "bytes"; "width"; "height"; "duration_ms"; "text";
      "time_created"; "time_updated";
    ]
  in
  let* rows =
    query store columns
      ("FROM session_asset WHERE session_id = " ^ sql_text session_id
       ^ " AND seq < COALESCE((SELECT m.seq FROM session_v2 s JOIN \
          session_message m ON m.session_id = s.id AND m.id = \
          json_extract(s.revert, '$.messageID') WHERE s.id = "
       ^ sql_text session_id
       ^ "), 9223372036854775807) ORDER BY seq ASC, position ASC")
  in
  Ok (List.filter_map asset_row_of_columns rows)

let append_message store session_id message =
  let* present = exists store "session_v2" session_id in
  if not present then Error (Not_found session_id)
  else
    let* row =
      query_one store [ "COALESCE(MAX(seq), -1) + 1" ]
        ("FROM session_message WHERE session_id = " ^ sql_text session_id)
    in
    let* seq =
      match row with
      | Some [ value ] -> int_of_text value
      | _ -> Error (Decode_error "bad seq row")
    in
    let* stored, blobs = externalize_for_store store message in
    let script =
      "BEGIN IMMEDIATE;\n"
      ^ message_insert_sql session_id seq stored
      ^ "\n" ^ blob_refs_sql store session_id seq stored blobs
      ^ "\n" ^ asset_rows_sql store session_id seq stored
      ^ "\nUPDATE session_v2 SET time_updated = "
      ^ sql_int64 (now_ms ())
      ^ " WHERE id = " ^ sql_text session_id ^ ";\nCOMMIT;"
    in
    let* _ = exec store script in
    (match Hashtbl.find_opt store.saved_messages session_id with
     | Some cache ->
         Hashtbl.replace cache (Message.id message) (message, seq)
     | None -> ());
    invalidate_history_cache store session_id;
    Ok seq

let decode_message_data ~id ~type_ ~data ~part_datas =
      let* parts =
        List.fold_right
          (fun part_data acc ->
            let* rest = acc in
            match Message_json.json_of_string part_data with
            | Error message -> Error (Decode_error message)
            | Ok json -> (
                match Message_json.assistant_content_of_json json with
                | Ok part -> Ok (part :: rest)
                | Error message -> Error (Decode_error message)))
          part_datas (Ok [])
      in
      (match Message_json.json_of_string data with
       | Error message -> Error (Decode_error message)
       | Ok (Message.Object fields) ->
           (* history.ts rowInput: {...data, id, type}; parts merge
              ahead of any inline content. *)
           let fields =
             if parts = [] then fields
             else
               let inline =
                 match List.assoc_opt "content" fields with
                 | Some (Message.Array items) -> items
                 | _ -> []
               in
               let content =
                 Message.Array
                   (List.map Message_json.assistant_content_to_json parts
                   @ inline)
               in
               ("content", content)
               :: List.filter (fun (name, _) -> name <> "content") fields
           in
           let json =
             Message.Object
               (fields
               @ [ ("id", Message.String id); ("type", Message.String type_) ])
           in
           (match Message_json.of_json json with
            | Ok message -> Ok message
            | Error message -> Error (Decode_error message))
       | Ok _ -> Error (Decode_error "session_message.data is not an object"))

let decoded_cache_key_bytes (id, type_, data, part_datas) =
  String.length id + String.length type_ + String.length data
  + List.fold_left (fun acc part -> acc + String.length part) 0 part_datas

(* Decode through the bounded cache. Only successful decodes are
   cached; errors re-decode (and re-report) every time. *)
let decode_message_cached store ~id ~type_ ~data ~part_datas =
  let key = (id, type_, data, part_datas) in
  let cached =
    Mutex.lock store.decoded_cache_mutex;
    Fun.protect
      ~finally:(fun () -> Mutex.unlock store.decoded_cache_mutex)
      (fun () ->
        match Hashtbl.find_opt store.decoded_cache key with
        | Some _ as hit ->
            store.decoded_cache_hits <- store.decoded_cache_hits + 1;
            hit
        | None ->
            store.decoded_cache_misses <- store.decoded_cache_misses + 1;
            None)
  in
  match cached with
  | Some message -> Ok message
  | None -> (
      match decode_message_data ~id ~type_ ~data ~part_datas with
      | Error _ as error -> error
      | Ok message ->
          let bytes = decoded_cache_key_bytes key in
          if bytes <= decoded_cache_max_entry_bytes then begin
            Mutex.lock store.decoded_cache_mutex;
            Fun.protect
              ~finally:(fun () -> Mutex.unlock store.decoded_cache_mutex)
              (fun () ->
                if not (Hashtbl.mem store.decoded_cache key) then begin
            Hashtbl.replace store.decoded_cache key message;
            Queue.push key store.decoded_cache_order;
            store.decoded_cache_bytes <- store.decoded_cache_bytes + bytes;
            while
              (store.decoded_cache_bytes > decoded_cache_max_bytes
              || Hashtbl.length store.decoded_cache
                 > decoded_cache_max_entries)
              && not (Queue.is_empty store.decoded_cache_order)
            do
              let oldest = Queue.pop store.decoded_cache_order in
              if Hashtbl.mem store.decoded_cache oldest then begin
                Hashtbl.remove store.decoded_cache oldest;
                store.decoded_cache_bytes <-
                  store.decoded_cache_bytes
                  - decoded_cache_key_bytes oldest
              end
                done
                end)
          end;
          Ok message)

let decode_message_row store = function
  | [ Some id; Some _session_id; Some type_; _seq; Some data ] ->
      let* parts_rows =
        query store [ "data" ]
          ("FROM session_part WHERE message_id = " ^ sql_text id
         ^ " ORDER BY ordinal ASC")
      in
      let* part_datas =
        List.fold_right
          (fun row acc ->
            let* rest = acc in
            match row with
            | [ Some part_data ] -> Ok (part_data :: rest)
            | _ -> Error (Decode_error "bad session_part row"))
          parts_rows (Ok [])
      in
      decode_message_cached store ~id ~type_ ~data ~part_datas
  | _ -> Error (Decode_error "bad session_message row")

(* session/asset.ts catchUp/indexSession: reindex the whole
   session from its messages (correct for sessions from before
   the index and after a restart), returning the diff against
   the previous rows for Added/Updated/Removed publication.
   Rows equal except time_updated count as unchanged. *)
type asset_diff = {
  added : asset_row list;
  updated : asset_row list;
  removed : asset_row list;
}

let asset_row_equal a b =
  { a with asset_time_updated = 0L } = { b with asset_time_updated = 0L }

let all_session_assets store session_id =
  let columns =
    [
      "id"; "session_id"; "message_id"; "seq"; "position"; "call_id";
      "source"; "type"; "mime"; "name"; "key"; "blob_id"; "path";
      "environment_id"; "bytes"; "width"; "height"; "duration_ms"; "text";
      "time_created"; "time_updated";
    ]
  in
  match
    query store columns
      ("FROM session_asset WHERE session_id = " ^ sql_text session_id
       ^ " ORDER BY seq ASC, position ASC")
  with
  | Ok rows -> List.filter_map asset_row_of_columns rows
  | Error _ -> []

(* asset follow watermark: (db path, session) -> (max seq
   indexed, message count). catchUp reindexes only messages
   past the watermark (asset.ts follow); a count drop or a
   missing watermark falls back to the full reindex. *)
let asset_follow_watermarks : (string * string, int * int) Hashtbl.t =
  Hashtbl.create 16

let asset_follow_watermark store session_id =
  Hashtbl.find_opt asset_follow_watermarks ((store : t).path, session_id)

let session_unchecked_message_ids store session_id =
  let directory, workspace_id =
    match
      query_one store [ "directory"; "workspace_id" ]
        ("FROM session_v2 WHERE id = " ^ sql_text session_id)
    with
    | Ok (Some [ Some directory; workspace_id ]) -> (directory, workspace_id)
    | _ -> (Sys.getcwd (), None)
  in
  let local = workspace_id = None in
  let home = Sys.getenv_opt "HOME" in
  match
    query store [ "id"; "session_id"; "type"; "seq"; "data" ]
      ("FROM session_message WHERE session_id = " ^ sql_text session_id
       ^ " ORDER BY seq ASC")
  with
  | Error _ -> []
  | Ok rows ->
      List.filter_map
        (fun row ->
          match row with
          | [ Some id; _; _; _; _ ] -> (
              match decode_message_row store row with
              | Error _ -> None (* corrupt: checked, shows nothing *)
              | Ok message ->
                  let drafts =
                    Session_asset.extract ?home message directory
                  in
                  let pending_home =
                    Message.type_name message = "assistant" && home = None
                  in
                  let unchecked =
                    pending_home
                    || List.exists
                         (fun (draft : Session_asset.draft) ->
                           match draft.candidates with
                           | None -> false
                           | Some candidates ->
                               if not local then true (* cold sandbox *)
                               else
                                 find_asset_file candidates
                                 = Asset_unchecked)
                         drafts
                  in
                  if unchecked then Some id else None)
          | _ -> None)
        rows

let catch_up_session_assets store session_id =
  let before = all_session_assets store session_id in
  let total_count =
    match
      query store [ "count(*)" ]
        ("FROM session_message WHERE session_id = " ^ sql_text session_id)
    with
    | Ok [ [ Some count ] ] -> int_of_string_opt count |> Option.value ~default:0
    | _ -> 0
  in
  let asset_max_seq =
    match
      query store [ "max(seq)" ]
        ("FROM session_asset WHERE session_id = " ^ sql_text session_id)
    with
    | Ok [ [ Some seq ] ] -> int_of_string_opt seq
    | _ -> None
  in
  let message_max_seq =
    match
      query store [ "max(seq)" ]
        ("FROM session_message WHERE session_id = " ^ sql_text session_id)
    with
    | Ok [ [ Some seq ] ] -> int_of_string_opt seq
    | _ -> None
  in
  let follow_from =
    match asset_follow_watermark store session_id with
    | Some (max_seq, count)
      when count <= total_count
           && (match (asset_max_seq, message_max_seq) with
               | Some asset_max, Some message_max ->
                   asset_max <= message_max
               | _ -> true) ->
        Some max_seq
    | _ -> None
  in
  let message_rows =
    match
      query store [ "id"; "session_id"; "type"; "seq"; "data" ]
        ("FROM session_message WHERE session_id = " ^ sql_text session_id
         ^ (match follow_from with
            | Some max_seq -> " AND seq > " ^ string_of_int max_seq
            | None -> "")
         ^ " ORDER BY seq ASC")
    with
    | Ok rows -> rows
    | Error _ -> []
  in
  (* asset.ts catchUp also reindexes the unchecked messages
     (RETRY_AFTER follow): with no new messages past the
     watermark, an unchecked message still gets a fresh check
     instead of the early return. *)
  let follow_from, message_rows =
    if
      message_rows = [] && follow_from <> None
      && session_unchecked_message_ids store session_id <> []
    then
      ( None,
        match
          query store [ "id"; "session_id"; "type"; "seq"; "data" ]
            ("FROM session_message WHERE session_id = "
            ^ sql_text session_id ^ " ORDER BY seq ASC")
        with
        | Ok rows -> rows
        | Error _ -> [] )
    else (follow_from, message_rows)
  in
  let undecodable =
    List.exists
      (fun row ->
        match decode_message_row store row with Ok _ -> false | Error _ -> true)
      message_rows
  in
  if message_rows = [] && follow_from <> None then begin
    (match asset_follow_watermark store session_id with
     | Some (max_seq, _) ->
         Hashtbl.replace asset_follow_watermarks ((store : t).path, session_id)
           (max_seq, total_count)
     | None -> ());
    Ok { added = []; updated = []; removed = [] }
  end
  else if message_rows = [] || undecodable then
    (* No messages: placement is undefined (deleted session);
       existing rows stay, as in the original catchUp. A message
       that fails to decode likewise keeps the previous rows:
       what failed is indexed again on the next list. *)
    Ok { added = []; updated = []; removed = [] }
  else
  let inserts =
    List.filter_map
      (fun row ->
        match row with
        | [ _; _; _; Some seq; _ ] -> (
            match
              (int_of_string_opt seq, decode_message_row store row)
            with
            | Some seq, Ok message ->
                Some (asset_rows_sql store session_id seq message)
            | _ -> None)
        | _ -> None)
      message_rows
  in
  let delete_sql =
    match follow_from with
    | Some max_seq ->
        "DELETE FROM session_asset WHERE session_id = "
        ^ sql_text session_id ^ " AND seq > " ^ string_of_int max_seq
        ^ ";\n"
    | None ->
        "DELETE FROM session_asset WHERE session_id = "
        ^ sql_text session_id ^ ";\n"
  in
  let script =
    "BEGIN IMMEDIATE;\n" ^ delete_sql ^ String.concat "\n" inserts
    ^ "\nCOMMIT;"
  in
  match exec store script with
  | Error _ as error -> error
  | Ok _ ->
      let max_seq =
        List.fold_left
          (fun acc row ->
            match row with
            | [ _; _; _; Some seq; _ ] ->
                max acc (Option.value (int_of_string_opt seq) ~default:acc)
            | _ -> acc)
          (Option.value follow_from ~default:0)
          message_rows
      in
      Hashtbl.replace asset_follow_watermarks ((store : t).path, session_id)
        (max_seq, total_count);
      let after = all_session_assets store session_id in
      let before_by_id =
        List.map (fun row -> (row.asset_id, row)) before
      in
      let after_ids = List.map (fun row -> row.asset_id) after in
      Ok
        {
          added =
            List.filter
              (fun row -> not (List.mem_assoc row.asset_id before_by_id))
              after;
          updated =
            List.filter
              (fun row ->
                match List.assoc_opt row.asset_id before_by_id with
                | Some old -> not (asset_row_equal old row)
                | None -> false)
              after;
          removed =
            List.filter
              (fun row -> not (List.mem row.asset_id after_ids))
              before;
        }

let load_messages_uncached store session_id ~order ?limit ?type_ () =
  let* present = exists store "session_v2" session_id in
  if not present then Error (Not_found session_id)
  else
    let direction = match order with Session_store.Asc -> "ASC" | Desc -> "DESC" in
    let type_filter =
      match type_ with
      | None -> ""
      | Some wanted -> " AND type = " ^ sql_text wanted
    in
    let limit_sql =
      match limit with None -> "" | Some n -> " LIMIT " ^ sql_int n
    in
    let* rows =
      query store [ "id"; "session_id"; "type"; "seq"; "data" ]
        ("FROM session_message WHERE session_id = " ^ sql_text session_id
        ^ type_filter ^ " ORDER BY seq " ^ direction ^ limit_sql)
    in
    (* All part rows for exactly the selected messages in one
       query (the old per-message query made a long history load
       O(messages) subprocess round-trips, repeated every step).
       Decodes then hit [decoded_cache] across steps/loads. *)
    let* part_rows =
      if rows = [] then Ok []
      else
        query store [ "message_id"; "data" ]
          ("FROM session_part WHERE message_id IN (SELECT id FROM \
            session_message WHERE session_id = "
           ^ sql_text session_id ^ type_filter ^ " ORDER BY seq "
           ^ direction ^ limit_sql
           ^ ") ORDER BY message_id ASC, ordinal ASC")
    in
    let parts_by_id = Hashtbl.create 64 in
    let* () =
      List.fold_left
        (fun acc row ->
          let* () = acc in
          match row with
          | [ Some message_id; Some part_data ] ->
              let existing =
                Option.value (Hashtbl.find_opt parts_by_id message_id)
                  ~default:[]
              in
              Hashtbl.replace parts_by_id message_id (part_data :: existing);
              Ok ()
          | _ -> Error (Decode_error "bad session_part row"))
        (Ok ()) part_rows
    in
    List.fold_right
      (fun row acc ->
        let* rest = acc in
        let* message =
          match row with
          | [ Some id; Some _session_id; Some type_; _seq; Some data ] ->
              let part_datas =
                List.rev
                  (Option.value (Hashtbl.find_opt parts_by_id id)
                     ~default:[])
              in
              decode_message_cached store ~id ~type_ ~data ~part_datas
          | _ -> Error (Decode_error "bad session_message row")
        in
        Ok (message :: rest))
      rows (Ok [])

(* Decoded history cached across steps/loads (2.7). One aggregate
   fingerprint query validates the cached list; on a hit no row
   data crosses the pipe and nothing is re-decoded. *)
let messages store session_id ?(order = Session_store.Desc) ?limit ?type_ () =
  let direction = match order with Session_store.Asc -> "ASC" | Desc -> "DESC" in
  let sid = sql_text session_id in
  let fingerprint_columns =
    [
      "(SELECT count(*) FROM session_v2 WHERE id = " ^ sid ^ ")";
      "(SELECT count(*) FROM session_message WHERE session_id = " ^ sid
      ^ ")";
      "(SELECT COALESCE(max(seq), -1) FROM session_message WHERE \
        session_id = " ^ sid ^ ")";
      "(SELECT COALESCE(sum(length(data)), 0) FROM session_message \
        WHERE session_id = " ^ sid ^ ")";
      "(SELECT COALESCE(max(time_updated), 0) FROM session_message \
        WHERE session_id = " ^ sid ^ ")";
      "(SELECT count(*) FROM session_part WHERE session_id = " ^ sid ^ ")";
      "(SELECT COALESCE(sum(length(data)), 0) FROM session_part WHERE \
        session_id = " ^ sid ^ ")";
      "(SELECT COALESCE(max(time_updated), 0) FROM session_part WHERE \
        session_id = " ^ sid ^ ")";
    ]
  in
  let* fingerprint_row = query_one store fingerprint_columns "" in
  match fingerprint_row with
  | Some (Some "0" :: _) -> Error (Not_found session_id)
  | Some fingerprint ->
      let fingerprint =
        List.map (Option.value ~default:"") fingerprint
      in
      let approx_bytes =
        (match List.nth_opt fingerprint 3 with
         | Some n -> Option.value (int_of_string_opt n) ~default:0
         | None -> 0)
        +
        (match List.nth_opt fingerprint 6 with
         | Some n -> Option.value (int_of_string_opt n) ~default:0
         | None -> 0)
      in
      let key = (session_id, direction, limit, type_) in
      let cached =
        Mutex.lock store.decoded_cache_mutex;
        Fun.protect
          ~finally:(fun () -> Mutex.unlock store.decoded_cache_mutex)
          (fun () ->
            match Hashtbl.find_opt store.history_cache key with
            | Some (stored_fingerprint, _, history)
              when stored_fingerprint = fingerprint ->
                store.history_cache_hits <- store.history_cache_hits + 1;
                Some history
            | _ ->
                store.history_cache_misses <-
                  store.history_cache_misses + 1;
                None)
      in
      (match cached with
       | Some history -> Ok history
       | None ->
           let* history =
             load_messages_uncached store session_id ~order ?limit ?type_ ()
           in
           if approx_bytes <= history_cache_max_bytes then begin
             Mutex.lock store.decoded_cache_mutex;
             Fun.protect
               ~finally:(fun () -> Mutex.unlock store.decoded_cache_mutex)
               (fun () ->
                 (match Hashtbl.find_opt store.history_cache key with
                  | Some (_, old_bytes, _) ->
                      store.history_cache_bytes <-
                        store.history_cache_bytes - old_bytes
                  | None -> Queue.push key store.history_cache_order);
                 Hashtbl.replace store.history_cache key
                   (fingerprint, approx_bytes, history);
                 store.history_cache_bytes <-
                   store.history_cache_bytes + approx_bytes;
                 while
                   (store.history_cache_bytes > history_cache_max_bytes
                   || Hashtbl.length store.history_cache
                      > history_cache_max_entries)
                   && not (Queue.is_empty store.history_cache_order)
                 do
                   let oldest = Queue.pop store.history_cache_order in
                   match Hashtbl.find_opt store.history_cache oldest with
                   | Some (_, bytes, _) ->
                       Hashtbl.remove store.history_cache oldest;
                       store.history_cache_bytes <-
                         store.history_cache_bytes - bytes
                   | None -> ()
                 done)
           end;
           Ok history)
  | None -> Error (Decode_error "bad history fingerprint row")

let get_message store message_id =
  let* row =
    query_one store [ "id"; "session_id"; "type"; "seq"; "data" ]
      ("FROM session_message WHERE id = " ^ sql_text message_id)
  in
  match row with
  | None -> Ok None
  | Some ([ _; Some session_id; _; _; _ ] as row) ->
      let* message = decode_message_row store row in
      Ok (Some (session_id, message))
  | Some _ -> Error (Decode_error "bad session_message row")

let update_message store session_id message =
  let* present = exists store "session_message" (Message.id message) in
  if not present then Ok false
  else
    let* stored, blobs = externalize_for_store store message in
    let seq =
      match
        query_one store [ "seq" ]
          ("FROM session_message WHERE id = "
          ^ sql_text (Message.id message))
      with
      | Ok (Some [ value ]) -> (
          match int_of_text value with Ok n -> n | Error _ -> 0)
      | _ -> 0
    in
    let old_hashes =
      referenced_hashes store
        ("r.message_id = " ^ sql_text (Message.id message))
    in
    let data, parts =
      message_data_sql
        ~old:(old_row_json store session_id (Message.id message))
        stored
    in
    let now = now_ms () in
    let script =
      "BEGIN IMMEDIATE;\nUPDATE session_message SET type = "
      ^ sql_text (Message.type_name stored)
      ^ ", time_updated = " ^ sql_int64 now ^ ", data = " ^ sql_text data
      ^ " WHERE id = " ^ sql_text (Message.id message)
      ^ " AND session_id = " ^ sql_text session_id
      ^ ";\nDELETE FROM session_part WHERE message_id = "
      ^ sql_text (Message.id message) ^ ";\n"
      ^ String.concat "\n"
          (List.mapi
             (fun ordinal part ->
               part_insert_sql session_id (Message.id message) ordinal part
                 (Message.time_created message) now)
             parts)
      ^ "\nDELETE FROM session_asset WHERE message_id = "
      ^ sql_text (Message.id message) ^ ";\n"
      ^ release_refs_sql
          ("message_id = " ^ sql_text (Message.id message))
      ^ "\n"
      ^ blob_refs_sql store session_id seq stored blobs
      ^ "\n"
      ^ asset_rows_sql store session_id seq stored
      ^ "\nCOMMIT;"
    in
    let* _ = exec store script in
    release_blob_files store old_hashes;
    invalidate_history_cache store session_id;
    Ok true

let delete_message store message_id =
  let* present = exists store "session_message" message_id in
  if not present then Ok false
  else
    (* session_part rows cascade via foreign key; blob refs release. *)
    let hashes =
      referenced_hashes store ("r.message_id = " ^ sql_text message_id)
    in
    let* _ =
      exec store
        ("BEGIN IMMEDIATE;\nDELETE FROM session_asset WHERE message_id = "
        ^ sql_text message_id ^ ";\n"
        ^ release_refs_sql ("message_id = " ^ sql_text message_id)
        ^ "\nDELETE FROM session_message WHERE id = " ^ sql_text message_id
        ^ ";\nCOMMIT;")
    in
    release_blob_files store hashes;
    (* session unknown here; drop all cached histories *)
    Mutex.lock store.decoded_cache_mutex;
    Fun.protect
      ~finally:(fun () -> Mutex.unlock store.decoded_cache_mutex)
      (fun () ->
        Hashtbl.clear store.history_cache;
        store.history_cache_bytes <- 0);
    Ok true

(* Row plus full history replacement, in one transaction. *)
(* Incremental save: only new/changed messages are deleted and
   reinserted (with their parts/assets/blob refs), seq-only
   moves are UPDATEs, vanished messages are deleted. The old
   full-history delete+reinsert ran on every turn settle (and
   every intermediate step persist), so final completion froze
   for a duration proportional to the whole conversation
   (0.1.57). Unchanged detection is physical identity of the
   immutable message record against the last written/loaded
   copy; a cache miss (first save of a session this store has
   not loaded) rewrites that message, never loses it. *)
let save_session store ?location (session : Session.t) =
  let* _ = put_session store ?location session in
  let session_id = session.Session.id in
  let history = Session.history session in
  let cache =
    match Hashtbl.find_opt store.saved_messages session_id with
    | Some cache -> cache
    | None ->
        let cache = Hashtbl.create 64 in
        Hashtbl.replace store.saved_messages session_id cache;
        cache
  in
  let indexed = List.mapi (fun seq message -> (seq, message)) history in
  let present = Hashtbl.create 64 in
  List.iter
    (fun (_, message) -> Hashtbl.replace present (Message.id message) ())
    indexed;
  let deleted =
    Hashtbl.fold
      (fun id _ acc -> if Hashtbl.mem present id then acc else id :: acc)
      cache []
  in
  let changed, seq_only =
    List.fold_left
      (fun (changed, seq_only) (seq, message) ->
        match Hashtbl.find_opt cache (Message.id message) with
        | Some (saved, saved_seq) when saved == message ->
            if saved_seq = seq then (changed, seq_only)
            else (changed, (seq, message) :: seq_only)
        | _ -> ((seq, message) :: changed, seq_only))
      ([], []) indexed
  in
  let changed = List.rev changed in
  if changed = [] && seq_only = [] && deleted = [] then Ok session
  else
    let* stored_changed =
      List.fold_left
        (fun acc (seq, message) ->
          match acc with
          | Error _ as e -> e
          | Ok items -> (
              match externalize_for_store store message with
              | Ok (stored, blobs) ->
                  let old =
                    old_row_json store session_id (Message.id message)
                  in
                  Ok ((seq, stored, blobs, old) :: items)
              | Error _ as e -> e))
        (Ok []) changed
      |> Result.map List.rev
    in
    let touched_ids =
      deleted @ List.map (fun (_, message) -> Message.id message) changed
    in
    let old_hashes =
      match touched_ids with
      | [] -> []
      | ids ->
          referenced_hashes store
            ("r.session_id = " ^ sql_text session_id
             ^ " AND r.message_id IN ("
             ^ String.concat ", " (List.map sql_text ids)
             ^ ")")
    in
    let delete_message_sql id =
      "DELETE FROM session_asset WHERE session_id = "
      ^ sql_text session_id ^ " AND message_id = " ^ sql_text id
      ^ ";\n"
      ^ release_refs_sql
          ("session_id = " ^ sql_text session_id
           ^ " AND message_id = " ^ sql_text id)
      ^ "\nDELETE FROM session_part WHERE session_id = "
      ^ sql_text session_id ^ " AND message_id = " ^ sql_text id
      ^ ";\nDELETE FROM session_message WHERE session_id = "
      ^ sql_text session_id ^ " AND id = " ^ sql_text id ^ ";"
    in
    let script =
      "BEGIN IMMEDIATE;\n"
      ^ String.concat "\n" (List.map delete_message_sql touched_ids)
      ^ "\n"
      ^ String.concat "\n"
          (List.map
             (fun (seq, stored, blobs, old) ->
               message_insert_sql ~old session_id seq stored ^ "\n"
               ^ blob_refs_sql store session_id seq stored blobs ^ "\n"
               ^ asset_rows_sql store session_id seq stored)
             stored_changed)
      ^ "\n"
      ^ String.concat "\n"
          (List.map
             (fun (seq, message) ->
               let id = sql_text (Message.id message) in
               "UPDATE session_message SET seq = " ^ sql_int seq
               ^ " WHERE session_id = " ^ sql_text session_id
               ^ " AND id = " ^ id
               ^ ";\nUPDATE session_asset SET seq = " ^ sql_int seq
               ^ " WHERE session_id = " ^ sql_text session_id
               ^ " AND message_id = " ^ id
               ^ ";\nUPDATE blob_ref_v2 SET seq = " ^ sql_int seq
               ^ " WHERE session_id = " ^ sql_text session_id
               ^ " AND message_id = " ^ id ^ ";")
             seq_only)
      ^ "\nCOMMIT;"
    in
    let* _ = exec store script in
    (* cache only after the write lands *)
    List.iter (fun id -> Hashtbl.remove cache id) deleted;
    List.iter
      (fun (seq, message) ->
        Hashtbl.replace cache (Message.id message) (message, seq))
      indexed;
    release_blob_files store old_hashes;
    invalidate_history_cache store session_id;
    Ok session

let get_session store session_id =
  let* row =
    query_one store session_columns
      ("FROM session_v2 WHERE id = " ^ sql_text session_id)
  in
  match row with
  | None -> Ok None
  | Some row ->
      let* session = session_of_row row in
      let* history =
        messages store session_id ~order:Session_store.Asc ()
      in
      session.Session.messages_rev <- List.rev history;
      (* loaded rows are the incremental-save baseline *)
      let cache = Hashtbl.create 64 in
      List.iteri
        (fun seq message ->
          Hashtbl.replace cache (Message.id message) (message, seq))
        history;
      Hashtbl.replace store.saved_messages session_id cache;
      Ok (Some session)

(* Session row without history, like a [list_sessions] entry: the
   lazy store's existence / parent-inheritance probe. *)
let get_session_metadata store session_id =
  let* row =
    query_one store session_columns
      ("FROM session_v2 WHERE id = " ^ sql_text session_id)
  in
  match row with
  | None -> Ok None
  | Some row ->
      let* session = session_of_row row in
      Ok (Some session)

(* store.ts titlePattern: % -> *, _ -> ?, cased letters become a
   case class of their single-character case forms, GLOB
   metacharacters stay literal. *)
let title_pattern search =
  let buf = Buffer.create (String.length search + 2) in
  Buffer.add_char buf '*';
  List.iter
    (fun cp ->
      match cp with
      | 0x25 (* % *) -> Buffer.add_char buf '*'
      | 0x5F (* _ *) -> Buffer.add_char buf '?'
      | 0x2A | 0x3F | 0x5B (* * ? [ *) ->
          Buffer.add_char buf '[';
          Fuzzy.encode_cp buf cp;
          Buffer.add_char buf ']'
      | cp -> (
          match Session_store.title_case_variants cp with
          | [ _ ] -> Fuzzy.encode_cp buf cp
          | variants ->
              Buffer.add_char buf '[';
              List.iter (Fuzzy.encode_cp buf) variants;
              Buffer.add_char buf ']'))
    (Fuzzy.codepoints search);
  Buffer.add_char buf '*';
  Buffer.contents buf

(* Listed sessions carry no loaded history, like the original Info. *)
let list_sessions store ?(order = Session_store.Desc)
    ?(parent = Session_store.All) ?search ?directory ?project_id ?archived
    ?(limit = 50) () =
  let conditions = ref [] in
  let add condition = conditions := condition :: !conditions in
  (match parent with
   | Session_store.All -> ()
   | Session_store.Root -> add "parent_id IS NULL"
   | Session_store.Parent parent_id ->
       add ("parent_id = " ^ sql_text parent_id));
  (match search with
   | Some pattern when pattern <> "" ->
       add ("title GLOB " ^ sql_text (title_pattern pattern))
   | _ -> ());
  (match directory with
   | Some directory -> add ("directory = " ^ sql_text directory)
   | None -> ());
  (match project_id with
   | Some project_id -> add ("project_id = " ^ sql_text project_id)
   | None -> ());
  (match archived with
   | Some true -> add "time_archived IS NOT NULL"
   | Some false -> add "time_archived IS NULL"
   | None -> ());
  let where =
    match !conditions with
    | [] -> ""
    | conditions -> " WHERE " ^ String.concat " AND " (List.rev conditions)
  in
  let direction = match order with Session_store.Asc -> "ASC" | Desc -> "DESC" in
  let* rows =
    query store session_columns
      ("FROM session_v2" ^ where ^ " ORDER BY time_updated " ^ direction
     ^ ", id " ^ direction ^ " LIMIT " ^ sql_int limit)
  in
  List.fold_right
    (fun row acc ->
      let* rest = acc in
      let* session = session_of_row row in
      Ok (session :: rest))
    rows (Ok [])

let children store session_id =
  list_sessions store ~parent:(Session_store.Parent session_id)
    ~limit:max_int ()

(* Session_store.create semantics over SQLite. *)
let create_session store ?id ?parentID ?agent ?model ?title ~location () =
  let session_id =
    match id with Some id -> id | None -> Message.create_session_id ()
  in
  let* existing = get_session store session_id in
  match existing with
  | Some recorded -> Ok recorded
  | None -> (
      let* parent_ok =
        match parentID with
        | None -> Ok true
        | Some parent_id -> exists store "session_v2" parent_id
      in
      if not parent_ok then
        Error (Not_found (Option.value parentID ~default:""))
      else
        let session =
          Session.create ?parentID ?agent ?model ?title session_id
        in
        put_session store ~location session)

(* Recursive delete like Session_store.remove: parent row first, then
   descendants; message/part rows cascade by foreign key. *)
let remove_session store session_id =
  let* present = exists store "session_v2" session_id in
  if not present then Error (Not_found session_id)
  else
    let* rows =
      query store [ "id" ]
        ("FROM (WITH RECURSIVE descendants(id) AS (SELECT id FROM \
          session_v2 WHERE parent_id = "
        ^ sql_text session_id
        ^ " UNION ALL SELECT s.id FROM session_v2 s JOIN descendants d \
           ON s.parent_id = d.id) SELECT id FROM descendants)")
    in
    let descendant_ids =
      List.filter_map (function [ Some id ] -> Some id | _ -> None) rows
    in
    let hashes =
      List.concat_map
        (fun id -> referenced_hashes store ("r.session_id = " ^ sql_text id))
        (session_id :: descendant_ids)
    in
    let script =
      "BEGIN IMMEDIATE;\n"
      ^ String.concat "\n"
          (List.concat_map
             (fun id ->
               [
                 "DELETE FROM session_asset WHERE session_id = "
                 ^ sql_text id ^ ";";
                 release_refs_sql ("session_id = " ^ sql_text id);
                 "DELETE FROM codemode_repl_session WHERE session_id = "
                 ^ sql_text id ^ ";";
                 "DELETE FROM codemode_repl_blob_ref WHERE session_id = "
                 ^ sql_text id ^ ";";
                 "DELETE FROM session_v2 WHERE id = " ^ sql_text id ^ ";";
               ])
             (session_id :: descendant_ids))
      ^ "\nCOMMIT;"
    in
    let* _ = exec store script in
    ignore
      (exec store
         "DELETE FROM codemode_repl_blob WHERE hash NOT IN (SELECT hash FROM codemode_repl_blob_ref);");
    List.iter
      (fun id -> Hashtbl.remove store.saved_messages id)
      (session_id :: descendant_ids);
    List.iter (invalidate_history_cache store)
      (session_id :: descendant_ids);
    List.iter !repl_release_hook (session_id :: descendant_ids);
    release_blob_files store hashes;
    Ok ()

let delete_session = remove_session

(* --- credential ----------------------------------------------------------- *)
(* credential.ts service semantics over the credential table. Rows with
   a NULL integration_id are legacy rows the original skips on read. *)

let credential_columns =
  [ "id"; "integration_id"; "label"; "value"; "active"; "time_created" ]

let credential_of_row = function
  | [ Some id; Some integration_id; Some label; Some value; active; _ ] -> (
      match Credential.value_of_string value with
      | Ok value ->
          Ok
            (Some
               {
                 Credential.id;
                 integration_id;
                 label;
                 active = (active = Some "1");
                 value;
               })
      | Error message -> Error (Decode_error message))
  | [ _; None; _; _; _; _ ] -> Ok None
  | _ -> Error (Decode_error "bad credential row")

let credential_rows store where =
  let* rows =
    query store credential_columns
      ("FROM credential" ^ where
     ^ " ORDER BY active ASC, time_created ASC, id ASC")
  in
  List.fold_right
    (fun row acc ->
      let* rest = acc in
      let* entry = credential_of_row row in
      Ok (match entry with Some entry -> entry :: rest | None -> rest))
    rows (Ok [])

let credential_all store = credential_rows store ""

let credential_list store integration_id =
  credential_rows store (" WHERE integration_id = " ^ sql_text integration_id)

let credential_get store id =
  let* row =
    query_one store credential_columns
      ("FROM credential WHERE id = " ^ sql_text id)
  in
  match row with None -> Ok None | Some row -> credential_of_row row

(* currentActive: active desc, time_created desc, id desc. A legacy
   row with NULL active can still be the selection. *)
let credential_active store integration_id =
  let* row =
    query_one store credential_columns
      ("FROM credential WHERE integration_id = " ^ sql_text integration_id
     ^ " ORDER BY active DESC, time_created DESC, id DESC LIMIT 1")
  in
  match row with None -> Ok None | Some row -> credential_of_row row

let credential_create store ?id ?label ?activate ~integration_id value =
  let id = Option.value id ~default:(Credential.create_id ()) in
  let* present = exists store "credential" id in
  if present then Error (Invalid ("credential already exists: " ^ id))
  else
    let* current = credential_active store integration_id in
    let activate =
      match activate with
      | Some false -> Option.is_none current
      | _ -> true
    in
    let now = now_ms () in
    let entry =
      {
        Credential.id;
        integration_id;
        label = Option.value label ~default:"default";
        active = activate;
        value;
      }
    in
    let deactivate =
      if activate then
        "UPDATE credential SET active = 0 WHERE integration_id = "
        ^ sql_text integration_id ^ ";\n"
      else
        match current with
        | Some current when not current.Credential.active ->
            (* Pin the legacy selection before inserting a newer row. *)
            "UPDATE credential SET active = 1 WHERE id = "
            ^ sql_text current.Credential.id ^ ";\n"
        | _ -> ""
    in
    let script =
      "BEGIN IMMEDIATE;\n" ^ deactivate
      ^ "INSERT INTO credential (id, integration_id, label, value, \
         active, time_created, time_updated) VALUES ("
      ^ String.concat ", "
          [
            sql_text id;
            sql_text integration_id;
            sql_text entry.Credential.label;
            sql_text (Credential.value_to_string value);
            sql_bool activate;
            sql_int64 now;
            sql_int64 now;
          ]
      ^ ");\nCOMMIT;"
    in
    let* _ = exec store script in
    Ok entry

let credential_activate store id =
  let* entry = credential_get store id in
  match entry with
  | None -> Ok false
  | Some entry ->
      let* current = credential_active store entry.Credential.integration_id in
      (match current with
       | Some current when current.Credential.id = id -> Ok true
       | _ ->
           let script =
             "BEGIN IMMEDIATE;\nUPDATE credential SET active = 0 WHERE \
              integration_id = "
             ^ sql_text entry.Credential.integration_id
             ^ ";\nUPDATE credential SET active = 1 WHERE id = "
             ^ sql_text id ^ ";\nCOMMIT;"
           in
           let* _ = exec store script in
           Ok true)

let credential_update store id ?label ?value () =
  let* entry = credential_get store id in
  match entry with
  | None -> Ok false
  | Some entry ->
      if label = None && value = None then Ok true
      else if label = Some entry.Credential.label && value = None then
        Ok true
      else
        let sets =
          (match label with
           | Some label -> [ "label = " ^ sql_text label ]
           | None -> [])
          @ (match value with
             | Some value ->
                 [ "value = " ^ sql_text (Credential.value_to_string value) ]
             | None -> [])
          @ [ "time_updated = " ^ sql_int64 (now_ms ()) ]
        in
        let* _ =
          exec store
            ("UPDATE credential SET " ^ String.concat ", " sets
           ^ " WHERE id = " ^ sql_text id ^ ";")
        in
        Ok true

let credential_remove store id =
  let* entry = credential_get store id in
  match entry with
  | None ->
      (* Original remove still deletes a legacy NULL-integration row. *)
      let* present = exists store "credential" id in
      if not present then Ok false
      else
        let* _ =
          exec store
            ("DELETE FROM credential WHERE id = " ^ sql_text id ^ ";")
        in
        Ok true
  | Some entry ->
      let* current = credential_active store entry.Credential.integration_id in
      let was_active =
        match current with
        | Some current -> current.Credential.id = id
        | None -> false
      in
      let* _ =
        exec store
          ("DELETE FROM credential WHERE id = " ^ sql_text id ^ ";")
      in
      if not was_active then Ok true
      else
        let* replacement =
          query_one store [ "id" ]
            ("FROM credential WHERE integration_id = "
            ^ sql_text entry.Credential.integration_id
            ^ " ORDER BY time_created DESC, id DESC LIMIT 1")
        in
        (match replacement with
         | Some [ Some replacement_id ] ->
             let script =
               "BEGIN IMMEDIATE;\nUPDATE credential SET active = 0 \
                WHERE integration_id = "
               ^ sql_text entry.Credential.integration_id
               ^ ";\nUPDATE credential SET active = 1 WHERE id = "
               ^ sql_text replacement_id ^ ";\nCOMMIT;"
             in
             let* _ = exec store script in
             Ok true
         | _ -> Ok true)

(* --- transaction ---------------------------------------------------------- *)

(* db.transaction: BEGIN IMMEDIATE ... COMMIT over the one child
   connection, ROLLBACK when [f] raises. A nested call joins the open
   transaction instead of issuing a second BEGIN (which sqlite would
   reject); scripts that embed their own BEGIN/COMMIT (append_message
   and friends) must not run inside [f]. A SQL error under [.bail on]
   kills the connection, which rolls the transaction back by itself;
   the ROLLBACK attempt then simply fails and is ignored. *)
let transaction store f =
  if store.in_transaction then Ok (f ())
  else
    let* _ = exec store "BEGIN IMMEDIATE;" in
    store.in_transaction <- true;
    match f () with
    | result ->
        let committed = exec store "COMMIT;" in
        store.in_transaction <- false;
        let* _ = committed in
        Ok result
    | exception exn ->
        ignore (exec store "ROLLBACK;");
        store.in_transaction <- false;
        raise exn

(* --- worktree ------------------------------------------------------------- *)

(* packages/core/src/worktree/sql.ts + the ops in worktree.ts:
   worktree(project_id, directory, strategy, time_created), primary
   key (project_id, directory), project_id cascading from project.
   [directory] is an absoluteColumn (database/path.ts): on
   non-Windows the stored value is the input unchanged, but a
   non-absolute path is rejected on the way in and out. *)
type worktree_entry = { directory : string; strategy : string option }

let worktree_absolute directory =
  let windows_drive =
    String.length directory >= 3
    && ((directory.[0] >= 'a' && directory.[0] <= 'z')
        || (directory.[0] >= 'A' && directory.[0] <= 'Z'))
    && directory.[1] = ':'
    && directory.[2] = '/'
  in
  if (String.length directory > 0 && directory.[0] = '/') || windows_drive
  then Ok directory
  else Error (Invalid ("Path is not absolute: " ^ directory))

let worktree_entry_of_row = function
  | [ Some directory; strategy ] ->
      let* directory = worktree_absolute directory in
      Ok { directory; strategy }
  | _ -> Error (Decode_error "bad worktree row")

(* ops.list: orderBy desc(time_created), asc(directory) *)
let worktree_list store ~project_id =
  let* rows =
    query store [ "directory"; "strategy" ]
      ("FROM worktree WHERE project_id = " ^ sql_text project_id
     ^ " ORDER BY time_created DESC, directory ASC")
  in
  List.fold_right
    (fun row acc ->
      let* rest = acc in
      let* entry = worktree_entry_of_row row in
      Ok (entry :: rest))
    rows (Ok [])

(* ops.find *)
let worktree_find store ~project_id ~directory =
  let* directory = worktree_absolute directory in
  let* row =
    query_one store [ "directory"; "strategy" ]
      ("FROM worktree WHERE project_id = " ^ sql_text project_id
     ^ " AND directory = " ^ sql_text directory)
  in
  match row with
  | None -> Ok None
  | Some row ->
      let* entry = worktree_entry_of_row row in
      Ok (Some entry)

(* INSERT/DELETE ... RETURNING directory, hex-encoded like every
   other result column; a returned row means the write landed. *)
let worktree_returned store script =
  let* lines = exec store script in
  Ok
    (List.exists
       (fun line ->
         is_encoded_row line
         && match decode_row line with [ Some _ ] -> true | _ -> false)
       lines)

(* ops.create: insert, on conflict update strategy only (the row's
   time_created, from the $default Date.now() at insert, is kept).
   Discovery may claim an unowned row, but never replace another
   strategy's ownership: without [replace], the update only lands
   when a strategy is supplied and the stored strategy IS NULL; a
   strategy-less rediscovery never updates (setWhere false).
   Returns whether a row was returned (inserted or updated). *)
let worktree_create store ~project_id ~directory ?strategy
    ?(replace = false) () =
  let* directory = worktree_absolute directory in
  let set_where =
    if replace then ""
    else
      match strategy with
      | Some _ -> " WHERE strategy IS NULL"
      | None -> " WHERE false"
  in
  worktree_returned store
    ("INSERT INTO worktree (project_id, directory, strategy, \
      time_created) VALUES ("
    ^ String.concat ", "
        [
          sql_text project_id;
          sql_text directory;
          sql_text_opt strategy;
          sql_int64 (now_ms ());
        ]
    ^ ") ON CONFLICT(project_id, directory) DO UPDATE SET strategy = \
       excluded.strategy"
    ^ set_where
    ^ " RETURNING " ^ encoded_column "directory" ^ ";")

(* ops.remove: returns whether a row was deleted. *)
let worktree_remove store ~project_id ~directory =
  let* directory = worktree_absolute directory in
  worktree_returned store
    ("DELETE FROM worktree WHERE project_id = " ^ sql_text project_id
   ^ " AND directory = " ^ sql_text directory ^ " RETURNING "
   ^ encoded_column "directory" ^ ";")

(* Durable bus log (core/src/bus.ts): per-aggregate ordered rows in
   event_sequence/event. Seq starts at 0; appends advance the
   sequence row in the same script. *)
type durable_event = {
  event_id : string;
  aggregate_id : string;
  seq : int;
  created : int64;
  type_ : string;
  data : Json.t;
}

let event_latest_seq store aggregate_id =
  match
    query_one store [ "seq" ]
      ("FROM event_sequence WHERE aggregate_id = " ^ sql_text aggregate_id)
  with
  | Ok (Some [ Some seq ]) -> int_of_string_opt seq
  | _ -> None

let event_append store ~aggregate_id ~type_ ~data =
  let seq =
    match event_latest_seq store aggregate_id with
    | Some latest -> latest + 1
    | None -> 0
  in
  let id = "evt_" ^ Message.Identifier.ascending () in
  let created = now_ms () in
  let script =
    "INSERT INTO event_sequence (aggregate_id, seq) VALUES ("
    ^ sql_text aggregate_id ^ ", " ^ sql_int seq
    ^ ") ON CONFLICT(aggregate_id) DO UPDATE SET seq = excluded.seq;\n"
    ^ "INSERT INTO event (id, aggregate_id, seq, created, type, data) \
       VALUES ("
    ^ String.concat ", "
        [
          sql_text id;
          sql_text aggregate_id;
          sql_int seq;
          sql_int64 created;
          sql_text type_;
          sql_text (Json.to_string data);
        ]
    ^ ");"
  in
  match exec store script with
  | Ok _ ->
      Ok
        {
          event_id = id;
          aggregate_id;
          seq;
          created;
          type_;
          data;
        }
  | Error error -> Error error

let event_log_read store ~aggregate_id ~after ?(limit = 512) () =
  match
    query store [ "id"; "seq"; "created"; "type"; "data" ]
      ("FROM event WHERE aggregate_id = " ^ sql_text aggregate_id
      ^ " AND seq > " ^ sql_int after ^ " ORDER BY seq ASC LIMIT "
      ^ sql_int limit)
  with
  | Error _ -> []
  | Ok rows ->
      List.filter_map
        (function
          | [ Some id; Some seq; Some created; Some type_; Some raw ] -> (
              match (int_of_string_opt seq, Json.parse raw) with
              | Some seq, Ok data ->
                  Some
                    {
                      event_id = id;
                      aggregate_id;
                      seq;
                      created =
                        Option.value (Int64.of_string_opt created)
                          ~default:0L;
                      type_;
                      data;
                    }
              | _ -> None)
          | _ -> None)
        rows

let event_scan_type store ~type_ =
  match
    query store [ "id"; "aggregate_id"; "seq"; "created"; "data" ]
      ("FROM event WHERE type = " ^ sql_text type_
      ^ " ORDER BY aggregate_id ASC, seq ASC")
  with
  | Error _ -> []
  | Ok rows ->
      List.filter_map
        (function
          | [ Some id; Some aggregate_id; Some seq; Some created; Some raw ]
            -> (
              match (int_of_string_opt seq, Json.parse raw) with
              | Some seq, Ok data ->
                  Some
                    {
                      event_id = id;
                      aggregate_id;
                      seq;
                      created =
                        Option.value (Int64.of_string_opt created)
                          ~default:0L;
                      type_;
                      data;
                    }
              | _ -> None)
          | _ -> None)
        rows

(* InstructionState (core/session/instruction-state.ts): per-session
   instruction values persisted as key -> hash in instruction_state
   plus hash -> JSON value blobs in instruction_blob. Load returns
   the dereferenced key -> value map; save replaces current_values
   (initial_values/epoch kept from first insert) and upserts blobs. *)
let instruction_values_load store session_id =
  match
    query_one store [ "current_values" ]
      ("FROM instruction_state WHERE session_id = " ^ sql_text session_id)
  with
  | Error _ | Ok None -> []
  | Ok (Some [ Some raw ]) -> (
      match Json.parse raw with
      | Ok (Json.Object fields) ->
          List.filter_map
            (fun (key, hash) ->
              match hash with
              | Json.String hash -> (
                  match
                    query_one store [ "value" ]
                      ("FROM instruction_blob WHERE hash = "
                      ^ sql_text hash)
                  with
                  | Ok (Some [ Some value ]) -> (
                      match Json.parse value with
                      | Ok json -> Some (key, json)
                      | Error _ -> None)
                  | _ -> None)
              | _ -> None)
            fields
      | _ -> [])
  | Ok (Some _) -> []

let instruction_values_save store session_id values =
  let hashes =
    List.map
      (fun (key, value) -> (key, Instructions.instruction_hash value))
      values
  in
  let current =
    Json.to_string
      (Json.Object
         (List.map (fun (key, hash) -> (key, Json.String hash)) hashes))
  in
  let blob_inserts =
    List.map2
      (fun (_, value) (_, hash) ->
        "INSERT OR REPLACE INTO instruction_blob (hash, value) VALUES ("
        ^ sql_text hash ^ ", " ^ sql_text (Json.to_string value) ^ ");")
      values hashes
  in
  let script =
    String.concat "\n"
      (blob_inserts
      @ [
          "INSERT INTO instruction_state (session_id, epoch_start, \
           through_seq, initial_values, current_values) VALUES ("
          ^ sql_text session_id ^ ", 0, 0, " ^ sql_text current ^ ", "
          ^ sql_text current
          ^ ") ON CONFLICT(session_id) DO UPDATE SET current_values = \
             excluded.current_values;";
        ])
  in
  match exec store script with Ok _ -> () | Error _ -> ()

(* InstructionState.advanceEpoch (instruction-state.ts): on
   compaction end the current values become the new epoch baseline
   at the compaction event seq, so pre-epoch update notices drop
   out of history/context-usage. No row: nothing to advance. *)
let instruction_advance_epoch store session_id epoch_start =
  let script =
    "UPDATE instruction_state SET epoch_start = "
    ^ string_of_int epoch_start ^ ", through_seq = "
    ^ string_of_int epoch_start
    ^ ", initial_values = current_values WHERE session_id = "
    ^ sql_text session_id ^ ";"
  in
  match exec store script with Ok _ -> () | Error _ -> ()

(* InstructionState.at (instruction-state.ts): the state the model
   was given through message [seq] -- epoch baseline plus the
   deltas of the instruction update notices (system messages with
   metadata.notice = instructions) up to it. None when [seq] is
   before the epoch start or a notice predates recorded deltas
   (metadata.instructionDelta missing/invalid). Values are the
   stored key -> hash maps, as JSON text. *)
type instruction_at = {
  at_epoch_start : int;
  at_through_seq : int;
  at_initial : string;
  at_current : string;
}

let hash_map_of_json_text raw =
  match Json.parse raw with
  | Ok (Json.Object fields) ->
      let rec go acc = function
        | [] -> Some (List.rev acc)
        | (key, Json.String hash) :: rest -> go ((key, hash) :: acc) rest
        | _ -> None
      in
      go [] fields
  | _ -> None

let hash_map_to_json_text values =
  Json.to_string
    (Json.Object
       (List.map (fun (key, hash) -> (key, Json.String hash)) values))

(* Instructions.Delta decode: key -> hash, or "removed". *)
let instruction_delta_of_json = function
  | Json.Object fields ->
      let rec go acc = function
        | [] -> Some (List.rev acc)
        | (key, Json.String "removed") :: rest -> go ((key, `Removed) :: acc) rest
        | (key, Json.String hash) :: rest -> go ((key, `Hash hash) :: acc) rest
        | _ -> None
      in
      go [] fields
  | _ -> None

let instruction_at store session_id seq =
  match
    query_one store
      [ "epoch_start"; "through_seq"; "initial_values"; "current_values" ]
      ("FROM instruction_state WHERE session_id = " ^ sql_text session_id)
  with
  | Ok (Some [ Some epoch; Some through; Some initial; Some current ]) -> (
      let epoch = Option.value (int_of_string_opt epoch) ~default:0 in
      let through = Option.value (int_of_string_opt through) ~default:0 in
      if seq < epoch then None
      else if seq >= through then
        Some
          {
            at_epoch_start = epoch;
            at_through_seq = through;
            at_initial = initial;
            at_current = current;
          }
      else
        match
          query store [ "seq"; "data" ]
            ("FROM session_message WHERE session_id = "
            ^ sql_text session_id
            ^ " AND type = 'system' AND seq >= " ^ string_of_int epoch
            ^ " AND seq <= " ^ string_of_int seq
            ^ " AND json_extract(data, '$.metadata.notice') = 'instructions'"
            ^ " ORDER BY seq ASC")
        with
        | Error _ -> None
        | Ok rows -> (
            let notices =
              List.map
                (function
                  | [ Some notice_seq; Some data ] -> (
                      match
                        ( int_of_string_opt notice_seq,
                          Json.parse data )
                      with
                      | Some notice_seq, Ok (Json.Object fields) -> (
                          match List.assoc_opt "metadata" fields with
                          | Some (Json.Object metadata) -> (
                              match
                                List.assoc_opt "instructionDelta" metadata
                              with
                              | Some delta ->
                                  Option.map
                                    (fun delta -> (notice_seq, delta))
                                    (instruction_delta_of_json delta)
                              | None -> None)
                          | _ -> None)
                      | _ -> None)
                  | _ -> None)
                rows
            in
            if List.exists (fun notice -> notice = None) notices then None
            else
              let notices = List.filter_map (fun notice -> notice) notices in
              match hash_map_of_json_text initial with
              | None -> None
              | Some initial_values ->
                  let current_values =
                    List.fold_left
                      (fun values (_, delta) ->
                        Instructions.apply_hash_delta values delta)
                      initial_values notices
                  in
                  Some
                    {
                      at_epoch_start = epoch;
                      at_through_seq =
                        (match List.rev notices with
                         | (last_seq, _) :: _ -> last_seq
                         | [] -> epoch);
                      at_initial = initial;
                      at_current = hash_map_to_json_text current_values;
                    }))
  | _ -> None

(* Fork seeding (projector.ts projectFork): the fork inherits the
   parent's instruction entries and instruction state. The parent
   state through the copied history (InstructionState.at) keeps
   the fork's prompt identical to the parent's; before the
   parent's last compaction (or with unrecorded notice deltas)
   that state is gone, so the newest values become a fresh
   baseline after the copied seq, superseding copied notices.
   No parent state: nothing seeded. *)
let instruction_fork_seed store ~parent_id ~child_id ~copied_seq =
  let now = now_ms () in
  let entries =
    Printf.sprintf
      "INSERT OR IGNORE INTO instruction_entry (session_id, key, value, removed, time_created, time_updated) SELECT %s, key, value, removed, %Ld, %Ld FROM instruction_entry WHERE session_id = %s;"
      (sql_text child_id) now now (sql_text parent_id)
  in
  ignore (exec store entries);
  match
    query_one store [ "current_values" ]
      ("FROM instruction_state WHERE session_id = " ^ sql_text parent_id)
  with
  | Ok (Some [ Some current ]) ->
      let epoch_start, through_seq, initial_values, current_values =
        match
          if copied_seq < 0 then None
          else instruction_at store parent_id copied_seq
        with
        | Some at ->
            ( at.at_epoch_start,
              at.at_through_seq,
              at.at_initial,
              at.at_current )
        | None -> (copied_seq + 1, copied_seq + 1, current, current)
      in
      ignore
        (exec store
           (Printf.sprintf
              "INSERT OR IGNORE INTO instruction_state (session_id, epoch_start, through_seq, initial_values, current_values) VALUES (%s, %d, %d, %s, %s);"
              (sql_text child_id) epoch_start through_seq
              (sql_text initial_values) (sql_text current_values)))
  | _ -> ()

(* Durable seq of one stored message (fork boundary copiedSeq). *)
let message_seq store session_id message_id =
  match
    query_one store [ "seq" ]
      ("FROM session_message WHERE session_id = " ^ sql_text session_id
      ^ " AND id = " ^ sql_text message_id)
  with
  | Ok (Some [ Some raw ]) -> int_of_string_opt raw
  | _ -> None

let instruction_epoch_start store session_id =
  match
    query_one store [ "epoch_start" ]
      ("FROM instruction_state WHERE session_id = " ^ sql_text session_id)
  with
  | Ok (Some [ Some raw ]) -> int_of_string_opt raw
  | _ -> None

(* Advance at the session's latest durable event seq (the
   compaction.ended projector seq in the original). *)
let instruction_advance_epoch_current store session_id =
  let seq =
    match
      query_one store [ "COALESCE(MAX(seq), 0)" ]
        ("FROM event WHERE aggregate_id = " ^ sql_text session_id)
    with
    | Ok (Some [ Some raw ]) -> Option.value (int_of_string_opt raw) ~default:0
    | _ -> 0
  in
  instruction_advance_epoch store session_id seq;
  seq

(* Stats SQL aggregation (session stats): compaction usage sums
   computed in SQL over the durable event log instead of
   scanning every session.usage.recorded row into memory.
   Only rows that decode as UsageRecorded count: source literal
   compaction, numeric cost and full TokenUsage; token fields
   clamp at zero per row like the memory aggregation. *)
type compaction_usage = {
  usage_input : float;
  usage_output : float;
  usage_reasoning : float;
  usage_cache_read : float;
  usage_cache_write : float;
  usage_cost : float;
}

let stats_compaction_usage store ~session_ids ~from_ms ~to_ms =
  if session_ids = [] then None
  else
    let ids =
      String.concat ", " (List.map sql_text session_ids)
    in
    let numeric path =
      "typeof(json_extract(data, '" ^ path ^ "')) IN ('integer', 'real')"
    in
    let clamped path =
      "SUM(MAX(0, json_extract(data, '" ^ path ^ "')))"
    in
    let columns =
      [
        clamped "$.tokens.input";
        clamped "$.tokens.output";
        clamped "$.tokens.reasoning";
        clamped "$.tokens.cache.read";
        clamped "$.tokens.cache.write";
        "SUM(json_extract(data, '$.cost'))";
      ]
    in
    match
      query store columns
        ("FROM event WHERE type = 'session.usage.recorded'"
         ^ " AND aggregate_id IN (" ^ ids ^ ")"
         ^ " AND created >= " ^ string_of_int from_ms
         ^ " AND created < " ^ string_of_int to_ms
         ^ " AND json_extract(data, '$.source') = 'compaction'"
         ^ " AND " ^ numeric "$.cost"
         ^ " AND " ^ numeric "$.tokens.input"
         ^ " AND " ^ numeric "$.tokens.output"
         ^ " AND " ^ numeric "$.tokens.reasoning"
         ^ " AND " ^ numeric "$.tokens.cache.read"
         ^ " AND " ^ numeric "$.tokens.cache.write")
    with
    | Ok [ row ] ->
        let number index =
          match List.nth_opt row index with
          | Some (Some raw) ->
              Option.value (float_of_string_opt raw) ~default:0.
          | _ -> 0.
        in
        Some
          {
            usage_input = number 0;
            usage_output = number 1;
            usage_reasoning = number 2;
            usage_cache_read = number 3;
            usage_cache_write = number 4;
            usage_cost = number 5;
          }
    | _ -> None

(* asset.ts assetRows checked/unchecked categories:
   - a corrupt message shows nothing and counts as checked;
   - a draft naming candidate files in a cold environment (a
     workspace session, whose sandbox is not answering here) is
     unchecked;
   - a local file check that fails for a reason other than
     missing/not-a-file/refused (too long, unreadable, looping)
     is unchecked (findFile Environment.Failed/timeout);
   - an assistant message while no home is known is unchecked
     (pendingHome: ~/... names produce no candidates yet). *)
(* Placement environment: a workspace session's sandbox is cold
   here (no environment answering), a local session's is ready. *)
let session_environment_ready store session_id =
  match
    query_one store [ "workspace_id" ]
      ("FROM session_v2 WHERE id = " ^ sql_text session_id)
  with
  | Ok (Some [ None ]) -> true
  | Ok (Some [ Some _ ]) -> false
  | _ -> true

(* Stats main aggregation in SQL (session/stats.ts): sessions /
   subagents / prompts / steps / tokens / cost over
   session_message joined to session_v2, in one query. Fork rule:
   a forked session counts only messages at or after its
   creation. Prompts count parent-session user messages only;
   steps count every assistant message. Token fields clamp at
   zero per row. Returns None unless every requested session is
   present in session_v2, so callers fall back to the memory
   aggregation for stores the database does not back. *)
type stats_main = {
  main_sessions : int;
  main_subagents : int;
  main_prompts : int;
  main_steps : int;
  main_input : float;
  main_output : float;
  main_reasoning : float;
  main_cache_read : float;
  main_cache_write : float;
  main_cost : float;
}

let stats_main_usage store ~session_ids ~from_ms ~to_ms =
  if session_ids = [] then None
  else
    let ids = String.concat ", " (List.map sql_text session_ids) in
    let present =
      match
        query store [ "COUNT(DISTINCT id)" ]
          ("FROM session_v2 WHERE id IN (" ^ ids ^ ")")
      with
      | Ok [ [ Some count ] ] -> int_of_string_opt count
      | _ -> None
    in
    match present with
    | Some count when count = List.length session_ids ->
        let clamped path =
          "COALESCE(SUM(CASE WHEN m.type = 'assistant' THEN MAX(0, \
           COALESCE(json_extract(m.data, '" ^ path ^ "'), 0)) ELSE 0 END), 0)"
        in
        let columns =
          [
            "COUNT(DISTINCT CASE WHEN s.parent_id IS NULL THEN s.id END)";
            "COUNT(DISTINCT CASE WHEN s.parent_id IS NOT NULL THEN s.id END)";
            "COALESCE(SUM(CASE WHEN m.type = 'user' AND s.parent_id IS \
             NULL THEN 1 ELSE 0 END), 0)";
            "COALESCE(SUM(CASE WHEN m.type = 'assistant' THEN 1 ELSE 0 \
             END), 0)";
            clamped "$.tokens.input";
            clamped "$.tokens.output";
            clamped "$.tokens.reasoning";
            clamped "$.tokens.cache.read";
            clamped "$.tokens.cache.write";
            "COALESCE(SUM(CASE WHEN m.type = 'assistant' THEN \
             COALESCE(json_extract(m.data, '$.cost'), 0) ELSE 0 END), 0)";
          ]
        in
        (match
           query store columns
             ("FROM session_v2 s JOIN session_message m ON \
               m.session_id = s.id WHERE s.id IN (" ^ ids ^ ")"
              ^ " AND m.type IN ('user', 'assistant')"
              ^ " AND m.time_created >= " ^ string_of_int from_ms
              ^ " AND m.time_created < " ^ string_of_int to_ms
              ^ " AND (s.fork_session_id IS NULL OR m.time_created >= \
                 s.time_created)")
         with
        | Ok [ row ] ->
            let number index =
              match List.nth_opt row index with
              | Some (Some raw) ->
                  Option.value (float_of_string_opt raw) ~default:0.
              | _ -> 0.
            in
            Some
              {
                main_sessions = int_of_float (number 0);
                main_subagents = int_of_float (number 1);
                main_prompts = int_of_float (number 2);
                main_steps = int_of_float (number 3);
                main_input = number 4;
                main_output = number 5;
                main_reasoning = number 6;
                main_cache_read = number 7;
                main_cache_write = number 8;
                main_cost = number 9;
              }
        | _ -> None)
    | _ -> None

(* Stats activity/models/tools in SQL (session/stats.ts): the
   same joins and fork rule as stats_main_usage. Activity groups
   assistant steps by local day in [timezone] (SQLite localtime
   modifiers cannot name a zone, so the caller passes the day
   expression it validated; UTC is the original default).
   Models group by provider/id/variant with per-row token clamp.
   Tools union session_part tool rows with inline content tools,
   exactly as the original summary/detail queries. Each returns
   None unless every requested session is in session_v2. *)
let stats_sessions_present store session_ids =
  if session_ids = [] then false
  else
    let ids = String.concat ", " (List.map sql_text session_ids) in
    match
      query store [ "COUNT(DISTINCT id)" ]
        ("FROM session_v2 WHERE id IN (" ^ ids ^ ")")
    with
    | Ok [ [ Some count ] ] ->
        int_of_string_opt count = Some (List.length session_ids)
    | _ -> false

let stats_scope session_ids from_ms to_ms =
  let ids = String.concat ", " (List.map sql_text session_ids) in
  "s.id IN (" ^ ids ^ ")"
  ^ " AND m.time_created >= " ^ string_of_int from_ms
  ^ " AND m.time_created < " ^ string_of_int to_ms
  ^ " AND (s.fork_session_id IS NULL OR m.time_created >= s.time_created)"

let stats_number row index =
  match List.nth_opt row index with
  | Some (Some raw) -> Option.value (float_of_string_opt raw) ~default:0.
  | _ -> 0.

let stats_activity store ~session_ids ~from_ms ~to_ms ~day_expr =
  if not (stats_sessions_present store session_ids) then None
  else
    match
      query store [ day_expr; "COUNT(*)" ]
        ("FROM session_v2 s JOIN session_message m ON m.session_id = s.id \
          WHERE " ^ stats_scope session_ids from_ms to_ms
         ^ " AND m.type = 'assistant' GROUP BY " ^ day_expr
         ^ " ORDER BY " ^ day_expr ^ " ASC")
    with
    | Ok rows ->
        Some
          (List.filter_map
             (function
               | [ Some day; Some steps ] ->
                   Option.map (fun steps -> (day, steps))
                     (int_of_string_opt steps)
               | _ -> None)
             rows)
    | Error _ -> None

type stats_model = {
  model_provider : string;
  model_id : string;
  model_variant : string option;
  model_steps : int;
  model_input : float;
  model_output : float;
  model_reasoning : float;
  model_cache_read : float;
  model_cache_write : float;
  model_cost : float;
}

let stats_models store ~session_ids ~from_ms ~to_ms =
  if not (stats_sessions_present store session_ids) then None
  else
    let clamped path =
      "COALESCE(SUM(MAX(0, COALESCE(json_extract(m.data, '" ^ path
      ^ "'), 0))), 0)"
    in
    match
      query store
        [
          "json_extract(m.data, '$.model.providerID')";
          "json_extract(m.data, '$.model.id')";
          "NULLIF(json_extract(m.data, '$.model.variant'), '')";
          "COUNT(*)";
          clamped "$.tokens.input";
          clamped "$.tokens.output";
          clamped "$.tokens.reasoning";
          clamped "$.tokens.cache.read";
          clamped "$.tokens.cache.write";
          "COALESCE(SUM(COALESCE(json_extract(m.data, '$.cost'), 0)), 0)";
        ]
        ("FROM session_v2 s JOIN session_message m ON m.session_id = s.id \
          WHERE " ^ stats_scope session_ids from_ms to_ms
         ^ " AND m.type = 'assistant'"
         ^ " AND COALESCE(json_extract(m.data, '$.model.providerID'), '') <> ''"
         ^ " AND COALESCE(json_extract(m.data, '$.model.id'), '') <> ''"
         ^ " GROUP BY json_extract(m.data, '$.model.providerID'),             json_extract(m.data, '$.model.id'),             NULLIF(json_extract(m.data, '$.model.variant'), '')")
    with
    | Ok rows ->
        Some
          (List.filter_map
             (function
               | [ Some provider; Some id; variant; _; _; _; _; _; _; _ ]
                   as row ->
                   Some
                     {
                       model_provider = provider;
                       model_id = id;
                       model_variant = variant;
                       model_steps = int_of_float (stats_number row 3);
                       model_input = stats_number row 4;
                       model_output = stats_number row 5;
                       model_reasoning = stats_number row 6;
                       model_cache_read = stats_number row 7;
                       model_cache_write = stats_number row 8;
                       model_cost = stats_number row 9;
                     }
               | _ -> None)
             rows)
    | Error _ -> None

type stats_tool = {
  tool_name : string option;
  tool_calls : int;
  tool_succeeded : int;
  tool_failed : int;
  tool_unfinished : int;
  tool_durations : float list;
}

(* Detail rows grouped by name in SQL; durations come back as a
   comma list per name for the median (original collects every
   duration in memory too). Summary mode only needs the totals,
   which the caller sums from these groups. *)
let stats_tools store ~session_ids ~from_ms ~to_ms =
  if not (stats_sessions_present store session_ids) then None
  else
    let scope = stats_scope session_ids from_ms to_ms in
    let calls =
      "SELECT json_extract(p.data, '$.name') AS name, \
       json_extract(p.data, '$.state.status') AS status, \
       CASE WHEN json_extract(p.data, '$.time.completed') IS NULL \
       THEN NULL ELSE json_extract(p.data, '$.time.completed') \
       - coalesce(json_extract(p.data, '$.time.ran'), \
       json_extract(p.data, '$.time.created')) END AS duration \
       FROM session_part p \
       JOIN session_message m ON m.id = p.message_id \
       JOIN session_v2 s ON s.id = m.session_id \
       WHERE " ^ scope ^ " AND m.type = 'assistant' AND p.type = 'tool' \
       UNION ALL \
       SELECT json_extract(c.value, '$.name'), \
       json_extract(c.value, '$.state.status'), \
       CASE WHEN json_extract(c.value, '$.time.completed') IS NULL \
       THEN NULL ELSE json_extract(c.value, '$.time.completed') \
       - coalesce(json_extract(c.value, '$.time.ran'), \
       json_extract(c.value, '$.time.created')) END \
       FROM session_message m \
       JOIN session_v2 s ON s.id = m.session_id, \
       json_each(m.data, '$.content') AS c \
       WHERE " ^ scope ^ " AND m.type = 'assistant' \
       AND json_array_length(m.data, '$.content') > 0 \
       AND json_extract(c.value, '$.type') = 'tool'"
    in
    match
      query store
        [
          "name";
          "COUNT(*)";
          "COUNT(*) FILTER (WHERE status = 'completed')";
          "COUNT(*) FILTER (WHERE status = 'error')";
          "COUNT(*) FILTER (WHERE status IS NULL OR status NOT IN \
           ('completed', 'error'))";
          "group_concat(duration)";
        ]
        ("FROM (" ^ calls ^ ") GROUP BY name")
    with
    | Ok rows ->
        Some
          (List.map
             (fun row ->
               let durations =
                 match List.nth_opt row 5 with
                 | Some (Some raw) ->
                     String.split_on_char ',' raw
                     |> List.filter_map float_of_string_opt
                 | _ -> []
               in
               {
                 tool_name =
                   (match List.nth_opt row 0 with
                    | Some (Some "") | Some None | None -> None
                    | Some (Some name) -> Some name);
                 tool_calls = int_of_float (stats_number row 1);
                 tool_succeeded = int_of_float (stats_number row 2);
                 tool_failed = int_of_float (stats_number row 3);
                 tool_unfinished = int_of_float (stats_number row 4);
                 tool_durations = durations;
               })
             rows)
    | Error _ -> None

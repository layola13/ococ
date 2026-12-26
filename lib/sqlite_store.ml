(* SQLite persistence for session/message/credential, mirroring
   opencode's opencode.db (packages/core/src/database/database.ts,
   session/sql.ts, credential/sql.ts, database/schema.gen.ts).

   Phase 175 deleted the sqlite fallback: there is no sqlite3
   child process any more (the historical backend was the system
   [sqlite3] CLI as a long-lived child).  Every domain operation
   dispatches to Duck_db via Duck_backend (enabled is always
   true); the raw SQL [exec]/[query] escape hatch reports the
   removed backend.  What remains sqlite-shaped here is file
   interoperation only: the native stock-import reader
   (Sqlite_file.with_tables, one-way read-only) and, in
   Sqlite_file, the duck->sqlite export writer (retained).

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
  mutable media_blob : bool;
  mutable blob_dir : string option;
  mutable in_transaction : bool;
  saved_messages :
    (string, (string, Message.t * int) Hashtbl.t) Hashtbl.t;
  (* Phase 47: per-session duck save stamp -- the duck
     value and per-table mutation stamp at the last
     successful save/load of this session, plus the
     physical [messages_rev] list and its length then.
     A later save whose history only prepends to that
     exact list, with the stamp unchanged, classifies
     just the prepended segment instead of re-listing
     and re-comparing the whole session (31ms of pure
     CPU per unchanged save at 10000 messages before).
     Any relevant duck write, reload, truncation or
     middle edit misses the stamp/shape check and takes
     the full classification path. *)
  saved_duck_stamp :
    ( string,
      Duck_db.db * int list * Message.t list * int )
    Hashtbl.t;
  (* Phase 129: set when a save_session classified storage
     failure (kind <> Other_error) refuses the save, so the
     phase-46 error exit does not persist the deferred
     session row over a corrupt segment (zero file writes
     on refusal; the journaled session row may still flush
     with a later successful persist). *)
  mutable duck_save_storage_failed : bool;
  (* Per-store identity for the duck backend's [:memory:] state
     (duck-db phase 6; Duck_backend is path-based to avoid a
     module cycle with this file). *)
  duck_token : unit ref;
}

(* projector session delete: repl.releaseSession per deleted
   session (parent and descendants). The cli registers the warm
   side (forget + host cache drop); persisted repl rows are
   deleted in remove_session below. *)
let repl_release_hook : (string -> unit) ref = ref (fun _ -> ())

(* Phase 175: no child process.  The raw SQL escape hatch
   below reports the removed backend; domain operations
   dispatch to Duck_db before ever reaching it. *)
let backend_removed_error =
  Sqlite_error
    ("sqlite backend removed: raw SQL exec/query is no longer \
      available; use duck (the default) -- " 
     ^ Duck_backend.removed_sqlite_guidance)

(* Full current schema, database/schema.gen.ts verbatim (33 tables
   + indexes); reference DDL since phase 175 (see below). *)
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

(* Phase 175: bootstrap_sql/restrict_to_owner deleted with
   the child process; [schema_sql] above stays as the
   canonical 33-table DDL reference the import/export
   interoperation is checked against. *)
let _schema_sql_reference = schema_sql

let mkdir_p dir =
  let rec go path =
    if path = "" || path = "." || Sys.file_exists path then ()
    else begin
      go (Filename.dirname path);
      (try
         Unix.mkdir path 0o755;
         (* phase 217: make the new directory entry itself
            durable, like a rename -- otherwise a power
            cut can lose the directory (and the duck file
            whose rename was fsynced inside it) *)
         (try
            let dfd =
              Unix.openfile (Filename.dirname path)
                [ Unix.O_RDONLY ] 0
            in
            Fun.protect
              ~finally:(fun () -> Unix.close dfd)
              (fun () -> Unix.fsync dfd)
          with Unix.Unix_error _ -> ())
       with Unix.Unix_error (Unix.EEXIST, _, _) -> ())
    end
  in
  go dir

let file_digest path =
  try Some (Digest.to_hex (Digest.file path)) with _ -> None

(* sqlite column affinity by the declared-type substring
   rules (phase 53): INT first, then CHAR/CLOB/TEXT,
   then BLOB (or no declared type), then REAL/FLOA/DOUB,
   else numeric.  Only the integer case changes the duck
   cell shape, matching the old pragma-based [is_int]
   (declared type containing INT). *)
type import_affinity =
  | Aff_integer
  | Aff_text
  | Aff_blob
  | Aff_real
  | Aff_numeric

let import_affinity declared =
  let upper = String.uppercase_ascii declared in
  let contains needle =
    let n = String.length upper and m = String.length needle in
    let rec go i =
      i + m <= n && (String.sub upper i m = needle || go (i + 1))
    in
    go 0
  in
  if contains "INT" then Aff_integer
  else if contains "CHAR" || contains "CLOB" || contains "TEXT"
  then Aff_text
  else if declared = "" || contains "BLOB" then Aff_blob
  else if contains "REAL" || contains "FLOA" || contains "DOUB"
  then Aff_real
  else Aff_numeric

(* One sqlite value -> duck cell under the column's
   declared-type affinity.  Integer columns: Int stays
   Int; a text/blob value that parses as an integer
   becomes Int, otherwise Text verbatim (the old
   CAST-AS-TEXT behaviour); a float renders "%.17g"
   Text.  Every other column: Text -- integers decimal,
   floats "%.17g" (bit-exact through [float_of_string]),
   text/blob bytes verbatim.  NULL stays NULL. *)
let import_cell affinity value =
  match value with
  | Sqlite_file.Null -> Duck_db.Null
  | Sqlite_file.Int i -> (
      match affinity with
      | Aff_integer -> Duck_db.Int i
      | Aff_text | Aff_blob | Aff_real | Aff_numeric ->
          Duck_db.Text (Int64.to_string i))
  | Sqlite_file.Float f ->
      Duck_db.Text (Printf.sprintf "%.17g" f)
  | Sqlite_file.Text s | Sqlite_file.Blob s -> (
      match affinity with
      | Aff_integer -> (
          match Int64.of_string_opt s with
          | Some n -> Duck_db.Int n
          | None -> Duck_db.Text s)
      | Aff_text | Aff_blob | Aff_real | Aff_numeric ->
          Duck_db.Text s)

let import_legacy_to_duck ~sqlite3:_ path duck_path =
  let before = (file_digest path, file_digest (path ^ "-wal")) in
  let duck = Duck_db.open_db () in
  let ( let* ) = Result.bind in
  let* () =
    Result.map_error
      (fun msg -> "duck import init: " ^ msg)
      (Result.map ignore (Duck_backend.init_tables duck))
  in
  let total = ref 0 in
  (* one image load for all 33 tables
     ([Sqlite_file.with_tables]); a file-level refusal is
     the outer Error, per-table refusals name the table *)
  let* () =
    match
      Sqlite_file.with_tables path (fun tables scan ->
          List.fold_left
            (fun acc table ->
              let* () = acc in
              match
                List.find_opt
                  (fun ti -> ti.Sqlite_file.ti_name = table)
                  tables
              with
              | None -> Ok ()
              | Some ti -> (
                  match Duck_db.table_columns duck table with
                  | None -> Ok ()
                  | Some columns ->
                      if ti.Sqlite_file.ti_virtual then
                        Error
                          ("duck import " ^ table
                           ^ ": virtual table (module "
                           ^ Option.value ti.ti_virtual_module
                               ~default:"unknown"
                           ^ ") not read")
                      else
                        let shared =
                          List.filter
                            (fun column ->
                              List.mem column ti.ti_columns)
                            columns
                        in
                        if shared = [] then Ok ()
                        else
                          let* rows =
                            Result.map_error
                              (fun msg ->
                                "duck import " ^ table ^ ": "
                                ^ msg)
                              (scan ti)
                          in
                          (* duck column -> (sqlite index,
                             affinity); a column the sqlite
                             schema lacks imports as NULL *)
                          let plan =
                            List.map
                              (fun column ->
                                match
                                  List.mapi
                                    (fun i c -> (c, i))
                                    ti.ti_columns
                                  |> List.assoc_opt column
                                with
                                | None -> None
                                | Some index ->
                                    let declared =
                                      Option.value
                                        (List.assoc_opt column
                                           ti.ti_column_types)
                                        ~default:""
                                    in
                                    Some
                                      ( index,
                                        import_affinity declared
                                      ))
                              columns
                          in
                          let cell_rows =
                            List.map
                              (fun (_rowid, values) ->
                                List.map
                                  (function
                                    | None -> Duck_db.Null
                                    | Some (index, affinity) -> (
                                        match
                                          List.nth_opt values
                                            index
                                        with
                                        | Some value ->
                                            import_cell affinity
                                              value
                                        | None -> Duck_db.Null))
                                  plan)
                              rows
                          in
                          total :=
                            !total + List.length cell_rows;
                          Result.map_error
                            (fun msg ->
                              "duck import " ^ table ^ ": "
                              ^ msg)
                            (Duck_db.import_rows duck table
                               cell_rows)))
            (Ok ()) full_tables)
    with
    | Error msg -> Error ("duck import: " ^ msg)
    | Ok result -> result
  in
  let after = (file_digest path, file_digest (path ^ "-wal")) in
  if before <> after then
    Error
      ("duck import aborted: sqlite file changed during read: "
       ^ path)
  else
    match Duck_db.save duck duck_path with
    | Ok () -> Ok !total
    | Error msg -> Error ("duck import save: " ^ msg)

(* Run the stock import when this open is the first duck start
   for [path]: duck enabled, file-backed, duck file absent,
   sqlite file present and non-empty. *)
let maybe_import_legacy ~sqlite3 path =
  if path = ":memory:" || path = "" then Ok ()
  else
    match Duck_backend.file_of path with
    | None -> Ok ()
    | Some duck_path ->
        if Sys.file_exists duck_path then Ok ()
        else if not (Sys.file_exists path) then Ok ()
        else if (Unix.stat path).Unix.st_size = 0 then Ok ()
        else
          match import_legacy_to_duck ~sqlite3 path duck_path with
          | Ok rows ->
              Printf.eprintf
                "duck-db: imported %d legacy rows from %s into %s \
                 (sqlite file unchanged and read-only; duck is \
                 the only backend since phase 175)\n%!"
                rows path duck_path;
              Ok ()
          | Error msg ->
              (* never leave a partial duck file behind *)
              (try Sys.remove duck_path with _ -> ());
              Error (Sqlite_error msg)

let open_store ?(sqlite3 = "sqlite3") ?(schema = true) path =
  ignore sqlite3;
  ignore schema;
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  (* Phase 175: OPENCODE_KV_BACKEND=sqlite is refused here
     too, not only at Cli startup, so library entry points
     cannot silently take a removed path. *)
  match Duck_backend.env_error () with
  | Some message -> Error (Sqlite_error message)
  | None ->
      (* stock import runs before anything touches the
         sqlite file; the sqlite file is never created or
         chmodded here.  Phase 189: under
         OPENCODE_DUCK_DAEMON the daemon owns the duck
         file, so the client must not import into it
         directly (split writer); a legacy file is the
         daemon operator's to import before serving. *)
      let* () =
        match Duck_client.socket () with
        | Some _ -> Ok ()
        | None -> maybe_import_legacy ~sqlite3 path
      in
      if path <> ":memory:" && path <> "" then
        mkdir_p (Filename.dirname path);
      Ok
        {
          path;
          media_blob = false;
          blob_dir = None;
          in_transaction = false;
          saved_messages = Hashtbl.create 16;
          saved_duck_stamp = Hashtbl.create 16;
          duck_save_storage_failed = false;
          duck_token = ref ();
        }

(* Global_paths.db already applies OPENCODE_DB / XDG rules. *)
let open_default ?sqlite3 () =
  open_store ?sqlite3 (Global_paths.current ()).Global_paths.db

let close _store = ()

(* Low-level escape hatch, phase 175: raw SQL has no engine
   left to run on; callers get an explicit removed-backend
   error instead of a spawned sqlite3.  Phase 177 deleted
   the last lib callers (session_search / migrations /
   v1_migration helper graphs) but keeps these stubs:
   phase27/175 guards and the main test set assert the
   removed-backend error semantics, so deleting them would
   change the observable API, not just dead code. *)
let exec _store _script = Error backend_removed_error

let query _store _columns _rest = Error backend_removed_error

let query_one store columns rest =
  let* rows = query store columns rest in
  Ok (match rows with row :: _ -> Some row | [] -> None)

(* Phase 184 thin-client helpers shared by the instruction
   and session_v2 families (Duck_client; whole-table
   row_list reads, composite writes computed inside a
   daemon transaction from the listed rows and applied as
   one batch of row_replace/row_put/row_delete_keys,
   classified errors passed through, no embedded
   fallback).  Unset/empty OPENCODE_DUCK_DAEMON keeps the
   embedded bodies byte for byte. *)
let daemon_cell_text row i =
  match List.nth_opt row i with
  | Some (Duck_db.Text v) -> Some v
  | _ -> None

let daemon_session_rows call =
  Result.map
    (List.filter (fun r -> List.length r = 37))
    (Duck_client.list_rows call "session_v2"
       Duck_db.session_v2_columns)

(* Phase 194: existence probes ride row_get. *)
let daemon_session_exists call id =
  Result.map Option.is_some
    (Duck_client.get_row call "session_v2"
       Duck_db.session_v2_columns [ ("id", Duck_db.Text id) ])

let daemon_apply call ops =
  Result.map (fun _ -> ()) (Duck_client.apply_ops call ops)

(* Phase 185: session child-table family row reads over
   the daemon (session_message / session_part /
   session_asset plus the blob_v2 / blob_ref_v2 second
   phase the message composites maintain). *)
let daemon_message_rows call =
  Duck_client.rows call "session_message"
    Duck_db.session_message_columns
    Duck_db.session_message_row_of_cells

let daemon_part_rows call =
  Duck_client.rows call "session_part" Duck_db.session_part_columns
    Duck_domain.session_part_row_of_cells

let daemon_asset_rows call =
  Duck_client.rows call "session_asset"
    Duck_db.session_asset_columns Duck_domain.session_asset_row_of_cells

let daemon_blob_v2_rows call =
  Duck_client.rows call "blob_v2" Duck_db.blob_v2_columns
    Duck_domain.blob_v2_row_of_cells

let daemon_blob_ref_v2_rows call =
  Duck_client.rows call "blob_ref_v2" Duck_db.blob_ref_v2_columns
    Duck_domain.blob_ref_v2_row_of_cells

let daemon_asset_list_session rows session_id =
  rows
  |> List.filter (fun r -> r.Duck_domain.sa_session_id = session_id)
  |> List.sort (fun a b ->
         match Int64.compare a.Duck_domain.sa_seq b.sa_seq with
         | 0 -> (
             match Int64.compare a.sa_position b.sa_position with
             | 0 -> String.compare a.sa_id b.sa_id
             | n -> n)
         | n -> n)

let exists store table id =
  if table = "project" then
    match Duck_client.socket () with
    | Some sock ->
        (* phase 186: daemon probe, same shape as session_v2 *)
        let call = Duck_client.call store.path sock in
        Ok
          (match
             Duck_client.get_row call "project"
               Duck_db.project_columns [ ("id", Duck_db.Text id) ]
           with
           | Ok existing -> existing <> None
           | Error e ->
               Printf.eprintf
                 "project duck daemon: exists failed: %s\n%!"
                 e.Duck_db.message;
               false)
    | None ->
        Ok
          (Duck_backend.with_duck table store.path store.duck_token
             (fun state ->
               state.broken = None
               &&
               match Duck_domain.project_get_classified state.duck id with
               | Ok row -> row <> None
               | Error e ->
                   Printf.eprintf
                     "project duck backend: exists failed: %s\n%!"
                     e.Duck_db.message;
                   false))
  else if table = "workspace" then
    match Duck_client.socket () with
    | Some sock ->
        (* phase 187: daemon probe, same shape as project *)
        let call = Duck_client.call store.path sock in
        Ok
          (match
             Duck_client.get_row call "workspace"
               Duck_db.workspace_columns [ ("id", Duck_db.Text id) ]
           with
           | Ok existing -> existing <> None
           | Error e ->
               Printf.eprintf
                 "workspace duck daemon: exists failed: %s\n%!"
                 e.Duck_db.message;
               false)
    | None ->
        Ok
          (Duck_backend.with_duck table store.path store.duck_token
             (fun state ->
               state.broken = None
               &&
               (* phase 133: classified probe, same shape as
                  the project branch above *)
               match Duck_domain.workspace_get_classified state.duck id with
               | Ok row -> row <> None
               | Error e ->
                   Printf.eprintf
                     "workspace duck backend: exists failed: %s\n%!"
                     e.Duck_db.message;
                   false))
  else if table = "session_v2" then
    match Duck_client.socket () with
    | Some sock ->
        (* phase 184: daemon probe; unreachable/wrong-db is
           an explicit stderr line and the historical false
           shape, never an embedded fallback read *)
        let call = Duck_client.call store.path sock in
        Ok
          (match daemon_session_exists call id with
           | Ok present -> present
           | Error e ->
               Printf.eprintf
                 "session_v2 duck daemon: exists failed: %s\n%!"
                 e.Duck_db.message;
               false)
    | None ->
    Ok
      (Duck_backend.with_duck "session_v2" store.path store.duck_token
         (fun state ->
           state.broken = None
           &&
           (* phase 114: classified probe; a corrupt
              session_v2 segment is not a silent "absent"
              (remove_session's present check rides on it) *)
           match
             Duck_domain.session_v2_exists_classified state.duck id
           with
           | Ok present -> present
           | Error e ->
               Printf.eprintf
                 "session_v2 duck backend: exists failed: %s\n%!"
                 e.Duck_db.message;
               false))
  else
    let* row =
      query_one store [ "1" ]
        ("FROM " ^ table ^ " WHERE id = " ^ sql_text id ^ " LIMIT 1")
    in
    Ok (Option.is_some row)

let now_ms () = Message.now_ms ()

(* Row-level instruction_entry/state/blob dispatch, inlined here:
   Instruction_store depends on this module, so calling it from
   here is a dependency cycle (exposed by the first OCaml 4.14.1
   full build; same shape as session_part/session_asset).
   Instruction_store remains the row-level dispatch point for
   other callers/tests; keep the two in sync.  Phase 111:
   both copies go through the classified twins (phases
   90/96), never the plain swallowing forms -- a corrupt
   entry table must not read as "no instructions" in the
   fork copy (it copied 0 and reported Ok), nor let upsert
   / state save / blob put insert a duplicate row.  Read
   shapes are kept, failures log to stderr; write shapes
   keep their result/unit form with the verbatim message.
   The composites below (instruction_values_save,
   instruction_fork_seed) preflight every table they touch
   so a refusal mutates nothing. *)

let instruction_with_duck db f =
  Duck_backend.with_duck "instruction" db.path
    db.duck_token f

(* read shapes are kept (option/list); a classified
   failure is no longer silent *)
let instruction_duck_read_classified db label f default =
  instruction_with_duck db (fun state ->
      if state.broken <> None then default
      else
        match f state.duck with
        | Ok v -> v
        | Error e ->
            Printf.eprintf
              "instruction duck backend: %s failed: %s\n%!" label
              e.Duck_db.message;
            default)

(* unit writes keep their historical dropped-message
   wording; a classified refusal persists nothing *)
let instruction_duck_unit_classified db label f =
  instruction_with_duck db (fun state ->
      if state.broken = None then
        match f state.duck with
        | Ok () -> Duck_backend.persist "instruction" state
        | Error e ->
            Printf.eprintf
              "instruction duck backend: %s dropped: %s\n%!" label
              e.Duck_db.message)

(* classified FK parent check: a corrupt parent table
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let instruction_fk_session_classified duck table id =
  match Duck_domain.session_v2_exists_classified duck id with
  | Ok true -> Ok ()
  | Ok false ->
      Duck_db.fk_error_classified table "session_id" "session_v2"
  | Error _ as e -> e

(* composites preflight every table they touch, so a
   refusal writes nothing and leaves no partial seed in
   memory for the next successful persist; a broken
   backend keeps the historical silent no-op of the
   unit writes below *)
let instruction_preflight_classified db label checks =
  instruction_with_duck db (fun state ->
      if state.broken <> None then true
      else
        let rec go = function
          | [] -> true
          | check :: rest -> (
              match check state.duck with
              | Ok _ -> go rest
              | Error e ->
                  Printf.eprintf
                    "instruction duck backend: %s refused: %s\n%!"
                    label e.Duck_db.message;
                  false)
        in
        go checks)

let instruction_entry_rows_embedded db session_id =
  Ok
    (instruction_duck_read_classified db "entries"
       (fun duck ->
         Duck_domain.instruction_entry_list_classified duck session_id)
       [])

let instruction_entry_put_row_embedded db session_id key value =
  let now = now_ms () in
  instruction_with_duck db (fun state ->
      if state.broken <> None then
        Error (Invalid "duck backend broken")
      else
        let row =
          { Duck_domain.ie_session_id = session_id; ie_key = key;
            ie_value = value; ie_removed = value = None;
            ie_created = now; ie_updated = now }
        in
        match
          Result.bind
            (instruction_fk_session_classified state.duck
               "instruction_entry" session_id)
            (fun () ->
              Duck_domain.instruction_entry_upsert_classified state.duck
                row)
        with
        | Ok () ->
            Duck_backend.persist "instruction" state;
            Ok ()
        | Error e -> Error (Invalid e.Duck_db.message))

let instruction_entries_copy_rows_embedded db ~parent_id ~child_id =
  let now = now_ms () in
  (* preflight the whole entry table: the keyed parent
     list can succeed via the index while another chunk
     is corrupt, and a partial copy must not report Ok *)
  instruction_duck_unit_classified db "fork copy" (fun duck ->
      Result.bind
        (Result.map ignore
           (Duck_domain.instruction_entry_all_classified duck))
        (fun () ->
          Result.bind
            (instruction_fk_session_classified duck
               "instruction_entry" child_id)
            (fun () ->
              Duck_domain.instruction_entry_copy_session_classified duck
                ~parent_id ~child_id ~now_ms:now)))

let instruction_state_get_row_embedded db session_id =
  instruction_duck_read_classified db "state_get"
    (fun duck ->
      Duck_domain.instruction_state_get_classified duck session_id)
    None

let instruction_state_save_current_row_embedded db session_id current =
  instruction_duck_unit_classified db "state save" (fun duck ->
      Result.bind
        (instruction_fk_session_classified duck "instruction_state"
           session_id)
        (fun () ->
          Duck_domain.instruction_state_save_current_classified duck
            session_id current))

let instruction_state_advance_row_embedded db session_id epoch_start =
  instruction_duck_unit_classified db "advance" (fun duck ->
      Duck_domain.instruction_state_advance_classified duck session_id
        epoch_start)

let instruction_state_insert_ignore_row_embedded db row =
  instruction_duck_unit_classified db "fork seed" (fun duck ->
      Result.bind
        (instruction_fk_session_classified duck "instruction_state"
           row.Duck_domain.is_session_id)
        (fun () ->
          Duck_domain.instruction_state_insert_ignore_classified duck
            row))

(* instruction_blob (phase 13): hash -> JSON value, value
   nullable.  [blob_get] returns the value; a missing row and a
   NULL value both read as None, as the sqlite caller treated
   them.  [blob_put] is INSERT OR REPLACE; an over-bound duck
   write is dropped with a stderr note (honest bound, same as
   state_save_current), never truncated. *)
let instruction_blob_get_row_embedded db hash =
  match
    instruction_duck_read_classified db "blob_get"
      (fun duck -> Duck_domain.instruction_blob_get_classified duck hash)
      None
  with
  | Some row -> row.Duck_domain.ib_value
  | None -> None

let instruction_blob_put_row_embedded db hash value =
  instruction_duck_unit_classified db "blob put" (fun duck ->
      Duck_domain.instruction_blob_put_classified duck
        { Duck_domain.ib_hash = hash; ib_value = value })

(* Phase 184: instruction family thin-client dispatch.
   Composite writes (entry upsert keeping time_created,
   fork copy insert-ignore, state save-current/advance)
   read the whole table inside a daemon transaction,
   compute client-side and apply one batch, matching the
   embedded lock hold; the FK session pre-check keeps the
   embedded message.  Read shapes keep option/list with a
   stderr line, unit writes keep the dropped shape, the
   entry put keeps its result shape; an unreachable or
   wrong-db daemon never falls back to the embedded
   file. *)
let instruction_daemon_entry_rows call =
  Result.map
    (List.filter_map Duck_domain.instruction_entry_row_of_cells)
    (Duck_client.list_rows call "instruction_entry"
       Duck_db.instruction_entry_columns)

let instruction_daemon_state_rows call =
  Result.map
    (List.filter_map Duck_domain.instruction_state_row_of_cells)
    (Duck_client.list_rows call "instruction_state"
       Duck_db.instruction_state_columns)

let instruction_daemon_blob_rows call =
  Result.map
    (List.filter_map Duck_domain.instruction_blob_row_of_cells)
    (Duck_client.list_rows call "instruction_blob"
       Duck_db.instruction_blob_columns)

(* Phase 194: single-row reads ride row_get. *)
let instruction_daemon_state_get call session_id =
  Duck_client.get call "instruction_state"
    Duck_db.instruction_state_columns
    [ ("session_id", Duck_db.Text session_id) ]
    Duck_domain.instruction_state_row_of_cells

let instruction_daemon_blob_get call hash =
  Duck_client.get call "instruction_blob"
    Duck_db.instruction_blob_columns
    [ ("hash", Duck_db.Text hash) ]
    Duck_domain.instruction_blob_row_of_cells

let instruction_daemon_fk_session call table id =
  let* present = daemon_session_exists call id in
  if present then Ok ()
  else Duck_db.fk_error_classified table "session_id" "session_v2"

let instruction_daemon_read db sock label f default =
  let call = Duck_client.call db.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf
        "instruction duck daemon: %s failed: %s\n%!" label
        e.Duck_db.message;
      default

let instruction_daemon_unit db sock label f =
  match Duck_client.with_txn db.path sock f with
  | Ok () -> ()
  | Error e ->
      Printf.eprintf
        "instruction duck daemon: %s dropped: %s\n%!" label
        e.Duck_db.message

let instruction_entry_rows db session_id =
  match Duck_client.socket () with
  | None -> instruction_entry_rows_embedded db session_id
  | Some sock ->
      Ok
        (instruction_daemon_read db sock "entries"
           (fun call ->
             Result.map
               (List.filter
                  (fun (r : Duck_domain.instruction_entry_row) ->
                    r.ie_session_id = session_id))
               (instruction_daemon_entry_rows call))
           [])

let instruction_entry_put_row db session_id key value =
  match Duck_client.socket () with
  | None -> instruction_entry_put_row_embedded db session_id key value
  | Some sock ->
      let now = now_ms () in
      let row =
        { Duck_domain.ie_session_id = session_id; ie_key = key;
          ie_value = value; ie_removed = value = None;
          ie_created = now; ie_updated = now }
      in
      (match
         Duck_client.with_txn db.path sock (fun call ->
             let* () =
               instruction_daemon_fk_session call
                 "instruction_entry" session_id
             in
             let* old =
               Duck_client.get call "instruction_entry"
                 Duck_db.instruction_entry_columns
                 [ ("session_id", Duck_db.Text session_id);
                   ("key", Duck_db.Text key) ]
                 Duck_domain.instruction_entry_row_of_cells
             in
             let row =
               match old with
               | Some old ->
                   { row with Duck_domain.ie_created = old.ie_created }
               | None -> row
             in
             daemon_apply call
               [ Duck_client.replace_op "instruction_entry"
                   [ "session_id"; "key" ]
                   (Duck_domain.instruction_entry_cells row) ])
       with
       | Ok () -> Ok ()
       | Error e ->
           if e.Duck_db.kind <> Duck_db.Other_error then
             Printf.eprintf
               "instruction duck daemon: entry put failed: %s\n%!"
               e.Duck_db.message;
           Error (Invalid e.Duck_db.message))

let instruction_entries_copy_ops rows ~parent_id ~child_id ~now_ms =
  let child_keys =
    List.filter_map
      (fun (r : Duck_domain.instruction_entry_row) ->
        if r.ie_session_id = child_id then Some r.ie_key else None)
      rows
  in
  rows
  |> List.filter (fun (r : Duck_domain.instruction_entry_row) ->
         r.ie_session_id = parent_id
         && not (List.mem r.ie_key child_keys))
  |> List.map (fun (r : Duck_domain.instruction_entry_row) ->
         Duck_client.put_op "instruction_entry"
           (Duck_domain.instruction_entry_cells
              { r with
                Duck_domain.ie_session_id = child_id;
                ie_created = now_ms; ie_updated = now_ms }))

let instruction_entries_copy_rows db ~parent_id ~child_id =
  match Duck_client.socket () with
  | None ->
      instruction_entries_copy_rows_embedded db ~parent_id ~child_id
  | Some sock ->
      let now = now_ms () in
      instruction_daemon_unit db sock "fork copy" (fun call ->
          let* rows = instruction_daemon_entry_rows call in
          let* () =
            instruction_daemon_fk_session call "instruction_entry"
              child_id
          in
          daemon_apply call
            (instruction_entries_copy_ops rows ~parent_id ~child_id
               ~now_ms:now))

let instruction_state_get_row db session_id =
  match Duck_client.socket () with
  | None -> instruction_state_get_row_embedded db session_id
  | Some sock ->
      instruction_daemon_read db sock "state_get"
        (fun call ->
          Duck_client.get call "instruction_state"
            Duck_db.instruction_state_columns
            [ ("session_id", Duck_db.Text session_id) ]
            Duck_domain.instruction_state_row_of_cells)
        None

let instruction_state_save_current_op old session_id current =
  let row =
    match old with
    | Some old -> { old with Duck_domain.is_current = current }
    | None ->
        { Duck_domain.is_session_id = session_id; is_epoch_start = 0;
          is_through_seq = 0; is_initial = current;
          is_current = current }
  in
  Duck_client.replace_op "instruction_state" [ "session_id" ]
    (Duck_domain.instruction_state_cells row)

let instruction_state_save_current_row db session_id current =
  match Duck_client.socket () with
  | None ->
      instruction_state_save_current_row_embedded db session_id
        current
  | Some sock ->
      instruction_daemon_unit db sock "state save" (fun call ->
          let* () =
            instruction_daemon_fk_session call "instruction_state"
              session_id
          in
          let* old =
            instruction_daemon_state_get call session_id
          in
          daemon_apply call
            [ instruction_state_save_current_op old session_id
                current ])

let instruction_state_advance_row db session_id epoch_start =
  match Duck_client.socket () with
  | None ->
      instruction_state_advance_row_embedded db session_id
        epoch_start
  | Some sock ->
      instruction_daemon_unit db sock "advance" (fun call ->
          let* old =
            instruction_daemon_state_get call session_id
          in
          match old with
          | None -> Ok ()
          | Some r ->
              daemon_apply call
                [ Duck_client.replace_op "instruction_state"
                    [ "session_id" ]
                    (Duck_domain.instruction_state_cells
                       { r with
                         Duck_domain.is_epoch_start = epoch_start;
                         is_through_seq = epoch_start;
                         is_initial = r.is_current }) ])

let instruction_state_insert_ignore_row db row =
  match Duck_client.socket () with
  | None -> instruction_state_insert_ignore_row_embedded db row
  | Some sock ->
      instruction_daemon_unit db sock "fork seed" (fun call ->
          let* () =
            instruction_daemon_fk_session call "instruction_state"
              row.Duck_domain.is_session_id
          in
          let* existing =
            instruction_daemon_state_get call
              row.Duck_domain.is_session_id
          in
          if existing <> None then Ok ()
          else
            daemon_apply call
              [ Duck_client.put_op "instruction_state"
                  (Duck_domain.instruction_state_cells row) ])

let instruction_blob_get_row db hash =
  match Duck_client.socket () with
  | None -> instruction_blob_get_row_embedded db hash
  | Some sock ->
      (match
         instruction_daemon_read db sock "blob_get"
           (fun call -> instruction_daemon_blob_get call hash)
           None
       with
       | Some row -> row.Duck_domain.ib_value
       | None -> None)

let instruction_blob_put_row db hash value =
  match Duck_client.socket () with
  | None -> instruction_blob_put_row_embedded db hash value
  | Some sock ->
      instruction_daemon_unit db sock "blob put" (fun call ->
          let* _ = instruction_daemon_blob_get call hash in
          daemon_apply call
            [ Duck_client.replace_op "instruction_blob" [ "hash" ]
                (Duck_domain.instruction_blob_cells
                   { Duck_domain.ib_hash = hash; ib_value = value }) ])

(* instruction-entry.ts: per-session instructions state rows
   (key -> stored value JSON text, removed flag). The codemode
   catalog delta reads/writes its core/codemode row here so a
   resumed session diffs against what the model was shown. *)
let instruction_entries store session_id =
  let* rows = instruction_entry_rows store session_id in
  Ok
    (List.filter_map
       (fun (r : Duck_domain.instruction_entry_row) ->
         match r.ie_value with
         | Some value when not r.ie_removed && value <> "" -> (
             match Json.parse value with
             | Ok json -> Some (r.ie_key, json)
             | Error _ -> None)
         | _ -> None)
       rows)

let instruction_entry_put store session_id key value =
  instruction_entry_put_row store session_id key
    (Option.map Json.to_string value)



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
let release_blob_files_embedded store hashes =
  (* phase 19: the reference check reads duck blob_v2 rows;
     check + unlink under the duck lock so a concurrent duck
     write cannot resurrect the row between them *)
  Duck_backend.with_duck "blob_v2" store.path store.duck_token
    (fun state ->
      if state.broken = None then
        List.iter
          (fun hash ->
            if Session_blob.is_hash hash then
              (* phase 109: classified check -- an unreadable
                 hash index is not "no row names this hash";
                 only a classified [Ok false] unlinks *)
              match
                Duck_domain.blob_v2_hash_exists_classified state.duck
                  hash
              with
              | Ok false ->
                  let path =
                    Filename.concat (blob_dir_of store) hash
                  in
                  (try Unix.chmod path 0o600 with _ -> ());
                  (try Sys.remove path with _ -> ())
              | Ok true -> ()
              | Error e ->
                  Printf.eprintf
                    "blob_v2 duck backend: release check                        failed, file kept: %s\n%!"
                    e.Duck_db.message)
          hashes)

(* Phase 185: daemon release check -- unlink only when
   the daemon catalog no longer names the hash; an
   unreachable/wrong-db daemon keeps every file. *)
let release_blob_files store hashes =
  match Duck_client.socket () with
  | None -> release_blob_files_embedded store hashes
  | Some sock ->
      if hashes <> [] then begin
        let call = Duck_client.call store.path sock in
        match daemon_blob_v2_rows call with
        | Error e ->
            Printf.eprintf
              "blob_v2 duck daemon: release check failed, file \
               kept: %s\n%!"
              e.Duck_db.message
        | Ok rows ->
            List.iter
              (fun hash ->
                if
                  Session_blob.is_hash hash
                  && not
                       (List.exists
                          (fun (b : Duck_domain.blob_v2_row) ->
                            b.bv2_hash = hash)
                          rows)
                then begin
                  let path =
                    Filename.concat (blob_dir_of store) hash
                  in
                  (try Unix.chmod path 0o600 with _ -> ());
                  (try Sys.remove path with _ -> ())
                end)
              hashes
      end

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

(* project/sql.ts upsertProject: insert with sandboxes [], on conflict
   update vcs only.  Duck-db phase 10: with [--db duck] the row
   lives in the shared duck file (same conflict semantics);
   FK referrers' ON DELETE CASCADE is not enforced duck-side.
   Explicit sqlite SQL unchanged.  Phase 113: the duck calls
   below go through the classified twins (phase 99) -- a
   corrupt project segment refuses the upsert instead of
   blind-inserting a duplicate id, and a failed get logs to
   stderr instead of silently reading as absent. *)
let upsert_project_embedded store ~id ~worktree ?vcs ?name () =
  let now = now_ms () in
  Duck_backend.with_duck "project" store.path store.duck_token
    (fun state ->
      if state.broken <> None then
        Error (Sqlite_error "project duck backend broken")
      else
        match
          Duck_domain.project_upsert_classified state.duck ~id
            ~worktree ~vcs ~name ~now_ms:now
        with
        | Ok () ->
            Duck_backend.persist "project" state;
            Ok ()
        | Error e -> Error (Sqlite_error e.Duck_db.message))

let get_project_embedded store id =
  Ok
    (Duck_backend.with_duck "project" store.path store.duck_token
       (fun state ->
         if state.broken <> None then None
         else
           match Duck_domain.project_get_classified state.duck id with
           | Ok (Some r) ->
               Some
                 { project_id = r.Duck_domain.pr_id;
                   worktree = r.pr_worktree; vcs = r.pr_vcs;
                   name = r.pr_name }
           | Ok None -> None
           | Error e ->
               Printf.eprintf
                 "project duck backend: get failed: %s\n%!"
                 e.Duck_db.message;
               None))

(* Phase 186: project thin-client dispatch.  Upsert
   conflict semantics mirror project_upsert_classified
   (vcs + time_updated only); get keeps the Ok/option
   shape with a stderr line on daemon failure. *)
let daemon_project_rows call =
  Duck_client.rows call "project" Duck_db.project_columns
    Duck_domain.project_row_of_cells

let upsert_project store ~id ~worktree ?vcs ?name () =
  match Duck_client.socket () with
  | None -> upsert_project_embedded store ~id ~worktree ?vcs ?name ()
  | Some sock -> (
      let now = now_ms () in
      match
        Duck_client.with_txn store.path sock (fun call ->
            let* () =
              Duck_db.check_cells_classified
                [ Duck_db.Text id; Duck_db.Text worktree;
                  (match vcs with
                   | Some v -> Duck_db.Text v
                   | None -> Duck_db.Null);
                  (match name with
                   | Some v -> Duck_db.Text v
                   | None -> Duck_db.Null) ]
            in
            let* old =
              Duck_client.get call "project"
                Duck_db.project_columns
                [ ("id", Duck_db.Text id) ]
                Duck_domain.project_row_of_cells
            in
            let row =
              match old with
              | Some old ->
                  { old with pr_vcs = vcs; pr_updated = now }
              | None ->
                  { Duck_domain.pr_id = id; pr_worktree = worktree;
                    pr_vcs = vcs; pr_name = name;
                    pr_icon_url = None;
                    pr_icon_url_override = None;
                    pr_icon_color = None; pr_created = now;
                    pr_updated = now; pr_initialized = None;
                    pr_active = now; pr_archived = None;
                    pr_sandboxes = "[]"; pr_commands = None }
            in
            Duck_client.apply call
              [ Duck_client.replace_op "project" [ "id" ]
                  (Duck_domain.project_cells row) ])
      with
      | Ok () -> Ok ()
      | Error e -> Error (Sqlite_error e.Duck_db.message))

let get_project store id =
  match Duck_client.socket () with
  | None -> get_project_embedded store id
  | Some sock ->
      let call = Duck_client.call store.path sock in
      Ok
        (match
           Duck_client.get call "project" Duck_db.project_columns
             [ ("id", Duck_db.Text id) ]
             Duck_domain.project_row_of_cells
         with
         | Ok old -> (
             match old with
             | Some r ->
                 Some
                   { project_id = r.Duck_domain.pr_id;
                     worktree = r.pr_worktree; vcs = r.pr_vcs;
                     name = r.pr_name }
             | None -> None)
         | Error e ->
             Printf.eprintf
               "project duck daemon: get failed: %s\n%!"
               e.Duck_db.message;
             None)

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

let put_session_sqlite store ?location (session : Session.t) =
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

(* --- session_v2 duck dispatch (duck-db phase 8) ---

   With [--db duck], session_v2 rows (37 columns, hence the
   column bound widened to 40) live in the shared duck file
   alongside session_message; put/get/list/children/create/
   remove and the append_message time_updated touch dispatch
   here.  FK to project is not enforced on the duck side and
   session_search FTS triggers never see duck rows; direct SQL
   readers of session_v2 (stats, environment-ready, fork/asset
   joins) still read sqlite and miss duck sessions.  Default
   sqlite path is unchanged. *)

let duck_with_v2 (store : t) f =
  Duck_backend.with_duck "session_v2" store.path store.duck_token f

(* phase 119: classified twins throughout the session_v2
   family; a corrupt segment is an Error (or the historical
   plain-shape default) plus a stderr line, never a silent
   Ok None / Ok [] / Ok false. *)
let session_v2_read_error label (e : Duck_db.classified_error) =
  Printf.eprintf "session_v2 duck backend: %s failed: %s\n%!" label
    e.Duck_db.message;
  Error (Sqlite_error e.Duck_db.message)

(* caller-shape refusals (FK, column count) keep their
   historical silent Error; only classified storage
   failures (corrupt/io/...) report to stderr *)
let session_v2_write_error label (e : Duck_db.classified_error) =
  if e.Duck_db.kind <> Duck_db.Other_error then
    Printf.eprintf "session_v2 duck backend: %s failed: %s\n%!" label
      e.Duck_db.message;
  Error (Invalid e.Duck_db.message)

(* classified FK parent check: a corrupt project table
   reports its corruption, a truly missing project keeps
   the historical FK message verbatim *)
let session_v2_fk_project_classified duck id =
  match Duck_domain.project_get_classified duck id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "session_v2" "project_id" "project"
  | Error _ as e -> e

let cell_text_opt = function
  | None -> Duck_db.Null
  | Some v -> Duck_db.Text v

let cell_int64_opt = function
  | None -> Duck_db.Null
  | Some v -> Duck_db.Int v

(* Cell form of [session_sets]. *)
let session_cells ?location (session : Session.t) =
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
  let location_sets =
    if location = None && session.Session.projectID = Session.global_project_id
    then []
    else
      [
        ("project_id", Duck_db.Text project_id);
        ("workspace_id", cell_text_opt workspace_id);
        ("directory", Duck_db.Text directory);
        ("path", cell_text_opt path);
      ]
  in
  location_sets
  @ [
    ("parent_id", cell_text_opt session.Session.parentID);
    ( "fork_session_id",
      cell_text_opt
        (Option.map (fun f -> f.Session.sessionID) session.Session.fork) );
    ( "fork_boundary",
      cell_text_opt
        (Option.map
           (fun fork ->
             Json.to_string
               (Json.Object
                  [
                    ("type", Json.String fork.Session.boundary_type);
                    ( "messageID",
                      Json.String fork.Session.boundary_messageID );
                  ]))
           session.Session.fork) );
    ("title", cell_text_opt session.Session.title);
    ( "metadata",
      cell_text_opt
        (Option.map
           (fun fields -> Json.to_string (Json.Object fields))
           session.Session.metadata) );
    ("cost", Duck_db.Text (Printf.sprintf "%g" session.Session.cost));
    ("tokens_input", Duck_db.Int (Int64.of_int session.Session.tokens.input));
    ( "tokens_output",
      Duck_db.Int (Int64.of_int session.Session.tokens.output) );
    ( "tokens_reasoning",
      Duck_db.Int (Int64.of_int session.Session.tokens.reasoning) );
    ( "tokens_cache_read",
      Duck_db.Int (Int64.of_int session.Session.tokens.cache_read) );
    ( "tokens_cache_write",
      Duck_db.Int (Int64.of_int session.Session.tokens.cache_write) );
    ( "revert",
      cell_text_opt
        (Option.map
           (fun r -> Json.to_string (Session.revert_json r))
           session.Session.revert) );
    ( "permission",
      cell_text_opt (Option.map Json.to_string session.Session.permissions) );
    ("agent", cell_text_opt session.Session.agent);
    ( "model",
      cell_text_opt
        (Option.map
           (fun model ->
             Message_json.json_to_string
               (Message_json.model_ref_to_json model))
           session.Session.model) );
    ("time_updated", Duck_db.Int session.Session.time_updated);
    ("time_busy", cell_int64_opt session.Session.time_busy);
    ("time_idle", cell_int64_opt session.Session.time_idle);
    ("time_viewed", cell_int64_opt session.Session.time_viewed);
    ("idle_outcome", cell_text_opt session.Session.outcome);
    ("time_archived", cell_int64_opt session.Session.time_archived);
  ]

let session_row_apply row sets =
  List.mapi
    (fun i column ->
      match List.assoc_opt column sets with
      | Some cell -> cell
      | None -> List.nth row i)
    Duck_db.session_v2_columns

(* Phase 46: [persist:false] defers the fsync to the caller's
   own persist, so [save_session] journals the session row and
   the message batch into one frame / one fsync instead of two
   (and a torn tail then drops both, never a session row whose
   messages never landed).  Standalone [put_session] persists
   immediately, as before. *)
(* The 37-cell row a put lands: existing row as base (or a
   fresh NULL row for an insert, which requires a
   location), session_cells over it.  Shared by the
   embedded put and the phase-184 daemon put. *)
let session_put_row existing ?location (session : Session.t) =
  match (existing, location) with
  | None, None ->
      Error
        (Invalid
           "session_location is required to insert a new session row \
            (project_id, directory, slug, version are NOT NULL)")
  | _ ->
      let base =
        match existing with
        | Some row -> row
        | None ->
            List.mapi
              (fun i _ ->
                if i = 36 then Duck_db.Int 0L else Duck_db.Null)
              Duck_db.session_v2_columns
      in
      let extra =
        match location with
        | None -> []
        | Some loc ->
            [ ("slug", Duck_db.Text loc.slug);
              ("version", Duck_db.Text loc.version) ]
      in
      let insert_sets =
        match existing with
        | Some _ -> []
        | None ->
            [ ("id", Duck_db.Text session.Session.id);
              ("time_created", Duck_db.Int session.Session.time_created) ]
      in
      Ok
        (session_row_apply base
           (session_cells ?location session @ extra @ insert_sets))

let put_session_duck_gen ~persist store ?location (session : Session.t) =
  duck_with_v2 store (fun state ->
      if state.broken <> None then Error (Invalid "duck backend broken")
      else
        match
          Duck_domain.session_v2_get_classified state.duck session.Session.id
        with
        | Error e -> session_v2_write_error "get" e
        | Ok existing -> (
            match session_put_row existing ?location session with
            | Error _ as e -> e
            | Ok row ->
            (* FK parent check (phase 20): a new session, or a
               location move, needs its project row, as sqlite
               foreign_keys=ON requires *)
            let fk =
              match location with
              | Some loc ->
                  session_v2_fk_project_classified state.duck
                    loc.project_id
              | None -> Ok ()
            in
            match
              Result.bind fk (fun () ->
                  Duck_domain.session_v2_upsert_classified state.duck row)
            with
            | Ok () ->
                if persist then Duck_backend.persist "session_v2" state;
                Ok session
            | Error e -> session_v2_write_error "put" e))

let put_session_duck store ?location session =
  put_session_duck_gen ~persist:true store ?location session

(* Phase 184: session_v2 body thin-client dispatch.  The
   put reads the existing row and the FK project parent
   inside a daemon transaction, computes the same
   37-cell row client-side and applies one row_replace
   (parent key unchanged, so no FK cascade; a changed
   project_id cell is FK-checked daemon-side with the
   embedded message).  [put_session_duck_gen ~persist:false]
   stays embedded: save_session journals the session row
   with its message batch in one embedded persist, and
   the message family is not rewired this phase. *)
let session_daemon_write_error label (e : Duck_db.classified_error) =
  if e.Duck_db.kind <> Duck_db.Other_error then
    Printf.eprintf "session_v2 duck daemon: %s failed: %s\n%!" label
      e.Duck_db.message;
  Error (Invalid e.Duck_db.message)

let session_daemon_fk_project call id =
  Duck_client.fk call ~table:"session_v2" ~column:"project_id"
    ~parent:"project" ~parent_columns:Duck_db.project_columns id

let put_session_daemon (store : t) sock ?location (session : Session.t) =
  match
    Duck_client.with_txn store.path sock (fun call ->
        let* existing_row =
          Duck_client.get_row call "session_v2"
            Duck_db.session_v2_columns
            [ ("id", Duck_db.Text session.Session.id) ]
        in
        let existing =
          match existing_row with
          | Some r when List.length r = 37 -> Some r
          | _ -> None
        in
        match session_put_row existing ?location session with
        | Error (Invalid msg) ->
            Error (Duck_db.classified Duck_db.Other_error msg)
        | Error e ->
            Error
              (Duck_db.classified Duck_db.Other_error
                 (error_to_string e))
        | Ok row ->
            let* () =
              match location with
              | Some loc ->
                  session_daemon_fk_project call loc.project_id
              | None -> Ok ()
            in
            daemon_apply call
              [ Duck_client.replace_op "session_v2" [ "id" ] row ])
  with
  | Ok () -> Ok session
  | Error e -> session_daemon_write_error "put" e

let put_session store ?location (session : Session.t) =
  match Duck_client.socket () with
  | None -> put_session_duck store ?location session
  | Some sock -> put_session_daemon store sock ?location session

(* UPDATE time_updated WHERE id; false when no such row.
   The append_message internal touch stays embedded with
   its message batch (message family not rewired). *)
let touch_session store session_id =
  match Duck_client.socket () with
  | None ->
      duck_with_v2 store (fun state ->
          if state.broken <> None then
            Error (Invalid "duck backend broken")
          else
            match
              Duck_domain.session_v2_touch_classified state.duck
                session_id (now_ms ())
            with
            | Ok touched ->
                if touched then
                  Duck_backend.persist "session_v2" state;
                Ok touched
            | Error e -> session_v2_write_error "touch" e)
  | Some sock -> (
      match
        Duck_client.with_txn store.path sock (fun call ->
            let* rows = daemon_session_rows call in
            match
              List.find_opt
                (fun r -> daemon_cell_text r 0 = Some session_id)
                rows
            with
            | None -> Ok false
            | Some row ->
                let cells =
                  List.mapi
                    (fun i c ->
                      if i = 28 then Duck_db.Int (now_ms ()) else c)
                    row
                in
                let* () =
                  daemon_apply call
                    [ Duck_client.replace_op "session_v2" [ "id" ]
                        cells ]
                in
                Ok true)
      with
      | Ok touched -> Ok touched
      | Error e -> session_daemon_write_error "touch" e)

(* --- message -------------------------------------------------------------- *)

(* Stored data: encoded message without id/type (columns carry them);
   assistant content moves to session_part rows, envelope keeps
   content: [] exactly like the original projector. *)
let message_data_sql message =
  match Message_json.to_json message with
  | Message.Object fields ->
      let fields =
        List.filter (fun (name, _) -> name <> "id" && name <> "type") fields
      in
      let fields, parts =
        match message with
        | Message.Assistant m when m.content <> [] ->
            ( List.map
                (fun (name, value) ->
                  if name = "content" then (name, Message.Array [])
                  else (name, value))
                fields,
              m.content )
        | _ -> (fields, [])
      in
      (Message_json.json_to_string (Message.Object fields), parts)
  | _ -> assert false

let part_insert_sql session_id message_id ordinal part time_created time_updated
    =
  let call_id =
    match part with Message.Tool t -> Some t.id | _ -> None
  in
  "INSERT INTO session_part (message_id, session_id, ordinal, type, \
   call_id, time_created, time_updated, data) VALUES ("
  ^ String.concat ", "
      [
        sql_text message_id;
        sql_text session_id;
        sql_int ordinal;
        sql_text (Message.assistant_content_type part);
        sql_text_opt call_id;
        sql_int64 time_created;
        sql_int64 time_updated;
        sql_text
          (Message_json.json_to_string
             (Message_json.assistant_content_to_json part));
      ]
  ^ ");"

let message_insert_sql session_id seq message =
  let data, parts = message_data_sql message in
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


(* duck-db phase 14: session_asset duck rows -> asset_row.
   The revert-seq hiding in the sqlite list query joins
   session_v2/session_message in sqlite and cannot see duck
   rows, so the duck list path returns every duck asset row
   for the session (known gap, docs/DUCK-DB.md). *)
let asset_row_of_duck (r : Duck_domain.session_asset_row) =
  let int_opt = Option.map Int64.to_int in
  { asset_id = r.sa_id; asset_session_id = r.sa_session_id;
    asset_message_id = r.sa_message_id;
    asset_seq = Int64.to_int r.sa_seq;
    asset_position = Int64.to_int r.sa_position;
    asset_call_id = r.sa_call_id; asset_source = r.sa_source;
    asset_type = r.sa_type; asset_mime = r.sa_mime;
    asset_name = r.sa_name; asset_key = r.sa_key;
    asset_blob_id = r.sa_blob_id; asset_path = r.sa_path;
    asset_environment_id = r.sa_environment_id;
    asset_bytes = int_opt r.sa_bytes;
    asset_width = int_opt r.sa_width;
    asset_height = int_opt r.sa_height;
    asset_duration_ms = int_opt r.sa_duration_ms;
    asset_text = r.sa_text; asset_time_created = r.sa_created;
    asset_time_updated = r.sa_updated }

(* phase 128: classified twin on the catch_up sync
   family and its inline asset read face; a corrupt
   session_asset segment is an Error plus a stderr
   line, never a silent Ok [] / empty diff.  The plain
   wrapper keeps the historical list shape (broken
   backend included) for shape-bound callers. *)
let duck_session_assets_classified_embedded (store : t) session_id =
  Duck_backend.with_duck "session_asset" store.path
    store.duck_token (fun state ->
      if state.broken <> None then Ok []
      else
        match
          Duck_domain.session_asset_list_session_classified state.duck
            session_id
        with
        | Ok rows -> Ok (List.map asset_row_of_duck rows)
        | Error e ->
            Printf.eprintf
              "session_asset duck backend: list_session_assets \
               failed: %s\n%!"
              e.Duck_db.message;
            Error (Sqlite_error e.Duck_db.message))

(* Phase 185: daemon asset read face; unreachable/wrong-db
   is the classified Error shape with a stderr line, no
   embedded fallback (all_session_assets keeps []). *)
let duck_session_assets_classified (store : t) session_id =
  match Duck_client.socket () with
  | None -> duck_session_assets_classified_embedded store session_id
  | Some sock ->
      let call = Duck_client.call store.path sock in
      (match daemon_asset_rows call with
       | Ok rows ->
           Ok
             (List.map asset_row_of_duck
                (daemon_asset_list_session rows session_id))
       | Error e ->
           Printf.eprintf
             "session_asset duck daemon: \
              list_session_assets failed: %s\n%!"
             e.Duck_db.message;
           Error (Sqlite_error e.Duck_db.message))

let duck_session_assets (store : t) session_id =
  match duck_session_assets_classified store session_id with
  | Ok rows -> rows
  | Error _ -> []

let list_session_assets_embedded (store : t) session_id =
  (* phase 19: revert-seq hiding on duck rows too (the sqlite
     join below): a staged revert hides its message and
     everything after it *)
  Duck_backend.with_duck "session_asset" store.path
    store.duck_token (fun state ->
      if state.broken <> None then Ok []
      else
        let revert_seq =
          match
            Duck_domain.session_v2_get_classified state.duck session_id
          with
          | Error e ->
              Printf.eprintf
                "session_v2 duck backend: get failed: %s\n%!"
                e.Duck_db.message;
              Ok None
          | Ok (Some cells) -> (
              match List.nth_opt cells 23 with
              | Some (Duck_db.Text revert) -> (
                  match Json.parse revert with
                  | Ok (Json.Object fields) -> (
                      match List.assoc_opt "messageID" fields with
                      | Some (Json.String message_id) -> (
                          (* phase 128: classified probe; a
                             corrupt message segment must not
                             silently un-hide reverted assets *)
                          match
                            Duck_domain.session_message_get_classified
                              state.duck message_id
                          with
                          | Error e ->
                              Printf.eprintf
                                "session_message duck backend: \
                                 list_session_assets failed: %s\n%!"
                                e.Duck_db.message;
                              Error (Sqlite_error e.Duck_db.message)
                          | Ok (Some r)
                            when r.Duck_db.sm_session_id = session_id ->
                              Ok (Some r.Duck_db.sm_seq)
                          | Ok _ -> Ok None)
                      | _ -> Ok None)
                  | _ -> Ok None)
              | _ -> Ok None)
          | Ok None -> Ok None
        in
        match revert_seq with
        | Error _ as error -> error
        | Ok revert_seq -> (
            match
              Duck_domain.session_asset_list_session_classified
                state.duck session_id
            with
            | Error e ->
                Printf.eprintf
                  "session_asset duck backend: \
                   list_session_assets failed: %s\n%!"
                  e.Duck_db.message;
                Error (Sqlite_error e.Duck_db.message)
            | Ok rows ->
                Ok
                  (rows
                  |> List.filter
                       (fun (r : Duck_domain.session_asset_row) ->
                         match revert_seq with
                         | None -> true
                         | Some seq ->
                             r.sa_seq < Int64.of_int seq)
                  |> List.map asset_row_of_duck)))

(* Phase 185: daemon list_session_assets, revert-seq
   hiding computed from daemon session_v2/session_message
   rows; same Error/stderr shapes as embedded. *)
let list_session_assets (store : t) session_id =
  match Duck_client.socket () with
  | None -> list_session_assets_embedded store session_id
  | Some sock ->
      let call = Duck_client.call store.path sock in
      let revert_seq =
        match daemon_session_rows call with
        | Error e ->
            Printf.eprintf
              "session_v2 duck daemon: get failed: %s\n%!"
              e.Duck_db.message;
            Ok None
        | Ok rows -> (
            match
              List.find_opt
                (fun r -> daemon_cell_text r 0 = Some session_id)
                rows
            with
            | Some cells -> (
                match daemon_cell_text cells 23 with
                | Some revert -> (
                    match Json.parse revert with
                    | Ok (Json.Object fields) -> (
                        match List.assoc_opt "messageID" fields with
                        | Some (Json.String message_id) -> (
                            match daemon_message_rows call with
                            | Error e ->
                                Printf.eprintf
                                  "session_message duck daemon: \
                                   list_session_assets failed: \
                                   %s\n%!"
                                  e.Duck_db.message;
                                Error
                                  (Sqlite_error e.Duck_db.message)
                            | Ok messages -> (
                                match
                                  List.find_opt
                                    (fun r ->
                                      r.Duck_db.sm_id = message_id)
                                    messages
                                with
                                | Some r
                                  when r.sm_session_id = session_id
                                  ->
                                    Ok (Some r.sm_seq)
                                | _ -> Ok None))
                        | _ -> Ok None)
                    | _ -> Ok None)
                | None -> Ok None)
            | None -> Ok None)
      in
      (match revert_seq with
       | Error _ as error -> error
       | Ok revert_seq -> (
           match daemon_asset_rows call with
           | Error e ->
               Printf.eprintf
                 "session_asset duck daemon: \
                  list_session_assets failed: %s\n%!"
                 e.Duck_db.message;
               Error (Sqlite_error e.Duck_db.message)
           | Ok rows ->
               Ok
                 (daemon_asset_list_session rows session_id
                 |> List.filter
                      (fun (r : Duck_domain.session_asset_row) ->
                        match revert_seq with
                        | None -> true
                        | Some seq ->
                            r.sa_seq < Int64.of_int seq)
                 |> List.map asset_row_of_duck)))

let append_message_sqlite store session_id message =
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
    Ok seq


(* --- session_message duck dispatch (duck-db phase 6) ---

   With [--db duck], session_message rows live in the shared duck
   file (session_v2 too since phase 8); asset/blob-ref
   maintenance below still runs against sqlite so those indexes
   stay current.  Assistant parts split into session_part rows
   since phase 17, exactly like sqlite (envelope keeps
   content: []); phase 6 stored them inline in [data] with no
   part rows, and decode still merges part rows ahead of any
   inline content, so pre-phase-17 duck rows read back and are
   rewritten split on update/save.  A part [data] over the
   1MiB duck cell bound fails the whole append/update/save
   honestly before anything is mutated (old rows kept), never
   truncated.  Known gaps: FKs to session_v2/session_message
   are not enforced on the duck side (delete/remove delete
   part rows explicitly), session_search FTS triggers and
   stats_tools never see duck rows (the duck degraded search
   scan reads part rows directly), and SQL readers that join
   session_message directly (fork boundary, asset revert
   subquery, v1 migration) still read sqlite and miss duck
   rows.  Explicit sqlite path is unchanged. *)

let duck_with (store : t) f =
  Duck_backend.with_duck "session_message" store.path store.duck_token f

(* part rows for one stored message, mirroring part_insert_sql:
   ordinal = content index, call_id only for tool parts *)
let duck_part_rows session_id message parts ~created ~updated =
  List.mapi
    (fun ordinal part ->
      { Duck_domain.sp_message_id = Message.id message;
        sp_session_id = session_id; sp_ordinal = ordinal;
        sp_type = Message.assistant_content_type part;
        sp_call_id =
          (match part with Message.Tool t -> Some t.id | _ -> None);
        sp_created = created; sp_updated = updated;
        sp_data =
          Message_json.json_to_string
            (Message_json.assistant_content_to_json part) })
    parts

let duck_parts_valid rows =
  List.for_all
    (fun row ->
      Duck_db.check_cells (Duck_domain.session_part_cells row) = Ok ())
    rows

let duck_insert_parts duck rows =
  List.fold_left
    (fun acc row ->
      Result.bind acc (fun () ->
          Duck_domain.session_part_insert_unchecked duck row))
    (Ok ()) rows

(* phase 126: classified twins on the core history write
   face (append_message / update_message /
   delete_message); a corrupt session_message or
   session_part segment refuses with a stderr line and
   zero writes, never a silent Ok false, a blind append
   past the part checks, or a persisted delete that
   ignored the part segment.  Caller-shape refusals
   (Other_error: duplicate id, cell bound) keep their
   historical silent Invalid wording. *)
let session_message_write_error family label
    (e : Duck_db.classified_error) =
  if e.Duck_db.kind <> Duck_db.Other_error then
    Printf.eprintf "%s duck backend: %s failed: %s\n%!" family
      label e.Duck_db.message;
  Error (Invalid e.Duck_db.message)

(* Phase 185: daemon message composites.  The whole
   composite (preflight reads, client-side computation,
   one batch of writes) runs inside one daemon
   transaction -- stronger than the embedded two-phase
   persist, same final rows.  [f] returns [Ok (Ok v)] /
   [Ok (Error (family, e))] for refusals computed before
   any write op is applied (the commit then persists
   only possible create_table of missing tables, as the
   embedded init does), so the stderr family wording
   matches the embedded classified twins; a batch
   failure is atomic daemon-side and tagged [family]. *)
let daemon_message_txn (store : t) sock label family f =
  match Duck_client.with_txn store.path sock f with
  | Ok (Ok v) -> Ok v
  | Ok (Error (family, e)) ->
      session_message_write_error family label e
  | Error e -> session_message_write_error family label e

let daemon_family_error family e = Ok (Error (family, e))

(* second-phase tables, family-tagged like
   duck_second_phase_preflight *)
let daemon_second_phase call =
  match daemon_blob_v2_rows call with
  | Error e -> Error ("blob_v2", e)
  | Ok blobs -> (
      match daemon_blob_ref_v2_rows call with
      | Error e -> Error ("blob_ref_v2", e)
      | Ok refs -> (
          match daemon_asset_rows call with
          | Error e -> Error ("session_asset", e)
          | Ok assets -> Ok (blobs, refs, assets)))

(* duck_blob_refs mirror over listed rows: returns the
   write ops plus the blob catalog as it will stand
   after them (asset row computation reads it). *)
let daemon_blob_ref_ops (store : t) session_id seq stored blobs
    blob_rows ref_rows =
  let now = now_ms () in
  Session_blob.refs_of stored
  |> List.fold_left
       (fun acc (hash, mime, name) ->
         Result.bind acc (fun (ops, blob_rows) ->
             let size =
               match
                 List.find_opt
                   (fun (b : Session_blob.blob) -> b.hash = hash)
                   blobs
               with
               | Some blob -> String.length blob.bytes
               | None ->
                   let path =
                     Filename.concat (blob_dir_of store) hash
                   in
                   (try (Unix.stat path).Unix.st_size with _ -> 0)
             in
             let existing =
               blob_rows
               |> List.filter (fun (b : Duck_domain.blob_v2_row) ->
                      b.bv2_session_id = Some session_id
                      && b.bv2_hash = hash)
               |> List.sort (fun (a : Duck_domain.blob_v2_row) b ->
                      match
                        Int64.compare a.bv2_created b.bv2_created
                      with
                      | 0 -> String.compare a.bv2_id b.bv2_id
                      | n -> n)
             in
             let referenced =
               List.filter
                 (fun (b : Duck_domain.blob_v2_row) ->
                   List.exists
                     (fun (r : Duck_domain.blob_ref_v2_row) ->
                       r.br2_blob_id = b.bv2_id)
                     ref_rows)
                 existing
             in
             let blob_id, ops, blob_rows =
               match referenced with
               | b :: _ -> (b.Duck_domain.bv2_id, ops, blob_rows)
               | [] -> (
                   match existing with
                   | b :: _ -> (b.Duck_domain.bv2_id, ops, blob_rows)
                   | [] ->
                       let id =
                         "blob_" ^ Message.Identifier.descending ()
                       in
                       let row =
                         { Duck_domain.bv2_id = id;
                           bv2_session_id = Some session_id;
                           bv2_hash = hash; bv2_mime = mime;
                           bv2_bytes = Int64.of_int size;
                           bv2_name = name; bv2_width = None;
                           bv2_height = None; bv2_duration_ms = None;
                           bv2_metadata = None; bv2_created = now;
                           bv2_updated = now }
                       in
                       ( id,
                         ops
                         @ [ Duck_client.put_op "blob_v2"
                               (Duck_domain.blob_v2_cells row) ],
                         blob_rows @ [ row ] ))
             in
             Ok
               ( ops
                 @ [ Duck_client.replace_op "blob_ref_v2"
                       [ "session_id"; "message_id"; "blob_id" ]
                       (Duck_domain.blob_ref_v2_cells
                          { Duck_domain.br2_session_id = session_id;
                            br2_message_id = Message.id stored;
                            br2_blob_id = blob_id;
                            br2_seq = Int64.of_int seq }) ],
                 blob_rows )))
       (Ok ([], blob_rows))

(* duck_release_refs mirror over listed rows: ops plus
   the catalog/refs as they will stand after them.
   Asset rows for the scope must already be deleted by
   an earlier op in the same batch (script order); the
   [assets] list is the post-delete view. *)
let daemon_release_ref_ops blob_rows ref_rows assets pred =
  let released =
    ref_rows |> List.filter pred
    |> List.map (fun (r : Duck_domain.blob_ref_v2_row) -> r.br2_blob_id)
  in
  let ref_ops =
    ref_rows |> List.filter pred
    |> List.map (fun (r : Duck_domain.blob_ref_v2_row) ->
           Duck_client.delete_keys_op "blob_ref_v2"
             [ ("session_id", Duck_db.Text r.br2_session_id);
               ("message_id", Duck_db.Text r.br2_message_id);
               ("blob_id", Duck_db.Text r.br2_blob_id) ])
  in
  let refs_left = List.filter (fun r -> not (pred r)) ref_rows in
  let catalog_gone =
    released
    |> List.filter (fun blob_id ->
           (not
              (List.exists
                 (fun (r : Duck_domain.blob_ref_v2_row) ->
                   r.br2_blob_id = blob_id)
                 refs_left))
           && not
                (List.exists
                   (fun (a : Duck_domain.session_asset_row) ->
                     a.sa_blob_id = Some blob_id)
                   assets))
  in
  let catalog_ops =
    List.map
      (fun blob_id ->
        Duck_client.delete_keys_op "blob_v2"
          [ ("id", Duck_db.Text blob_id) ])
      catalog_gone
  in
  ( ref_ops @ catalog_ops,
    List.filter
      (fun (b : Duck_domain.blob_v2_row) ->
        not (List.mem b.bv2_id catalog_gone))
      blob_rows,
    refs_left )

let daemon_referenced_hashes blob_rows ref_rows pred =
  ref_rows |> List.filter pred
  |> List.filter_map (fun (r : Duck_domain.blob_ref_v2_row) ->
         match
           List.find_opt
             (fun (b : Duck_domain.blob_v2_row) ->
               b.bv2_id = r.br2_blob_id)
             blob_rows
         with
         | Some b -> Some b.bv2_hash
         | None -> None)

(* phase 127: asset/blob_ref second-phase preflight.
   append/update/delete persist their message+part phase
   before the asset/blob_ref phase runs, so a corrupt
   blob_v2 / blob_ref_v2 / session_asset segment must
   refuse the whole write before any mutation, never a
   blind duplicate catalog row, a dropped blob link, or
   a persisted partial cascade.  Caller holds the duck
   lock; broken-backend handling stays with the caller. *)
let duck_second_phase_preflight duck label =
  match Duck_domain.blob_v2_all_classified duck with
  | Error e -> session_message_write_error "blob_v2" label e
  | Ok _ -> (
      match Duck_domain.blob_ref_v2_all_classified duck with
      | Error e ->
          session_message_write_error "blob_ref_v2" label e
      | Ok _ -> (
          match Duck_domain.session_asset_all_classified duck with
          | Error e ->
              session_message_write_error "session_asset" label e
          | Ok _ -> Ok ()))

(* Phase 129: save_session classified refusal.  Storage
   failures (kind <> Other_error) log a classified line
   and mark the store so the phase-46 error exit skips
   its persist (zero duck-file writes on refusal);
   caller-shape refusals keep the historical silent
   Invalid wording. *)
let save_session_write_error store family
    (e : Duck_db.classified_error) =
  if e.Duck_db.kind <> Duck_db.Other_error then begin
    store.duck_save_storage_failed <- true;
    Printf.eprintf "%s duck backend: save_session failed: %s\n%!"
      family e.Duck_db.message
  end;
  Error (Invalid e.Duck_db.message)

(* Phase 129: second-phase preflight for the save paths,
   run under the duck lock before any mutation.  The
   asset/ref tables are checked only when the save will
   touch them; blob_v2 only when blob refs / hashed asset
   drafts will be written or released refs name catalog
   rows, so a text-only added save keeps its historical
   shape on a corrupt blob segment. *)
let duck_save_second_phase_preflight store duck ~release_pred
    ~need_blob =
  match Duck_domain.session_asset_all_classified duck with
  | Error e -> save_session_write_error store "session_asset" e
  | Ok _ -> (
      match Duck_domain.blob_ref_v2_all_classified duck with
      | Error e -> save_session_write_error store "blob_ref_v2" e
      | Ok refs ->
          let released =
            match release_pred with
            | None -> false
            | Some pred -> List.exists pred refs
          in
          if need_blob || released then
            match Duck_domain.blob_v2_all_classified duck with
            | Error e -> save_session_write_error store "blob_v2" e
            | Ok _ -> Ok ()
          else Ok ())

let duck_insert_parts_classified duck rows =
  List.fold_left
    (fun acc row ->
      Result.bind acc (fun () ->
          Duck_domain.session_part_insert_unchecked_classified duck row))
    (Ok ()) rows

let duck_row_cells (r : Duck_db.session_message_row) =
  [ Some r.sm_id; Some r.sm_session_id; Some r.sm_type;
    Some (string_of_int r.sm_seq); Some r.sm_data ]

(* ---- blob_ref / session_asset duck maintenance (phase 19) ----

   Until phase 18 the duck message paths still ran the sqlite
   blob_refs_sql / asset_rows_sql / release_refs_sql scripts, so
   blob_v2/blob_ref_v2/session_asset rows landed in sqlite and
   duck readers (blob_store, list_session_assets) missed them.
   The helpers below mirror those scripts on duck rows inside
   the caller's locked section.  One deliberate simplification:
   sqlite's three-statement link can attach a second duplicate
   blob_v2 row for the same (session, hash) when duplicates
   pre-exist; duck links exactly one row (earliest referenced,
   else earliest existing, else a fresh row). *)

let duck_referenced_hashes (store : t) pred =
  duck_with store (fun state ->
      if state.broken <> None then []
      else
        (* phase 109: classified reads; a failure keeps the
           [] shape (no file is released on a guess) but is
           no longer silent *)
        match
          ( Duck_domain.blob_v2_all_classified state.duck,
            Duck_domain.blob_ref_v2_all_classified state.duck )
        with
        | Ok blobs, Ok refs ->
            refs |> List.filter pred
            |> List.filter_map (fun (r : Duck_domain.blob_ref_v2_row) ->
                   match
                     List.find_opt
                       (fun (b : Duck_domain.blob_v2_row) ->
                         b.bv2_id = r.br2_blob_id)
                       blobs
                   with
                   | Some b -> Some b.bv2_hash
                   | None -> None)
        | Error e, _ | _, Error e ->
            Printf.eprintf
              "blob_v2 duck backend: referenced hashes failed:                %s\n%!"
              e.Duck_db.message;
            [])

(* release_refs_sql mirror: drop refs matching [pred], then
   blob rows they named that no ref and no session_asset row
   still names.  Caller holds the duck lock; asset rows for
   the scope must already be deleted (script order). *)
let duck_release_refs_gen duck pred =
  (* phase 109: classified preflight of both tables the
     decision reads -- an unreadable session_asset table is
     not "no asset names this blob", and a refusal here
     writes nothing (refs and catalog rows kept).
     Phase 129: result form so save_session can refuse
     instead of persisting a partial sync; the unit form
     below keeps its historical stderr wording. *)
  match Duck_domain.blob_ref_v2_all_classified duck with
  | Error e -> Error ("blob_ref_v2", `Refused, e)
  | Ok refs -> (
      match Duck_domain.session_asset_all_classified duck with
      | Error e -> Error ("session_asset", `Refused, e)
      | Ok assets ->
          let released =
            refs |> List.filter pred
            |> List.map (fun (r : Duck_domain.blob_ref_v2_row) ->
                   r.br2_blob_id)
          in
          let failure = ref None in
          List.iter
            (fun (r : Duck_domain.blob_ref_v2_row) ->
              if pred r && !failure = None then
                match
                  Duck_domain.blob_ref_v2_delete_classified duck
                    r.br2_session_id r.br2_message_id
                    r.br2_blob_id
                with
                | Ok _ -> ()
                | Error e -> failure := Some ("blob_ref_v2", `Ref_delete, e))
            refs;
          (* a failed ref delete may leave a ref naming the
             blob: delete no catalog row in that case *)
          (match !failure with
           | Some _ -> ()
           | None -> (
               match Duck_domain.blob_ref_v2_all_classified duck with
               | Error e -> failure := Some ("blob_ref_v2", `Recheck, e)
               | Ok refs_left ->
                   List.iter
                     (fun blob_id ->
                       if
                         !failure = None
                         && (not
                               (List.exists
                                  (fun
                                    (r : Duck_domain.blob_ref_v2_row) ->
                                    r.br2_blob_id = blob_id)
                                  refs_left))
                         && not
                              (List.exists
                                 (fun
                                   (a : Duck_domain.session_asset_row) ->
                                   a.sa_blob_id = Some blob_id)
                                 assets)
                       then
                         match
                           Duck_domain.blob_v2_delete_classified duck
                             blob_id
                         with
                         | Ok _ -> ()
                         | Error e ->
                             failure := Some ("blob_v2", `Catalog_delete, e))
                     released));
          match !failure with
          | Some failure -> Error failure
          | None -> Ok ())

let duck_release_refs duck pred =
  match duck_release_refs_gen duck pred with
  | Ok () -> ()
  | Error (_, stage, e) ->
      (match stage with
       | `Refused ->
           Printf.eprintf
             "blob_v2 duck backend: release refs refused: %s\n%!"
             e.Duck_db.message
       | `Ref_delete ->
           Printf.eprintf
             "blob_v2 duck backend: ref delete failed:                    %s\n%!"
             e.Duck_db.message
       | `Recheck ->
           Printf.eprintf
             "blob_v2 duck backend: release recheck failed,                catalog rows kept: %s\n%!"
             e.Duck_db.message
       | `Catalog_delete ->
           Printf.eprintf
             "blob_v2 duck backend: catalog delete                          failed: %s\n%!"
             e.Duck_db.message)

let duck_release_refs_classified duck pred =
  duck_release_refs_gen duck pred

(* blob_refs_sql mirror for one stored message.
   Phase 127: classified twins -- a corrupt blob_v2
   segment is not "no existing blob" (no blind duplicate
   catalog row), a corrupt blob_ref_v2 segment is not
   "not referenced", and storage failures log to stderr;
   caller-shape refusals (Other_error) keep the
   historical silent Error message shape. *)
let duck_blob_refs (store : t) duck session_id seq stored blobs =
  let classified family = function
    | Ok v -> Ok v
    | Error (e : Duck_db.classified_error) ->
        if e.kind <> Duck_db.Other_error then
          Printf.eprintf "%s duck backend: blob refs failed: %s\n%!"
            family e.message;
        Error e.message
  in
  let now = now_ms () in
  Session_blob.refs_of stored
  |> List.fold_left
       (fun acc (hash, mime, name) ->
         Result.bind acc (fun () ->
             let size =
               match
                 List.find_opt
                   (fun (b : Session_blob.blob) -> b.hash = hash)
                   blobs
               with
               | Some blob -> String.length blob.bytes
               | None ->
                   let path =
                     Filename.concat (blob_dir_of store) hash
                   in
                   (try (Unix.stat path).Unix.st_size with _ -> 0)
             in
             let* existing =
               classified "blob_v2"
                 (Duck_domain.blob_v2_all_classified duck)
               |> Result.map (fun rows ->
                      rows
                      |> List.filter
                           (fun (b : Duck_domain.blob_v2_row) ->
                             b.bv2_session_id = Some session_id
                             && b.bv2_hash = hash)
                      |> List.sort
                           (fun (a : Duck_domain.blob_v2_row) b ->
                             match
                               Int64.compare a.bv2_created
                                 b.bv2_created
                             with
                             | 0 -> String.compare a.bv2_id b.bv2_id
                             | n -> n))
             in
             let* referenced =
               List.fold_left
                 (fun acc (b : Duck_domain.blob_v2_row) ->
                   Result.bind acc (fun kept ->
                       classified "blob_ref_v2"
                         (Duck_domain.blob_ref_v2_exists_blob_classified
                            duck b.bv2_id)
                       |> Result.map (fun exists ->
                              if exists then b :: kept else kept)))
                 (Ok []) existing
               |> Result.map List.rev
             in
             let blob_id_result =
               match referenced with
               | b :: _ -> Ok b.Duck_domain.bv2_id
               | [] -> (
                   match existing with
                   | b :: _ -> Ok b.Duck_domain.bv2_id
                   | [] ->
                       let id =
                         "blob_" ^ Message.Identifier.descending ()
                       in
                       Result.map
                         (fun () -> id)
                         (classified "blob_v2"
                            (Duck_domain.blob_v2_insert_classified duck
                            { Duck_domain.bv2_id = id;
                              bv2_session_id = Some session_id;
                              bv2_hash = hash; bv2_mime = mime;
                              bv2_bytes = Int64.of_int size;
                              bv2_name = name; bv2_width = None;
                              bv2_height = None;
                              bv2_duration_ms = None;
                              bv2_metadata = None; bv2_created = now;
                              bv2_updated = now })))
             in
             Result.bind blob_id_result (fun blob_id ->
                 classified "blob_ref_v2"
                   (Duck_domain.blob_ref_v2_put_classified duck
                      { Duck_domain.br2_session_id = session_id;
                        br2_message_id = Message.id stored;
                        br2_blob_id = blob_id;
                        br2_seq = Int64.of_int seq }))))
       (Ok ())

(* asset_rows_sql mirror, split so the (potentially slow) file
   checks run outside the duck lock: [duck_asset_prepare]
   resolves directory/workspace, drafts, file presence and the
   preserved unchecked row; [duck_asset_rows] then builds rows
   against the locked duck state (blob lookup after
   duck_blob_refs, same order as the sqlite script). *)
type duck_asset_prepared = {
  dap_environment_id : string;
  dap_items :
    (Session_asset.draft
     * (string * int) option option
     * Duck_domain.session_asset_row option)
    list;
}

let duck_session_location (store : t) session_id =
  match Duck_client.socket () with
  | Some sock ->
      (* phase 184: session_v2 body read over the daemon;
         failure keeps the (cwd, None) shape with a stderr
         line, no embedded fallback *)
      let call = Duck_client.call store.path sock in
      (match daemon_session_rows call with
       | Error e ->
           Printf.eprintf
             "session_v2 duck daemon: get failed: %s\n%!"
             e.Duck_db.message;
           (Sys.getcwd (), None)
       | Ok rows -> (
           match
             List.find_opt
               (fun r -> daemon_cell_text r 0 = Some session_id)
               rows
           with
           | Some cells -> (
               match daemon_cell_text cells 7 with
               | Some directory ->
                   (directory, daemon_cell_text cells 2)
               | None -> (Sys.getcwd (), None))
           | None -> (Sys.getcwd (), None)))
  | None ->
  duck_with store (fun state ->
      if state.broken <> None then (Sys.getcwd (), None)
      else
        match
          Duck_domain.session_v2_get_classified state.duck session_id
        with
        | Error e ->
            Printf.eprintf
              "session_v2 duck backend: get failed: %s\n%!"
              e.Duck_db.message;
            (Sys.getcwd (), None)
        | Ok (Some cells) -> (
            let text i =
              match List.nth_opt cells i with
              | Some (Duck_db.Text v) -> Some v
              | _ -> None
            in
            match text 7 with
            | Some directory -> (directory, text 2)
            | None -> (Sys.getcwd (), None))
        | Ok None -> (Sys.getcwd (), None))

(* Phase 45: batch form for save_session initial/changed
   writes.  The per-message form took the duck file lock
   twice per message (session location, then a full
   session_asset scan for preserved rows); a batch resolves
   the location once, extracts every message, then reads
   preserved rows in one locked pass keyed by asset id.
   Same prepared values: no writes happen between the
   per-message reads on the save paths, and the preserved
   row for an id is the first matching row in
   session_asset_all order, as before. *)
let duck_asset_prepare_batch (store : t) session_id messages =
  let directory, workspace_id = duck_session_location store session_id in
  let environment_id = Option.value workspace_id ~default:"local" in
  let local = workspace_id = None in
  let home = Sys.getenv_opt "HOME" in
  let with_drafts =
    List.map
      (fun message ->
        (message, Session_asset.extract ?home message directory))
      messages
  in
  let wanted = Hashtbl.create 64 in
  List.iter
    (fun (message, drafts) ->
      List.iter
        (fun (draft : Session_asset.draft) ->
          Hashtbl.replace wanted (Message.id message ^ ":" ^ draft.slot) ())
        drafts)
    with_drafts;
  let preserved_by_id =
    (* phase 47: no mention drafts -> no preserved rows
       can match; skip the whole-table asset scan that
       every append with a write used to pay *)
    if Hashtbl.length wanted = 0 then Hashtbl.create 1
    else
    match Duck_client.socket () with
    | Some sock ->
        (* phase 185: preserved rows from the daemon *)
        let tbl = Hashtbl.create 64 in
        let call = Duck_client.call store.path sock in
        (match daemon_asset_rows call with
         | Error e ->
             Printf.eprintf
               "session_asset duck daemon: preserved rows \
                failed: %s\n%!"
               e.Duck_db.message
         | Ok rows ->
             List.iter
               (fun (r : Duck_domain.session_asset_row) ->
                 if
                   r.sa_path <> None && Hashtbl.mem wanted r.sa_id
                   && not (Hashtbl.mem tbl r.sa_id)
                 then Hashtbl.add tbl r.sa_id r)
               rows);
        tbl
    | None ->
    duck_with store (fun state ->
        let tbl = Hashtbl.create 64 in
        if state.broken = None then
          (* phase 127: classified read; a failure keeps
             the empty-preserved shape but is no longer
             silent (the second-phase preflight refuses
             the write before this can lose a row) *)
          begin
            match
            Duck_domain.session_asset_all_classified state.duck
          with
          | Error e ->
              Printf.eprintf
                "session_asset duck backend: preserved rows                  failed: %s\n%!"
                e.Duck_db.message
          | Ok rows ->
              List.iter
                (fun (r : Duck_domain.session_asset_row) ->
                  if
                    r.sa_path <> None && Hashtbl.mem wanted r.sa_id
                    && not (Hashtbl.mem tbl r.sa_id)
                  then Hashtbl.add tbl r.sa_id r)
                rows
          end;
        tbl)
  in
  List.map
    (fun (message, drafts) ->
      let items =
        List.map
          (fun (draft : Session_asset.draft) ->
            let file =
              match draft.candidates with
              | None -> Some None
              | Some candidates ->
                  if not local then None
                  else
                    match find_asset_file candidates with
                    | Asset_found found -> Some (Some found)
                    | Asset_absent -> Some None
                    | Asset_unchecked -> None
            in
            let preserved_row =
              match file with
              | Some _ -> None
              | None ->
                  Hashtbl.find_opt preserved_by_id
                    (Message.id message ^ ":" ^ draft.slot)
            in
            (draft, file, preserved_row))
          drafts
      in
      { dap_environment_id = environment_id; dap_items = items })
    with_drafts

let duck_asset_prepare (store : t) session_id message =
  match duck_asset_prepare_batch store session_id [ message ] with
  | [ prepared ] -> prepared
  | _ -> assert false

(* Phase 127: the blob lookup is a result so the
   classified twin can refuse instead of writing asset
   rows with the blob link silently dropped on a corrupt
   blob_v2 segment; the plain wrapper keeps the
   historical rows for the save/catch_up callers. *)
let duck_asset_rows_gen blob_all session_id seq message prepared =
  let keys = Hashtbl.create 8 in
  let blob_for hash =
    Result.map
      (fun rows ->
        rows
        |> List.filter
             (fun (b : Duck_domain.blob_v2_row) ->
               b.bv2_session_id = Some session_id
               && b.bv2_hash = hash)
        |> List.sort
             (fun (a : Duck_domain.blob_v2_row) b ->
               match Int64.compare a.bv2_created b.bv2_created with
               | 0 -> String.compare a.bv2_id b.bv2_id
               | n -> n)
        |> function
        | b :: _ -> Some b
        | [] -> None)
      (blob_all ())
  in
  prepared.dap_items
  |> List.fold_left
       (fun acc (draft, file, preserved) ->
         Result.bind acc (fun rows ->
             match
               (fun (draft, file, preserved) ->
         match (file, preserved) with
         | None, Some preserved -> Ok (Some preserved)
         | None, None when draft.Session_asset.hash = None ->
             Ok None
         | _ ->
             let file = Option.value file ~default:None in
             let key =
               match (file, draft.hash) with
               | Some (path, _), _ ->
                   Some
                     ("file:" ^ prepared.dap_environment_id ^ ":" ^ path)
               | None, Some hash -> Some ("sha256:" ^ hash)
               | None, None -> None
             in
             (match key with
              | None -> Ok None
              | Some key when Hashtbl.mem keys key -> Ok None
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
                  let* blob =
                    match draft.hash with
                    | None -> Ok None
                    | Some hash -> blob_for hash
                  in
                  let bytes =
                    match blob with
                    | Some b -> Some b.Duck_domain.bv2_bytes
                    | None -> (
                        match draft.bytes with
                        | Some bytes -> Some (Int64.of_int bytes)
                        | None ->
                            Option.map
                              (fun (_, size) -> Int64.of_int size)
                              file)
                  in
                  Ok
                    (Some
                       { Duck_domain.sa_id =
                        Message.id message ^ ":" ^ draft.slot;
                      sa_session_id = session_id;
                      sa_message_id = Message.id message;
                      sa_seq = Int64.of_int seq;
                      sa_position = Int64.of_int draft.position;
                      sa_call_id = draft.call_id;
                      sa_source = draft.source; sa_type = draft.type_;
                      sa_mime = draft.mime; sa_name = name;
                      sa_key = key;
                      sa_blob_id =
                        Option.map (fun b -> b.Duck_domain.bv2_id) blob;
                      sa_path = Option.map fst file;
                      sa_environment_id =
                        (match file with
                         | Some _ -> Some prepared.dap_environment_id
                         | None -> None);
                      sa_bytes = bytes;
                      sa_width =
                        Option.bind blob (fun b -> b.bv2_width);
                      sa_height =
                        Option.bind blob (fun b -> b.bv2_height);
                      sa_duration_ms =
                        Option.bind blob (fun b -> b.bv2_duration_ms);
                      sa_text = draft.text;
                      sa_created = Message.time_created message;
                      sa_updated = Message.time_created message })))
               (draft, file, preserved)
             with
             | Ok None -> Ok rows
             | Ok (Some row) -> Ok (rows @ [ row ])
             | Error _ as e -> e))
       (Ok [])

let duck_asset_rows duck session_id seq message prepared =
  match
    duck_asset_rows_gen
      (fun () -> Ok (Duck_domain.blob_v2_all duck))
      session_id seq message prepared
  with
  | Ok rows -> rows
  | Error _ -> []

let duck_asset_rows_classified duck session_id seq message prepared =
  duck_asset_rows_gen
    (fun () -> Duck_domain.blob_v2_all_classified duck)
    session_id seq message prepared

(* One locked maintenance pass for a stored message: blob refs
   then asset rows (sqlite script order), persisted once. *)
let duck_message_indexes (store : t) session_id seq stored blobs
    prepared =
  duck_with store (fun state ->
      if state.broken <> None then Error (Invalid "duck backend broken")
      else
        match duck_blob_refs store state.duck session_id seq stored blobs with
        | Error msg -> Error (Invalid msg)
        | Ok () -> (
            match
              duck_asset_rows_classified state.duck session_id seq
                stored prepared
            with
            | Error e ->
                session_message_write_error "blob_v2"
                  "append_message" e
            | Ok rows -> (
                match
                  List.fold_left
                    (fun acc row ->
                      Result.bind acc (fun () ->
                          match
                            Duck_domain.session_asset_put_classified
                              state.duck row
                          with
                          | Ok () -> Ok ()
                          | Error e ->
                              session_message_write_error
                                "session_asset" "append_message" e))
                    (Ok ()) rows
                with
                | Ok () ->
                    Duck_backend.persist "session_asset" state;
                    Ok ()
                | Error _ as e -> e)))

let append_message_embedded store session_id message =
  let* present = exists store "session_v2" session_id in
  if not present then Error (Not_found session_id)
  else
    let* stored, blobs = externalize_for_store store message in
    (* phase 127: prepare + preflight the asset/blob_ref
       second phase before the message row is allocated
       and persisted, but only when that phase will
       touch its tables (blob refs or asset drafts); a
       text-only append keeps its historical shape *)
    let prepared = duck_asset_prepare store session_id stored in
    let* () =
      if
        Session_blob.refs_of stored = []
        && prepared.dap_items = []
      then Ok ()
      else
        duck_with store (fun state ->
            if state.broken <> None then Ok ()
            else
              duck_second_phase_preflight state.duck
                "append_message")
    in
    let data, parts = message_data_sql stored in
    let created = Message.time_created stored in
    let part_rows =
      duck_part_rows session_id stored parts ~created
        ~updated:created
    in
    let allocated =
      duck_with store (fun state ->
          if state.broken <> None then
            Error (Invalid "duck backend broken")
          else if not (duck_parts_valid part_rows) then
            Error
              (Invalid "session_part data over duck cell bound")
          else
            match
              Duck_domain.session_part_list_message_classified
                state.duck (Message.id stored)
            with
            | Error e ->
                session_message_write_error "session_part"
                  "append_message" e
            | Ok (_ :: _) ->
                Error
                  (Invalid
                     ("session_part rows exist: "
                      ^ Message.id stored))
            | Ok [] -> (
                match
                  Duck_domain.session_part_count_classified state.duck
                with
                | Error e ->
                    session_message_write_error "session_part"
                      "append_message" e
                | Ok count
                  when count + List.length part_rows
                       > Duck_db.max_rows ->
                    Error
                      (Invalid "session_part over duck row bound")
                | Ok _ -> (
                    match
                      Duck_domain.session_message_append_classified
                        state.duck ~id:(Message.id stored)
                        ~session_id
                        ~type_:(Message.type_name stored) ~created
                        ~data
                    with
                    | Error e ->
                        session_message_write_error
                          "session_message" "append_message" e
                    | Ok seq -> (
                        match
                          duck_insert_parts_classified state.duck
                            part_rows
                        with
                        | Ok () ->
                            (match
                               Duck_domain.session_v2_touch_classified
                                 state.duck session_id (now_ms ())
                             with
                             | Ok _ -> ()
                             | Error e ->
                                 Printf.eprintf
                                   "session_v2 duck backend: touch \
                                    failed: %s\n%!"
                                   e.Duck_db.message);
                            Duck_backend.persist "session_message"
                              state;
                            Ok seq
                        | Error e ->
                            (* pre-validated above; roll the
                               message row back rather than
                               leave it partless *)
                            (match
                               Duck_domain.session_message_delete_classified
                                 state.duck (Message.id stored)
                             with
                             | Ok _ -> ()
                             | Error re ->
                                 Printf.eprintf
                                   "session_message duck backend: \
                                    append_message rollback \
                                    failed: %s\n%!"
                                   re.Duck_db.message);
                            session_message_write_error
                              "session_part" "append_message" e))))
    in
    let* seq = allocated in
    (* phase 19: blob_ref/asset indexes on duck rows, not the
       sqlite scripts; session_v2 touch already ran in the
       allocation lock above *)
    let* () =
      duck_message_indexes store session_id seq stored blobs prepared
    in
    (match Hashtbl.find_opt store.saved_messages session_id with
     | Some cache ->
         Hashtbl.replace cache (Message.id message) (message, seq)
     | None -> ());
    Ok seq

(* Phase 185: daemon append_message.  One daemon
   transaction: second-phase preflight (only when blob
   refs / asset drafts will touch those tables, as
   embedded), part existence/count checks, seq
   allocation, then message + parts + session touch +
   blob_ref/asset indexes as one batch. *)
let append_message_daemon (store : t) sock session_id message =
  let* present = exists store "session_v2" session_id in
  if not present then Error (Not_found session_id)
  else
    let* stored, blobs = externalize_for_store store message in
    let prepared = duck_asset_prepare store session_id stored in
    let need_second =
      Session_blob.refs_of stored <> [] || prepared.dap_items <> []
    in
    let data, parts = message_data_sql stored in
    let created = Message.time_created stored in
    let part_rows =
      duck_part_rows session_id stored parts ~created
        ~updated:created
    in
    if not (duck_parts_valid part_rows) then
      Error (Invalid "session_part data over duck cell bound")
    else
      let* seq =
        daemon_message_txn store sock "append_message"
          "session_message" (fun call ->
            let second =
              if not need_second then Ok ([], [], [])
              else daemon_second_phase call
            in
            match second with
            | Error (family, e) -> daemon_family_error family e
            | Ok (blob_rows, ref_rows, _assets) -> (
                match daemon_part_rows call with
                | Error e -> daemon_family_error "session_part" e
                | Ok existing_parts ->
                    if
                      List.exists
                        (fun r ->
                          r.Duck_domain.sp_message_id
                          = Message.id stored)
                        existing_parts
                    then
                      daemon_family_error "session_part"
                        (Duck_db.classified Duck_db.Other_error
                           ("session_part rows exist: "
                           ^ Message.id stored))
                    else if
                      List.length existing_parts
                      + List.length part_rows > Duck_db.max_rows
                    then
                      daemon_family_error "session_part"
                        (Duck_db.classified Duck_db.Other_error
                           "session_part over duck row bound")
                    else (
                      match daemon_message_rows call with
                      | Error e ->
                          daemon_family_error "session_message" e
                      | Ok messages ->
                          if
                            List.exists
                              (fun r ->
                                r.Duck_db.sm_id = Message.id stored)
                              messages
                          then
                            daemon_family_error "session_message"
                              (Duck_db.classified
                                 Duck_db.Other_error
                                 ("session_message id exists: "
                                 ^ Message.id stored))
                          else
                            let seq =
                              List.fold_left
                                (fun acc r ->
                                  if
                                    r.Duck_db.sm_session_id
                                    = session_id
                                  then max acc r.sm_seq
                                  else acc)
                                (-1) messages
                              + 1
                            in
                            match
                              Duck_db.check_cells_classified
                                [ Duck_db.Text (Message.id stored);
                                  Duck_db.Text session_id;
                                  Duck_db.Text
                                    (Message.type_name stored);
                                  Duck_db.Text data ]
                            with
                            | Error e ->
                                daemon_family_error
                                  "session_message" e
                            | Ok () -> (
                                match
                                  daemon_blob_ref_ops store
                                    session_id seq stored blobs
                                    blob_rows ref_rows
                                with
                                | Error e ->
                                    daemon_family_error "blob_v2" e
                                | Ok (ref_ops, blob_rows) -> (
                                    match
                                      duck_asset_rows_gen
                                        (fun () -> Ok blob_rows)
                                        session_id seq stored
                                        prepared
                                    with
                                    | Error e ->
                                        daemon_family_error
                                          "blob_v2" e
                                    | Ok asset_rows -> (
                                        match
                                          daemon_session_rows call
                                        with
                                        | Error e ->
                                            daemon_family_error
                                              "session_v2" e
                                        | Ok session_rows ->
                                            let touch_ops =
                                              match
                                                List.find_opt
                                                  (fun r ->
                                                    daemon_cell_text
                                                      r 0
                                                    = Some
                                                        session_id)
                                                  session_rows
                                              with
                                              | None -> []
                                              | Some row ->
                                                  [ Duck_client
                                                    .replace_op
                                                      "session_v2"
                                                      [ "id" ]
                                                      (List.mapi
                                                         (fun i c ->
                                                           if i = 28
                                                           then
                                                             Duck_db
                                                             .Int
                                                               (now_ms
                                                                  ())
                                                           else c)
                                                         row) ]
                                            in
                                            let ops =
                                              Duck_client.put_op
                                                "session_message"
                                                (Duck_db
                                                 .session_message_cells
                                                   { Duck_db.sm_id =
                                                       Message.id
                                                         stored;
                                                     sm_session_id =
                                                       session_id;
                                                     sm_type =
                                                       Message
                                                       .type_name
                                                         stored;
                                                     sm_seq = seq;
                                                     sm_created =
                                                       created;
                                                     sm_updated =
                                                       created;
                                                     sm_data = data })
                                              :: List.map
                                                   (fun row ->
                                                     Duck_client
                                                     .put_op
                                                       "session_part"
                                                       (Duck_domain
                                                        .session_part_cells
                                                          row))
                                                   part_rows
                                              @ touch_ops @ ref_ops
                                              @ List.map
                                                  (fun row ->
                                                    Duck_client
                                                    .replace_op
                                                      "session_asset"
                                                      [ "id" ]
                                                      (Duck_domain
                                                       .session_asset_cells
                                                         row))
                                                  asset_rows
                                            in
                                            match
                                              Duck_client.apply
                                                call ops
                                            with
                                            | Ok () ->
                                                Ok (Ok seq)
                                            | Error e ->
                                                daemon_family_error
                                                  "session_message"
                                                  e))))))
      in
      (match Hashtbl.find_opt store.saved_messages session_id with
       | Some cache ->
           Hashtbl.replace cache (Message.id message)
             (message, seq)
       | None -> ());
      Ok seq

let append_message store session_id message =
  match Duck_client.socket () with
  | None -> append_message_embedded store session_id message
  | Some sock -> append_message_daemon store sock session_id message

(* [parts_data] is the message's session_part data in ordinal
   order, from whichever backend holds the rows; part rows
   merge ahead of any inline content (pre-phase-17 duck rows
   and sqlite rows written before parts split). *)
let decode_message_cells parts_data = function
  | [ Some id; Some _session_id; Some type_; _seq; Some data ] ->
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
          parts_data (Ok [])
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
  | _ -> Error (Decode_error "bad session_message row")

let decode_message_row store = function
  | [ Some id; _; _; _; _ ] as row ->
      let* parts_rows =
        query store [ "data" ]
          ("FROM session_part WHERE message_id = " ^ sql_text id
         ^ " ORDER BY ordinal ASC")
      in
      let* parts_data =
        List.fold_right
          (fun row acc ->
            let* rest = acc in
            match row with
            | [ Some part_data ] -> Ok (part_data :: rest)
            | _ -> Error (Decode_error "bad session_part row"))
          parts_rows (Ok [])
      in
      decode_message_cells parts_data row
  | _ -> Error (Decode_error "bad session_message row")

(* phase 125: classified twins on the core history read
   face (messages / get_message / message_seq); a corrupt
   session_message or session_part segment is an Error
   (or the historical plain-shape default) plus a stderr
   line, never a silent Ok [] empty history, Ok None, or
   partless message. *)
let session_message_read_error family label
    (e : Duck_db.classified_error) =
  Printf.eprintf "%s duck backend: %s failed: %s\n%!" family label
    e.Duck_db.message;
  Error (Sqlite_error e.Duck_db.message)

(* duck decode: part rows come from the shared duck file, never
   sqlite (a stale sqlite part row for the same message id
   must not leak into a duck message) *)
let decode_duck_message_row duck (r : Duck_db.session_message_row) =
  match Duck_domain.session_part_list_message_classified duck r.sm_id with
  | Error e ->
      session_message_read_error "session_part" "get_message" e
  | Ok parts ->
      decode_message_cells
        (List.map (fun p -> p.Duck_domain.sp_data) parts)
        (duck_row_cells r)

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
  duck_session_assets store session_id

(* asset follow watermark: (db path, session) -> (max seq
   indexed, message count). catchUp reindexes only messages
   past the watermark (asset.ts follow); a count drop or a
   missing watermark falls back to the full reindex. *)
let asset_follow_watermarks : (string * string, int * int) Hashtbl.t =
  Hashtbl.create 16

let asset_follow_watermark store session_id =
  Hashtbl.find_opt asset_follow_watermarks ((store : t).path, session_id)

let session_unchecked_message_ids_sqlite store session_id =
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

let catch_up_session_assets_sqlite store session_id =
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
      && session_unchecked_message_ids_sqlite store session_id <> []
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

(* catch_up / unchecked on duck rows (phase 19): same watermark
   logic, message rows and asset rows from the duck file. *)
(* phase 128: classified reads; a corrupt
   session_message/session_part segment refuses with a
   stderr line instead of reading as zero messages
   (silent empty catch_up diff / unchecked list).
   Broken backend keeps the historical empty shape. *)
let duck_decoded_messages_classified_embedded (store : t) session_id =
  let rows =
    duck_with store (fun state ->
        if state.broken <> None then Ok []
        else
          match
            Duck_domain.session_message_list_classified state.duck
              session_id ~desc:false ()
          with
          | Error e ->
              Printf.eprintf
                "session_message duck backend: \
                 catch_up_session_assets failed: %s\n%!"
                e.Duck_db.message;
              Error (Invalid e.Duck_db.message)
          | Ok messages -> (
              match
                Duck_domain.session_part_list_session_classified
                  state.duck session_id
              with
              | Error e ->
                  Printf.eprintf
                    "session_part duck backend: \
                     catch_up_session_assets failed: %s\n%!"
                    e.Duck_db.message;
                  Error (Invalid e.Duck_db.message)
              | Ok parts ->
                  let parts_by_message = Hashtbl.create 64 in
                  List.iter
                    (fun part ->
                      let cur =
                        Option.value
                          (Hashtbl.find_opt parts_by_message
                             part.Duck_domain.sp_message_id)
                          ~default:[]
                      in
                      Hashtbl.replace parts_by_message
                        part.sp_message_id (part.sp_data :: cur))
                    parts;
                  Ok
                    (List.map
                       (fun row ->
                         ( row,
                           List.rev
                             (Option.value
                                (Hashtbl.find_opt parts_by_message
                                   row.Duck_db.sm_id)
                                ~default:[]) ))
                       messages)))
  in
  Result.map
    (List.map (fun (row, parts_data) ->
         (row, decode_message_cells parts_data (duck_row_cells row))))
    rows

(* Phase 185: daemon decoded history (catch_up /
   unchecked ride it); same Invalid/stderr shapes. *)
let duck_decoded_messages_classified (store : t) session_id =
  match Duck_client.socket () with
  | None ->
      duck_decoded_messages_classified_embedded store session_id
  | Some sock ->
      let call = Duck_client.call store.path sock in
      let rows =
        match daemon_message_rows call with
        | Error e ->
            Printf.eprintf
              "session_message duck daemon: \
               catch_up_session_assets failed: %s\n%!"
              e.Duck_db.message;
            Error (Invalid e.Duck_db.message)
        | Ok messages -> (
            match daemon_part_rows call with
            | Error e ->
                Printf.eprintf
                  "session_part duck daemon: \
                   catch_up_session_assets failed: %s\n%!"
                  e.Duck_db.message;
                Error (Invalid e.Duck_db.message)
            | Ok parts ->
                let parts_by_message = Hashtbl.create 64 in
                List.iter
                  (fun part ->
                    let cur =
                      Option.value
                        (Hashtbl.find_opt parts_by_message
                           part.Duck_domain.sp_message_id)
                        ~default:[]
                    in
                    Hashtbl.replace parts_by_message
                      part.sp_message_id (part.sp_data :: cur))
                  (List.sort
                     (fun a b ->
                       match
                         String.compare a.Duck_domain.sp_message_id
                           b.sp_message_id
                       with
                       | 0 -> compare a.sp_ordinal b.sp_ordinal
                       | n -> n)
                     parts);
                Ok
                  (messages
                  |> List.filter (fun r ->
                         r.Duck_db.sm_session_id = session_id)
                  |> List.stable_sort (fun a b ->
                         compare a.Duck_db.sm_seq b.sm_seq)
                  |> List.map (fun row ->
                         ( row,
                           List.rev
                             (Option.value
                                (Hashtbl.find_opt parts_by_message
                                   row.Duck_db.sm_id)
                                ~default:[]) ))))
      in
      Result.map
        (List.map (fun (row, parts_data) ->
             (row, decode_message_cells parts_data (duck_row_cells row))))
        rows

let duck_decoded_messages (store : t) session_id =
  match duck_decoded_messages_classified store session_id with
  | Ok rows -> rows
  | Error _ -> []

let session_unchecked_message_ids store session_id =
  let directory, workspace_id = duck_session_location store session_id in
  let local = workspace_id = None in
  let home = Sys.getenv_opt "HOME" in
  duck_decoded_messages store session_id
  |> List.filter_map (fun (row, decoded) ->
         match decoded with
         | Error _ -> None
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
                          if not local then true
                          else
                            find_asset_file candidates
                            = Asset_unchecked)
                    drafts
             in
             if unchecked then Some row.Duck_db.sm_id else None)

let catch_up_session_assets store session_id =
  match duck_session_assets_classified store session_id with
  | Error _ as error -> error
  | Ok before -> (
  match duck_decoded_messages_classified store session_id with
  | Error _ as error -> error
  | Ok decoded ->
  let total_count = List.length decoded in
  let asset_max_seq =
    List.fold_left
      (fun acc row -> max acc row.asset_seq)
      (-1) before
    |> fun n -> if n < 0 then None else Some n
  in
  let message_max_seq =
    List.fold_left
      (fun acc (row, _) -> max acc row.Duck_db.sm_seq)
      (-1) decoded
    |> fun n -> if n < 0 then None else Some n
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
  let select follow_from =
    List.filter
      (fun (row, _) ->
        match follow_from with
        | Some max_seq -> row.Duck_db.sm_seq > max_seq
        | None -> true)
      decoded
  in
  let follow_from, selected =
    let selected = select follow_from in
    if
      selected = [] && follow_from <> None
      && session_unchecked_message_ids store session_id <> []
    then (None, select None)
    else (follow_from, selected)
  in
  let undecodable =
    List.exists (fun (_, decoded) -> Result.is_error decoded) selected
  in
  if selected = [] && follow_from <> None then begin
    (match asset_follow_watermark store session_id with
     | Some (max_seq, _) ->
         Hashtbl.replace asset_follow_watermarks
           ((store : t).path, session_id) (max_seq, total_count)
     | None -> ());
    Ok { added = []; updated = []; removed = [] }
  end
  else if selected = [] || undecodable then
    Ok { added = []; updated = []; removed = [] }
  else
    let prepared =
      List.filter_map
        (fun (row, decoded) ->
          match decoded with
          | Ok message ->
              Some
                ( row.Duck_db.sm_seq, message,
                  duck_asset_prepare store session_id message )
          | Error _ -> None)
        selected
    in
    let written =
      match Duck_client.socket () with
      | Some sock ->
          (* phase 185: daemon reindex, one transaction *)
          daemon_message_txn store sock "catch_up_session_assets"
            "session_asset" (fun call ->
              match daemon_asset_rows call with
              | Error e -> daemon_family_error "session_asset" e
              | Ok asset_rows -> (
                  let touches_blob =
                    List.exists
                      (fun (_, _, prepared) ->
                        List.exists
                          (fun (draft, _, _) ->
                            draft.Session_asset.hash <> None)
                          prepared.dap_items)
                      prepared
                  in
                  let blob_rows =
                    if not touches_blob then Ok []
                    else daemon_blob_v2_rows call
                  in
                  match blob_rows with
                  | Error e -> daemon_family_error "blob_v2" e
                  | Ok blob_rows ->
                      let delete_ops =
                        match follow_from with
                        | Some max_seq ->
                            asset_rows
                            |> List.filter (fun r ->
                                   r.Duck_domain.sa_session_id
                                   = session_id
                                   && r.sa_seq
                                      > Int64.of_int max_seq)
                            |> List.map (fun r ->
                                   Duck_client.delete_keys_op
                                     "session_asset"
                                     [ ("id",
                                        Duck_db.Text r.Duck_domain.sa_id)
                                     ])
                        | None ->
                            [ Duck_client.delete_keys_op
                                "session_asset"
                                [ ("session_id",
                                   Duck_db.Text session_id) ] ]
                      in
                      let put_ops =
                        List.fold_left
                          (fun acc (seq, message, prepared) ->
                            Result.bind acc (fun ops ->
                                match
                                  duck_asset_rows_gen
                                    (fun () -> Ok blob_rows)
                                    session_id seq message prepared
                                with
                                | Error e -> Error e
                                | Ok rows ->
                                    Ok
                                      (ops
                                      @ List.map
                                          (fun row ->
                                            Duck_client.replace_op
                                              "session_asset"
                                              [ "id" ]
                                              (Duck_domain
                                               .session_asset_cells
                                                 row))
                                          rows)))
                          (Ok []) prepared
                      in
                      (match put_ops with
                       | Error e -> daemon_family_error "blob_v2" e
                       | Ok put_ops -> (
                           match
                             Duck_client.apply call
                               (delete_ops @ put_ops)
                           with
                           | Ok () -> Ok (Ok ())
                           | Error e ->
                               daemon_family_error "session_asset" e))))
      | None ->
      duck_with store (fun state ->
          if state.broken <> None then
            Error (Invalid "duck backend broken")
          else
            (* phase 128: preflight the tables the reindex
               will touch before any delete/put, so a
               corrupt segment refuses with zero writes
               instead of an ignored delete, a plain put
               error, or asset rows with the blob link
               silently dropped.  blob_v2 is touched only
               when a prepared draft carries a hash. *)
            let touches_blob =
              List.exists
                (fun (_, _, prepared) ->
                  List.exists
                    (fun (draft, _, _) ->
                      draft.Session_asset.hash <> None)
                    prepared.dap_items)
                prepared
            in
            let preflight =
              match
                Duck_domain.session_asset_all_classified state.duck
              with
              | Error e ->
                  session_message_write_error "session_asset"
                    "catch_up_session_assets" e
              | Ok _ ->
                  if not touches_blob then Ok ()
                  else (
                    match
                      Duck_domain.blob_v2_all_classified state.duck
                    with
                    | Error e ->
                        session_message_write_error "blob_v2"
                          "catch_up_session_assets" e
                    | Ok _ -> Ok ())
            in
            match preflight with
            | Error _ as error -> error
            | Ok () -> (
                let deleted =
                  match follow_from with
                  | Some max_seq -> (
                      match
                        Duck_domain.session_asset_all_classified
                          state.duck
                      with
                      | Error e ->
                          session_message_write_error
                            "session_asset"
                            "catch_up_session_assets" e
                      | Ok rows ->
                          List.fold_left
                            (fun acc (r : Duck_domain.session_asset_row) ->
                              Result.bind acc (fun () ->
                                  if
                                    r.sa_session_id = session_id
                                    && r.sa_seq
                                       > Int64.of_int max_seq
                                  then
                                    match
                                      Duck_domain
                                      .session_asset_delete_classified
                                        state.duck r.sa_id
                                    with
                                    | Ok _ -> Ok ()
                                    | Error e ->
                                        session_message_write_error
                                          "session_asset"
                                          "catch_up_session_assets" e
                                  else Ok ()))
                            (Ok ()) rows)
                  | None -> (
                      match
                        Duck_domain
                        .session_asset_delete_session_classified
                          state.duck session_id
                      with
                      | Ok _ -> Ok ()
                      | Error e ->
                          session_message_write_error
                            "session_asset"
                            "catch_up_session_assets" e)
                in
                match deleted with
                | Error _ as error -> error
                | Ok () -> (
                    match
                      List.fold_left
                        (fun acc (seq, message, prepared) ->
                          Result.bind acc (fun () ->
                              match
                                duck_asset_rows_classified
                                  state.duck session_id seq message
                                  prepared
                              with
                              | Error e ->
                                  session_message_write_error
                                    "blob_v2"
                                    "catch_up_session_assets" e
                              | Ok rows ->
                                  List.fold_left
                                    (fun acc row ->
                                      Result.bind acc (fun () ->
                                          match
                                            Duck_domain
                                            .session_asset_put_classified
                                              state.duck row
                                          with
                                          | Ok () -> Ok ()
                                          | Error e ->
                                              session_message_write_error
                                                "session_asset"
                                                "catch_up_session_assets"
                                                e))
                                    (Ok ()) rows))
                        (Ok ()) prepared
                    with
                    | Ok () ->
                        Duck_backend.persist "session_asset" state;
                        Ok ()
                    | Error _ as error -> error)))
    in
    match written with
    | Error _ as error -> error
    | Ok () ->
        let max_seq =
          List.fold_left
            (fun acc (row, _) -> max acc row.Duck_db.sm_seq)
            (Option.value follow_from ~default:0)
            selected
        in
        Hashtbl.replace asset_follow_watermarks
          ((store : t).path, session_id) (max_seq, total_count);
        match duck_session_assets_classified store session_id with
        | Error _ as error -> error
        | Ok after ->
            let before_by_id =
              List.map (fun row -> (row.asset_id, row)) before
            in
            let after_ids =
              List.map (fun row -> row.asset_id) after
            in
            Ok
              { added =
                  List.filter
                    (fun row ->
                      not (List.mem_assoc row.asset_id before_by_id))
                    after;
                updated =
                  List.filter
                    (fun row ->
                      match
                        List.assoc_opt row.asset_id before_by_id
                      with
                      | Some old -> not (asset_row_equal old row)
                      | None -> false)
                    after;
                removed =
                  List.filter
                    (fun row ->
                      not (List.mem row.asset_id after_ids))
                    before })

let messages_sqlite store session_id ?(order = Session_store.Desc) ?limit ?type_ () =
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
    List.fold_right
      (fun row acc ->
        let* rest = acc in
        let* message = decode_message_row store row in
        Ok (message :: rest))
      rows (Ok [])

let get_message_sqlite store message_id =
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

let update_message_sqlite store session_id message =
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
    let data, parts = message_data_sql stored in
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
    Ok true

let delete_message_sqlite store message_id =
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
    Ok true


let messages_embedded store session_id ?(order = Session_store.Desc) ?limit ?type_ () =
  let* present = exists store "session_v2" session_id in
  if not present then Error (Not_found session_id)
  else
    let* rows =
      duck_with store (fun state ->
          if state.broken <> None then Ok []
          else
            match
              Duck_domain.session_part_list_session_classified
                state.duck session_id
            with
            | Error e ->
                session_message_read_error "session_part"
                  "messages" e
            | Ok parts -> (
                let parts_by_message = Hashtbl.create 64 in
                List.iter
                  (fun p ->
                    let cur =
                      Option.value
                        (Hashtbl.find_opt parts_by_message
                           p.Duck_domain.sp_message_id)
                        ~default:[]
                    in
                    Hashtbl.replace parts_by_message
                      p.sp_message_id (p.sp_data :: cur))
                  parts;
                match
                  Duck_domain.session_message_list_classified
                    state.duck session_id
                    ~desc:(order = Session_store.Desc) ?limit
                    ?type_ ()
                with
                | Error e ->
                    session_message_read_error
                      "session_message" "messages" e
                | Ok rows ->
                    Ok
                      (List.map
                         (fun row ->
                           ( row,
                             List.rev
                               (Option.value
                                  (Hashtbl.find_opt
                                     parts_by_message
                                     row.Duck_db.sm_id)
                                  ~default:[]) ))
                         rows)))
    in
    List.fold_right
      (fun (row, parts_data) acc ->
        let* rest = acc in
        let* message =
          decode_message_cells parts_data (duck_row_cells row)
        in
        Ok (message :: rest))
      rows (Ok [])

let get_message_embedded store message_id =
  duck_with store (fun state ->
      if state.broken <> None then Ok None
      else
        match
          Duck_domain.session_message_get_classified state.duck
            message_id
        with
        | Error e ->
            session_message_read_error "session_message"
              "get_message" e
        | Ok None -> Ok None
        | Ok (Some row) -> (
            match decode_duck_message_row state.duck row with
            | Error _ as e -> e
            | Ok message ->
                Ok (Some (row.sm_session_id, message))))

let update_message_embedded store session_id message =
  let existing =
    duck_with store (fun state ->
        if state.broken <> None then Ok None
        else
          match
            Duck_domain.session_message_get_classified state.duck
              (Message.id message)
          with
          | Error e ->
              session_message_write_error "session_message"
                "update_message" e
          | Ok None -> Ok None
          | Ok (Some row) -> (
              (* phase 127: update always rebuilds the
                 asset/blob_ref index, so preflight those
                 tables before any mutation *)
              match
                duck_second_phase_preflight state.duck
                  "update_message"
              with
              | Ok () -> Ok (Some row)
              | Error _ as e -> e))
  in
  match existing with
  | Error _ as e -> e
  | Ok None -> Ok false
  | Ok (Some row) ->
      let* stored, blobs = externalize_for_store store message in
      let old_hashes =
        duck_referenced_hashes store
          (fun (r : Duck_domain.blob_ref_v2_row) ->
            r.br2_message_id = Message.id message)
      in
      let now = now_ms () in
      let data, parts = message_data_sql stored in
      let part_rows =
        duck_part_rows session_id stored parts
          ~created:(Message.time_created message) ~updated:now
      in
      let updated =
        duck_with store (fun state ->
            if state.broken <> None then Error (Invalid "duck backend broken")
            else if not (duck_parts_valid part_rows) then
              (* rejected before any mutation: old message
                 and part rows stay whole *)
              Error
                (Invalid "session_part data over duck cell bound")
            else
              match
                ( Duck_domain.session_part_count_classified state.duck,
                  Duck_domain.session_part_list_message_classified
                    state.duck (Message.id stored) )
              with
              | Error e, _ | _, Error e ->
                  session_message_write_error "session_part"
                    "update_message" e
              | Ok count, Ok existing_parts
                when count - List.length existing_parts
                     + List.length part_rows
                     > Duck_db.max_rows ->
                  Error (Invalid "session_part over duck row bound")
              | Ok _, Ok _ -> (
                  match
                    Duck_domain.session_message_update_classified
                      state.duck ~session_id
                      ~id:(Message.id stored)
                      ~type_:(Message.type_name stored) ~updated:now
                      ~data
                  with
                  | Error e ->
                      session_message_write_error "session_message"
                        "update_message" e
                  | Ok changed -> (
                      if not changed then Ok changed
                      else
                        match
                          Duck_domain.session_part_replace_message_classified
                            state.duck
                            ~message_id:(Message.id stored) part_rows
                        with
                        | Ok () ->
                            Duck_backend.persist "session_message"
                              state;
                            Ok changed
                        | Error e ->
                            session_message_write_error
                              "session_part" "update_message" e)))
      in
      let* _changed = updated in
      let prepared = duck_asset_prepare store session_id stored in
      let* () =
        duck_with store (fun state ->
            if state.broken <> None then
              Error (Invalid "duck backend broken")
            else
              match
                Duck_domain.session_asset_delete_message_classified
                  state.duck (Message.id message)
              with
              | Error e ->
                  session_message_write_error "session_asset"
                    "update_message" e
              | Ok _ -> (
                  duck_release_refs state.duck
                    (fun (r : Duck_domain.blob_ref_v2_row) ->
                      r.br2_message_id = Message.id message);
                  match
                    duck_blob_refs store state.duck session_id
                      row.sm_seq stored blobs
                  with
                  | Error msg -> Error (Invalid msg)
                  | Ok () -> (
                      match
                        duck_asset_rows_classified state.duck
                          session_id row.sm_seq stored prepared
                      with
                      | Error e ->
                          session_message_write_error "blob_v2"
                            "update_message" e
                      | Ok rows -> (
                          match
                            List.fold_left
                              (fun acc r ->
                                Result.bind acc (fun () ->
                                    match
                                      Duck_domain
                                      .session_asset_put_classified
                                        state.duck r
                                    with
                                    | Ok () -> Ok ()
                                    | Error e ->
                                        session_message_write_error
                                          "session_asset"
                                          "update_message" e))
                              (Ok ()) rows
                          with
                          | Ok () ->
                              Duck_backend.persist
                                "session_asset" state;
                              Ok ()
                          | Error _ as e -> e))))
      in
      release_blob_files store old_hashes;
      Ok true

let delete_message_embedded store message_id =
  let existing =
    duck_with store (fun state ->
        if state.broken <> None then Ok None
        else
          match
            Duck_domain.session_message_get_classified state.duck
              message_id
          with
          | Error e ->
              session_message_write_error "session_message"
                "delete_message" e
          | Ok None -> Ok None
          | Ok (Some row) -> (
              (* phase 127: delete always runs the
                 asset/blob_ref cascade, so preflight
                 those tables before any mutation *)
              match
                duck_second_phase_preflight state.duck
                  "delete_message"
              with
              | Ok () -> Ok (Some row)
              | Error _ as e -> e))
  in
  match existing with
  | Error _ as e -> e
  | Ok None -> Ok false
  | Ok (Some _) ->
      let hashes =
        duck_referenced_hashes store
          (fun (r : Duck_domain.blob_ref_v2_row) ->
            r.br2_message_id = message_id)
      in
      let deleted =
        duck_with store (fun state ->
            if state.broken <> None then Error (Invalid "duck backend broken")
            else
              (* preflight the part segment before any
                 mutation: a corrupt segment refuses the
                 whole delete instead of being ignored
                 while the message row is deleted and
                 persisted *)
              match
                Duck_domain.session_part_list_message_classified
                  state.duck message_id
              with
              | Error e ->
                  session_message_write_error "session_part"
                    "delete_message" e
              | Ok _ -> (
                  match
                    Duck_domain.session_message_delete_classified
                      state.duck message_id
                  with
                  | Error e ->
                      session_message_write_error "session_message"
                        "delete_message" e
                  | Ok changed -> (
                      (* FK CASCADE compensation (phase 17) *)
                      match
                        Duck_domain.session_part_delete_message_classified
                          state.duck message_id
                      with
                      | Error e ->
                          session_message_write_error
                            "session_part" "delete_message" e
                      | Ok _ ->
                          if changed then
                            Duck_backend.persist "session_message"
                              state;
                          Ok changed)))
      in
      let* _changed = deleted in
      duck_with store (fun state ->
          if state.broken = None then begin
            (match
               Duck_domain.session_asset_delete_message_classified
                 state.duck message_id
             with
             | Ok _ -> ()
             | Error e ->
                 (* preflighted above; the message row is
                    already deleted and persisted, so keep
                    the Ok true shape and log loudly *)
                 if e.Duck_db.kind <> Duck_db.Other_error then
                   Printf.eprintf
                     "session_asset duck backend:                        delete_message failed: %s\n%!"
                     e.Duck_db.message);
            duck_release_refs state.duck
              (fun (r : Duck_domain.blob_ref_v2_row) ->
                r.br2_message_id = message_id);
            Duck_backend.persist "session_asset" state
          end);
      release_blob_files store hashes;
      Ok true

(* Phase 185: daemon message read/write faces. *)
let daemon_message_read_error family label
    (e : Duck_db.classified_error) =
  Printf.eprintf "%s duck daemon: %s failed: %s\n%!" family label
    e.Duck_db.message;
  Error (Sqlite_error e.Duck_db.message)

let daemon_parts_by_message parts =
  let tbl = Hashtbl.create 64 in
  List.iter
    (fun p ->
      let cur =
        Option.value
          (Hashtbl.find_opt tbl p.Duck_domain.sp_message_id)
          ~default:[]
      in
      Hashtbl.replace tbl p.sp_message_id (p.sp_data :: cur))
    (List.sort
       (fun a b ->
         match
           String.compare a.Duck_domain.sp_message_id b.sp_message_id
         with
         | 0 -> compare a.sp_ordinal b.sp_ordinal
         | n -> n)
       parts);
  tbl

let messages_daemon (store : t) sock session_id ?(order = Session_store.Desc)
    ?limit ?type_ () =
  let* present = exists store "session_v2" session_id in
  if not present then Error (Not_found session_id)
  else
    let call = Duck_client.call store.path sock in
    let* rows =
      match daemon_part_rows call with
      | Error e ->
          daemon_message_read_error "session_part" "messages" e
      | Ok parts -> (
          match daemon_message_rows call with
          | Error e ->
              daemon_message_read_error "session_message" "messages"
                e
          | Ok messages ->
              let parts_by_message = daemon_parts_by_message parts in
              let rows =
                messages
                |> List.filter (fun r ->
                       r.Duck_db.sm_session_id = session_id
                       && (match type_ with
                           | None -> true
                           | Some t -> r.sm_type = t))
                |> List.stable_sort (fun a b ->
                       compare a.Duck_db.sm_seq b.sm_seq)
              in
              let rows =
                if order = Session_store.Desc then List.rev rows
                else rows
              in
              let rows =
                match limit with
                | None -> rows
                | Some n ->
                    let rec take n = function
                      | [] -> []
                      | _ :: _ when n <= 0 -> []
                      | x :: rest -> x :: take (n - 1) rest
                    in
                    take n rows
              in
              Ok
                (List.map
                   (fun row ->
                     ( row,
                       List.rev
                         (Option.value
                            (Hashtbl.find_opt parts_by_message
                               row.Duck_db.sm_id)
                            ~default:[]) ))
                   rows))
    in
    List.fold_right
      (fun (row, parts_data) acc ->
        let* rest = acc in
        let* message =
          decode_message_cells parts_data (duck_row_cells row)
        in
        Ok (message :: rest))
      rows (Ok [])

let messages store session_id ?order ?limit ?type_ () =
  match Duck_client.socket () with
  | None -> messages_embedded store session_id ?order ?limit ?type_ ()
  | Some sock ->
      messages_daemon store sock session_id ?order ?limit ?type_ ()

let get_message store message_id =
  match Duck_client.socket () with
  | None -> get_message_embedded store message_id
  | Some sock ->
      let call = Duck_client.call store.path sock in
      (match daemon_message_rows call with
       | Error e ->
           daemon_message_read_error "session_message" "get_message"
             e
       | Ok messages -> (
           match
             List.find_opt
               (fun r -> r.Duck_db.sm_id = message_id)
               messages
           with
           | None -> Ok None
           | Some row -> (
               match daemon_part_rows call with
               | Error e ->
                   daemon_message_read_error "session_part"
                     "get_message" e
               | Ok parts ->
                   let parts_data =
                     parts
                     |> List.filter (fun p ->
                            p.Duck_domain.sp_message_id = message_id)
                     |> List.sort (fun a b ->
                            compare a.Duck_domain.sp_ordinal
                              b.sp_ordinal)
                     |> List.map (fun p -> p.Duck_domain.sp_data)
                   in
                   (match
                      decode_message_cells parts_data
                        (duck_row_cells row)
                    with
                    | Error _ as e -> e
                    | Ok message ->
                        Ok (Some (row.sm_session_id, message))))))

(* One daemon transaction for the whole update: existing
   row + second-phase preflight, part bound, message/part
   rewrite, asset delete, ref release, blob_ref/asset
   rebuild as one batch; blob files release after commit
   against the daemon catalog. *)
let update_message_daemon (store : t) sock session_id message =
  (* existing-row probe first, as embedded: a missing
     message is Ok false before any externalize staging *)
  let call = Duck_client.call store.path sock in
  match daemon_message_rows call with
  | Error e ->
      session_message_write_error "session_message"
        "update_message" e
  | Ok messages
    when not
           (List.exists
              (fun r -> r.Duck_db.sm_id = Message.id message)
              messages) ->
      Ok false
  | Ok _ ->
  let* stored, blobs = externalize_for_store store message in
  let prepared = duck_asset_prepare store session_id stored in
  let now = now_ms () in
  let data, parts = message_data_sql stored in
  let part_rows =
    duck_part_rows session_id stored parts
      ~created:(Message.time_created message) ~updated:now
  in
  if not (duck_parts_valid part_rows) then
    Error (Invalid "session_part data over duck cell bound")
  else
    let* outcome =
      daemon_message_txn store sock "update_message"
        "session_message" (fun call ->
          match daemon_message_rows call with
          | Error e -> daemon_family_error "session_message" e
          | Ok messages -> (
              match
                List.find_opt
                  (fun r -> r.Duck_db.sm_id = Message.id message)
                  messages
              with
              | None -> Ok (Ok None)
              | Some row -> (
                  match daemon_second_phase call with
                  | Error (family, e) -> daemon_family_error family e
                  | Ok (blob_rows, ref_rows, asset_rows) -> (
                      match daemon_part_rows call with
                      | Error e ->
                          daemon_family_error "session_part" e
                      | Ok existing_parts ->
                          let old_parts =
                            List.length
                              (List.filter
                                 (fun p ->
                                   p.Duck_domain.sp_message_id
                                   = Message.id stored)
                                 existing_parts)
                          in
                          if
                            List.length existing_parts - old_parts
                            + List.length part_rows
                            > Duck_db.max_rows
                          then
                            daemon_family_error "session_part"
                              (Duck_db.classified
                                 Duck_db.Other_error
                                 "session_part over duck row bound")
                          else
                            let pred (r : Duck_domain.blob_ref_v2_row) =
                              r.br2_message_id = Message.id message
                            in
                            let old_hashes =
                              daemon_referenced_hashes blob_rows
                                ref_rows pred
                            in
                            let assets_left =
                              List.filter
                                (fun a ->
                                  a.Duck_domain.sa_message_id
                                  <> Message.id message)
                                asset_rows
                            in
                            let release_ops, blob_rows, ref_rows =
                              daemon_release_ref_ops blob_rows
                                ref_rows assets_left pred
                            in
                            (match
                               daemon_blob_ref_ops store session_id
                                 row.sm_seq stored blobs blob_rows
                                 ref_rows
                             with
                             | Error e ->
                                 daemon_family_error "blob_v2" e
                             | Ok (ref_ops, blob_rows) -> (
                                 match
                                   duck_asset_rows_gen
                                     (fun () -> Ok blob_rows)
                                     session_id row.sm_seq stored
                                     prepared
                                 with
                                 | Error e ->
                                     daemon_family_error "blob_v2" e
                                 | Ok asset_new ->
                                     let message_ops =
                                       if
                                         row.sm_session_id
                                         = session_id
                                       then
                                         [ Duck_client.replace_op
                                             "session_message"
                                             [ "id" ]
                                             (Duck_db
                                              .session_message_cells
                                                { row with
                                                  sm_type =
                                                    Message
                                                    .type_name
                                                      stored;
                                                  sm_updated = now;
                                                  sm_data = data }) ]
                                       else []
                                     in
                                     let ops =
                                       message_ops
                                       @ [ Duck_client
                                           .delete_keys_op
                                             "session_part"
                                             [ ("message_id",
                                                Duck_db.Text
                                                  (Message.id
                                                     stored)) ] ]
                                       @ List.map
                                           (fun r ->
                                             Duck_client.put_op
                                               "session_part"
                                               (Duck_domain
                                                .session_part_cells
                                                  r))
                                           part_rows
                                       @ [ Duck_client
                                           .delete_keys_op
                                             "session_asset"
                                             [ ("message_id",
                                                Duck_db.Text
                                                  (Message.id
                                                     message)) ] ]
                                       @ release_ops @ ref_ops
                                       @ List.map
                                           (fun r ->
                                             Duck_client.replace_op
                                               "session_asset"
                                               [ "id" ]
                                               (Duck_domain
                                                .session_asset_cells
                                                  r))
                                           asset_new
                                     in
                                     (match
                                        Duck_client.apply call ops
                                      with
                                      | Ok () ->
                                          Ok (Ok (Some old_hashes))
                                      | Error e ->
                                          daemon_family_error
                                            "session_message" e)))))))
    in
    (match outcome with
     | None -> Ok false
     | Some old_hashes ->
         release_blob_files store old_hashes;
         Ok true)

let update_message store session_id message =
  match Duck_client.socket () with
  | None -> update_message_embedded store session_id message
  | Some sock -> update_message_daemon store sock session_id message

let delete_message_daemon (store : t) sock message_id =
  let* outcome =
    daemon_message_txn store sock "delete_message"
      "session_message" (fun call ->
        match daemon_message_rows call with
        | Error e -> daemon_family_error "session_message" e
        | Ok messages -> (
            match
              List.find_opt
                (fun r -> r.Duck_db.sm_id = message_id)
                messages
            with
            | None -> Ok (Ok None)
            | Some _row -> (
                match daemon_second_phase call with
                | Error (family, e) -> daemon_family_error family e
                | Ok (blob_rows, ref_rows, asset_rows) -> (
                    match daemon_part_rows call with
                    | Error e ->
                        daemon_family_error "session_part" e
                    | Ok _parts ->
                        let pred (r : Duck_domain.blob_ref_v2_row) =
                          r.br2_message_id = message_id
                        in
                        let hashes =
                          daemon_referenced_hashes blob_rows ref_rows
                            pred
                        in
                        let assets_left =
                          List.filter
                            (fun a ->
                              a.Duck_domain.sa_message_id <> message_id)
                            asset_rows
                        in
                        let release_ops, _, _ =
                          daemon_release_ref_ops blob_rows ref_rows
                            assets_left pred
                        in
                        let ops =
                          Duck_client.delete_keys_op "session_asset"
                            [ ("message_id", Duck_db.Text message_id) ]
                          :: release_ops
                          @ [ Duck_client.delete_keys_op
                                "session_part"
                                [ ("message_id",
                                   Duck_db.Text message_id) ];
                              Duck_client.delete_keys_op
                                "session_message"
                                [ ("id", Duck_db.Text message_id) ]
                            ]
                        in
                        (match Duck_client.apply call ops with
                         | Ok () -> Ok (Ok (Some hashes))
                         | Error e ->
                             daemon_family_error "session_message"
                               e)))))
  in
  match outcome with
  | None -> Ok false
  | Some hashes ->
      release_blob_files store hashes;
      Ok true

let delete_message store message_id =
  match Duck_client.socket () with
  | None -> delete_message_embedded store message_id
  | Some sock -> delete_message_daemon store sock message_id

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
let save_session_sqlite store ?location (session : Session.t) =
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
              | Ok (stored, blobs) -> Ok ((seq, stored, blobs) :: items)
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
             (fun (seq, stored, blobs) ->
               message_insert_sql session_id seq stored ^ "\n"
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
    Ok session


(* Duck save_session, phase 44: sync instead of wholesale
   rewrite.  Until phase 43 the duck path deleted and
   reinserted the whole history (message + part rows, then
   asset/blob-ref indexes) on every save and persisted
   twice; the journal of a full rewrite outgrew the
   snapshot, so every turn settle also paid a snapshot
   compaction -- measured ~1.05ms per history message per
   save even when nothing changed (500 messages / 2KB:
   0.55s, 2000: 2.14s), where the sqlite path has been
   incremental since 0.1.57.  The sync path below mirrors
   the sqlite classification (physical-identity cache for
   unchanged, seq-only moves, changed/deleted/added) but
   classifies against the actual duck rows of this
   session, so the wholesale end state is preserved:
   rows absent from the history are deleted even on a
   cache miss, and a cache-miss message whose encoded row
   and part rows already match is not rewritten (resume
   after restart).  Changed/added/seq-only message rows
   go through [Duck_db.upsert_changed_rows] as one keyed
   batch; only touched messages get part/asset/blob-ref
   rebuilds; one persist at the end, none when nothing
   changed.  Asset/blob-ref refresh therefore happens
   only for changed messages, exactly like the sqlite
   incremental save.  Classification reads a snapshot
   under the duck lock, preparation (externalize, asset
   file checks) runs outside it, and the mutation lock
   re-reads and compares: any concurrent change to this
   session's message/asset/ref rows (or table row counts)
   in between, a candidate id owned by another session,
   or a keyed-batch rejection falls back to the legacy
   wholesale rewrite [save_session_duck_full], which
   resets the session to the desired history regardless
   of partial sync writes.  Pre-validation (duplicate
   ids, cell/row bounds, foreign part rows) still runs
   before any mutation on both paths. *)
let save_session_duck_full store (session : Session.t) =
  (* legacy wholesale rewrite; caller already ran
     [put_session].  Phase 129: classified twins -- a
     corrupt message/part/asset/ref/blob segment refuses
     before any mutation (second-phase preflight first,
     since the message phase persists before the asset
     phase), never a blind rewrite over zero-read rows or
     a persisted partial cascade. *)
  let session_id = session.Session.id in
  let history = Session.history session in
  let* stored_history =
    List.fold_left
      (fun acc message ->
        match acc with
        | Error _ as e -> e
        | Ok items -> (
            match externalize_for_store store message with
            | Ok (stored, blobs) -> Ok ((stored, blobs) :: items)
            | Error _ as e -> e))
      (Ok []) history
    |> Result.map List.rev
  in
  let indexed =
    List.mapi (fun seq (stored, blobs) -> (seq, stored, blobs)) stored_history
  in
  (* envelope + split part rows per message (phase 17),
     prepared before the duck lock so validation below is
     pure bounds/PK checks *)
  let prepared =
    List.map
      (fun (seq, stored, _) ->
        let data, parts = message_data_sql stored in
        let created = Message.time_created stored in
        ( seq, stored, data,
          duck_part_rows session_id stored parts ~created
            ~updated:created ))
      indexed
  in
  (* asset preparation before the first persist (phase
     129): preserved rows are the pre-delete asset rows
     either way, and the preflight below needs the draft
     shapes to decide whether blob_v2 will be touched *)
  let asset_prepared =
    let batch =
      duck_asset_prepare_batch store session_id
        (List.map (fun (_, stored, _) -> stored) indexed)
    in
    List.map2
      (fun (seq, stored, blobs) prepared -> (seq, stored, blobs, prepared))
      indexed batch
  in
  let need_blob =
    List.exists
      (fun (_, stored, _, prepared) ->
        Session_blob.refs_of stored <> []
        || List.exists
             (fun (draft, _, _) ->
               draft.Session_asset.hash <> None)
             prepared.dap_items)
      asset_prepared
  in
  let* () =
    duck_with store (fun state ->
        if state.broken <> None then
          Error (Invalid "duck backend broken")
        else
          duck_save_second_phase_preflight store state.duck
            ~release_pred:
              (Some
                 (fun (r : Duck_domain.blob_ref_v2_row) ->
                   r.br2_session_id = session_id))
            ~need_blob)
  in
  let written =
    duck_with store (fun state ->
        if state.broken <> None then Error (Invalid "duck backend broken")
        else
          match
            ( Duck_domain.session_message_all_classified state.duck,
              Duck_domain.session_part_all_classified state.duck )
          with
          | Error e, _ ->
              save_session_write_error store "session_message" e
          | _, Error e ->
              save_session_write_error store "session_part" e
          | Ok existing, Ok existing_parts ->
              let others =
                List.length
                  (List.filter
                     (fun r -> r.Duck_db.sm_session_id <> session_id)
                     existing)
              in
              let other_parts =
                List.length
                  (List.filter
                     (fun r -> r.Duck_domain.sp_session_id <> session_id)
                     existing_parts)
              in
              let new_parts =
                List.concat_map (fun (_, _, _, rows) -> rows) prepared
              in
              let ids =
                List.map (fun (_, stored, _, _) -> Message.id stored)
                  prepared
              in
              let duplicate_ids =
                List.length (List.sort_uniq String.compare ids)
                <> List.length ids
              in
              let foreign_parts =
                List.exists
                  (fun r ->
                    r.Duck_domain.sp_session_id <> session_id
                    && List.mem r.sp_message_id ids)
                  existing_parts
              in
              if others + List.length indexed > Duck_db.max_rows then
                Error (Invalid "session_message over duck row bound")
              else if
                List.exists
                  (fun (_, stored, data, _) ->
                    String.length data > Duck_db.max_cell_bytes
                    || String.length (Message.id stored)
                       > Duck_db.max_cell_bytes
                    || String.length (Message.type_name stored)
                       > Duck_db.max_cell_bytes)
                  prepared
              then
                Error
                  (Invalid "session_message data over duck cell bound")
              else if not (duck_parts_valid new_parts) then
                Error (Invalid "session_part data over duck cell bound")
              else if
                other_parts + List.length new_parts > Duck_db.max_rows
              then Error (Invalid "session_part over duck row bound")
              else if duplicate_ids then
                Error (Invalid "session_message id exists in history")
              else if foreign_parts then
                Error
                  (Invalid
                     "session_part rows exist for another session")
              else
                let delete_old =
                  Result.bind
                    (match
                       Duck_domain.session_message_delete_session_classified
                         state.duck session_id
                     with
                     | Ok _ -> Ok ()
                     | Error e ->
                         save_session_write_error store
                           "session_message" e)
                    (fun () ->
                      match
                        Duck_domain.session_part_delete_session_classified
                          state.duck session_id
                      with
                      | Ok _ -> Ok ()
                      | Error e ->
                          save_session_write_error store
                            "session_part" e)
                in
                match delete_old with
                | Error _ as e -> e
                | Ok () -> (
                    let result =
                      List.fold_left
                        (fun acc (seq, stored, data, part_rows) ->
                          match acc with
                          | Error _ as e -> e
                          | Ok () -> (
                              match
                                Duck_domain
                                .session_message_insert_unchecked_classified
                                  state.duck
                                  { Duck_db.sm_id = Message.id stored;
                                    sm_session_id = session_id;
                                    sm_type = Message.type_name stored;
                                    sm_seq = seq;
                                    sm_created =
                                      Message.time_created stored;
                                    sm_updated =
                                      Message.time_created stored;
                                    sm_data = data }
                              with
                              | Ok () -> (
                                  match
                                    duck_insert_parts_classified
                                      state.duck part_rows
                                  with
                                  | Ok () -> Ok ()
                                  | Error e ->
                                      save_session_write_error store
                                        "session_part" e)
                              | Error e ->
                                  save_session_write_error store
                                    "session_message" e))
                        (Ok ()) prepared
                    in
                    match result with
                    | Ok () ->
                        Duck_backend.persist "session_message" state;
                        Ok ()
                    | Error _ as e -> e))
  in
  let* () = written in
  let old_hashes =
    duck_referenced_hashes store
      (fun (r : Duck_domain.blob_ref_v2_row) ->
        r.br2_session_id = session_id)
  in
  let* () =
    duck_with store (fun state ->
        if state.broken <> None then
          Error (Invalid "duck backend broken")
        else
          let delete_assets =
            match
              Duck_domain.session_asset_delete_session_classified
                state.duck session_id
            with
            | Ok _ -> (
                match
                  duck_release_refs_classified state.duck
                    (fun (r : Duck_domain.blob_ref_v2_row) ->
                      r.br2_session_id = session_id)
                with
                | Ok () -> Ok ()
                | Error (family, _, e) ->
                    save_session_write_error store family e)
            | Error e ->
                save_session_write_error store "session_asset" e
          in
          match delete_assets with
          | Error _ as e -> e
          | Ok () -> (
              match
                List.fold_left
                  (fun acc (seq, stored, blobs, prepared) ->
                    Result.bind acc (fun () ->
                        Result.bind
                          (match
                             duck_blob_refs store state.duck
                               session_id seq stored blobs
                           with
                           | Ok () -> Ok ()
                           | Error msg -> Error (Invalid msg))
                          (fun () ->
                            match
                              duck_asset_rows_classified state.duck
                                session_id seq stored prepared
                            with
                            | Error e ->
                                save_session_write_error store
                                  "blob_v2" e
                            | Ok rows ->
                                List.fold_left
                                  (fun acc row ->
                                    Result.bind acc (fun () ->
                                        match
                                          Duck_domain
                                          .session_asset_put_classified
                                            state.duck row
                                        with
                                        | Ok () -> Ok ()
                                        | Error e ->
                                            save_session_write_error
                                              store "session_asset" e))
                                  (Ok ()) rows)))
                  (Ok ()) asset_prepared
              with
              | Ok () ->
                  Duck_backend.persist "session_asset" state;
                  Ok ()
              | Error _ as e -> e))
  in
  let cache = Hashtbl.create 64 in
  List.iteri
    (fun seq message ->
      Hashtbl.replace cache (Message.id message) (message, seq))
    history;
  Hashtbl.replace store.saved_messages session_id cache;
  release_blob_files store old_hashes;
  Ok session

(* One changed/added message prepared outside the duck lock
   for the phase-44 sync save. *)
type duck_save_prepared = {
  dsp_seq : int;
  dsp_stored : Message.t;
  dsp_blobs : Session_blob.blob list;
  dsp_row : Duck_db.session_message_row;
  dsp_part_rows : Duck_domain.session_part_row list;
  dsp_asset_prepared : duck_asset_prepared option;
}

type duck_save_class =
  | Dsc_unchanged
  | Dsc_seq_only of Duck_db.session_message_row
  | Dsc_write of duck_save_prepared * bool (* added? *)

(* Phase 47: tables whose mutation invalidates a
   save_session classification snapshot / stamp. *)
let duck_save_stamp_tables =
  [ "session_message"; "session_part"; "session_asset";
    "blob_ref_v2"; "blob_v2" ]

let duck_stamp_of_state state =
  (state.Duck_backend.duck,
   Duck_db.mutation_stamp state.Duck_backend.duck
     duck_save_stamp_tables)

(* Shared sync mutation for save_session (phase 44,
   extracted phase 47 so the prepend fast path and the
   full classification path apply identical writes):
   epoch recheck, part bound/foreign pre-check, one
   keyed batch for message rows, touched part/asset/ref
   rebuilds, seq-only stamps, one persist.  [`Done]
   carries the post-mutation stamp for the next save. *)
let duck_save_apply store session_id stamp part_total
    deleted writes seq_only =
  let seq_by_id = Hashtbl.create 16 in
  List.iter
    (fun (r : Duck_db.session_message_row) ->
      Hashtbl.replace seq_by_id r.sm_id r.sm_seq)
    seq_only;
  (* Phase 129: which second-phase tables this sync will
     touch (asset/ref maintenance for deleted/changed
     rows, blob refs or asset drafts on writes, seq-only
     asset/ref stamps); preflighted under the lock before
     any mutation so a corrupt segment refuses with zero
     writes instead of a persisted partial sync.  A
     text-only added write touches none of them. *)
  let changed_ids =
    deleted
    @ List.filter_map
        (fun (p, added) ->
          if added then None else Some p.dsp_row.sm_id)
        writes
  in
  let write_drafts p =
    match p.dsp_asset_prepared with
    | Some prepared -> prepared.dap_items
    | None -> []
  in
  let need_second =
    changed_ids <> [] || seq_only <> []
    || List.exists
         (fun (p, _) ->
           Session_blob.refs_of p.dsp_stored <> []
           || write_drafts p <> [])
         writes
  in
  let need_blob =
    List.exists
      (fun (p, _) ->
        Session_blob.refs_of p.dsp_stored <> []
        || List.exists
             (fun (draft, _, _) ->
               draft.Session_asset.hash <> None)
             (write_drafts p))
      writes
  in
  let outcome =
    duck_with store (fun state ->
        if state.broken <> None then
          Error (Invalid "duck backend broken")
        else
          let duck = state.duck in
          (* phase 47: concurrent-change recheck by
             mutation stamp instead of re-listing and
             structurally comparing every message/asset/ref
             row of the session; any journaled write to a
             relevant table (or a reload, a fresh duck
             value) since classification falls back *)
          if
            state.duck != fst stamp
            || Duck_db.mutation_stamp duck duck_save_stamp_tables
               <> snd stamp
          then Ok `Fallback
          else
            let preflight =
              if not need_second then Ok ()
              else
                duck_save_second_phase_preflight store duck
                  ~release_pred:
                    (if changed_ids = [] then None
                     else
                       Some
                         (fun (r : Duck_domain.blob_ref_v2_row) ->
                           List.mem r.br2_message_id changed_ids))
                  ~need_blob
            in
            match preflight with
            | Error _ as e -> e
            | Ok () -> (
                (* part bound + foreign part rows, before
                   any mutation; phase 129 classified reads
                   (a corrupt part segment is not zero
                   parts) *)
                let part_delta = ref 0 in
                let foreign_parts = ref false in
                let part_reads =
                  let read id =
                    match
                      Duck_domain.session_part_list_message_classified
                        duck id
                    with
                    | Ok rows -> Ok rows
                    | Error e ->
                        save_session_write_error store
                          "session_part" e
                  in
                  Result.bind
                    (List.fold_left
                       (fun acc id ->
                         Result.bind acc (fun () ->
                             Result.map
                               (fun rows ->
                                 part_delta :=
                                   !part_delta - List.length rows)
                               (read id)))
                       (Ok ()) deleted)
                    (fun () ->
                      List.fold_left
                        (fun acc (p, added) ->
                          Result.bind acc (fun () ->
                              Result.map
                                (fun rows ->
                                  if
                                    List.exists
                                      (fun
                                        (r :
                                          Duck_domain.session_part_row) ->
                                        r.sp_session_id <> session_id)
                                      rows
                                  then foreign_parts := true;
                                  part_delta :=
                                    !part_delta
                                    - (if added then 0
                                       else List.length rows)
                                    + List.length p.dsp_part_rows)
                                (read p.dsp_row.sm_id)))
                        (Ok ()) writes)
                in
                match part_reads with
                | Error _ as e -> e
                | Ok () ->
                    if !foreign_parts then
                      Error
                        (Invalid
                           "session_part rows exist for another session")
                    else if part_total + !part_delta > Duck_db.max_rows
                    then
                      Error
                        (Invalid "session_part over duck row bound")
                    else
                      (* 1. message rows: one keyed batch for
                         changed/added/seq-only; a caller-shape
                         rejection (Other_error) keeps the
                         historical fallback, a storage failure
                         refuses *)
                      let candidates =
                        List.map
                          (fun (p, _) ->
                            Duck_db.session_message_cells p.dsp_row)
                          writes
                        @ List.map Duck_db.session_message_cells
                            seq_only
                      in
                      let step1 =
                        match candidates with
                        | [] -> Ok `Applied
                        | _ -> (
                            match
                              Duck_db.upsert_changed_rows_classified
                                duck "session_message" "id"
                                candidates
                            with
                            | Ok _ -> Ok `Applied
                            | Error e
                              when e.Duck_db.kind
                                   = Duck_db.Other_error ->
                                Ok `Fallback_marker
                            | Error e ->
                                save_session_write_error store
                                  "session_message" e)
                      in
                      match step1 with
                      | Error _ as e -> e
                      | Ok `Fallback_marker -> Ok `Fallback
                      | Ok `Applied -> (
                          (* 2. deleted + changed indexes,
                             parts, refs, assets for touched
                             messages *)
                          let release id =
                            match
                              duck_release_refs_classified duck
                                (fun (r : Duck_domain.blob_ref_v2_row) ->
                                  r.br2_message_id = id)
                            with
                            | Ok () -> Ok ()
                            | Error (family, _, e) ->
                                save_session_write_error store
                                  family e
                          in
                          let delete_assets id =
                            match
                              Duck_domain
                              .session_asset_delete_message_classified
                                duck id
                            with
                            | Ok _ -> release id
                            | Error e ->
                                save_session_write_error store
                                  "session_asset" e
                          in
                          let apply_touched () =
                            let rec go = function
                              | [] -> Ok ()
                              | id :: rest ->
                                  Result.bind (delete_assets id)
                                    (fun () ->
                                      Result.bind
                                        (match
                                           Duck_domain
                                           .session_message_delete_classified
                                             duck id
                                         with
                                         | Ok _ -> Ok ()
                                         | Error e ->
                                             save_session_write_error
                                               store
                                               "session_message" e)
                                        (fun () -> go rest))
                            in
                            match go deleted with
                            | Error _ as e -> e
                            | Ok () ->
                                List.fold_left
                                  (fun acc (p, added) ->
                                    Result.bind acc (fun () ->
                                        Result.bind
                                          (if added then Ok ()
                                           else
                                             delete_assets
                                               p.dsp_row.sm_id)
                                          (fun () ->
                                            Result.bind
                                              (match
                                                 if added then
                                                   duck_insert_parts_classified
                                                     duck
                                                     p.dsp_part_rows
                                                 else
                                                   Duck_domain
                                                   .session_part_replace_message_classified
                                                     duck
                                                     ~message_id:
                                                       p.dsp_row.sm_id
                                                     p.dsp_part_rows
                                               with
                                               | Ok () -> Ok ()
                                               | Error e ->
                                                   save_session_write_error
                                                     store
                                                     "session_part" e)
                                              (fun () ->
                                                Result.bind
                                                  (match
                                                     duck_blob_refs
                                                       store duck
                                                       session_id
                                                       p.dsp_seq
                                                       p.dsp_stored
                                                       p.dsp_blobs
                                                   with
                                                   | Ok () -> Ok ()
                                                   | Error msg ->
                                                       Error
                                                         (Invalid msg))
                                                  (fun () ->
                                                    match
                                                      duck_asset_rows_classified
                                                        duck session_id
                                                        p.dsp_seq
                                                        p.dsp_stored
                                                        (Option.get
                                                           p
                                                           .dsp_asset_prepared)
                                                    with
                                                    | Error e ->
                                                        save_session_write_error
                                                          store
                                                          "blob_v2" e
                                                    | Ok rows ->
                                                        List.fold_left
                                                          (fun acc row ->
                                                            Result.bind
                                                              acc
                                                              (fun () ->
                                                                match
                                                                  Duck_domain
                                                                  .session_asset_put_classified
                                                                    duck
                                                                    row
                                                                with
                                                                | Ok () ->
                                                                    Ok ()
                                                                | Error e ->
                                                                    save_session_write_error
                                                                      store
                                                                      "session_asset"
                                                                      e))
                                                          (Ok ()) rows)))))
                                  (Ok ()) writes
                          in
                          match apply_touched () with
                          | Error _ as e -> e
                          | Ok () -> (
                              (* 3. seq-only asset/ref seq
                                 stamps *)
                              let step3 =
                                if seq_only = [] then Ok ()
                                else
                                  match
                                    Duck_domain
                                    .session_asset_list_session_classified
                                      duck session_id
                                  with
                                  | Error e ->
                                      save_session_write_error
                                        store "session_asset" e
                                  | Ok assets -> (
                                      let asset_candidates =
                                        List.filter_map
                                          (fun
                                            (a :
                                              Duck_domain
                                              .session_asset_row) ->
                                            match
                                              Hashtbl.find_opt
                                                seq_by_id
                                                a.sa_message_id
                                            with
                                            | Some seq
                                              when a.sa_seq
                                                   <> Int64.of_int
                                                        seq ->
                                                Some
                                                  (Duck_domain
                                                   .session_asset_cells
                                                     { a with
                                                       sa_seq =
                                                         Int64.of_int
                                                           seq })
                                            | _ -> None)
                                          assets
                                      in
                                      match asset_candidates with
                                      | [] -> Ok ()
                                      | _ -> (
                                          match
                                            Duck_db
                                            .upsert_changed_rows_classified
                                              duck "session_asset"
                                              "id" asset_candidates
                                          with
                                          | Ok _ -> Ok ()
                                          | Error e ->
                                              save_session_write_error
                                                store "session_asset"
                                                e))
                              in
                              match step3 with
                              | Error _ as e -> e
                              | Ok () -> (
                                  let step4 =
                                    if seq_only = [] then Ok ()
                                    else
                                      match
                                        Duck_domain
                                        .blob_ref_v2_list_session_classified
                                          duck session_id
                                      with
                                      | Error e ->
                                          save_session_write_error
                                            store "blob_ref_v2" e
                                      | Ok refs ->
                                          List.fold_left
                                            (fun acc
                                              (r :
                                                Duck_domain
                                                .blob_ref_v2_row) ->
                                              Result.bind acc
                                                (fun () ->
                                                  match
                                                    Hashtbl.find_opt
                                                      seq_by_id
                                                      r.br2_message_id
                                                  with
                                                  | Some seq
                                                    when r.br2_seq
                                                         <> Int64
                                                            .of_int
                                                              seq -> (
                                                      match
                                                        Duck_domain
                                                        .blob_ref_v2_put_classified
                                                          duck
                                                          { r with
                                                            br2_seq =
                                                              Int64
                                                              .of_int
                                                                seq }
                                                      with
                                                      | Ok () -> Ok ()
                                                      | Error e ->
                                                          save_session_write_error
                                                            store
                                                            "blob_ref_v2"
                                                            e)
                                                  | _ -> Ok ()))
                                            (Ok ()) refs
                                  in
                                  match step4 with
                                  | Error _ as e -> e
                                  | Ok () ->
                                      (* Phase 46: unconditional
                                         -- [Duck_db.save]
                                         no-ops on an empty
                                         journal, and a
                                         session-row-only change
                                         (title/tokens) must
                                         flush here, in the same
                                         fsync as any message
                                         batch. *)
                                      Duck_backend.persist
                                        "session_message" state;
                                      Ok
                                        (`Done
                                           ( state.duck,
                                             Duck_db.mutation_stamp
                                               duck
                                               duck_save_stamp_tables )))))))
  in
  outcome

(* Phase 47 prepend fast path candidate: the recorded
   stamp still matches and the current [messages_rev]
   only prepends new messages to the exact list last
   saved/loaded.  Returns the cache, the prepended
   segment in chronological (seq, message) order, and
   the saved length.  Anything else (reload, relevant
   write since, truncation, middle edit, cache drift)
   is [None] and the full classification runs. *)
let duck_fast_candidate store (session : Session.t) =
  let session_id = session.Session.id in
  match
    ( Hashtbl.find_opt store.saved_duck_stamp session_id,
      Hashtbl.find_opt store.saved_messages session_id )
  with
  | Some (db0, stamp0, saved_rev, saved_len), Some cache
    when Hashtbl.length cache = saved_len ->
      let rec walk acc = function
        | rev when rev == saved_rev -> Some acc
        | [] -> None
        | message :: rest -> walk (message :: acc) rest
      in
      (match walk [] session.Session.messages_rev with
       | None -> None
       | Some segment_rev ->
           (* segment_rev is chronological: walk consed
              newest-first prepends onto acc *)
           let segment =
             List.mapi
               (fun i message -> (saved_len + i, message))
               segment_rev
           in
           let stamp_ok =
             duck_with store (fun state ->
                 state.broken = None && state.duck == db0
                 && Duck_db.mutation_stamp state.duck
                      duck_save_stamp_tables
                    = stamp0)
           in
           if stamp_ok then Some (cache, segment, saved_len)
           else None)
  | _ -> None

(* Phase 47 fast attempt, after put_session has journaled
   the session row (phase 46 merge preserved): classify
   only the prepended segment.  [None] means fall through
   to the full classification (an existing row for a
   segment id, or a concurrent change the apply recheck
   caught); [Some] is the save result. *)
let save_session_duck_fast store (session : Session.t) rev0
    (cache, segment, saved_len) =
  let session_id = session.Session.id in
  let seen = Hashtbl.create 16 in
  let duplicate =
    List.exists
      (fun (_, message) ->
        let id = Message.id message in
        if Hashtbl.mem cache id || Hashtbl.mem seen id then true
        else begin
          Hashtbl.replace seen id ();
          false
        end)
      segment
  in
  if duplicate then
    Some (Error (Invalid "session_message id exists in history"))
  else
    let probe =
      duck_with store (fun state ->
          if state.broken <> None then
            Error (Invalid "duck backend broken")
          else
            let duck = state.duck in
            (* phase 129 classified probe: a corrupt
               message segment is not "id absent", a
               corrupt part segment is not zero parts;
               table_row_count is in-memory metadata and
               loads no segment *)
            let rec exists = function
              | [] -> Ok false
              | (_, message) :: rest -> (
                  match
                    Duck_domain.session_message_get_classified duck
                      (Message.id message)
                  with
                  | Error e ->
                      save_session_write_error store
                        "session_message" e
                  | Ok (Some _) -> Ok true
                  | Ok None -> exists rest)
            in
            match exists segment with
            | Error _ as e -> e
            | Ok true -> Ok None
            | Ok false -> (
                match Duck_domain.session_part_count_classified duck with
                | Error e ->
                    save_session_write_error store "session_part" e
                | Ok part_total ->
                    Ok
                      (Some
                         ( Duck_db.table_row_count duck
                             "session_message",
                           part_total, duck_stamp_of_state state ))))
    in
    match probe with
    | Error _ as e -> Some e
    | Ok None -> None
    | Ok (Some (msg_total, part_total, stamp)) -> (
        let encode seq message =
          match externalize_for_store store message with
          | Error _ as e -> e
          | Ok (stored, blobs) ->
              let data, parts = message_data_sql stored in
              let created = Message.time_created stored in
              Ok
                { dsp_seq = seq;
                  dsp_stored = stored;
                  dsp_blobs = blobs;
                  dsp_row =
                    { Duck_db.sm_id = Message.id stored;
                      sm_session_id = session_id;
                      sm_type = Message.type_name stored;
                      sm_seq = seq;
                      sm_created = created;
                      sm_updated = created;
                      sm_data = data };
                  dsp_part_rows =
                    duck_part_rows session_id stored parts
                      ~created ~updated:created;
                  dsp_asset_prepared = None }
        in
        let rec encode_all acc = function
          | [] -> Ok (List.rev acc)
          | (seq, message) :: rest -> (
              match encode seq message with
              | Error _ as e -> e
              | Ok prepared ->
                  encode_all ((prepared, true) :: acc) rest)
        in
        match encode_all [] segment with
        | Error _ as e -> Some e
        | Ok pending ->
            let batch =
              duck_asset_prepare_batch store session_id
                (List.map (fun (p, _) -> p.dsp_stored) pending)
            in
            let writes =
              List.map2
                (fun (p, added) prepared ->
                  ( { p with
                      dsp_asset_prepared = Some prepared },
                    added ))
                pending batch
            in
            if
              List.exists
                (fun (p, _) ->
                  String.length p.dsp_row.sm_data
                  > Duck_db.max_cell_bytes
                  || String.length p.dsp_row.sm_id
                     > Duck_db.max_cell_bytes
                  || String.length p.dsp_row.sm_type
                     > Duck_db.max_cell_bytes)
                writes
            then
              Some
                (Error
                   (Invalid
                      "session_message data over duck cell bound"))
            else if
              List.exists
                (fun (p, _) ->
                  not (duck_parts_valid p.dsp_part_rows))
                writes
            then
              Some
                (Error
                   (Invalid
                      "session_part data over duck cell bound"))
            else if
              msg_total + List.length writes > Duck_db.max_rows
            then
              Some
                (Error
                   (Invalid "session_message over duck row bound"))
            else
              match
                duck_save_apply store session_id stamp part_total
                  [] writes []
              with
              | Error _ as e -> Some e
              | Ok `Fallback -> None
              | Ok (`Done stamp_after) ->
                  List.iter
                    (fun (seq, message) ->
                      Hashtbl.replace cache (Message.id message)
                        (message, seq))
                    segment;
                  Hashtbl.replace store.saved_duck_stamp
                    session_id
                    ( fst stamp_after, snd stamp_after, rev0,
                      saved_len + List.length segment );
                  Some (Ok session))


(* Full classification save (phase 44 sync), used when the
   phase 47 prepend stamp does not apply.  Caller already
   journaled the session row (phase 46). *)
let save_session_duck_slow store (session : Session.t) rev0 =
  let session_id = session.Session.id in
  let history = Session.history session in
  let indexed = List.mapi (fun seq message -> (seq, message)) history in
  let ids = List.map (fun (_, m) -> Message.id m) indexed in
  if
    List.length (List.sort_uniq String.compare ids) <> List.length ids
  then Error (Invalid "session_message id exists in history")
  else
    let cache =
      match Hashtbl.find_opt store.saved_messages session_id with
      | Some cache -> cache
      | None -> Hashtbl.create 64
    in
    (* snapshot of this session's rows under the lock;
       phase 129 classified reads (a corrupt message/part
       segment is not an empty history / zero parts;
       table_row_count is in-memory metadata) *)
    let snapshot =
      duck_with store (fun state ->
          if state.broken <> None then
            Error (Invalid "duck backend broken")
          else
            let duck = state.duck in
            match
              ( Duck_domain.session_message_list_classified duck
                  session_id (),
                Duck_domain.session_part_count_classified duck )
            with
            | Error e, _ ->
                save_session_write_error store "session_message" e
            | _, Error e ->
                save_session_write_error store "session_part" e
            | Ok existing, Ok part_total ->
                (* candidate ids owned by another session:
                   the keyed batch would overwrite that row,
                   the legacy rewrite would duplicate it;
                   keep legacy semantics for that shape *)
                let rec foreign = function
                  | [] -> Ok false
                  | id :: rest -> (
                      match
                        Duck_domain.session_message_get_classified duck
                          id
                      with
                      | Error e ->
                          save_session_write_error store
                            "session_message" e
                      | Ok (Some r)
                        when r.Duck_db.sm_session_id <> session_id ->
                          Ok true
                      | Ok _ -> foreign rest)
                in
                Result.map
                  (fun foreign_id ->
                    ( existing,
                      Duck_db.table_row_count duck
                        "session_message",
                      part_total, duck_stamp_of_state state,
                      foreign_id ))
                  (foreign ids))
    in
    let* (existing_msgs, msg_total, part_total, stamp, foreign_id) =
      snapshot
    in
    if foreign_id then begin
      Hashtbl.remove store.saved_duck_stamp session_id;
      save_session_duck_full store session
    end
    else
      let existing_by_id = Hashtbl.create 64 in
      List.iter
        (fun (r : Duck_db.session_message_row) ->
          Hashtbl.replace existing_by_id r.sm_id r)
        existing_msgs;
      let present = Hashtbl.create 64 in
      List.iter (fun id -> Hashtbl.replace present id ()) ids;
      let deleted =
        List.filter_map
          (fun (r : Duck_db.session_message_row) ->
            if Hashtbl.mem present r.sm_id then None else Some r.sm_id)
          existing_msgs
      in
      (* encode one message as candidate row + part rows;
         asset preparation is deferred until the message is
         known to be written *)
      let encode seq message =
        match externalize_for_store store message with
        | Error _ as e -> e
        | Ok (stored, blobs) ->
            let data, parts = message_data_sql stored in
            let created = Message.time_created stored in
            Ok
              ( stored,
                blobs,
                { Duck_db.sm_id = Message.id stored;
                  sm_session_id = session_id;
                  sm_type = Message.type_name stored;
                  sm_seq = seq;
                  sm_created = created;
                  sm_updated = created;
                  sm_data = data },
                duck_part_rows session_id stored parts ~created
                  ~updated:created )
      in
      (* part rows of cache-miss candidates, fetched in one
         locked pass for the equality check *)
      let classify () =
        let rec go acc = function
          | [] -> Ok (List.rev acc)
          | (seq, message) :: rest -> (
              let id = Message.id message in
              let existing = Hashtbl.find_opt existing_by_id id in
              let cache_hit =
                match Hashtbl.find_opt cache id with
                | Some (saved, _) -> saved == message
                | None -> false
              in
              match (cache_hit, existing) with
              | true, Some row when row.Duck_db.sm_seq = seq ->
                  go ((seq, message, Dsc_unchanged) :: acc) rest
              | true, Some row ->
                  go
                    (( seq,
                       message,
                       Dsc_seq_only { row with sm_seq = seq } )
                    :: acc)
                    rest
              | _ -> (
                  match encode seq message with
                  | Error _ as e -> e
                  | Ok (stored, blobs, row, part_rows) -> (
                      match existing with
                      | None ->
                          go
                            (( seq,
                               message,
                               Dsc_write
                                 ( { dsp_seq = seq;
                                     dsp_stored = stored;
                                     dsp_blobs = blobs;
                                     dsp_row = row;
                                     dsp_part_rows = part_rows;
                                     dsp_asset_prepared = None },
                                   true ) )
                            :: acc)
                            rest
                      | Some old
                        when old.sm_type = row.sm_type
                             && old.sm_created = row.sm_created
                             && old.sm_data = row.sm_data ->
                          (* row already matches (sm_updated is
                             not compared: an unchanged row
                             keeps its stamp, like the sqlite
                             incremental save); part rows must
                             match too, checked below *)
                          go
                            (( seq,
                               message,
                               Dsc_write
                                 ( { dsp_seq = seq;
                                     dsp_stored = stored;
                                     dsp_blobs = blobs;
                                     dsp_row = row;
                                     dsp_part_rows = part_rows;
                                     dsp_asset_prepared = None },
                                   false ) )
                            :: acc)
                            rest
                      | Some _ ->
                          go
                            (( seq,
                               message,
                               Dsc_write
                                 ( { dsp_seq = seq;
                                     dsp_stored = stored;
                                     dsp_blobs = blobs;
                                     dsp_row = row;
                                     dsp_part_rows = part_rows;
                                     dsp_asset_prepared = None },
                                   false ) )
                            :: acc)
                            rest)))
        in
        go [] indexed
      in
      let* classified = classify () in
      (* Downgrade cache-miss writes whose row and part rows
         already match to unchanged / seq-only.  The row
         comparison above already ran for the seq/data
         shape; here the part rows decide.  A write whose
         row differs stays a write without fetching parts. *)
      let downgrade_candidates =
        List.filter_map
          (function
            | seq, message, Dsc_write (p, false) -> (
                match Hashtbl.find_opt existing_by_id (Message.id message) with
                | Some old
                  when old.sm_type = p.dsp_row.sm_type
                       && old.sm_created = p.dsp_row.sm_created
                       && old.sm_data = p.dsp_row.sm_data ->
                    Some (seq, message, p, old)
                | _ -> None)
            | _ -> None)
          classified
      in
      (* phase 129 classified part reads: a corrupt part
         segment is not "parts differ" (which would
         rewrite blind); the snapshot above already
         refused a broken backend *)
      let* parts_by_id =
        match downgrade_candidates with
        | [] -> Ok (Hashtbl.create 1)
        | _ ->
            duck_with store (fun state ->
                let tbl = Hashtbl.create 64 in
                List.fold_left
                  (fun acc (_, message, _, _) ->
                    Result.bind acc (fun () ->
                        match
                          Duck_domain
                          .session_part_list_message_classified
                            state.duck (Message.id message)
                        with
                        | Ok rows ->
                            Hashtbl.replace tbl
                              (Message.id message) rows;
                            Ok ()
                        | Error e ->
                            save_session_write_error store
                              "session_part" e))
                  (Ok ()) downgrade_candidates
                |> Result.map (fun () -> tbl))
      in
      let downgrade_by_id = Hashtbl.create 64 in
      List.iter
        (fun (_, message, _, old) ->
          Hashtbl.replace downgrade_by_id (Message.id message) old)
        downgrade_candidates;
      let classified =
        List.map
          (function
            | seq, message, Dsc_write (p, false) as item -> (
                match
                  Hashtbl.find_opt downgrade_by_id (Message.id message)
                with
                | None -> item
                | Some old ->
                    let existing_parts =
                      Option.value
                        (Hashtbl.find_opt parts_by_id (Message.id message))
                        ~default:[]
                    in
                    let parts_match =
                      List.length existing_parts
                      = List.length p.dsp_part_rows
                      && List.for_all2
                           (fun (a : Duck_domain.session_part_row)
                                (b : Duck_domain.session_part_row) ->
                             a.sp_session_id = b.sp_session_id
                             && a.sp_ordinal = b.sp_ordinal
                             && a.sp_type = b.sp_type
                             && a.sp_call_id = b.sp_call_id
                             && a.sp_created = b.sp_created
                             && a.sp_data = b.sp_data)
                           existing_parts p.dsp_part_rows
                    in
                    if not parts_match then item
                    else if old.sm_seq = seq then
                      (seq, message, Dsc_unchanged)
                    else
                      (seq, message, Dsc_seq_only { old with sm_seq = seq }))
            | item -> item)
          classified
      in
      let writes =
        let pending =
          List.filter_map
            (function
              | _, _, Dsc_write (p, added) -> Some (p, added)
              | _ -> None)
            classified
        in
        let batch =
          duck_asset_prepare_batch store session_id
            (List.map (fun (p, _) -> p.dsp_stored) pending)
        in
        List.map2
          (fun (p, added) prepared ->
            ({ p with dsp_asset_prepared = Some prepared }, added))
          pending batch
      in
      let seq_only =
        List.filter_map
          (function
            | _, _, Dsc_seq_only row -> Some row | _ -> None)
          classified
      in
      (* bounds pre-validation for prepared writes, same
         errors as the legacy path *)
      let cell_error =
        List.exists
          (fun (p, _) ->
            String.length p.dsp_row.sm_data > Duck_db.max_cell_bytes
            || String.length p.dsp_row.sm_id > Duck_db.max_cell_bytes
            || String.length p.dsp_row.sm_type > Duck_db.max_cell_bytes)
          writes
      in
      let parts_error =
        List.exists
          (fun (p, _) -> not (duck_parts_valid p.dsp_part_rows))
          writes
      in
      if cell_error then
        Error (Invalid "session_message data over duck cell bound")
      else if parts_error then
        Error (Invalid "session_part data over duck cell bound")
      else if
        msg_total - List.length deleted
        + List.length (List.filter snd writes)
        > Duck_db.max_rows
      then Error (Invalid "session_message over duck row bound")
      else
        let touched =
          deleted
          @ List.filter_map
              (fun (p, added) ->
                if added then None else Some p.dsp_row.sm_id)
              writes
        in
        let old_hashes =
          match touched with
          | [] -> []
          | _ ->
              duck_referenced_hashes store
                (fun (r : Duck_domain.blob_ref_v2_row) ->
                  List.mem r.br2_message_id touched)
        in
        let outcome =
          duck_save_apply store session_id stamp part_total
            deleted writes seq_only
        in
        match outcome with
        | Error _ as e -> e
        | Ok `Fallback ->
            Hashtbl.remove store.saved_duck_stamp session_id;
            save_session_duck_full store session
        | Ok (`Done stamp_after) ->
            let new_cache = Hashtbl.create 64 in
            List.iter
              (fun (seq, message) ->
                Hashtbl.replace new_cache (Message.id message)
                  (message, seq))
              indexed;
            Hashtbl.replace store.saved_messages session_id new_cache;
            Hashtbl.replace store.saved_duck_stamp session_id
              ( fst stamp_after, snd stamp_after, rev0,
                List.length indexed );
            release_blob_files store old_hashes;
            Ok session


(* Phase 186: save_session journal batch over the daemon.
   Classification/encode/asset-prepare mirror the embedded
   slow path (cache hits stay unencoded) against a pre-read
   snapshot; the session row and the whole message/part/
   asset/blob_ref sync then land in ONE daemon transaction
   as one batch, revalidated against rows re-read inside
   the transaction (a concurrent change retries the whole
   save, then refuses).  Foreign message ids keep the
   legacy wholesale shape inside the same transaction.
   Refusals roll the session row back with the batch --
   stronger than the embedded error-exit flush, noted in
   docs/DUCK-DB.md.  No embedded stamp is recorded, so the
   prepend fast path stays off under the daemon. *)
type daemon_save_prepared = {
  dsp2_stored : Message.t;
  dsp2_blobs : Session_blob.blob list;
  dsp2_part_rows : Duck_domain.session_part_row list;
  dsp2_asset : duck_asset_prepared;
}

let save_session_daemon store sock ?location (session : Session.t) =
  let session_id = session.Session.id in
  let history = Session.history session in
  let indexed = List.mapi (fun seq m -> (seq, m)) history in
  let ids = List.map (fun (_, m) -> Message.id m) indexed in
  if
    List.length (List.sort_uniq String.compare ids)
    <> List.length ids
  then Error (Invalid "session_message id exists in history")
  else
    let cache =
      match Hashtbl.find_opt store.saved_messages session_id with
      | Some cache -> cache
      | None -> Hashtbl.create 64
    in
    let encode message =
      match externalize_for_store store message with
      | Error _ as e -> e
      | Ok (stored, blobs) ->
          let data, parts = message_data_sql stored in
          let created = Message.time_created stored in
          Ok
            ( stored, blobs, data,
              duck_part_rows session_id stored parts ~created
                ~updated:created )
    in
    let row_of seq stored data =
      { Duck_db.sm_id = Message.id stored;
        sm_session_id = session_id;
        sm_type = Message.type_name stored; sm_seq = seq;
        sm_created = Message.time_created stored;
        sm_updated = Message.time_created stored; sm_data = data }
    in
    let parts_match existing_parts part_rows =
      List.length existing_parts = List.length part_rows
      && List.for_all2
           (fun (a : Duck_domain.session_part_row)
                (b : Duck_domain.session_part_row) ->
             a.sp_session_id = b.sp_session_id
             && a.sp_ordinal = b.sp_ordinal
             && a.sp_type = b.sp_type
             && a.sp_call_id = b.sp_call_id
             && a.sp_created = b.sp_created
             && a.sp_data = b.sp_data)
           (List.sort
              (fun a b -> compare a.Duck_domain.sp_ordinal b.sp_ordinal)
              existing_parts)
           part_rows
    in
    (* one attempt: pre-read + classify + prepare, then the
       journal batch transaction *)
    let attempt () =
      let call = Duck_client.call store.path sock in
      match daemon_message_rows call with
      | Error e ->
          Error (save_session_write_error store "session_message" e)
      | Ok all_messages -> (
          match daemon_part_rows call with
          | Error e ->
              Error (save_session_write_error store "session_part" e)
          | Ok all_parts ->
              let existing =
                List.filter
                  (fun r -> r.Duck_db.sm_session_id = session_id)
                  all_messages
              in
              let foreign =
                List.exists
                  (fun r ->
                    r.Duck_db.sm_session_id <> session_id
                    && List.mem r.sm_id ids)
                  all_messages
              in
              let existing_by_id = Hashtbl.create 64 in
              List.iter
                (fun r ->
                  Hashtbl.replace existing_by_id r.Duck_db.sm_id r)
                existing;
              let parts_by_id = Hashtbl.create 64 in
              List.iter
                (fun r ->
                  let cur =
                    Option.value
                      (Hashtbl.find_opt parts_by_id
                         r.Duck_domain.sp_message_id)
                      ~default:[]
                  in
                  Hashtbl.replace parts_by_id r.sp_message_id
                    (r :: cur))
                all_parts;
              (* classify: unchanged / seq-only / write *)
              let classify () =
                let rec go acc = function
                  | [] -> Ok (List.rev acc)
                  | (seq, message) :: rest -> (
                      let id = Message.id message in
                      let old = Hashtbl.find_opt existing_by_id id in
                      let cache_hit =
                        match Hashtbl.find_opt cache id with
                        | Some (saved, _) -> saved == message
                        | None -> false
                      in
                      match (foreign, cache_hit, old) with
                      | false, true, Some row
                        when row.Duck_db.sm_seq = seq ->
                          go ((seq, message, `Unchanged) :: acc) rest
                      | false, true, Some row ->
                          go
                            ((seq, message,
                              `Seq_only { row with sm_seq = seq })
                            :: acc)
                            rest
                      | _ -> (
                          match encode message with
                          | Error _ as e -> e
                          | Ok (stored, blobs, data, part_rows) ->
                              let row = row_of seq stored data in
                              let downgrade =
                                match old with
                                | Some o
                                  when (not foreign)
                                       && o.sm_type = row.sm_type
                                       && o.sm_created
                                          = row.sm_created
                                       && o.sm_data = row.sm_data
                                       && parts_match
                                            (Option.value
                                               (Hashtbl.find_opt
                                                  parts_by_id id)
                                               ~default:[])
                                            part_rows ->
                                    Some o
                                | _ -> None
                              in
                              (match downgrade with
                               | Some o when o.sm_seq = seq ->
                                   go
                                     ((seq, message, `Unchanged)
                                     :: acc)
                                     rest
                               | Some o ->
                                   go
                                     (( seq, message,
                                        `Seq_only
                                          { o with sm_seq = seq } )
                                     :: acc)
                                     rest
                               | None ->
                                   go
                                     (( seq, message,
                                        `Write
                                          ( stored, blobs, row,
                                            part_rows,
                                            old = None ) )
                                     :: acc)
                                     rest)))
                in
                go [] indexed
              in
              (match classify () with
               | Error _ as e -> Error e
               | Ok classified ->
                   let writes =
                     List.filter_map
                       (function
                         | seq, _, `Write (stored, blobs, row, pr, added)
                           ->
                             Some (seq, stored, blobs, row, pr, added)
                         | _ -> None)
                       classified
                   in
                   let batch =
                     duck_asset_prepare_batch store session_id
                       (List.map (fun (_, stored, _, _, _, _) -> stored)
                          writes)
                   in
                   let prepared = Hashtbl.create 64 in
                   List.iter2
                     (fun (seq, stored, blobs, row, pr, added) asset ->
                       Hashtbl.replace prepared row.Duck_db.sm_id
                         ( seq,
                           { dsp2_stored = stored; dsp2_blobs = blobs;
                             dsp2_part_rows = pr; dsp2_asset = asset },
                           row, added ))
                     writes batch;
                   let cell_error =
                     List.exists
                       (fun (_, _, _, row, _, _) ->
                         String.length row.Duck_db.sm_data
                         > Duck_db.max_cell_bytes
                         || String.length row.sm_id
                            > Duck_db.max_cell_bytes
                         || String.length row.sm_type
                            > Duck_db.max_cell_bytes)
                       writes
                   in
                   let parts_error =
                     List.exists
                       (fun (_, _, _, _, pr, _) ->
                         not (duck_parts_valid pr))
                       writes
                   in
                   if cell_error then
                     Error
                       (Error
                          (Invalid
                             "session_message data over duck cell                               bound"))
                   else if parts_error then
                     Error
                       (Error
                          (Invalid
                             "session_part data over duck cell                               bound"))
                   else
                     (* journal batch transaction *)
                     let exception
                       Save_refused of
                         string * Duck_db.classified_error
                     in
                     let refused_family = ref "session_message" in
                     let txn =
                       try
                         Duck_client.with_txn store.path sock
                           (fun call ->
                             let fam family = function
                               | Ok v -> v
                               | Error e ->
                                   raise (Save_refused (family, e))
                             in
                             let session_rows =
                               fam "session_v2"
                                 (daemon_session_rows call)
                             in
                             let messages =
                               fam "session_message"
                                 (daemon_message_rows call)
                             in
                             let parts =
                               fam "session_part"
                                 (daemon_part_rows call)
                             in
                             let assets =
                               fam "session_asset"
                                 (daemon_asset_rows call)
                             in
                             let blob_rows =
                               fam "blob_v2"
                                 (daemon_blob_v2_rows call)
                             in
                             let ref_rows =
                               fam "blob_ref_v2"
                                 (daemon_blob_ref_v2_rows call)
                             in
                           (* revalidate the classification *)
                           let existing_now =
                             List.filter
                               (fun r ->
                                 r.Duck_db.sm_session_id = session_id)
                               messages
                           in
                           let foreign_now =
                             List.exists
                               (fun r ->
                                 r.Duck_db.sm_session_id
                                 <> session_id
                                 && List.mem r.sm_id ids)
                               messages
                           in
                           let stale =
                             foreign_now <> foreign
                             || List.length existing_now
                                <> List.length existing
                             || List.exists
                                  (fun r ->
                                    match
                                      Hashtbl.find_opt
                                        existing_by_id r.Duck_db.sm_id
                                    with
                                    | Some o -> o <> r
                                    | None -> true)
                                  existing_now
                           in
                           if stale then Ok `Retry
                           else
                             let present = Hashtbl.create 64 in
                             List.iter
                               (fun id ->
                                 Hashtbl.replace present id ())
                               ids;
                             let deleted =
                               List.filter_map
                                 (fun r ->
                                   if Hashtbl.mem present r.Duck_db.sm_id
                                   then None
                                   else Some r.sm_id)
                                 existing_now
                             in
                             let seq_only =
                               List.filter_map
                                 (function
                                   | _, _, `Seq_only row -> Some row
                                   | _ -> None)
                                 classified
                             in
                             let added_count =
                               List.length
                                 (List.filter
                                    (fun (_, _, _, _, _, added) ->
                                      added)
                                    writes)
                             in
                             let part_delta =
                               List.fold_left
                                 (fun acc id ->
                                   acc
                                   - List.length
                                       (List.filter
                                          (fun r ->
                                            r.Duck_domain.sp_message_id
                                            = id)
                                          parts))
                                 0 deleted
                               + List.fold_left
                                   (fun acc
                                        (_, _, _, row, pr, added) ->
                                     acc
                                     - (if added then 0
                                        else
                                          List.length
                                            (List.filter
                                               (fun r ->
                                                 r.Duck_domain
                                                  .sp_message_id
                                                 = row.Duck_db.sm_id)
                                               parts))
                                     + List.length pr)
                                   0 writes
                             in
                             let foreign_parts =
                               List.exists
                                 (fun r ->
                                   r.Duck_domain.sp_session_id
                                   <> session_id
                                   && List.mem r.sp_message_id ids)
                                 parts
                             in
                             if
                               (not foreign)
                               && List.length messages
                                  - List.length deleted + added_count
                                  > Duck_db.max_rows
                             then
                               raise
                                 (Save_refused
                                    ( "session_message",
                                      Duck_db.classified
                                        Duck_db.Other_error
                                        "session_message over duck \
                                         row bound" ))
                             else if
                               (not foreign)
                               && List.length parts + part_delta
                                  > Duck_db.max_rows
                             then
                               raise
                                 (Save_refused
                                    ( "session_part",
                                      Duck_db.classified
                                        Duck_db.Other_error
                                        "session_part over duck row \
                                         bound" ))
                             else if (not foreign) && foreign_parts
                             then
                               raise
                                 (Save_refused
                                    ( "session_part",
                                      Duck_db.classified
                                        Duck_db.Other_error
                                        "session_part rows exist for \
                                         another session" ))
                             else
                               (* session row op *)
                               let existing_session =
                                 List.find_opt
                                   (fun r ->
                                     daemon_cell_text r 0
                                     = Some session_id)
                                   session_rows
                               in
                               (match
                                  session_put_row existing_session
                                    ?location session
                                with
                                | Error (Invalid msg) ->
                                    raise
                                      (Save_refused
                                         ( "session_v2",
                                           Duck_db.classified
                                             Duck_db.Other_error msg ))
                                | Error e ->
                                    raise
                                      (Save_refused
                                         ( "session_v2",
                                           Duck_db.classified
                                             Duck_db.Other_error
                                             (error_to_string e) ))
                                | Ok session_row ->
                                    let () =
                                      fam "session_v2"
                                        (match location with
                                         | Some loc ->
                                             session_daemon_fk_project
                                               call loc.project_id
                                         | None -> Ok ())
                                    in
                                    let touched =
                                      if foreign then
                                        List.map
                                          (fun r -> r.Duck_db.sm_id)
                                          existing_now
                                      else
                                        deleted
                                        @ List.filter_map
                                            (fun
                                              (_, _, _, row, _, added)
                                            ->
                                              if added then None
                                              else
                                                Some row.Duck_db.sm_id)
                                            writes
                                    in
                                    let old_hashes =
                                      daemon_referenced_hashes
                                        blob_rows ref_rows
                                        (fun r ->
                                          List.mem
                                            r.Duck_domain.br2_message_id
                                            touched)
                                    in
                                    let assets_left =
                                      List.filter
                                        (fun a ->
                                          not
                                            (List.mem
                                               a.Duck_domain.sa_message_id
                                               touched))
                                        assets
                                    in
                                    let release_ops, blob_rows1,
                                        ref_rows1 =
                                      daemon_release_ref_ops blob_rows
                                        ref_rows assets_left
                                        (fun r ->
                                          List.mem
                                            r.Duck_domain.br2_message_id
                                            touched)
                                    in
                                    let delete_ops =
                                      (if foreign then
                                         [ Duck_client.delete_keys_op
                                             "session_asset"
                                             [ ("session_id",
                                                Duck_db.Text
                                                  session_id) ];
                                           Duck_client.delete_keys_op
                                             "session_part"
                                             [ ("session_id",
                                                Duck_db.Text
                                                  session_id) ];
                                           Duck_client.delete_keys_op
                                             "session_message"
                                             [ ("session_id",
                                                Duck_db.Text
                                                  session_id) ] ]
                                       else
                                         List.concat_map
                                           (fun id ->
                                             [ Duck_client
                                               .delete_keys_op
                                                 "session_asset"
                                                 [ ("message_id",
                                                    Duck_db.Text id) ];
                                               Duck_client
                                               .delete_keys_op
                                                 "session_part"
                                                 [ ("message_id",
                                                    Duck_db.Text id) ];
                                               Duck_client
                                               .delete_keys_op
                                                 "session_message"
                                                 [ ("id",
                                                    Duck_db.Text id) ]
                                             ])
                                           deleted)
                                      @ release_ops
                                    in
                                    (* writes, evolving catalog *)
                                    let write_ops =
                                      List.fold_left
                                        (fun acc
                                             ( seq, stored, blobs,
                                               row, pr, added ) ->
                                          Result.bind acc
                                            (fun (ops, brows, rrows) ->
                                              let asset =
                                                (Hashtbl.find prepared
                                                   row.Duck_db.sm_id)
                                                |> fun (_, p, _, _) ->
                                                p.dsp2_asset
                                              in
                                              let message_op =
                                                if foreign then
                                                  Duck_client.put_op
                                                    "session_message"
                                                    (Duck_db
                                                     .session_message_cells
                                                       row)
                                                else
                                                  Duck_client.replace_op
                                                    "session_message"
                                                    [ "id" ]
                                                    (Duck_db
                                                     .session_message_cells
                                                       row)
                                              in
                                              let part_ops =
                                                (if added || foreign
                                                 then []
                                                 else
                                                   [ Duck_client
                                                     .delete_keys_op
                                                       "session_part"
                                                       [ ("message_id",
                                                          Duck_db.Text
                                                            row.sm_id)
                                                       ] ])
                                                @ List.map
                                                    (fun r ->
                                                      Duck_client.put_op
                                                        "session_part"
                                                        (Duck_domain
                                                         .session_part_cells
                                                           r))
                                                    pr
                                              in
                                              let asset_delete =
                                                if added || foreign then
                                                  []
                                                else
                                                  [ Duck_client
                                                    .delete_keys_op
                                                      "session_asset"
                                                      [ ("message_id",
                                                         Duck_db.Text
                                                           row.sm_id)
                                                      ] ]
                                              in
                                              match
                                                daemon_blob_ref_ops
                                                  store session_id seq
                                                  stored blobs brows
                                                  rrows
                                              with
                                              | Error e ->
                                                  Error
                                                    ("blob_ref_v2", e)
                                              | Ok (ref_ops, brows) -> (
                                                  match
                                                    duck_asset_rows_gen
                                                      (fun () ->
                                                        Ok brows)
                                                      session_id seq
                                                      stored asset
                                                  with
                                                  | Error e ->
                                                      Error
                                                        ("blob_v2", e)
                                                  | Ok asset_rows ->
                                                      (* ref rows stay
                                                         the pre-write
                                                         view: catalog
                                                         reuse reads
                                                         [brows], which
                                                         does evolve *)
                                                      Ok
                                                        ( ops
                                                          @ [ message_op ]
                                                          @ part_ops
                                                          @ asset_delete
                                                          @ ref_ops
                                                          @ List.map
                                                              (fun r ->
                                                                Duck_client
                                                                .replace_op
                                                                  "session_asset"
                                                                  [ "id" ]
                                                                  (Duck_domain
                                                                   .session_asset_cells
                                                                     r))
                                                              asset_rows,
                                                          brows, rrows ))))
                                        (Ok ([], blob_rows1, ref_rows1))
                                        writes
                                    in
                                    (match write_ops with
                                     | Error (family, e) ->
                                         raise
                                           (Save_refused (family, e))
                                     | Ok (write_ops, _, _) ->
                                         let seq_by_id =
                                           Hashtbl.create 16
                                         in
                                         List.iter
                                           (fun r ->
                                             Hashtbl.replace seq_by_id
                                               r.Duck_db.sm_id
                                               r.sm_seq)
                                           seq_only;
                                         let seq_ops =
                                           List.map
                                             (fun r ->
                                               Duck_client.replace_op
                                                 "session_message"
                                                 [ "id" ]
                                                 (Duck_db
                                                  .session_message_cells
                                                    r))
                                             seq_only
                                           @ (assets
                                             |> List.filter_map
                                                  (fun a ->
                                                    match
                                                      Hashtbl
                                                      .find_opt
                                                        seq_by_id
                                                        a.Duck_domain
                                                         .sa_message_id
                                                    with
                                                    | Some seq
                                                      when a.sa_seq
                                                           <> Int64
                                                              .of_int
                                                                seq ->
                                                        Some
                                                          (Duck_client
                                                           .replace_op
                                                             "session_asset"
                                                             [ "id" ]
                                                             (Duck_domain
                                                              .session_asset_cells
                                                                { a with
                                                                  sa_seq =
                                                                    Int64
                                                                    .of_int
                                                                      seq }))
                                                    | _ -> None))
                                           @ (ref_rows
                                             |> List.filter_map
                                                  (fun r ->
                                                    match
                                                      Hashtbl
                                                      .find_opt
                                                        seq_by_id
                                                        r.Duck_domain
                                                         .br2_message_id
                                                    with
                                                    | Some seq
                                                      when r.br2_seq
                                                           <> Int64
                                                              .of_int
                                                                seq ->
                                                        Some
                                                          (Duck_client
                                                           .replace_op
                                                             "blob_ref_v2"
                                                             [ "session_id";
                                                               "message_id";
                                                               "blob_id" ]
                                                             (Duck_domain
                                                              .blob_ref_v2_cells
                                                                { r with
                                                                  br2_seq =
                                                                    Int64
                                                                    .of_int
                                                                      seq }))
                                                    | _ -> None))
                                         in
                                         let ops =
                                           [ Duck_client.replace_op
                                               "session_v2" [ "id" ]
                                               session_row ]
                                           @ delete_ops @ write_ops
                                           @ seq_ops
                                         in
                                         (match
                                            Duck_client.apply call
                                              ops
                                          with
                                          | Ok () ->
                                              Ok (`Done old_hashes)
                                          | Error e ->
                                              raise
                                                (Save_refused
                                                   ( "session_message",
                                                     e ))))))
                       with Save_refused (family, e) ->
                         refused_family := family;
                         Error e
                     in
                     (match txn with
                      | Ok (`Done old_hashes) -> Ok (`Done old_hashes)
                      | Ok `Retry -> Ok `Retry
                      | Error e ->
                          Error
                            (save_session_write_error store
                               !refused_family e))))
    in
    let rec go attempts =
      match attempt () with
      | Ok (`Done old_hashes) ->
          let new_cache = Hashtbl.create 64 in
          List.iter
            (fun (seq, message) ->
              Hashtbl.replace new_cache (Message.id message)
                (message, seq))
            indexed;
          Hashtbl.replace store.saved_messages session_id new_cache;
          Hashtbl.remove store.saved_duck_stamp session_id;
          release_blob_files store old_hashes;
          Ok session
      | Ok `Retry ->
          if attempts > 1 then go (attempts - 1)
          else
            Error
              (Invalid
                 "save_session concurrent change under daemon")
      | Error e -> e
    in
    go 3

let save_session_embedded store ?location (session : Session.t) =
  (* Phase 46: the session row journals without its own
     persist; the sync mutation's persist below flushes
     session + messages as one batch frame / one fsync
     (previously two fsyncs per append, since a real turn
     moves time_updated/tokens/cost with the message).
     Error exits persist explicitly, preserving the old
     end state where the session row was already durable
     when the history save failed; the legacy fallback's
     first persist flushes the session row with it. *)
  let rev0 = session.Session.messages_rev in
  store.duck_save_storage_failed <- false;
  (* Phase 129 entry preflight, before the session row
     journals: this session's message/part segments must
     be readable, or the sync below would classify
     against zero-read rows and rewrite blind.  A broken
     backend keeps its historical error from
     [put_session_duck_gen]. *)
  let* () =
    duck_with store (fun state ->
        if state.broken <> None then Ok ()
        else
          match
            Duck_domain.session_message_list_classified state.duck
              session.Session.id ()
          with
          | Error e ->
              save_session_write_error store "session_message" e
          | Ok _ -> (
              match
                Duck_domain.session_part_list_session_classified
                  state.duck session.Session.id
              with
              | Error e ->
                  save_session_write_error store "session_part" e
              | Ok _ -> Ok ()))
  in
  let fast_candidate = duck_fast_candidate store session in
  let* _ =
    put_session_duck_gen ~persist:false store ?location session
  in
  let result =
    match fast_candidate with
    | Some candidate -> (
        match
          save_session_duck_fast store session rev0 candidate
        with
        | Some result -> result
        | None -> save_session_duck_slow store session rev0)
    | None -> save_session_duck_slow store session rev0
  in
  (match result with
   | Ok _ -> result
   | Error _ ->
       (* Phase 46 error exit: flush the deferred session
          row (plus any partial mutation already journaled,
          which the next persist would have flushed anyway)
          so the durable end state matches the pre-merge
          two-persist behaviour.  No-op when nothing is
          journaled or the backend is broken.  Phase 129:
          a classified storage refusal skips the flush so
          the duck file is left byte-identical; the
          journaled session row may still flush with a
          later successful persist. *)
       if not store.duck_save_storage_failed then
         duck_with store (fun state ->
             Duck_backend.persist "session_v2" state);
       result)

let save_session store ?location (session : Session.t) =
  match Duck_client.socket () with
  | None -> save_session_embedded store ?location session
  | Some sock ->
      store.duck_save_storage_failed <- false;
      save_session_daemon store sock ?location session

let get_session_sqlite store session_id =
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
let get_session_metadata_sqlite store session_id =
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
let list_sessions_sqlite store ?(order = Session_store.Desc)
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

(* Duck session readers: cells back to the string-option row
   [session_of_row] already decodes. *)
let duck_session_row (store : t) session_id =
  match Duck_client.socket () with
  | Some sock ->
      let call = Duck_client.call store.path sock in
      (match daemon_session_rows call with
       | Ok rows ->
           Ok
             (List.find_opt
                (fun r -> daemon_cell_text r 0 = Some session_id)
                rows)
       | Error e ->
           Printf.eprintf
             "session_v2 duck daemon: get failed: %s\n%!"
             e.Duck_db.message;
           Error (Sqlite_error e.Duck_db.message))
  | None ->
      duck_with_v2 store (fun state ->
          if state.broken <> None then Ok None
          else
            match
              Duck_domain.session_v2_get_classified state.duck session_id
            with
            | Ok row -> Ok row
            | Error e -> session_v2_read_error "get" e)

let cells_to_row cells =
  List.map
    (function
      | Duck_db.Null -> None
      | Duck_db.Int v -> Some (Int64.to_string v)
      | Duck_db.Text v -> Some v)
    cells

let get_session store session_id =
  (* phase 47: stamp captured before the reads, so a
     relevant write racing the load invalidates the
     prepend fast path instead of being trusted *)
  let stamp_before =
    (* phase 185/186: daemon history reads take no embedded
       stamp (daemon save_session records none either; a
       missing stamp only disables the prepend fast path) *)
    match Duck_client.socket () with
    | Some _ -> None
    | None ->
        duck_with store (fun state ->
            if state.broken <> None then None
            else Some (duck_stamp_of_state state))
  in
  match duck_session_row store session_id with
  | Error _ as e -> e
  | Ok None -> Ok None
  | Ok (Some cells) ->
      let* session = session_of_row (cells_to_row cells) in
      let* history =
        messages store session_id ~order:Session_store.Asc ()
      in
      session.Session.messages_rev <- List.rev history;
      let cache = Hashtbl.create 64 in
      List.iteri
        (fun seq message ->
          Hashtbl.replace cache (Message.id message) (message, seq))
        history;
      Hashtbl.replace store.saved_messages session_id cache;
      (match stamp_before with
       | Some (db0, stamp0) ->
           Hashtbl.replace store.saved_duck_stamp session_id
             ( db0, stamp0, session.Session.messages_rev,
               List.length history )
       | None -> ());
      Ok (Some session)

let get_session_metadata store session_id =
  match duck_session_row store session_id with
  | Error _ as e -> e
  | Ok None -> Ok None
  | Ok (Some cells) ->
      let* session = session_of_row (cells_to_row cells) in
      Ok (Some session)

(* GLOB matcher for [title_pattern] output (star, question,
   character class) over codepoints, mirroring sqlite GLOB. *)
let glob_match pattern text =
  let pat = Array.of_list (Fuzzy.codepoints pattern) in
  let txt = Array.of_list (Fuzzy.codepoints text) in
  let memo = Hashtbl.create 64 in
  let rec go pi ti =
    match Hashtbl.find_opt memo (pi, ti) with
    | Some v -> v
    | None ->
        let v =
          if pi >= Array.length pat then ti >= Array.length txt
          else
            match pat.(pi) with
            | 0x2A (* * *) -> go (pi + 1) ti || (ti < Array.length txt && go pi (ti + 1))
            | 0x3F (* ? *) -> ti < Array.length txt && go (pi + 1) (ti + 1)
            | 0x5B (* [ *) ->
                let rec scan j =
                  if j >= Array.length pat then None
                  else if pat.(j) = 0x5D && j > pi + 1 then Some j
                  else scan (j + 1)
                in
                (match scan (pi + 1) with
                 | Some close ->
                     ti < Array.length txt
                     && (let rec mem k =
                           k < close && (pat.(k) = txt.(ti) || mem (k + 1))
                         in
                         mem (pi + 1))
                     && go (close + 1) (ti + 1)
                 | None ->
                     ti < Array.length txt && txt.(ti) = 0x5B
                     && go (pi + 1) (ti + 1))
            | cp ->
                ti < Array.length txt && txt.(ti) = cp
                && go (pi + 1) (ti + 1)
        in
        Hashtbl.replace memo (pi, ti) v;
        v
  in
  go 0 0

let list_sessions (store : t) ?(order = Session_store.Desc)
    ?(parent = Session_store.All) ?search ?directory ?project_id ?archived
    ?(limit = 50) () =
  let* rows =
    match Duck_client.socket () with
    | Some sock ->
        (* phase 184: whole-table row_list over the daemon;
           the filters/order/limit below are unchanged *)
        let call = Duck_client.call store.path sock in
        (match daemon_session_rows call with
         | Ok rows -> Ok rows
         | Error e ->
             Printf.eprintf
               "session_v2 duck daemon: list failed: %s\n%!"
               e.Duck_db.message;
             Error (Sqlite_error e.Duck_db.message))
    | None ->
    duck_with_v2 store (fun state ->
        if state.broken <> None then Ok []
        else
          (* phase 42: a parent/project-scoped list probes
             that key's rows instead of materializing every
             session; [keep] below re-checks every filter
             on the subset, so semantics are unchanged.
             Unscoped/search lists are genuine full scans.
             Phase 119: a failed probe/scan is a classified
             Error, never a silent empty list. *)
          let keyed column value =
            match
              Duck_db.keyed_rows_classified_opt state.duck
                "session_v2" column
                (Duck_db.Text value)
            with
            | Some (Ok rows) ->
                Some
                  (Ok (List.filter (fun r -> List.length r = 37) rows))
            | Some (Error e) ->
                Some (session_v2_read_error "list" e)
            | None -> None
          in
          match
            (match parent with
             | Session_store.Parent pid -> keyed "parent_id" pid
             | _ -> (
                 match project_id with
                 | Some pid -> keyed "project_id" pid
                 | None -> None))
          with
          | Some rows -> rows
          | None -> (
              match
                Duck_domain.session_v2_all_classified state.duck
              with
              | Ok rows -> Ok rows
              | Error e -> session_v2_read_error "list" e))
  in
  let cell row i = List.nth row i in
  let text row i =
    match cell row i with Duck_db.Text v -> Some v | _ -> None
  in
  let keep row =
    (match parent with
     | Session_store.All -> true
     | Session_store.Root -> cell row 3 = Duck_db.Null
     | Session_store.Parent pid -> text row 3 = Some pid)
    && (match search with
        | Some pattern when pattern <> "" ->
            (match text row 9 with
             | Some title -> glob_match (title_pattern pattern) title
             | None -> false)
        | _ -> true)
    && (match directory with
        | Some d -> text row 7 = Some d
        | None -> true)
    && (match project_id with
        | Some pid -> text row 1 = Some pid
        | None -> true)
    && (match archived with
        | Some true -> cell row 34 <> Duck_db.Null
        | Some false -> cell row 34 = Duck_db.Null
        | None -> true)
  in
  let updated row =
    match cell row 28 with Duck_db.Int v -> v | _ -> 0L
  in
  let sign = match order with Session_store.Asc -> 1 | Desc -> -1 in
  let sorted =
    List.sort
      (fun a b ->
        let c = Int64.compare (updated a) (updated b) in
        let c =
          if c <> 0 then c
          else
            String.compare
              (Option.value (text a 0) ~default:"")
              (Option.value (text b 0) ~default:"")
        in
        sign * c)
      (List.filter keep rows)
  in
  let rec take n = function
    | [] -> []
    | _ when n = 0 -> []
    | x :: rest -> x :: take (n - 1) rest
  in
  List.fold_right
    (fun cells acc ->
      let* rest = acc in
      let* session = session_of_row (cells_to_row cells) in
      Ok (session :: rest))
    (take limit sorted) (Ok [])

(* session_v2 column updates / location rows for session_deep
   (phase 19): persist_location/revert/fork and attach_db read
   session_v2 directly through sqlite, missing duck rows.
   Column names are whitelisted against session_columns. *)
let session_v2_update_columns (store : t) session_id updates =
  let valid =
    List.for_all
      (fun (name, _) -> List.mem name session_columns)
      updates
  in
  if not valid then Error (Invalid "unknown session_v2 column")
  else
    match Duck_client.socket () with
    | Some sock -> (
        match
          Duck_client.with_txn store.path sock (fun call ->
              let* rows = daemon_session_rows call in
              match
                List.find_opt
                  (fun r -> daemon_cell_text r 0 = Some session_id)
                  rows
              with
              | None -> Ok false
              | Some cells ->
                  let cells' =
                    List.mapi
                      (fun i cell ->
                        let name = List.nth session_columns i in
                        match List.assoc_opt name updates with
                        | None -> cell
                        | Some None -> Duck_db.Null
                        | Some (Some value) -> Duck_db.Text value)
                      cells
                  in
                  let* () =
                    daemon_apply call
                      [ Duck_client.replace_op "session_v2" [ "id" ]
                          cells' ]
                  in
                  Ok true)
        with
        | Ok updated -> Ok updated
        | Error e -> session_daemon_write_error "put" e)
    | None ->
    duck_with_v2 store (fun state ->
      if state.broken <> None then
        Error (Invalid "session_v2 duck backend broken")
      else
        match
          Duck_domain.session_v2_get_classified state.duck session_id
        with
        | Error e -> session_v2_write_error "get" e
        | Ok None -> Ok false
        | Ok (Some cells) ->
            let cells' =
              List.mapi
                (fun i cell ->
                  let name = List.nth session_columns i in
                  match List.assoc_opt name updates with
                  | None -> cell
                  | Some None -> Duck_db.Null
                  | Some (Some value) -> Duck_db.Text value)
                cells
            in
            match
              Duck_domain.session_v2_upsert_classified state.duck cells'
            with
            | Ok () ->
                Duck_backend.persist "session_v2" state;
                Ok true
            | Error e -> session_v2_write_error "put" e)

(* (id, project_id, directory, workspace_id, path,
   fork_session_id, fork_boundary, revert) for every session. *)
let session_v2_location_rows (store : t) =
  let project rows =
    rows
    |> List.map (fun cells ->
       let row = cells_to_row cells in
       List.map
         (fun i -> List.nth_opt row i |> Option.join)
         [ 0; 1; 7; 2; 8; 4; 5; 23 ])
  in
  match Duck_client.socket () with
  | Some sock ->
      let call = Duck_client.call store.path sock in
      (match daemon_session_rows call with
       | Error e ->
           Printf.eprintf
             "session_v2 duck daemon: list failed: %s\n%!"
             e.Duck_db.message;
           []
       | Ok rows -> project rows)
  | None ->
      duck_with_v2 store (fun state ->
          if state.broken <> None then []
          else
            match Duck_domain.session_v2_all_classified state.duck with
            | Error e ->
                Printf.eprintf
                  "session_v2 duck backend: list failed: %s\n%!"
                  e.Duck_db.message;
                []
            | Ok rows -> project rows)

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
(* Phase 110: codemode_repl cleanup in the remove paths
   goes through the classified twins.  The plain GC read a
   corrupt blob_ref table as "no references" and deleted
   every live codemode blob, then persisted; the
   classified GC refuses and keeps them (leak direction).
   Shapes stay unit; failures log to stderr. *)
(* Phase 114: the cleanup helpers below also return the
   first classified error (still logging it) so the outer
   remove cascade can account for a refusal instead of
   continuing past it silently. *)
let duck_codemode_delete_session duck id =
  let first =
    match
      Duck_domain.codemode_repl_session_delete_classified duck id
    with
    | Ok _ -> None
    | Error e ->
        Printf.eprintf
          "codemode_repl duck backend: session delete failed: %s\n%!"
          e.Duck_db.message;
        Some e
  in
  match
    Duck_domain.codemode_repl_blob_ref_delete_session_classified duck id
  with
  | Ok _ -> first
  | Error e ->
      Printf.eprintf
        "codemode_repl duck backend: ref delete failed: %s\n%!"
        e.Duck_db.message;
      if first = None then Some e else first

(* Phase 111: instruction cleanup in the remove paths
   goes through the classified twins and no longer
   ignores the error.  A corrupt entry/state table
   refuses the delete (orphan rows, leak direction)
   instead of failing silently while the session row
   goes; shapes stay unit, failures log to stderr. *)
let duck_instruction_delete_session duck id =
  let first =
    match
      Duck_domain.instruction_entry_delete_session_classified duck id
    with
    | Ok _ -> None
    | Error e ->
        Printf.eprintf
          "instruction duck backend: entry delete failed: %s\n%!"
          e.Duck_db.message;
        Some e
  in
  match
    Duck_domain.instruction_state_delete_session_classified duck id
  with
  | Ok _ -> first
  | Error e ->
      Printf.eprintf
        "instruction duck backend: state delete failed: %s\n%!"
        e.Duck_db.message;
      if first = None then Some e else first

(* Phase 112: inbox cleanup in the remove paths goes
   through the classified twin and no longer ignores the
   error.  A corrupt inbox table refuses the delete
   (orphan rows, leak direction) instead of failing
   silently while the session row goes; shape stays unit,
   failure logs to stderr. *)
let duck_inbox_delete_session duck id =
  match Duck_domain.session_inbox_delete_session_classified duck id with
  | Ok _ -> None
  | Error e ->
      Printf.eprintf
        "session_inbox duck backend: delete failed: %s\n%!"
        e.Duck_db.message;
      Some e

let duck_codemode_gc duck =
  match
    Duck_domain.codemode_repl_blob_delete_unreferenced_classified duck
  with
  | Ok _ -> None
  | Error e ->
      Printf.eprintf
        "codemode_repl duck backend: gc refused, blobs kept: %s\n%!"
        e.Duck_db.message;
      Some e

(* Phase 114: the outer remove_session cascade preflights
   every table it touches through the classified full
   scans before mutating anything, mirroring the phase
   113 Project_store.remove preflight.  The plain forms
   read a corrupt segment as "no descendants / no
   children", deleted the session tree anyway and
   persisted, orphaning the corrupt table's rows (or
   leaving the partial deletion in memory to leak into
   the next persist) while reporting [Ok ()] silently.
   A preflight failure refuses the whole cascade: zero
   writes, no blob file released, shape kept ([Ok ()],
   as phases 109-112 pinned), failure logged to stderr.
   [instruction_blob] and the old [blob] table are never
   deleted here, so they are not preflighted. *)
let duck_session_cascade_preflight duck =
  let checks =
    [ Result.map ignore
        (Duck_domain.session_v2_all_classified duck);
      Result.map ignore
        (Duck_domain.session_message_all_classified duck);
      Result.map ignore
        (Duck_domain.session_part_all_classified duck);
      Result.map ignore
        (Duck_domain.session_asset_all_classified duck);
      Result.map ignore (Duck_domain.job_all_classified duck);
      Result.map ignore
        (Duck_domain.session_inbox_all_classified duck);
      Result.map ignore
        (Duck_domain.instruction_entry_all_classified duck);
      Result.map ignore
        (Duck_domain.instruction_state_all_classified duck);
      Result.map ignore (Duck_domain.blob_ref_all_classified duck);
      Result.map ignore
        (Duck_domain.blob_ref_v2_all_classified duck);
      Result.map ignore (Duck_domain.blob_v2_all_classified duck);
      Result.map ignore
        (Duck_domain.codemode_repl_session_all_classified duck);
      Result.map ignore
        (Duck_domain.codemode_repl_blob_ref_all_classified duck);
      Result.map ignore
        (Duck_domain.codemode_repl_blob_all_classified duck) ]
  in
  List.find_map
    (function Error e -> Some e | Ok () -> None)
    checks

(* One session's duck cascade rows, in the historical
   order, every delete through its classified twin and
   logged instead of [ignore]d.  Returns the first error.
   Caller preflighted (above) and holds the duck lock;
   [duck_release_refs] keeps its unit form (phase 109:
   its own classified preflight logs and keeps the
   catalog rows, unreachable after the cascade preflight
   under the same lock). *)
let duck_delete_session_cascade duck id =
  let first = ref None in
  let note = function
    | None -> ()
    | Some e -> if !first = None then first := Some e
  in
  let log label = function
    | Ok _ -> None
    | Error e ->
        Printf.eprintf "%s duck backend: delete failed: %s\n%!"
          label e.Duck_db.message;
        Some e
  in
  note
    (log "session_asset"
       (Duck_domain.session_asset_delete_session_classified duck id));
  duck_release_refs duck
    (fun (r : Duck_domain.blob_ref_v2_row) -> r.br2_session_id = id);
  note
    (log "session_v2"
       (Duck_domain.session_v2_delete_classified duck id));
  note
    (log "session_message"
       (Duck_domain.session_message_delete_session_classified duck
          id));
  note
    (log "session_part"
       (Duck_domain.session_part_delete_session_classified duck id));
  note (duck_instruction_delete_session duck id);
  note (duck_inbox_delete_session duck id);
  note
    (log "job" (Duck_domain.job_delete_session_classified duck id));
  note (duck_codemode_delete_session duck id);
  note
    (log "blob_ref"
       (Duck_domain.blob_ref_delete_session_classified duck id));
  !first

let remove_session_sqlite store session_id =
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
    duck_with store (fun state ->
        if state.broken = None then
          (* phase 114: preflight every cascade table;
             a corrupt segment skips the whole duck
             cleanup (leak direction, logged) instead of
             deleting around it and orphaning its rows.
             The sqlite script above already committed,
             so the shape stays [Ok ()]. *)
          match duck_session_cascade_preflight state.duck with
          | Some e ->
              Printf.eprintf
                "session_v2 duck backend: remove cleanup \
                 refused: %s\n%!"
                e.Duck_db.message
          | None ->
              let log label = function
                | Ok _ -> ()
                | Error e ->
                    Printf.eprintf
                      "%s duck backend: delete failed: %s\n%!"
                      label e.Duck_db.message
              in
              List.iter
                (fun id ->
                  log "session_message"
                    (Duck_domain
                     .session_message_delete_session_classified
                       state.duck id);
                  (* session_part FK CASCADE not enforced on
                     duck (phase 17); delete rows
                     explicitly. *)
                  log "session_part"
                    (Duck_domain
                     .session_part_delete_session_classified
                       state.duck id);
                  ignore
                    (duck_instruction_delete_session state.duck
                       id);
                  ignore
                    (duck_inbox_delete_session state.duck id);
                  (* job has no FK to cascade (phase 13);
                     delete duck rows explicitly so none
                     outlive the session.  instruction_blob
                     is content-addressed and shared: never
                     deleted here. *)
                  log "job"
                    (Duck_domain.job_delete_session_classified
                       state.duck id);
                  (* session_asset FK CASCADE is not enforced
                     on duck (phase 14); delete rows
                     explicitly. *)
                  log "session_asset"
                    (Duck_domain
                     .session_asset_delete_session_classified
                       state.duck id);
                  (* codemode_repl FK CASCADE not enforced on
                     duck (phase 16); delete rows
                     explicitly, GC unreferenced blobs
                     after the loop. *)
                  ignore
                    (duck_codemode_delete_session state.duck id))
                (session_id :: descendant_ids);
              ignore (duck_codemode_gc state.duck);
              Duck_backend.persist "session_message" state);
    List.iter
      (fun id ->
        Hashtbl.remove store.saved_messages id;
        Hashtbl.remove store.saved_duck_stamp id)
      (session_id :: descendant_ids);
    List.iter !repl_release_hook (session_id :: descendant_ids);
    release_blob_files store hashes;
    Ok ()

let remove_session_embedded store session_id =
  let* present = exists store "session_v2" session_id in
  if not present then Error (Not_found session_id)
  else
    (* phase 19: full duck cleanup, no sqlite script.  FK
       CASCADEs are not enforced on duck, so every referencing
       table's rows go explicitly (same set remove_session_
       sqlite + its duck block covered, plus blob refs and
       instruction/inbox for descendants).
       Phase 114: the whole cascade runs in one locked
       section -- preflight every touched table through
       the classified full scans, compute descendants and
       blob hashes from the same classified reads, then
       delete through the classified twins.  A corrupt
       segment anywhere refuses the cascade before any
       mutation (zero writes, no blob file released,
       [Ok ()] shape kept, stderr log) instead of reading
       as "no descendants / no children" and orphaning
       rows under a deleted session tree.  A broken
       backend keeps the historical silent no-op (the
       [exists] gate above already answered [Not_found]
       for it). *)
    let outcome =
      duck_with_v2 store (fun state ->
          if state.broken <> None then None
          else
            match duck_session_cascade_preflight state.duck with
            | Some e ->
                Printf.eprintf
                  "session_v2 duck backend: remove refused: \
                   %s\n%!"
                  e.Duck_db.message;
                None
            | None ->
                let rows =
                  match
                    Duck_domain.session_v2_all_classified state.duck
                  with
                  | Ok rows -> rows
                  | Error _ -> []
                in
                let text row i =
                  match List.nth row i with
                  | Duck_db.Text v -> Some v
                  | _ -> None
                in
                let rec descendants frontier acc =
                  let kids =
                    List.filter_map
                      (fun row ->
                        match (text row 0, text row 3) with
                        | Some id, Some pid
                          when List.mem pid frontier
                               && not (List.mem id acc) ->
                            Some id
                        | _ -> None)
                      rows
                  in
                  if kids = [] then acc
                  else descendants kids (acc @ kids)
                in
                let ids =
                  session_id :: descendants [ session_id ] []
                in
                (* same computation as
                   [duck_referenced_hashes] (phase 109),
                   inside the cascade lock on the
                   preflighted tables *)
                let hashes =
                  match
                    ( Duck_domain.blob_v2_all_classified state.duck,
                      Duck_domain.blob_ref_v2_all_classified
                        state.duck )
                  with
                  | Ok blobs, Ok refs ->
                      refs
                      |> List.filter
                           (fun (r : Duck_domain.blob_ref_v2_row) ->
                             List.mem r.br2_session_id ids)
                      |> List.filter_map
                           (fun (r : Duck_domain.blob_ref_v2_row) ->
                             match
                               List.find_opt
                                 (fun (b : Duck_domain.blob_v2_row) ->
                                   b.bv2_id = r.br2_blob_id)
                                 blobs
                             with
                             | Some b -> Some b.bv2_hash
                             | None -> None)
                  | _ -> []
                in
                List.iter
                  (fun id ->
                    ignore
                      (duck_delete_session_cascade state.duck
                         id))
                  ids;
                ignore (duck_codemode_gc state.duck);
                Duck_backend.persist "session_v2" state;
                Some (ids, hashes))
    in
    (match outcome with
     | None -> ()
     | Some (ids, hashes) ->
         List.iter
           (fun id ->
             Hashtbl.remove store.saved_messages id;
             Hashtbl.remove store.saved_duck_stamp id)
           ids;
         List.iter !repl_release_hook ids;
         release_blob_files store hashes);
    Ok ()

(* Phase 184: remove cascade over the daemon.  One
   transaction lists every table the embedded cascade
   preflights, computes the descendant tree and the
   blob hashes client-side, then applies one batch in
   the embedded order: per session, session_asset rows,
   blob_ref_v2 release (catalog row goes only when no
   remaining ref and no remaining asset names it), the
   session_v2 row (the raw-layer FK cascade takes
   message/part/instruction/inbox/codemode/blob_ref
   rows; the explicit deletes after it are the embedded
   idempotent compensation and cover job, which has no
   FK), then the codemode blob GC.  A refusal anywhere
   rolls the whole cascade back: zero writes, no blob
   file released, the [Ok ()] shape kept with a stderr
   line, as the embedded preflight refusal.  Blob files
   release after commit only when the daemon catalog no
   longer names the hash. *)
let remove_session_daemon (store : t) sock session_id =
  let* present = exists store "session_v2" session_id in
  if not present then Error (Not_found session_id)
  else
    let outcome =
      Duck_client.with_txn store.path sock (fun call ->
          let tables =
            [ ("session_v2", Duck_db.session_v2_columns);
              ("session_message", Duck_db.session_message_columns);
              ("session_part", Duck_db.session_part_columns);
              ("session_asset", Duck_db.session_asset_columns);
              ("job", Duck_db.job_columns);
              ("session_inbox", Duck_db.session_inbox_columns);
              ( "instruction_entry",
                Duck_db.instruction_entry_columns );
              ( "instruction_state",
                Duck_db.instruction_state_columns );
              ("blob_ref", Duck_db.blob_ref_columns);
              ("blob_ref_v2", Duck_db.blob_ref_v2_columns);
              ("blob_v2", Duck_db.blob_v2_columns);
              ( "codemode_repl_session",
                Duck_db.codemode_repl_session_columns );
              ( "codemode_repl_blob_ref",
                Duck_db.codemode_repl_blob_ref_columns );
              ( "codemode_repl_blob",
                Duck_db.codemode_repl_blob_columns ) ]
          in
          let rec list_all acc = function
            | [] -> Ok (List.rev acc)
            | (table, columns) :: rest ->
                let* rows =
                  Duck_client.list_rows call table columns
                in
                list_all ((table, rows) :: acc) rest
          in
          let* listed = list_all [] tables in
          let rows_of table =
            Option.value (List.assoc_opt table listed) ~default:[]
          in
          let session_rows =
            List.filter
              (fun r -> List.length r = 37)
              (rows_of "session_v2")
          in
          let rec descendants frontier acc =
            let kids =
              List.filter_map
                (fun row ->
                  match
                    (daemon_cell_text row 0, daemon_cell_text row 3)
                  with
                  | Some id, Some pid
                    when List.mem pid frontier
                         && not (List.mem id acc) ->
                      Some id
                  | _ -> None)
                session_rows
            in
            if kids = [] then acc
            else descendants kids (acc @ kids)
          in
          let ids = session_id :: descendants [ session_id ] [] in
          let refs = ref (rows_of "blob_ref_v2") in
          let assets = ref (rows_of "session_asset") in
          let blobs = rows_of "blob_v2" in
          let hashes =
            !refs
            |> List.filter (fun r ->
                   match daemon_cell_text r 0 with
                   | Some sid -> List.mem sid ids
                   | None -> false)
            |> List.filter_map (fun r ->
                   match daemon_cell_text r 2 with
                   | Some blob_id ->
                       List.find_map
                         (fun b ->
                           if daemon_cell_text b 0 = Some blob_id
                           then daemon_cell_text b 2
                           else None)
                         blobs
                   | None -> None)
          in
          let delete_session_rows table id =
            Duck_client.delete_keys_op table
              [ ("session_id", Duck_db.Text id) ]
          in
          let ops = ref [] in
          let push op = ops := op :: !ops in
          List.iter
            (fun id ->
              push (delete_session_rows "session_asset" id);
              let released =
                !refs
                |> List.filter (fun r ->
                       daemon_cell_text r 0 = Some id)
                |> List.filter_map (fun r ->
                       daemon_cell_text r 2)
              in
              push (delete_session_rows "blob_ref_v2" id);
              refs :=
                List.filter
                  (fun r -> daemon_cell_text r 0 <> Some id)
                  !refs;
              assets :=
                List.filter
                  (fun r -> daemon_cell_text r 1 <> Some id)
                  !assets;
              List.iter
                (fun blob_id ->
                  let ref_left =
                    List.exists
                      (fun r -> daemon_cell_text r 2 = Some blob_id)
                      !refs
                  in
                  let asset_left =
                    List.exists
                      (fun r ->
                        daemon_cell_text r 11 = Some blob_id)
                      !assets
                  in
                  if not (ref_left || asset_left) then
                    push
                      (Duck_client.delete_keys_op "blob_v2"
                         [ ("id", Duck_db.Text blob_id) ]))
                released;
              push
                (Duck_client.delete_keys_op "session_v2"
                   [ ("id", Duck_db.Text id) ]);
              List.iter
                (fun table -> push (delete_session_rows table id))
                [ "session_message"; "session_part";
                  "instruction_entry"; "instruction_state";
                  "session_inbox"; "job"; "codemode_repl_session";
                  "codemode_repl_blob_ref"; "blob_ref" ])
            ids;
          let cm_refs_left =
            rows_of "codemode_repl_blob_ref"
            |> List.filter (fun r ->
                   match daemon_cell_text r 0 with
                   | Some sid -> not (List.mem sid ids)
                   | None -> true)
            |> List.filter_map (fun r -> daemon_cell_text r 1)
          in
          List.iter
            (fun row ->
              match daemon_cell_text row 0 with
              | Some hash when not (List.mem hash cm_refs_left) ->
                  push
                    (Duck_client.delete_keys_op "codemode_repl_blob"
                       [ ("hash", Duck_db.Text hash) ])
              | _ -> ())
            (rows_of "codemode_repl_blob");
          let* () = daemon_apply call (List.rev !ops) in
          Ok (ids, hashes))
    in
    (match outcome with
     | Error e ->
         Printf.eprintf
           "session_v2 duck daemon: remove refused: %s\n%!"
           e.Duck_db.message
     | Ok (ids, hashes) ->
         List.iter
           (fun id ->
             Hashtbl.remove store.saved_messages id;
             Hashtbl.remove store.saved_duck_stamp id)
           ids;
         List.iter !repl_release_hook ids;
         (* release blob files only when the daemon catalog
            no longer names the hash; a failed recheck keeps
            the file, as the embedded release does *)
         let call = Duck_client.call store.path sock in
         (match
            Duck_client.get_rows_many call "blob_v2"
              Duck_db.blob_v2_columns [ "hash" ]
              (List.map (fun hash -> [ Duck_db.Text hash ]) hashes)
          with
          | Error e ->
              Printf.eprintf
                "blob_v2 duck daemon: release check failed, \
                 files kept: %s\n%!"
                e.Duck_db.message
          | Ok found ->
              List.iter2
                (fun hash existing ->
                  if
                    Session_blob.is_hash hash && existing = None
                  then begin
                    let path =
                      Filename.concat (blob_dir_of store) hash
                    in
                    (try Unix.chmod path 0o600 with _ -> ());
                    (try Sys.remove path with _ -> ())
                  end)
                hashes found));
    Ok ()

let remove_session store session_id =
  match Duck_client.socket () with
  | None -> remove_session_embedded store session_id
  | Some sock -> remove_session_daemon store sock session_id

let delete_session = remove_session

(* --- credential ----------------------------------------------------------- *)
(* credential.ts service semantics over the credential table. Rows with
   a NULL integration_id are legacy rows the original skips on read.
   Duck-db phase 19: with [--db duck] rows live in the shared duck
   file (33/33 tables); the multi-row active switch runs inside one
   Duck_backend lock + atomic persist, mirroring the sqlite
   BEGIN IMMEDIATE scripts.  The value cell is bounded by the 1MiB
   duck cell bound: an over-bound create/update errors honestly
   before any row changes, never truncates a token.  Default
   sqlite SQL below is unchanged. *)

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

let credential_rows_sqlite store where =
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

let credential_all_sqlite store = credential_rows_sqlite store ""

let credential_list_sqlite store integration_id =
  credential_rows_sqlite store (" WHERE integration_id = " ^ sql_text integration_id)

let credential_get_sqlite store id =
  let* row =
    query_one store credential_columns
      ("FROM credential WHERE id = " ^ sql_text id)
  in
  match row with None -> Ok None | Some row -> credential_of_row row

(* currentActive: active desc, time_created desc, id desc. A legacy
   row with NULL active can still be the selection. *)
let credential_active_sqlite store integration_id =
  let* row =
    query_one store credential_columns
      ("FROM credential WHERE integration_id = " ^ sql_text integration_id
     ^ " ORDER BY active DESC, time_created DESC, id DESC LIMIT 1")
  in
  match row with None -> Ok None | Some row -> credential_of_row row

let credential_create_sqlite store ?id ?label ?activate ~integration_id value =
  let id = Option.value id ~default:(Credential.create_id ()) in
  let* present = exists store "credential" id in
  if present then Error (Invalid ("credential already exists: " ^ id))
  else
    let* current = credential_active_sqlite store integration_id in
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

let credential_activate_sqlite store id =
  let* entry = credential_get_sqlite store id in
  match entry with
  | None -> Ok false
  | Some entry ->
      let* current = credential_active_sqlite store entry.Credential.integration_id in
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

let credential_update_sqlite store id ?label ?value () =
  let* entry = credential_get_sqlite store id in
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

let credential_remove_sqlite store id =
  let* entry = credential_get_sqlite store id in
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
      let* current = credential_active_sqlite store entry.Credential.integration_id in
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

(* credential duck dispatch (phase 19).  Sort orders mirror the
   sqlite ORDER BYs, including NULL active sorting smallest. *)

let credential_with_duck (store : t) f =
  Duck_backend.with_duck "credential" store.path store.duck_token f

let credential_entry_of_duck (r : Duck_domain.credential_row) =
  match r.cr_integration_id with
  | None -> Ok None
  | Some integration_id -> (
      match Credential.value_of_string r.cr_value with
      | Ok value ->
          Ok
            (Some
               { Credential.id = r.cr_id; integration_id;
                 label = r.cr_label;
                 active = (r.cr_active = Some 1L); value })
      | Error message -> Error (Decode_error message))

let credential_active_key (r : Duck_domain.credential_row) =
  match r.cr_active with None -> -1L | Some n -> n

let credential_rows_duck rows =
  let sorted =
    List.sort
      (fun (a : Duck_domain.credential_row) b ->
        match
          Int64.compare (credential_active_key a)
            (credential_active_key b)
        with
        | 0 -> (
            match Int64.compare a.cr_created b.cr_created with
            | 0 -> String.compare a.cr_id b.cr_id
            | n -> n)
        | n -> n)
      rows
  in
  List.fold_right
    (fun row acc ->
      let* rest = acc in
      let* entry = credential_entry_of_duck row in
      Ok (match entry with Some e -> e :: rest | None -> rest))
    sorted (Ok [])

let credential_active_duck_row rows integration_id =
  rows
  |> List.filter
       (fun (r : Duck_domain.credential_row) ->
         r.cr_integration_id = Some integration_id)
  |> List.sort (fun (a : Duck_domain.credential_row) b ->
         match Int64.compare (credential_active_key b)
                 (credential_active_key a) with
         | 0 -> (
             match Int64.compare b.cr_created a.cr_created with
             | 0 -> String.compare b.cr_id a.cr_id
             | n -> n)
         | n -> n)
  |> function
  | row :: _ -> Some row
  | [] -> None

(* phase 118: classified twins throughout the family; a
   corrupt segment is an Error plus a stderr line, never a
   silent Ok [] / Ok None / Ok false. *)
let credential_read_error label (e : Duck_db.classified_error) =
  Printf.eprintf "credential duck backend: %s failed: %s\n%!" label
    e.Duck_db.message;
  Error (Sqlite_error e.Duck_db.message)

let credential_write_error label (e : Duck_db.classified_error) =
  Printf.eprintf "credential duck backend: %s failed: %s\n%!" label
    e.Duck_db.message;
  Error (Invalid e.Duck_db.message)

let credential_duck_read store f =
  credential_with_duck store (fun state ->
      if state.broken <> None then
        Error (Sqlite_error "credential duck backend broken")
      else
        match Duck_domain.credential_all_classified state.duck with
        | Ok rows -> f rows
        | Error e -> credential_read_error "list" e)

(* phase 42: keyed credential reads (by id / integration)
   instead of materializing the whole table per lookup *)
let credential_duck_read_rows store label rows_of f =
  credential_with_duck store (fun state ->
      if state.broken <> None then
        Error (Sqlite_error "credential duck backend broken")
      else
        match rows_of state.duck with
        | Ok rows -> f rows
        | Error e -> credential_read_error label e)

let credential_duck_write store f =
  credential_with_duck store (fun state ->
      if state.broken <> None then
        Error (Sqlite_error "credential duck backend broken")
      else
        match f state.duck with
        | Ok v ->
            Duck_backend.persist "credential" state;
            Ok v
        | Error _ as e -> e)

(* Validate a row's cells before any mutation in the same
   locked section, so a rejected write leaves the in-memory
   state (and the file) exactly as it was. *)
let credential_check_row row =
  match
    Duck_db.check_cells_classified (Duck_domain.credential_cells row)
  with
  | Ok () -> Ok ()
  | Error e -> Error (Invalid e.Duck_db.message)

let credential_all_duck duck =
  match Duck_domain.credential_all_classified duck with
  | Ok rows -> Ok rows
  | Error e -> credential_write_error "list" e

let credential_put_duck duck row =
  match Duck_domain.credential_put_classified duck row with
  | Ok () -> Ok ()
  | Error e -> credential_write_error "put" e

let credential_all_embedded store =
  credential_duck_read store credential_rows_duck

let credential_list_embedded store integration_id =
  credential_duck_read_rows store "list"
    (fun duck ->
      Duck_domain.credential_list_integration_classified duck
        integration_id)
    credential_rows_duck

let credential_get_embedded store id =
  credential_duck_read_rows store "get"
    (fun duck -> Duck_domain.credential_get_classified duck id)
    (function
      | None -> Ok None
      | Some row -> credential_entry_of_duck row)

let credential_active_embedded store integration_id =
  credential_duck_read_rows store "active"
    (fun duck ->
      Duck_domain.credential_list_integration_classified duck
        integration_id)
    (fun rows ->
      match credential_active_duck_row rows integration_id with
      | None -> Ok None
      | Some row -> credential_entry_of_duck row)

let credential_create_embedded store ?id ?label ?activate ~integration_id value =
  let id = Option.value id ~default:(Credential.create_id ()) in
  let now = now_ms () in
  credential_duck_write store (fun duck ->
      let* rows = credential_all_duck duck in
      if
        List.exists
          (fun (r : Duck_domain.credential_row) -> r.cr_id = id)
          rows
      then Error (Invalid ("credential already exists: " ^ id))
      else
        let current = credential_active_duck_row rows integration_id in
        let activate =
          match activate with
          | Some false -> Option.is_none current
          | _ -> true
        in
        let entry =
          { Credential.id; integration_id;
            label = Option.value label ~default:"default";
            active = activate; value }
        in
        let row =
          { Duck_domain.cr_id = id;
            cr_integration_id = Some integration_id;
            cr_label = entry.Credential.label;
            cr_value = Credential.value_to_string value;
            cr_connector_id = None; cr_method_id = None;
            cr_active = Some (if activate then 1L else 0L);
            cr_created = now; cr_updated = now }
        in
        let* () = credential_check_row row in
        let updates =
          if activate then
            List.filter_map
              (fun (r : Duck_domain.credential_row) ->
                if r.cr_integration_id = Some integration_id then
                  Some { r with Duck_domain.cr_active = Some 0L }
                else None)
              rows
          else
            match current with
            | Some cur when cur.cr_active <> Some 1L ->
                [ { cur with Duck_domain.cr_active = Some 1L } ]
            | _ -> []
        in
        let* () =
          List.fold_left
            (fun acc r ->
              Result.bind acc (fun () ->
                  credential_put_duck duck r))
            (Ok ()) updates
        in
        Result.map (fun () -> entry)
          (credential_put_duck duck row))

let credential_activate_embedded store id =
  credential_duck_write store (fun duck ->
      let* rows = credential_all_duck duck in
      match
        List.find_opt
          (fun (r : Duck_domain.credential_row) -> r.cr_id = id)
          rows
      with
      | None -> Ok false
      | Some row -> (
          match row.cr_integration_id with
          | None -> Ok false
          | Some integration_id -> (
              match credential_active_duck_row rows integration_id with
              | Some cur when cur.cr_id = id -> Ok true
              | _ ->
                  let updates =
                    List.filter_map
                      (fun (r : Duck_domain.credential_row) ->
                        if r.cr_integration_id = Some integration_id
                        then
                          Some
                            { r with
                              Duck_domain.cr_active =
                                Some (if r.cr_id = id then 1L else 0L)
                            }
                        else None)
                      rows
                  in
                  Result.map
                    (fun () -> true)
                    (List.fold_left
                       (fun acc r ->
                         Result.bind acc (fun () ->
                             credential_put_duck duck r))
                       (Ok ()) updates))))

let credential_update_embedded store id ?label ?value () =
  credential_duck_write store (fun duck ->
      match Duck_domain.credential_get_classified duck id with
      | Error e -> credential_write_error "get" e
      | Ok None -> Ok false
      | Ok (Some row) ->
          if row.cr_integration_id = None then Ok false
          else if label = None && value = None then Ok true
          else if label = Some row.cr_label && value = None then
            Ok true
          else
            let row' =
              { row with
                Duck_domain.cr_label =
                  Option.value label ~default:row.cr_label;
                cr_value =
                  (match value with
                   | Some v -> Credential.value_to_string v
                   | None -> row.cr_value);
                cr_updated = now_ms () }
            in
            let* () = credential_check_row row' in
            Result.map (fun () -> true)
              (credential_put_duck duck row'))

let credential_remove_embedded store id =
  credential_duck_write store (fun duck ->
      let* rows = credential_all_duck duck in
      match
        List.find_opt
          (fun (r : Duck_domain.credential_row) -> r.cr_id = id)
          rows
      with
      | None -> Ok false
      | Some row -> (
          (* legacy NULL-integration rows delete too, as sqlite *)
          let was_active =
            match row.cr_integration_id with
            | None -> false
            | Some integration_id -> (
                match credential_active_duck_row rows integration_id with
                | Some cur -> cur.cr_id = id
                | None -> false)
          in
          match Duck_domain.credential_delete_classified duck id with
          | Error e -> credential_write_error "delete" e
          | Ok _ ->
              if not was_active then Ok true
              else
                let integration_id =
                  Option.get row.cr_integration_id
                in
                let* after = credential_all_duck duck in
                let replacement =
                  after
                  |> List.filter
                       (fun (r : Duck_domain.credential_row) ->
                         r.cr_integration_id = Some integration_id)
                  |> List.sort
                       (fun (a : Duck_domain.credential_row) b ->
                         match Int64.compare b.cr_created a.cr_created with
                         | 0 -> String.compare b.cr_id a.cr_id
                         | n -> n)
                  |> function
                  | r :: _ -> Some r
                  | [] -> None
                in
                match replacement with
                | None -> Ok true
                | Some repl ->
                    let updates =
                      List.filter_map
                        (fun (r : Duck_domain.credential_row) ->
                          if r.cr_integration_id
                             = Some integration_id
                          then
                            Some
                              { r with
                                Duck_domain.cr_active =
                                  Some
                                    (if r.cr_id = repl.cr_id then 1L
                                     else 0L)
                              }
                          else None)
                        after
                    in
                    Result.map
                      (fun () -> true)
                      (List.fold_left
                         (fun acc r ->
                           Result.bind acc (fun () ->
                               credential_put_duck duck r))
                         (Ok ()) updates)))


(* credential thin-client dispatch (phase 183): with
   OPENCODE_DUCK_DAEMON=<socket> the family above routes
   through the daemon (Duck_client; whole-table row_list
   reads, composite writes computed inside a daemon
   transaction from the listed rows and applied as one
   batch of row_replace/row_delete_keys, classified
   errors passed through, no embedded fallback).
   Unset/empty keeps the embedded bodies byte for byte. *)

let credential_daemon_rows call =
  Result.map
    (List.filter_map Duck_domain.credential_row_of_cells)
    (Duck_client.list_rows call "credential"
       Duck_db.credential_columns)

let credential_daemon_read (store : t) sock label f =
  let call = Duck_client.call store.path sock in
  match credential_daemon_rows call with
  | Ok rows -> f rows
  | Error e ->
      Printf.eprintf "credential duck daemon: %s failed: %s\n%!"
        label e.Duck_db.message;
      Error (Sqlite_error e.Duck_db.message)

let credential_daemon_write (store : t) sock f =
  match Duck_client.with_txn store.path sock f with
  | Ok v -> Ok v
  | Error e ->
      Printf.eprintf "credential duck daemon: write failed: %s\n%!"
        e.Duck_db.message;
      Error (Invalid e.Duck_db.message)

let credential_daemon_apply call ops =
  Result.map (fun _ -> ()) (Duck_client.apply_ops call ops)

let credential_daemon_replace_ops rows =
  List.map
    (fun row ->
      Duck_client.replace_op "credential" [ "id" ]
        (Duck_domain.credential_cells row))
    rows

let credential_daemon_check row =
  match credential_check_row row with
  | Ok () -> Ok ()
  | Error (Invalid msg) ->
      Error (Duck_db.classified Duck_db.Other_error msg)
  | Error e ->
      Error
        (Duck_db.classified Duck_db.Other_error
           (error_to_string e))

let credential_all store =
  match Duck_client.socket () with
  | None -> credential_all_embedded store
  | Some sock ->
      credential_daemon_read store sock "list"
        credential_rows_duck

let credential_list store integration_id =
  match Duck_client.socket () with
  | None -> credential_list_embedded store integration_id
  | Some sock ->
      credential_daemon_read store sock "list" (fun rows ->
          credential_rows_duck
            (List.filter
               (fun (r : Duck_domain.credential_row) ->
                 r.cr_integration_id = Some integration_id)
               rows))

let credential_get store id =
  match Duck_client.socket () with
  | None -> credential_get_embedded store id
  | Some sock -> (
      let call = Duck_client.call store.path sock in
      match
        Duck_client.get call "credential"
          Duck_db.credential_columns [ ("id", Duck_db.Text id) ]
          Duck_domain.credential_row_of_cells
      with
      | Ok None -> Ok None
      | Ok (Some row) -> credential_entry_of_duck row
      | Error e ->
          Printf.eprintf
            "credential duck daemon: get failed: %s\n%!"
            e.Duck_db.message;
          Error (Sqlite_error e.Duck_db.message))

let credential_active store integration_id =
  match Duck_client.socket () with
  | None -> credential_active_embedded store integration_id
  | Some sock ->
      credential_daemon_read store sock "active" (fun rows ->
          match credential_active_duck_row rows integration_id with
          | None -> Ok None
          | Some row -> credential_entry_of_duck row)

let credential_create store ?id ?label ?activate ~integration_id
    value =
  match Duck_client.socket () with
  | None ->
      credential_create_embedded store ?id ?label ?activate
        ~integration_id value
  | Some sock ->
      let id = Option.value id ~default:(Credential.create_id ()) in
      let now = now_ms () in
      credential_daemon_write store sock (fun call ->
          let* rows = credential_daemon_rows call in
          if
            List.exists
              (fun (r : Duck_domain.credential_row) -> r.cr_id = id)
              rows
          then
            Error
              (Duck_db.classified Duck_db.Other_error
                 ("credential already exists: " ^ id))
          else
            let current =
              credential_active_duck_row rows integration_id
            in
            let activate =
              match activate with
              | Some false -> Option.is_none current
              | _ -> true
            in
            let entry =
              { Credential.id; integration_id;
                label = Option.value label ~default:"default";
                active = activate; value }
            in
            let row =
              { Duck_domain.cr_id = id;
                cr_integration_id = Some integration_id;
                cr_label = entry.Credential.label;
                cr_value = Credential.value_to_string value;
                cr_connector_id = None; cr_method_id = None;
                cr_active = Some (if activate then 1L else 0L);
                cr_created = now; cr_updated = now }
            in
            let* () = credential_daemon_check row in
            let updates =
              if activate then
                List.filter_map
                  (fun (r : Duck_domain.credential_row) ->
                    if r.cr_integration_id = Some integration_id
                    then Some { r with Duck_domain.cr_active = Some 0L }
                    else None)
                  rows
              else
                match current with
                | Some cur when cur.cr_active <> Some 1L ->
                    [ { cur with Duck_domain.cr_active = Some 1L } ]
                | _ -> []
            in
            let* () =
              credential_daemon_apply call
                (credential_daemon_replace_ops (updates @ [ row ]))
            in
            Ok entry)

let credential_activate store id =
  match Duck_client.socket () with
  | None -> credential_activate_embedded store id
  | Some sock ->
      credential_daemon_write store sock (fun call ->
          let* rows = credential_daemon_rows call in
          match
            List.find_opt
              (fun (r : Duck_domain.credential_row) -> r.cr_id = id)
              rows
          with
          | None -> Ok false
          | Some row -> (
              match row.cr_integration_id with
              | None -> Ok false
              | Some integration_id -> (
                  match
                    credential_active_duck_row rows integration_id
                  with
                  | Some cur when cur.cr_id = id -> Ok true
                  | _ ->
                      let updates =
                        List.filter_map
                          (fun (r : Duck_domain.credential_row) ->
                            if
                              r.cr_integration_id
                              = Some integration_id
                            then
                              Some
                                { r with
                                  Duck_domain.cr_active =
                                    Some
                                      (if r.cr_id = id then 1L
                                       else 0L) }
                            else None)
                          rows
                      in
                      Result.map (fun () -> true)
                        (credential_daemon_apply call
                           (credential_daemon_replace_ops
                              updates)))))

let credential_update store id ?label ?value () =
  match Duck_client.socket () with
  | None -> credential_update_embedded store id ?label ?value ()
  | Some sock ->
      credential_daemon_write store sock (fun call ->
          let* rows = credential_daemon_rows call in
          match
            List.find_opt
              (fun (r : Duck_domain.credential_row) -> r.cr_id = id)
              rows
          with
          | None -> Ok false
          | Some row ->
              if row.cr_integration_id = None then Ok false
              else if label = None && value = None then Ok true
              else if label = Some row.cr_label && value = None
              then Ok true
              else
                let row' =
                  { row with
                    Duck_domain.cr_label =
                      Option.value label ~default:row.cr_label;
                    cr_value =
                      (match value with
                       | Some v -> Credential.value_to_string v
                       | None -> row.cr_value);
                    cr_updated = now_ms () }
                in
                let* () = credential_daemon_check row' in
                Result.map (fun () -> true)
                  (credential_daemon_apply call
                     (credential_daemon_replace_ops [ row' ])))

let credential_remove store id =
  match Duck_client.socket () with
  | None -> credential_remove_embedded store id
  | Some sock ->
      credential_daemon_write store sock (fun call ->
          let* rows = credential_daemon_rows call in
          match
            List.find_opt
              (fun (r : Duck_domain.credential_row) -> r.cr_id = id)
              rows
          with
          | None -> Ok false
          | Some row ->
              let was_active =
                match row.cr_integration_id with
                | None -> false
                | Some integration_id -> (
                    match
                      credential_active_duck_row rows integration_id
                    with
                    | Some cur -> cur.cr_id = id
                    | None -> false)
              in
              let delete_op =
                Duck_client.delete_keys_op "credential"
                  [ ("id", Duck_db.Text id) ]
              in
              if not was_active then
                Result.map (fun () -> true)
                  (credential_daemon_apply call [ delete_op ])
              else
                let integration_id =
                  Option.get row.cr_integration_id
                in
                let after =
                  List.filter
                    (fun (r : Duck_domain.credential_row) ->
                      r.cr_id <> id)
                    rows
                in
                let replacement =
                  after
                  |> List.filter
                       (fun (r : Duck_domain.credential_row) ->
                         r.cr_integration_id = Some integration_id)
                  |> List.sort
                       (fun (a : Duck_domain.credential_row) b ->
                         match
                           Int64.compare b.cr_created a.cr_created
                         with
                         | 0 -> String.compare b.cr_id a.cr_id
                         | n -> n)
                  |> function
                  | r :: _ -> Some r
                  | [] -> None
                in
                (match replacement with
                 | None ->
                     Result.map (fun () -> true)
                       (credential_daemon_apply call [ delete_op ])
                 | Some repl ->
                     let updates =
                       List.filter_map
                         (fun (r : Duck_domain.credential_row) ->
                           if
                             r.cr_integration_id
                             = Some integration_id
                           then
                             Some
                               { r with
                                 Duck_domain.cr_active =
                                   Some
                                     (if r.cr_id = repl.cr_id
                                      then 1L
                                      else 0L) }
                           else None)
                         after
                     in
                     Result.map (fun () -> true)
                       (credential_daemon_apply call
                          (delete_op
                           :: credential_daemon_replace_ops
                                updates))))

(* --- transaction ---------------------------------------------------------- *)

(* db.transaction: BEGIN IMMEDIATE ... COMMIT over the one child
   connection, ROLLBACK when [f] raises. A nested call joins the open
   transaction instead of issuing a second BEGIN (which sqlite would
   reject); scripts that embed their own BEGIN/COMMIT (append_message
   and friends) must not run inside [f]. A SQL error under [.bail on]
   kills the connection, which rolls the transaction back by itself;
   the ROLLBACK attempt then simply fails and is ignored.
   Phase 171: under the duck backend the transaction itself
   dispatches -- Duck_backend.transaction holds the duck state
   and file lock across [f] under a phase-166 savepoint,
   persist deferred to one save on commit, rollback on
   exception.  Before this, worktree refresh (the caller that
   wraps duck row writes in db.transaction) exec'd BEGIN
   IMMEDIATE on the sqlite child while every duck write
   persisted on its own, so a mid-refresh exception left the
   earlier writes landed.  Explicit sqlite unchanged.
   Phase 189: under OPENCODE_DUCK_DAEMON the outer
   wrapper must not hold the embedded state/file lock
   across [f] (inner family calls ride the daemon and
   would contend with / split from it), and a daemon
   transaction cannot nest the inner calls' own
   transactions on the shared connection; so the daemon
   is probed with identify first (unreachable/wrong-db
   is an explicit Error and [f] does not run), then [f]
   runs directly -- each inner family call keeps its
   own daemon transaction, but cross-call rollback on
   exception is NOT provided on this path (honest
   bound; worktree refresh is the caller). *)
let transaction (store : t) f =
  match Duck_client.socket () with
  | Some sock -> (
      match Duck_client.call store.path sock "identify" [] with
      | Ok _ -> Ok (f ())
      | Error e ->
          Printf.eprintf
            "transaction duck daemon: refused: %s\n%!"
            e.Duck_db.message;
          Error (Sqlite_error e.Duck_db.message))
  | None -> (
      match
        Duck_backend.transaction "transaction" store.path
          store.duck_token f
      with
      | Ok result -> Ok result
      | Error e -> Error (Sqlite_error e.Duck_db.message))

(* --- worktree ------------------------------------------------------------- *)

(* packages/core/src/worktree/sql.ts + the ops in worktree.ts:
   worktree(project_id, directory, strategy, time_created), primary
   key (project_id, directory), project_id cascading from project.
   [directory] is an absoluteColumn (database/path.ts): on
   non-Windows the stored value is the input unchanged, but a
   non-absolute path is rejected on the way in and out.
   Duck-db phase 11: with [--db duck] rows live in the shared
   duck file (same list/find/create/remove semantics, absolute
   check included); the project FK cascade is not enforced
   duck-side and sqlite FK parent checks cannot see a duck
   project row.  Explicit sqlite SQL unchanged.  Phase 115:
   every duck call below goes through the classified twins
   (phase 100), never the plain swallowing forms -- a corrupt
   worktree segment must not read as "no worktrees", nor let
   create blind-insert a duplicate (project_id, directory)
   row past the ownership rule; the FK probe is classified
   too, so a corrupt project segment reports its corruption
   instead of a plain FK failure.  Read shapes are kept,
   failures log to stderr; write shapes keep their result
   form with the verbatim message. *)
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

(* classified FK parent check: a corrupt parent table
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let worktree_fk_project_classified duck id =
  match Duck_domain.project_get_classified duck id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "worktree" "project_id" "project"
  | Error _ as e -> e

(* Phase 187: worktree_list/find over the daemon (whole
   table row_list, filter/sort client-side exactly as
   Duck_domain.worktree_list_classified); unreachable/wrong-db
   is an explicit stderr line with the embedded []/None
   shape, never an embedded fallback read.
   worktree_create/remove joined in phase 188. *)
let daemon_worktree_rows call =
  Duck_client.rows call "worktree" Duck_db.worktree_columns
    Duck_domain.worktree_row_of_cells

(* ops.list: orderBy desc(time_created), asc(directory) *)
let worktree_list (store : t) ~project_id =
  let rows =
    match Duck_client.socket () with
    | Some sock -> (
        let call = Duck_client.call store.path sock in
        match daemon_worktree_rows call with
        | Ok rows ->
            rows
            |> List.filter
                 (fun r -> r.Duck_domain.wt_project_id = project_id)
            |> List.sort (fun a b ->
                   match
                     Int64.compare b.Duck_domain.wt_created
                       a.wt_created
                   with
                   | 0 ->
                       String.compare a.wt_directory b.wt_directory
                   | n -> n)
            |> List.map (fun r ->
                   [ Some r.Duck_domain.wt_directory; r.wt_strategy ])
        | Error e ->
            Printf.eprintf
              "worktree duck daemon: list failed: %s\n%!"
              e.Duck_db.message;
            [])
    | None ->
        Duck_backend.with_duck "worktree" store.path
          store.duck_token (fun state ->
            if state.broken <> None then []
            else
              match
                Duck_domain.worktree_list_classified state.duck
                  project_id
              with
              | Ok rows ->
                  List.map
                    (fun r ->
                      [ Some r.Duck_domain.wt_directory; r.wt_strategy ])
                    rows
              | Error e ->
                  Printf.eprintf
                    "worktree duck backend: list failed: %s\n%!"
                    e.Duck_db.message;
                  [])
  in
  List.fold_right
    (fun row acc ->
      let* rest = acc in
      let* entry = worktree_entry_of_row row in
      Ok (entry :: rest))
    rows (Ok [])

(* ops.find *)
let worktree_find (store : t) ~project_id ~directory =
  let* directory = worktree_absolute directory in
  let row =
    match Duck_client.socket () with
    | Some sock -> (
        let call = Duck_client.call store.path sock in
        match
          Duck_client.get call "worktree" Duck_db.worktree_columns
            [ ("project_id", Duck_db.Text project_id);
              ("directory", Duck_db.Text directory) ]
            Duck_domain.worktree_row_of_cells
        with
        | Ok old -> (
            match old with
            | Some r -> Some [ Some r.wt_directory; r.wt_strategy ]
            | None -> None)
        | Error e ->
            Printf.eprintf
              "worktree duck daemon: find failed: %s\n%!"
              e.Duck_db.message;
            None)
    | None ->
        Duck_backend.with_duck "worktree" store.path
          store.duck_token (fun state ->
            if state.broken <> None then None
            else
              match
                Duck_domain.worktree_find_classified state.duck
                  project_id directory
              with
              | Ok (Some r) ->
                  Some [ Some r.wt_directory; r.wt_strategy ]
              | Ok None -> None
              | Error e ->
                  Printf.eprintf
                    "worktree duck backend: find failed: %s\n%!"
                    e.Duck_db.message;
                  None)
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
   Returns whether a row was returned (inserted or updated).

   Phase 188: over the daemon in one transaction (FK
   pre-check with the embedded message, read the table,
   compute the claim rule, one put/replace batch);
   unreachable/wrong-db is Error Sqlite_error with the
   daemon message, never an embedded fallback write. *)
let worktree_create (store : t) ~project_id ~directory ?strategy
    ?(replace = false) () =
  let* directory = worktree_absolute directory in
  match Duck_client.socket () with
  | Some sock -> (
      match
        Duck_client.with_txn store.path sock (fun call ->
            let row =
              { Duck_domain.wt_project_id = project_id;
                wt_directory = directory; wt_strategy = strategy;
                wt_created = now_ms () }
            in
            let* () =
              Duck_client.fk call ~table:"worktree"
                ~column:"project_id" ~parent:"project"
                ~parent_columns:Duck_db.project_columns
                project_id
            in
            let* () =
              Duck_db.check_cells_classified
                (Duck_domain.worktree_cells row)
            in
            let* old =
              Duck_client.get call "worktree"
                Duck_db.worktree_columns
                [ ("project_id", Duck_db.Text project_id);
                  ("directory", Duck_db.Text directory) ]
                Duck_domain.worktree_row_of_cells
            in
            match old with
            | None ->
                let* () =
                  Duck_client.apply call
                    [ Duck_client.put_op "worktree"
                        (Duck_domain.worktree_cells row) ]
                in
                Ok true
            | Some old ->
                let lands =
                  replace
                  || (strategy <> None
                      && old.Duck_domain.wt_strategy = None)
                in
                if not lands then Ok false
                else
                  let* () =
                    Duck_client.apply call
                      [ Duck_client.replace_op "worktree"
                          [ "project_id"; "directory" ]
                          (Duck_domain.worktree_cells
                             { old with wt_strategy = strategy }) ]
                  in
                  Ok true)
      with
      | Ok landed -> Ok landed
      | Error e -> Error (Sqlite_error e.Duck_db.message))
  | None ->
      Duck_backend.with_duck "worktree" store.path store.duck_token
        (fun state ->
          if state.broken <> None then
            Error (Sqlite_error "worktree duck backend broken")
          else
            match
              Result.bind
                (worktree_fk_project_classified state.duck
                   project_id)
                (fun () ->
                  Duck_domain.worktree_create_classified state.duck
                    ~project_id ~directory ~strategy ~replace
                    ~now_ms:(now_ms ()))
            with
            | Ok landed ->
                Duck_backend.persist "worktree" state;
                Ok landed
            | Error e -> Error (Sqlite_error e.Duck_db.message))

(* ops.remove: returns whether a row was deleted.
   Phase 188: daemon transaction as create above. *)
let worktree_remove (store : t) ~project_id ~directory =
  let* directory = worktree_absolute directory in
  match Duck_client.socket () with
  | Some sock -> (
      match
        Duck_client.with_txn store.path sock (fun call ->
            let* _ =
              Duck_client.get_row call "worktree"
                Duck_db.worktree_columns
                [ ("project_id", Duck_db.Text project_id);
                  ("directory", Duck_db.Text directory) ]
            in
            Result.map (fun n -> n > 0)
              (Duck_client.apply_count call
                 [ Duck_client.delete_keys_op "worktree"
                     [ ("project_id", Duck_db.Text project_id);
                       ("directory", Duck_db.Text directory) ] ]))
      with
      | Ok deleted -> Ok deleted
      | Error e -> Error (Sqlite_error e.Duck_db.message))
  | None ->
      Duck_backend.with_duck "worktree" store.path store.duck_token
        (fun state ->
          if state.broken <> None then
            Error (Sqlite_error "worktree duck backend broken")
          else
            match
              Duck_domain.worktree_delete_classified state.duck
                project_id directory
            with
            | Ok deleted ->
                Duck_backend.persist "worktree" state;
                Ok deleted
            | Error e -> Error (Sqlite_error e.Duck_db.message))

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

let event_latest_seq_sqlite store aggregate_id =
  match
    query_one store [ "seq" ]
      ("FROM event_sequence WHERE aggregate_id = " ^ sql_text aggregate_id)
  with
  | Ok (Some [ Some seq ]) -> int_of_string_opt seq
  | _ -> None

let event_append_sqlite store ~aggregate_id ~type_ ~data =
  let seq =
    match event_latest_seq_sqlite store aggregate_id with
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

let event_log_read_sqlite store ~aggregate_id ~after ?(limit = 512) () =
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

let event_scan_type_sqlite store ~type_ =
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

(* event / event_sequence duck dispatch (phase 19): the durable
   event log lived in sqlite even though both tables were wired
   elsewhere.  Append advances the sequence and inserts the row
   in one locked section; owner is preserved (sqlite upsert
   does not touch owner_id).

   Phase 130: every duck call goes through the classified
   twins (phases 90/101/103) -- a corrupt event segment no
   longer reads as a silent empty replay / zero usage, a
   corrupt event_sequence segment no longer reads as a
   silent None watermark, and append preflights the event
   table before advancing the sequence so a refused append
   persists nothing and leaves no seq gap.  Shapes kept
   (None / [] / result with verbatim message, broken
   backend historical), storage failures log to stderr,
   caller-shape refusals (foreign owner, over-bound cell)
   keep the historical silent Invalid.  Event_sequence.append
   delegates here on the duck path (it used to persist the
   duck seq and insert the row into sqlite, invisible to
   the duck replay). *)
let event_duck (store : t) f =
  Duck_backend.with_duck "event" store.path store.duck_token f

let event_read_classified store label f default =
  event_duck store (fun state ->
      if state.broken <> None then default
      else
        match f state.duck with
        | Ok v -> v
        | Error e ->
            Printf.eprintf "event duck backend: %s failed: %s\n%!"
              label e.Duck_db.message;
            default)

let event_write_error label (e : Duck_db.classified_error) =
  if e.kind <> Duck_db.Other_error then
    Printf.eprintf "event duck backend: %s failed: %s\n%!" label
      e.message;
  Error (Invalid e.message)

let event_latest_seq_embedded (store : t) aggregate_id =
  event_read_classified store "latest_seq"
    (fun duck ->
      Result.map
        (function
          | Some (seq, _) when seq >= 0 -> Some seq | _ -> None)
        (Duck_db.event_sequence_get_classified duck aggregate_id))
    None

let event_append_owned_embedded (store : t) ~owner ~aggregate_id ~type_ ~data =
  let id = "evt_" ^ Message.Identifier.ascending () in
  let created = now_ms () in
  let data_text = Json.to_string data in
  event_duck store (fun state ->
      if state.broken <> None then
        Error (Invalid "event duck backend broken")
      else
        let row seq =
          { Duck_domain.ev_id = id; ev_aggregate_id = aggregate_id;
            ev_seq = Int64.of_int seq; ev_created = created;
            ev_type = type_; ev_data = data_text }
        in
        (* validate and preflight the event table before
           advancing the sequence: a storage refusal here
           journals nothing *)
        match
          Duck_db.check_cells_classified
            (Duck_domain.event_cells (row 0)
            @ [ Duck_db.Text aggregate_id ]
            @ (match owner with
               | Some owner -> [ Duck_db.Text owner ]
               | None -> []))
        with
        | Error e -> event_write_error "append" e
        | Ok () -> (
            match Duck_domain.event_all_classified state.duck with
            | Error e -> event_write_error "append" e
            | Ok _ -> (
                match
                  Duck_db.event_sequence_append_classified
                    state.duck aggregate_id owner
                with
                | Error e -> event_write_error "append" e
                | Ok seq -> (
                    match
                      Duck_domain.event_insert_classified state.duck
                        (row seq)
                    with
                    | Ok () ->
                        Duck_backend.persist "event" state;
                        Ok
                          { event_id = id; aggregate_id; seq;
                            created; type_; data }
                    | Error e -> event_write_error "append" e))))


let durable_of_duck (r : Duck_domain.event_row) =
  match Json.parse r.ev_data with
  | Ok data ->
      Some
        { event_id = r.ev_id; aggregate_id = r.ev_aggregate_id;
          seq = Int64.to_int r.ev_seq; created = r.ev_created;
          type_ = r.ev_type; data }
  | Error _ -> None

let event_log_read_embedded (store : t) ~aggregate_id ~after ?(limit = 512) () =
  event_read_classified store "log_read"
    (fun duck ->
      Result.map
        (fun rows ->
          rows
          |> List.filter
               (fun (r : Duck_domain.event_row) ->
                 r.ev_seq > Int64.of_int after)
          |> List.filter_map durable_of_duck
          |> List.filteri (fun i _ -> i < limit))
        (Duck_domain.event_list_aggregate_classified duck
           aggregate_id))
    []

let event_scan_type_embedded (store : t) ~type_ =
  event_read_classified store "scan_type"
    (fun duck ->
      Result.map
        (fun rows ->
          rows
          |> List.filter
               (fun (r : Duck_domain.event_row) -> r.ev_type = type_)
          |> List.sort
               (fun (a : Duck_domain.event_row) b ->
                 match
                   String.compare a.ev_aggregate_id
                     b.ev_aggregate_id
                 with
                 | 0 -> Int64.compare a.ev_seq b.ev_seq
                 | n -> n)
          |> List.filter_map durable_of_duck)
        (Duck_domain.event_all_classified duck))
    []

(* Phase 188: event/event_sequence remaining entries over
   the daemon.  Append runs in one daemon transaction:
   validate + preflight the event table, read the
   sequence row, compute seq/owner exactly as
   event_sequence_append_classified (foreign owner is
   the verbatim Other_error), then one batch
   (sequence replace + event put).  Reads are whole-table
   row_list with client-side filter/sort/limit matching
   the embedded classified twins.  Unreachable/wrong-db
   keeps None / [] / Error Invalid shapes with an
   explicit stderr line, never an embedded fallback. *)
let daemon_event_rows call =
  Duck_client.rows call "event" Duck_db.event_columns
    Duck_domain.event_row_of_cells

let daemon_event_read (store : t) sock label f default =
  let call = Duck_client.call store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf "event duck daemon: %s failed: %s\n%!"
        label e.Duck_db.message;
      default

let event_latest_seq (store : t) aggregate_id =
  match Duck_client.socket () with
  | None -> event_latest_seq_embedded store aggregate_id
  | Some sock ->
      daemon_event_read store sock "latest_seq"
        (fun call ->
          Result.map
            (function
              | Some [ Duck_db.Text _; Duck_db.Int seq; _ ]
                when seq >= 0L ->
                  Some (Int64.to_int seq)
              | _ -> None)
            (Duck_client.get_row call "event_sequence"
               Duck_db.event_sequence_columns
               [ ("aggregate_id", Duck_db.Text aggregate_id) ]))
        None

let event_append_owned (store : t) ~owner ~aggregate_id ~type_
    ~data =
  match Duck_client.socket () with
  | None ->
      event_append_owned_embedded store ~owner ~aggregate_id
        ~type_ ~data
  | Some sock ->
      let id = "evt_" ^ Message.Identifier.ascending () in
      let created = now_ms () in
      let data_text = Json.to_string data in
      let row seq =
        { Duck_domain.ev_id = id; ev_aggregate_id = aggregate_id;
          ev_seq = Int64.of_int seq; ev_created = created;
          ev_type = type_; ev_data = data_text }
      in
      let result =
        Duck_client.with_txn store.path sock (fun call ->
            let* () =
              Duck_db.check_cells_classified
                (Duck_domain.event_cells (row 0)
                @ [ Duck_db.Text aggregate_id ]
                @ (match owner with
                   | Some owner -> [ Duck_db.Text owner ]
                   | None -> []))
            in
            let* existing_event =
              Duck_client.get_row call "event"
                Duck_db.event_columns [ ("id", Duck_db.Text id) ]
            in
            let* seq_row =
              Duck_client.get_row call "event_sequence"
                Duck_db.event_sequence_columns
                [ ("aggregate_id", Duck_db.Text aggregate_id) ]
            in
            let current =
              match seq_row with
              | Some [ Duck_db.Text _; Duck_db.Int seq; owner_cell ]
                ->
                  Some
                    ( Int64.to_int seq,
                      match owner_cell with
                      | Duck_db.Text s -> Some s
                      | _ -> None )
              | _ -> None
            in
            let decision =
              match current with
              | None -> Ok (0, owner)
              | Some (_, Some cur)
                when owner <> None && owner <> Some cur ->
                  Error
                    (Duck_db.classified Duck_db.Other_error
                       ("event_sequence owned by " ^ cur))
              | Some (seq, cur) ->
                  Ok
                    ( seq + 1,
                      match owner with
                      | Some _ -> owner
                      | None -> cur )
            in
            let* seq, owner' = decision in
            if existing_event <> None then
              Error
                (Duck_db.classified Duck_db.Other_error
                   ("UNIQUE constraint failed: event.id: " ^ id))
            else
              let* () =
                Duck_client.apply call
                  [ Duck_client.replace_op "event_sequence"
                      [ "aggregate_id" ]
                      [ Duck_db.Text aggregate_id;
                        Duck_db.Int (Int64.of_int seq);
                        (match owner' with
                         | Some s -> Duck_db.Text s
                         | None -> Duck_db.Null) ];
                    Duck_client.put_op "event"
                      (Duck_domain.event_cells (row seq)) ]
              in
              Ok
                { event_id = id; aggregate_id; seq; created;
                  type_; data })
      in
      (match result with
       | Ok _ as ok -> ok
       | Error e ->
           if e.Duck_db.kind <> Duck_db.Other_error then
             Printf.eprintf
               "event duck daemon: append failed: %s\n%!"
               e.message;
           Error (Invalid e.message))

let event_append (store : t) ~aggregate_id ~type_ ~data =
  event_append_owned store ~owner:None ~aggregate_id ~type_ ~data

let event_log_read (store : t) ~aggregate_id ~after
    ?(limit = 512) () =
  match Duck_client.socket () with
  | None ->
      event_log_read_embedded store ~aggregate_id ~after ~limit ()
  | Some sock ->
      daemon_event_read store sock "log_read"
        (fun call ->
          Result.map
            (fun rows ->
              rows
              |> List.filter
                   (fun (r : Duck_domain.event_row) ->
                     r.ev_aggregate_id = aggregate_id)
              |> List.sort (fun a b ->
                     match
                       Int64.compare a.Duck_domain.ev_seq b.ev_seq
                     with
                     | 0 -> String.compare a.ev_id b.ev_id
                     | n -> n)
              |> List.filter
                   (fun (r : Duck_domain.event_row) ->
                     r.ev_seq > Int64.of_int after)
              |> List.filter_map durable_of_duck
              |> List.filteri (fun i _ -> i < limit))
            (daemon_event_rows call))
        []

let event_scan_type (store : t) ~type_ =
  match Duck_client.socket () with
  | None -> event_scan_type_embedded store ~type_
  | Some sock ->
      daemon_event_read store sock "scan_type"
        (fun call ->
          Result.map
            (fun rows ->
              rows
              |> List.filter
                   (fun (r : Duck_domain.event_row) ->
                     r.ev_type = type_)
              |> List.sort
                   (fun (a : Duck_domain.event_row) b ->
                     match
                       String.compare a.ev_aggregate_id
                         b.ev_aggregate_id
                     with
                     | 0 -> Int64.compare a.ev_seq b.ev_seq
                     | n -> n)
              |> List.filter_map durable_of_duck)
            (daemon_event_rows call))
        []

(* InstructionState (core/session/instruction-state.ts): per-session
   instruction values persisted as key -> hash in instruction_state
   plus hash -> JSON value blobs in instruction_blob. Load returns
   the dereferenced key -> value map; save replaces current_values
   (initial_values/epoch kept from first insert) and upserts blobs. *)
let instruction_values_load store session_id =
  match instruction_state_get_row store session_id with
  | None -> []
  | Some state_row -> (
      let raw = state_row.Duck_domain.is_current in
      match Json.parse raw with
      | Ok (Json.Object fields) ->
          List.filter_map
            (fun (key, hash) ->
              match hash with
              | Json.String hash -> (
                  match instruction_blob_get_row store hash with
                  | Some value -> (
                      match Json.parse value with
                      | Ok json -> Some (key, json)
                      | Error _ -> None)
                  | None -> None)
              | _ -> None)
            fields
      | _ -> [])

let instruction_values_save (store : t) session_id values =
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
  (* instruction_blob dispatches with the state row (phase 13):
     both in sqlite by default, both in the shared duck file
     under --db duck.  Blobs written to sqlite before the
     switch are not migrated.  Phase 184: over the daemon
     the blob replaces and the state save land as one
     batch in one transaction (an over-bound blob refuses
     the whole save instead of the embedded per-write
     drop leaving a dangling hash). *)
  match Duck_client.socket () with
  | Some sock ->
      (match
         Duck_client.with_txn store.path sock (fun call ->
             let* () =
               instruction_daemon_fk_session call
                 "instruction_state" session_id
             in
             let* _ =
               Duck_client.get_rows_many call "instruction_blob"
                 Duck_db.instruction_blob_columns [ "hash" ]
                 (List.map
                    (fun (_, hash) -> [ Duck_db.Text hash ])
                    hashes)
             in
             let* old_state =
               instruction_daemon_state_get call session_id
             in
             let blob_ops =
               List.map2
                 (fun (_, value) (_, hash) ->
                   Duck_client.replace_op "instruction_blob"
                     [ "hash" ]
                     (Duck_domain.instruction_blob_cells
                        { Duck_domain.ib_hash = hash;
                          ib_value = Some (Json.to_string value) }))
                 values hashes
             in
             daemon_apply call
               (blob_ops
               @ [ instruction_state_save_current_op old_state
                     session_id current ]))
       with
       | Ok () -> ()
       | Error e ->
           Printf.eprintf
             "instruction duck daemon: values save refused: %s\n%!"
             e.Duck_db.message)
  | None ->
  if
    instruction_preflight_classified store "values save"
         [ (fun duck ->
             Result.map ignore
               (Duck_domain.instruction_blob_all_classified duck));
           (fun duck ->
             Result.map ignore
               (Duck_domain.instruction_state_all_classified duck));
           (fun duck ->
             instruction_fk_session_classified duck
               "instruction_state" session_id) ]
  then begin
    List.iter2
      (fun (_, value) (_, hash) ->
        instruction_blob_put_row store hash
          (Some (Json.to_string value)))
      values hashes;
    instruction_state_save_current_row store session_id current
  end

(* InstructionState.advanceEpoch (instruction-state.ts): on
   compaction end the current values become the new epoch baseline
   at the compaction event seq, so pre-epoch update notices drop
   out of history/context-usage. No row: nothing to advance. *)
let instruction_advance_epoch store session_id epoch_start =
  instruction_state_advance_row store session_id epoch_start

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

(* Notice rows (seq, data) from typed session_message
   rows: system rows in [epoch, seq] carrying the
   instructions notice.  Shared by the embedded and
   daemon instruction_at reads and the daemon fork seed. *)
let instruction_notice_rows rows session_id epoch seq =
  rows
  |> List.filter (fun (r : Duck_db.session_message_row) ->
         r.sm_session_id = session_id && r.sm_type = "system"
         && r.sm_seq >= epoch && r.sm_seq <= seq)
  |> List.stable_sort (fun a b ->
         compare a.Duck_db.sm_seq b.Duck_db.sm_seq)
  |> List.filter_map (fun (r : Duck_db.session_message_row) ->
         match Json.parse r.Duck_db.sm_data with
         | Ok (Json.Object fields) -> (
             match List.assoc_opt "metadata" fields with
             | Some (Json.Object metadata)
               when List.assoc_opt "notice" metadata
                    = Some (Json.String "instructions") ->
                 Some (r.Duck_db.sm_seq, r.Duck_db.sm_data)
             | _ -> None)
         | _ -> None)

(* Pure InstructionState.at over a state row and its
   notice rows ([None] notices = unreadable segment). *)
let instruction_at_of state_row notice_rows seq =
  let epoch = state_row.Duck_domain.is_epoch_start in
  let through = state_row.is_through_seq in
  let initial = state_row.is_initial in
  let current = state_row.is_current in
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
    match notice_rows with
    | None -> None
    | Some rows -> (
        let notices =
          List.map
            (fun (notice_seq, data) ->
              match Json.parse data with
              | Ok (Json.Object fields) -> (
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
            rows
        in
        if List.exists (fun notice -> notice = None) notices then
          None
        else
          let notices =
            List.filter_map (fun notice -> notice) notices
          in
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
                  at_current =
                    hash_map_to_json_text current_values;
                })

let instruction_at (store : t) session_id seq =
  match instruction_state_get_row store session_id with
  | Some state_row ->
      let epoch = state_row.Duck_domain.is_epoch_start in
      (* notices live in session_message.  Phase 131:
         classified read; a corrupt session_message
         segment is None (fork seed takes its
         fresh-baseline path), not a silent empty notice
         list answering the stale epoch baseline.  Broken
         backend keeps its historical empty-list shape.
         Phase 184: over the daemon the notice rows ride
         row_list in the same dispatch as the state row. *)
      let notice_rows =
        match Duck_client.socket () with
        | Some sock ->
            let call = Duck_client.call store.path sock in
            (match
               Duck_client.list_rows call "session_message"
                 Duck_db.session_message_columns
             with
             | Error e ->
                 Printf.eprintf
                   "session_message duck daemon: \
                    instruction_at failed: %s\n%!"
                   e.Duck_db.message;
                 None
             | Ok rows ->
                 Some
                   (instruction_notice_rows
                      (List.filter_map
                         Duck_db.session_message_row_of_cells rows)
                      session_id epoch seq))
        | None ->
            duck_with store (fun state ->
                if state.broken <> None then Some []
                else
                  match
                    Duck_domain.session_message_list_classified
                      state.duck session_id ~type_:"system" ()
                  with
                  | Error e ->
                      Printf.eprintf
                        "session_message duck backend: \
                         instruction_at failed: %s\n%!"
                        e.Duck_db.message;
                      None
                  | Ok rows ->
                      Some
                        (instruction_notice_rows rows session_id
                           epoch seq))
      in
      instruction_at_of state_row notice_rows seq
  | None -> None

(* Fork seeding (projector.ts projectFork): the fork inherits the
   parent's instruction entries and instruction state. The parent
   state through the copied history (InstructionState.at) keeps
   the fork's prompt identical to the parent's; before the
   parent's last compaction (or with unrecorded notice deltas)
   that state is gone, so the newest values become a fresh
   baseline after the copied seq, superseding copied notices.
   No parent state: nothing seeded. *)
let instruction_fork_seed (store : t) ~parent_id ~child_id ~copied_seq =
  match Duck_client.socket () with
  | Some sock ->
      (* phase 184: preflight, entry copy, parent state,
         notice read and state seed in one daemon
         transaction, applied as one batch *)
      (match
         Duck_client.with_txn store.path sock (fun call ->
             let* entries = instruction_daemon_entry_rows call in
             let* states =
               Duck_client.get_many call "instruction_state"
                 Duck_db.instruction_state_columns
                 [ "session_id" ]
                 [ [ Duck_db.Text parent_id ];
                   [ Duck_db.Text child_id ] ]
                 Duck_domain.instruction_state_row_of_cells
             in
             let parent_state, child_state =
               match states with
               | [ p; c ] -> (p, c)
               | _ -> (None, None)
             in
             let* () =
               instruction_daemon_fk_session call
                 "instruction_entry" child_id
             in
             let copy_ops =
               instruction_entries_copy_ops entries ~parent_id
                 ~child_id ~now_ms:(now_ms ())
             in
             match parent_state with
             | None -> daemon_apply call copy_ops
             | Some parent_row ->
                 let current = parent_row.Duck_domain.is_current in
                 let* at =
                   if copied_seq < 0 then Ok None
                   else
                     let* rows =
                       Duck_client.list_rows call "session_message"
                         Duck_db.session_message_columns
                     in
                     Ok
                       (instruction_at_of parent_row
                          (Some
                             (instruction_notice_rows
                                (List.filter_map
                                   Duck_db
                                   .session_message_row_of_cells
                                   rows)
                                parent_id
                                parent_row.Duck_domain.is_epoch_start
                                copied_seq))
                          copied_seq)
                 in
                 let epoch_start, through_seq, initial_values,
                     current_values =
                   match at with
                   | Some at ->
                       ( at.at_epoch_start, at.at_through_seq,
                         at.at_initial, at.at_current )
                   | None ->
                       ( copied_seq + 1, copied_seq + 1, current,
                         current )
                 in
                 let child_has_state = child_state <> None in
                 let state_ops =
                   if child_has_state then []
                   else
                     [ Duck_client.put_op "instruction_state"
                         (Duck_domain.instruction_state_cells
                            { Duck_domain.is_session_id = child_id;
                              is_epoch_start = epoch_start;
                              is_through_seq = through_seq;
                              is_initial = initial_values;
                              is_current = current_values }) ]
                 in
                 daemon_apply call (copy_ops @ state_ops))
       with
       | Ok () -> ()
       | Error e ->
           Printf.eprintf
             "instruction duck daemon: fork seed refused: %s\n%!"
             e.Duck_db.message)
  | None ->
  if
    not ((instruction_preflight_classified store "fork seed"
            [ (fun duck ->
                Result.map ignore
                  (Duck_domain.instruction_entry_all_classified duck));
              (fun duck ->
                Result.map ignore
                  (Duck_domain.instruction_state_all_classified duck));
              (fun duck ->
                instruction_fk_session_classified duck
                  "instruction_entry" child_id) ]))
  then ()
  else begin
  instruction_entries_copy_rows store ~parent_id ~child_id;
  match instruction_state_get_row store parent_id with
  | Some parent_row ->
      let current = parent_row.Duck_domain.is_current in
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
      instruction_state_insert_ignore_row store
        { Duck_domain.is_session_id = child_id;
          is_epoch_start = epoch_start;
          is_through_seq = through_seq;
          is_initial = initial_values;
          is_current = current_values }
  | None -> ()
  end

(* Durable seq of one stored message (fork boundary copiedSeq). *)
let message_seq_sqlite store session_id message_id =
  match
    query_one store [ "seq" ]
      ("FROM session_message WHERE session_id = " ^ sql_text session_id
      ^ " AND id = " ^ sql_text message_id)
  with
  | Ok (Some [ Some raw ]) -> int_of_string_opt raw
  | _ -> None

let message_seq_embedded store session_id message_id =
  duck_with store (fun state ->
      if state.broken <> None then None
      else
        (* phase 125: classified probe; a corrupt segment
           keeps the None shape but is not silent, so fork
           callers falling back to a copy index leave a
           trace *)
        match
          Duck_domain.session_message_get_classified state.duck
            message_id
        with
        | Error e ->
            Printf.eprintf
              "session_message duck backend: message_seq \
               failed: %s\n%!"
              e.Duck_db.message;
            None
        | Ok (Some row) when row.sm_session_id = session_id ->
            Some row.sm_seq
        | Ok _ -> None)

let message_seq store session_id message_id =
  match Duck_client.socket () with
  | None -> message_seq_embedded store session_id message_id
  | Some sock ->
      let call = Duck_client.call store.path sock in
      (match
         Duck_client.get call "session_message"
           Duck_db.session_message_columns
           [ ("id", Duck_db.Text message_id) ]
           Duck_db.session_message_row_of_cells
       with
       | Error e ->
           Printf.eprintf
             "session_message duck daemon: message_seq failed: \
              %s\n%!"
             e.Duck_db.message;
           None
       | Ok old -> (
           match old with
           | Some row when row.sm_session_id = session_id ->
               Some row.sm_seq
           | _ -> None))

let instruction_epoch_start store session_id =
  Option.map
    (fun r -> r.Duck_domain.is_epoch_start)
    (instruction_state_get_row store session_id)

(* Advance at the session's latest durable event seq (the
   compaction.ended projector seq in the original). *)
let instruction_advance_epoch_current (store : t) session_id =
  (* phase 130: a corrupt event segment must not read as
     "latest seq 0" and reset the epoch to 0; the 0 shape
     is kept but the advance is skipped (broken backend
     keeps the historical default) *)
  let seq =
    match Duck_client.socket () with
    | Some sock ->
        (* phase 184: the event-seq read rides the daemon
           too, so the advance below does not reset the
           epoch from an embedded empty read *)
        let call = Duck_client.call store.path sock in
        (match
           Duck_client.list_rows call "event" Duck_db.event_columns
         with
         | Ok rows ->
             Some
               (rows
               |> List.filter_map Duck_domain.event_row_of_cells
               |> List.filter (fun (r : Duck_domain.event_row) ->
                      r.ev_aggregate_id = session_id)
               |> List.fold_left
                    (fun acc (r : Duck_domain.event_row) ->
                      max acc (Int64.to_int r.ev_seq))
                    0)
         | Error e ->
             Printf.eprintf
               "event duck daemon: advance_epoch_current \
                failed: %s\n%!"
               e.Duck_db.message;
             None)
    | None ->
    event_duck store (fun state ->
        if state.broken <> None then Some 0
        else
          match
            Duck_domain.event_list_aggregate_classified state.duck
              session_id
          with
          | Ok rows ->
              Some
                (List.fold_left
                   (fun acc (r : Duck_domain.event_row) ->
                     max acc (Int64.to_int r.ev_seq))
                   0 rows)
          | Error e ->
              Printf.eprintf
                "event duck backend: advance_epoch_current \
                 failed: %s\n%!"
                e.Duck_db.message;
              None)
  in
  match seq with
  | Some seq ->
      instruction_advance_epoch store session_id seq;
      seq
  | None -> 0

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

let stats_compaction_usage_sqlite store ~session_ids ~from_ms ~to_ms =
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
let session_environment_ready (store : t) session_id =
  (* phase 184: rides duck_session_row, so the daemon
     dispatch applies; error/broken keep the true shape *)
  match duck_session_row store session_id with
  | Error _ -> true
  | Ok (Some cells) -> (
      match List.nth_opt cells 2 with
      | Some (Duck_db.Text _) -> false
      | _ -> true)
  | Ok None -> true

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

let stats_main_usage_sqlite store ~session_ids ~from_ms ~to_ms =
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
   None unless every requested session is in session_v2 (duck
   sessions are not, so --db duck stats keep the caller's
   in-memory fallback; duck part rows are not read here). *)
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

let stats_activity_sqlite store ~session_ids ~from_ms ~to_ms ~day_expr =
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

let stats_models_sqlite store ~session_ids ~from_ms ~to_ms =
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
let stats_tools_sqlite store ~session_ids ~from_ms ~to_ms =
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


(* ---- stats duck scan (phase 19) ----

   The stats aggregations above read session_v2/session_message/
   session_part/event through sqlite joins, so --db duck stats
   returned None and callers fell back to the memory loop (which
   misses sessions not loaded).  The duck scan below mirrors
   the SQL: same scope (session ids, [from_ms, to_ms), fork
   rule), same per-row token clamp, model grouping, tool union
   (part rows + inline content tools) and compaction filter.
   Activity day grouping only supports the UTC unixepoch day
   expression the caller passes; anything else returns None
   and the caller's memory loop keeps its localtime day key. *)

type stats_duck_session = {
  sds_id : string;
  sds_parent : string option;
  sds_fork : string option;
  sds_created : int64;
}

(* Phase 187: the stats scan reads through a row source so
   the same aggregation runs embedded (classified twins) or
   over the daemon (whole-table row_list inside one daemon
   transaction, aggregation client-side).  Only the tables
   an entry point needs are fetched, and a fetch error is
   stored in the source so each consumer keeps its embedded
   precedence, stderr label and None shape; a daemon that
   cannot be reached / serves another file is an explicit
   stderr line and None, never an embedded fallback scan. *)
type stats_source = {
  ss_sessions :
    (Duck_db.cell list list, Duck_db.classified_error) result;
  ss_messages :
    (Duck_db.session_message_row list, Duck_db.classified_error)
    result;
  ss_parts :
    (Duck_domain.session_part_row list, Duck_db.classified_error)
    result;
  ss_events :
    (Duck_domain.event_row list, Duck_db.classified_error) result;
}

let stats_duck_sessions source session_ids =
  let rows =
    match source.ss_sessions with
    | Ok rows -> rows
    | Error e ->
        Printf.eprintf "session_v2 duck backend: list failed: %s\n%!"
          e.Duck_db.message;
        []
  in
  let text cells i =
    match List.nth_opt cells i with
    | Some (Duck_db.Text v) -> Some v
    | _ -> None
  in
  let found =
    List.filter_map
      (fun cells ->
        match text cells 0 with
        | Some id when List.mem id session_ids ->
            Some
              { sds_id = id; sds_parent = text cells 3;
                sds_fork = text cells 4;
                sds_created =
                  (match List.nth_opt cells 27 with
                   | Some (Duck_db.Int n) -> n
                   | _ -> 0L) }
        | _ -> None)
      rows
  in
  if List.length found = List.length session_ids then Some found
  else None

let stats_json_number json path =
  let rec go value = function
    | [] -> (
        match value with
        | Json.Number raw -> float_of_string_opt raw
        | _ -> None)
    | key :: rest -> (
        match Json.find key value with
        | Some next -> go next rest
        | None -> None)
  in
  go json path

let stats_json_string json path =
  let rec go value = function
    | [] -> (
        match value with Json.String v -> Some v | _ -> None)
    | key :: rest -> (
        match Json.find key value with
        | Some next -> go next rest
        | None -> None)
  in
  go json path

let stats_clamped json path =
  max 0. (Option.value (stats_json_number json path) ~default:0.)

(* (session, message row, parsed data) in scope, assistant or
   user as requested by [types].  Phase 131: classified
   scan; a corrupt session_message segment is None (the
   stats caller falls back to its memory loop), not a
   silent empty scan answering Some zeros. *)
let stats_duck_messages source sessions ~from_ms ~to_ms ~types =
  let by_id =
    List.map (fun s -> (s.sds_id, s)) sessions
  in
  match source.ss_messages with
  | Error e ->
      Printf.eprintf
        "session_message duck backend: stats failed: %s\n%!"
        e.Duck_db.message;
      None
  | Ok rows ->
      Some
        (rows
        |> List.filter_map (fun (r : Duck_db.session_message_row) ->
         match List.assoc_opt r.sm_session_id by_id with
         | None -> None
         | Some session ->
             if
               List.mem r.sm_type types
               && r.sm_created >= Int64.of_int from_ms
               && r.sm_created < Int64.of_int to_ms
               && (session.sds_fork = None
                  || r.sm_created >= session.sds_created)
             then
               match Json.parse r.sm_data with
               | Ok json -> Some (session, r, json)
               | Error _ -> Some (session, r, Json.Null)
             else None))

let stats_duck_read (store : t) ~tables f =
  match Duck_client.socket () with
  | Some sock -> (
      match
        Duck_client.with_txn store.path sock (fun call ->
            let fetch table columns parse =
              if List.mem table tables then
                Duck_client.rows call table columns parse
              else Ok []
            in
            Ok
              { ss_sessions =
                  (if List.mem "session_v2" tables then
                     daemon_session_rows call
                   else Ok []);
                ss_messages =
                  fetch "session_message"
                    Duck_db.session_message_columns
                    Duck_db.session_message_row_of_cells;
                ss_parts =
                  fetch "session_part" Duck_db.session_part_columns
                    Duck_domain.session_part_row_of_cells;
                ss_events =
                  fetch "event" Duck_db.event_columns
                    Duck_domain.event_row_of_cells })
      with
      | Ok source -> f source
      | Error e ->
          Printf.eprintf "stats duck daemon: read failed: %s\n%!"
            e.Duck_db.message;
          None)
  | None ->
      Duck_backend.with_duck "stats" store.path store.duck_token
        (fun state ->
          if state.broken <> None then None
          else
            let duck = state.duck in
            f
              { ss_sessions =
                  (if List.mem "session_v2" tables then
                     Duck_domain.session_v2_all_classified duck
                   else Ok []);
                ss_messages =
                  (if List.mem "session_message" tables then
                     Duck_domain.session_message_all_classified duck
                   else Ok []);
                ss_parts =
                  (if List.mem "session_part" tables then
                     Duck_domain.session_part_all_classified duck
                   else Ok []);
                ss_events =
                  (if List.mem "event" tables then
                     Duck_domain.event_all_classified duck
                   else Ok []) })

let stats_main_usage (store : t) ~session_ids ~from_ms ~to_ms =
  if session_ids = [] then None
  else
    stats_duck_read store
      ~tables:[ "session_v2"; "session_message" ]
      (fun source ->
        match stats_duck_sessions source session_ids with
        | None -> None
        | Some sessions -> (
            match
              stats_duck_messages source sessions ~from_ms ~to_ms
                ~types:[ "user"; "assistant" ]
            with
            | None -> None
            | Some messages ->
            (* SQL counts DISTINCT sessions joined to an
               in-scope message, not every requested session *)
            let count_sessions pred =
              messages
              |> List.filter (fun (session, _, _) -> pred session)
              |> List.map (fun (session, _, _) -> session.sds_id)
              |> List.sort_uniq String.compare
              |> List.length
            in
            let sum f =
              List.fold_left (fun acc m -> acc +. f m) 0. messages
            in
            let assistant_tokens path (session, r, json) =
              ignore session;
              if r.Duck_db.sm_type = "assistant" then
                stats_clamped json path
              else 0.
            in
            Some
              { main_sessions =
                  count_sessions (fun s -> s.sds_parent = None);
                main_subagents =
                  count_sessions (fun s -> s.sds_parent <> None);
                main_prompts =
                  List.length
                    (List.filter
                       (fun (session, r, _) ->
                         r.Duck_db.sm_type = "user"
                         && session.sds_parent = None)
                       messages);
                main_steps =
                  List.length
                    (List.filter
                       (fun (_, r, _) ->
                         r.Duck_db.sm_type = "assistant")
                       messages);
                main_input =
                  sum (assistant_tokens [ "tokens"; "input" ]);
                main_output =
                  sum (assistant_tokens [ "tokens"; "output" ]);
                main_reasoning =
                  sum (assistant_tokens [ "tokens"; "reasoning" ]);
                main_cache_read =
                  sum (assistant_tokens [ "tokens"; "cache"; "read" ]);
                main_cache_write =
                  sum (assistant_tokens [ "tokens"; "cache"; "write" ]);
                main_cost =
                  sum (fun (_, r, json) ->
                      if r.Duck_db.sm_type = "assistant" then
                        Option.value
                          (stats_json_number json [ "cost" ])
                          ~default:0.
                      else 0.) }))

let stats_activity (store : t) ~session_ids ~from_ms ~to_ms ~day_expr =
  if
    not
      (let needle = "'unixepoch'" in
       let rec contains i =
         i + String.length needle <= String.length day_expr
         && (String.sub day_expr i (String.length needle) = needle
            || contains (i + 1))
       in
       contains 0)
  then None
  else
    stats_duck_read store
      ~tables:[ "session_v2"; "session_message" ]
      (fun source ->
        match stats_duck_sessions source session_ids with
        | None -> None
        | Some sessions -> (
            match
              stats_duck_messages source sessions ~from_ms ~to_ms
                ~types:[ "assistant" ]
            with
            | None -> None
            | Some messages ->
            let counts = Hashtbl.create 16 in
            messages
            |> List.iter (fun (_, r, _) ->
                   let tm =
                     Unix.gmtime
                       (Int64.to_float r.Duck_db.sm_created /. 1000.)
                   in
                   let day =
                     Printf.sprintf "%04d-%02d-%02d"
                       (tm.Unix.tm_year + 1900) (tm.tm_mon + 1)
                       tm.tm_mday
                   in
                   Hashtbl.replace counts day
                     (1
                     + Option.value (Hashtbl.find_opt counts day)
                         ~default:0));
            Some
              (Hashtbl.fold (fun day n acc -> (day, n) :: acc) counts []
              |> List.sort (fun (a, _) (b, _) -> String.compare a b))))

let stats_models (store : t) ~session_ids ~from_ms ~to_ms =
  stats_duck_read store
    ~tables:[ "session_v2"; "session_message" ]
    (fun source ->
      match stats_duck_sessions source session_ids with
      | None -> None
      | Some sessions -> (
          match
            stats_duck_messages source sessions ~from_ms ~to_ms
              ~types:[ "assistant" ]
          with
          | None -> None
          | Some messages ->
          let groups = Hashtbl.create 16 in
          messages
          |> List.iter (fun (_, _, json) ->
                 let provider =
                   Option.value
                     (stats_json_string json
                        [ "model"; "providerID" ])
                     ~default:""
                 in
                 let id =
                   Option.value
                     (stats_json_string json [ "model"; "id" ])
                     ~default:""
                 in
                 if provider <> "" && id <> "" then begin
                   let variant =
                     match
                       stats_json_string json [ "model"; "variant" ]
                     with
                     | Some "" | None -> None
                     | some -> some
                   in
                   let key = (provider, id, variant) in
                   let cur =
                     Option.value (Hashtbl.find_opt groups key)
                       ~default:
                         { model_provider = provider;
                           model_id = id; model_variant = variant;
                           model_steps = 0; model_input = 0.;
                           model_output = 0.; model_reasoning = 0.;
                           model_cache_read = 0.;
                           model_cache_write = 0.; model_cost = 0. }
                   in
                   Hashtbl.replace groups key
                     { cur with
                       model_steps = cur.model_steps + 1;
                       model_input =
                         cur.model_input
                         +. stats_clamped json [ "tokens"; "input" ];
                       model_output =
                         cur.model_output
                         +. stats_clamped json [ "tokens"; "output" ];
                       model_reasoning =
                         cur.model_reasoning
                         +. stats_clamped json
                              [ "tokens"; "reasoning" ];
                       model_cache_read =
                         cur.model_cache_read
                         +. stats_clamped json
                              [ "tokens"; "cache"; "read" ];
                       model_cache_write =
                         cur.model_cache_write
                         +. stats_clamped json
                              [ "tokens"; "cache"; "write" ];
                       model_cost =
                         cur.model_cost
                         +. Option.value
                              (stats_json_number json [ "cost" ])
                              ~default:0. }
                 end);
          Some (Hashtbl.fold (fun _ v acc -> v :: acc) groups [])))

let stats_tools (store : t) ~session_ids ~from_ms ~to_ms =
  stats_duck_read store
    ~tables:[ "session_v2"; "session_message"; "session_part" ]
    (fun source ->
      match stats_duck_sessions source session_ids with
      | None -> None
      | Some sessions -> (
          match
            stats_duck_messages source sessions ~from_ms ~to_ms
              ~types:[ "assistant" ]
          with
          | None -> None
          | Some messages ->
          let message_ids =
            List.map (fun (_, r, _) -> r.Duck_db.sm_id) messages
          in
          let tool_of_json json =
            let name =
              match stats_json_string json [ "name" ] with
              | Some "" | None -> None
              | some -> some
            in
            let status = stats_json_string json [ "state"; "status" ] in
            let duration =
              match stats_json_number json [ "time"; "completed" ] with
              | None -> None
              | Some completed ->
                  let started =
                    match stats_json_number json [ "time"; "ran" ] with
                    | Some ran -> ran
                    | None ->
                        Option.value
                          (stats_json_number json [ "time"; "created" ])
                          ~default:0.
                  in
                  Some (completed -. started)
            in
            (name, status, duration)
          in
          match source.ss_parts with
          | Error e ->
              Printf.eprintf
                "session_part duck backend: stats_tools \
                 failed: %s\n%!"
                e.Duck_db.message;
              None
          | Ok part_rows ->
          let from_parts =
            part_rows
            |> List.filter
                 (fun (part : Duck_domain.session_part_row) ->
                   part.sp_type = "tool"
                   && List.mem part.sp_message_id message_ids)
            |> List.filter_map
                 (fun (part : Duck_domain.session_part_row) ->
                   match Json.parse part.sp_data with
                   | Ok json -> Some (tool_of_json json)
                   | Error _ -> None)
          in
          let from_inline =
            messages
            |> List.concat_map (fun (_, _, json) ->
                   match Json.find "content" json with
                   | Some (Json.Array items) ->
                       items
                       |> List.filter
                            (fun item ->
                              stats_json_string item [ "type" ]
                              = Some "tool")
                       |> List.map tool_of_json
                   | _ -> [])
          in
          let groups = Hashtbl.create 16 in
          List.iter
            (fun (name, status, duration) ->
              let cur =
                Option.value (Hashtbl.find_opt groups name)
                  ~default:
                    { tool_name = name; tool_calls = 0;
                      tool_succeeded = 0; tool_failed = 0;
                      tool_unfinished = 0; tool_durations = [] }
              in
              Hashtbl.replace groups name
                { cur with
                  tool_calls = cur.tool_calls + 1;
                  tool_succeeded =
                    cur.tool_succeeded
                    + (if status = Some "completed" then 1 else 0);
                  tool_failed =
                    cur.tool_failed
                    + (if status = Some "error" then 1 else 0);
                  tool_unfinished =
                    cur.tool_unfinished
                    + (if
                         status <> Some "completed"
                         && status <> Some "error"
                       then 1
                       else 0);
                  tool_durations =
                    (match duration with
                     | Some d -> d :: cur.tool_durations
                     | None -> cur.tool_durations) })
            (from_parts @ from_inline);
          Some
            (Hashtbl.fold
               (fun _ v acc ->
                 { v with
                   tool_durations = List.rev v.tool_durations }
                 :: acc)
               groups [])))

let stats_compaction_usage (store : t) ~session_ids ~from_ms ~to_ms =
  if session_ids = [] then None
  else
    stats_duck_read store ~tables:[ "event" ] (fun source ->
        (* phase 130: a corrupt event segment is None
           (caller memory fallback), not silent Some zeros *)
        match source.ss_events with
        | Error e ->
            Printf.eprintf
              "event duck backend: stats_compaction_usage \
               failed: %s\n%!"
              e.Duck_db.message;
            None
        | Ok event_rows ->
        let rows =
          event_rows
          |> List.filter (fun (r : Duck_domain.event_row) ->
                 r.ev_type = "session.usage.recorded"
                 && List.mem r.ev_aggregate_id session_ids
                 && r.ev_created >= Int64.of_int from_ms
                 && r.ev_created < Int64.of_int to_ms)
          |> List.filter_map (fun (r : Duck_domain.event_row) ->
                 match Json.parse r.ev_data with
                 | Ok json
                   when stats_json_string json [ "source" ]
                        = Some "compaction"
                        && stats_json_number json [ "cost" ] <> None
                        && stats_json_number json [ "tokens"; "input" ]
                           <> None
                        && stats_json_number json [ "tokens"; "output" ]
                           <> None
                        && stats_json_number json
                             [ "tokens"; "reasoning" ]
                           <> None
                        && stats_json_number json
                             [ "tokens"; "cache"; "read" ]
                           <> None
                        && stats_json_number json
                             [ "tokens"; "cache"; "write" ]
                           <> None ->
                     Some json
                 | _ -> None)
        in
        let sum path =
          List.fold_left
            (fun acc json -> acc +. stats_clamped json path)
            0. rows
        in
        Some
          { usage_input = sum [ "tokens"; "input" ];
            usage_output = sum [ "tokens"; "output" ];
            usage_reasoning = sum [ "tokens"; "reasoning" ];
            usage_cache_read = sum [ "tokens"; "cache"; "read" ];
            usage_cache_write = sum [ "tokens"; "cache"; "write" ];
            usage_cost =
              List.fold_left
                (fun acc json ->
                  acc
                  +. Option.value (stats_json_number json [ "cost" ])
                       ~default:0.)
                0. rows })

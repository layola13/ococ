(* Space rows (space table) persistence, duck-db phase 11.

   Extracted from server_media's space persistence
   (core/src/space.ts SpaceRows): meta rows for the epoch and
   each space's floor live in the empty space at revision 0,
   data rows carry (space, key, value, revision) with value
   NULL as tombstone.  Dispatches on the shared
   [--db duck|sqlite] backend: explicit sqlite SQL is the
   original server_media scripts verbatim; [--db duck] stores
   rows in the shared duck file.  The space table has no FK,
   so nothing cascades either way (docs/DUCK-DB.md).  The
   in-memory space state in server_media is unchanged; only
   persistence moves here. *)

type row = Duck_db.space_row

let meta = ""

let floor_key space = "floor:" ^ space

let with_space (db : Sqlite_store.t) f =
  Duck_backend.with_duck "space" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

(* phase 120: classified twins throughout Space_store; a
   corrupt segment keeps the historical plain-shape default
   (None/[]/unit) plus a stderr classified-failure line, and
   writes refuse with zero writes instead of blind-inserting
   duplicate (space,key) rows.  Caller-shape refusals keep
   the historical "dropped" wording verbatim. *)
let report_read label (e : Duck_db.classified_error) =
  Printf.eprintf "space duck backend: %s failed: %s\n%!" label
    e.Duck_db.message

let report_write label (e : Duck_db.classified_error) =
  if e.Duck_db.kind = Duck_db.Other_error then
    Printf.eprintf "space duck backend: %s dropped: %s\n%!" label
      e.Duck_db.message
  else report_read label e

let epoch_row epoch =
  { Duck_db.sp_space = meta; sp_key = "epoch";
    sp_value = Some epoch; sp_revision = 0L }

(* SpaceRows.epoch claim: INSERT ... ON CONFLICT DO NOTHING,
   then read the stored epoch back (the stored one wins).
   None when the store cannot be read/written. *)
let epoch_claim (db : Sqlite_store.t) epoch =
  with_space db (fun state ->
      if state.broken <> None then None
      else
        match
          Duck_db.space_insert_ignore_classified state.duck
            (epoch_row epoch)
        with
        | Ok () -> (
            Duck_backend.persist "space" state;
            match
              Duck_db.space_get_classified state.duck meta "epoch"
            with
            | Ok (Some r) -> r.Duck_db.sp_value
            | Ok None -> None
            | Error e ->
                report_read "epoch claim" e;
                None)
        | Error e ->
            report_write "epoch claim" e;
            None)

(* Epoch re-persist: ON CONFLICT DO UPDATE SET value only. *)
let persist_epoch (db : Sqlite_store.t) epoch =
  with_space db (fun state ->
      if state.broken = None then
        match
          Duck_db.space_set_value_classified state.duck ~space:meta
            ~key:"epoch" ~value:(Some epoch)
        with
        | Ok () -> Duck_backend.persist "space" state
        | Error e -> report_write "epoch persist" e)

(* Meta rows (space = "") as (key, value) pairs. *)
let meta_rows (db : Sqlite_store.t) =
  with_space db (fun state ->
      if state.broken <> None then []
      else
        match Duck_db.space_meta_rows_classified state.duck with
        | Ok rows ->
            List.map
              (fun r -> (r.Duck_db.sp_key, r.Duck_db.sp_value))
              rows
        | Error e ->
            report_read "meta_rows" e;
            [])

(* Data rows (space <> ""), ORDER BY space, revision: the
   attach-time full reload. *)
let data_rows (db : Sqlite_store.t) =
  with_space db (fun state ->
      if state.broken <> None then []
      else
        match Duck_db.space_data_rows_classified state.duck with
        | Ok rows -> rows
        | Error e ->
            report_read "data_rows" e;
            [])

(* SpaceRows.write: batch upsert in one transaction.  The duck
   path bound-checks the whole batch before any row moves, so
   a rejected batch (e.g. a value over the 1 MiB cell bound)
   writes nothing and is dropped with a stderr note, matching
   the other duck tables. *)
let write_batch (db : Sqlite_store.t) rows =
  with_space db (fun state ->
      if state.broken = None then
        match
          Duck_db.space_upsert_batch_classified state.duck rows
        with
        | Ok () -> Duck_backend.persist "space" state
        | Error e -> report_write "write batch" e)

(* SpaceRows.purge persistence: delete tombstones at or below
   [highest] and upsert the floor meta row (value only). *)
let purge (db : Sqlite_store.t) ~space ~highest =
  with_space db (fun state ->
      if state.broken = None then
        match
          Duck_db.space_purge_tombstones_classified state.duck
            ~space ~highest:(Int64.of_int highest)
        with
        | Ok _ -> Duck_backend.persist "space" state
        | Error e -> report_write "purge" e)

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
   persistence moves here.

   Phase 189: thin-client dispatch -- under
   OPENCODE_DUCK_DAEMON every entry rides the daemon
   frame protocol (whole-table row_list reads, composite
   writes in one daemon transaction); unset keeps the
   embedded path.  Unreachable/wrong-db keeps the
   embedded shapes (None / [] / dropped write) with an
   explicit stderr line, never a silent embedded
   fallback. *)

type row = Duck_domain.space_row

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
  { Duck_domain.sp_space = meta; sp_key = "epoch";
    sp_value = Some epoch; sp_revision = 0L }

(* SpaceRows.epoch claim: INSERT ... ON CONFLICT DO NOTHING,
   then read the stored epoch back (the stored one wins).
   None when the store cannot be read/written. *)
let epoch_claim_embedded (db : Sqlite_store.t) epoch =
  with_space db (fun state ->
      if state.broken <> None then None
      else
        match
          Duck_domain.space_insert_ignore_classified state.duck
            (epoch_row epoch)
        with
        | Ok () -> (
            Duck_backend.persist "space" state;
            match
              Duck_domain.space_get_classified state.duck meta "epoch"
            with
            | Ok (Some r) -> r.Duck_domain.sp_value
            | Ok None -> None
            | Error e ->
                report_read "epoch claim" e;
                None)
        | Error e ->
            report_write "epoch claim" e;
            None)

(* Epoch re-persist: ON CONFLICT DO UPDATE SET value only. *)
let persist_epoch_embedded (db : Sqlite_store.t) epoch =
  with_space db (fun state ->
      if state.broken = None then
        match
          Duck_domain.space_set_value_classified state.duck ~space:meta
            ~key:"epoch" ~value:(Some epoch)
        with
        | Ok () -> Duck_backend.persist "space" state
        | Error e -> report_write "epoch persist" e)

(* Meta rows (space = "") as (key, value) pairs. *)
let meta_rows_embedded (db : Sqlite_store.t) =
  with_space db (fun state ->
      if state.broken <> None then []
      else
        match Duck_domain.space_meta_rows_classified state.duck with
        | Ok rows ->
            List.map
              (fun r -> (r.Duck_domain.sp_key, r.Duck_domain.sp_value))
              rows
        | Error e ->
            report_read "meta_rows" e;
            [])

(* Data rows (space <> ""), ORDER BY space, revision: the
   attach-time full reload. *)
let data_rows_embedded (db : Sqlite_store.t) =
  with_space db (fun state ->
      if state.broken <> None then []
      else
        match Duck_domain.space_data_rows_classified state.duck with
        | Ok rows -> rows
        | Error e ->
            report_read "data_rows" e;
            [])

(* SpaceRows.write: batch upsert in one transaction.  The duck
   path bound-checks the whole batch before any row moves, so
   a rejected batch (e.g. a value over the 1 MiB cell bound)
   writes nothing and is dropped with a stderr note, matching
   the other duck tables. *)
let write_batch_embedded (db : Sqlite_store.t) rows =
  with_space db (fun state ->
      if state.broken = None then
        match
          Duck_domain.space_upsert_batch_classified state.duck rows
        with
        | Ok () -> Duck_backend.persist "space" state
        | Error e -> report_write "write batch" e)

(* SpaceRows.purge persistence: delete tombstones at or below
   [highest] and upsert the floor meta row (value only). *)
let purge_embedded (db : Sqlite_store.t) ~space ~highest =
  with_space db (fun state ->
      if state.broken = None then
        match
          Duck_domain.space_purge_tombstones_classified state.duck
            ~space ~highest:(Int64.of_int highest)
        with
        | Ok _ -> Duck_backend.persist "space" state
        | Error e -> report_write "purge" e)

(* ---- Phase 189: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let daemon_rows call =
  Duck_client.rows call "space" Duck_db.space_columns
    Duck_domain.space_row_of_cells

let daemon_report label (e : Duck_db.classified_error) =
  if e.Duck_db.kind = Duck_db.Other_error then
    Printf.eprintf "space duck daemon: %s dropped: %s\n%!" label
      e.Duck_db.message
  else
    Printf.eprintf "space duck daemon: %s failed: %s\n%!" label
      e.Duck_db.message

let daemon_read (db : Sqlite_store.t) sock label f default =
  let call = Duck_client.call db.Sqlite_store.path sock in
  match f call with
  | Ok v -> v
  | Error e ->
      Printf.eprintf "space duck daemon: %s failed: %s\n%!"
        label e.Duck_db.message;
      default

let daemon_drop (db : Sqlite_store.t) sock label f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok () -> ()
  | Error e -> daemon_report label e

let find_row rows space key =
  List.find_opt
    (fun r -> r.Duck_domain.sp_space = space && r.sp_key = key)
    rows

(* Phase 194: single (space,key) reads ride row_get. *)
let daemon_get call space key =
  Duck_client.get call "space" Duck_db.space_columns
    [ ("space", Duck_db.Text space); ("key", Duck_db.Text key) ]
    Duck_domain.space_row_of_cells

let epoch_claim db epoch =
  match Duck_client.socket () with
  | None -> epoch_claim_embedded db epoch
  | Some sock -> (
      match
        Duck_client.with_txn db.Sqlite_store.path sock (fun call ->
            let* () =
              Duck_db.check_cells_classified
                (Duck_domain.space_cells (epoch_row epoch))
            in
            let* old = daemon_get call meta "epoch" in
            match old with
            | Some r -> Ok r.Duck_domain.sp_value
            | None ->
                let* () =
                  Duck_client.apply call
                    [ Duck_client.put_op "space"
                        (Duck_domain.space_cells (epoch_row epoch)) ]
                in
                Ok (Some epoch))
      with
      | Ok v -> v
      | Error e ->
          daemon_report "epoch claim" e;
          None)

let persist_epoch db epoch =
  match Duck_client.socket () with
  | None -> persist_epoch_embedded db epoch
  | Some sock ->
      daemon_drop db sock "epoch persist" (fun call ->
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.space_cells (epoch_row epoch))
          in
          let* old = daemon_get call meta "epoch" in
          let row =
            match old with
            | Some old -> { old with sp_value = Some epoch }
            | None -> epoch_row epoch
          in
          Duck_client.apply call
            [ Duck_client.replace_op "space" [ "space"; "key" ]
                (Duck_domain.space_cells row) ])

let meta_rows db =
  match Duck_client.socket () with
  | None -> meta_rows_embedded db
  | Some sock ->
      daemon_read db sock "meta_rows"
        (fun call ->
          Result.map
            (fun rows ->
              rows
              |> List.filter (fun r -> r.Duck_domain.sp_space = meta)
              |> List.map
                   (fun r -> (r.Duck_domain.sp_key, r.sp_value)))
            (daemon_rows call))
        []

let data_rows db =
  match Duck_client.socket () with
  | None -> data_rows_embedded db
  | Some sock ->
      daemon_read db sock "data_rows"
        (fun call ->
          Result.map
            (fun rows ->
              rows
              |> List.filter (fun r -> r.Duck_domain.sp_space <> meta)
              |> List.sort (fun a b ->
                     match
                       String.compare a.Duck_domain.sp_space
                         b.sp_space
                     with
                     | 0 ->
                         Int64.compare a.sp_revision b.sp_revision
                     | n -> n))
            (daemon_rows call))
        []

let write_batch db rows =
  match Duck_client.socket () with
  | None -> write_batch_embedded db rows
  | Some sock ->
      daemon_drop db sock "write batch" (fun call ->
          let rec check = function
            | [] -> Ok ()
            | row :: rest -> (
                match
                  Duck_db.check_cells_classified
                    (Duck_domain.space_cells row)
                with
                | Ok () -> check rest
                | Error _ as e -> e)
          in
          let* () = check rows in
          let* _ = daemon_rows call in
          Duck_client.apply call
            (List.map
               (fun row ->
                 Duck_client.replace_op "space"
                   [ "space"; "key" ] (Duck_domain.space_cells row))
               rows))

let purge db ~space ~highest =
  match Duck_client.socket () with
  | None -> purge_embedded db ~space ~highest
  | Some sock ->
      daemon_drop db sock "purge" (fun call ->
          let* rows = daemon_rows call in
          let highest64 = Int64.of_int highest in
          let deletes =
            rows
            |> List.filter (fun r ->
                   r.Duck_domain.sp_space = space
                   && r.sp_value = None
                   && r.sp_revision <= highest64)
            |> List.map (fun r ->
                   Duck_client.delete_keys_op "space"
                     [ ("space", Duck_db.Text r.Duck_domain.sp_space);
                       ("key", Duck_db.Text r.sp_key) ])
          in
          let floor_key = floor_key space in
          let floor =
            match find_row rows meta floor_key with
            | Some old ->
                { old with
                  sp_value = Some (Int64.to_string highest64) }
            | None ->
                { Duck_domain.sp_space = meta; sp_key = floor_key;
                  sp_value = Some (Int64.to_string highest64);
                  sp_revision = 0L }
          in
          Duck_client.apply call
            (deletes
            @ [ Duck_client.replace_op "space" [ "space"; "key" ]
                  (Duck_domain.space_cells floor) ]))

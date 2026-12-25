(* event_sequence (aggregate seq + owner), duck-db phase 5.

   Dispatches on the shared [--db duck|sqlite] backend.  Default
   sqlite path is the existing Sqlite_store behaviour.  On the
   duck path the sequence row lives in the shared duck file and
   every claim/append runs inside Duck_backend.with_duck
   (advisory file lock + reload under lock), so owner claim and
   seq advance stay atomic across duck processes -- not degraded
   versus the sqlite upsert.  The event rows themselves stay in
   sqlite this phase; a sqlite insert failure after a duck seq
   advance leaves a seq gap (known gap, docs/DUCK-DB.md).

   Phase 117: every duck call goes through the classified
   twins (phase 101) -- a corrupt event_sequence segment no
   longer reads as a silent None (watermark reset, owner
   forgotten) and release no longer answers false silently.
   Shapes kept (None / false / result with verbatim
   message), failures log to stderr, a classified refusal
   persists nothing.  Phase 130: append delegates to
   Sqlite_store.event_append on both paths (duck seq+row in
   one section; see below). *)

let latest_seq (db : Sqlite_store.t) aggregate_id =
  Duck_backend.with_duck "event_sequence" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken <> None then None
      else
        match
          Duck_db.event_sequence_get_classified state.duck
            aggregate_id
        with
        | Ok (Some (seq, _)) when seq >= 0 -> Some seq
        | Ok _ -> None
        | Error e ->
            Printf.eprintf
              "event_sequence duck backend: latest_seq failed: %s\n%!"
              e.Duck_db.message;
            None)

let owner (db : Sqlite_store.t) aggregate_id =
  Duck_backend.with_duck "event_sequence" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken <> None then None
      else
        match
          Duck_db.event_sequence_get_classified state.duck
            aggregate_id
        with
        | Ok (Some (_, owner)) -> owner
        | Ok None -> None
        | Error e ->
            Printf.eprintf
              "event_sequence duck backend: owner failed: %s\n%!"
              e.Duck_db.message;
            None)

(* Atomic owner claim: true iff unclaimed/ownerless/already ours.
   Sqlite path is a single conditional upsert ... RETURNING, so
   the check-and-set cannot interleave. *)
let claim_owner (db : Sqlite_store.t) aggregate_id owner_id =
  Duck_backend.with_duck "event_sequence" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken <> None then false
      else
        match
          Duck_db.event_sequence_claim_classified state.duck
            aggregate_id owner_id
        with
        | Ok claimed ->
            if claimed then Duck_backend.persist "event_sequence" state;
            claimed
        | Error e ->
            Printf.eprintf
              "event_sequence duck backend: claim dropped: %s\n%!"
              e.Duck_db.message;
            false)

let release_owner (db : Sqlite_store.t) aggregate_id owner_id =
  Duck_backend.with_duck "event_sequence" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken <> None then false
      else
        match
          Duck_db.event_sequence_release_classified state.duck
            aggregate_id owner_id
        with
        | Ok released ->
            if released then Duck_backend.persist "event_sequence" state;
            released
        | Error e ->
            Printf.eprintf
              "event_sequence duck backend: release dropped: %s\n%!"
              e.Duck_db.message;
            false)

(* Append a durable event: seq advance is atomic (duck lock, or
   the sqlite script on the default path).  With [owner], a
   foreign owner blocks the append on the duck path; the sqlite
   path keeps its historical owner-agnostic upsert unless the
   caller claimed first.

   Phase 130: the duck path delegates to
   Sqlite_store.event_append, which advances the seq and
   inserts the event row in one locked duck section through
   the classified twins.  It used to persist the duck seq
   here and then insert the row into sqlite -- invisible to
   the duck event_log_read replay, with the seq gap already
   persisted.  A storage refusal now journals/persists
   nothing; the foreign-owner message is verbatim. *)
let append (db : Sqlite_store.t) ?owner ~aggregate_id ~type_ ~data () =
  Sqlite_store.event_append_owned db ~owner ~aggregate_id ~type_ ~data

(* v1 migration upsert (set/raise seq, clear owner).
   Phase 187: over the daemon inside one transaction
   (read the table, compute, one row_replace batch) so a
   daemon-served v1 run never writes embedded;
   unreachable/wrong-db is Error Invalid with the daemon
   message, no fallback.  latest_seq/owner/claim/release
   and event_append stay embedded this phase. *)
let upsert (db : Sqlite_store.t) aggregate_id seq ~only_raise =
  match Duck_client.socket () with
  | Some sock -> (
      match
        Duck_client.with_txn db.Sqlite_store.path sock (fun call ->
            Result.bind
              (Duck_client.list_rows call "event_sequence"
                 Duck_db.event_sequence_columns)
              (fun rows ->
                let current =
                  List.find_map
                    (function
                      | [ Duck_db.Text k; Duck_db.Int cur; _ ]
                        when k = aggregate_id ->
                          Some (Int64.to_int cur)
                      | _ -> None)
                    rows
                in
                let seq' =
                  match current with
                  | Some cur when only_raise -> max cur seq
                  | _ -> seq
                in
                Duck_client.apply call
                  [ Duck_client.replace_op "event_sequence"
                      [ "aggregate_id" ]
                      [ Duck_db.Text aggregate_id;
                        Duck_db.Int (Int64.of_int seq');
                        Duck_db.Null ] ]))
      with
      | Ok () -> Ok ()
      | Error e -> Error (Sqlite_store.Invalid e.Duck_db.message))
  | None ->
      Duck_backend.with_duck "event_sequence" db.Sqlite_store.path
        db.Sqlite_store.duck_token (fun state ->
          if state.broken <> None then
            Error (Sqlite_store.Invalid "duck backend broken")
          else
            match
              Duck_db.event_sequence_upsert_classified state.duck
                aggregate_id seq ~only_raise
            with
            | Ok () ->
                Duck_backend.persist "event_sequence" state;
                Ok ()
            | Error e ->
                Error (Sqlite_store.Invalid e.Duck_db.message))

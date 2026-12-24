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
   persists nothing. *)

let latest_seq (db : Sqlite_store.t) aggregate_id =
  if Duck_backend.enabled () then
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
  else Sqlite_store.event_latest_seq db aggregate_id

let owner (db : Sqlite_store.t) aggregate_id =
  if Duck_backend.enabled () then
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
  else
    match
      Sqlite_store.query_one db [ "owner_id" ]
        ("FROM event_sequence WHERE aggregate_id = "
        ^ Sqlite_store.sql_text aggregate_id)
    with
    | Ok (Some [ owner ]) -> owner
    | _ -> None

(* Atomic owner claim: true iff unclaimed/ownerless/already ours.
   Sqlite path is a single conditional upsert ... RETURNING, so
   the check-and-set cannot interleave. *)
let claim_owner (db : Sqlite_store.t) aggregate_id owner_id =
  if Duck_backend.enabled () then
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
  else
    match
      Sqlite_store.exec db
        (Printf.sprintf
           "INSERT INTO event_sequence (aggregate_id, seq, owner_id) \
            VALUES (%s, -1, %s) ON CONFLICT(aggregate_id) DO UPDATE SET \
            owner_id = excluded.owner_id WHERE \
            event_sequence.owner_id IS NULL OR \
            event_sequence.owner_id = excluded.owner_id RETURNING \
            aggregate_id;"
           (Sqlite_store.sql_text aggregate_id)
           (Sqlite_store.sql_text owner_id))
    with
    | Ok (_ :: _) -> true
    | _ -> false

let release_owner (db : Sqlite_store.t) aggregate_id owner_id =
  if Duck_backend.enabled () then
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
  else
    match
      Sqlite_store.exec db
        (Printf.sprintf
           "UPDATE event_sequence SET owner_id = NULL WHERE \
            aggregate_id = %s AND owner_id = %s RETURNING aggregate_id;"
           (Sqlite_store.sql_text aggregate_id)
           (Sqlite_store.sql_text owner_id))
    with
    | Ok (_ :: _) -> true
    | _ -> false

(* Append a durable event: seq advance is atomic (duck lock, or
   the sqlite script on the default path).  With [owner], a
   foreign owner blocks the append on the duck path; the sqlite
   path keeps its historical owner-agnostic upsert unless the
   caller claimed first. *)
let append (db : Sqlite_store.t) ?owner ~aggregate_id ~type_ ~data () =
  if not (Duck_backend.enabled ()) then
    Sqlite_store.event_append db ~aggregate_id ~type_ ~data
  else
    let allocated =
      Duck_backend.with_duck "event_sequence" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
          if state.broken <> None then Error (Sqlite_store.Invalid "duck backend broken")
          else
            match
              Duck_db.event_sequence_append_classified state.duck
                aggregate_id owner
            with
            | Ok seq ->
                Duck_backend.persist "event_sequence" state;
                Ok seq
            | Error e ->
                Error (Sqlite_store.Invalid e.Duck_db.message))
    in
    match allocated with
    | Error _ as e -> e
    | Ok seq ->
        let id = "evt_" ^ Message.Identifier.ascending () in
        let created = Sqlite_store.now_ms () in
        let script =
          "INSERT INTO event (id, aggregate_id, seq, created, type, \
           data) VALUES ("
          ^ String.concat ", "
              [ Sqlite_store.sql_text id;
                Sqlite_store.sql_text aggregate_id;
                Sqlite_store.sql_int seq;
                Sqlite_store.sql_int64 created;
                Sqlite_store.sql_text type_;
                Sqlite_store.sql_text (Json.to_string data) ]
          ^ ");"
        in
        (match Sqlite_store.exec db script with
         | Ok _ ->
             Ok
               { Sqlite_store.event_id = id; aggregate_id; seq; created;
                 type_; data }
         | Error _ as e -> e)

(* v1 migration upsert (set/raise seq, clear owner). *)
let upsert (db : Sqlite_store.t) aggregate_id seq ~only_raise =
  if Duck_backend.enabled () then
    Duck_backend.with_duck "event_sequence" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
        if state.broken <> None then Error (Sqlite_store.Invalid "duck backend broken")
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
  else
    let set =
      if only_raise then
        Printf.sprintf "seq = max(event_sequence.seq, %d), owner_id = NULL"
          seq
      else Printf.sprintf "seq = %d, owner_id = NULL" seq
    in
    Sqlite_store.exec db
      (Printf.sprintf
         "INSERT INTO event_sequence (aggregate_id, seq) VALUES (%s, %d) \
          ON CONFLICT(aggregate_id) DO UPDATE SET %s;"
         (Sqlite_store.sql_text aggregate_id) seq set)
    |> Result.map ignore

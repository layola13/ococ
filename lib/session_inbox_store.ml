(* Pending inbox rows (session_inbox), duck-db phase 12.

   Dispatches on the shared [--db duck|sqlite] backend like
   permission/event_sequence: explicit sqlite SQL unchanged,
   [--db duck] stores rows in the shared duck file.  FK to
   session_v2 ON DELETE CASCADE is not enforced on the duck
   path; remove_session deletes duck rows explicitly.  The
   automation rewake join (server_gap) still reads sqlite
   session_inbox directly and misses duck rows (known gap,
   docs/DUCK-DB.md). *)

type row = Duck_db.session_inbox_row

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "session_inbox" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

let write (db : Sqlite_store.t) label op =
  with_duck db (fun state ->
      if state.broken = None then
        match op state.duck with
        | Ok _ -> Duck_backend.persist "session_inbox" state
        | Error msg ->
            Printf.eprintf "session_inbox duck backend: %s dropped: %s\n%!"
              label msg)

let list_all (db : Sqlite_store.t) =
  if Duck_backend.enabled () then
    with_duck db (fun state ->
        if state.broken <> None then []
        else Duck_db.session_inbox_list state.duck)
  else
    match
      Sqlite_store.query db
        [ "id"; "session_id"; "type"; "payload"; "delivery";
          "enqueued_seq"; "time_created"; "wake_on_restart" ]
        "FROM session_inbox ORDER BY enqueued_seq ASC"
    with
    | Ok rows ->
        List.filter_map
          (function
            | [ Some id; Some session_id; Some type_; Some payload;
                Some delivery; Some seq; Some created; wake ] ->
                Some
                  { Duck_db.si_id = id; si_session_id = session_id;
                    si_type = type_; si_payload = payload;
                    si_delivery = delivery; si_wake = wake = Some "1";
                    si_enqueued_seq =
                      Option.value (int_of_string_opt seq) ~default:0;
                    si_created =
                      Option.value (Int64.of_string_opt created)
                        ~default:0L }
            | _ -> None)
          rows
    | Error _ -> []

let insert_ignore (db : Sqlite_store.t) row =
  if Duck_backend.enabled () then
    write db "insert" (fun duck ->
        Result.bind
          (Duck_db.fk_session duck "session_inbox" row.Duck_db.si_session_id)
          (fun () -> Duck_db.session_inbox_insert_ignore duck row))
  else
    ignore
      (Sqlite_store.exec db
         ("INSERT OR IGNORE INTO session_inbox (id, session_id, type, \
           payload, delivery, wake_on_restart, enqueued_seq, \
           time_created) VALUES ("
         ^ String.concat ", "
             [
               Sqlite_store.sql_text row.Duck_db.si_id;
               Sqlite_store.sql_text row.si_session_id;
               Sqlite_store.sql_text row.si_type;
               Sqlite_store.sql_text row.si_payload;
               Sqlite_store.sql_text row.si_delivery;
               (if row.si_wake then "1" else "0");
               string_of_int row.si_enqueued_seq;
               Int64.to_string row.si_created;
             ]
         ^ ");"))

let delete (db : Sqlite_store.t) id =
  if Duck_backend.enabled () then
    write db "delete" (fun duck -> Duck_db.session_inbox_delete duck id)
  else
    ignore
      (Sqlite_store.exec db
         ("DELETE FROM session_inbox WHERE id = "
         ^ Sqlite_store.sql_text id ^ ";"))

let set_delivery (db : Sqlite_store.t) id delivery =
  if Duck_backend.enabled () then
    write db "delivery" (fun duck ->
        Duck_db.session_inbox_set_delivery duck id delivery)
  else
    ignore
      (Sqlite_store.exec db
         ("UPDATE session_inbox SET delivery = "
         ^ Sqlite_store.sql_text delivery ^ " WHERE id = "
         ^ Sqlite_store.sql_text id ^ ";"))

let set_wake (db : Sqlite_store.t) ~session_id ~id =
  if Duck_backend.enabled () then
    write db "wake" (fun duck ->
        Duck_db.session_inbox_set_wake duck ~session_id ~id)
  else
    ignore
      (Sqlite_store.exec db
         ("UPDATE session_inbox SET wake_on_restart = 1 WHERE id = "
         ^ Sqlite_store.sql_text id ^ " AND session_id = "
         ^ Sqlite_store.sql_text session_id
         ^ " AND type = 'synthetic';"))

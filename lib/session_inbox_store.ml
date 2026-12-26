(* Pending inbox rows (session_inbox), duck-db phase 12.

   Dispatches on the shared [--db duck|sqlite] backend like
   permission/event_sequence: explicit sqlite SQL unchanged,
   [--db duck] stores rows in the shared duck file.  FK to
   session_v2 ON DELETE CASCADE is not enforced on the duck
   path; remove_session deletes duck rows explicitly.  The
   automation rewake join (server_gap) reads the duck rows
   since phase 19.  Phase 112: every duck call below goes
   through the classified twins (phase 102), never the
   plain swallowing forms -- a corrupt inbox must not read
   as "no pending rows" (attach_db would load nothing and
   reset next_seq) nor let insert_ignore blind-insert a
   duplicate id / (session_id, enqueued_seq) pair.  Read
   shapes (list) are kept, failures log to stderr; unit
   writes keep their dropped-message wording verbatim. *)

type row = Duck_domain.session_inbox_row

let with_duck (db : Sqlite_store.t) f =
  Duck_backend.with_duck "session_inbox" db.Sqlite_store.path
    db.Sqlite_store.duck_token f

(* unit writes keep their historical dropped-message
   wording; a classified refusal persists nothing *)
let write (db : Sqlite_store.t) label op =
  with_duck db (fun state ->
      if state.broken = None then
        match op state.duck with
        | Ok _ -> Duck_backend.persist "session_inbox" state
        | Error e ->
            Printf.eprintf "session_inbox duck backend: %s dropped: %s\n%!"
              label e.Duck_db.message)

(* classified FK parent check: a corrupt parent table
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let fk_session_classified duck id =
  match Duck_domain.session_v2_exists_classified duck id with
  | Ok true -> Ok ()
  | Ok false ->
      Duck_db.fk_error_classified "session_inbox" "session_id"
        "session_v2"
  | Error _ as e -> e

let list_all_embedded (db : Sqlite_store.t) =
  with_duck db (fun state ->
      if state.broken <> None then []
      else
        match Duck_domain.session_inbox_list_classified state.duck with
        | Ok rows -> rows
        | Error e ->
            Printf.eprintf
              "session_inbox duck backend: list failed: %s\n%!"
              e.Duck_db.message;
            [])

let insert_ignore_embedded (db : Sqlite_store.t) row =
  write db "insert" (fun duck ->
      Result.bind
        (fk_session_classified duck row.Duck_domain.si_session_id)
        (fun () ->
          Duck_domain.session_inbox_insert_ignore_classified duck row))

let delete_embedded (db : Sqlite_store.t) id =
  write db "delete" (fun duck -> Duck_domain.session_inbox_delete_classified duck id)

let set_delivery_embedded (db : Sqlite_store.t) id delivery =
  write db "delivery" (fun duck ->
      Duck_domain.session_inbox_set_delivery_classified duck id delivery)

let set_wake_embedded (db : Sqlite_store.t) ~session_id ~id =
  write db "wake" (fun duck ->
      Duck_domain.session_inbox_set_wake_classified duck ~session_id ~id)

(* ---- Phase 185: thin-client dispatch (see
   session_part_store for the shared shape; unit writes
   keep the dropped-message wording) ---- *)

let ( let* ) = Result.bind

let columns = Duck_db.session_inbox_columns

let daemon_rows call =
  Duck_client.rows call "session_inbox" columns
    Duck_domain.session_inbox_row_of_cells

(* Phase 194: single-row reads ride row_get. *)
let daemon_get call pairs =
  Duck_client.get call "session_inbox" columns pairs
    Duck_domain.session_inbox_row_of_cells

let daemon_unit (db : Sqlite_store.t) sock label f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok () -> ()
  | Error e ->
      Printf.eprintf
        "session_inbox duck daemon: %s dropped: %s\n%!" label
        e.Duck_db.message

let list_all db =
  match Duck_client.socket () with
  | None -> list_all_embedded db
  | Some sock ->
      let call = Duck_client.call db.Sqlite_store.path sock in
      (match daemon_rows call with
       | Ok rows ->
           List.stable_sort
             (fun a b ->
               compare a.Duck_domain.si_enqueued_seq
                 b.si_enqueued_seq)
             rows
       | Error e ->
           Printf.eprintf
             "session_inbox duck daemon: list failed: %s\n%!"
             e.Duck_db.message;
           [])

let insert_ignore db row =
  match Duck_client.socket () with
  | None -> insert_ignore_embedded db row
  | Some sock ->
      daemon_unit db sock "insert" (fun call ->
          let* () =
            Duck_client.fk call ~table:"session_inbox"
              ~column:"session_id" ~parent:"session_v2"
              ~parent_columns:Duck_db.session_v2_columns
              row.Duck_domain.si_session_id
          in
          let* () =
            Duck_db.check_cells_classified
              (Duck_domain.session_inbox_cells row)
          in
          let* by_id =
            daemon_get call [ ("id", Duck_db.Text row.si_id) ]
          in
          let* by_seq =
            daemon_get call
              [ ("session_id", Duck_db.Text row.si_session_id);
                ("enqueued_seq", Duck_db.Int (Int64.of_int row.si_enqueued_seq)) ]
          in
          if by_id <> None || by_seq <> None then Ok ()
          else
            Duck_client.apply call
              [ Duck_client.put_op "session_inbox"
                  (Duck_domain.session_inbox_cells row) ])

let delete db id =
  match Duck_client.socket () with
  | None -> delete_embedded db id
  | Some sock ->
      daemon_unit db sock "delete" (fun call ->
          let* _ = daemon_get call [ ("id", Duck_db.Text id) ] in
          Duck_client.apply call
            [ Duck_client.delete_keys_op "session_inbox"
                [ ("id", Duck_db.Text id) ] ])

let set_delivery db id delivery =
  match Duck_client.socket () with
  | None -> set_delivery_embedded db id delivery
  | Some sock ->
      daemon_unit db sock "delivery" (fun call ->
          let* old = daemon_get call [ ("id", Duck_db.Text id) ] in
          match old with
          | None -> Ok ()
          | Some r ->
              Duck_client.apply call
                [ Duck_client.replace_op "session_inbox" [ "id" ]
                    (Duck_domain.session_inbox_cells
                       { r with si_delivery = delivery }) ])

let set_wake db ~session_id ~id =
  match Duck_client.socket () with
  | None -> set_wake_embedded db ~session_id ~id
  | Some sock ->
      daemon_unit db sock "wake" (fun call ->
          let* old =
            daemon_get call
              [ ("id", Duck_db.Text id);
                ("session_id", Duck_db.Text session_id);
                ("type", Duck_db.Text "synthetic") ]
          in
          match old with
          | None -> Ok ()
          | Some r ->
              Duck_client.apply call
                [ Duck_client.replace_op "session_inbox" [ "id" ]
                    (Duck_domain.session_inbox_cells
                       { r with si_wake = true }) ])

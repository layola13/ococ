(* Saved permission rules (permission table), duck-db phase 5.

   Dispatches on the shared [--db duck|sqlite] backend like
   kv/machine/account_state: explicit sqlite SQL unchanged,
   [--db duck] stores rows in the shared duck file.

   Phase 116: every duck call goes through the classified
   twins (phases 91/101) -- a corrupt permission segment no
   longer reads as a silent [] (saved permissions
   re-prompting with no trace) and the FK probe is a
   classified parent check, so a corrupt project segment
   reports its corruption instead of a plain FK failure.
   Read shape kept ([]), unit writes keep their historical
   dropped-message wording, failures log to stderr, a
   classified refusal persists nothing.

   Phase 189: thin-client dispatch under
   OPENCODE_DUCK_DAEMON (FK pre-check with the embedded
   message); unreachable/wrong-db keeps [] / dropped
   write shapes, never a silent embedded fallback. *)

type row = Duck_domain.permission_row

(* classified FK parent check: a corrupt parent table
   reports its corruption, a truly missing parent keeps
   the historical FK message verbatim *)
let fk_project_classified duck id =
  match Duck_domain.project_get_classified duck id with
  | Ok (Some _) -> Ok ()
  | Ok None ->
      Duck_db.fk_error_classified "permission" "project_id" "project"
  | Error _ as e -> e

let list_embedded (db : Sqlite_store.t) project_id =
  Duck_backend.with_duck "permission" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken <> None then []
      else
        match
          Duck_domain.permission_list_classified state.duck project_id
        with
        | Ok rows -> rows
        | Error e ->
            Printf.eprintf
              "permission duck backend: list failed: %s\n%!"
              e.Duck_db.message;
            [])

let insert_ignore_embedded (db : Sqlite_store.t) row =
  Duck_backend.with_duck "permission" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken = None then
        match
          Result.bind
            (fk_project_classified state.duck
               row.Duck_domain.p_project_id)
            (fun () ->
              Duck_domain.permission_insert_ignore_classified state.duck
                row)
        with
        | Ok () -> Duck_backend.persist "permission" state
        | Error e ->
            Printf.eprintf "permission duck backend: insert dropped: %s\n%!"
              e.Duck_db.message)

let update_embedded (db : Sqlite_store.t) ~id ~action ~resource =
  let now_ms = Int64.of_float (Unix.gettimeofday () *. 1000.) in
  Duck_backend.with_duck "permission" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken = None then
        match
          Duck_domain.permission_update_classified state.duck ~id ~action
            ~resource ~now_ms
        with
        | Ok () -> Duck_backend.persist "permission" state
        | Error e ->
            Printf.eprintf "permission duck backend: update dropped: %s\n%!"
              e.Duck_db.message)

let remove_embedded (db : Sqlite_store.t) id =
  Duck_backend.with_duck "permission" db.Sqlite_store.path db.Sqlite_store.duck_token (fun state ->
      if state.broken = None then
        match Duck_domain.permission_delete_classified state.duck id with
        | Ok _ -> Duck_backend.persist "permission" state
        | Error e ->
            Printf.eprintf "permission duck backend: delete dropped: %s\n%!"
              e.Duck_db.message)

(* ---- Phase 189: thin-client dispatch ---- *)

let ( let* ) = Result.bind

let row_of_cells = function
  | [ Duck_db.Text id; Text project; Text action; Text resource;
      Int created; Int updated ] ->
      Some
        { Duck_domain.p_id = id; p_project_id = project;
          p_action = action; p_resource = resource;
          p_created = created; p_updated = updated }
  | _ -> None

let cells r =
  [ Duck_db.Text r.Duck_domain.p_id; Text r.p_project_id;
    Text r.p_action; Text r.p_resource; Int r.p_created;
    Int r.p_updated ]

let daemon_rows call =
  Duck_client.rows call "permission" Duck_db.permission_columns
    row_of_cells

(* Phase 194: single-row reads ride row_get. *)
let daemon_get call id =
  Duck_client.get call "permission" Duck_db.permission_columns
    [ ("id", Duck_db.Text id) ] row_of_cells

let daemon_drop (db : Sqlite_store.t) sock label f =
  match Duck_client.with_txn db.Sqlite_store.path sock f with
  | Ok () -> ()
  | Error e ->
      Printf.eprintf "permission duck daemon: %s dropped: %s\n%!"
        label e.Duck_db.message

let list db project_id =
  match Duck_client.socket () with
  | None -> list_embedded db project_id
  | Some sock -> (
      let call = Duck_client.call db.Sqlite_store.path sock in
      match daemon_rows call with
      | Ok rows ->
          rows
          |> List.filter
               (fun r -> r.Duck_domain.p_project_id = project_id)
          |> List.stable_sort (fun a b ->
                 Int64.compare a.Duck_domain.p_created b.p_created)
      | Error e ->
          Printf.eprintf
            "permission duck daemon: list failed: %s\n%!"
            e.Duck_db.message;
          [])

let insert_ignore db row =
  match Duck_client.socket () with
  | None -> insert_ignore_embedded db row
  | Some sock ->
      daemon_drop db sock "insert" (fun call ->
          let* () =
            Duck_client.fk call ~table:"permission"
              ~column:"project_id" ~parent:"project"
              ~parent_columns:Duck_db.project_columns
              row.Duck_domain.p_project_id
          in
          let* () =
            Duck_db.check_cells_classified
              [ Duck_db.Text row.Duck_domain.p_id;
                Text row.p_project_id; Text row.p_action;
                Text row.p_resource ]
          in
          let* existing = daemon_get call row.p_id in
          if existing <> None then Ok ()
          else
            Duck_client.apply call
              [ Duck_client.put_op "permission" (cells row) ])

let update db ~id ~action ~resource =
  match Duck_client.socket () with
  | None -> update_embedded db ~id ~action ~resource
  | Some sock ->
      let now_ms =
        Int64.of_float (Unix.gettimeofday () *. 1000.)
      in
      daemon_drop db sock "update" (fun call ->
          let* () =
            Duck_db.check_cells_classified
              [ Duck_db.Text action; Text resource ]
          in
          let* old = daemon_get call id in
          match old with
          | None -> Ok ()
          | Some old ->
              Duck_client.apply call
                [ Duck_client.replace_op "permission" [ "id" ]
                    (cells
                       { old with p_action = action;
                         p_resource = resource;
                         p_updated = now_ms }) ])

let remove db id =
  match Duck_client.socket () with
  | None -> remove_embedded db id
  | Some sock ->
      daemon_drop db sock "delete" (fun call ->
          let* _ = daemon_get call id in
          Duck_client.apply call
            [ Duck_client.delete_keys_op "permission"
                [ ("id", Duck_db.Text id) ] ])

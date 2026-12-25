(* Thin-client routing over the duck daemon (phase 182
   kv, phase 183 blob + credential/env_secret, phase 184
   instruction + session_v2, phase 185 session
   child-table + job, phase 186 codemode + project +
   save_session journal batch, phase 187 stats scan +
   session_search + v1_migration + automation_rewake +
   worktree_list/find + exists workspace, phase 188
   worktree_create/remove + workspace_store +
   event/event_sequence remainder + account/control/
   account_state + artifact/automation, phase 189
   space + permission + machine (+ kv invitations) +
   mcp prune / video finish direct kv touches +
   transaction wrapper / open_store legacy import).

   [OPENCODE_DUCK_DAEMON=<socket>] routes the wired
   families through the phase-178 frame protocol to a
   [ococ duck serve] daemon; unset or empty keeps the
   embedded path, byte for byte.  The env is read per
   call (phase-37 precedent), so a process can be
   reconfigured without restart.  One connection is
   cached per (socket, expected duck file) and
   serialised behind a mutex -- concurrent callers of
   every wired family share it safely; an IO failure
   drops the cache so the next call reconnects (daemon
   restart recovery).  On connect the daemon must
   [identify] as serving this store's duck file: a
   socket serving a different database is refused,
   never written to.  A set but unreachable/refusing
   daemon is an explicit classified error and the
   callers keep their embedded shapes (miss / dropped
   write / Error) with NO silent fallback to the
   embedded file -- falling back would split a family
   across two writers while the daemon holds its
   in-memory state.  Classified errors from the daemon
   pass through with kind and message intact.

   Composite family operations (read-modify-write:
   credential activate, env_secret preserving set,
   blob_v2_remove, ...) run inside a phase-181 daemon
   transaction ([with_txn]): the daemon write lock is
   held across the reads and the one batch frame of
   writes, so atomicity matches the embedded lock hold.
   Reads of a whole table ride [row_list]; a missing
   table is created with the family's known columns
   first (the embedded init_tables shape), a corrupt
   one surfaces its classified error untouched. *)

let socket () =
  match Sys.getenv_opt "OPENCODE_DUCK_DAEMON" with
  | Some sock when sock <> "" -> Some sock
  | _ -> None

let mutex = Mutex.create ()

let conn : (string * string option * Duck_serve.client) option ref =
  ref None

let drop_locked () =
  match !conn with
  | None -> ()
  | Some (_, _, client) ->
      conn := None;
      (try Duck_serve.close_client client
       with Unix.Unix_error _ -> ())

let disconnect () =
  Mutex.lock mutex;
  drop_locked ();
  Mutex.unlock mutex

let canon path =
  let dir = Filename.dirname path in
  let base = Filename.basename path in
  match Unix.realpath dir with
  | real -> Filename.concat real base
  | exception Unix.Unix_error _ -> path

let connect sock expected =
  let io_error msg =
    Error (Duck_db.classified Duck_db.Io_error msg)
  in
  try
    let client = Duck_serve.connect sock in
    match Duck_serve.call client "hello" [ "1" ] with
    | Error _ as e ->
        (try Duck_serve.close_client client
         with Unix.Unix_error _ -> ());
        e
    | Ok _ -> (
        match (expected, Duck_serve.call client "identify" []) with
        | None, _ -> Ok client
        | Some want, Ok [ served ] ->
            if canon served = canon want then Ok client
            else begin
              (try Duck_serve.close_client client
               with Unix.Unix_error _ -> ());
              Error
                (Duck_db.classified Duck_db.Other_error
                   (Printf.sprintf
                      "daemon at %s serves %s, expected %s; \
                       refusing (no embedded fallback)"
                      sock served want))
            end
        | Some _, Ok _ ->
            (try Duck_serve.close_client client
             with Unix.Unix_error _ -> ());
            io_error
              ("daemon at " ^ sock
             ^ " gave malformed identify reply")
        | Some _, (Error _ as e) ->
            (try Duck_serve.close_client client
             with Unix.Unix_error _ -> ());
            e)
  with
  | Unix.Unix_error (e, _, _) ->
      io_error
        (Printf.sprintf
           "daemon at %s unreachable: %s (no embedded fallback)"
           sock (Unix.error_message e))

(* Caller holds [mutex]. *)
let call_locked db_path sock op args =
  let expected = Duck_backend.file_of db_path in
  let client =
    match !conn with
    | Some (s, e, client) when s = sock && e = expected ->
        Ok client
    | _ ->
        drop_locked ();
        (match connect sock expected with
         | Ok client ->
             conn := Some (sock, expected, client);
             Ok client
         | Error _ as e -> e)
  in
  match client with
  | Error _ as e -> e
  | Ok client -> (
      match
        try Duck_serve.call client op args
        with Unix.Unix_error (e, _, _) ->
          Error
            (Duck_db.classified Duck_db.Io_error
               (Printf.sprintf
                  "daemon at %s connection lost: %s (no \
                   embedded fallback)"
                  sock (Unix.error_message e)))
      with
      | Error e when e.Duck_db.kind = Duck_db.Io_error ->
          drop_locked ();
          Error e
      | result -> result)

type call =
  string -> string list -> (string list, Duck_db.classified_error) result

let call db_path sock op args =
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () -> call_locked db_path sock op args)

let batch_fields ops =
  string_of_int (List.length ops)
  :: List.concat_map
       (fun (op, args) ->
         op :: string_of_int (List.length args) :: args)
       ops

let batch db_path sock ops = call db_path sock "batch" (batch_fields ops)

(* Run [f] inside a daemon transaction on the cached
   connection: [begin immediate] holds the daemon write
   lock across [f]'s reads and writes; [Ok] commits
   (one save before ack), [Error] or an exception rolls
   back.  The client mutex is held throughout, so no
   other family call can interleave a frame into the
   transaction on the shared connection. *)
let with_txn db_path sock f =
  Mutex.lock mutex;
  Fun.protect
    ~finally:(fun () -> Mutex.unlock mutex)
    (fun () ->
      let call op args = call_locked db_path sock op args in
      match call "begin" [ "immediate" ] with
      | Error _ as e -> e
      | Ok _ -> (
          match
            try f call
            with exn ->
              ignore (call "rollback" []);
              raise exn
          with
          | Ok v -> (
              match call "commit" [] with
              | Ok _ -> Ok v
              | Error _ as e -> e)
          | Error _ as e ->
              ignore (call "rollback" []);
              e))

(* ---- generic row helpers over a [call] ---- *)

let rows_of_payload = function
  | n :: ncols :: rest -> (
      match (int_of_string_opt n, int_of_string_opt ncols) with
      | Some n, Some ncols
        when n >= 0 && ncols >= 0
             && List.length rest = n * ncols ->
          let rec take k acc fields =
            if k = 0 then (List.rev acc, fields)
            else
              match fields with
              | [] -> (List.rev acc, [])
              | f :: fs -> take (k - 1) (f :: acc) fs
          in
          let rec rows acc fields =
            if fields = [] then Ok (List.rev acc)
            else
              let fields_row, rest = take ncols [] fields in
              match Duck_serve.cells_of_fields fields_row with
              | Ok cells -> rows (cells :: acc) rest
              | Error _ as e -> e
          in
          rows [] rest
      | _ ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed row_list reply"))
  | _ ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed row_list reply")

(* Whole table, creating it with [columns] first when
   the daemon file does not have it yet (embedded
   init_tables parity).  Only the exact no-such-table
   refusal triggers creation; corrupt/io kinds pass
   through.  Inside [with_txn] the create is part of
   the transaction; outside, it is its own write op. *)
let list_rows (call : call) table columns =
  match call "row_list" [ table ] with
  | Ok payload -> rows_of_payload payload
  | Error e when e.Duck_db.message = "no such table: " ^ table -> (
      match call "create_table" (table :: columns) with
      | Ok _ -> (
          match call "row_list" [ table ] with
          | Ok payload -> rows_of_payload payload
          | Error _ as e -> e)
      | Error _ as e -> e)
  | Error _ as e -> e

let replace_op table key_cols cells =
  ( "row_replace",
    table :: string_of_int (List.length key_cols) :: key_cols
    @ List.map Duck_serve.cell_to_field cells )

let put_op table cells =
  ("row_put", table :: List.map Duck_serve.cell_to_field cells)

let delete_keys_op table pairs =
  ( "row_delete_keys",
    table :: string_of_int (List.length pairs)
    :: List.concat_map
         (fun (col, cell) -> [ col; Duck_serve.cell_to_field cell ])
         pairs )

(* One batch frame; returns each sub-op's payload. *)
let apply_ops (call : call) ops =
  match ops with
  | [] -> Ok []
  | _ -> (
      match call "batch" (batch_fields ops) with
      | Error _ as e -> e
      | Ok payload -> (
          match payload with
          | n :: rest when int_of_string_opt n = Some (List.length ops)
            ->
              let rec go acc = function
                | [] -> Ok (List.rev acc)
                | len :: fields -> (
                    match int_of_string_opt len with
                    | Some len when len >= 0
                                    && List.length fields >= len ->
                        let rec take k acc = function
                          | [] -> (List.rev acc, [])
                          | x :: xs ->
                              if k = 0 then (List.rev acc, x :: xs)
                              else take (k - 1) (x :: acc) xs
                        in
                        let payload, rest = take len [] fields in
                        go (payload :: acc) rest
                    | _ ->
                        Error
                          (Duck_db.classified Duck_db.Other_error
                             "malformed batch reply"))
              in
              go [] rest
          | _ ->
              Error
                (Duck_db.classified Duck_db.Other_error
                   "malformed batch reply")))

let count_of_payload = function
  | [ n ] -> int_of_string_opt n
  | _ -> None

(* Phase 185 shared family helpers: parsed whole-table
   rows, the FK parent pre-check (embedded message, a
   corrupt parent surfaces its classified error from the
   list), and one-batch application. *)
let rows (call : call) table columns parse =
  Result.map (List.filter_map parse) (list_rows call table columns)

let fk (call : call) ~table ~column ~parent ~parent_columns id =
  match list_rows call parent parent_columns with
  | Error _ as e -> e
  | Ok rows ->
      if
        List.exists
          (function Duck_db.Text x :: _ -> x = id | _ -> false)
          rows
      then Ok ()
      else Duck_db.fk_error_classified table column parent

let apply (call : call) ops =
  Result.map (fun _ -> ()) (apply_ops call ops)

let apply_count (call : call) ops =
  match apply_ops call ops with
  | Error _ as e -> e
  | Ok [ payload ] -> (
      match count_of_payload payload with
      | Some n -> Ok n
      | None ->
          Error
            (Duck_db.classified Duck_db.Other_error
               "malformed delete reply"))
  | Ok _ ->
      Error
        (Duck_db.classified Duck_db.Other_error
           "malformed delete reply")

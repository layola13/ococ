(* Phase 171: worktree transaction dispatch.

   Worktree rows already dispatch to duck (phase 11/115),
   but Worktree.store_transaction still called
   Sqlite_store.transaction unconditionally, which execs
   BEGIN IMMEDIATE/COMMIT/ROLLBACK on the sqlite child
   even under the duck backend: the refresh writes each
   persisted on their own, an exception mid-refresh left
   the earlier duck writes landed (no rollback), and the
   sqlite file/child was touched at all.  This phase
   dispatches the transaction itself: duck runs under a
   phase-166 savepoint with persist deferred to one save
   on commit and rollback_to on exception; explicit
   sqlite keeps BEGIN IMMEDIATE semantics; the memory
   backend snapshots and rolls back too.  Synthetic
   data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase171.exe
     _build/default/test/test_duck_phase171.exe *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let die = function Ok v -> v | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let open_store path =
  match Sqlite_store.open_store path with
  | Ok db -> db
  | Error e -> failwith (Sqlite_store.error_to_string e)

let seed_duck store_path =
  let duck_path = store_path ^ ".duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.project_init db);
  die
    (Duck_db.project_upsert db ~id:"prj171" ~worktree:"/root171"
       ~vcs:None ~name:(Some "p171") ~now_ms:1L);
  die (Duck_db.worktree_init db);
  let landed =
    die
      (Duck_db.worktree_create db ~project_id:"prj171"
         ~directory:"/wt-old" ~strategy:(Some "old") ~replace:false
         ~now_ms:2L)
  in
  if not landed then failwith "seed worktree_create not landed";
  die (Duck_db.save db duck_path);
  duck_path

let duck_dirs duck_path =
  match Duck_db.load duck_path with
  | Error e -> failwith e
  | Ok db -> (
      match Duck_db.worktree_list_classified db "prj171" with
      | Ok rows ->
          List.map (fun r -> r.Duck_db.wt_directory) rows
          |> List.sort String.compare
      | Error e -> failwith e.Duck_db.message)

let store_dirs store =
  Worktree.store_list store ~project_id:"prj171"
  |> List.map (fun (e : Worktree.directory_entry) -> e.directory)
  |> List.sort String.compare

let () =
  let dir = temp_dir "duck_phase171" in
  let at name = Filename.concat dir name in

  (* ---- duck backend: commit defers persist, no sqlite ---- *)
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let path = at "duck.db" in
  let duck_path = seed_duck path in
  let store = open_store path in
  let wt = Worktree.store_create_sqlite store in
  check "duck seed lists old row" (store_dirs wt = [ "/wt-old" ]);
  let seen_inside = ref [] in
  let sqlite_inside = ref true in
  Worktree.store_transaction wt (fun () ->
      ignore
        (Worktree.store_create_row wt ~project_id:"prj171"
           ~directory:"/wt-a" ~strategy:"git" ());
      ignore
        (Worktree.store_remove_row wt ~project_id:"prj171"
           ~directory:"/wt-old");
      seen_inside := duck_dirs duck_path;
      sqlite_inside := Sys.file_exists path);
  check "duck commit visible in store" (store_dirs wt = [ "/wt-a" ]);
  check "duck commit persisted to file" (duck_dirs duck_path = [ "/wt-a" ]);
  check "duck persist deferred until commit"
    (!seen_inside = [ "/wt-old" ]);
  check "duck transaction never touches sqlite file"
    (not !sqlite_inside && not (Sys.file_exists path));

  (* ---- duck backend: exception rolls every write back ---- *)
  let raised =
    try
      ignore
        (Worktree.store_transaction wt (fun () ->
          ignore
            (Worktree.store_create_row wt ~project_id:"prj171"
               ~directory:"/wt-b" ~strategy:"git" ());
          ignore
            (Worktree.store_remove_row wt ~project_id:"prj171"
               ~directory:"/wt-a");
          failwith "refresh boom"));
      false
    with Failure _ -> true
  in
  check "duck exception propagates" raised;
  check "duck rollback restores store rows" (store_dirs wt = [ "/wt-a" ]);
  check "duck rollback leaves file rows" (duck_dirs duck_path = [ "/wt-a" ]);
  check "duck rollback still no sqlite file"
    (not (Sys.file_exists path));

  (* ---- duck backend: nested transaction joins the outer ---- *)
  Worktree.store_transaction wt (fun () ->
      ignore
        (Worktree.store_create_row wt ~project_id:"prj171"
           ~directory:"/wt-c" ~strategy:"git" ());
      (try
         Worktree.store_transaction wt (fun () ->
             ignore
               (Worktree.store_create_row wt ~project_id:"prj171"
                  ~directory:"/wt-d" ~strategy:"git" ());
             failwith "inner boom")
       with Failure _ -> ()));
  check "duck nested join commits inner writes with outer"
    (store_dirs wt = [ "/wt-a"; "/wt-c"; "/wt-d" ]
     && duck_dirs duck_path = [ "/wt-a"; "/wt-c"; "/wt-d" ]);
  let raised =
    try
      ignore
        (Worktree.store_transaction wt (fun () ->
          ignore
            (Worktree.store_create_row wt ~project_id:"prj171"
               ~directory:"/wt-e" ~strategy:"git" ());
          Worktree.store_transaction wt (fun () ->
              ignore
                (Worktree.store_create_row wt ~project_id:"prj171"
                   ~directory:"/wt-f" ~strategy:"git" ());
              failwith "inner boom")));
      false
    with Failure _ -> true
  in
  check "duck nested uncaught rolls outer back too"
    (raised
     && store_dirs wt = [ "/wt-a"; "/wt-c"; "/wt-d" ]
     && duck_dirs duck_path = [ "/wt-a"; "/wt-c"; "/wt-d" ]);
  (* ---- generic duck writes join the same transaction ---- *)
  let file_kv key =
    match Duck_db.load duck_path with
    | Error e -> failwith e
    | Ok db -> (
        match Duck_db.kv_get_classified db key with
        | Ok v -> v
        | Error e -> failwith e.Duck_db.message)
  in
  let kv_inside = ref (Some "unset") in
  ignore
    (Sqlite_store.transaction store (fun () ->
         Kv.set store "phase171/key" (Json.String "v1");
         kv_inside := file_kv "phase171/key"));
  check "kv write deferred until commit, then persisted"
    (!kv_inside = None && file_kv "phase171/key" = Some "\"v1\"");
  let raised =
    try
      ignore
        (Sqlite_store.transaction store (fun () ->
             Kv.set store "phase171/key" (Json.String "v2");
             failwith "kv boom"));
      false
    with Failure _ -> true
  in
  check "kv write rolled back on exception"
    (raised
     && Kv.get store "phase171/key" = Some (Json.String "v1")
     && file_kv "phase171/key" = Some "\"v1\"");

  (* ---- another thread cannot interleave mid-transaction ---- *)
  let reader_done = ref false in
  let reader_rows = ref [] in
  let reader_thread = ref None in
  Worktree.store_transaction wt (fun () ->
      ignore
        (Worktree.store_create_row wt ~project_id:"prj171"
           ~directory:"/wt-g" ~strategy:"git" ());
      reader_thread :=
        Some
          (Thread.create
          (fun () ->
            reader_rows := store_dirs wt;
            reader_done := true)
            ());
      Thread.delay 0.3;
      check "concurrent reader blocked mid-transaction"
        (not !reader_done));
  (match !reader_thread with
   | Some t -> Thread.join t
   | None -> ());
  check "concurrent reader sees committed rows after"
    (!reader_done
     && List.mem "/wt-g" !reader_rows
     && duck_dirs duck_path
        = [ "/wt-a"; "/wt-c"; "/wt-d"; "/wt-g" ]);

  (* ---- read-only transaction leaves the file untouched ---- *)
  let read_file path =
    let ic = open_in_bin path in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let before = read_file duck_path in
  Worktree.store_transaction wt (fun () ->
      ignore (store_dirs wt));
  check "read-only transaction does not rewrite file"
    (read_file duck_path = before);
  Sqlite_store.close store;

  (* ---- memory backend: exception rolls back ---- *)
  let mem = Worktree.store_create () in
  ignore
    (Worktree.store_create_row mem ~project_id:"prj171"
       ~directory:"/wt-mem" ~strategy:"git" ());
  let raised =
    try
      ignore
        (Worktree.store_transaction mem (fun () ->
          ignore
            (Worktree.store_create_row mem ~project_id:"prj171"
               ~directory:"/wt-mem2" ~strategy:"git" ());
          ignore
            (Worktree.store_remove_row mem ~project_id:"prj171"
               ~directory:"/wt-mem");
          failwith "mem boom"));
      false
    with Failure _ -> true
  in
  check "memory rollback restores rows"
    (raised && store_dirs mem = [ "/wt-mem" ]);

  (* ---- explicit sqlite backend: semantics unchanged ---- *)
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let path = at "sqlite.db" in
  let store = open_store path in
  ignore
    (Sqlite_store.upsert_project store ~id:"prj171"
       ~worktree:"/root171" ());
  let wt = Worktree.store_create_sqlite store in
  Worktree.store_transaction wt (fun () ->
      ignore
        (Worktree.store_create_row wt ~project_id:"prj171"
           ~directory:"/wt-s1" ~strategy:"git" ()));
  check "sqlite commit lands" (store_dirs wt = [ "/wt-s1" ]);
  let raised =
    try
      ignore
        (Worktree.store_transaction wt (fun () ->
          ignore
            (Worktree.store_create_row wt ~project_id:"prj171"
               ~directory:"/wt-s2" ~strategy:"git" ());
          ignore
            (Worktree.store_remove_row wt ~project_id:"prj171"
               ~directory:"/wt-s1");
          failwith "sqlite boom"));
      false
    with Failure _ -> true
  in
  check "sqlite rollback restores rows"
    (raised && store_dirs wt = [ "/wt-s1" ]);
  Sqlite_store.close store;

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

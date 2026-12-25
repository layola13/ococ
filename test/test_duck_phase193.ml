(* Phase 193: power-loss equivalence + fsync audit fixes +
   Windows/socket guards + 33-table daemon-vs-embedded
   differential.  Synthetic data only.

   Kill -9 points exercised against a real forked daemon:
   acked write survives; uncommitted transaction is lost
   whole; a batch interrupted by killing the daemon is
   all-or-nothing (torn journal tail dropped on load);
   compaction killed mid-rewrite leaves old-or-new whole
   file; a client killed mid-stream leaves a contiguous
   acked prefix and a live daemon.  A torn append fixture
   (partial frame bytes appended to the file) is the
   deterministic power-loss shape: acked rows survive,
   the tail is dropped, the next save truncates it.

   Audit fixes pinned here: [duck dump <db> <file>] used
   to truncate the destination in place (following
   symlinks, no fsync, no atomic rename) -- now the
   write_atomic path (unique temp, fsync, rename,
   fsync dir, 0600, symlink itself replaced).  Explicit
   socket paths over the unix-socket length bound used
   to fail with a generic unreachable/bind error -- now
   a classified too-long error before any connect/bind,
   matching the auto-socket guard. *)

open Ocaml_opencode_lib
module D = Duck_db

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let die_c = function
  | Ok x -> x
  | Error e -> failwith e.D.message

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck193-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let write_bytes path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let read_bytes path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let contains hay needle =
  let n = String.length needle in
  let rec go i =
    i + n <= String.length hay
    && (String.sub hay i n = needle || go (i + 1))
  in
  go 0

let wait_for pred =
  let rec go n =
    if pred () then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let reap pid =
  try ignore (Unix.waitpid [] pid)
  with Unix.Unix_error _ -> ()

let kill9 pid =
  (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
  reap pid

(* Fork a real daemon process serving [duck_file] on [sock]. *)
let fork_daemon duck_file sock =
  match Unix.fork () with
  | 0 ->
      (try ignore (Unix.setsid ()) with Unix.Unix_error _ -> ());
      ignore
        (Duck_serve.serve ~db_path:duck_file ~socket_path:sock
           ~busy_timeout_ms:0 ~max_clients:max_int
           ~install_signal_handlers:true ());
      Unix._exit 0
  | pid -> pid

let connect sock =
  let rec go n =
    match
      try Ok (Duck_serve.connect sock)
      with Unix.Unix_error _ -> Error ()
    with
    | Ok client -> (
        match Duck_serve.call client "hello" [ "1" ] with
        | Ok _ -> client
        | Error _ ->
            (try Duck_serve.close_client client
             with Unix.Unix_error _ -> ());
            if n = 0 then failwith "daemon hello failed"
            else begin
              Unix.sleepf 0.01;
              go (n - 1)
            end)
    | Error () ->
        if n = 0 then failwith "daemon connect failed"
        else begin
          Unix.sleepf 0.01;
          go (n - 1)
        end
  in
  go 500

let seed_kv path pairs =
  let db = D.open_db () in
  ignore (D.kv_init db);
  List.iter
    (fun (k, v) ->
      die_c (D.kv_set_classified db ~now_ms:1000L k v))
    pairs;
  die_c (D.save_classified db path)

let kv_readback path key =
  let db = die_c (D.load_classified path) in
  match D.kv_get_classified db key with
  | Ok v -> v
  | Error _ -> None

let integrity_ok path =
  match D.integrity_check_file path with
  | Ok report -> report.D.ir_ok
  | Error _ -> false

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Unix.putenv "OPENCODE_KV_DUCK_PATH" "";

  (* ---- dump-to-file atomicity (fsync audit fix) ---- *)
  let dir = tmpdir "dump" in
  let dbfile = Filename.concat dir "a.duck" in
  seed_kv dbfile [ ("k1", "v1") ];
  let victim = Filename.concat dir "victim.txt" in
  write_bytes victim "sentinel-do-not-clobber";
  let dst = Filename.concat dir "dump.sql" in
  Unix.symlink victim dst;
  let rc = Duck_cli.run [ "dump"; dbfile; dst ] in
  check "dump: rc=0" (rc = 0);
  check "dump: symlink target untouched"
    (read_bytes victim = "sentinel-do-not-clobber");
  check "dump: destination is a regular file, not the symlink"
    ((Unix.lstat dst).Unix.st_kind = Unix.S_REG);
  check "dump: destination mode 0600"
    ((Unix.stat dst).Unix.st_perm land 0o777 = 0o600);
  check "dump: content carries the row"
    (contains (read_bytes dst) "v1");
  let rc2 = Duck_cli.run [ "dump"; dbfile; dst ] in
  check "dump: overwrite existing file rc=0" (rc2 = 0);
  let rc3 = Duck_cli.run [ "dump"; dbfile; dir ] in
  check "dump: destination is a directory rc=1" (rc3 = 1);
  check "dump: no temp leftovers"
    (Sys.readdir dir |> Array.to_list
     |> List.for_all (fun n -> not (contains n ".tmp.")));

  (* ---- socket path length guards ---- *)
  let long_sock =
    Filename.concat dir (String.make 120 's' ^ ".sock")
  in
  (match
     Duck_client.call "phase193-store" long_sock "ping" []
   with
   | Error e ->
       check "explicit long socket: classified too-long error"
         (contains e.D.message "socket path too long")
   | Ok _ -> check "explicit long socket: classified too-long error" false);
  (match
     try
       Duck_serve.serve ~db_path:dbfile ~socket_path:long_sock
         ~busy_timeout_ms:0 ~max_clients:1 ()
     with Unix.Unix_error (e, _, _) ->
       Error (D.classified D.Io_error (Unix.error_message e))
   with
   | Error e ->
       check "serve long socket: classified too-long error"
         (contains e.D.message "socket path too long")
   | Ok () -> check "serve long socket: classified too-long error" false);
  check "serve long socket: no socket file created"
    (not (Sys.file_exists long_sock));
  (* auto-derived socket over the bound (regression) *)
  Unix.putenv "OPENCODE_KV_DUCK_PATH"
    (Filename.concat dir (String.make 110 'd' ^ ".duck"));
  Unix.putenv "OPENCODE_DUCK_DAEMON" "";
  Duck_client.disconnect ();
  (match Duck_client.call "phase193-store" "auto" "ping" [] with
   | Error e ->
       check "auto long socket: too-long, no fallback"
         (contains e.D.message "socket path too long")
   | Ok _ -> check "auto long socket: too-long, no fallback" false);
  Unix.putenv "OPENCODE_KV_DUCK_PATH" "";
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Duck_client.disconnect ();

  (* ---- kill -9 daemon: acked survives, uncommitted lost ---- *)
  let dir2 = tmpdir "kill" in
  let file2 = Filename.concat dir2 "b.duck" in
  let sock2 = file2 ^ ".sock" in
  seed_kv file2 [ ("seed", "0") ];
  let pid = fork_daemon file2 sock2 in
  let client = connect sock2 in
  check "daemon: acked kv_set"
    (Duck_serve.call client "kv_set" [ "acked"; "yes" ] |> Result.is_ok);
  check "daemon: begin"
    (Duck_serve.call client "begin" [ "immediate" ] |> Result.is_ok);
  check "daemon: uncommitted kv_set acked in txn"
    (Duck_serve.call client "kv_set" [ "uncommitted"; "no" ]
     |> Result.is_ok);
  (try Duck_serve.close_client client with Unix.Unix_error _ -> ());
  kill9 pid;
  check "kill-9 daemon: acked write survives"
    (kv_readback file2 "acked" = Some "yes");
  check "kill-9 daemon: uncommitted txn lost whole"
    (kv_readback file2 "uncommitted" = None);
  check "kill-9 daemon: seed intact, integrity ok"
    (kv_readback file2 "seed" = Some "0" && integrity_ok file2);

  (* ---- torn append fixture (deterministic power loss) ---- *)
  let size_before = (Unix.stat file2).Unix.st_size in
  let fd =
    Unix.openfile file2 [ Unix.O_WRONLY; Unix.O_APPEND ] 0o600
  in
  (* partial frame: length header promising 500 bytes,
     only a fragment landed before the power cut *)
  ignore (Unix.write_substring fd "\x00\x00\x01\xf4partial-fra" 0 15);
  Unix.fsync fd;
  Unix.close fd;
  check "torn tail: load drops it, acked rows survive"
    (kv_readback file2 "acked" = Some "yes");
  (match D.integrity_check_file file2 with
   | Ok report ->
       check "torn tail: integrity ok with torn bytes reported"
         (report.D.ir_ok && report.D.ir_torn_tail_bytes = 15)
   | Error _ ->
       check "torn tail: integrity ok with torn bytes reported" false);
  let db = die_c (D.load_classified file2) in
  die_c (D.kv_set_classified db ~now_ms:2000L "after" "torn");
  die_c (D.save_classified db file2);
  check "torn tail: next save truncates and appends cleanly"
    (kv_readback file2 "after" = Some "torn"
     && kv_readback file2 "acked" = Some "yes"
     && integrity_ok file2
     && (Unix.stat file2).Unix.st_size > size_before);

  (* ---- kill -9 daemon mid-batch: all-or-nothing ---- *)
  let dir3 = tmpdir "batch" in
  let file3 = Filename.concat dir3 "c.duck" in
  let sock3 = file3 ^ ".sock" in
  seed_kv file3 [ ("seed", "0") ];
  let pid3 = fork_daemon file3 sock3 in
  let batch_client_pid =
    match Unix.fork () with
    | 0 ->
        (try
           let c = connect sock3 in
           let ops =
             List.init 3000 (fun i ->
                 ( "kv_set",
                   [ Printf.sprintf "bk%04d" i;
                     String.make 200 'x' ] ))
           in
           ignore
             (Duck_serve.call c "batch"
                (Duck_client.batch_fields ops))
         with _ -> ());
        Unix._exit 0
    | pid -> pid
  in
  Unix.sleepf 0.03;
  kill9 pid3;
  reap batch_client_pid;
  let db3 = die_c (D.load_classified file3) in
  let present =
    List.init 3000 (fun i -> Printf.sprintf "bk%04d" i)
    |> List.filter (fun k ->
           match D.kv_get_classified db3 k with
           | Ok (Some _) -> true
           | _ -> false)
    |> List.length
  in
  check "kill-9 mid-batch: batch all-or-nothing"
    (present = 0 || present = 3000);
  check "kill-9 mid-batch: seed intact, integrity ok"
    (kv_readback file3 "seed" = Some "0" && integrity_ok file3);

  (* ---- kill -9 client mid-stream: acked prefix, daemon live ---- *)
  let dir4 = tmpdir "client" in
  let file4 = Filename.concat dir4 "d.duck" in
  let sock4 = file4 ^ ".sock" in
  seed_kv file4 [ ("seed", "0") ];
  let pid4 = fork_daemon file4 sock4 in
  let writer_pid =
    match Unix.fork () with
    | 0 ->
        (try
           let c = connect sock4 in
           for i = 0 to 100000 do
             match
               Duck_serve.call c "kv_set"
                 [ Printf.sprintf "ck%05d" i; "v" ]
             with
             | Ok _ -> ()
             | Error _ -> Unix._exit 1
           done
         with _ -> ());
        Unix._exit 0
    | pid -> pid
  in
  Unix.sleepf 0.08;
  kill9 writer_pid;
  let client4 = connect sock4 in
  check "kill-9 client: daemon still serves"
    (Duck_serve.call client4 "ping" [] |> Result.is_ok);
  (try Duck_serve.close_client client4 with Unix.Unix_error _ -> ());
  kill9 pid4;
  let db4 = die_c (D.load_classified file4) in
  let rec prefix_len i =
    match
      D.kv_get_classified db4 (Printf.sprintf "ck%05d" i)
    with
    | Ok (Some _) -> prefix_len (i + 1)
    | _ -> i
  in
  let n = prefix_len 0 in
  let beyond =
    match
      D.kv_get_classified db4 (Printf.sprintf "ck%05d" (n + 1))
    with
    | Ok (Some _) -> true
    | _ -> false
  in
  check "kill-9 client: acked writes form a contiguous prefix"
    (n > 0 && not beyond && integrity_ok file4);

  (* ---- kill -9 during compaction: old-or-new whole ---- *)
  let dir5 = tmpdir "compact" in
  let file5 = Filename.concat dir5 "e.duck" in
  let seed_big () =
    let db = D.open_db () in
    die_c (D.create_table_classified db "big" [ "id"; "body" ]);
    for i = 0 to 7999 do
      die_c
        (D.insert_classified db "big"
           [ D.Text (Printf.sprintf "r%05d" i);
             D.Text (String.make 512 'y') ])
    done;
    die_c (D.save_classified db file5);
    (* journal appends so compaction has work to fold *)
    let db = die_c (D.load_classified file5) in
    for i = 0 to 99 do
      die_c
        (D.insert_classified db "big"
           [ D.Text (Printf.sprintf "j%03d" i);
             D.Text (String.make 512 'z') ]);
      die_c (D.save_classified db file5)
    done
  in
  seed_big ();
  let compact_ok = ref true in
  for attempt = 1 to 3 do
    let ready =
      Filename.concat dir5 (Printf.sprintf "ready%d" attempt)
    in
    let child =
      match Unix.fork () with
      | 0 ->
          (try
             let db = die_c (D.load_classified file5) in
             write_bytes ready "1";
             ignore (D.compact_classified db file5)
           with _ -> ());
          Unix._exit 0
      | pid -> pid
    in
    ignore (wait_for (fun () -> Sys.file_exists ready));
    kill9 child;
    let rows =
      match D.load_classified file5 with
      | Ok db -> (
          match D.select_all_classified db "big" with
          | Ok rows -> List.length rows
          | Error _ -> -1)
      | Error _ -> -1
    in
    if not (rows = 8100 && integrity_ok file5) then
      compact_ok := false
  done;
  check "kill-9 compaction x3: whole file, 8100 rows, integrity ok"
    !compact_ok;

  (* ---- backup-rotate regression (dir fsync added) ---- *)
  let dir6 = tmpdir "rotate" in
  let file6 = Filename.concat dir6 "f.duck" in
  seed_kv file6 [ ("k", "v") ];
  let rot = Filename.concat dir6 "backups" in
  let r1 = die_c (D.backup_rotate file6 rot 1) in
  Unix.sleepf 1.05;
  let r2 = die_c (D.backup_rotate file6 rot 1) in
  check "backup-rotate: second rotation deletes the first"
    (r2.D.br_deleted <> []
     && Sys.file_exists r2.D.br_path
     && not (Sys.file_exists r1.D.br_path));

  (* ---- 33-table differential: daemon default vs off ---- *)
  let dir7 = tmpdir "diff33" in
  let fk_cols table =
    D.fk_registry
    |> List.filter (fun fk -> fk.D.fk_child = table)
    |> List.map (fun fk -> fk.D.fk_column)
  in
  let gen_row table columns r =
    List.mapi
      (fun ci col ->
        if List.mem col (fk_cols table) then D.Null
        else if ci = 0 then
          D.Text (Printf.sprintf "id-%s-%d" table r)
        else
          match (ci + r) mod 3 with
          | 0 -> D.Int (Int64.of_int (r * 1000 + ci))
          | 1 ->
              D.Text
                (Printf.sprintf "t-%s-%s-%d 'q' \xc3\xa9" table
                   col r)
          | _ -> D.Null)
      columns
  in
  let seed33 path =
    let db = D.open_db () in
    List.iter
      (fun (table, columns) ->
        die_c (D.create_table_classified db table columns);
        for r = 0 to 2 do
          die_c
            (D.insert_classified db table
               (gen_row table columns r))
        done)
      D.known_schema;
    die_c (D.save_classified db path)
  in
  check "33 tables in known_schema"
    (List.length D.known_schema = 33);
  let file_a = Filename.concat dir7 "a.duck" in
  let file_b = Filename.concat dir7 "b.duck" in
  seed33 file_a;
  seed33 file_b;
  (* A: default path (no env = auto daemon, fork hook) *)
  let spawn_count = ref 0 in
  Duck_client.set_auto_spawn_hook
    (Some
       (fun duck_file sock ->
         incr spawn_count;
         Ok (Some (fork_daemon duck_file sock))));
  Unix.putenv "OPENCODE_KV_DUCK_PATH" file_a;
  Unix.putenv "OPENCODE_DUCK_DAEMON" "";
  Duck_client.disconnect ();
  let cell_field = function
    | D.Null -> "N"
    | D.Int i -> "I" ^ Int64.to_string i
    | D.Text s -> "T" ^ s
  in
  let ops =
    List.map
      (fun (table, columns) ->
        ( "row_put",
          table
          :: List.map cell_field (gen_row table columns 3) ))
      D.known_schema
  in
  let batch_result =
    Duck_client.batch "phase193-store" "auto" ops
  in
  check "33-table daemon batch row_put x33 acked"
    (Result.is_ok batch_result);
  check "33-table daemon spawned exactly once" (!spawn_count = 1);
  (* readback through the daemon before stopping it *)
  let daemon_rows =
    List.map
      (fun (table, _columns) ->
        match
          Duck_client.call "phase193-store" "auto" "row_list"
            [ table ]
        with
        | Ok (count :: _) -> int_of_string_opt count
        | _ -> None)
      D.known_schema
  in
  check "33-table daemon row_list counts all 4"
    (List.for_all (fun c -> c = Some 4) daemon_rows);
  Duck_client.disconnect ();
  check "33-table daemon stop"
    (Result.is_ok (Duck_client.stop_daemon_file file_a));
  Unix.putenv "OPENCODE_KV_DUCK_PATH" "";
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Duck_client.set_auto_spawn_hook None;
  (* B: embedded (off) same writes *)
  let db_b = die_c (D.load_classified file_b) in
  List.iter
    (fun (table, columns) ->
      die_c
        (D.insert_classified db_b table
           (gen_row table columns 3)))
    D.known_schema;
  die_c (D.save_classified db_b file_b);
  (* cell-by-cell differential *)
  let db_a = die_c (D.load_classified file_a) in
  let cells_compared = ref 0 in
  let all_equal =
    List.for_all
      (fun (table, _columns) ->
        match
          ( D.select_all_classified db_a table,
            D.select_all_classified db_b table )
        with
        | Ok rows_a, Ok rows_b ->
            cells_compared :=
              !cells_compared
              + List.fold_left
                  (fun acc row -> acc + List.length row)
                  0 rows_a;
            rows_a = rows_b && List.length rows_a = 4
        | _ -> false)
      D.known_schema
  in
  check "33-table daemon-vs-off cell differential equal" all_equal;
  Printf.printf "info 33-table cells compared: %d\n%!"
    !cells_compared;
  check "33-table cells compared > 500" (!cells_compared > 500);
  (match (D.dump_file file_a, D.dump_file file_b) with
   | Ok (dump_a, _), Ok (dump_b, _) ->
       check "33-table dump byte-identical" (dump_a = dump_b)
   | _ -> check "33-table dump byte-identical" false);
  check "33-table integrity both ok"
    (integrity_ok file_a && integrity_ok file_b);

  Printf.printf "phase193: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

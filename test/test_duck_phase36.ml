(* Phase 36: remaining incremental-compile verification.
   (1) Multi-process concurrency through Duck_backend: the
   advisory [<file>.lock] serialises operations across
   processes, contenders block then reload (committed rows,
   never stale/torn), initial load runs under the lock, a
   killed holder releases the lock, and a lock that cannot
   be taken refuses the operation instead of running
   unlocked.
   (2) Crash recovery: one save appends as one journal frame
   ('A' batch frame for multi-op saves), so a torn append
   drops the whole save; 20 kill -9 rounds at varying
   points during journal appends keep every acknowledged
   batch whole, present batches a prefix, no partial batch.
   (3) WAL sqlite对照 and (4) layered-DAG local-invalidation
   closure are measured in ~/workspace/defgraph-bench
   (REPORT.md phase36).
   Synthetic data only, isolated temp dirs, forked children
   exit via Unix._exit. *)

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

let is_error = function Error _ -> true | Ok _ -> false
let die = function Ok x -> x | Error e -> failwith e
let int_cell i = Duck_db.Int (Int64.of_int i)

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let file_size path = (Unix.stat path).Unix.st_size

let wait_child pid =
  match Unix.waitpid [] pid with
  | _, Unix.WEXITED 0 -> true
  | _ -> false

let fork_child f =
  flush stdout;
  match Unix.fork () with
  | 0 ->
      let code = try f (); 0 with _ -> 1 in
      Unix._exit code
  | pid -> pid

let () =
  let dir = temp_dir "duck36" in
  (* ---- (2a) batch frame: torn multi-op save drops whole ---- *)
  let path = Filename.concat dir "batch.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "t" [ "id"; "v" ]);
  die (Duck_db.create_index db "t" "id");
  die (Duck_db.insert db "t" [ int_cell 1; Text "old" ]);
  die (Duck_db.save db path);
  let base_size = file_size path in
  (* one save, three ops: delete old, insert two *)
  let _ =
    die
      (Duck_db.delete_where db "t" (function
        | Duck_db.Int 1L :: _ -> true | _ -> false))
  in
  die (Duck_db.insert db "t" [ int_cell 2; Text "new-a" ]);
  die (Duck_db.insert db "t" [ int_cell 3; Text "new-b" ]);
  die (Duck_db.save db path);
  let full = read_file path in
  let full_size = String.length full in
  check "multi-op save appended one frame"
    (full_size > base_size
     && fst (Duck_db.journal_stats db) = 3);
  let ids_at size =
    let p = Filename.concat dir "trunc.duck" in
    write_file p (String.sub full 0 size);
    match Duck_db.load p with
    | Error _ -> None
    | Ok db ->
        Some
          (die (Duck_db.select_all db "t")
           |> List.map (function
                | Duck_db.Int i :: _ -> Int64.to_int i | _ -> -1)
           |> List.sort compare)
  in
  check "full batch frame replays all ops" (ids_at full_size = Some [ 2; 3 ]);
  check "torn batch frame (1 byte) drops whole save"
    (ids_at (base_size + 1) = Some [ 1 ]);
  check "torn batch frame (mid) drops whole save"
    (ids_at ((base_size + full_size) / 2) = Some [ 1 ]);
  check "torn batch frame (last byte) drops whole save"
    (ids_at (full_size - 1) = Some [ 1 ]);
  let db = die (Duck_db.load path) in
  check "journal stats count batch sub-ops after reload"
    (fst (Duck_db.journal_stats db) = 3);
  (* complete frame with a flipped payload byte: honest error *)
  let corrupt = Bytes.of_string full in
  Bytes.set corrupt (base_size + 10)
    (Char.chr (Char.code (Bytes.get corrupt (base_size + 10)) lxor 0xff));
  let cpath = Filename.concat dir "corrupt.duck" in
  write_file cpath (Bytes.unsafe_to_string corrupt);
  check "corrupt batch frame fails load honestly"
    (is_error (Duck_db.load cpath));
  (* recovery after torn tail: next save truncates and appends *)
  let rpath = Filename.concat dir "recover.duck" in
  write_file rpath (String.sub full 0 (full_size - 1));
  let db = die (Duck_db.load rpath) in
  die (Duck_db.insert db "t" [ int_cell 9; Text "after" ]);
  die (Duck_db.save db rpath);
  let db = die (Duck_db.load rpath) in
  check "save after torn tail truncates and recovers"
    (die (Duck_db.select_all db "t")
     |> List.map (function
          | Duck_db.Int i :: _ -> Int64.to_int i | _ -> -1)
     |> List.sort compare
     = [ 1; 9 ]);

  (* ---- (1) multi-process through Duck_backend ---- *)
  Unix.putenv "OPENCODE_KV_DUCK_PATH" "";
  let token = ref () in
  let kv_write db_path key value =
    Duck_backend.with_duck "phase36" db_path token (fun state ->
        if state.Duck_backend.broken <> None then false
        else begin
          die (Duck_db.kv_set state.Duck_backend.duck ~now_ms:1L key value);
          Duck_backend.persist "phase36" state;
          true
        end)
  in
  let kv_read db_path key =
    Duck_backend.with_duck "phase36" db_path token (fun state ->
        if state.Duck_backend.broken <> None then None
        else Duck_db.kv_get state.Duck_backend.duck key)
  in
  (* two writers, same counter, read-modify-write per op *)
  let cpath = Filename.concat dir "counter.db" in
  let increment_loop () =
    for _ = 1 to 50 do
      Duck_backend.with_duck "phase36" cpath token (fun state ->
          if state.Duck_backend.broken = None then begin
            let cur =
              match Duck_db.kv_get state.Duck_backend.duck "n" with
              | Some s -> int_of_string s
              | None -> 0
            in
            die
              (Duck_db.kv_set state.Duck_backend.duck ~now_ms:1L "n"
                 (string_of_int (cur + 1)));
            Duck_backend.persist "phase36" state
          end)
    done
  in
  let w1 = fork_child increment_loop in
  let w2 = fork_child increment_loop in
  check "two writer processes exit cleanly"
    (wait_child w1 && wait_child w2);
  check "concurrent RMW increments lose nothing (100)"
    (kv_read cpath "n" = Some "100");
  (* resident writer + cold reader: monotonic, sees commits *)
  let spath = Filename.concat dir "seq.db" in
  let result_path = Filename.concat dir "reader.result" in
  let writer =
    fork_child (fun () ->
        for i = 1 to 60 do
          ignore (kv_write spath "seq" (string_of_int i));
          Unix.sleepf 0.005
        done)
  in
  let reader =
    fork_child (fun () ->
        let last = ref 0 in
        let monotonic = ref true in
        let seen = ref 0 in
        let deadline = Unix.gettimeofday () +. 20.0 in
        while !last < 60 && Unix.gettimeofday () < deadline do
          (match kv_read spath "seq" with
           | Some s ->
               let v = int_of_string s in
               if v < !last then monotonic := false;
               if v > !last then incr seen;
               last := v
           | None -> ());
          Unix.sleepf 0.002
        done;
        write_file result_path
          (Printf.sprintf "%b %d %d" !monotonic !last !seen))
  in
  check "daemon writer + reader exit cleanly"
    (wait_child writer && wait_child reader);
  let monotonic, final, seen =
    Scanf.sscanf (read_file result_path) "%b %d %d" (fun a b c -> (a, b, c))
  in
  check "reader saw monotonic committed values to 60"
    (monotonic && final = 60 && seen >= 2);
  (* lock held externally: contender blocks, then reloads *)
  let lpath = Filename.concat dir "held.db" in
  check "seed held-lock db" (kv_write lpath "k" "v0");
  let lock_fd =
    Unix.openfile (lpath ^ ".duck.lock") [ Unix.O_RDWR ] 0o600
  in
  Unix.lockf lock_fd Unix.F_LOCK 0;
  let done_path = Filename.concat dir "held.done" in
  let contender =
    fork_child (fun () ->
        let cur = kv_read lpath "k" in
        ignore
          (kv_write lpath "k"
             (Option.value cur ~default:"?" ^ "+cli"));
        write_file done_path "done")
  in
  Unix.sleepf 0.4;
  check "contender blocks while lock held"
    (not (Sys.file_exists done_path));
  (* holder commits a newer value directly, then releases *)
  let raw = die (Duck_db.open_file (lpath ^ ".duck")) in
  die (Duck_db.kv_init raw);
  die (Duck_db.kv_set raw ~now_ms:2L "k" "v0.5");
  die (Duck_db.save raw (lpath ^ ".duck"));
  Unix.lockf lock_fd Unix.F_ULOCK 0;
  Unix.close lock_fd;
  check "contender completes after release" (wait_child contender);
  check "contender reloaded committed value, no stale clobber"
    (kv_read lpath "k" = Some "v0.5+cli");
  (* cold process initial load also waits for the lock *)
  let cold_path = Filename.concat dir "cold.db" in
  let raw = Duck_db.open_db () in
  ignore (die (Duck_backend.init_tables raw));
  die (Duck_db.kv_set raw ~now_ms:1L "k" "before");
  die (Duck_db.save raw (cold_path ^ ".duck"));
  let lock_fd =
    Unix.openfile (cold_path ^ ".duck.lock")
      [ Unix.O_CREAT; Unix.O_RDWR ] 0o600
  in
  Unix.lockf lock_fd Unix.F_LOCK 0;
  let cold_done = Filename.concat dir "cold.done" in
  let cold =
    fork_child (fun () ->
        let v = kv_read cold_path "k" in
        write_file cold_done (Option.value v ~default:"none"))
  in
  Unix.sleepf 0.4;
  check "cold initial load blocks while lock held"
    (not (Sys.file_exists cold_done));
  let raw = die (Duck_db.open_file (cold_path ^ ".duck")) in
  die (Duck_db.kv_init raw);
  die (Duck_db.kv_set raw ~now_ms:2L "k" "after");
  die (Duck_db.save raw (cold_path ^ ".duck"));
  Unix.lockf lock_fd Unix.F_ULOCK 0;
  Unix.close lock_fd;
  check "cold process exits cleanly" (wait_child cold);
  check "cold process reads post-lock committed value"
    (read_file cold_done = "after");
  (* lock cannot be taken: refuse, do not run unlocked *)
  let rpath2 = Filename.concat dir "refuse.db" in
  check "seed refuse db" (kv_write rpath2 "k" "keep");
  Unix.unlink (rpath2 ^ ".duck.lock");
  Unix.mkdir (rpath2 ^ ".duck.lock") 0o700;
  check "write refused when lock unavailable"
    (not (kv_write rpath2 "k" "clobber"));
  check "read misses when lock unavailable"
    (kv_read rpath2 "k" = None);
  Unix.rmdir (rpath2 ^ ".duck.lock");
  check "old value intact after refusal"
    (kv_read rpath2 "k" = Some "keep");
  check "writes work again after lock restored"
    (kv_write rpath2 "k" "next" && kv_read rpath2 "k" = Some "next");
  (* killed lock holder releases the lock *)
  let kpath = Filename.concat dir "killed.db" in
  check "seed killed-holder db" (kv_write kpath "k" "v0");
  let ready_path = Filename.concat dir "holder.ready" in
  let holder =
    fork_child (fun () ->
        let fd =
          Unix.openfile (kpath ^ ".duck.lock") [ Unix.O_RDWR ] 0o600
        in
        Unix.lockf fd Unix.F_LOCK 0;
        write_file ready_path "ready";
        Unix.sleepf 30.0)
  in
  while not (Sys.file_exists ready_path) do
    Unix.sleepf 0.005
  done;
  Unix.kill holder Sys.sigkill;
  ignore (Unix.waitpid [] holder);
  let t0 = Unix.gettimeofday () in
  let wrote = kv_write kpath "k" "after-kill" in
  check "write proceeds after holder kill -9"
    (wrote && kv_read kpath "k" = Some "after-kill"
     && Unix.gettimeofday () -. t0 < 2.0);

  (* ---- (2b) kill -9 during journal appends, 20 rounds ---- *)
  let base_path = Filename.concat dir "crash-base.duck" in
  let filler = String.make 10_000 'f' in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "t" [ "id"; "batch"; "data" ]);
  die (Duck_db.create_index db "t" "id");
  for i = 0 to 199 do
    die (Duck_db.insert db "t" [ int_cell i; int_cell 0; Text filler ])
  done;
  die (Duck_db.save db base_path);
  let base_bytes = read_file base_path in
  let batch_text = String.make 10_000 'b' in
  let rounds_ok = ref 0 in
  let acked_total = ref 0 in
  let present_total = ref 0 in
  for round = 1 to 20 do
    let path =
      Filename.concat dir (Printf.sprintf "crash%d.duck" round)
    in
    let ack_path =
      Filename.concat dir (Printf.sprintf "crash%d.ack" round)
    in
    write_file path base_bytes;
    let child =
      fork_child (fun () ->
          let db = die (Duck_db.load path) in
          die
            (Duck_db.set_journal_compaction db ~max_frames:1_000_000
               ~max_bytes:1_000_000_000);
          let ack_fd =
            Unix.openfile ack_path
              [ Unix.O_CREAT; Unix.O_WRONLY; Unix.O_APPEND ] 0o600
          in
          for batch = 1 to 60 do
            for j = 0 to 9 do
              die
                (Duck_db.insert db "t"
                   [ int_cell (batch * 1000 + j); int_cell batch;
                     Text batch_text ])
            done;
            die (Duck_db.save db path);
            let line = string_of_int batch ^ "\n" in
            ignore
              (Unix.write ack_fd (Bytes.of_string line) 0
                 (String.length line));
            Unix.fsync ack_fd;
            Unix.sleepf 0.002
          done)
    in
    Unix.sleepf (0.003 +. (float_of_int round *. 0.006));
    (try Unix.kill child Sys.sigkill with Unix.Unix_error _ -> ());
    ignore (Unix.waitpid [] child);
    let acked =
      if Sys.file_exists ack_path then
        read_file ack_path |> String.split_on_char '\n'
        |> List.filter_map int_of_string_opt
        |> List.fold_left max 0
      else 0
    in
    acked_total := !acked_total + acked;
    let ok =
      match Duck_db.load path with
      | Error _ -> false
      | Ok db -> (
          let counts = Hashtbl.create 128 in
          List.iter
            (function
              | [ _; Duck_db.Int b; _ ] ->
                  let b = Int64.to_int b in
                  if b > 0 then
                    Hashtbl.replace counts b
                      (1 + Option.value (Hashtbl.find_opt counts b)
                             ~default:0)
              | _ -> ())
            (die (Duck_db.select_all db "t"));
          let present =
            Hashtbl.fold (fun b _ acc -> max acc b) counts 0
          in
          present_total := !present_total + present;
          (* acknowledged batches all present; present batches
             form a whole prefix, never a partial batch *)
          let prefix_ok =
            let rec go b =
              b > present
              || (Hashtbl.find_opt counts b = Some 10 && go (b + 1))
            in
            go 1
          in
          prefix_ok && present >= acked
          &&
          (* recovery: torn tail truncated, writes continue *)
          (die
             (Duck_db.insert db "t"
                [ int_cell 999_999; int_cell 999; Text "marker" ]);
           die (Duck_db.save db path);
           match Duck_db.load path with
           | Ok db2 ->
               Duck_db.lookup_by db2 "t" "id" (int_cell 999_999)
               |> die |> List.length = 1
           | Error _ -> false))
    in
    if ok then incr rounds_ok;
    (try Unix.unlink path with Unix.Unix_error _ -> ());
    (try Unix.unlink ack_path with Unix.Unix_error _ -> ());
    check
      (Printf.sprintf "kill round %d acked=%d prefix-whole" round acked)
      ok
  done;
  check "all 20 kill rounds recover whole-prefix"
    (!rounds_ok = 20);
  Printf.printf
    "crash summary: acked_total=%d present_total=%d rounds_ok=%d/20\n%!"
    !acked_total !present_total !rounds_ok;
  Printf.printf "%d ok, %d fail\n%!" (!total - !failures) !failures;
  if !failures > 0 then exit 1

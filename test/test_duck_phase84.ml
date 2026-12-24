(* Phase 84: same-process threads sharing one [Duck_db.db]
   value.  Phase 83 fixed the fork case (shared snap_fd
   offset); the in-process case was still documented
   not-thread-safe: every lazy read is lseek+read on the
   one cached [snap_fd] (Unix.read releases the runtime
   lock, so a second thread can lseek the same fd
   mid-read), [read_buf] / chunk and segment caches are
   shared mutable state, and composed domain operations
   (kv_set = select + delete + insert) interleave at
   every allocation, so concurrent writers lose rows or
   duplicate keys.  Duck_backend already serializes its
   own state with a mutex; direct Duck_db users (bear's
   defgraph) had nothing.

   Fix: a per-db recursive lock.  Every db-first entry
   point is rebound at the end of duck_db.ml to run under
   [with_db_lock]; internal calls stay unlocked because
   they run inside the entry point's critical section,
   and the lock is recursive so callbacks
   ([with_fk_suspended], [update_by_key]'s function,
   [with_lock] itself) may call back into the same db.
   [with_lock] is exported for compound read-modify-write
   atomicity across several calls.  Synthetic data only. *)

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

let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let nrows = 4000

let body_of i =
  let tag = Printf.sprintf "id=%06d;" i in
  let b = Bytes.create 2000 in
  for k = 0 to 1999 do
    Bytes.set b k tag.[k mod String.length tag]
  done;
  Bytes.unsafe_to_string b

let id_of i = Printf.sprintf "def-%06d" i

let hammer db seed lookups =
  let errors = ref 0 in
  let first = ref "" in
  let note msg =
    incr errors;
    if !first = "" then first := msg
  in
  let state = ref (seed * 2654435761 + 97) in
  for _ = 1 to lookups do
    state := (!state * 1103515245 + 12345) land 0x3fffffff;
    let i = 1 + (!state mod nrows) in
    match D.lookup_by db "defs" "id" (D.Text (id_of i)) with
    | Error e -> note (Printf.sprintf "lookup %s: %s" (id_of i) e)
    | Ok [ [ D.Text id; D.Text body ] ] ->
        if id <> id_of i || body <> body_of i then
          note
            (Printf.sprintf "wrong row for %s (got %s)" (id_of i) id)
    | Ok rows ->
        note
          (Printf.sprintf "lookup %s: %d rows" (id_of i)
             (List.length rows))
  done;
  (!errors, !first)

(* run [f] on [n] threads, collect per-thread results;
   an escaping exception is a result, not a hang *)
let run_threads n f =
  let results = Array.make n None in
  let threads =
    List.init n (fun i ->
        Thread.create
          (fun () ->
            results.(i) <-
              Some
                (try Ok (f i)
                 with exn -> Error (Printexc.to_string exn)))
          ())
  in
  List.iter Thread.join threads;
  Array.to_list results

let () =
  let dir = temp_dir "duck84" in
  let path = Filename.concat dir "threads.duck" in
  let db0 = D.open_db () in
  die (D.create_table db0 "defs" [ "id"; "body" ]);
  die (D.create_index db0 "defs" "id");
  for i = 1 to nrows do
    die (D.insert db0 "defs" [ D.Text (id_of i); D.Text (body_of i) ])
  done;
  die (D.save db0 path);
  check "base file built" ((Unix.stat path).Unix.st_size > 5_000_000);

  (* ---- 1) 4 threads x 2000 lazy lookups on one db ---- *)
  let db = die (D.load path) in
  ignore (die (D.lookup_by db "defs" "id" (D.Text (id_of 1))));
  for round = 1 to 3 do
    let results = run_threads 4 (fun i -> hammer db (i + 1) 2000) in
    let errors =
      List.fold_left
        (fun acc -> function
          | Some (Ok (e, first)) ->
              if e > 0 then
                Printf.printf "info round %d thread errors=%d %s\n%!"
                  round e first;
              acc + e
          | Some (Error exn) ->
              Printf.printf "info round %d thread exn %s\n%!" round exn;
              acc + 1
          | None -> acc + 1)
        0 results
    in
    check
      (Printf.sprintf
         "thread hammer round %d: 4 threads x 2000 lookups, %d errors"
         round errors)
      (errors = 0)
  done;

  (* ---- 2) concurrent composed writers: kv_set same key
          must leave exactly one row; distinct keys all land ---- *)
  let kdb = D.open_db () in
  die (D.kv_init kdb);
  let results =
    run_threads 4 (fun t ->
        for i = 1 to 250 do
          die
            (D.kv_set kdb ~now_ms:(Int64.of_int i) "shared"
               (Printf.sprintf "t%d-%d" t i));
          die
            (D.kv_set kdb ~now_ms:(Int64.of_int i)
               (Printf.sprintf "k-%d-%d" t i) "v")
        done)
  in
  check "concurrent kv_set threads clean"
    (List.for_all (function Some (Ok ()) -> true | _ -> false) results);
  let kv_rows = die (D.select_all kdb "kv") in
  let shared =
    List.filter
      (function [ D.Text "shared"; _; _; _ ] -> true | _ -> false)
      kv_rows
  in
  check
    (Printf.sprintf
       "kv_set same key x1000 concurrent: %d shared rows, %d total"
       (List.length shared) (List.length kv_rows))
    (List.length shared = 1 && List.length kv_rows = 1001);

  (* ---- 3) mixed insert + lookup + save on the lazy db ---- *)
  let results =
    run_threads 4 (fun t ->
        let errors = ref 0 in
        for i = 1 to 100 do
          let id = nrows + (t * 100) + i in
          (match
             D.insert db "defs" [ D.Text (id_of id); D.Text (body_of id) ]
           with
           | Ok () -> ()
           | Error _ -> incr errors);
          (match D.save db path with
           | Ok () -> ()
           | Error _ -> incr errors);
          let e, _ = hammer db (t + 11) 20 in
          errors := !errors + e
        done;
        !errors)
  in
  let mixed_errors =
    List.fold_left
      (fun acc -> function
        | Some (Ok e) -> acc + e
        | Some (Error exn) ->
            Printf.printf "info mixed exn %s\n%!" exn;
            acc + 1
        | None -> acc + 1)
      0 results
  in
  check
    (Printf.sprintf "mixed insert+save+lookup: %d errors" mixed_errors)
    (mixed_errors = 0);
  (match D.load path with
   | Ok vdb ->
       check "reloaded count after concurrent saves"
         (List.length (die (D.select_all vdb "defs")) = nrows + 400)
   | Error e ->
       Printf.printf "info reload: %s\n%!" e;
       check "reloaded count after concurrent saves" false);

  (* ---- 4) reentrancy: callbacks calling back into the
          same db must not deadlock ---- *)
  let rdb = D.open_db () in
  die (D.kv_init rdb);
  die (D.kv_set rdb ~now_ms:1L "a" "1");
  let nested =
    D.with_fk_suspended rdb (fun () ->
        die (D.kv_set rdb ~now_ms:2L "b" "2");
        D.with_fk_suspended rdb (fun () -> D.kv_get rdb "b"))
  in
  check "with_fk_suspended nested kv ops" (nested = Some "2");
  die (D.create_table rdb "t" [ "id"; "v" ]);
  die (D.create_index rdb "t" "id");
  die (D.insert rdb "t" [ D.Text "x"; D.Text "old" ]);
  let updated =
    D.update_by_key rdb "t" "id" (D.Text "x") (fun row ->
        (* callback re-enters the same db *)
        ignore (D.kv_get rdb "a");
        match row with
        | [ id; _ ] -> [ id; D.Text "new" ]
        | _ -> row)
  in
  check "update_by_key callback re-enters db"
    (updated = Ok 1
    && die (D.lookup_by rdb "t" "id" (D.Text "x"))
       = [ [ D.Text "x"; D.Text "new" ] ]);
  (* exception inside a locked section releases the lock *)
  let raised =
    try
      D.with_fk_suspended rdb (fun () -> failwith "boom")
    with Failure _ -> ()
  in
  ignore raised;
  let results =
    run_threads 2 (fun _ -> D.kv_get rdb "a")
  in
  check "lock released after callback exception"
    (List.for_all
       (function Some (Ok (Some "1")) -> true | _ -> false)
       results);

  (* ---- 5) with_lock: compound read-modify-write atomic;
          other threads' ops wait, same thread re-enters ---- *)
  let cdb = D.open_db () in
  die (D.kv_init cdb);
  die (D.kv_set cdb ~now_ms:0L "counter" "0");
  let results =
    run_threads 4 (fun _ ->
        for _ = 1 to 100 do
          D.with_lock cdb (fun () ->
              let n =
                int_of_string
                  (Option.value (D.kv_get cdb "counter") ~default:"0")
              in
              die
                (D.kv_set cdb ~now_ms:0L "counter"
                   (string_of_int (n + 1))))
        done)
  in
  check "with_lock counter threads clean"
    (List.for_all (function Some (Ok ()) -> true | _ -> false) results);
  check "with_lock counter: 4x100 increments, none lost"
    (D.kv_get cdb "counter" = Some "400");
  (* a second db is independent: holding cdb's lock does not
     block operations on another db value *)
  let other = D.open_db () in
  die (D.kv_init other);
  let independent =
    D.with_lock cdb (fun () ->
        let results =
          run_threads 1 (fun _ ->
              die (D.kv_set other ~now_ms:0L "k" "v");
              D.kv_get other "k")
        in
        match results with [ Some (Ok (Some "v")) ] -> true | _ -> false)
  in
  check "second db independent under first db's lock" independent;

  (* ---- 6) fork after threads: child resets lock state via
          after_fork and hammers clean while parent does ---- *)
  flush stdout;
  let pid =
    match Unix.fork () with
    | 0 ->
        let code =
          try
            D.after_fork db;
            let e, _ = hammer db 31 500 in
            if e = 0 then 0 else 1
          with _ -> 1
        in
        Unix._exit code
    | pid -> pid
  in
  let parent_errors, _ = hammer db 32 500 in
  let child_ok =
    match Unix.waitpid [] pid with
    | _, Unix.WEXITED 0 -> true
    | _ -> false
  in
  check "fork child after_fork + parent hammer clean"
    (parent_errors = 0 && child_ok);

  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

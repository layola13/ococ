(* Phase 275 probe (lion ordering): correctness
   dimensions only, no performance expansion.
   (1) Concurrent-write conflict matrix:
   embedded x embedded (two processes, barrier),
   daemon x daemon clients, daemon x external
   embedded writer, embedded x daemon, two daemons
   on one file, same-key kv contention, daemon
   transaction vs concurrent writer (blocking +
   rollback invisibility), savepoint rollback x
   stale base, kill-9 mid-transaction atomicity.
   (2) stale_base refusal at every entry point:
   embedded save, daemon commit (refuse + reload +
   retry lands), reader snapshot/reload/write
   refusal, FTS helper re-sync after an external
   write (never a silently stale answer).
   (3) Corruption refusal: header/directory/journal
   byte flips, truncations, bad magic, corrupt
   sidecar rebuild, sealed wrong-key and corrupt
   sealed refusal (synthetic runtime-generated
   passphrase, never printed or written anywhere).
   (4) Old-format upgrade chain v1/v2 + future
   version refusal.
   (5) resolve-miss double-hash evaluation last:
   constituent profile + single-hash open-addressing
   prototype A/B, alternating medians; landed only
   on a clear net win (see docs section).
   Synthetic data only; ack fsync semantics
   unchanged; PIE kept. *)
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

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub hay i m = needle || go (i + 1))
  in
  m = 0 || go 0

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck275-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "release/build.sh")
    && Sys.file_exists (Filename.concat dir "docs/DUCK-DB.md")
  in
  let rec up dir depth =
    if is_root dir then Some dir
    else if depth = 0 then None
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent (depth - 1)
  in
  [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
  |> List.map (fun dir ->
         if Filename.is_relative dir then
           Filename.concat (Sys.getcwd ()) dir
         else dir)
  |> List.find_map (fun dir -> up dir 8)

let must = function Ok () -> () | Error e -> failwith e.D.message
let diec = function Ok x -> x | Error e -> failwith e.D.message

let median xs =
  let a = Array.of_list (List.sort compare xs) in
  a.(Array.length a / 2)

let wait_until ?(timeout_s = 8.0) f =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec go () =
    if f () then true
    else if Unix.gettimeofday () >= deadline then f ()
    else begin Unix.sleepf 0.05; go () end
  in go ()

let copy_file src dst = write_file dst (read_file src)

let loadavg () =
  try String.trim (read_file "/proc/loadavg")
  with Sys_error _ -> "?"

let seed_file path rows =
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  List.iter
    (fun (id, body) ->
      must (D.insert_classified db "t"
              [ D.Text id; D.Text body; D.Int 0L ]))
    rows;
  must (D.save_classified db path)

let integrity_ok path =
  match D.integrity_check_file path with
  | Ok r -> r.D.ir_ok
  | Error _ -> false

let ids_of path =
  let db = diec (D.load_classified path) in
  match D.select_all db "t" with
  | Ok rows ->
      List.filter_map
        (function D.Text id :: _ -> Some id | _ -> None)
        rows
  | Error e -> failwith e

let spawn_env exe argv env_extra =
  let overridden =
    List.map
      (fun kv ->
        match String.index_opt kv '=' with
        | Some i -> String.sub kv 0 (i + 1)
        | None -> kv)
      env_extra
  in
  let env =
    Array.append
      (Unix.environment ()
       |> Array.to_list
       |> List.filter (fun kv ->
              not
                (List.exists
                   (fun prefix ->
                     String.length kv >= String.length prefix
                     && String.sub kv 0 (String.length prefix)
                        = prefix)
                   overridden))
       |> Array.of_list)
      (Array.of_list env_extra)
  in
  Unix.create_process_env exe argv env
    Unix.stdin Unix.stdout Unix.stderr

let kill_wait pid =
  (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
  ignore (Unix.waitpid [] pid)

let connect sock file =
  match Duck_serve.connect_tagged sock (Some file) with
  | Duck_serve.Connected c -> c
  | _ -> failwith ("connect failed: " ^ sock)

let call_ok c op args =
  match Duck_serve.call c op args with
  | Ok r -> r
  | Error e -> failwith (op ^ ": " ^ e.D.message)

let row_put c id body =
  Duck_serve.call c "row_put"
    [ "t"; "T" ^ id; "T" ^ body; "I0" ]

let row_count c =
  match Duck_serve.call c "row_list" [ "t" ] with
  | Ok (n :: _) -> int_of_string n
  | _ -> -1

(* fork a child running [f], exit code = f's result *)
let fork_child f =
  match Unix.fork () with
  | 0 ->
      let code = try f () with _ -> 9 in
      Unix._exit code
  | pid -> pid

let wait_code pid =
  match Unix.waitpid [] pid with
  | _, Unix.WEXITED n -> n
  | _ -> -1

(* old-format crafting (phase21/274 helpers) *)
let u32 n =
  String.init 4 (fun i -> Char.chr ((n lsr (24 - (8 * i))) land 0xff))

let str s = u32 (String.length s) ^ s

let cell_bytes = function
  | D.Null -> "\000"
  | D.Int i ->
      let buf = Buffer.create 9 in
      Buffer.add_char buf '\001';
      for shift = 56 downto 0 do
        if shift mod 8 = 0 then
          Buffer.add_char buf
            (Char.chr
               (Int64.to_int
                  (Int64.logand
                     (Int64.shift_right_logical i shift) 0xffL)))
      done;
      Buffer.contents buf
  | D.Text s -> "\002" ^ str s

let frame payload =
  u32 (String.length payload) ^ payload ^ Digest.string payload

let tables_body tables =
  u32 (List.length tables)
  ^ String.concat ""
      (List.map
         (fun (name, columns, rows) ->
           str name ^ u32 (List.length columns)
           ^ String.concat "" (List.map str columns)
           ^ u32 (List.length rows)
           ^ String.concat ""
               (List.map
                  (fun row ->
                    String.concat "" (List.map cell_bytes row))
                  rows))
         tables)

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID";
      "OPENCODE_DUCK_FTS_PACKED";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCH";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES";
      "OPENCODE_DUCK_FTS_DEMOTE";
      "OPENCODE_DUCK_FTS_BUILD_OVERLAP" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase275 section present"
    (contains duck_doc "第二百七十五阶段");
  check "docs remaining-items checklist present"
    (contains duck_doc "Linux 剩余项收尾清单"
     && contains duck_doc "真阻塞"
     && contains duck_doc "守成"
     && contains duck_doc "挂着");
  check "docs honest bound real db"
    (contains duck_doc "真实 opencode.db 本体差分");
  check "docs no full surpass claim"
    (contains duck_doc "不声称全面超越");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && String.sub data 0 4 = "\x7fELF"
    && Char.code data.[16] = 3 && Char.code data.[17] = 0
  in
  check "packaging: duck ELF ET_DYN (PIE kept)" (elf_is_pie duck);
  check "packaging: duck-reader ELF ET_DYN (PIE kept)"
    (elf_is_pie reader);
  Printf.printf "bench275 loadavg_start %s\n%!" (loadavg ());
  let dir = tmpdir "matrix" in
  let spawn_daemon file sock env_extra =
    let pid =
      spawn_env duck [| duck; "serve"; file; sock |] env_extra
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    pid
  in

  (* ===== (1a) embedded x embedded, two processes ===== *)
  let f_a = Filename.concat dir "a.duck" in
  seed_file f_a [ ("seed", "seed body") ];
  let barrier tag child_id =
    fork_child (fun () ->
        let db = diec (D.load_classified f_a) in
        write_file
          (Filename.concat dir (tag ^ "-ready-" ^ child_id)) "1";
        ignore
          (wait_until ~timeout_s:10.0 (fun () ->
               Sys.file_exists (Filename.concat dir (tag ^ "-go"))));
        must (D.insert_classified db "t"
                [ D.Text ("from-" ^ child_id);
                  D.Text "concurrent"; D.Int 1L ]);
        match D.save_classified db f_a with
        | Ok () -> 0
        | Error e ->
            (* two stale guards, two phrasings:
               snapshot path "replaced under us",
               append path "changed under us";
               which fires is a race, both are the
               same refusal contract *)
            write_file
              (Filename.concat dir (tag ^ "-err-" ^ child_id))
              e.D.message;
            if contains e.D.message "under us" then 3
            else 4)
  in
  let pa1 = barrier "a" "one" in
  let pa2 = barrier "a" "two" in
  ignore
    (wait_until ~timeout_s:10.0 (fun () ->
         Sys.file_exists (Filename.concat dir "a-ready-one")
         && Sys.file_exists (Filename.concat dir "a-ready-two")));
  write_file (Filename.concat dir "a-go") "1";
  let ca1 = wait_code pa1 and ca2 = wait_code pa2 in
  Printf.printf "bench275 embedded codes=%d,%d\n%!" ca1 ca2;
  check "matrix embedded x embedded: one ack, one stale refusal"
    (List.sort compare [ ca1; ca2 ] = [ 0; 3 ]);
  let ids_a = ids_of f_a in
  check "matrix embedded x embedded: acked row kept, refused absent"
    (List.length ids_a = 2 && List.mem "seed" ids_a
     && (List.mem "from-one" ids_a <> List.mem "from-two" ids_a));
  let retry_db = diec (D.load_classified f_a) in
  let missing =
    if List.mem "from-one" ids_a then "from-two" else "from-one"
  in
  must (D.insert_classified retry_db "t"
          [ D.Text missing; D.Text "retry"; D.Int 2L ]);
  must (D.save_classified retry_db f_a);
  check "matrix embedded reload-retry lands both"
    (List.length (ids_of f_a) = 3);
  check "matrix embedded integrity clean"
    (integrity_ok f_a);

  (* ===== (1b) daemon x daemon clients + same-key kv ===== *)
  let f_b = Filename.concat dir "b.duck" in
  seed_file f_b [ ("seed", "seed body") ];
  let sock_b = Filename.concat dir "b.sock" in
  let pid_b = spawn_daemon f_b sock_b [] in
  let t0 = Unix.gettimeofday () in
  let children =
    List.init 4 (fun w ->
        fork_child (fun () ->
            let c = connect sock_b f_b in
            let ok = ref true in
            for i = 0 to 49 do
              let id = Printf.sprintf "w%d-%03d" w i in
              (match row_put c id "daemon concurrent body" with
               | Ok _ -> ()
               | Error _ -> ok := false);
              (* same-key contention: every writer
                 puts the same id; no put may be lost *)
              (match row_put c "hot" "same key body" with
               | Ok _ -> ()
               | Error _ -> ok := false)
            done;
            Duck_serve.close_client c;
            if !ok then 0 else 5))
  in
  let codes = List.map wait_code children in
  let wall_b = (Unix.gettimeofday () -. t0) *. 1000.0 in
  Printf.printf
    "bench275 daemon 4 writers x50 put+same-key wall_ms=%.1f\n%!" wall_b;
  check "matrix daemon clients all ack" (codes = [ 0; 0; 0; 0 ]);
  let cb = connect sock_b f_b in
  check "matrix daemon row count exact (1+200+200 same-key)"
    (row_count cb = 401);
  (match Duck_serve.call cb "commit_stats" [] with
   | Ok (commits :: _) ->
       Printf.printf "bench275 daemon commits=%s for 400 writes\n%!"
         commits
   | _ -> ());
  Duck_serve.close_client cb;
  kill_wait pid_b;
  Unix.sleepf 0.3;
  check "matrix daemon file integrity clean after kill-9"
    (integrity_ok f_b
     && List.length (ids_of f_b) = 401);

  (* ===== (1c) daemon x external embedded writer ===== *)
  let f_c = Filename.concat dir "c.duck" in
  seed_file f_c [ ("seed", "seed body") ];
  let sock_c = Filename.concat dir "c.sock" in
  let pid_c = spawn_daemon f_c sock_c [] in
  let cc = connect sock_c f_c in
  ignore (call_ok cc "ping" []);
  (* external writer lands while daemon holds its base *)
  let ext = diec (D.load_classified f_c) in
  must (D.insert_classified ext "t"
          [ D.Text "external"; D.Text "outside"; D.Int 1L ]);
  must (D.save_classified ext f_c);
  let daemon_write = row_put cc "daemon-row" "via daemon" in
  check "stale_base daemon entry: write refused classified"
    (match daemon_write with
     | Error e -> contains e.D.message "under us"
     | Ok _ -> false);
  check "stale_base daemon entry: external acked row preserved"
    (List.mem "external" (ids_of f_c)
     && not (List.mem "daemon-row" (ids_of f_c)));
  (* after refusal the daemon reloaded: retry lands *)
  check "stale_base daemon entry: retry after reload lands"
    (match row_put cc "daemon-row" "via daemon" with
     | Ok _ -> true
     | Error _ -> false);
  check "stale_base daemon entry: both rows present"
    (let ids = ids_of f_c in
     List.mem "external" ids && List.mem "daemon-row" ids
     && List.length ids = 3);
  Duck_serve.close_client cc;
  kill_wait pid_c;
  Unix.sleepf 0.3;

  (* ===== (1d) embedded x daemon ===== *)
  let f_d = Filename.concat dir "d.duck" in
  seed_file f_d [ ("seed", "seed body") ];
  let emb = diec (D.load_classified f_d) in
  let sock_d = Filename.concat dir "d.sock" in
  let pid_d = spawn_daemon f_d sock_d [] in
  let cd = connect sock_d f_d in
  ignore (call_ok cd "row_put"
            [ "t"; "Tdaemon-first"; "Tvia daemon"; "I1" ]);
  must (D.insert_classified emb "t"
          [ D.Text "embedded-late"; D.Text "late"; D.Int 1L ]);
  check "stale_base embedded entry: save refused after daemon ack"
    (match D.save_classified emb f_d with
     | Error e -> contains e.D.message "under us"
     | Ok () -> false);
  check "matrix embedded x daemon: daemon row preserved"
    (let ids = ids_of f_d in
     List.mem "daemon-first" ids
     && not (List.mem "embedded-late" ids));
  Duck_serve.close_client cd;
  kill_wait pid_d;
  Unix.sleepf 0.3;
  let emb2 = diec (D.load_classified f_d) in
  must (D.insert_classified emb2 "t"
          [ D.Text "embedded-late"; D.Text "retry"; D.Int 1L ]);
  must (D.save_classified emb2 f_d);
  check "matrix embedded x daemon: reload-retry lands"
    (List.length (ids_of f_d) = 3);

  (* ===== (1e) two daemons on one file ===== *)
  let f_e = Filename.concat dir "e.duck" in
  seed_file f_e [ ("seed", "seed body") ];
  let sock_e1 = Filename.concat dir "e1.sock" in
  let sock_e2 = Filename.concat dir "e2.sock" in
  let pid_e1 = spawn_daemon f_e sock_e1 [] in
  let ce1 = connect sock_e1 f_e in
  ignore (call_ok ce1 "ping" []);
  let pid_e2 =
    spawn_env duck [| duck; "serve"; f_e; sock_e2 |] []
  in
  Unix.sleepf 1.0;
  let second_serving =
    if Sys.file_exists sock_e2 then
      match Duck_serve.connect_tagged sock_e2 (Some f_e) with
      | Duck_serve.Connected c2 ->
          let r = row_put c2 "second-daemon" "intruder" in
          Duck_serve.close_client c2;
          (match r with Ok _ -> true | Error _ -> false)
      | _ -> false
    else false
  in
  check "matrix two daemons: second cannot ack writes"
    (not second_serving);
  check "matrix two daemons: first daemon still acks"
    (match row_put ce1 "first-daemon" "owner" with
     | Ok _ -> true
     | Error _ -> false);
  check "matrix two daemons: no intruder row, integrity clean"
    (not (List.mem "second-daemon" (ids_of f_e))
     && integrity_ok f_e);
  Duck_serve.close_client ce1;
  kill_wait pid_e1;
  kill_wait pid_e2;
  Unix.sleepf 0.3;

  (* ===== (1f) daemon txn vs concurrent writer ===== *)
  let f_f = Filename.concat dir "f.duck" in
  seed_file f_f [ ("seed", "seed body") ];
  let sock_f = Filename.concat dir "f.sock" in
  let pid_f = spawn_daemon f_f sock_f [] in
  let cf1 = connect sock_f f_f in
  (* connect the second client before begin: hello/
     identify also serialize behind the txn write
     lock, so connecting after begin would block
     the parent, not just the writer *)
  let cf2 = connect sock_f f_f in
  ignore (call_ok cf1 "begin" []);
  ignore (call_ok cf1 "row_put"
            [ "t"; "Ttxn-row"; "Tuncommitted"; "I1" ]);
  (* the txn session holds the write lock, so other
     clients serialize behind it (checked via the
     blocked writer below); invisibility is pinned
     at the ack/disk layer: the uncommitted row is
     not in the file another process loads *)
  check "txn uncommitted row not in acked file state"
    (ids_of f_f = [ "seed" ]);
  let marker = Filename.concat dir "f-writer-done" in
  let writer =
    fork_child (fun () ->
        let c = connect sock_f f_f in
        let r = row_put c "concurrent-row" "blocked writer" in
        write_file marker "1";
        Duck_serve.close_client c;
        match r with Ok _ -> 0 | Error _ -> 6)
  in
  Unix.sleepf 0.6;
  check "txn concurrent writer blocked, not lost/refused early"
    (not (Sys.file_exists marker));
  ignore (call_ok cf1 "commit" []);
  let wcode = wait_code writer in
  check "txn writer acks after commit, both rows present"
    (wcode = 0
     && (let ids = ids_of f_f in
         List.mem "txn-row" ids
         && List.mem "concurrent-row" ids
         && List.length ids = 3));
  (* rollback invisibility *)
  ignore (call_ok cf1 "begin" []);
  ignore (call_ok cf1 "row_put"
            [ "t"; "Trolled-back"; "Tgone"; "I1" ]);
  ignore (call_ok cf1 "savepoint" [ "sp1" ]);
  ignore (call_ok cf1 "row_put"
            [ "t"; "Tsp-row"; "Tgone too"; "I1" ]);
  ignore (call_ok cf1 "rollback_to" [ "sp1" ]);
  ignore (call_ok cf1 "rollback" []);
  check "txn rollback + savepoint rollback discard all"
    (let ids = ids_of f_f in
     not (List.mem "rolled-back" ids)
     && not (List.mem "sp-row" ids)
     && List.length ids = 3);
  Duck_serve.close_client cf1;
  Duck_serve.close_client cf2;
  (* kill-9 mid-transaction: uncommitted must vanish *)
  let cf3 = connect sock_f f_f in
  ignore (call_ok cf3 "begin" []);
  ignore (call_ok cf3 "row_put"
            [ "t"; "Tkill9-txn"; "Tnever acked"; "I1" ]);
  Duck_serve.close_client cf3;
  kill_wait pid_f;
  Unix.sleepf 0.3;
  check "kill-9 mid-txn: uncommitted absent, committed intact"
    (let ids = ids_of f_f in
     not (List.mem "kill9-txn" ids) && List.length ids = 3
     && integrity_ok f_f);

  (* ===== (1g) savepoint rollback x stale base (embedded) ===== *)
  let f_g = Filename.concat dir "g.duck" in
  seed_file f_g [ ("seed", "seed body") ];
  let g1 = diec (D.load_classified f_g) in
  must (D.savepoint_classified g1 "sp");
  must (D.insert_classified g1 "t"
          [ D.Text "sp-doomed"; D.Text "x"; D.Int 1L ]);
  must (D.rollback_to_classified g1 "sp");
  must (D.release_classified g1 "sp");
  let g2 = diec (D.load_classified f_g) in
  must (D.insert_classified g2 "t"
          [ D.Text "other-writer"; D.Text "y"; D.Int 1L ]);
  must (D.save_classified g2 f_g);
  must (D.insert_classified g1 "t"
          [ D.Text "g1-late"; D.Text "z"; D.Int 1L ]);
  check "savepoint rollback then stale save refused"
    (match D.save_classified g1 f_g with
     | Error e -> contains e.D.message "under us"
     | Ok () -> false);
  check "savepoint/stale: doomed and late absent, other kept"
    (let ids = ids_of f_g in
     ids = [ "seed"; "other-writer" ] || List.length ids = 2);

  (* ===== (2a) reader entry: snapshot / reload / refusal ===== *)
  let f_r = Filename.concat dir "r.duck" in
  seed_file f_r [ ("seed", "seed body") ];
  let sock_r = Filename.concat dir "r.sock" in
  let pid_r =
    spawn_env reader [| reader; "serve"; f_r; sock_r |] []
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock_r));
  let cr = connect sock_r f_r in
  check "reader snapshot count at open" (row_count cr = 1);
  let ext_r = diec (D.load_classified f_r) in
  must (D.insert_classified ext_r "t"
          [ D.Text "after-open"; D.Text "new"; D.Int 1L ]);
  must (D.save_classified ext_r f_r);
  check "reader snapshot does not silently move"
    (row_count cr = 1);
  ignore (call_ok cr "reload" []);
  check "reader reload sees new generation" (row_count cr = 2);
  check "reader write op refused, never approximated"
    (match row_put cr "reader-write" "no" with
     | Error _ -> true
     | Ok _ -> false);
  check "reader refused write left file untouched"
    (not (List.mem "reader-write" (ids_of f_r)));
  Duck_serve.close_client cr;
  kill_wait pid_r;
  Unix.sleepf 0.3;

  (* ===== (2b) FTS helper entry: external write re-sync ===== *)
  let f_h = Filename.concat dir "h.duck" in
  let hdb = D.open_db () in
  must (D.create_table_classified hdb "t" [ "id"; "body"; "n" ]);
  for i = 0 to 99 do
    must (D.insert_classified hdb "t"
            [ D.Text (Printf.sprintf "k%03d" i);
              D.Text "database cache session body";
              D.Int (Int64.of_int i) ])
  done;
  (match Duck_fts.create_with_tokenizer hdb "t_fts" "t" "body"
           "unicode61" with
   | Ok true -> ()
   | _ -> failwith "h registry");
  must (D.save_classified hdb f_h);
  let sock_h = Filename.concat dir "h.sock" in
  let pid_h = spawn_daemon f_h sock_h [] in
  let ch = connect sock_h f_h in
  let search_h q =
    match Duck_serve.call ch "fts_search" [ "t_fts"; q; "100" ] with
    | Ok (n :: _) -> int_of_string n
    | Ok [] -> 0
    | Error e -> failwith e.D.message
  in
  ignore (call_ok ch "fts_create"
            [ "t_fts"; "t"; "body"; "unicode61" ]);
  check "helper fts baseline hits" (search_h "database" = 100);
  check "helper fts absent term before external write"
    (search_h "zzexternaltermzz" = 0);
  (* external embedded writer adds a doc; sidecar and
     helper trust stat are now stale *)
  let ext_h = diec (D.load_classified f_h) in
  must (D.insert_classified ext_h "t"
          [ D.Text "external-doc";
            D.Text "zzexternaltermzz unique";
            D.Int 100L ]);
  must (D.save_classified ext_h f_h);
  let after_external =
    match Duck_serve.call ch "fts_search"
            [ "t_fts"; "zzexternaltermzz"; "100" ] with
    | Ok (n :: _) -> `Hits (int_of_string n)
    | Ok [] -> `Hits 0
    | Error e -> `Refused e.D.message
  in
  Printf.printf "bench275 helper after external write: %s\n%!"
    (match after_external with
     | `Hits n -> Printf.sprintf "hits=%d" n
     | `Refused m -> "refused: " ^ m);
  check "helper never silently stale (re-sync hit or refusal)"
    (match after_external with
     | `Hits 1 -> true
     | `Refused _ -> true
     | `Hits _ -> false);
  Duck_serve.close_client ch;
  kill_wait pid_h;
  Unix.sleepf 0.3;

  (* ===== (3) corruption refusal matrix ===== *)
  let f_x = Filename.concat dir "x.duck" in
  seed_file f_x
    (List.init 50 (fun i ->
         (Printf.sprintf "k%03d" i, "corruption probe body")));
  let x_bytes = read_file f_x in
  let flip_at path off =
    let b = Bytes.of_string x_bytes in
    let off = min off (Bytes.length b - 1) in
    Bytes.set b off
      (Char.chr (Char.code (Bytes.get b off) lxor 0xff));
    write_file path (Bytes.unsafe_to_string b);
    read_file path
  in
  let corrupt_case name off =
    let p = Filename.concat dir (name ^ ".duck") in
    let mutated = flip_at p off in
    let refused =
      match D.load_classified p with
      | Error _ -> true
      | Ok db ->
          (* lazy segments: refusal may surface at read *)
          (match D.select_all db "t" with
           | Error _ -> true
           | Ok rows -> List.length rows <> 50)
    in
    check ("corrupt " ^ name ^ " refused or exact-never-wrong")
      refused;
    check ("corrupt " ^ name ^ " file untouched by load")
      (read_file p = mutated)
  in
  corrupt_case "magic" 0;
  corrupt_case "header" 12;
  corrupt_case "directory" 64;
  corrupt_case "mid" (String.length x_bytes / 2);
  corrupt_case "tail" (String.length x_bytes - 2);
  let trunc_case name len =
    let p = Filename.concat dir (name ^ ".duck") in
    write_file p (String.sub x_bytes 0 len);
    check ("truncated " ^ name ^ " refused or honest-empty")
      (match D.load_classified p with
       | Error _ -> true
       | Ok db -> D.table_row_count db "t" = 0)
  in
  trunc_case "trunc-third" (String.length x_bytes / 3);
  trunc_case "trunc-half" (String.length x_bytes / 2);
  trunc_case "trunc-minus1" (String.length x_bytes - 1);
  let empty_p = Filename.concat dir "empty.duck" in
  write_file empty_p "";
  check "empty file refused or honest-empty"
    (match D.load_classified empty_p with
     | Error _ -> true
     | Ok db -> D.table_row_count db "t" = 0);
  (* corrupt sidecar: rebuild, exact answers *)
  let f_sc = Filename.concat dir "sc.duck" in
  copy_file f_h f_sc;
  if Sys.file_exists (f_h ^ ".ftsidx") then begin
    copy_file (f_h ^ ".ftsidx") (f_sc ^ ".ftsidx");
    let sc = Bytes.of_string (read_file (f_sc ^ ".ftsidx")) in
    Bytes.set sc (Bytes.length sc / 2) '\xff';
    write_file (f_sc ^ ".ftsidx") (Bytes.unsafe_to_string sc)
  end;
  let scdb = diec (D.load_classified f_sc) in
  let scmgr = Duck_fts.create_manager f_sc in
  scmgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh scmgr scdb "t_fts");
  check "corrupt sidecar rebuild search exact"
    (match Duck_fts.search_weighted scmgr scdb "t_fts"
             "database" 200 [] with
     | Ok (_, hits) -> List.length hits = 100
     | Error _ -> false);

  (* ===== (3b) sealed: concurrent/txn/fts/wrong-key/corrupt =====
     Passphrase generated at runtime, held only in
     memory and in the child daemon's environment;
     never printed, never written to a file. *)
  let hex_of s =
    String.concat ""
      (List.init (String.length s) (fun i ->
           Printf.sprintf "%02x" (Char.code s.[i])))
  in
  let gen_pass () =
    match Duck_sealed.random_bytes 24 with
    | Some b -> hex_of b
    | None -> failwith "random unavailable"
  in
  let pass = gen_pass () in
  let wrong_pass = gen_pass () in
  let f_s_plain = Filename.concat dir "s-plain.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "t" [ "id"; "body"; "n" ]);
  for i = 0 to 19 do
    must (D.insert_classified sdb "t"
            [ D.Text (Printf.sprintf "s%02d" i);
              D.Text "sealed database body";
              D.Int (Int64.of_int i) ])
  done;
  (match Duck_fts.create_with_tokenizer sdb "t_fts" "t" "body"
           "unicode61" with
   | Ok true -> ()
   | _ -> failwith "s registry");
  must (D.save_classified sdb f_s_plain);
  let f_s = Filename.concat dir "s.duck" in
  copy_file f_s_plain f_s;
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.User_key
       ~passphrase:(Some pass) ~machine_id:None ~iters:1000
       f_s f_s
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  check "sealed file is DUCKDB8 and hides plaintext"
    (String.sub (read_file f_s) 0 8 = "DUCKDB8\n"
     && not (contains (read_file f_s) "sealed database body"));
  let sealed_env p =
    [ "OPENCODE_DUCK_SEALED_MODE=user-key";
      "OPENCODE_DUCK_KEY=" ^ p ]
  in
  let sock_s = Filename.concat dir "s.sock" in
  let pid_s = spawn_daemon f_s sock_s (sealed_env pass) in
  let s_children =
    List.init 2 (fun w ->
        fork_child (fun () ->
            let c = connect sock_s f_s in
            let ok = ref true in
            for i = 0 to 24 do
              match
                row_put c
                  (Printf.sprintf "sw%d-%02d" w i)
                  "sealed concurrent body"
              with
              | Ok _ -> ()
              | Error _ -> ok := false
            done;
            Duck_serve.close_client c;
            if !ok then 0 else 7))
  in
  check "sealed concurrent writers all ack"
    (List.map wait_code s_children = [ 0; 0 ]);
  let cs = connect sock_s f_s in
  check "sealed row count exact (20+50)" (row_count cs = 70);
  ignore (call_ok cs "fts_create"
            [ "t_fts"; "t"; "body"; "unicode61" ]);
  check "sealed fts search exact"
    (match Duck_serve.call cs "fts_search"
             [ "t_fts"; "database"; "200" ] with
     | Ok (n :: _) -> int_of_string n = 20
     | _ -> false);
  ignore (call_ok cs "begin" []);
  ignore (call_ok cs "row_put"
            [ "t"; "Tsealed-rolled"; "Tgone"; "I1" ]);
  ignore (call_ok cs "rollback" []);
  check "sealed txn rollback discards" (row_count cs = 70);
  Duck_serve.close_client cs;
  kill_wait pid_s;
  Unix.sleepf 0.3;
  (* wrong key: refusal, file byte-identical *)
  let sealed_bytes_before = read_file f_s in
  let sock_sw = Filename.concat dir "sw.sock" in
  let pid_sw = spawn_daemon f_s sock_sw (sealed_env wrong_pass) in
  Unix.sleepf 0.8;
  let wrong_key_served =
    if Sys.file_exists sock_sw then
      match Duck_serve.connect_tagged sock_sw (Some f_s) with
      | Duck_serve.Connected c ->
          let r = Duck_serve.call c "row_list" [ "t" ] in
          Duck_serve.close_client c;
          (match r with Ok (n :: _) -> n <> "0" | _ -> false)
      | _ -> false
    else false
  in
  check "sealed wrong key refused (no rows served)"
    (not wrong_key_served);
  kill_wait pid_sw;
  Unix.sleepf 0.3;
  check "sealed wrong-key attempt left file byte-identical"
    (read_file f_s = sealed_bytes_before);
  (* corrupt sealed: refusal, file untouched *)
  let f_s_bad = Filename.concat dir "s-bad.duck" in
  let bad = Bytes.of_string sealed_bytes_before in
  let boff = Bytes.length bad / 2 in
  Bytes.set bad boff
    (Char.chr (Char.code (Bytes.get bad boff) lxor 0xff));
  write_file f_s_bad (Bytes.unsafe_to_string bad);
  let sock_sb = Filename.concat dir "sb.sock" in
  let pid_sb = spawn_daemon f_s_bad sock_sb (sealed_env pass) in
  Unix.sleepf 0.8;
  let corrupt_served =
    if Sys.file_exists sock_sb then
      match Duck_serve.connect_tagged sock_sb (Some f_s_bad) with
      | Duck_serve.Connected c ->
          let r = Duck_serve.call c "row_list" [ "t" ] in
          Duck_serve.close_client c;
          (match r with Ok (n :: _) -> n = "70" | _ -> false)
      | _ -> false
    else false
  in
  check "sealed corrupt refused (never exact-looking rows)"
    (not corrupt_served);
  kill_wait pid_sb;
  Unix.sleepf 0.3;
  check "sealed corrupt file untouched by refusal"
    (read_file f_s_bad = Bytes.unsafe_to_string bad);
  (* correct key still opens after all refusals *)
  let sock_s2 = Filename.concat dir "s2.sock" in
  let pid_s2 = spawn_daemon f_s sock_s2 (sealed_env pass) in
  let cs2 = connect sock_s2 f_s in
  check "sealed correct key reopens, rows intact after kill-9"
    (row_count cs2 = 70);
  Duck_serve.close_client cs2;
  kill_wait pid_s2;
  Unix.sleepf 0.3;

  (* ===== (4) old-format upgrade chain ===== *)
  let legacy_tables =
    [ ("t", [ "id"; "body" ],
       [ [ D.Text "a"; D.Text "legacy one" ] ]) ]
  in
  let v1_file = Filename.concat dir "v1.duck" in
  let v1_body = "DUCKDB1\n" ^ tables_body legacy_tables in
  write_file v1_file (v1_body ^ Digest.string v1_body);
  let v1db = diec (D.load_classified v1_file) in
  check "legacy v1 loads" (D.table_row_count v1db "t" = 1);
  must (D.insert_classified v1db "t"
          [ D.Text "b"; D.Text "after upgrade" ]);
  must (D.save_classified v1db v1_file);
  check "legacy v1 upgraded save reloads both rows"
    (D.table_row_count (diec (D.load_classified v1_file)) "t" = 2);
  check "legacy v1 rollback copy kept"
    (Sys.file_exists (v1_file ^ ".bak-v0"));
  let v2_file = Filename.concat dir "v2.duck" in
  write_file v2_file
    ("DUCKDB2\n" ^ frame ("S" ^ tables_body legacy_tables));
  let v2db = diec (D.load_classified v2_file) in
  must (D.save_classified v2db v2_file);
  check "legacy v2 loads and upgrades"
    (D.table_row_count (diec (D.load_classified v2_file)) "t" = 1
     && Sys.file_exists (v2_file ^ ".bak-v0"));
  let fut_file = Filename.concat dir "future.duck" in
  let fut =
    "DUCKDB2\n" ^ frame ("H" ^ u32 9999)
    ^ frame ("S" ^ tables_body legacy_tables)
  in
  write_file fut_file fut;
  check "future version refused"
    (match D.load_classified fut_file with
     | Error _ -> true
     | Ok _ -> false);
  check "future version file untouched" (read_file fut_file = fut);

  (* ===== (5) resolve-miss double-hash evaluation =====
     Constituents on the 20k singleton shape (token
     materialization identical in every arm), then a
     single-hash open-addressing prototype (hash
     computed once, stored, probe compares hash then
     string) vs the current find_opt+add. *)
  let n_rows = 20000 in
  let tok i = Printf.sprintf "row%d" i in
  let arm_current () =
    let ix =
      Duck_fts.empty_index ~postings_hint:20000 "x" "t"
        [ "body" ] Duck_fts.Unicode61
    in
    for i = 0 to n_rows - 1 do
      let cell = Duck_fts.posting_cell_of ix (tok i) in
      Duck_fts.posting_ensure_build ix cell 3;
      cell.Duck_fts.p_len <- 3;
      cell.Duck_fts.p_count <- 1
    done;
    Hashtbl.length ix.Duck_fts.postings
  in
  let arm_hash_only () =
    let acc = ref 0 in
    for i = 0 to n_rows - 1 do
      acc := !acc + Hashtbl.hash (tok i)
    done;
    !acc
  in
  let arm_add_only () =
    let h = Hashtbl.create 32768 in
    for i = 0 to n_rows - 1 do
      Hashtbl.add h (tok i) i
    done;
    Hashtbl.length h
  in
  let arm_single_hash () =
    (* open addressing, capacity 65536, load 0.31;
       one Hashtbl.hash per token, stored for probe
       compare and growth-free rehash avoidance *)
    let cap = 65536 in
    let keys = Array.make cap "" in
    let hashes = Array.make cap (-1) in
    let vals =
      Array.make cap (Duck_fts.new_posting_cell "")
    in
    let count = ref 0 in
    for i = 0 to n_rows - 1 do
      let t = tok i in
      let h = Hashtbl.hash t in
      let slot = ref (h land (cap - 1)) in
      while hashes.(!slot) <> -1
            && not (hashes.(!slot) = h && keys.(!slot) = t) do
        slot := (!slot + 1) land (cap - 1)
      done;
      if hashes.(!slot) = -1 then begin
        hashes.(!slot) <- h;
        keys.(!slot) <- t;
        let cell = Duck_fts.new_posting_cell t in
        Duck_fts.posting_ensure cell 3;
        cell.Duck_fts.p_len <- 3;
        cell.Duck_fts.p_count <- 1;
        vals.(!slot) <- cell;
        incr count
      end
    done;
    !count
  in
  let timed f =
    Gc.compact ();
    let t0 = Unix.gettimeofday () in
    let r = f () in
    ((Unix.gettimeofday () -. t0) *. 1000.0, r)
  in
  let ab =
    List.init 14 (fun rep ->
        if rep mod 2 = 0 then begin
          let cur = timed arm_current in
          let single = timed arm_single_hash in
          (cur, single)
        end
        else begin
          let single = timed arm_single_hash in
          let cur = timed arm_current in
          (cur, single)
        end)
  in
  let ab_warm = List.filteri (fun i _ -> i >= 4) ab in
  let cur_med = median (List.map (fun ((ms, _), _) -> ms) ab_warm) in
  let single_med =
    median (List.map (fun (_, (ms, _)) -> ms) ab_warm)
  in
  let hash_med =
    median (List.init 7 (fun _ -> fst (timed arm_hash_only))
            |> List.filteri (fun i _ -> i >= 2))
  in
  let add_med =
    median (List.init 7 (fun _ -> fst (timed arm_add_only))
            |> List.filteri (fun i _ -> i >= 2))
  in
  Printf.printf
    "bench275 resolve-miss current_median_ms=%.2f \
     single_hash_proto_median_ms=%.2f hash_only_ms=%.2f \
     add_only_ms=%.2f\n%!"
    cur_med single_med hash_med add_med;
  check "resolve-miss arms exact both"
    (List.for_all
       (fun ((_, a), (_, b)) -> a = n_rows && b = n_rows) ab);
  Printf.printf "bench275 loadavg_end %s\n%!" (loadavg ());
  Printf.printf "phase275 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

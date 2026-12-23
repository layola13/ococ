(* Standalone test for the Kv duck backend wiring (phase 3).

   Build (see test/sqlite_store_stub.ml for why a stub):
     mkdir -p .tmp-build
     cp test/sqlite_store_stub.ml .tmp-build/sqlite_store.ml
     ocamlopt -I .tmp-build -I lib -I +unix -I +threads \
       unix.cmxa threads.cmxa lib/json.ml \
       lib/duck_db.ml .tmp-build/sqlite_store.ml \
       lib/duck_backend.ml lib/kv.ml \
       test/test_duck_kv.ml -o .tmp-build/test_duck_kv
   Run: .tmp-build/test_duck_kv

   Covers: default duck path (phase 26, stub), --db argument
   extraction, duck get/set/remove/scan paging, Leader_lease,
   persistence across processes (re-exec self in verify mode),
   corrupt duck file left untouched, over-bound value dropped. *)

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let tmpdir =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      ("duck_kv_test_" ^ string_of_int (Unix.getpid ()))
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

(* verify mode: fresh process, --db duck, read one key *)
let verify_mode db_path key =
  Kv.set_backend (Some Kv.Duck);
  let db = Sqlite_store.make db_path in
  match Kv.get db key with
  | Some value ->
      Printf.printf "%s\n" (Json.to_string value);
      0
  | None -> 3

let () =
  match Array.to_list Sys.argv with
  | [ _; "verify"; db_path; key ] -> exit (verify_mode db_path key)
  | _ -> ()

let () =
  Unix.putenv "OPENCODE_KV_BACKEND" "";
  Kv.set_backend None;

  (* --- --db argument extraction --- *)
  check "extract none"
    (Kv.extract_db_arg [ "serve"; "--port"; "1" ]
     = Ok ([ "serve"; "--port"; "1" ], None));
  check "extract leading"
    (Kv.extract_db_arg [ "--db"; "duck"; "serve" ]
     = Ok ([ "serve" ], Some Kv.Duck));
  check "extract trailing eq"
    (Kv.extract_db_arg [ "serve"; "--db=duck" ]
     = Ok ([ "serve" ], Some Kv.Duck));
  check "extract sqlite"
    (Kv.extract_db_arg [ "--db"; "sqlite"; "serve" ]
     = Ok ([ "serve" ], Some Kv.Sqlite));
  check "extract last wins"
    (Kv.extract_db_arg [ "--db"; "duck"; "--db"; "sqlite"; "serve" ]
     = Ok ([ "serve" ], Some Kv.Sqlite));
  check "extract stops at --"
    (Kv.extract_db_arg [ "run"; "--"; "--db"; "duck" ]
     = Ok ([ "run"; "--"; "--db"; "duck" ], None));
  check "extract invalid"
    (match Kv.extract_db_arg [ "--db"; "bogus" ] with
     | Error _ -> true
     | Ok _ -> false);
  check "extract missing value"
    (match Kv.extract_db_arg [ "serve"; "--db" ] with
     | Error _ -> true
     | Ok _ -> false);

  (* --- default backend (phase 26): duck path, duck file --- *)
  let db_path = Filename.concat tmpdir "opencode.db" in
  let db = Sqlite_store.make db_path in
  Kv.set db "wellknown:sources" (Json.Object [ ("a", Json.Number "1") ]);
  check "default get"
    (Kv.get db "wellknown:sources"
     = Some (Json.Object [ ("a", Json.Number "1") ]));
  Kv.remove db "wellknown:sources";
  check "default remove" (Kv.get db "wellknown:sources" = None);
  check "default duck file created"
    (Sys.file_exists (db_path ^ ".duck"));

  (* --- duck backend via --db duck --- *)
  Kv.set_backend (Some Kv.Duck);
  Kv.set db "push:settings" (Json.Object [ ("on", Json.Bool true) ]);
  Kv.set db "push:device:1" (Json.String "phone");
  Kv.set db "push:device:2" (Json.String "tablet");
  Kv.set db "push:device:3" (Json.String "watch");
  check "duck get"
    (Kv.get db "push:settings"
     = Some (Json.Object [ ("on", Json.Bool true) ]));
  check "duck miss" (Kv.get db "nope" = None);
  check "duck file created" (Sys.file_exists (db_path ^ ".duck"));
  check "duck not in sqlite stub"
    (not (Hashtbl.mem db.Sqlite_store.table "push:settings"));

  (* scan paging *)
  let page1 = Kv.scan db ~prefix:"push:device:" ~limit:2. () in
  check "scan page1"
    (List.map (fun (e : Kv.entry) -> e.key) page1.entries
     = [ "push:device:1"; "push:device:2" ]
     && page1.next = Some "push:device:2");
  let page2 =
    Kv.scan db ~prefix:"push:device:" ?after:page1.next ~limit:2. ()
  in
  check "scan page2"
    (List.map (fun (e : Kv.entry) -> e.key) page2.entries
     = [ "push:device:3" ]
     && page2.next = None);
  check "scan_all"
    (List.length (Kv.scan_all db "push:") = 4);

  (* replace + remove *)
  Kv.set db "push:device:1" (Json.String "phone2");
  check "duck replace" (Kv.get db "push:device:1" = Some (Json.String "phone2"));
  Kv.remove db "push:device:3";
  check "duck remove" (Kv.get db "push:device:3" = None);

  (* over-bound value dropped, old row kept *)
  Kv.set db "big" (Json.String "small");
  Kv.set db "big" (Json.String (String.make (16 * 1024 * 1024 + 1) 'x'));
  check "over-bound dropped"
    (Kv.get db "big" = Some (Json.String "small"));

  (* leader lease *)
  let a = Kv.Leader_lease.make db ~key:"automation:leader" ~owner:"a" ~ttl:60_000 in
  let b = Kv.Leader_lease.make db ~key:"automation:leader" ~owner:"b" ~ttl:60_000 in
  check "lease a claim" (Kv.Leader_lease.claim a 1_000);
  check "lease a reclaim" (Kv.Leader_lease.claim a 2_000);
  check "lease b blocked" (not (Kv.Leader_lease.claim b 2_000));
  check "lease b after expiry" (Kv.Leader_lease.claim b 100_000);
  Kv.Leader_lease.release a;
  check "lease release by non-owner keeps"
    (not (Kv.Leader_lease.claim a 100_001));
  Kv.Leader_lease.release b;
  check "lease claim after release" (Kv.Leader_lease.claim a 100_002);

  (* persistence across processes *)
  let cmd =
    Printf.sprintf "%s verify %s %s"
      (Filename.quote Sys.argv.(0))
      (Filename.quote db_path)
      (Filename.quote "push:device:1")
  in
  let ic = Unix.open_process_in cmd in
  let out =
    Fun.protect
      ~finally:(fun () -> ignore (Unix.close_process_in ic))
      (fun () -> In_channel.input_all ic)
  in
  check "persist across processes" (String.trim out = "\"phone2\"");

  (* invalid JSON in duck file: miss / on_invalid *)
  let db2_path = Filename.concat tmpdir "other.db" in
  (match Duck_db.open_file (db2_path ^ ".duck") with
   | Ok duck ->
       ignore (Duck_db.kv_set duck ~now_ms:1L "bad" "not json{");
       ignore (Duck_db.save duck (db2_path ^ ".duck"))
   | Error _ -> check "seed invalid json" false);
  let db2 = Sqlite_store.make db2_path in
  check "invalid json miss" (Kv.get db2 "bad" = None);
  check "invalid json on_invalid"
    (Kv.get db2 ~on_invalid:(Json.Bool false) "bad"
     = Some (Json.Bool false));

  (* corrupt duck file: untouched, reads miss, writes dropped *)
  let db3_path = Filename.concat tmpdir "corrupt.db" in
  write_file (db3_path ^ ".duck") "garbage-not-a-duck-file";
  let db3 = Sqlite_store.make db3_path in
  check "corrupt get miss" (Kv.get db3 "x" = None);
  Kv.set db3 "x" (Json.Number "1");
  check "corrupt set dropped" (Kv.get db3 "x" = None);
  check "corrupt file untouched"
    (read_file (db3_path ^ ".duck") = "garbage-not-a-duck-file");

  (* --db sqlite forces sqlite even after duck use *)
  Kv.set_backend (Some Kv.Sqlite);
  check "sqlite forced miss for duck key" (Kv.get db "push:settings" = None);
  Kv.set db "push:settings" (Json.Bool false);
  check "sqlite forced set"
    (Kv.get db "push:settings" = Some (Json.Bool false));

  (* memory store on duck *)
  Kv.set_backend (Some Kv.Duck);
  let mem = Sqlite_store.make ":memory:" in
  Kv.set mem "k" (Json.Number "42");
  check "duck memory" (Kv.get mem "k" = Some (Json.Number "42"));

  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Phase 182: ococ thin-client kv family over the daemon.
   OPENCODE_DUCK_DAEMON=<socket> routes Kv get/set/
   set_many/remove/remove_many/scan and Leader_lease
   through the phase-178 frame protocol; unset (or
   empty) keeps the embedded path.  A set-but-unreachable
   daemon is an explicit stderr error with the embedded
   shapes kept (get miss / write dropped) and NO silent
   fallback to the embedded file.  Classified errors
   pass through from the daemon.  Synthetic data only. *)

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

let tmpdir () =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck182-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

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

let start_server db sock max_clients =
  let result = ref None in
  let _thread =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path:db ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients ()
             with exn ->
               Error
                 (Duck_db.classified Duck_db.Other_error
                    (Printexc.to_string exn))))
      ()
  in
  ignore (wait_for (fun () -> Sys.file_exists sock));
  result

let raw_call sock op args =
  let client = Duck_serve.connect sock in
  ignore (Duck_serve.call client "hello" [ "1" ]);
  let r = Duck_serve.call client op args in
  (try ignore (Duck_serve.call client "close" [])
   with Unix.Unix_error _ -> ());
  (try Duck_serve.close_client client with Unix.Unix_error _ -> ());
  r

let () =
  let dir = tmpdir () in
  let store_path = Filename.concat dir "opencode.db" in
  let duck_path = store_path ^ ".duck" in
  let sock = Filename.concat dir "duck.sock" in
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store"
  in
  (* default: embedded *)
  (* phase192: embedded sections pin [off] explicitly;
     unset/empty is now the auto daemon default *)
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Kv.set db "pre" (Json.String "embedded");
  check "default embedded set/get"
    (Kv.get db "pre" = Some (Json.String "embedded"));
  check "daemon_socket empty env is unset"
    (Kv.daemon_socket () = None);
  (* daemon up, route kv family through it *)
  let _srv = start_server duck_path sock max_int in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock;
  check "daemon_socket reads env" (Kv.daemon_socket () = Some sock);
  Kv.set db "via" (Json.String "daemon");
  check "daemon set/get"
    (Kv.get db "via" = Some (Json.String "daemon"));
  check "daemon write visible to raw client"
    (raw_call sock "kv_get" [ "via" ] = Ok [ "1"; "\"daemon\"" ]);
  check "embedded-era key visible via daemon"
    (Kv.get db "pre" = Some (Json.String "embedded"));
  Kv.set_many db
    [ ("b1", Json.Number "1"); ("b2", Json.Number "2") ];
  check "daemon set_many"
    (Kv.get db "b1" = Some (Json.Number "1")
    && Kv.get db "b2" = Some (Json.Number "2"));
  (* batch atomicity: one over-bound value drops whole batch *)
  let big = Json.String (String.make (16 * 1024 * 1024 + 1) 'x') in
  Kv.set_many db [ ("b3", Json.Number "3"); ("big", big) ];
  check "daemon set_many atomic on classified error"
    (Kv.get db "b3" = None && Kv.get db "big" = None);
  Kv.set db "big" big;
  check "daemon classified error drops single set"
    (Kv.get db "big" = None);
  Kv.remove db "b1";
  check "daemon remove" (Kv.get db "b1" = None);
  Kv.remove_many db [ "b2"; "missing" ];
  check "daemon remove_many" (Kv.get db "b2" = None);
  Kv.set_many db
    [ ("p/a", Json.Number "1"); ("p/b", Json.Number "2");
      ("q/c", Json.Number "3") ];
  let page = Kv.scan db ~prefix:"p/" () in
  check "daemon scan prefix"
    (List.map (fun (e : Kv.entry) -> e.key) page.entries
     = [ "p/a"; "p/b" ]
    && page.next = None);
  (* invalid JSON in store is a miss / on_invalid, as embedded *)
  ignore (raw_call sock "kv_set" [ "bad"; "not json" ]);
  check "daemon get invalid json miss" (Kv.get db "bad" = None);
  check "daemon get invalid json on_invalid"
    (Kv.get db ~on_invalid:(Json.String "fallback") "bad"
     = Some (Json.String "fallback"));
  (* lease through daemon ops *)
  let lease_a =
    Kv.Leader_lease.make db ~key:"lease1" ~owner:"a" ~ttl:10000
  in
  let lease_b =
    Kv.Leader_lease.make db ~key:"lease1" ~owner:"b" ~ttl:10000
  in
  check "daemon lease claim" (Kv.Leader_lease.claim lease_a 1000);
  check "daemon lease rival refused"
    (not (Kv.Leader_lease.claim lease_b 1000));
  check "daemon lease renew same owner"
    (Kv.Leader_lease.claim lease_a 2000);
  Kv.Leader_lease.release lease_b;
  check "daemon lease release by non-owner no-op"
    (not (Kv.Leader_lease.claim lease_b 3000));
  Kv.Leader_lease.release lease_a;
  check "daemon lease claim after release"
    (Kv.Leader_lease.claim lease_b 3000);
  (* concurrent Kv writers share the cached connection safely *)
  let threads =
    List.init 8 (fun i ->
        Thread.create
          (fun () ->
            for j = 0 to 24 do
              Kv.set db
                (Printf.sprintf "t%d/%d" i j)
                (Json.Number (string_of_int j))
            done)
          ())
  in
  List.iter Thread.join threads;
  check "daemon concurrent sets all land"
    (List.for_all
       (fun i ->
         Kv.get db (Printf.sprintf "t%d/24" i)
         = Some (Json.Number "24"))
       (List.init 8 Fun.id));
  (* unreachable daemon: explicit error, no silent fallback.
     The embedded file HAS "via"; a fallback would find it. *)
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "unreachable daemon get is miss, no fallback"
    (Kv.get db "via" = None);
  Kv.set db "ghost" (Json.String "x");
  Kv.set_many db [ ("ghost2", Json.String "y") ];
  Kv.remove db "via";
  check "unreachable daemon lease claim refused"
    (not (Kv.Leader_lease.claim lease_a 4000));
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "unreachable writes never reached embedded file"
    (Kv.get db "ghost" = None && Kv.get db "ghost2" = None);
  check "unreachable remove did not delete embedded row"
    (Kv.get db "via" = Some (Json.String "daemon"));
  (* reconnect after daemon restart on a fresh socket/db *)
  let store2_path = Filename.concat dir "two.db" in
  let duck2_path = store2_path ^ ".duck" in
  let sock2 = Filename.concat dir "duck2.sock" in
  let db2 =
    match Sqlite_store.open_store store2_path with
    | Ok db -> db
    | Error _ -> failwith "open_store2"
  in
  let _srv2 = start_server duck2_path sock2 1 in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock2;
  Kv.set db2 "k" (Json.String "first");
  check "second daemon set/get"
    (Kv.get db2 "k" = Some (Json.String "first"));
  Kv.daemon_disconnect ();
  check "first daemon exits after its one client"
    (wait_for (fun () -> not (Sys.file_exists sock2)));
  let _srv3 = start_server duck2_path sock2 max_int in
  check "reconnect to restarted daemon"
    (Kv.get db2 "k" = Some (Json.String "first"));
  Kv.daemon_disconnect ();
  (* a daemon serving a DIFFERENT duck file is refused:
     writing kv into the wrong database silently would be
     worse than failing *)
  let wrong_sock = Filename.concat dir "wrong.sock" in
  let _srv4 =
    start_server (Filename.concat dir "wrong.duck") wrong_sock
      max_int
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" wrong_sock;
  check "wrong-db daemon get refused" (Kv.get db "via" = None);
  Kv.set db "wrong" (Json.String "x");
  check "wrong-db daemon set never landed"
    (raw_call wrong_sock "kv_get" [ "wrong" ] = Ok [ "0" ]);
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after wrong-db refusal"
    (Kv.get db "via" = Some (Json.String "daemon"));
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

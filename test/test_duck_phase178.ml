(* Phase 178: duck daemon serve wiring.  [ococ duck
   serve <db> <socket>] speaks the standalone-daemon
   frame protocol (4-byte big-endian length prefix,
   length-prefixed fields, hello version handshake with
   no downgrade, classified six-kind error passthrough,
   batch frame = atomic multi-op with one save before
   ack, busy_timeout / "database is locked" when a
   second serve targets the same file).  Synthetic
   data only; server runs in a thread on a unix socket
   in a temp dir. *)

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
      (Printf.sprintf "duck178-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let wait_socket path =
  let rec go n =
    if Sys.file_exists path then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let kind_of = function
  | Ok _ -> "ok"
  | Error (e : Duck_db.classified_error) ->
      Duck_db.error_kind_to_string e.kind

let () =
  let dir = tmpdir () in
  let db = Filename.concat dir "serve.duck" in
  let sock = Filename.concat dir "serve.sock" in
  let sock2 = Filename.concat dir "serve2.sock" in
  (* server: two client sessions then return *)
  let server_result = ref None in
  let server =
    Thread.create
      (fun () ->
        server_result :=
          Some
            (Duck_serve.serve ~db_path:db ~socket_path:sock
               ~busy_timeout_ms:0 ~max_clients:2 ()))
      ()
  in
  check "serve socket appears" (wait_socket sock);
  (* busy: second serve on same db, short timeout *)
  let busy =
    Duck_serve.serve ~db_path:db ~socket_path:sock2
      ~busy_timeout_ms:120 ~max_clients:1 ()
  in
  check "second serve busy kind lock-timeout"
    (kind_of busy = "lock-timeout");
  check "second serve busy message database is locked"
    (match busy with
     | Error e -> e.Duck_db.message = "database is locked"
     | Ok () -> false);
  (* session 1 *)
  let c = Duck_serve.connect sock in
  let call op args = Duck_serve.call c op args in
  check "op before hello refused unsupported"
    (kind_of (call "ping" []) = "unsupported");
  check "hello wrong version refused unsupported"
    (kind_of (call "hello" [ "99" ]) = "unsupported");
  check "hello ok"
    (call "hello" [ "1" ] = Ok [ "duck-daemon/1"; "proto=1" ]);
  check "ping" (call "ping" [] = Ok [ "pong" ]);
  check "kv_get missing" (call "kv_get" [ "k1" ] = Ok [ "0" ]);
  check "kv_set" (call "kv_set" [ "k1"; "v1"; "1000" ] = Ok []);
  check "kv_get hit" (call "kv_get" [ "k1" ] = Ok [ "1"; "v1" ]);
  check "kv_set binary-safe value"
    (call "kv_set" [ "k2"; "a\000b\nc"; "1001" ] = Ok []
    && call "kv_get" [ "k2" ] = Ok [ "1"; "a\000b\nc" ]);
  check "kv_delete" (call "kv_delete" [ "k1" ] = Ok [ "1" ]
                     && call "kv_get" [ "k1" ] = Ok [ "0" ]);
  check "create_table"
    (call "create_table" [ "t"; "id"; "name"; "n" ] = Ok []);
  check "create_table duplicate kind other"
    (kind_of (call "create_table" [ "t"; "id" ]) = "other");
  check "row_put typed cells"
    (call "row_put" [ "t"; "I1"; "Talpha"; "N" ] = Ok []
    && call "row_put" [ "t"; "I2"; "Tbeta"; "I42" ] = Ok []);
  check "row_list"
    (call "row_list" [ "t" ]
     = Ok [ "2"; "3"; "I1"; "Talpha"; "N"; "I2"; "Tbeta"; "I42" ]);
  check "row_list missing table kind other"
    (kind_of (call "row_list" [ "nope" ]) = "other");
  check "row_put bad cell kind other"
    (kind_of (call "row_put" [ "t"; "X9"; "Tx"; "N" ]) = "other");
  (* batch: atomic success, one ack with per-op results *)
  check "batch ok"
    (call "batch"
       [ "3"; "kv_set"; "3"; "bk"; "bv"; "1002"; "row_put"; "4";
         "t"; "I3"; "Tgamma"; "I7"; "kv_get"; "1"; "bk" ]
     = Ok [ "3"; "0"; "0"; "2"; "1"; "bv" ]);
  (* batch: failure rolls the whole frame back *)
  check "batch failing subop kind other"
    (kind_of
       (call "batch"
          [ "2"; "kv_set"; "3"; "bk2"; "bv2"; "1003"; "row_put";
            "4"; "missing"; "I1"; "Tx"; "N" ])
     = "other");
  check "batch rollback kv not visible"
    (call "kv_get" [ "bk2" ] = Ok [ "0" ]);
  check "batch nested refused"
    (kind_of (call "batch" [ "1"; "batch"; "1"; "0" ]) = "other");
  check "unknown op kind other"
    (kind_of (call "frobnicate" []) = "other");
  check "stats lists tables"
    (match call "stats" [] with
     | Ok fields -> List.mem "t" fields && List.mem "kv" fields
     | Error _ -> false);
  check "close ack" (call "close" [] = Ok []);
  Duck_serve.close_client c;
  (* session 2: persistence across clients *)
  let c2 = Duck_serve.connect sock in
  let call2 op args = Duck_serve.call c2 op args in
  check "hello session2"
    (call2 "hello" [ "1" ] = Ok [ "duck-daemon/1"; "proto=1" ]);
  check "kv persisted across sessions"
    (call2 "kv_get" [ "bk" ] = Ok [ "1"; "bv" ]);
  check "rows persisted across sessions"
    (match call2 "row_list" [ "t" ] with
     | Ok ("3" :: _) -> true
     | _ -> false);
  check "close session2" (call2 "close" [] = Ok []);
  Duck_serve.close_client c2;
  Thread.join server;
  check "server returns ok after max_clients"
    (!server_result = Some (Ok ()));
  check "socket file cleaned up" (not (Sys.file_exists sock));
  (* on-disk file is a real duck db readable directly *)
  (match Duck_db.load_classified db with
   | Ok loaded ->
       check "db file readable via Duck_db"
         (Duck_db.kv_get loaded "bk" = Some "bv")
   | Error _ -> check "db file readable via Duck_db" false);
  (* corrupt db: startup classified passthrough *)
  let bad = Filename.concat dir "bad.duck" in
  let oc = open_out_bin bad in
  output_string oc "not a duck file at all";
  close_out oc;
  let corrupt =
    Duck_serve.serve ~db_path:bad
      ~socket_path:(Filename.concat dir "bad.sock")
      ~busy_timeout_ms:0 ~max_clients:1 ()
  in
  check "corrupt db startup kind corrupt"
    (kind_of corrupt = "corrupt");
  (* CLI surface *)
  check "cli help mentions serve"
    (let h = Duck_cli.help in
     let rec go i =
       i + 5 <= String.length h
       && (String.sub h i 5 = "serve" || go (i + 1))
     in
     go 0);
  check "cli serve wrong args exits 1"
    (Duck_cli.run [ "serve" ] = 1);
  Printf.printf "phase178 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

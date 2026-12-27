(* Phase 181: daemon transactions + idempotency keys.
   begin/commit/rollback frame ops (savepoint semantics:
   nested savepoint/rollback_to/release, disconnect with
   an open transaction rolls back, other clients never
   see uncommitted writes) and idem <key> <write-op|batch>
   frames whose dedup record is saved atomically with the
   write, so a crash-after-save-before-ack replay returns
   the stored response without re-applying.  Synthetic
   data only. *)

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
      (Printf.sprintf "duck181-%d" (Unix.getpid ()))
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

let payload_of = function Ok p -> p | Error _ -> [ "<err>" ]

let start_server db sock max_clients =
  let result = ref None in
  let thread =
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
  ignore (wait_socket sock);
  (thread, result)

let disk_kv db key =
  match Duck_db.load_classified db with
  | Ok disk -> (
      match Duck_db.kv_get_classified disk key with
      | Ok v -> v
      | Error _ -> Some "<err>")
  | Error _ -> Some "<err>"

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  let dir = tmpdir () in
  let db = Filename.concat dir "txn.duck" in
  let sock = Filename.concat dir "txn.sock" in
  let _server, _result = start_server db sock 64 in
  let c = Duck_serve.connect sock in
  let call op args = Duck_serve.call c op args in
  check "hello" (kind_of (call "hello" [ "1" ]) = "ok");
  ignore (call "kv_set" [ "base"; "0" ]);

  (* ---- commit path + isolation ---- *)
  check "commit without txn refused"
    (kind_of (call "commit" []) = "other");
  check "rollback without txn refused"
    (kind_of (call "rollback" []) = "other");
  check "begin" (kind_of (call "begin" []) = "ok");
  check "nested begin refused"
    (kind_of (call "begin" []) = "other");
  ignore (call "kv_set" [ "t1"; "v1" ]);
  check "read your writes in txn"
    (payload_of (call "kv_get" [ "t1" ]) = [ "1"; "v1" ]);
  check "uncommitted not on disk" (disk_kv db "t1" = None);
  (* second client: ping flows; phase 254 snapshot
     reads answer from the last acked generation
     during a foreign txn (pre-txn state, no block),
     then see the commit *)
  let c2 = Duck_serve.connect sock in
  ignore (Duck_serve.call c2 "hello" [ "1" ]);
  check "ping during foreign txn"
    (payload_of (Duck_serve.call c2 "ping" []) = [ "pong" ]);
  let reader_done = ref false in
  let reader_value = ref [] in
  let reader =
    Thread.create
      (fun () ->
        reader_value :=
          payload_of (Duck_serve.call c2 "kv_get" [ "t1" ]);
        reader_done := true)
      ()
  in
  Thread.join reader;
  check "foreign snapshot read unblocked pre-txn"
    (!reader_done && !reader_value = [ "0" ]);
  check "commit" (kind_of (call "commit" []) = "ok");
  check "foreign read sees committed"
    (payload_of (Duck_serve.call c2 "kv_get" [ "t1" ])
     = [ "1"; "v1" ]);
  check "committed on disk" (disk_kv db "t1" = Some "v1");
  ignore (Duck_serve.call c2 "close" []);
  Duck_serve.close_client c2;

  (* ---- rollback path ---- *)
  ignore (call "begin" [ "immediate" ]);
  ignore (call "kv_set" [ "t2"; "v2" ]);
  ignore (call "kv_set" [ "base"; "changed" ]);
  check "rollback" (kind_of (call "rollback" []) = "ok");
  check "rolled back write absent"
    (payload_of (call "kv_get" [ "t2" ]) = [ "0" ]);
  check "rolled back overwrite restored"
    (payload_of (call "kv_get" [ "base" ]) = [ "1"; "0" ]);
  check "bad begin mode refused"
    (kind_of (call "begin" [ "sideways" ]) = "other");

  (* ---- nested savepoints ---- *)
  ignore (call "begin" [ "exclusive" ]);
  ignore (call "kv_set" [ "s"; "1" ]);
  check "savepoint" (kind_of (call "savepoint" [ "sp1" ]) = "ok");
  ignore (call "kv_set" [ "s"; "2" ]);
  check "rollback_to" (kind_of (call "rollback_to" [ "sp1" ]) = "ok");
  check "rollback_to restores"
    (payload_of (call "kv_get" [ "s" ]) = [ "1"; "1" ]);
  ignore (call "kv_set" [ "s"; "3" ]);
  check "rollback_to repeatable"
    (kind_of (call "rollback_to" [ "SP1" ]) = "ok"
     && payload_of (call "kv_get" [ "s" ]) = [ "1"; "1" ]);
  ignore (call "kv_set" [ "s"; "4" ]);
  check "release" (kind_of (call "release" [ "sp1" ]) = "ok");
  check "rollback_to released refused"
    (kind_of (call "rollback_to" [ "sp1" ]) = "other");
  check "commit after release" (kind_of (call "commit" []) = "ok");
  check "savepoint work committed"
    (payload_of (call "kv_get" [ "s" ]) = [ "1"; "4" ]);
  (* savepoint outside txn auto-begins; releasing the
     outermost commits and persists *)
  ignore (call "savepoint" [ "solo" ]);
  ignore (call "kv_set" [ "solo_k"; "v" ]);
  check "solo savepoint not on disk yet"
    (disk_kv db "solo_k" = None);
  check "release outermost" (kind_of (call "release" [ "solo" ]) = "ok");
  check "release outermost persisted"
    (disk_kv db "solo_k" = Some "v");

  (* ---- batch inside txn: failure rolls back batch only ---- *)
  ignore (call "create_table" [ "items"; "id"; "body" ]);
  let batch ops =
    let fields =
      string_of_int (List.length ops)
      :: List.concat_map
           (fun (op, args) ->
             op :: string_of_int (List.length args) :: args)
           ops
    in
    call "batch" fields
  in
  ignore (call "begin" []);
  ignore (call "kv_set" [ "pre_batch"; "kept" ]);
  check "failing batch in txn"
    (kind_of
       (batch
          [ ("row_put", [ "items"; "Ti1"; "Tx" ]);
            ("row_put", [ "no_such"; "Ti2"; "Ty" ]) ])
     = "other");
  check "batch row rolled back"
    (match call "row_list" [ "items" ] with
     | Ok ("0" :: _) -> true
     | _ -> false);
  check "txn still alive after batch failure"
    (payload_of (call "kv_get" [ "pre_batch" ]) = [ "1"; "kept" ]);
  check "commit after batch failure"
    (kind_of (call "commit" []) = "ok");
  check "pre-batch write committed"
    (disk_kv db "pre_batch" = Some "kept");

  (* ---- disconnect with open txn rolls back ---- *)
  let c3 = Duck_serve.connect sock in
  ignore (Duck_serve.call c3 "hello" [ "1" ]);
  ignore (Duck_serve.call c3 "begin" []);
  ignore (Duck_serve.call c3 "kv_set" [ "ghost"; "boo" ]);
  Duck_serve.close_client c3;
  Unix.sleepf 0.2;
  check "disconnect rolls back"
    (payload_of (call "kv_get" [ "ghost" ]) = [ "0" ]);
  check "lock released after disconnect"
    (kind_of (call "kv_set" [ "after_ghost"; "1" ]) = "ok");

  (* ---- idempotency keys ---- *)
  let idem key op args = call "idem" (key :: op :: args) in
  check "idem row_put first"
    (kind_of (idem "k1" "row_put" [ "items"; "Ta"; "Tone" ]) = "ok");
  check "idem row_put replay deduped"
    (kind_of (idem "k1" "row_put" [ "items"; "Ta"; "Tone" ]) = "ok"
     && (match call "row_list" [ "items" ] with
         | Ok ("1" :: _) -> true
         | _ -> false));
  check "idem same key different request refused"
    (kind_of (idem "k1" "row_put" [ "items"; "Tb"; "Ttwo" ]) = "other");
  check "idem read op refused"
    (kind_of (idem "k2" "kv_get" [ "base" ]) = "other");
  check "idem claim_append first"
    (payload_of (idem "k3" "claim_append" [ "agg" ]) = [ "0" ]);
  check "idem claim_append replay same seq"
    (payload_of (idem "k3" "claim_append" [ "agg" ]) = [ "0" ]);
  check "claim_append after replay advances once"
    (payload_of (call "claim_append" [ "agg" ]) = [ "1" ]);
  (* idem batch *)
  let idem_batch key ops =
    let fields =
      key :: "batch" :: string_of_int (List.length ops)
      :: List.concat_map
           (fun (op, args) ->
             op :: string_of_int (List.length args) :: args)
           ops
    in
    call "idem" fields
  in
  check "idem batch first"
    (kind_of
       (idem_batch "kb"
          [ ("row_put", [ "items"; "Tc"; "Tthree" ]);
            ("kv_set", [ "bk"; "bv" ]) ])
     = "ok");
  check "idem batch replay deduped"
    (kind_of
       (idem_batch "kb"
          [ ("row_put", [ "items"; "Tc"; "Tthree" ]);
            ("kv_set", [ "bk"; "bv" ]) ])
     = "ok"
     && (match call "row_list" [ "items" ] with
         | Ok ("2" :: _) -> true
         | _ -> false));
  (* idem inside txn: rollback erases the dedup record *)
  ignore (call "begin" []);
  ignore (idem "kt" "kv_set" [ "tk"; "tv" ]);
  ignore (call "rollback" []);
  check "idem in rolled-back txn absent"
    (payload_of (call "kv_get" [ "tk" ]) = [ "0" ]);
  check "idem replay after rollback applies"
    (kind_of (idem "kt" "kv_set" [ "tk"; "tv" ]) = "ok"
     && payload_of (call "kv_get" [ "tk" ]) = [ "1"; "tv" ]);
  ignore (call "close" []);
  Duck_serve.close_client c;

  (* ---- crash replay: record persisted with the write,
     a fresh server on the same file dedups ---- *)
  let db2 = Filename.concat dir "crash.duck" in
  let sock2 = Filename.concat dir "crash.sock" in
  let server1, _ = start_server db2 sock2 1 in
  let cc = Duck_serve.connect sock2 in
  ignore (Duck_serve.call cc "hello" [ "1" ]);
  ignore (Duck_serve.call cc "create_table" [ "log"; "id" ]);
  (* note: create_table + idem are two frames on one
     connection; max_clients counts connections *)
  check "crash-server idem first"
    (kind_of
       (Duck_serve.call cc "idem"
          [ "crash-key"; "row_put"; "log"; "Te1" ])
     = "ok");
  Duck_serve.close_client cc;
  Thread.join server1;
  let server2, _ = start_server db2 sock2 1 in
  let cc2 = Duck_serve.connect sock2 in
  ignore (Duck_serve.call cc2 "hello" [ "1" ]);
  check "replay after restart deduped"
    (kind_of
       (Duck_serve.call cc2 "idem"
          [ "crash-key"; "row_put"; "log"; "Te1" ])
     = "ok"
     && (match Duck_serve.call cc2 "row_list" [ "log" ] with
         | Ok ("1" :: _) -> true
         | _ -> false));
  ignore (Duck_serve.call cc2 "close" []);
  Duck_serve.close_client cc2;
  Thread.join server2;

  Printf.printf "phase181: %d/%d\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

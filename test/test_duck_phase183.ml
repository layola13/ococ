(* Phase 183: ococ thin-client blob + credential/env_secret
   families over the daemon.  OPENCODE_DUCK_DAEMON=<socket>
   routes Blob_family_store, Env_secret_store and the
   Sqlite_store credential family through the frame
   protocol (generic row ops + daemon transactions);
   unset (or empty) keeps the embedded path.  A set-but-
   unreachable or wrong-db daemon is an explicit stderr
   error with the embedded shapes kept and NO silent
   fallback to the embedded file.  Synthetic data only:
   every credential/secret value below is a fake. *)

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
      (Printf.sprintf "duck183-%d" (Unix.getpid ()))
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

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in ic)
    (fun () -> really_input_string ic (in_channel_length ic))

let fake_key k = Credential.Key { key = k; metadata = None }

let env_row id name scope_key project_id value =
  { Duck_domain.es_id = id; es_name = name; es_scope = "global";
    es_scope_key = scope_key; es_project_id = project_id;
    es_value = value; es_created = 100L; es_updated = 100L }

let blob_v2_row id hash =
  { Duck_domain.bv2_id = id; bv2_session_id = None; bv2_hash = hash;
    bv2_mime = "text/plain"; bv2_bytes = 3L; bv2_name = Some "n";
    bv2_width = None; bv2_height = None; bv2_duration_ms = None;
    bv2_metadata = None; bv2_created = 100L; bv2_updated = 100L }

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
  (* default: embedded seed *)
  (* phase192: embedded sections pin [off] explicitly;
     unset/empty is now the auto daemon default *)
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "default embedded credential create"
    (match
       Sqlite_store.credential_create db ~id:"cred_seed"
         ~integration_id:"fake-int" (fake_key "fake-key-seed")
     with
     | Ok e -> e.Credential.active
     | Error _ -> false);
  check "default embedded env_secret set"
    (Env_secret_store.set_preserving db
       (env_row "es_seed" "FAKE_A" "global" None "fake-val-seed")
     = Ok ());
  check "default embedded blob_v2 put"
    (Blob_family_store.blob_v2_put db
       (blob_v2_row "blob_seed" "hashseed")
     = Ok ());
  (* daemon up: all three families route through it *)
  let _srv = start_server duck_path sock max_int in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock;
  check "daemon credential_all sees embedded seed"
    (match Sqlite_store.credential_all db with
     | Ok [ e ] -> e.Credential.id = "cred_seed"
     | _ -> false);
  check "daemon credential create activates"
    (match
       Sqlite_store.credential_create db ~id:"cred_two"
         ~integration_id:"fake-int" (fake_key "fake-key-two")
     with
     | Ok e -> e.Credential.active
     | Error _ -> false);
  check "daemon credential_active is newest"
    (match Sqlite_store.credential_active db "fake-int" with
     | Ok (Some e) -> e.Credential.id = "cred_two"
     | _ -> false);
  check "daemon credential duplicate refused"
    (match
       Sqlite_store.credential_create db ~id:"cred_two"
         ~integration_id:"fake-int" (fake_key "fake-key-dup")
     with
     | Error _ -> true
     | Ok _ -> false);
  check "daemon credential_get/list"
    (match
       ( Sqlite_store.credential_get db "cred_seed",
         Sqlite_store.credential_list db "fake-int" )
     with
     | Ok (Some e), Ok entries ->
         (not e.Credential.active) && List.length entries = 2
     | _ -> false);
  check "daemon credential_update label+value"
    (Sqlite_store.credential_update db "cred_seed"
       ~label:"renamed" ~value:(fake_key "fake-key-rotated") ()
     = Ok true
    &&
    match Sqlite_store.credential_get db "cred_seed" with
    | Ok (Some e) ->
        e.Credential.label = "renamed"
        && e.Credential.value = fake_key "fake-key-rotated"
    | _ -> false);
  check "daemon credential_activate switches back"
    (Sqlite_store.credential_activate db "cred_seed" = Ok true
    &&
    match Sqlite_store.credential_active db "fake-int" with
    | Ok (Some e) -> e.Credential.id = "cred_seed"
    | _ -> false);
  check "daemon credential_remove active promotes newest left"
    (Sqlite_store.credential_remove db "cred_seed" = Ok true
    &&
    match Sqlite_store.credential_active db "fake-int" with
    | Ok (Some e) -> e.Credential.id = "cred_two"
    | _ -> false);
  check "daemon credential_remove missing is false"
    (Sqlite_store.credential_remove db "cred_seed" = Ok false);
  (* env_secret through daemon *)
  check "daemon env_secret list sees seed"
    (match Env_secret_store.list_all db with
     | Ok [ r ] -> r.Duck_domain.es_value = "fake-val-seed"
     | _ -> false);
  check "daemon env_secret set_preserving keeps id/created"
    (Env_secret_store.set_preserving db
       { (env_row "es_other" "FAKE_A" "global" None "fake-val-2")
         with
         Duck_domain.es_created = 999L; es_updated = 200L }
     = Ok ()
    &&
    match Env_secret_store.list_all db with
    | Ok [ r ] ->
        r.Duck_domain.es_id = "es_seed" && r.es_created = 100L
        && r.es_value = "fake-val-2" && r.es_updated = 200L
    | _ -> false);
  check "daemon env_secret pk conflict refused"
    (match
       Env_secret_store.set_full db
         (env_row "es_seed" "FAKE_B" "global" None "fake-val-x")
     with
     | Error _ -> true
     | Ok () -> false);
  check "daemon env_secret FK missing project refused"
    (match
       Env_secret_store.set_full db
         (env_row "es_proj" "FAKE_P" "proj1" (Some "proj1")
            "fake-val-p")
     with
     | Error _ -> true
     | Ok () -> false);
  (* seed a project row raw, then the FK write lands *)
  let project_cells =
    "Tproj1"
    :: List.init
         (List.length Duck_db.project_columns - 1)
         (fun _ -> "N")
  in
  ignore (raw_call sock "row_put" ("project" :: project_cells));
  check "daemon env_secret FK project ok after parent"
    (Env_secret_store.set_full db
       { (env_row "es_proj" "FAKE_P" "proj1" (Some "proj1")
            "fake-val-p")
         with
         Duck_domain.es_scope = "project" }
     = Ok ());
  check "daemon env_secret list_for_project"
    (match Env_secret_store.list_for_project db "proj1" with
     | Ok rows -> List.length rows = 2
     | Error _ -> false);
  check "daemon env_secret delete_project"
    (Env_secret_store.delete_project db "proj1" = Ok true
    &&
    match Env_secret_store.list_all db with
    | Ok [ r ] -> r.Duck_domain.es_name = "FAKE_A"
    | _ -> false);
  check "daemon env_secret over-bound classified, old row kept"
    (match
       Env_secret_store.set_preserving db
         (env_row "es_big" "FAKE_A" "global" None
            (String.make (16 * 1024 * 1024 + 1) 'x'))
     with
     | Error _ -> (
         match Env_secret_store.list_all db with
         | Ok [ r ] -> r.Duck_domain.es_value = "fake-val-2"
         | _ -> false)
     | Ok () -> false);
  check "daemon env_secret remove"
    (Env_secret_store.remove db ~scope_key:"global" ~name:"FAKE_A"
     = Ok true
    && Env_secret_store.list_all db = Ok []);
  (* blob family through daemon *)
  check "daemon blob_v2 get/list sees seed"
    (Blob_family_store.blob_v2_get db "blob_seed" <> None
    && List.length (Blob_family_store.blob_v2_list db) = 1);
  check "daemon blob_v2 insert + duplicate refused"
    (Blob_family_store.blob_v2_insert db
       (blob_v2_row "blob_two" "hashtwo")
     = Ok ()
    &&
    match
      Blob_family_store.blob_v2_insert db
        (blob_v2_row "blob_two" "hashdup")
    with
    | Error _ -> true
    | Ok () -> false);
  check "daemon blob_v2 update"
    (Blob_family_store.blob_v2_update db "blob_two"
       ~name:(Some "renamed") ~metadata:None ~updated:300L
     = Ok true
    &&
    match Blob_family_store.blob_v2_get db "blob_two" with
    | Some r -> r.Duck_domain.bv2_name = Some "renamed"
                && r.bv2_updated = 300L
    | None -> false);
  check "daemon blob_v2 hash_exists"
    (Blob_family_store.blob_v2_hash_exists_result db "hashtwo"
     = Ok true
    && Blob_family_store.blob_v2_hash_exists_result db "nope"
       = Ok false);
  (* blob_ref_v2: FK refusal, then parent session seeded raw *)
  let ref2 =
    { Duck_domain.br2_session_id = "sess1"; br2_message_id = "msg1";
      br2_blob_id = "blob_two"; br2_seq = 1L }
  in
  check "daemon blob_ref_v2 FK missing session refused"
    (match Blob_family_store.blob_ref_v2_put db ref2 with
     | Error _ -> true
     | Ok () -> false);
  let session_cells =
    "Tsess1"
    :: List.init
         (List.length Duck_db.session_v2_columns - 1)
         (fun _ -> "N")
  in
  ignore
    (raw_call sock "row_put" ("session_v2" :: session_cells));
  check "daemon blob_ref_v2 put/list/exists"
    (Blob_family_store.blob_ref_v2_put db ref2 = Ok ()
    && List.length
         (Blob_family_store.blob_ref_v2_list_session db "sess1")
       = 1
    && Blob_family_store.blob_ref_v2_exists_blob db "blob_two");
  check "daemon blob_v2_remove in use"
    (match Blob_family_store.blob_v2_remove db "blob_two" with
     | Ok Blob_family_store.Remove_in_use -> true
     | _ -> false);
  check "daemon blob_ref_v2 delete then remove"
    (Blob_family_store.blob_ref_v2_delete db "sess1" "msg1"
       "blob_two"
     = Ok true
    &&
    match Blob_family_store.blob_v2_remove db "blob_two" with
    | Ok (Blob_family_store.Removed (r, false)) ->
        r.Duck_domain.bv2_id = "blob_two"
    | _ -> false);
  (* legacy blob + blob_ref *)
  let blob_row =
    { Duck_domain.blo_hash = "hashlegacy"; blo_mime = "text/plain";
      blo_bytes = 4L; blo_width = None; blo_height = None;
      blo_data = "fake"; blo_created = 100L }
  in
  check "daemon blob put/get/list"
    (Blob_family_store.blob_put db blob_row = Ok ()
    && Blob_family_store.blob_get db "hashlegacy" <> None
    && List.length (Blob_family_store.blob_list db) = 1);
  check "daemon blob_ref put/list"
    (Blob_family_store.blob_ref_put db
       { Duck_domain.bref_session_id = "sess1";
         bref_message_id = "msg1"; bref_hash = "hashlegacy";
         bref_seq = 1L }
     = Ok ()
    && List.length
         (Blob_family_store.blob_ref_list_session db "sess1")
       = 1);
  check "daemon blob delete cascades refs"
    (Blob_family_store.blob_delete db "hashlegacy" = Ok true
    && Blob_family_store.blob_ref_list_session db "sess1" = []);
  (* Blob_store end to end: catalog rows via daemon, bytes local *)
  let blob_dir = Filename.concat dir "blobs" in
  let written =
    Blob_store.write db blob_dir "fake blob bytes"
  in
  check "daemon Blob_store write/get/content"
    (match written with
     | Ok info -> (
         match Json.find "id" info with
         | Some (Json.String id) -> (
             Blob_store.get db id = Ok info
             &&
             match Blob_store.content db blob_dir id () with
             | Ok (_, bytes) -> bytes = "fake blob bytes"
             | Error _ -> false)
         | _ -> false)
     | Error _ -> false);
  (* generic ops added this phase *)
  check "row_replace inserts then replaces by key"
    (raw_call sock "row_replace"
       [ "kv"; "1"; "key"; "Trr1"; "Tv1"; "I1"; "I1" ]
     = Ok []
    && raw_call sock "row_replace"
         [ "kv"; "1"; "key"; "Trr1"; "Tv2"; "I2"; "I2" ]
       = Ok []
    && raw_call sock "kv_get" [ "rr1" ] = Ok [ "1"; "v2" ]);
  check "row_replace unknown column refused"
    (match
       raw_call sock "row_replace"
         [ "kv"; "1"; "nope"; "Trr1"; "Tv"; "I1"; "I1" ]
     with
     | Error _ -> true
     | Ok _ -> false);
  check "row_delete_keys composite"
    (raw_call sock "row_delete_keys"
       [ "kv"; "1"; "key"; "Trr1" ]
     = Ok [ "1" ]
    && raw_call sock "kv_get" [ "rr1" ] = Ok [ "0" ]);
  (* concurrent writers across the three families *)
  let threads =
    List.init 8 (fun i ->
        Thread.create
          (fun () ->
            ignore
              (Sqlite_store.credential_create db
                 ~id:(Printf.sprintf "cred_t%d" i)
                 ~integration_id:"fake-conc"
                 (fake_key (Printf.sprintf "fake-key-t%d" i)));
            ignore
              (Env_secret_store.set_preserving db
                 (env_row
                    (Printf.sprintf "es_t%d" i)
                    (Printf.sprintf "FAKE_T%d" i) "global" None
                    "fake-val-t"));
            ignore
              (Blob_family_store.blob_v2_put db
                 (blob_v2_row
                    (Printf.sprintf "blob_t%d" i)
                    (Printf.sprintf "hasht%d" i))))
          ())
  in
  List.iter Thread.join threads;
  check "daemon concurrent credential creates all land, one active"
    (match Sqlite_store.credential_list db "fake-conc" with
     | Ok entries ->
         List.length entries = 8
         && List.length
              (List.filter
                 (fun e -> e.Credential.active)
                 entries)
            = 1
     | Error _ -> false);
  check "daemon concurrent env/blob writes all land"
    (match Env_secret_store.list_all db with
     | Ok rows -> List.length rows = 8
     | Error _ -> false)
    ;
  check "daemon concurrent blob_v2 writes all land"
    (List.length (Blob_family_store.blob_v2_list db) >= 9);
  (* unreachable daemon: explicit error, no silent fallback,
     embedded file byte-identical afterwards *)
  Kv.daemon_disconnect ();
  let before = read_file duck_path in
  Unix.putenv "OPENCODE_DUCK_DAEMON"
    (Filename.concat dir "nope.sock");
  check "unreachable credential_all is Error, no fallback"
    (match Sqlite_store.credential_all db with
     | Error _ -> true
     | Ok _ -> false);
  check "unreachable credential create refused"
    (match
       Sqlite_store.credential_create db ~id:"cred_ghost"
         ~integration_id:"fake-int" (fake_key "fake-key-ghost")
     with
     | Error _ -> true
     | Ok _ -> false);
  check "unreachable env_secret list keeps Ok [] shape"
    (Env_secret_store.list_all db = Ok []);
  check "unreachable env_secret set refused"
    (match
       Env_secret_store.set_preserving db
         (env_row "es_ghost" "FAKE_G" "global" None "fake-val-g")
     with
     | Error _ -> true
     | Ok () -> false);
  check "unreachable blob_v2 get is miss, put refused"
    (Blob_family_store.blob_v2_get db "blob_seed" = None
    &&
    match
      Blob_family_store.blob_v2_put db
        (blob_v2_row "blob_ghost" "hashghost")
    with
    | Error _ -> true
    | Ok () -> false);
  check "unreachable hash_exists_result is Error (reclaim retries)"
    (match
       Blob_family_store.blob_v2_hash_exists_result db "hashseed"
     with
     | Error _ -> true
     | Ok _ -> false);
  check "unreachable writes never touched embedded file"
    (read_file duck_path = before);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  check "embedded intact after unreachable, no ghost rows"
    (match Sqlite_store.credential_get db "cred_ghost" with
     | Ok None ->
         Blob_family_store.blob_v2_get db "blob_ghost" = None
         && Blob_family_store.blob_v2_get db "blob_seed" <> None
     | _ -> false);
  (* wrong-db daemon refused, never written *)
  let wrong_sock = Filename.concat dir "wrong.sock" in
  let _srvw =
    start_server (Filename.concat dir "wrong.duck") wrong_sock
      max_int
  in
  Unix.putenv "OPENCODE_DUCK_DAEMON" wrong_sock;
  check "wrong-db credential_all refused"
    (match Sqlite_store.credential_all db with
     | Error _ -> true
     | Ok _ -> false);
  ignore
    (Sqlite_store.credential_create db ~id:"cred_wrong"
       ~integration_id:"fake-int" (fake_key "fake-key-wrong"));
  ignore
    (Env_secret_store.set_preserving db
       (env_row "es_wrong" "FAKE_W" "global" None "fake-val-w"));
  check "wrong-db writes never landed"
    (match raw_call wrong_sock "row_list" [ "credential" ] with
     | Error _ -> true (* table never even created *)
     | Ok ("0" :: _) -> true
     | Ok _ -> false);
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  (* restart reconnect on a second store *)
  let store2_path = Filename.concat dir "two.db" in
  let duck2_path = store2_path ^ ".duck" in
  let sock2 = Filename.concat dir "duck2.sock" in
  let db2 =
    match Sqlite_store.open_store store2_path with
    | Ok db -> db
    | Error _ -> failwith "open_store2"
  in
  ignore
    (Sqlite_store.credential_create db2 ~id:"cred_a"
       ~integration_id:"fake-int" (fake_key "fake-key-a"));
  let _srv2 = start_server duck2_path sock2 1 in
  Unix.putenv "OPENCODE_DUCK_DAEMON" sock2;
  check "second daemon credential create"
    (match
       Sqlite_store.credential_create db2 ~id:"cred_b"
         ~integration_id:"fake-int" (fake_key "fake-key-b")
     with
     | Ok _ -> true
     | Error _ -> false);
  Kv.daemon_disconnect ();
  check "first daemon exits after its one client"
    (wait_for (fun () -> not (Sys.file_exists sock2)));
  let _srv3 = start_server duck2_path sock2 max_int in
  check "reconnect to restarted daemon"
    (match Sqlite_store.credential_all db2 with
     | Ok entries -> List.length entries = 2
     | Error _ -> false);
  Kv.daemon_disconnect ();
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

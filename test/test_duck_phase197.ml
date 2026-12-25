(* Phase 197: daemon sealed (encrypted) mode.
   The daemon ([ococ duck serve], in-process twin here)
   opens DUCKDB8 sealed files (prototype envelope:
   machine / user-key / machine+user-key / none,
   AES-256-GCM per frame, compress-then-encrypt,
   PBKDF2-HMAC-SHA256) and keeps writes sealed;
   plaintext files keep serving byte-for-byte as
   before.  Factors arrive by environment / key file
   only -- never argv, never the daemon log.  Wrong
   key, wrong machine code, missing factor and
   tampering all fail with the one unified
   [file is not a database ...] message, so the
   failure does not say which factor was wrong.
   The thin client's auto-spawn passes the sealed
   environment through to the daemon it starts.
   Synthetic data and synthetic passphrases only. *)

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

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck197-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path contents =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc contents)

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub hay i m = needle || go (i + 1))
  in
  m = 0 || go 0

(* Synthetic factors, generated for this fixture. *)
let pass_a = "synthetic-passphrase-alpha-197"
let pass_b = "synthetic-passphrase-beta-197"
let machine_a = "synthetic-machine-alpha-197"
let machine_b = "synthetic-machine-beta-197"
let marker = "PLAINTEXT-MARKER-197-do-not-leak"

let clear_sealed_env () =
  List.iter
    (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ]

let msg_of = function
  | Ok _ -> ""
  | Error (e : Duck_db.classified_error) -> e.message

let kind_of = function
  | Ok _ -> "ok"
  | Error (e : Duck_db.classified_error) ->
      Duck_db.error_kind_to_string e.kind

let seed_plain path =
  let db = Duck_db.open_db () in
  let must = function
    | Ok () -> ()
    | Error e -> failwith e.Duck_db.message
  in
  (match Duck_db.kv_init db with Ok () -> () | Error m -> failwith m);
  must
    (Duck_db.kv_set_classified db ~now_ms:1000L "greeting"
       ("\"" ^ marker ^ "\""));
  must (Duck_db.create_table_classified db "t" [ "id"; "body" ]);
  must
    (Duck_db.insert_classified db "t"
       [ Duck_db.Text "r1";
         Duck_db.Text (String.make 4000 'x' ^ marker) ]);
  must (Duck_db.save_classified db path)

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

(* Serve one client (or fail at startup); returns the
   serve result once the client disconnects. *)
let serve_one db sock =
  let result = ref None in
  let _thread =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path:db ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients:1 ()
             with exn ->
               Error
                 (Duck_db.classified Duck_db.Other_error
                    (Printexc.to_string exn))))
      ()
  in
  ignore
    (wait_for (fun () -> Sys.file_exists sock || !result <> None));
  result

let client_ops sock ops =
  let client = Duck_serve.connect sock in
  Fun.protect
    ~finally:(fun () ->
      (try ignore (Duck_serve.call client "close" [])
       with Unix.Unix_error _ -> ());
      try Duck_serve.close_client client
      with Unix.Unix_error _ -> ())
    (fun () ->
      match Duck_serve.call client "hello" [ "1" ] with
      | Error e -> Error e
      | Ok _ ->
          List.fold_left
            (fun acc (op, args) ->
              match acc with
              | Error _ as e -> e
              | Ok _ -> Duck_serve.call client op args)
            (Ok []) ops)

let serve_result result =
  ignore (wait_for (fun () -> !result <> None));
  match !result with Some r -> r | None -> failwith "serve stuck"

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  clear_sealed_env ();
  let dir = tmpdir "main" in
  let plain = Filename.concat dir "plain.duck" in
  seed_plain plain;
  let plain_bytes = read_file plain in
  (* ---- envelope unit surface ---- *)
  let sealed_user =
    match
      Duck_sealed.seal_bytes ~mode:Duck_sealed.User_key
        ~passphrase:(Some pass_a) ~machine_id:None ~iters:1000
        plain_bytes
    with
    | Ok s -> s
    | Error e -> failwith e.Duck_db.message
  in
  check "sealed magic DUCKDB8"
    (String.length sealed_user >= 8
    && String.sub sealed_user 0 8 = "DUCKDB8\n");
  check "sealed bytes hide plaintext marker"
    (not (contains sealed_user marker));
  check "unseal user-key roundtrip byte-identical"
    (Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
       ~machine_id:None sealed_user
     = Ok plain_bytes);
  let wrong_key =
    Duck_sealed.unseal_bytes ~passphrase:(Some pass_b)
      ~machine_id:None sealed_user
  in
  let missing_key =
    Duck_sealed.unseal_bytes ~passphrase:None ~machine_id:None
      sealed_user
  in
  check "wrong key unified not-a-database"
    (contains (msg_of wrong_key) "file is not a database");
  check "missing key same message as wrong key"
    (msg_of missing_key = msg_of wrong_key
    && kind_of missing_key = kind_of wrong_key);
  let tampered = Bytes.of_string sealed_user in
  let last = Bytes.length tampered - 1 in
  Bytes.set tampered last
    (Char.chr (Char.code (Bytes.get tampered last) lxor 1));
  check "tampered frame same unified message"
    (msg_of
       (Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
          ~machine_id:None (Bytes.to_string tampered))
     = msg_of wrong_key);
  (* machine + dual factor *)
  let sealed_dual =
    match
      Duck_sealed.seal_bytes ~mode:Duck_sealed.Machine_user_key
        ~passphrase:(Some pass_a) ~machine_id:(Some machine_a)
        ~iters:1000 plain_bytes
    with
    | Ok s -> s
    | Error e -> failwith e.Duck_db.message
  in
  check "dual factor both correct opens"
    (Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
       ~machine_id:(Some machine_a) sealed_dual
     = Ok plain_bytes);
  check "dual factor wrong machine unified"
    (msg_of
       (Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
          ~machine_id:(Some machine_b) sealed_dual)
     = msg_of wrong_key);
  check "dual factor wrong key unified"
    (msg_of
       (Duck_sealed.unseal_bytes ~passphrase:(Some pass_b)
          ~machine_id:(Some machine_a) sealed_dual)
     = msg_of wrong_key);
  check "dual factor single factor does not open"
    (msg_of
       (Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
          ~machine_id:None sealed_dual)
     = msg_of wrong_key);
  let sealed_machine =
    match
      Duck_sealed.seal_bytes ~mode:Duck_sealed.Machine
        ~passphrase:None ~machine_id:(Some machine_a) ~iters:1000
        plain_bytes
    with
    | Ok s -> s
    | Error e -> failwith e.Duck_db.message
  in
  check "machine-only same machine opens, foreign unified"
    (Duck_sealed.unseal_bytes ~passphrase:None
       ~machine_id:(Some machine_a) sealed_machine
     = Ok plain_bytes
    && msg_of
         (Duck_sealed.unseal_bytes ~passphrase:None
            ~machine_id:(Some machine_b) sealed_machine)
       = msg_of wrong_key);
  check "plaintext bytes unseal as themselves (compat)"
    (Duck_sealed.unseal_bytes ~passphrase:None ~machine_id:None
       plain_bytes
     = Ok plain_bytes);
  check "info reports mode without factors"
    (match Duck_sealed.info_bytes sealed_dual with
     | Ok info ->
         info.Duck_sealed.info_mode
         = Some Duck_sealed.Machine_user_key
         && info.Duck_sealed.info_iters = 1000
     | Error _ -> false);
  check "default iters is the prototype 120000"
    (match
       Duck_sealed.seal_bytes ~mode:Duck_sealed.User_key
         ~passphrase:(Some pass_a) ~machine_id:None plain_bytes
     with
     | Ok s -> (
         match Duck_sealed.info_bytes s with
         | Ok info -> info.Duck_sealed.info_iters = 120_000
         | Error _ -> false)
     | Error _ -> false);
  (* ---- daemon over a sealed file ---- *)
  let sealed_path = Filename.concat dir "sealed.duck" in
  write_file sealed_path sealed_user;
  let sock = Filename.concat dir "s.sock" in
  (* wrong key: startup refuses, unified, no socket *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_b;
  let result = serve_one sealed_path sock in
  check "daemon wrong key refuses unified"
    (msg_of (serve_result result) = msg_of wrong_key
    && not (Sys.file_exists sock));
  (* missing key: identical refusal *)
  clear_sealed_env ();
  let result = serve_one sealed_path sock in
  check "daemon missing key refuses identically"
    (msg_of (serve_result result) = msg_of wrong_key);
  (* correct key via env: read, write, stays sealed *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let result = serve_one sealed_path sock in
  let reply =
    client_ops sock
      [ ("kv_get", [ "greeting" ]);
        ("kv_set", [ "added"; "\"by-daemon\"" ]);
        ("kv_get", [ "added" ]) ]
  in
  check "daemon sealed read+write with env key"
    (reply = Ok [ "1"; "\"by-daemon\"" ]
    && serve_result result = Ok ());
  let after = read_file sealed_path in
  check "daemon write stays sealed, marker hidden"
    (String.sub after 0 8 = "DUCKDB8\n"
    && not (contains after marker)
    && not (contains after "by-daemon"));
  check "no plaintext fts sidecar beside sealed file"
    (not (Sys.file_exists (sealed_path ^ ".ftsidx")));
  (* reopen: the daemon write persisted under seal *)
  let result = serve_one sealed_path sock in
  let reply = client_ops sock [ ("kv_get", [ "added" ]) ] in
  check "daemon sealed reopen reads persisted write"
    (reply = Ok [ "1"; "\"by-daemon\"" ]
    && serve_result result = Ok ());
  (* key file instead of env *)
  clear_sealed_env ();
  let key_file = Filename.concat dir "key.txt" in
  write_file key_file (pass_a ^ "\n");
  Unix.chmod key_file 0o600;
  Unix.putenv "OPENCODE_DUCK_KEY_FILE" key_file;
  let result = serve_one sealed_path sock in
  let reply = client_ops sock [ ("kv_get", [ "greeting" ]) ] in
  check "daemon sealed opens via key file"
    (contains
       (match reply with Ok [ _; v ] -> v | _ -> "")
       marker
    && serve_result result = Ok ());
  clear_sealed_env ();
  (* dual factor daemon: wrong machine unified *)
  let dual_path = Filename.concat dir "dual.duck" in
  write_file dual_path sealed_dual;
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  Unix.putenv "DUCK_MACHINE_ID" machine_b;
  let result = serve_one dual_path sock in
  check "daemon dual wrong machine refuses unified"
    (msg_of (serve_result result) = msg_of wrong_key);
  Unix.putenv "DUCK_MACHINE_ID" machine_a;
  let result = serve_one dual_path sock in
  let reply = client_ops sock [ ("kv_get", [ "greeting" ]) ] in
  check "daemon dual both factors opens"
    (match reply with Ok [ "1"; _ ] -> true | _ -> false)
    ;
  ignore (serve_result result);
  clear_sealed_env ();
  (* mode env mismatching the header: unified refusal *)
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "machine";
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let result = serve_one sealed_path sock in
  check "daemon mode mismatch refuses unified"
    (msg_of (serve_result result) = msg_of wrong_key);
  clear_sealed_env ();
  (* ---- plaintext compat ---- *)
  let result = serve_one plain sock in
  let reply =
    client_ops sock
      [ ("kv_get", [ "greeting" ]);
        ("kv_set", [ "plain-added"; "\"yes\"" ]) ]
  in
  check "daemon plaintext compat read+write"
    (reply = Ok [] && serve_result result = Ok ()
    && String.sub (read_file plain) 0 6 = "DUCKDB"
    && String.sub (read_file plain) 0 8 <> "DUCKDB8\n");
  (* plaintext with sealed mode env set: header rules,
     no silent conversion *)
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let result = serve_one plain sock in
  let reply = client_ops sock [ ("kv_get", [ "plain-added" ]) ] in
  check "plaintext stays plaintext under mode env"
    (reply = Ok [ "1"; "\"yes\"" ]
    && serve_result result = Ok ()
    && String.sub (read_file plain) 0 8 <> "DUCKDB8\n");
  clear_sealed_env ();
  (* ---- new file creation under seal ---- *)
  let fresh = Filename.concat dir "fresh.duck" in
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  let result = serve_one fresh sock in
  check "new sealed file without key is a config error"
    (kind_of (serve_result result) = "other"
    && contains
         (msg_of (serve_result result))
         "OPENCODE_DUCK_KEY"
    && not (Sys.file_exists fresh));
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let result = serve_one fresh sock in
  let reply =
    client_ops sock
      [ ("kv_set", [ "born"; "\"sealed\"" ]);
        ("kv_get", [ "born" ]) ]
  in
  check "new file created sealed and served"
    (reply = Ok [ "1"; "\"sealed\"" ]
    && serve_result result = Ok ()
    && String.sub (read_file fresh) 0 8 = "DUCKDB8\n"
    && not (contains (read_file fresh) "sealed\""));
  clear_sealed_env ();
  (* invalid mode value: config error, no value echo of key *)
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "bogus-mode";
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let result = serve_one plain sock in
  check "invalid sealed mode is a config error"
    (kind_of (serve_result result) = "other"
    && not (contains (msg_of (serve_result result)) pass_a));
  clear_sealed_env ();
  (* ---- thin client auto-spawn passes sealed env ---- *)
  let dir2 = tmpdir "auto" in
  let store_path = Filename.concat dir2 "opencode.db" in
  let duck_path = store_path ^ ".duck" in
  seed_plain duck_path;
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.User_key
       ~passphrase:(Some pass_a) ~machine_id:None ~iters:1000
       duck_path duck_path
   with
   | Ok () -> ()
   | Error e -> failwith e.Duck_db.message);
  let db =
    match Sqlite_store.open_store store_path with
    | Ok db -> db
    | Error _ -> failwith "open_store"
  in
  let fork_hook duck_file sock =
    match Unix.fork () with
    | 0 ->
        (try ignore (Unix.setsid ()) with Unix.Unix_error _ -> ());
        ignore
          (Duck_serve.serve ~db_path:duck_file ~socket_path:sock
             ~busy_timeout_ms:0 ~max_clients:max_int
             ~install_signal_handlers:true ());
        Unix._exit 0
    | pid -> Ok (Some pid)
  in
  Duck_client.set_auto_spawn_hook (Some fork_hook);
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  Unix.putenv "OPENCODE_DUCK_DAEMON" "auto";
  Kv.set db "via" (Json.String "auto-sealed");
  check "auto daemon opens sealed file via env key"
    (Kv.get db "via" = Some (Json.String "auto-sealed")
    && Kv.get db "greeting"
       = Some (Json.String marker));
  Duck_client.disconnect ();
  ignore (Duck_client.stop_daemon store_path);
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Duck_client.set_auto_spawn_hook None;
  check "auto sealed write persisted under seal"
    (String.sub (read_file duck_path) 0 8 = "DUCKDB8\n"
    && not (contains (read_file duck_path) "auto-sealed"));
  (* spawn env carries the key var, argv never does *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let env = Duck_client.spawn_env () in
  check "spawn env passes sealed key var through"
    (Array.exists
       (fun kv -> kv = "OPENCODE_DUCK_KEY=" ^ pass_a)
       env
    && Array.exists
         (fun kv -> kv = "OPENCODE_DUCK_DAEMON=off")
         env);
  clear_sealed_env ();
  (* ---- sealed batch rollback + FTS ---- *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let batch_fields ops =
    string_of_int (List.length ops)
    :: List.concat_map
         (fun (op, args) ->
           op :: string_of_int (List.length args) :: args)
         ops
  in
  let result = serve_one sealed_path sock in
  let reply =
    client_ops sock
      [ ( "batch",
          batch_fields
            [ ("kv_set", [ "batch-rolled"; "\"x\"" ]);
              ("row_put", [ "no_such_table"; "Ti1" ]) ] ) ]
  in
  check "sealed failing batch refused"
    (kind_of reply = "other" && serve_result result = Ok ());
  let result = serve_one sealed_path sock in
  let reply = client_ops sock [ ("kv_get", [ "batch-rolled" ]) ] in
  check "sealed batch rolled back"
    (reply = Ok [ "0" ] && serve_result result = Ok ());
  let result = serve_one sealed_path sock in
  let reply =
    client_ops sock
      [ ("fts_create", [ "idx197"; "t"; "body" ]);
        ("fts_list", []) ]
  in
  check "sealed fts create/list answers"
    (match reply with
     | Ok payload -> List.mem "idx197" payload
     | Error _ -> false);
  ignore (serve_result result);
  check "sealed fts left no sidecar beside file"
    (not (Sys.file_exists (sealed_path ^ ".ftsidx"))
    && not (contains (read_file sealed_path) marker));
  clear_sealed_env ();
  (* ---- none-mode envelope daemon ---- *)
  let none_path = Filename.concat dir "none.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.None_mode
       ~passphrase:None ~machine_id:None plain none_path
   with
   | Ok () -> ()
   | Error e -> failwith e.Duck_db.message);
  let result = serve_one none_path sock in
  let reply =
    client_ops sock
      [ ("kv_set", [ "none-added"; "\"1\"" ]);
        ("kv_get", [ "none-added" ]) ]
  in
  check "none envelope serves and stays envelope"
    (reply = Ok [ "1"; "\"1\"" ]
    && serve_result result = Ok ()
    && String.sub (read_file none_path) 0 8 = "DUCKDB8\n");
  (* ---- CLI seal/unseal/info (env factors only) ---- *)
  let cli_path = Filename.concat dir "cli.duck" in
  seed_plain cli_path;
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  check "cli seal in place"
    (Duck_cli.run [ "seal"; cli_path ] = 0
    && String.sub (read_file cli_path) 0 8 = "DUCKDB8\n"
    && Duck_cli.run [ "sealed-info"; cli_path ] = 0);
  Unix.putenv "OPENCODE_DUCK_KEY" pass_b;
  check "cli unseal wrong key exits 1, file untouched"
    (Duck_cli.run [ "unseal"; cli_path ] = 1
    && String.sub (read_file cli_path) 0 8 = "DUCKDB8\n");
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  check "cli unseal roundtrip"
    (Duck_cli.run [ "unseal"; cli_path ] = 0
    && String.sub (read_file cli_path) 0 8 <> "DUCKDB8\n");
  clear_sealed_env ();
  Printf.printf "phase197: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

(* Phase 212: sealed attached databases.

   Phase 210/211 left sealed (DUCKDB8) attached files
   refusing at attach on both the embedded and daemon
   paths.  This phase gives every mount its own sealed
   session when the file is sealed: the mount is
   unsealed into a private work file (0700 dir, 0600
   file, /dev/shm preferred, exactly the phase-197
   main-file arrangement), qualified writes journal in
   the attached db value, and every flush path --
   save_schema, detach, daemon commit / save-before-ack
   -- saves the work file and seals the commit before
   ack.  Factors follow the main database: a sealed
   main pins the mount to the main mode with the main
   factors; a plaintext main (daemon or embedded) takes
   the operator factor source (environment / key file /
   machine code, read once at daemon startup) with the
   mount header authoritative and a declared mode, when
   set, required to match -- the same decision
   [Duck_sealed.open_session] makes for main.  A missing
   mount file is created sealed exactly when main would
   be (sealed main, or a declared non-none mode);
   an existing plaintext mount stays plaintext and an
   existing sealed mount stays sealed, never silently
   converted either way.  Wrong factor, mode mismatch
   and tampering are the one unified corrupt refusal
   ("file is not a database ..."), a failed attach
   leaves no half-mounted schema and no work dir, and
   detach / reload / shutdown clean every mount work
   dir.  Synthetic data and synthetic factors only. *)

open Ocaml_opencode_lib
module D = Duck_db
module S = Duck_sealed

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

let is_sealed_file path =
  let data = read_file path in
  String.length data >= 8 && String.sub data 0 8 = "DUCKDB8\n"

(* Synthetic factors, generated for this fixture. *)
let pass_a = "synthetic-passphrase-alpha-212"
let pass_b = "synthetic-passphrase-beta-212"
let machine_a = "synthetic-machine-alpha-212"
let marker n = Printf.sprintf "PLAINTEXT-MARKER-212-%d-do-not-leak" n

let clear_sealed_env () =
  List.iter
    (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ]

let msg_is needle = function
  | Error e -> e.D.message = needle
  | Ok _ -> false

let is_err' = function Error _ -> true | Ok _ -> false

let unified_refusal = function
  | Error e ->
      e.D.kind = D.Corrupt_file
      && e.D.message = S.key_error_message
  | Ok _ -> false

let sealed_tmp_count () =
  match Sys.readdir "/dev/shm" with
  | exception Sys_error _ -> -1
  | names ->
      Array.fold_left
        (fun acc name ->
          if
            String.length name >= 13
            && String.sub name 0 13 = ".duck-sealed-"
          then acc + 1
          else acc)
        0 names

let seed_file path table rows =
  let db = D.open_db () in
  die (D.create_table db table [ "id"; "body" ]);
  List.iter
    (fun (n, body) ->
      die
        (D.insert db table
           [ D.Int (Int64.of_int n); D.Text body ]))
    rows;
  die (D.save db path)

let seal_copy ~mode ~passphrase ~machine_id src dst =
  match
    S.seal_file ~mode ~passphrase ~machine_id ~iters:1000 src dst
  with
  | Ok () -> ()
  | Error e -> failwith e.D.message

let ids_of_rows rows =
  List.map
    (function [ D.Int n; _ ] -> Int64.to_int n | _ -> -1)
    rows

let plain_file_ids path table =
  let db = die (D.load path) in
  ids_of_rows (die (D.select_all db table))

let sealed_file_ids dir path table =
  match
    S.unseal_bytes ~passphrase:(Some pass_a) ~machine_id:None
      (read_file path)
  with
  | Error e -> failwith e.D.message
  | Ok plain ->
      let check_path = Filename.concat dir "check.duck" in
      write_file check_path plain;
      plain_file_ids check_path table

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

let start_server db_path sock max_clients =
  let result = ref None in
  let _thread =
    Thread.create
      (fun () ->
        result :=
          Some
            (try
               Duck_serve.serve ~db_path ~socket_path:sock
                 ~busy_timeout_ms:0 ~max_clients ()
             with exn ->
               Error
                 (D.classified D.Other_error
                    (Printexc.to_string exn))))
      ()
  in
  ignore (wait_socket sock);
  result

let ids_of_payload = function
  | Ok (_n :: _ncols :: rest) ->
      let rec go acc = function
        | id :: _body :: tl ->
            let n =
              if String.length id > 1 && id.[0] = 'I' then
                int_of_string
                  (String.sub id 1 (String.length id - 1))
              else -1
            in
            go (n :: acc) tl
        | _ -> List.rev acc
      in
      go [] rest
  | _ -> [ -999 ]

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  clear_sealed_env ();
  let dir = temp_dir "duck_phase212" in
  let tmp_baseline = sealed_tmp_count () in

  (* ---- fixtures ---- *)
  let aux_plain = Filename.concat dir "aux_plain.duck" in
  seed_file aux_plain "notes" [ (1, marker 1) ];
  let aux_sealed = Filename.concat dir "aux_sealed.duck" in
  seal_copy ~mode:S.User_key ~passphrase:(Some pass_a)
    ~machine_id:None aux_plain aux_sealed;
  let aux_machine = Filename.concat dir "aux_machine.duck" in
  seal_copy ~mode:S.Machine ~passphrase:None
    ~machine_id:(Some machine_a) aux_plain aux_machine;
  check "sealed fixture is DUCKDB8 without plaintext marker"
    (is_sealed_file aux_sealed
    && not (contains (read_file aux_sealed) (marker 1)));

  (* ---- embedded: plaintext main, env factor source ---- *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let edb = D.open_db () in
  die (D.create_table edb "t" [ "id"; "body" ]);
  check "embedded attach sealed mount (env factor)"
    (Duck_client.attach_embedded edb ~name:"aux"
       ~path:aux_sealed ()
     = Ok ());
  check "embedded sealed mount has a private work dir"
    (sealed_tmp_count () = tmp_baseline + 1);
  check "embedded qualified list reads sealed rows"
    (match Duck_client.list_rows_qualified_embedded edb "aux.notes" with
     | Ok rows -> ids_of_rows rows = [ 1 ]
     | Error _ -> false);
  check "embedded qualified put on sealed mount"
    (Duck_client.row_put_qualified_embedded edb "aux.notes"
       [ D.Int 2L; D.Text (marker 2) ]
     = Ok ());
  check "embedded save_schema seals the mount commit"
    (Duck_client.save_schema_embedded edb ~name:"aux" = Ok ()
    && is_sealed_file aux_sealed
    && not (contains (read_file aux_sealed) (marker 2))
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2 ]);
  check "embedded detach cleans the work dir"
    (Duck_client.detach_embedded edb ~name:"aux" = Ok ()
    && sealed_tmp_count () = tmp_baseline);
  check "embedded re-attach after detach reopens sealed mount"
    (Duck_client.attach_embedded edb ~name:"aux"
       ~path:aux_sealed ()
     = Ok ()
    && (match
          Duck_client.list_rows_qualified_embedded edb "aux.notes"
        with
        | Ok rows -> ids_of_rows rows = [ 1; 2 ]
        | Error _ -> false)
    && Duck_client.detach_embedded edb ~name:"aux" = Ok ());

  (* wrong factor: unified refusal, no half-mount, retry *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_b;
  check "embedded wrong-key attach is the unified corrupt refusal"
    (unified_refusal
       (Duck_client.attach_embedded edb ~name:"aux"
          ~path:aux_sealed ()));
  check "failed attach leaves no mount and no work dir"
    (Duck_client.attached_embedded edb = []
    && sealed_tmp_count () = tmp_baseline);
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  check "same-name attach retries after wrong-key failure"
    (Duck_client.attach_embedded edb ~name:"aux"
       ~path:aux_sealed ()
     = Ok ()
    && Duck_client.detach_embedded edb ~name:"aux" = Ok ());

  (* tamper: flip a byte near the end of a copy *)
  let aux_tampered = Filename.concat dir "aux_tampered.duck" in
  let bytes = Bytes.of_string (read_file aux_sealed) in
  let last = Bytes.length bytes - 1 in
  Bytes.set bytes last
    (Char.chr (Char.code (Bytes.get bytes last) lxor 1));
  write_file aux_tampered (Bytes.to_string bytes);
  check "embedded tampered sealed attach is the unified refusal"
    (unified_refusal
       (Duck_client.attach_embedded edb ~name:"bad"
          ~path:aux_tampered ())
    && Duck_client.attached_embedded edb = []
    && sealed_tmp_count () = tmp_baseline);

  (* declared mode must match the mount header *)
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "machine";
  check "declared-mode mismatch is the unified refusal"
    (unified_refusal
       (Duck_client.attach_embedded edb ~name:"aux"
          ~path:aux_sealed ())
    && Duck_client.attached_embedded edb = []);
  clear_sealed_env ();
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;

  (* readonly sealed mount *)
  check "embedded attach sealed readonly"
    (Duck_client.attach_embedded edb ~name:"aux"
       ~path:aux_sealed ~read_only:true ()
     = Ok ());
  check "readonly sealed qualified write refused (sqlite message)"
    (msg_is "attempt to write a readonly database"
       (Duck_client.row_put_qualified_embedded edb "aux.notes"
          [ D.Int 3L; D.Text (marker 3) ]));
  check "readonly sealed save_schema refused (sqlite message)"
    (msg_is "attempt to write a readonly database"
       (Duck_client.save_schema_embedded edb ~name:"aux"));
  check "readonly sealed detach cleans work dir, file unchanged"
    (Duck_client.detach_embedded edb ~name:"aux" = Ok ()
    && sealed_tmp_count () = tmp_baseline
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2 ]);

  (* rollback: uncommitted sealed-mount write never lands *)
  check "embedded attach sealed for rollback"
    (Duck_client.attach_embedded edb ~name:"aux"
       ~path:aux_sealed ()
     = Ok ());
  ignore (D.begin_transaction_classified edb ());
  ignore
    (Duck_client.row_put_qualified_embedded edb "aux.notes"
       [ D.Int 9L; D.Text (marker 9) ]);
  ignore (D.rollback_transaction_classified edb);
  check "rollback restores sealed mount to attach-time rows"
    (match Duck_client.list_rows_qualified_embedded edb "aux.notes" with
     | Ok rows -> ids_of_rows rows = [ 1; 2 ]
     | Error _ -> false);
  check "save_schema after rollback lands no uncommitted write"
    (Duck_client.save_schema_embedded edb ~name:"aux" = Ok ()
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2 ]
    && not (contains (read_file aux_sealed) (marker 9)));
  ignore (Duck_client.detach_embedded edb ~name:"aux");

  (* missing mount file under a declared mode: created sealed *)
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  let fresh_sealed = Filename.concat dir "fresh_sealed.duck" in
  check "attach missing file under declared mode creates sealed"
    (Duck_client.attach_embedded edb ~name:"fresh"
       ~path:fresh_sealed ()
     = Ok ()
    && is_sealed_file fresh_sealed);
  check "created sealed mount takes qualified writes sealed"
    (Duck_client.create_table_qualified_embedded edb "fresh.notes"
       [ "id"; "body" ]
     = Ok ()
    && Duck_client.row_put_qualified_embedded edb "fresh.notes"
         [ D.Int 1L; D.Text (marker 4) ]
       = Ok ()
    && Duck_client.save_schema_embedded edb ~name:"fresh" = Ok ()
    && not (contains (read_file fresh_sealed) (marker 4))
    && sealed_file_ids dir fresh_sealed "notes" = [ 1 ]);
  check "created sealed mount detach cleans and reopens"
    (Duck_client.detach_embedded edb ~name:"fresh" = Ok ()
    && sealed_tmp_count () = tmp_baseline
    && Duck_client.attach_embedded edb ~name:"fresh"
         ~path:fresh_sealed ()
       = Ok ()
    && Duck_client.detach_embedded edb ~name:"fresh" = Ok ());
  clear_sealed_env ();

  (* existing plaintext mount stays plaintext, key or not *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let plain_mount = Filename.concat dir "plain_mount.duck" in
  seed_file plain_mount "notes" [ (1, "plain-seed") ];
  check "plaintext mount under env key stays plaintext"
    (Duck_client.attach_embedded edb ~name:"pm" ~path:plain_mount ()
     = Ok ()
    && Duck_client.row_put_qualified_embedded edb "pm.notes"
         [ D.Int 2L; D.Text "plain-two" ]
       = Ok ()
    && Duck_client.save_schema_embedded edb ~name:"pm" = Ok ()
    && not (is_sealed_file plain_mount)
    && plain_file_ids plain_mount "notes" = [ 1; 2 ]
    && Duck_client.detach_embedded edb ~name:"pm" = Ok ()
    && sealed_tmp_count () = tmp_baseline);
  clear_sealed_env ();

  (* machine-mode mount: machine code is the factor *)
  Unix.putenv "DUCK_MACHINE_ID" machine_a;
  check "embedded attach machine-mode sealed mount"
    (Duck_client.attach_embedded edb ~name:"mach"
       ~path:aux_machine ()
     = Ok ()
    && (match
          Duck_client.list_rows_qualified_embedded edb "mach.notes"
        with
        | Ok rows -> ids_of_rows rows = [ 1 ]
        | Error _ -> false)
    && Duck_client.detach_embedded edb ~name:"mach" = Ok ()
    && sealed_tmp_count () = tmp_baseline);
  Unix.putenv "DUCK_MACHINE_ID" "synthetic-machine-beta-212";
  check "wrong machine code is the unified refusal"
    (unified_refusal
       (Duck_client.attach_embedded edb ~name:"mach"
          ~path:aux_machine ())
    && Duck_client.attached_embedded edb = []);
  clear_sealed_env ();

  (* none-mode envelope mount: sealed shape, no factor *)
  let aux_none = Filename.concat dir "aux_none.duck" in
  seal_copy ~mode:S.None_mode ~passphrase:None ~machine_id:None
    aux_plain aux_none;
  check "embedded attach none-mode sealed mount"
    (Duck_client.attach_embedded edb ~name:"none" ~path:aux_none ()
     = Ok ()
    && Duck_client.row_put_qualified_embedded edb "none.notes"
         [ D.Int 2L; D.Text "none-two" ]
       = Ok ()
    && Duck_client.save_schema_embedded edb ~name:"none" = Ok ()
    && is_sealed_file aux_none
    && Duck_client.detach_embedded edb ~name:"none" = Ok ()
    && sealed_tmp_count () = tmp_baseline);

  (* attach inside a transaction: rollback keeps the
     mount, undoes its writes; detach of the written
     sealed schema mid-transaction is locked *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  ignore (D.begin_transaction_classified edb ());
  check "embedded attach sealed inside transaction"
    (Duck_client.attach_embedded edb ~name:"aux"
       ~path:aux_sealed ()
     = Ok ());
  ignore
    (Duck_client.row_put_qualified_embedded edb "aux.notes"
       [ D.Int 21L; D.Text (marker 21) ]);
  check "save_schema on sealed mount refused mid-transaction"
    (is_err' (Duck_client.save_schema_embedded edb ~name:"aux"));
  check "detach of written sealed schema in txn is locked"
    (msg_is "database aux is locked"
       (Duck_client.detach_embedded edb ~name:"aux"));
  ignore (D.rollback_transaction_classified edb);
  check "rollback keeps sealed mount at attach-time rows"
    (match Duck_client.list_rows_qualified_embedded edb "aux.notes" with
     | Ok rows -> ids_of_rows rows = [ 1; 2 ]
     | Error _ -> false);
  check "detach after rollback cleans, file has no txn write"
    (Duck_client.detach_embedded edb ~name:"aux" = Ok ()
    && sealed_tmp_count () = tmp_baseline
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2 ]);
  clear_sealed_env ();

  (* ---- daemon: sealed main pins mode + factors ---- *)
  let main_plain = Filename.concat dir "main_plain.duck" in
  seed_file main_plain "t" [ (1, "main-seed") ];
  let main_sealed = Filename.concat dir "main_sealed.duck" in
  seal_copy ~mode:S.User_key ~passphrase:(Some pass_a)
    ~machine_id:None main_plain main_sealed;
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  Unix.putenv "DUCK_MACHINE_ID" machine_a;
  let sock1 = Filename.concat dir "sealed.sock" in
  let _srv1 = start_server main_sealed sock1 16 in
  let c = Duck_serve.connect sock1 in
  let call op args = Duck_serve.call c op args in
  let ok op args = match call op args with Ok _ -> true | _ -> false in
  check "daemon hello version refusal is unsupported, not downgraded"
    (match call "hello" [ "2" ] with
     | Error e -> e.D.kind = D.Unsupported_file
     | Ok _ -> false);
  check "daemon hello" (ok "hello" [ "1" ]);
  check "daemon attach sealed mount under sealed main"
    (ok "attach" [ "aux"; aux_sealed ]);
  check "daemon sealed main + mount hold two work dirs"
    (sealed_tmp_count () = tmp_baseline + 2);
  check "daemon qualified list reads sealed mount"
    (ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
     = [ 1; 2 ]);
  check "daemon qualified put acked on sealed mount"
    (ok "row_put_qualified"
       [ "aux.notes"; "I3"; "T" ^ marker 5 ]);
  check "save-before-ack sealed the mount commit, no plaintext"
    (is_sealed_file aux_sealed
    && not (contains (read_file aux_sealed) (marker 5))
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2; 3 ]);
  check "daemon qualified replace on sealed mount"
    (ok "row_replace_qualified"
       [ "aux.notes"; "1"; "id"; "I3"; "T" ^ marker 6 ]
    && not (contains (read_file aux_sealed) (marker 6)));
  check "daemon qualified delete on sealed mount"
    (call "row_delete_keys_qualified" [ "aux.notes"; "1"; "id"; "I3" ]
     = Ok [ "1" ]
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2 ]);
  check "machine-mode mount under user-key main is unified refusal"
    (unified_refusal (call "attach" [ "mach"; aux_machine ])
    && call "attached" [] = Ok [ "1"; "aux"; aux_sealed; "0" ]
    && sealed_tmp_count () = tmp_baseline + 2);
  check "plaintext mount under sealed main stays plaintext"
    (ok "attach" [ "pm"; plain_mount ]
    && ok "row_put_qualified" [ "pm.notes"; "I3"; "Tplain-three" ]
    && not (is_sealed_file plain_mount)
    && plain_file_ids plain_mount "notes" = [ 1; 2; 3 ]
    && ok "detach" [ "pm" ]);
  let fresh_daemon = Filename.concat dir "fresh_daemon.duck" in
  check "missing mount under sealed main is created sealed"
    (ok "attach" [ "fresh"; fresh_daemon ]
    && is_sealed_file fresh_daemon
    && ok "create_table_qualified" [ "fresh.notes"; "id"; "body" ]
    && ok "row_put_qualified"
         [ "fresh.notes"; "I1"; "T" ^ marker 7 ]
    && not (contains (read_file fresh_daemon) (marker 7))
    && sealed_file_ids dir fresh_daemon "notes" = [ 1 ]
    && ok "detach" [ "fresh" ]
    && sealed_tmp_count () = tmp_baseline + 2);

  (* cross-schema txn over sealed mount: rollback + commit *)
  check "daemon begin" (ok "begin" [ "immediate" ]);
  ignore (call "row_put" [ "t"; "I2"; "Tmain-tx" ]);
  ignore
    (call "row_put_qualified" [ "aux.notes"; "I8"; "T" ^ marker 8 ]);
  check "daemon rollback restores sealed mount"
    (ok "rollback" []
    && ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
       = [ 1; 2 ]
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2 ]
    && not (contains (read_file aux_sealed) (marker 8)));
  check "daemon begin again" (ok "begin" [ "immediate" ]);
  ignore
    (call "row_put_qualified" [ "aux.notes"; "I4"; "T" ^ marker 10 ]);
  check "daemon commit seals mount write before ack"
    (ok "commit" []
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2; 4 ]
    && not (contains (read_file aux_sealed) (marker 10)));

  check "daemon batch qualified put on sealed mount seals"
    (ok "batch"
       [ "1"; "row_put_qualified"; "3"; "aux.notes"; "I14";
         "T" ^ marker 14 ]
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2; 4; 14 ]
    && not (contains (read_file aux_sealed) (marker 14))
    && ok "row_delete_keys_qualified"
         [ "aux.notes"; "1"; "id"; "I14" ]
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2; 4 ]);

  (* disconnect mid-transaction rolls the sealed mount back *)
  let c2 = Duck_serve.connect sock1 in
  ignore (Duck_serve.call c2 "hello" [ "1" ]);
  ignore (Duck_serve.call c2 "begin" [ "immediate" ]);
  ignore
    (Duck_serve.call c2 "row_put_qualified"
       [ "aux.notes"; "I11"; "T" ^ marker 11 ]);
  Duck_serve.close_client c2;
  check "disconnect rollback restores sealed mount"
    (ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
     = [ 1; 2; 4 ]
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2; 4 ]);

  (* readonly sealed mount over daemon *)
  check "daemon detach sealed mount cleans its work dir"
    (ok "detach" [ "aux" ]
    && sealed_tmp_count () = tmp_baseline + 1);
  check "daemon attach sealed readonly"
    (ok "attach" [ "aux"; aux_sealed; "ro" ]);
  check "daemon readonly sealed write refused (sqlite message)"
    (msg_is "attempt to write a readonly database"
       (call "row_put_qualified"
          [ "aux.notes"; "I5"; "T" ^ marker 12 ]));
  check "daemon readonly sealed detach cleans work dir"
    (ok "detach" [ "aux" ]
    && sealed_tmp_count () = tmp_baseline + 1);

  (* reload: mount file vanishes externally *)
  check "daemon re-attach sealed mount after detach"
    (ok "attach" [ "aux"; aux_sealed ]
    && ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
       = [ 1; 2; 4 ]);
  let aux_bytes = read_file aux_sealed in
  Unix.unlink aux_sealed;
  check "write with vanished sealed mount file errors io"
    (match
       call "row_put_qualified" [ "aux.notes"; "I6"; "Tgone" ]
     with
     | Error e -> e.D.kind = D.Io_error
     | Ok _ -> false);
  check "reload drops vanished mount visibly, cleans work dir"
    (call "attached" [] = Ok [ "0" ]
    && sealed_tmp_count () = tmp_baseline + 1
    && not (Sys.file_exists aux_sealed));
  write_file aux_sealed aux_bytes;
  check "restored sealed mount re-attaches with acked rows"
    (ok "attach" [ "aux"; aux_sealed ]
    && ids_of_payload (call "row_list_qualified" [ "aux.notes" ])
       = [ 1; 2; 4 ]
    && ok "detach" [ "aux" ]
    && sealed_tmp_count () = tmp_baseline + 1);
  ignore (call "close" []);
  Duck_serve.close_client c;
  clear_sealed_env ();

  (* ---- daemon: plaintext main, startup factor source ---- *)
  let main2 = Filename.concat dir "main2.duck" in
  seed_file main2 "t" [ (1, "main2-seed") ];
  Unix.putenv "OPENCODE_DUCK_KEY" pass_b;
  let sock2 = Filename.concat dir "plain_wrong.sock" in
  let _srv2 = start_server main2 sock2 4 in
  let cw = Duck_serve.connect sock2 in
  ignore (Duck_serve.call cw "hello" [ "1" ]);
  check "plaintext main + wrong startup key: unified refusal"
    (unified_refusal
       (Duck_serve.call cw "attach" [ "aux"; aux_sealed ])
    && Duck_serve.call cw "attached" [] = Ok [ "0" ]
    && sealed_tmp_count () = tmp_baseline + 1);
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  check "daemon factors are fixed at startup, env change ignored"
    (unified_refusal
       (Duck_serve.call cw "attach" [ "aux"; aux_sealed ]));
  ignore (Duck_serve.call cw "close" []);
  Duck_serve.close_client cw;

  let main3 = Filename.concat dir "main3.duck" in
  seed_file main3 "t" [ (1, "main3-seed") ];
  let sock3 = Filename.concat dir "plain_right.sock" in
  let _srv3 = start_server main3 sock3 4 in
  let cr = Duck_serve.connect sock3 in
  ignore (Duck_serve.call cr "hello" [ "1" ]);
  check "plaintext main + right startup key attaches sealed mount"
    (Duck_serve.call cr "attach" [ "aux"; aux_sealed ] = Ok []
    && ids_of_payload
         (Duck_serve.call cr "row_list_qualified" [ "aux.notes" ])
       = [ 1; 2; 4 ]);
  check "plaintext-main daemon sealed mount write seals before ack"
    (Duck_serve.call cr "row_put_qualified"
       [ "aux.notes"; "I5"; "T" ^ marker 13 ]
     = Ok []
    && not (contains (read_file aux_sealed) (marker 13))
    && sealed_file_ids dir aux_sealed "notes" = [ 1; 2; 4; 5 ]
    && Duck_serve.call cr "detach" [ "aux" ] = Ok []
    && sealed_tmp_count () = tmp_baseline + 1);
  ignore (Duck_serve.call cr "close" []);
  Duck_serve.close_client cr;
  clear_sealed_env ();

  (* serve return drops sealed mount work dirs *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let main4 = Filename.concat dir "main4.duck" in
  seed_file main4 "t" [ (1, "main4-seed") ];
  let sock4 = Filename.concat dir "plain_return.sock" in
  let srv4 = start_server main4 sock4 1 in
  let c4 = Duck_serve.connect sock4 in
  ignore (Duck_serve.call c4 "hello" [ "1" ]);
  check "attach sealed mount on returning server"
    (Duck_serve.call c4 "attach" [ "aux"; aux_sealed ] = Ok []
    && sealed_tmp_count () = tmp_baseline + 2);
  ignore (Duck_serve.call c4 "close" []);
  Duck_serve.close_client c4;
  let returned =
    let rec go n =
      if !srv4 <> None then true
      else if n = 0 then false
      else begin
        Unix.sleepf 0.01;
        go (n - 1)
      end
    in
    go 500
  in
  check "serve return cleans sealed mount work dir"
    (returned && sealed_tmp_count () = tmp_baseline + 1);
  clear_sealed_env ();

  Printf.printf "phase212: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

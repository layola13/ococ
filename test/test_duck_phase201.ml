(* Phase 201: sealed incremental journal encryption.
   Phase 197 resealed the whole file on every commit
   (O(file size) write amplification, fresh salt,
   atomic rename).  This phase appends one encrypted
   journal frame per commit instead: the sealed file
   is the DUCKDB8 envelope header + base records (the
   phase 197 whole-seal content) + append-only
   AES-256-GCM journal frames (independent nonce,
   sequence number, plaintext base length, MD5 of the
   delta inside the encrypted payload), fsynced before
   the ack.  Opening verifies the key against the
   verifier first, then replays the journal frames
   onto the base plaintext.  A torn trailing journal
   frame (crash mid-append, never acked) is discarded
   and truncated at daemon open, exactly like the
   plaintext DUCKDB journal torn tail; a complete
   frame that fails GCM/MD5/sequence/base-length
   checks, truncation into the base records, and
   wrong/missing factors are the one unified
   not-a-database refusal.  Journal growth past the
   compaction thresholds (1024 frames / 8 MiB, the
   plaintext journal defaults), a non-append work-file
   change (snapshot rewrite), or a single delta over
   8 MiB triggers a whole reseal (fresh salt) that
   resets the journal to zero.  Old base-only DUCKDB8
   files read as before and gain journal frames on
   their first append commit.  Plaintext files and
   none mode keep their phase 197 semantics.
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
      (Printf.sprintf "duck201-%s-%d" label (Unix.getpid ()))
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

let pass_a = "synthetic-passphrase-alpha-201"
let pass_b = "synthetic-passphrase-beta-201"
let marker = "PLAINTEXT-MARKER-201-do-not-leak"

let clear_sealed_env () =
  List.iter
    (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ]

let msg_of = function
  | Ok _ -> ""
  | Error (e : Duck_db.classified_error) -> e.message

let unified =
  "file is not a database (incorrect key, passphrase, or \
   machine binding)"

(* Deterministic incompressible-ish filler: chained MD5
   hex, so zlib cannot shrink the sealed base much and
   a whole reseal is visibly O(file size). *)
let filler seed len =
  let buf = Buffer.create len in
  let cur = ref seed in
  while Buffer.length buf < len do
    cur := Digest.to_hex (Digest.string !cur);
    Buffer.add_string buf !cur
  done;
  String.sub (Buffer.contents buf) 0 len

let seed_big_plain path =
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
  for i = 1 to 200 do
    must
      (Duck_db.insert_classified db "t"
         [ Duck_db.Text (Printf.sprintf "r%d" i);
           Duck_db.Text (filler (Printf.sprintf "seed-%d" i) 8192) ])
  done;
  must (Duck_db.save_classified db path)

let seed_small_plain path tag =
  let db = Duck_db.open_db () in
  let must = function
    | Ok () -> ()
    | Error e -> failwith e.Duck_db.message
  in
  (match Duck_db.kv_init db with Ok () -> () | Error m -> failwith m);
  must
    (Duck_db.kv_set_classified db ~now_ms:1000L "greeting"
       ("\"" ^ tag ^ "\""));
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

let serve_result result =
  ignore (wait_for (fun () -> !result <> None));
  match !result with Some r -> r | None -> failwith "serve stuck"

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

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  clear_sealed_env ();
  let dir = tmpdir "main" in
  let plain = Filename.concat dir "plain.duck" in
  seed_big_plain plain;
  let plain_bytes = read_file plain in
  let sealed_path = Filename.concat dir "sealed.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.User_key
       ~passphrase:(Some pass_a) ~machine_id:None ~iters:1000
       plain sealed_path
   with
   | Ok () -> ()
   | Error e -> failwith e.Duck_db.message);
  let base_stat = Unix.stat sealed_path in
  Printf.printf
    "phase201 fixture: plain=%d sealed-base=%d bytes\n%!"
    (String.length plain_bytes) base_stat.Unix.st_size;
  (* ---- red fixture: small commits must append, not
     reseal the whole file ---- *)
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let sock = Filename.concat dir "s.sock" in
  let result = serve_one sealed_path sock in
  let client = Duck_serve.connect sock in
  ignore (Duck_serve.call client "hello" [ "1" ]);
  let prev = ref (Unix.stat sealed_path) in
  let growths = ref [] in
  let inodes_same = ref true in
  let t0 = Unix.gettimeofday () in
  for i = 1 to 5 do
    (match
       Duck_serve.call client "kv_set"
         [ Printf.sprintf "small-%d" i;
           Printf.sprintf "\"v%d\"" i ]
     with
     | Ok _ -> ()
     | Error e -> failwith e.Duck_db.message);
    let st = Unix.stat sealed_path in
    growths := (st.Unix.st_size - !prev.Unix.st_size) :: !growths;
    if st.Unix.st_ino <> base_stat.Unix.st_ino then
      inodes_same := false;
    prev := st
  done;
  let elapsed = Unix.gettimeofday () -. t0 in
  (try ignore (Duck_serve.call client "close" [])
   with Unix.Unix_error _ -> ());
  (try Duck_serve.close_client client
   with Unix.Unix_error _ -> ());
  ignore (serve_result result);
  let growths = List.rev !growths in
  Printf.printf
    "phase201 fixture: 5 small commits growths=%s \
     inode-stable=%b elapsed=%.3fs final=%d\n%!"
    (String.concat "," (List.map string_of_int growths))
    !inodes_same elapsed !prev.Unix.st_size;
  check "small commits append in place (inode stable)"
    !inodes_same;
  check "small commit growth bounded (<4KiB each)"
    (List.for_all (fun g -> g > 0 && g < 4096) growths);
  check "sealed marker still hidden after commits"
    (not (contains (read_file sealed_path) marker));
  (* reopen: acked writes replay *)
  let result = serve_one sealed_path sock in
  let reply = client_ops sock [ ("kv_get", [ "small-5" ]) ] in
  check "reopen replays journal writes"
    (reply = Ok [ "1"; "\"v5\"" ]
    && serve_result result = Ok ());
  (* ---- journal structure / replay / wrong key ---- *)
  let journaled = read_file sealed_path in
  let info =
    match Duck_sealed.info_bytes journaled with
    | Ok i -> i
    | Error e -> failwith e.Duck_db.message
  in
  check "info counts 5 journal frames, no torn tail"
    (info.Duck_sealed.info_journal_frames = 5
    && info.Duck_sealed.info_torn_bytes = 0
    && info.Duck_sealed.info_journal_bytes = 5 * 139
    && info.Duck_sealed.info_frames > 0);
  check "old base-only file upgraded in place (base kept)"
    (match
       Duck_sealed.unseal_bytes_meta ~passphrase:(Some pass_a)
         ~machine_id:None journaled
     with
     | Ok (plain, meta) ->
         meta.Duck_sealed.jm_base_bytes = base_stat.Unix.st_size
         && meta.Duck_sealed.jm_journal_frames = 5
         && contains plain "small-5"
     | Error _ -> false);
  check "wrong key on journaled file unified"
    (msg_of
       (Duck_sealed.unseal_bytes ~passphrase:(Some pass_b)
          ~machine_id:None journaled)
     = unified);
  (* ---- tamper: complete frame / sequence ---- *)
  let flip data pos =
    let b = Bytes.of_string data in
    Bytes.set b pos
      (Char.chr (Char.code (Bytes.get b pos) lxor 1));
    Bytes.to_string b
  in
  check "tampered journal frame unified"
    (msg_of
       (Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
          ~machine_id:None
          (flip journaled (String.length journaled - 1)))
     = unified);
  let last_frame_start =
    String.length journaled - 139
  in
  check "tampered journal sequence unified"
    (msg_of
       (Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
          ~machine_id:None (flip journaled (last_frame_start + 12)))
     = unified);
  let tampered_path = Filename.concat dir "tampered.duck" in
  write_file tampered_path
    (flip journaled (String.length journaled - 1));
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let result = serve_one tampered_path sock in
  check "daemon refuses tampered journal unified"
    (msg_of (serve_result result) = unified
    && not (Sys.file_exists sock));
  (* ---- torn tail: discard + truncate + keep serving ---- *)
  let torn_path = Filename.concat dir "torn.duck" in
  write_file torn_path
    (String.sub journaled 0 (String.length journaled - 10));
  check "torn tail unseals to last complete frame"
    (match
       Duck_sealed.unseal_bytes_meta ~passphrase:(Some pass_a)
         ~machine_id:None (read_file torn_path)
     with
     | Ok (plain, meta) ->
         meta.Duck_sealed.jm_journal_frames = 4
         && meta.Duck_sealed.jm_torn_bytes = 129
         && contains plain "small-4"
         && not (contains plain "small-5")
     | Error _ -> false);
  let result = serve_one torn_path sock in
  let reply = client_ops sock [ ("kv_get", [ "small-4" ]) ] in
  check "daemon recovers torn tail, acked writes survive"
    (reply = Ok [ "1"; "\"v4\"" ]
    && serve_result result = Ok ()
    && (Unix.stat torn_path).Unix.st_size
       = String.length journaled - 139);
  let result = serve_one torn_path sock in
  let reply =
    client_ops sock
      [ ("kv_set", [ "after-torn"; "\"yes\"" ]);
        ("kv_get", [ "after-torn" ]) ]
  in
  check "write after torn recovery appends cleanly"
    (reply = Ok [ "1"; "\"yes\"" ]
    && serve_result result = Ok ());
  let result = serve_one torn_path sock in
  let reply = client_ops sock [ ("kv_get", [ "after-torn" ]) ] in
  check "post-recovery write replays on reopen"
    (reply = Ok [ "1"; "\"yes\"" ]
    && serve_result result = Ok ());
  (* truncation into the base records: unified *)
  check "truncation into base unified"
    (msg_of
       (Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
          ~machine_id:None (String.sub journaled 0 1000))
     = unified);
  clear_sealed_env ();
  (* ---- session API: append / zero-delta / compaction ---- *)
  let small = Filename.concat dir "small.duck" in
  seed_small_plain small marker;
  let small_plain = read_file small in
  let sess_path = Filename.concat dir "sess.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.User_key
       ~passphrase:(Some pass_a) ~machine_id:None ~iters:1000
       small sess_path
   with
   | Ok () -> ()
   | Error e -> failwith e.Duck_db.message);
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let session =
    match Duck_sealed.open_session sess_path with
    | Ok (Some s) -> s
    | _ -> failwith "open_session"
  in
  check "default journal limits 1024 frames / 8MiB"
    (Duck_sealed.journal_compaction_limits session
     = (1024, 8 * 1024 * 1024));
  let append_work delta =
    let oc =
      open_out_gen
        [ Open_append; Open_binary ] 0o600
        (Duck_sealed.session_work_path session)
    in
    Fun.protect
      ~finally:(fun () -> close_out_noerr oc)
      (fun () -> output_string oc delta)
  in
  let commit () =
    match Duck_sealed.commit_work session sess_path with
    | Ok () -> ()
    | Error e -> failwith e.Duck_db.message
  in
  let delta1 = "\xff\xff\xff\xffdelta-one-201" in
  let size0 = (Unix.stat sess_path).Unix.st_size in
  append_work delta1;
  commit ();
  check "session append grows by delta + 77 frame overhead"
    ((Unix.stat sess_path).Unix.st_size
     = size0 + String.length delta1 + 77
    && Duck_sealed.session_journal_stats session
       = (1, String.length delta1 + 77));
  check "session journal replay byte-identical"
    (Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
       ~machine_id:None (read_file sess_path)
     = Ok (small_plain ^ delta1));
  let size1 = (Unix.stat sess_path).Unix.st_size in
  let ino1 = (Unix.stat sess_path).Unix.st_ino in
  commit ();
  check "zero-delta commit writes nothing"
    ((Unix.stat sess_path).Unix.st_size = size1
    && (Unix.stat sess_path).Unix.st_ino = ino1);
  (* frame-count compaction *)
  Duck_sealed.set_journal_compaction_limits session
    ~max_frames:2 ~max_bytes:(8 * 1024 * 1024);
  let delta2 = "\xff\xff\xff\xffdelta-two-201" in
  append_work delta2;
  commit ();
  check "second frame appended under limit"
    (fst (Duck_sealed.session_journal_stats session) = 2);
  let delta3 = "\xff\xff\xff\xffdelta-three-201" in
  append_work delta3;
  commit ();
  check "frame limit compacts: journal reset, inode moves"
    (Duck_sealed.session_journal_stats session = (0, 0)
    && (Unix.stat sess_path).Unix.st_ino <> ino1
    && Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
         ~machine_id:None (read_file sess_path)
       = Ok (small_plain ^ delta1 ^ delta2 ^ delta3));
  (* byte-limit compaction *)
  Duck_sealed.set_journal_compaction_limits session
    ~max_frames:1024 ~max_bytes:10;
  let delta4 = "\xff\xff\xff\xffdelta-four-201" in
  append_work delta4;
  commit ();
  check "frame appended before byte limit crossed"
    (fst (Duck_sealed.session_journal_stats session) = 1);
  let delta5 = "\xff\xff\xff\xffdelta-five-201" in
  append_work delta5;
  commit ();
  check "byte limit compacts on next commit"
    (Duck_sealed.session_journal_stats session = (0, 0)
    && Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
         ~machine_id:None (read_file sess_path)
       = Ok
           (small_plain ^ delta1 ^ delta2 ^ delta3 ^ delta4
           ^ delta5));
  (* non-append work change (snapshot rewrite) reseals *)
  Duck_sealed.set_journal_compaction_limits session
    ~max_frames:1024 ~max_bytes:(8 * 1024 * 1024);
  let delta6 = "\xff\xff\xff\xffdelta-six-201" in
  append_work delta6;
  commit ();
  let small2 = Filename.concat dir "small2.duck" in
  seed_small_plain small2 "replacement-201";
  let small2_plain = read_file small2 in
  let work_tmp =
    Duck_sealed.session_work_path session ^ ".new"
  in
  write_file work_tmp small2_plain;
  Unix.rename work_tmp (Duck_sealed.session_work_path session);
  commit ();
  check "snapshot rewrite reseals, journal reset"
    (Duck_sealed.session_journal_stats session = (0, 0)
    && Duck_sealed.unseal_bytes ~passphrase:(Some pass_a)
         ~machine_id:None (read_file sess_path)
       = Ok small2_plain);
  Duck_sealed.cleanup_session session;
  clear_sealed_env ();
  (* ---- none mode journal ---- *)
  let none_path = Filename.concat dir "none.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.None_mode
       ~passphrase:None ~machine_id:None small none_path
   with
   | Ok () -> ()
   | Error e -> failwith e.Duck_db.message);
  let none_session =
    match Duck_sealed.open_session none_path with
    | Ok (Some s) -> s
    | _ -> failwith "open_session none"
  in
  let oc =
    open_out_gen [ Open_append; Open_binary ] 0o600
      (Duck_sealed.session_work_path none_session)
  in
  output_string oc delta1;
  close_out oc;
  (match Duck_sealed.commit_work none_session none_path with
   | Ok () -> ()
   | Error e -> failwith e.Duck_db.message);
  check "none mode journal appends and replays"
    (Duck_sealed.session_journal_stats none_session
     = (1, String.length delta1 + 49)
    && Duck_sealed.unseal_bytes ~passphrase:None
         ~machine_id:None (read_file none_path)
       = Ok (small_plain ^ delta1));
  Duck_sealed.cleanup_session none_session;
  check "none mode tampered delta caught by checksum"
    (msg_of
       (Duck_sealed.unseal_bytes ~passphrase:None
          ~machine_id:None
          (flip (read_file none_path)
             (String.length (read_file none_path) - 1)))
     = unified);
  (* ---- kill -9 daemon: acked write survives ---- *)
  let kill_path = Filename.concat dir "kill.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.User_key
       ~passphrase:(Some pass_a) ~machine_id:None ~iters:1000
       small kill_path
   with
   | Ok () -> ()
   | Error e -> failwith e.Duck_db.message);
  Unix.putenv "OPENCODE_DUCK_KEY" pass_a;
  let kill_sock = Filename.concat dir "kill.sock" in
  let child =
    match Unix.fork () with
    | 0 ->
        ignore
          (Duck_serve.serve ~db_path:kill_path
             ~socket_path:kill_sock ~busy_timeout_ms:0
             ~max_clients:max_int
             ~install_signal_handlers:true ());
        Unix._exit 0
    | pid -> pid
  in
  ignore (wait_for (fun () -> Sys.file_exists kill_sock));
  let reply =
    client_ops kill_sock
      [ ("kv_set", [ "acked-201"; "\"survives\"" ]) ]
  in
  Unix.kill child Sys.sigkill;
  ignore (Unix.waitpid [] child);
  (* clean the killed daemon's private work dir *)
  (try
     Array.iter
       (fun name ->
         if
           contains name
             (Printf.sprintf ".duck-sealed-%d-" child)
         then begin
           let d = Filename.concat "/dev/shm" name in
           (try
              Array.iter
                (fun f ->
                  try Unix.unlink (Filename.concat d f)
                  with Unix.Unix_error _ -> ())
                (Sys.readdir d)
            with Sys_error _ -> ());
           try Unix.rmdir d with Unix.Unix_error _ -> ()
         end)
       (Sys.readdir "/dev/shm")
   with Sys_error _ -> ());
  let result = serve_one kill_path sock in
  let reply2 = client_ops sock [ ("kv_get", [ "acked-201" ]) ] in
  check "kill -9 after ack: write survives reopen"
    (reply = Ok []
    && reply2 = Ok [ "1"; "\"survives\"" ]
    && serve_result result = Ok ());
  (* ---- CLI info/unseal over journaled file ---- *)
  check "cli sealed-info on journaled file"
    (Duck_cli.run [ "sealed-info"; sealed_path ] = 0);
  let export_path = Filename.concat dir "export.duck" in
  check "cli unseal exports replayed plaintext"
    (Duck_cli.run [ "unseal"; sealed_path; export_path ] = 0
    && contains (read_file export_path) "small-5"
    && String.sub (read_file export_path) 0 8 <> "DUCKDB8\n");
  clear_sealed_env ();
  (* ---- plaintext compat unchanged ---- *)
  let result = serve_one small sock in
  let reply =
    client_ops sock
      [ ("kv_set", [ "plain-201"; "\"yes\"" ]);
        ("kv_get", [ "plain-201" ]) ]
  in
  check "plaintext file stays plaintext"
    (reply = Ok [ "1"; "\"yes\"" ]
    && serve_result result = Ok ()
    && String.sub (read_file small) 0 8 <> "DUCKDB8\n");
  Printf.printf "phase201: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

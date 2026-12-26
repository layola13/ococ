(* Phase 220: memory -- baseline composition, batch
   frame copies, sealed streaming.  The standalone duck
   binary localises its symbols (version script) and
   dlopens libcrypto/libz on first sealed use; frame
   codec and batch parsing stop copying whole frames;
   sealed seal/unseal/info stream record-by-record
   instead of peaking at many times the file size.
   These fixtures pin the semantics that must not move:
   incremental MD5 equals Digest, stream-sealed files
   unseal through the bytes API and vice versa, chunked
   base records reconstruct byte-identically, wrong
   factors and tampering refuse classified with the
   destination untouched, torn journal tails recover,
   info_file agrees with info_bytes, and batch error
   order (structural, count, batchable) is preserved.
   Synthetic data only. *)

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

let must = function
  | Ok () -> ()
  | Error e -> failwith e.D.message

let diec = function Ok x -> x | Error e -> failwith e.D.message

let kind_of = function
  | Ok _ -> "ok"
  | Error (e : D.classified_error) -> D.error_kind_to_string e.kind

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck220-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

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

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  (* ---- incremental MD5 equals Digest ---- *)
  let md5_of_chunks chunks =
    match S.md5_init () with
    | None -> None
    | Some ctx ->
        List.iter (fun c -> ignore (S.md5_update ctx c)) chunks;
        S.md5_final ctx
  in
  check "md5 empty equals Digest"
    (md5_of_chunks [] = Some (Digest.string ""));
  check "md5 chunked equals Digest"
    (let data = String.make 100000 'y' ^ "tail" in
     md5_of_chunks
       [ String.sub data 0 1;
         String.sub data 1 65535;
         String.sub data 65536 (String.length data - 65536) ]
     = Some (Digest.string data));
  check "md5 double final refused"
    (match S.md5_init () with
     | None -> true
     | Some ctx ->
         ignore (S.md5_update ctx "x");
         ignore (S.md5_final ctx);
         S.md5_final ctx = None);
  (* ---- synthetic database with a >64KiB unit ---- *)
  let plain_path = Filename.concat dir "plain.duck" in
  let seed = D.open_db () in
  must (D.create_table_classified seed "t" [ "id"; "body" ]);
  for i = 0 to 1999 do
    must
      (D.insert_classified seed "t"
         [ D.Text (Printf.sprintf "k%08d" i);
           D.Text (String.make 190 'x') ])
  done;
  must
    (D.insert_classified seed "t"
       [ D.Text "big"; D.Text (String.make 200000 'z') ]);
  must (D.save_classified seed plain_path);
  let plain = read_file plain_path in
  check "fixture plain is sizable" (String.length plain > 500000);
  (* ---- seal_file streams; bytes API unseals it ---- *)
  let sealed_path = Filename.concat dir "sealed.duck" in
  must
    (S.seal_file ~mode:S.User_key ~passphrase:(Some "pw220")
       ~machine_id:None ~iters:1000 plain_path sealed_path);
  let sealed = read_file sealed_path in
  check "stream-sealed is DUCKDB8" (S.is_sealed_bytes sealed);
  check "stream-sealed unseals via bytes API byte-identical"
    (S.unseal_bytes ~passphrase:(Some "pw220") ~machine_id:None
       sealed
     = Ok plain);
  (* ---- bytes-sealed unseals via unseal_file ---- *)
  let sealed2 =
    diec
      (S.seal_bytes ~mode:S.User_key ~passphrase:(Some "pw220")
         ~machine_id:None ~iters:1000 plain)
  in
  let sealed2_path = Filename.concat dir "sealed2.duck" in
  write_file sealed2_path sealed2;
  let round_path = Filename.concat dir "round.duck" in
  must
    (S.unseal_file ~passphrase:(Some "pw220") ~machine_id:None
       sealed2_path round_path);
  check "bytes-sealed unseals via file byte-identical"
    (read_file round_path = plain);
  (* ---- in-place seal/unseal ---- *)
  let inplace = Filename.concat dir "inplace.duck" in
  write_file inplace plain;
  must
    (S.seal_file ~mode:S.Machine ~passphrase:None
       ~machine_id:(Some "synthetic-220") ~iters:1000 inplace
       inplace);
  check "in-place seal sealed" (S.is_sealed_bytes (read_file inplace));
  must
    (S.unseal_file ~passphrase:None
       ~machine_id:(Some "synthetic-220") inplace inplace);
  check "in-place unseal byte-identical" (read_file inplace = plain);
  (* ---- wrong factor: classified, dst untouched ---- *)
  let dst = Filename.concat dir "dst.duck" in
  write_file dst "sentinel";
  check "wrong key unseal_file corrupt"
    (kind_of
       (S.unseal_file ~passphrase:(Some "wrong") ~machine_id:None
          sealed_path dst)
     = "corrupt");
  check "wrong key leaves dst untouched" (read_file dst = "sentinel");
  check "wrong key leaves src untouched"
    (read_file sealed_path = sealed);
  (* ---- tamper in a base record refuses ---- *)
  let tampered = Bytes.of_string sealed in
  let flip_at = Bytes.length tampered / 2 in
  Bytes.set tampered flip_at
    (Char.chr (Char.code (Bytes.get tampered flip_at) lxor 0xff));
  let tampered_path = Filename.concat dir "tampered.duck" in
  write_file tampered_path (Bytes.unsafe_to_string tampered);
  check "tampered base record unseal_file corrupt"
    (kind_of
       (S.unseal_file ~passphrase:(Some "pw220") ~machine_id:None
          tampered_path dst)
     = "corrupt");
  check "tamper leaves dst untouched" (read_file dst = "sentinel");
  (* ---- seal refusals ---- *)
  check "seal already-sealed refused other"
    (kind_of
       (S.seal_file ~mode:S.User_key ~passphrase:(Some "pw220")
          ~machine_id:None sealed_path dst)
     = "other");
  let notduck = Filename.concat dir "notduck.bin" in
  write_file notduck "hello world, not a database";
  check "seal non-duck refused other"
    (kind_of
       (S.seal_file ~mode:S.User_key ~passphrase:(Some "pw220")
          ~machine_id:None notduck dst)
     = "other");
  check "seal refusals leave dst untouched"
    (read_file dst = "sentinel");
  (* ---- plaintext passthrough ---- *)
  must
    (S.unseal_file ~passphrase:None ~machine_id:None plain_path dst);
  check "unseal plaintext passthrough byte-identical"
    (read_file dst = plain);
  (* ---- info_file agrees with info_bytes ---- *)
  let info_f = diec (S.info_file sealed_path) in
  let info_b = diec (S.info_bytes sealed) in
  check "info_file equals info_bytes"
    (info_f = info_b && info_f.S.info_mode = Some S.User_key);
  check "info_file plaintext"
    (let i = diec (S.info_file plain_path) in
     i.S.info_mode = None
     && i.S.info_bytes = String.length plain);
  check "info_file missing is io"
    (kind_of (S.info_file (Filename.concat dir "missing.duck"))
     = "io");
  (* chunked records: more frames than duck units would
     suggest for a >500KB file at 64KiB per record *)
  check "base records chunked at 64KiB"
    (info_f.S.info_frames
     >= String.length plain / 65536);
  (* ---- session: journal append + torn tail recovery
     through the streaming open ---- *)
  let sess_path = Filename.concat dir "sess.duck" in
  write_file sess_path sealed;
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "user-key";
  Unix.putenv "OPENCODE_DUCK_KEY" "pw220";
  let session =
    match diec (S.open_session sess_path) with
    | Some s -> s
    | None -> failwith "expected sealed session"
  in
  let work = S.session_work_path session in
  let db = diec (D.load_classified work) in
  check "streaming open row count" (D.table_row_count db "t" = 2001);
  must
    (D.insert_classified db "t"
       [ D.Text "after"; D.Text "journal" ]);
  must (D.save_classified db work);
  must (S.commit_work session sess_path);
  let journaled = read_file sess_path in
  check "journal frame appended"
    (String.length journaled > String.length sealed);
  let info_j = diec (S.info_file sess_path) in
  check "info_file journal frames"
    (info_j.S.info_journal_frames = 1
     && info_j.S.info_torn_bytes = 0);
  (* torn tail: truncate mid journal frame, reopen *)
  let torn_path = Filename.concat dir "torn.duck" in
  write_file torn_path
    (String.sub journaled 0 (String.length journaled - 5));
  let session2 =
    match diec (S.open_session torn_path) with
    | Some s -> s
    | None -> failwith "expected sealed session (torn)"
  in
  let db2 = diec (D.load_classified (S.session_work_path session2)) in
  check "torn journal tail dropped, base rows intact"
    (D.table_row_count db2 "t" = 2001);
  S.cleanup_session session;
  S.cleanup_session session2;
  Unix.putenv "OPENCODE_DUCK_SEALED_MODE" "";
  Unix.putenv "OPENCODE_DUCK_KEY" "";
  (* ---- batch two-pass error order via in-process daemon ---- *)
  let dpath = Filename.concat dir "daemon.duck" in
  let sock = Filename.concat dir "daemon.sock" in
  let server_result = ref None in
  let _server =
    Thread.create
      (fun () ->
        server_result :=
          Some
            (Duck_serve.serve ~db_path:dpath ~socket_path:sock
               ~busy_timeout_ms:0 ~max_clients:1 ()))
      ()
  in
  let rec wait_socket n =
    if Sys.file_exists sock then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      wait_socket (n - 1)
    end
  in
  check "daemon socket up" (wait_socket 500);
  let c = Duck_serve.connect sock in
  ignore (Duck_serve.call c "hello" [ "1" ]);
  ignore (Duck_serve.call c "create_table" [ "t"; "id"; "body" ]);
  let batch args = Duck_serve.call c "batch" args in
  check "batch ok two-pass"
    (match
       batch
         [ "2"; "row_put"; "3"; "t"; "Tk1"; "Tv1"; "row_put"; "3";
           "t"; "Tk2"; "Tv2" ]
     with
     | Ok [ "2"; "0"; "0" ] -> true
     | _ -> false);
  check "batch count mismatch"
    (match batch [ "3"; "row_put"; "3"; "t"; "Tk3"; "Tv3" ] with
     | Error e -> e.D.message = "batch count mismatch"
     | Ok _ -> false);
  check "batch not-batchable after count ok"
    (match batch [ "1"; "shutdown"; "0" ] with
     | Error e ->
         e.D.message = "batch sub-op not allowed (lifecycle/batch)"
     | Ok _ -> false);
  check "batch structural error beats batchable"
    (match batch [ "2"; "shutdown"; "0"; "row_put"; "3"; "t" ] with
     | Error e -> e.D.message = "truncated batch frame"
     | Ok _ -> false);
  check "batch bad argc"
    (match batch [ "1"; "row_put"; "x" ] with
     | Error e -> e.D.message = "bad batch count: x"
     | Ok _ -> false);
  check "batch empty"
    (match batch [] with
     | Error e -> e.D.message = "empty batch frame"
     | Ok _ -> false);
  check "batch rows landed"
    (match Duck_serve.call c "row_list" [ "t" ] with
     | Ok [ "2"; "2"; "Tk1"; "Tv1"; "Tk2"; "Tv2" ] -> true
     | _ -> false);
  ignore (Duck_serve.call c "close" []);
  Duck_serve.close_client c;
  Printf.printf "phase220: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

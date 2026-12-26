(* Duck_db bounded engine + kv + persistence.
   Phase 200: formerly a standalone orphan (never in
   dune); it mentions no removed backend names, so it
   joins dune as-is apart from the library open. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let is_error = function Error _ -> true | Ok _ -> false

(* phase 24: raw-layer FK enforcement needs parent rows seeded,
   as real callers ensure them first *)
let seed_session db id =
  ignore (Duck_domain.session_v2_init db);
  ignore
    (Duck_domain.session_v2_upsert db
       (Duck_db.Text id :: List.init 36 (fun _ -> Duck_db.Null)))

let seed_project db id =
  ignore (Duck_domain.project_init db);
  ignore (Duck_domain.project_ensure db ~id ~worktree:"/work" ~now_ms:1L)

let () =
  let db = Duck_db.open_db () in
  check "kv_init" (Duck_db.kv_init db = Ok ());
  check "kv_init idempotent" (Duck_db.kv_init db = Ok ());
  check "get miss" (Duck_db.kv_get db "a" = None);
  check "set a"
    (Duck_db.kv_set db ~now_ms:1000L "a" "{\"x\":1}" = Ok ());
  check "get a" (Duck_db.kv_get db "a" = Some "{\"x\":1}");
  check "set replace"
    (Duck_db.kv_set db ~now_ms:2000L "a" "{\"x\":2}" = Ok ());
  check "get replaced" (Duck_db.kv_get db "a" = Some "{\"x\":2}");
  ignore (Duck_db.kv_set db ~now_ms:2000L "ab" "1");
  ignore (Duck_db.kv_set db ~now_ms:2000L "b" "2");
  check "prefix scan order"
    (Duck_db.kv_scan_prefix db "a" = [ ("a", "{\"x\":2}"); ("ab", "1") ]);
  check "delete" (Duck_db.kv_delete db "ab" = Ok 1);
  check "delete gone" (Duck_db.kv_get db "ab" = None);
  (* phase 2 widened bounds: KB values and hundreds of rows fit *)
  let big = String.make 10000 'x' in
  check "10KB value accepted"
    (Duck_db.kv_set db ~now_ms:1L "big" big = Ok ());
  check "10KB value roundtrip" (Duck_db.kv_get db "big" = Some big);
  check "64KiB value accepted"
    (Duck_db.kv_set db ~now_ms:1L "max" (String.make 65536 'y') = Ok ());
  (* phase 6 widened cell bound: 1 MiB *)
  check "1MiB value accepted"
    (Duck_db.kv_set db ~now_ms:1L "mib" (String.make 1048576 'y') = Ok ());
  check "over 16MiB rejected (phase 35)"
    (is_error
       (Duck_db.kv_set db ~now_ms:1L "over" (String.make (Duck_db.max_cell_bytes + 1) 'y')));
  check "rejected replace keeps old row"
    (is_error
       (Duck_db.kv_set db ~now_ms:1L "big" (String.make (Duck_db.max_cell_bytes + 1) 'z'))
     && Duck_db.kv_get db "big" = Some big);
  check "41 columns rejected"
    (is_error
       (Duck_db.create_table db "wide"
          (List.init 41 (fun i -> "c" ^ string_of_int i))));
  check "40 columns accepted"
    (Duck_db.create_table db "wide40"
       (List.init 40 (fun i -> "c" ^ string_of_int i))
     = Ok ());
  let db2 = Duck_db.open_db () in
  ignore (Duck_db.kv_init db2);
  let rec fill i =
    if i < 500 then begin
      ignore
        (Duck_db.kv_set db2 ~now_ms:1L (Printf.sprintf "k%04d" i) "v");
      fill (i + 1)
    end
  in
  fill 0;
  check "500 rows fit" (Duck_db.kv_get db2 "k0499" = Some "v");
  check "scan 500" (List.length (Duck_db.kv_scan_prefix db2 "k") = 500);
  (* persistence: save / reopen / overwrite / delete persists *)
  (* Filename.temp_dir is OCaml 5.x; 4.14.1 build needs this form *)
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duckdb-%d" (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error (Unix.EEXIST, _, _) -> ());
  let path = Filename.concat dir "test.duckdb" in
  check "open_file fresh"
    (match Duck_db.open_file path with
     | Ok d -> Duck_db.kv_get d "a" = None
     | Error _ -> false);
  ignore (Duck_db.kv_set db ~now_ms:3000L "bin" "a\000b\nc\255");
  check "save" (Duck_db.save db path = Ok ());
  check "no tmp left" (not (Sys.file_exists (path ^ ".tmp")));
  check "mode 0600"
    ((Unix.stat path).Unix.st_perm land 0o777 = 0o600);
  (match Duck_db.open_file path with
   | Error _ -> check "reopen" false
   | Ok d ->
       check "reopen get" (Duck_db.kv_get d "a" = Some "{\"x\":2}");
       check "reopen big" (Duck_db.kv_get d "big" = Some big);
       check "reopen binary value"
         (Duck_db.kv_get d "bin" = Some "a\000b\nc\255");
       check "reopen scan"
         (Duck_db.kv_scan_prefix d "a" = [ ("a", "{\"x\":2}") ]);
       ignore (Duck_db.kv_delete d "a");
       ignore (Duck_db.kv_set d ~now_ms:4000L "new" "n");
       check "save again" (Duck_db.save d path = Ok ()));
  (match Duck_db.load path with
   | Error _ -> check "reload" false
   | Ok d ->
       check "delete persisted" (Duck_db.kv_get d "a" = None);
       check "insert persisted" (Duck_db.kv_get d "new" = Some "n"));
  (* corrupt files: honest error, nothing loaded *)
  let corrupt_path = Filename.concat dir "corrupt.duckdb" in
  let write_file p s =
    let oc = open_out_bin p in
    output_string oc s;
    close_out oc
  in
  let read_file p =
    let ic = open_in_bin p in
    let s = In_channel.input_all ic in
    close_in ic;
    s
  in
  let good = read_file path in
  write_file corrupt_path (String.sub good 0 (String.length good / 2));
  check "truncated rejected" (is_error (Duck_db.load corrupt_path));
  let flipped = Bytes.of_string good in
  Bytes.set flipped 20 (Char.chr (Char.code (Bytes.get flipped 20) lxor 1));
  write_file corrupt_path (Bytes.to_string flipped);
  check "bitflip rejected" (is_error (Duck_db.load corrupt_path));
  write_file corrupt_path "not a duck db at all........";
  check "garbage rejected" (is_error (Duck_db.load corrupt_path));
  write_file corrupt_path "";
  check "empty rejected" (is_error (Duck_db.load corrupt_path));
  check "open_file corrupt is error not empty db"
    (is_error (Duck_db.open_file corrupt_path));
  check "load missing is error"
    (is_error (Duck_db.load (Filename.concat dir "nope.duckdb")));
  check "save to bad dir is error"
    (is_error (Duck_db.save db (Filename.concat dir "no/such/dir/x.duckdb")));
  (* many-row persistence roundtrip *)
  let path2 = Filename.concat dir "many.duckdb" in
  check "save 500 rows" (Duck_db.save db2 path2 = Ok ());
  (match Duck_db.load path2 with
   | Error _ -> check "load 500 rows" false
   | Ok d ->
       check "load 500 rows"
         (List.length (Duck_db.kv_scan_prefix d "k") = 500));

  (* ---- phase 7: DUCKDB2 append-only log ---- *)
  let path3 = Filename.concat dir "log.duckdb" in
  let db3 = Duck_db.open_db () in
  ignore (Duck_db.kv_init db3);
  ignore (Duck_domain.machine_init db3);
  ignore (Duck_domain.permission_init db3);
  ignore (Duck_db.event_sequence_init db3);
  ignore (Duck_domain.session_message_init db3);
  seed_project db3 "proj";
  seed_session db3 "sess";
  ignore (Duck_db.kv_set db3 ~now_ms:1L "k1" "v1");
  ignore (Duck_db.kv_set db3 ~now_ms:1L "k2" "v2");
  check "log snapshot save" (Duck_db.save db3 path3 = Ok ());
  let size1 = (Unix.stat path3).Unix.st_size in
  let ino1 = (Unix.stat path3).Unix.st_ino in
  ignore (Duck_db.kv_set db3 ~now_ms:2L "k3" "v3");
  check "log append save" (Duck_db.save db3 path3 = Ok ());
  let size2 = (Unix.stat path3).Unix.st_size in
  check "append grows by one record only"
    (size2 > size1 && size2 - size1 < 512);
  check "append keeps inode (no rewrite)"
    ((Unix.stat path3).Unix.st_ino = ino1);
  check "no-op save keeps size"
    (Duck_db.save db3 path3 = Ok ()
     && (Unix.stat path3).Unix.st_size = size2);
  (* mixed ops replay: replace / delete / update paths *)
  ignore (Duck_db.kv_set db3 ~now_ms:3L "k1" "v1b");
  ignore (Duck_db.kv_delete db3 "k2");
  ignore (Duck_domain.machine_insert_ignore db3 ~now_ms:1L "m1");
  ignore (Duck_domain.machine_set_key db3 "m1" "secret");
  ignore
    (Duck_domain.permission_insert_ignore db3
       { Duck_domain.p_id = "p1"; p_project_id = "proj"; p_action = "a";
         p_resource = "r"; p_created = 1L; p_updated = 1L });
  ignore
    (Duck_domain.permission_update db3 ~id:"p1" ~action:"a2"
       ~resource:"r2" ~now_ms:5L);
  ignore (Duck_db.event_sequence_append db3 "agg" (Some "owner"));
  ignore (Duck_db.event_sequence_append db3 "agg" (Some "owner"));
  ignore
    (Duck_domain.session_message_append db3 ~id:"s1" ~session_id:"sess"
       ~type_:"user" ~created:1L ~data:"{}");
  ignore
    (Duck_domain.session_message_update db3 ~session_id:"sess" ~id:"s1"
       ~type_:"assistant" ~updated:9L ~data:"{\"x\":1}");
  check "log mixed save" (Duck_db.save db3 path3 = Ok ());
  (match Duck_db.load path3 with
   | Error _ -> check "log replay load" false
   | Ok d ->
       check "replay kv replace" (Duck_db.kv_get d "k1" = Some "v1b");
       check "replay kv delete" (Duck_db.kv_get d "k2" = None);
       check "replay kv append" (Duck_db.kv_get d "k3" = Some "v3");
       check "replay machine key"
         (Duck_domain.machine_all d = [ ("m1", Some "secret") ]);
       check "replay permission update"
         (match Duck_domain.permission_list d "proj" with
          | [ p ] -> p.Duck_domain.p_action = "a2" && p.p_updated = 5L
          | _ -> false);
       check "replay event seq"
         (Duck_db.event_sequence_get d "agg" = Some (1, Some "owner"));
       check "replay session_message update"
         (match Duck_domain.session_message_get d "s1" with
          | Some r -> r.Duck_db.sm_type = "assistant" && r.sm_updated = 9L
          | None -> false));
  (* insertion order survives snapshot + log (phase 6 flip fixed) *)
  let path4 = Filename.concat dir "order.duckdb" in
  let db4 = Duck_db.open_db () in
  ignore (Duck_domain.machine_init db4);
  List.iter
    (fun id -> ignore (Duck_domain.machine_insert_ignore db4 ~now_ms:1L id))
    [ "a"; "b"; "c" ];
  ignore (Duck_db.save db4 path4);
  ignore (Duck_domain.machine_insert_ignore db4 ~now_ms:1L "d");
  ignore (Duck_db.save db4 path4);
  (match Duck_db.load path4 with
   | Ok d ->
       check "insertion order preserved"
         (List.map fst (Duck_domain.machine_all d) = [ "a"; "b"; "c"; "d" ])
   | Error _ -> check "insertion order preserved" false);
  (* torn tail: crash mid-append recovers, next save truncates *)
  let good3 = read_file path3 in
  let torn_path = Filename.concat dir "torn.duckdb" in
  write_file torn_path (good3 ^ "\000\000\000\050partial-frame");
  (match Duck_db.load torn_path with
   | Error _ -> check "torn tail recovers" false
   | Ok d ->
       check "torn tail recovers" (Duck_db.kv_get d "k1" = Some "v1b");
       ignore (Duck_db.kv_set d ~now_ms:4L "after" "crash");
       check "save after torn truncates"
         (Duck_db.save d torn_path = Ok ());
       (match Duck_db.load torn_path with
        | Ok d2 ->
            check "post-torn row persisted"
              (Duck_db.kv_get d2 "after" = Some "crash")
        | Error _ -> check "post-torn row persisted" false));
  (* corrupt complete log record: honest error *)
  let corrupt2 = Bytes.of_string good3 in
  let flip_at = String.length good3 - 20 in
  Bytes.set corrupt2 flip_at
    (Char.chr (Char.code (Bytes.get corrupt2 flip_at) lxor 1));
  write_file corrupt_path (Bytes.to_string corrupt2);
  check "corrupt log record rejected"
    (is_error (Duck_db.load corrupt_path));
  write_file corrupt_path (good3 ^ "\255\255\255\255garbage-tail!!");
  check "absurd length tail rejected"
    (is_error (Duck_db.load corrupt_path));
  (* compaction: phase 47 retired the log-outgrows-
     snapshot trigger; crossing a configured threshold
     compacts at the next idle save (phase 200 revival
     updated this section to the current rule) *)
  let path5 = Filename.concat dir "compact.duckdb" in
  let db5 = Duck_db.open_db () in
  ignore (Duck_db.kv_init db5);
  ignore
    (Duck_db.set_journal_compaction db5 ~max_frames:4
       ~max_bytes:65536);
  ignore (Duck_db.kv_set db5 ~now_ms:1L "hot" (String.make 10000 'a'));
  ignore (Duck_db.save db5 path5);
  for i = 1 to 12 do
    ignore
      (Duck_db.kv_set db5 ~now_ms:(Int64.of_int i) "hot"
         (String.make 10000 (Char.chr (Char.code 'a' + i))));
    ignore (Duck_db.save db5 path5)
  done;
  ignore (Duck_db.save db5 path5);
  check "compaction keeps file bounded"
    ((Unix.stat path5).Unix.st_size < 60000);
  (match Duck_db.load path5 with
   | Ok d ->
       check "compaction value correct"
         (Duck_db.kv_get d "hot" = Some (String.make 10000 'm'))
   | Error _ -> check "compaction value correct" false);
  (* legacy DUCKDB1: loads, migrates on save, then appends *)
  let v1_path = Filename.concat dir "legacy.duckdb" in
  let v1_body =
    let buf = Buffer.create 256 in
    let u32 n =
      for shift = 24 downto 0 do
        if shift mod 8 = 0 then
          Buffer.add_char buf (Char.chr ((n lsr shift) land 0xff))
      done
    in
    let str s = u32 (String.length s); Buffer.add_string buf s in
    Buffer.add_string buf "DUCKDB1\n";
    u32 1;
    str "kv";
    u32 4;
    List.iter str [ "key"; "value"; "time_created"; "time_updated" ];
    u32 2;
    (* v1 stored rows newest-first: k2 row before k1 row *)
    let row k v =
      Buffer.add_char buf '\002'; str k;
      Buffer.add_char buf '\002'; str v;
      Buffer.add_char buf '\001';
      for _ = 1 to 7 do Buffer.add_char buf '\000' done;
      Buffer.add_char buf '\001';
      Buffer.add_char buf '\001';
      for _ = 1 to 7 do Buffer.add_char buf '\000' done;
      Buffer.add_char buf '\001'
    in
    row "k2" "old2";
    row "k1" "old1";
    Buffer.contents buf
  in
  write_file v1_path (v1_body ^ Digest.string v1_body);
  (match Duck_db.load v1_path with
   | Error _ -> check "legacy v1 loads" false
   | Ok d ->
       check "legacy v1 loads" (Duck_db.kv_get d "k1" = Some "old1");
       check "legacy v1 order restored"
         (Duck_db.kv_scan_prefix d "k"
          = [ ("k1", "old1"); ("k2", "old2") ]);
       ignore (Duck_db.kv_set d ~now_ms:2L "k3" "new3");
       check "legacy migrates on save" (Duck_db.save d v1_path = Ok ());
       let migrated = read_file v1_path in
       check "migrated magic is DUCKDB7 (phase 39)"
         (String.sub migrated 0 8 = "DUCKDB7\n");
       let msize = String.length migrated in
       ignore (Duck_db.kv_set d ~now_ms:3L "k4" "new4");
       ignore (Duck_db.save d v1_path);
       check "post-migration append is incremental"
         ((Unix.stat v1_path).Unix.st_size - msize < 512);
       (match Duck_db.load v1_path with
        | Ok d2 ->
            check "migrated rows all present"
              (Duck_db.kv_get d2 "k1" = Some "old1"
               && Duck_db.kv_get d2 "k4" = Some "new4")
        | Error _ -> check "migrated rows all present" false));
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1

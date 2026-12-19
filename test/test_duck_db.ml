(* Standalone test for Duck_db bounded engine + kv + persistence.
   Build: ocamlopt -I lib lib/duck_db.ml test/test_duck_db.ml -o test_duck_db *)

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
  check "over 1MiB rejected"
    (is_error
       (Duck_db.kv_set db ~now_ms:1L "over" (String.make 1048577 'y')));
  check "rejected replace keeps old row"
    (is_error
       (Duck_db.kv_set db ~now_ms:1L "big" (String.make 1048577 'z'))
     && Duck_db.kv_get db "big" = Some big);
  check "17 columns rejected"
    (is_error
       (Duck_db.create_table db "wide"
          (List.init 17 (fun i -> "c" ^ string_of_int i))));
  check "16 columns accepted"
    (Duck_db.create_table db "wide16"
       (List.init 16 (fun i -> "c" ^ string_of_int i))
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
  let dir = Filename.temp_dir "duckdb" "" in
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
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1

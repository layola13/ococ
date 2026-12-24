(* Phase 21: duck schema-version story.

   Legacy/future files are crafted byte-by-byte here (not via
   the current writer) so the test pins the on-disk contract:
   pre-phase-21 DUCKDB2 (snapshot first, no header) and
   DUCKDB1 load as schema version 0 and migrate on open;
   a header version above current is refused untouched.

     dune build -j 2 test/test_duck_phase21.exe
     _build/default/test/test_duck_phase21.exe
   Synthetic data only, isolated temp dirs. *)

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

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let write_file path data =
  let oc = open_out_bin path in
  output_string oc data;
  close_out oc

let read_file path =
  let ic = open_in_bin path in
  let data = In_channel.input_all ic in
  close_in ic;
  data

let contains hay needle =
  let n = String.length needle and h = String.length hay in
  let rec go i = i + n <= h && (String.sub hay i n = needle || go (i + 1)) in
  go 0

(* ---- byte-level crafting of duck files ---- *)

let u32 n =
  String.init 4 (fun i -> Char.chr ((n lsr (24 - (8 * i))) land 0xff))

let str s = u32 (String.length s) ^ s

let cell = function
  | Duck_db.Null -> "\000"
  | Duck_db.Int i ->
      let buf = Buffer.create 9 in
      Buffer.add_char buf '\001';
      for shift = 56 downto 0 do
        if shift mod 8 = 0 then
          Buffer.add_char buf
            (Char.chr
               (Int64.to_int
                  (Int64.logand (Int64.shift_right_logical i shift) 0xffL)))
      done;
      Buffer.contents buf
  | Duck_db.Text s -> "\002" ^ str s

let frame payload =
  u32 (String.length payload) ^ payload ^ Digest.string payload

(* tables: (name, columns, rows in insertion order) *)
let tables_body tables =
  u32 (List.length tables)
  ^ String.concat ""
      (List.map
         (fun (name, columns, rows) ->
           str name ^ u32 (List.length columns)
           ^ String.concat "" (List.map str columns)
           ^ u32 (List.length rows)
           ^ String.concat ""
               (List.map
                  (fun row -> String.concat "" (List.map cell row))
                  rows))
         tables)

let legacy_v2 tables = "DUCKDB2\n" ^ frame ("S" ^ tables_body tables)

let header_frame version = frame ("H" ^ u32 version)

let versioned_v2 version tables =
  "DUCKDB2\n" ^ header_frame version ^ frame ("S" ^ tables_body tables)

(* v1 stored rows newest-first; single-row tables avoid the flip *)
let legacy_v1 tables =
  let body = "DUCKDB1\n" ^ tables_body tables in
  body ^ Digest.string body

let first_payload_tag data =
  (* magic 8 bytes, u32 length, payload *)
  if String.length data > 12 then Some data.[12] else None

let load_ok path =
  match Duck_db.load path with
  | Ok db -> db
  | Error e -> failwith ("load " ^ path ^ ": " ^ e)

let cell_at db table col =
  match (Duck_db.table_columns db table, Duck_db.select_all db table) with
  | Some cols, Ok (row :: _) ->
      let rec idx i = function
        | [] -> None
        | c :: _ when c = col -> Some (List.nth row i)
        | _ :: rest -> idx (i + 1) rest
      in
      idx 0 cols
  | _ -> None

(* old shapes: kv reordered + missing time_updated; session_v2
   only id/time_created; an unknown table; most known tables
   absent entirely *)
let old_tables =
  [ ( "kv",
      [ "value"; "key"; "time_created" ],
      [ [ Duck_db.Text "v1"; Duck_db.Text "k1"; Duck_db.Int 100L ] ] );
    ( "session_v2",
      [ "id"; "time_created" ],
      [ [ Duck_db.Text "s1"; Duck_db.Int 200L ] ] );
    ( "custom_thing",
      [ "a"; "b" ],
      [ [ Duck_db.Text "x"; Duck_db.Int 7L ] ] ) ]

let () =
  let dir = temp_dir "duck21" in
  (* ---- 1) legacy no-header DUCKDB2 migrates on open ---- *)
  let path = Filename.concat dir "legacy.duck" in
  let original = legacy_v2 old_tables in
  write_file path original;
  let db = load_ok path in
  check "legacy v0 loads and migrates to current"
    (Duck_db.schema_version db = Duck_db.current_schema_version);
  check "kv value mapped by column name" (Duck_db.kv_get db "k1" = Some "v1");
  check "missing time_updated defaults Int 0"
    (cell_at db "kv" "time_updated" = Some (Duck_db.Int 0L));
  check "missing title defaults Null"
    (cell_at db "session_v2" "title" = Some Duck_db.Null);
  check "missing resume_attempts defaults Int 0"
    (cell_at db "session_v2" "resume_attempts" = Some (Duck_db.Int 0L));
  check "session_v2 widened to current columns"
    (match Duck_db.table_columns db "session_v2" with
     | Some cols -> List.length cols = 37
     | None -> false);
  check "missing known tables created (project/credential/env_secret)"
    (Duck_db.table_columns db "project" <> None
     && Duck_db.table_columns db "credential" <> None
     && Duck_db.table_columns db "env_secret" <> None);
  check "unknown table preserved"
    (Duck_db.select_all db "custom_thing"
     = Ok [ [ Duck_db.Text "x"; Duck_db.Int 7L ] ]);
  check "migrated file starts with header frame"
    (first_payload_tag (read_file path) = Some 'H');
  check "rollback copy equals original bytes"
    (read_file (path ^ ".bak-v0") = original);
  (* idempotent reopen: no rewrite, no new backup *)
  let migrated = read_file path in
  let db2 = load_ok path in
  check "reopen idempotent: bytes unchanged" (read_file path = migrated);
  check "reopen idempotent: no bak-v1"
    (not (Sys.file_exists (path ^ ".bak-v1")));
  check "reopen reads migrated data" (Duck_db.kv_get db2 "k1" = Some "v1");
  (* append path still works after migration *)
  check "append after migration"
    (Duck_db.kv_set db2 ~now_ms:300L "k2" "v2" = Ok ()
     && Duck_db.save db2 path = Ok ());
  let db3 = load_ok path in
  check "appended row survives reload"
    (Duck_db.kv_get db3 "k2" = Some "v2"
     && Duck_db.kv_get db3 "k1" = Some "v1");
  (* rollback: restore the .bak-v0 and migrate again *)
  write_file path (read_file (path ^ ".bak-v0"));
  let db4 = load_ok path in
  check "rollback copy re-migrates with data intact"
    (Duck_db.kv_get db4 "k1" = Some "v1"
     && Duck_db.schema_version db4 = Duck_db.current_schema_version);
  (* ---- 2) explicit header version 0 migrates the same way ---- *)
  let path0 = Filename.concat dir "v0.duck" in
  write_file path0 (versioned_v2 0 old_tables);
  let db0 = load_ok path0 in
  check "explicit v0 header migrates"
    (Duck_db.kv_get db0 "k1" = Some "v1"
     && Duck_db.schema_version db0 = Duck_db.current_schema_version);
  (* ---- 3) legacy DUCKDB1 migrates ---- *)
  let path1 = Filename.concat dir "v1fmt.duck" in
  let original1 = legacy_v1 old_tables in
  write_file path1 original1;
  let db1 = load_ok path1 in
  check "DUCKDB1 loads and migrates"
    (Duck_db.kv_get db1 "k1" = Some "v1"
     && first_payload_tag (read_file path1) = Some 'H'
     && read_file (path1 ^ ".bak-v0") = original1);
  (* ---- 4) future schema version refused untouched ---- *)
  let pathf = Filename.concat dir "future.duck" in
  let future =
    versioned_v2 (Duck_db.current_schema_version + 1) old_tables
  in
  write_file pathf future;
  (match Duck_db.load pathf with
   | Error msg ->
       check "future schema version refused with explicit message"
         (contains msg "newer than this build supports")
   | Ok _ -> check "future schema version refused" false);
  check "future file byte-identical, no backup"
    (read_file pathf = future
     && not (Sys.file_exists (pathf ^ ".bak-v0")));
  (* ---- 5) future format magic refused untouched ---- *)
  let path9 = Filename.concat dir "fmt9.duck" in
  write_file path9 "DUCKDB9\nwhatever";
  (match Duck_db.load path9 with
   | Error msg ->
       check "future format refused explicitly"
         (contains msg "unsupported duck file format")
   | Ok _ -> check "future format refused" false);
  check "future format file untouched" (read_file path9 = "DUCKDB9\nwhatever");
  (* ---- 6) unknown column in known table: refuse, no data drop ---- *)
  let pathx = Filename.concat dir "extra.duck" in
  let extra =
    legacy_v2
      [ ( "kv",
          [ "key"; "value"; "time_created"; "time_updated"; "bogus" ],
          [ [ Duck_db.Text "k"; Duck_db.Text "v"; Duck_db.Int 1L;
              Duck_db.Int 1L; Duck_db.Text "keepme" ] ] ) ]
  in
  write_file pathx extra;
  (match Duck_db.load pathx with
   | Error msg ->
       check "unknown column migration refused explicitly"
         (contains msg "unknown column" && contains msg "bogus")
   | Ok _ -> check "unknown column migration refused" false);
  check "unknown-column file untouched, no backup"
    (read_file pathx = extra
     && not (Sys.file_exists (pathx ^ ".bak-v0")));
  (* ---- 7) migration failure leaves original untouched ---- *)
  (* backup path blocked by a directory *)
  let pathb = Filename.concat dir "blocked_bak.duck" in
  write_file pathb original;
  Unix.mkdir (pathb ^ ".bak-v0") 0o700;
  (match Duck_db.load pathb with
   | Error msg ->
       check "blocked rollback copy fails migration explicitly"
         (contains msg "rollback copy")
   | Ok _ -> check "blocked rollback copy fails migration" false);
  check "blocked-backup original untouched, no tmp left"
    (read_file pathb = original
     && not (Sys.file_exists (pathb ^ ".bak-v0.tmp")));
  (* phase 82: snapshot temps are unique per writer, so a
     directory squatting on the legacy fixed [<path>.tmp]
     no longer blocks (or is clobbered by) a snapshot *)
  let paths = Filename.concat dir "blocked_snap.duck" in
  write_file paths original;
  Unix.mkdir (paths ^ ".tmp") 0o700;
  (match Duck_db.load paths with
   | Ok _ ->
       check "legacy .tmp directory does not block migration" true
   | Error msg ->
       check
         ("legacy .tmp directory does not block migration: " ^ msg)
         false);
  check "migration kept rollback copy, legacy .tmp untouched"
    (read_file (paths ^ ".bak-v0") = original
     && Sys.is_directory (paths ^ ".tmp"));
  (* ---- 8) fresh file is stamped current, no backup ---- *)
  let pathn = Filename.concat dir "fresh.duck" in
  let dbn =
    match Duck_db.open_file pathn with
    | Ok db -> db
    | Error e -> failwith e
  in
  ignore (Duck_db.kv_set dbn ~now_ms:1L "a" "b");
  check "fresh save ok" (Duck_db.save dbn pathn = Ok ());
  check "fresh file has header frame"
    (first_payload_tag (read_file pathn) = Some 'H');
  let dbn2 = load_ok pathn in
  check "fresh reload at current version, no backup"
    (Duck_db.schema_version dbn2 = Duck_db.current_schema_version
     && Duck_db.kv_get dbn2 "a" = Some "b"
     && not (Sys.file_exists (pathn ^ ".bak-v0")));
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1

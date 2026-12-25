(* Phase 161: Duck_db dump/import -- the sqlite3 .dump
   analogue for .duck files.  Before this phase there
   was no SQL-flavoured export in the ococ tree at all
   (the prototype lived only in the standalone CLI):
   a .duck file could be integrity-checked (phase
   159) and salvaged (phase 160) but not exported to
   re-importable text for backup / inspection, and
   there was no import path that rebuilt a db from
   such text.  dump_db / dump_file emit the sqlite
   .dump shape (PRAGMA foreign_keys=OFF; BEGIN
   TRANSACTION; CREATE TABLE / INSERT / CREATE INDEX;
   COMMIT;) with NULL / int64 / text fidelity, single
   quotes doubled, and text cells carrying control
   bytes written as X'hex' blob literals restored as
   text on import.  import_dump / import_dump_file
   parse that shape strictly: any malformed or
   unsupported statement is a classified error and no
   partial db / file is produced.  dump -> import ->
   dump is byte-identical.  No format change
   (DUCKDB7).  Synthetic data only. *)

open Ocaml_opencode_lib
module D = Duck_db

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

let die_c = function
  | Ok x -> x
  | Error e -> failwith e.D.message

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let file_bytes path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_bytes path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let contains hay needle =
  let n = String.length needle in
  let rec go i =
    i + n <= String.length hay
    && (String.sub hay i n = needle || go (i + 1))
  in
  go 0

let starts_with s prefix =
  String.length s >= String.length prefix
  && String.sub s 0 (String.length prefix) = prefix

let ends_with s suffix =
  String.length s >= String.length suffix
  && String.sub s (String.length s - String.length suffix)
       (String.length suffix)
     = suffix

(* alpha (quotes / newline / tab / control bytes / CR /
   NULL / empty text / int64 extremes) + an empty table
   + an FK child declared before its parent (dump order
   is creation order, so import must run with FK off,
   exactly the PRAGMA foreign_keys=OFF contract);
   snapshot save, then a journal append *)
let build path =
  let db = D.open_db () in
  die (D.create_table db "alpha" [ "id"; "body"; "note" ]);
  die (D.create_table db "empty_table" [ "a"; "b" ]);
  die (D.create_table db "session_v2" [ "id"; "project_id" ]);
  die (D.create_table db "project" [ "id" ]);
  die (D.create_index db "alpha" "id");
  die (D.create_index db "alpha" "body");
  die (D.insert db "project" [ D.Text "p1" ]);
  die
    (D.insert db "session_v2" [ D.Text "s1"; D.Text "p1" ]);
  List.iter
    (fun row -> die (D.insert db "alpha" row))
    [ [ D.Int 1L; D.Text "o'clock"; D.Null ];
      [ D.Int 2L; D.Text "line1\nline2\ttab"; D.Text "" ];
      [ D.Int 3L;
        D.Text "\x00\x01\x1f\x7f\x80\xff";
        D.Text "ctrl" ];
      [ D.Int Int64.min_int;
        D.Text "min";
        D.Int Int64.max_int ];
      [ D.Int 0L; D.Text ""; D.Null ];
      [ D.Int 5L; D.Text "carriage\rreturn"; D.Text "cr" ] ];
  die (D.save db path);
  let db = die (D.load path) in
  die
    (D.insert db "alpha"
       [ D.Int 4L; D.Text "journal-row"; D.Null ]);
  die (D.save db path)

let () =
  let dir = temp_dir "duck_phase161" in
  let path = Filename.concat dir "db.duck" in
  build path;
  let healthy = file_bytes path in
  (* dump shape + report + source untouched *)
  let text, report = die_c (D.dump_file path) in
  check "dump report counts"
    (report.D.dr_tables = 4 && report.D.dr_rows = 9
    && report.D.dr_indexes = 2
    && report.D.dr_bytes = String.length text
    && report.D.dr_schema_version = 1);
  check "dump header shape"
    (starts_with text
       "PRAGMA foreign_keys=OFF;\n\
        PRAGMA user_version=1;\n\
        BEGIN TRANSACTION;\n"
    && ends_with text "COMMIT;\n");
  check "dump create table shape"
    (contains text
       "CREATE TABLE \"alpha\" (\"id\",\"body\",\"note\");\n");
  check "dump quote doubling"
    (contains text "'o''clock'");
  check "dump control bytes as hex blob"
    (contains text "X'00011f7f80ff'");
  check "dump CR cell as hex blob"
    (contains text
       "X'63617272696167650d72657475726e'");
  check "dump newline and tab stay literal"
    (contains text "'line1\nline2\ttab'");
  check "dump null and int64 extremes"
    (contains text "NULL"
    && contains text "-9223372036854775808"
    && contains text "9223372036854775807");
  check "dump empty table has no inserts"
    (contains text "CREATE TABLE \"empty_table\" (\"a\",\"b\");"
    && not (contains text "INSERT INTO \"empty_table\""));
  check "dump index shape"
    (contains text
       "CREATE INDEX \"idx_alpha_id\" ON \"alpha\"(\"id\");"
    && contains text
         "CREATE INDEX \"idx_alpha_body\" ON \
          \"alpha\"(\"body\");");
  check "dump source untouched" (file_bytes path = healthy);
  (* import in memory: dump -> import -> dump identical,
     rows and indexes preserved, FK child-before-parent
     order imports under foreign_keys=OFF *)
  let db2, ireport = die_c (D.import_dump text) in
  check "import report counts"
    (ireport.D.im_tables = 4 && ireport.D.im_rows = 9
    && ireport.D.im_indexes = 2
    && ireport.D.im_schema_version = 1);
  let text2, _ = die_c (D.dump_db db2) in
  check "dump import dump byte-identical" (text2 = text);
  let db1 = die (D.load path) in
  check "imported rows equal original"
    (die (D.select_all db2 "alpha")
     = die (D.select_all db1 "alpha")
    && die (D.select_all db2 "session_v2")
       = [ [ D.Text "s1"; D.Text "p1" ] ]
    && die (D.select_all db2 "empty_table") = []);
  check "imported indexes preserved"
    (D.declared_indexes db2 = D.declared_indexes db1);
  check "control cell restored as text"
    (List.mem
       [ D.Int 3L;
         D.Text "\x00\x01\x1f\x7f\x80\xff";
         D.Text "ctrl" ]
       (die (D.select_all db2 "alpha")));
  (* import to a new file: integrity ok, loads, and its
     dump is again byte-identical; existing destination
     refused without clobber *)
  let dump_path = Filename.concat dir "db.dump" in
  write_bytes dump_path text;
  let dst = Filename.concat dir "imported.duck" in
  let freport = die_c (D.import_dump_file dump_path dst) in
  check "import file report counts"
    (freport.D.im_tables = 4 && freport.D.im_rows = 9);
  check "imported file integrity ok"
    (match D.integrity_check_file dst with
     | Ok r -> r.D.ir_ok
     | Error _ -> false);
  let text3, _ = die_c (D.dump_file dst) in
  check "imported file dump byte-identical" (text3 = text);
  let dst2 = Filename.concat dir "exists.duck" in
  write_bytes dst2 "sentinel";
  check "import existing destination refused"
    (match D.import_dump_file dump_path dst2 with
     | Error _ -> file_bytes dst2 = "sentinel"
     | Ok _ -> false);
  (* corrupt / unsupported dumps: classified error, no
     partial db, and no destination file from the file
     entry point *)
  let bad_dumps =
    [ ("empty dump", "");
      ("truncated, no commit",
       "PRAGMA foreign_keys=OFF;\nBEGIN TRANSACTION;\n\
        CREATE TABLE \"t\" (\"id\");\n");
      ("unsupported statement",
       "BEGIN TRANSACTION;\nDROP TABLE \"t\";\nCOMMIT;\n");
      ("insert into unknown table",
       "BEGIN TRANSACTION;\n\
        INSERT INTO \"nope\" VALUES (1);\nCOMMIT;\n");
      ("column count mismatch",
       "BEGIN TRANSACTION;\nCREATE TABLE \"t\" (\"a\",\"b\");\n\
        INSERT INTO \"t\" VALUES (1);\nCOMMIT;\n");
      ("bad hex blob",
       "BEGIN TRANSACTION;\nCREATE TABLE \"t\" (\"a\");\n\
        INSERT INTO \"t\" VALUES (X'zz');\nCOMMIT;\n");
      ("odd hex blob",
       "BEGIN TRANSACTION;\nCREATE TABLE \"t\" (\"a\");\n\
        INSERT INTO \"t\" VALUES (X'abc');\nCOMMIT;\n");
      ("unterminated string",
       "BEGIN TRANSACTION;\nCREATE TABLE \"t\" (\"a\");\n\
        INSERT INTO \"t\" VALUES ('oops);\nCOMMIT;\n");
      ("duplicate table",
       "BEGIN TRANSACTION;\nCREATE TABLE \"t\" (\"a\");\n\
        CREATE TABLE \"t\" (\"a\");\nCOMMIT;\n");
      ("unsupported pragma",
       "PRAGMA journal_mode=WAL;\nBEGIN TRANSACTION;\n\
        COMMIT;\n");
      ("index on unknown column",
       "BEGIN TRANSACTION;\nCREATE TABLE \"t\" (\"a\");\n\
        CREATE INDEX \"i\" ON \"t\"(\"nope\");\nCOMMIT;\n");
      ("trailing garbage",
       "BEGIN TRANSACTION;\nCOMMIT;\ngarbage;\n") ]
  in
  List.iter
    (fun (name, bad) ->
      check ("bad dump refused: " ^ name)
        (match D.import_dump bad with
         | Error e -> e.D.kind = D.Other_error
         | Ok _ -> false))
    bad_dumps;
  check "future user_version is unsupported"
    (match
       D.import_dump
         "PRAGMA user_version=99;\nBEGIN TRANSACTION;\n\
          COMMIT;\n"
     with
     | Error e -> e.D.kind = D.Unsupported_file
     | Ok _ -> false);
  let bad_path = Filename.concat dir "bad.dump" in
  write_bytes bad_path "BEGIN TRANSACTION;\nDROP TABLE \"t\";\n";
  let dst3 = Filename.concat dir "bad-imported.duck" in
  check "bad dump file creates no destination"
    (match D.import_dump_file bad_path dst3 with
     | Error _ -> not (Sys.file_exists dst3)
     | Ok _ -> false);
  check "missing dump file is io error"
    (match
       D.import_dump_file
         (Filename.concat dir "no-such.dump")
         (Filename.concat dir "never.duck")
     with
     | Error e ->
         e.D.kind = D.Io_error
         && not
              (Sys.file_exists
                 (Filename.concat dir "never.duck"))
     | Ok _ -> false);
  (* dump of missing / corrupt source: classified error,
     source untouched *)
  check "dump missing source is io error"
    (match D.dump_file (Filename.concat dir "nope.duck") with
     | Error e -> e.D.kind = D.Io_error
     | Ok _ -> false);
  let corrupt = Filename.concat dir "corrupt.duck" in
  write_bytes corrupt "NOTADUCK........";
  check "dump corrupt source is corrupt error"
    (match D.dump_file corrupt with
     | Error e ->
         e.D.kind = D.Corrupt_file
         && file_bytes corrupt = "NOTADUCK........"
     | Ok _ -> false);
  (* hand-written dump: lowercase keywords, multi-row
     VALUES, no user_version (current schema), comments *)
  let hand =
    "-- hand dump\n\
     pragma foreign_keys=off;\n\
     begin transaction;\n\
     create table \"t\" (\"id\",\"body\");\n\
     insert into \"t\" values (1,'a'),(2,'b''c'),(3,NULL);\n\
     insert into \"t\" (\"body\") values ('d');\n\
     create index \"idx_t_id\" on \"t\"(\"id\");\n\
     commit;\n"
  in
  let db3, hreport = die_c (D.import_dump hand) in
  check "hand-written dump imports"
    (hreport.D.im_rows = 4
    && hreport.D.im_schema_version
       = D.schema_version (D.open_db ())
    && die (D.select_all db3 "t")
       = [ [ D.Int 1L; D.Text "a" ];
           [ D.Int 2L; D.Text "b'c" ];
           [ D.Int 3L; D.Null ];
           [ D.Null; D.Text "d" ] ]);
  check "lowercase hex and BEGIN IMMEDIATE import"
    (match
       D.import_dump
         "BEGIN IMMEDIATE TRANSACTION;\n\
          CREATE TABLE \"h\" (\"a\");\n\
          INSERT INTO \"h\" VALUES (x'61');\n\
          COMMIT;\n"
     with
     | Ok (db, _) ->
         die (D.select_all db "h") = [ [ D.Text "a" ] ]
     | Error _ -> false);
  (* in-memory dump roundtrip incl. quoted identifiers
     and a zero-column table (duck shape; sqlite has
     no zero-column tables, documented bound) *)
  let db4 = D.open_db () in
  die (D.create_table db4 "we\"ird" [ "a\"b" ]);
  die (D.insert db4 "we\"ird" [ D.Text "v" ]);
  die (D.create_table db4 "zero" []);
  die (D.insert db4 "zero" []);
  let text4, _ = die_c (D.dump_db db4) in
  let db5, _ = die_c (D.import_dump text4) in
  let text5, _ = die_c (D.dump_db db5) in
  check "quoted ident and zero-column roundtrip"
    (contains text4 "\"we\"\"ird\""
    && text5 = text4
    && die (D.select_all db5 "we\"ird")
       = [ [ D.Text "v" ] ]
    && die (D.select_all db5 "zero") = [ [] ]);
  (* scale: 2500 rows across segments + journal row,
     dump -> import file -> dump byte-identical *)
  let big = Filename.concat dir "big.duck" in
  let db = D.open_db () in
  die (D.create_table db "big" [ "id"; "body" ]);
  die (D.create_index db "big" "id");
  for i = 0 to 2499 do
    die
      (D.insert db "big"
         [ D.Int (Int64.of_int i);
           D.Text (Printf.sprintf "big-%06d-xxxxxxxx" i) ])
  done;
  die (D.save db big);
  let db = die (D.load big) in
  die
    (D.insert db "big"
       [ D.Int 9999L; D.Text "journal-big-row" ]);
  die (D.save db big);
  let big_before = file_bytes big in
  let big_text, big_report = die_c (D.dump_file big) in
  let big_dump = Filename.concat dir "big.dump" in
  write_bytes big_dump big_text;
  let big_dst = Filename.concat dir "big-imported.duck" in
  ignore (die_c (D.import_dump_file big_dump big_dst));
  let big_text2, _ = die_c (D.dump_file big_dst) in
  check "scale dump import dump byte-identical"
    (big_report.D.dr_rows = 2501
    && big_text2 = big_text
    && file_bytes big = big_before);
  Printf.printf "phase161: %d/%d ok\n%!"
    (!total - !failures) !total;
  if !failures > 0 then exit 1

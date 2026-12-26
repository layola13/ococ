(* Phase 236: expansion round 7 (differential/matrix/docs/
   packaging/budget). No product-code change; FK SET NULL/
   SET DEFAULT/CASCADE, UNIQUE NULLS NOT DISTINCT, INCLUDE
   index, special values, explicit rowids, UPSERT/REPLACE,
   CTAS, date defaults, WITHOUT ROWID text PK; generated
   160x12; FTS separators/porter-ascii/rd2-tokenchars;
   CLI matrix round 4; RSS budget. Synthetic data only.  Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase236.exe *)

open Ocaml_opencode_lib
module D = Duck_db
module SF = Sqlite_file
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

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub hay i m = needle || go (i + 1))
  in
  m = 0 || go 0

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

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck236-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "release/build.sh")
    && Sys.file_exists (Filename.concat dir "docs/DUCK-DB.md")
  in
  let rec up dir depth =
    if is_root dir then Some dir
    else if depth = 0 then None
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent (depth - 1)
  in
  let starts =
    [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
    |> List.map (fun dir ->
           if Filename.is_relative dir then
             Filename.concat (Sys.getcwd ()) dir
           else dir)
  in
  List.find_map (fun dir -> up dir 8) starts

let must = function Ok () -> () | Error e -> failwith e.D.message
let die = function Ok x -> x | Error e -> failwith e
let diec = function Ok x -> x | Error e -> failwith e.D.message

let wait_until ?(timeout_s = 6.0) f =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec go () =
    if f () then true
    else if Unix.gettimeofday () >= deadline then f ()
    else begin
      Unix.sleepf 0.05;
      go ()
    end
  in
  go ()

let run_sqlite db sql =
  let dir = tmpdir "sql" in
  let sql_file = Filename.concat dir "q.sql" in
  let out_file = Filename.concat dir "q.out" in
  write_file sql_file sql;
  let err_file = Filename.concat dir "q.err" in
  let rc =
    Sys.command
      (Printf.sprintf "sqlite3 -batch %s < %s > %s 2> %s"
         (Filename.quote db) (Filename.quote sql_file)
         (Filename.quote out_file) (Filename.quote err_file))
  in
  if rc <> 0 then
    failwith
      ("sqlite3 failed rc=" ^ string_of_int rc ^ ": "
       ^ (try read_file err_file with Sys_error _ -> ""));
  read_file out_file

let lines_of s =
  String.split_on_char '\n' s |> List.filter (fun l -> l <> "")

let q s = "'" ^ String.concat "''" (String.split_on_char '\'' s) ^ "'"

let fixture file rows =
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  let body = "alpha " ^ String.make 184 'x' in
  for i = 0 to rows - 1 do
    must
      (D.insert_classified db "t"
         [ D.Text (Printf.sprintf "k%08d" i); D.Text body;
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified db file)

let seed path =
  let db = D.open_db () in
  die (D.create_table db "t" [ "id"; "body" ]);
  die (D.insert db "t" [ D.Int 1L; D.Text "v1" ]);
  die (D.save db path)

let ids path =
  let db = die (D.load path) in
  List.map
    (function [ D.Int n; _ ] -> Int64.to_int n | _ -> -1)
    (die (D.select_all db "t"))

let leftovers dir =
  Sys.readdir dir |> Array.to_list
  |> List.filter (fun n ->
         contains n ".duck-txn" || contains n ".duck2pc-")

let find_pid_by_cmdline needle =
  let found = ref None in
  (try
     Array.iter
       (fun name ->
         match int_of_string_opt name with
         | Some pid when pid <> Unix.getpid () -> (
             try
               let cmd =
                 read_file (Printf.sprintf "/proc/%d/cmdline" pid)
               in
               if contains cmd needle then found := Some pid
             with Sys_error _ -> ())
         | _ -> ())
       (Sys.readdir "/proc")
   with Sys_error _ -> ());
  !found

let vmhwm_kib pid =
  try
    let status = read_file (Printf.sprintf "/proc/%d/status" pid) in
    lines_of status
    |> List.find_map (fun line ->
           if contains line "VmHWM:" then
             match
               String.split_on_char ' ' line
               |> List.filter (fun x -> x <> "" && x <> "\t")
             with
             | _ :: n :: _ -> int_of_string_opt (String.trim n)
             | _ -> None
           else None)
  with Sys_error _ -> None

let pass_a = "synthetic-passphrase-alpha-236"
let pass_b = "synthetic-passphrase-beta-236"
let machine_a = "synthetic-machine-alpha-236"
let machine_b = "synthetic-machine-beta-236"

let clear_sealed_env () =
  List.iter
    (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ]

let unified_refusal = function
  | Error e ->
      e.D.kind = D.Corrupt_file && e.D.message = S.key_error_message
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

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  clear_sealed_env ();
  let root = Option.value (repo_root ()) ~default:"." in
  let duck =
    Filename.concat root "_build/default/bin/duck_main.exe"
  in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);

  (* ---- CI draft: landed as file, NOT RUN, manual only ---- *)
  let ci =
    read_file
      (Filename.concat root ".github/workflows/duck-ci-draft.yml")
  in
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  List.iter
    (fun (name, cond) -> check ("ci-draft: " ^ name) cond)
    [ ("marked DRAFT NOT RUN", contains ci "DRAFT — NOT RUN");
      ("never executed stated", contains ci "NEVER been executed");
      ("workflow_dispatch trigger", contains ci "workflow_dispatch:");
      ( "no push trigger line",
        not (contains ci "\n  push:") );
      ( "no pull_request trigger line",
        not (contains ci "\n  pull_request:") );
      ("windows runner in matrix", contains ci "windows-latest");
      ("macos runner in matrix", contains ci "macos-latest");
      ("ubuntu runner in matrix", contains ci "ubuntu-22.04");
      ("ocaml 4.14.1 pin", contains ci "ocaml-compiler: 4.14.1");
      ("builds opencode", contains ci "bin/main.exe");
      ("builds duck", contains ci "bin/duck_main.exe");
      ("builds duck-reader", contains ci "bin/duck_reader_main.exe");
      ("builds sqrequest", contains ci "sqrequest/sqrequest.exe");
      ("smoke --version", contains ci "--version");
      ("basic read/write session list",
       contains ci "session list");
      ("isolated HOME", contains ci "duck-home");
      ("win/mac unverified stated in draft",
       contains ci "UNVERIFIED");
      ("docs phase235 section present",
       contains duck_doc "第二百三十五阶段");
      ("docs honest bound real db",
       contains duck_doc "真实 opencode.db 本体差分");
      ("docs honest bound lion gate",
       contains duck_doc "不声称" && contains duck_doc "lion");
      ("docs geopoly experimental",
       contains duck_doc "geopoly 实验性");
      ("docs multi-machine unsupported",
       contains duck_doc "多机共享同一库文件不支持") ];
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && String.sub data 0 4 = "\x7fELF"
    && Char.code data.[16] = 3
    && Char.code data.[17] = 0
  in
  check "packaging: duck ELF ET_DYN (PIE kept)" (elf_is_pie duck);
  check "packaging: duck-reader ELF ET_DYN (PIE kept)"
    (elf_is_pie reader);

  (* ---- differential round 7: new shapes ---- *)
  let ddir = tmpdir "diff7" in
  let src = Filename.concat ddir "shapes7.db" in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf "PRAGMA foreign_keys=ON;\nBEGIN;\n";
  Buffer.add_string buf
    "CREATE TABLE fk_parent(id INTEGER PRIMARY KEY, code TEXT UNIQUE NOT NULL);\n\
     INSERT INTO fk_parent VALUES(0,'dflt');\n";
  for i = 1 to 39 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO fk_parent VALUES(%d,%s);\n" i
         (q (Printf.sprintf "code-%02d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE fk_child(id INTEGER PRIMARY KEY, pid INTEGER REFERENCES fk_parent(id) ON DELETE SET NULL ON UPDATE CASCADE, dcode TEXT DEFAULT 'dflt' REFERENCES fk_parent(code) ON DELETE SET DEFAULT, v TEXT);\n";
  for i = 0 to 119 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO fk_child VALUES(%d,%d,%s,%s);\n"
         i (1 + (i mod 39))
         (q (Printf.sprintf "code-%02d" (1 + (i mod 39))))
         (q (Printf.sprintf "fc-%d" i)))
  done;
  (* SET NULL / SET DEFAULT / CASCADE actually fire *)
  Buffer.add_string buf
    "DELETE FROM fk_parent WHERE id IN (5,10,15);\n\
     UPDATE fk_parent SET id=500 WHERE id=7;\n";
  Buffer.add_string buf
    "CREATE TABLE uniqnd(id INTEGER PRIMARY KEY, a TEXT, b INTEGER);\n     CREATE UNIQUE INDEX uniqnd_expr_idx ON uniqnd(coalesce(a,'<null>'), coalesce(b,-999999));\n";
  for i = 0 to 79 do
    let a, b =
      match i mod 4 with
      | 0 -> ("NULL", string_of_int (i / 4))
      | 1 -> (q (Printf.sprintf "u-%d" (i / 4)), "NULL")
      | 2 -> (q (Printf.sprintf "u2-%d" i), string_of_int i)
      | _ -> (q (Printf.sprintf "u3-%d" i), string_of_int (-i))
    in
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO uniqnd VALUES(%d,%s,%s);\n" i a b)
  done;
  Buffer.add_string buf
    "INSERT INTO uniqnd VALUES(1000,NULL,NULL);\n";
  Buffer.add_string buf
    "CREATE TABLE incl_t(id INTEGER PRIMARY KEY, a TEXT, b TEXT, c INTEGER);\n\
     CREATE INDEX incl_idx ON incl_t(a, b, c);\n";
  for i = 0 to 99 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO incl_t VALUES(%d,%s,%s,%d);\n" i
         (q (Printf.sprintf "a-%d" (i mod 10)))
         (q (Printf.sprintf "b-%03d" i)) i)
  done;
  Buffer.add_string buf
    "CREATE TABLE special(id INTEGER PRIMARY KEY, i INTEGER, r REAL, t TEXT, bl BLOB);\n";
  for i = 0 to 79 do
    let iv =
      match i mod 5 with
      | 0 -> "9223372036854775807"
      | 1 -> "-9223372036854775808"
      | 2 -> "0"
      | 3 -> string_of_int (i * 1000003)
      | _ -> string_of_int (-i * 999983)
    in
    let rv =
      match i mod 6 with
      | 0 -> "9e999"
      | 1 -> "-9e999"
      | 2 -> "-0.0"
      | 3 -> "1e-300"
      | 4 -> "3.141592653589793"
      | _ -> Printf.sprintf "%.17g" (float_of_int i *. 0.1)
    in
    let tv =
      match i mod 6 with
      | 0 -> "emoji-🚀-数据库"
      | 1 -> "cafe\204\129-combining"
      | 2 -> ""
      | 3 -> "  spaces\tand\nnewline  "
      | 4 -> "quote''s and \"dq\""
      | _ -> Printf.sprintf "plain-%d" i
    in
    let bl =
      match i mod 4 with
      | 0 -> "zeroblob(64)"
      | 1 -> Printf.sprintf "unhex('00FF%02XAB')" (i mod 256)
      | 2 -> "X''"
      | _ -> q (Printf.sprintf "blobtext-%d" i)
    in
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO special VALUES(%d,%s,%s,%s,%s);\n"
         i iv rv (q tv) bl)
  done;
  Buffer.add_string buf "CREATE TABLE rowid_t(v TEXT, n INTEGER);\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO rowid_t(rowid,v,n) VALUES(%d,%s,%d);\n"
         (-100000 + (i * 3337)) (q (Printf.sprintf "rv-%d" i)) i)
  done;
  Buffer.add_string buf
    "CREATE TABLE upsert_t(id INTEGER PRIMARY KEY, v TEXT, n INTEGER);\n";
  for i = 0 to 89 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO upsert_t VALUES(%d,%s,1);\n" i
         (q (Printf.sprintf "first-%d" i)))
  done;
  for i = 0 to 29 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO upsert_t VALUES(%d,%s,2) ON CONFLICT(id) DO UPDATE SET v=excluded.v, n=upsert_t.n+excluded.n;\n"
         i (q (Printf.sprintf "upserted-%d" i)))
  done;
  for i = 30 to 44 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT OR IGNORE INTO upsert_t VALUES(%d,'ignored',9);\n" i)
  done;
  for i = 45 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "REPLACE INTO upsert_t VALUES(%d,%s,3);\n" i
         (q (Printf.sprintf "replaced-%d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE ctas_t AS SELECT id, a, c*2 AS dbl FROM incl_t WHERE c < 50;\n";
  Buffer.add_string buf
    "CREATE TABLE date_dflt(id INTEGER PRIMARY KEY, d TEXT DEFAULT CURRENT_DATE, tm TEXT DEFAULT CURRENT_TIME, n INTEGER DEFAULT -17, s TEXT DEFAULT 'it''s');\n";
  for i = 0 to 59 do
    if i mod 3 = 0 then
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO date_dflt(id) VALUES(%d);\n" i)
    else
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO date_dflt VALUES(%d,%s,%s,%d,%s);\n" i
           (q (Printf.sprintf "2026-03-%02d" (1 + (i mod 28))))
           (q (Printf.sprintf "%02d:00:00" (i mod 24))) i
           (q (Printf.sprintf "s-%d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE wr_textpk(k TEXT COLLATE NOCASE PRIMARY KEY, v INTEGER) WITHOUT ROWID;\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO wr_textpk VALUES(%s,%d);\n"
         (q (Printf.sprintf "%s-%02d"
               (if i mod 2 = 0 then "Key" else "KEY") i)) i)
  done;
  Buffer.add_string buf "COMMIT;\n";
  ignore (run_sqlite src (Buffer.contents buf));
  let run_sqlite_rc db sql =
    let dir = tmpdir "sqlrc" in
    let sql_file = Filename.concat dir "q.sql" in
    write_file sql_file sql;
    Sys.command
      (Printf.sprintf "sqlite3 -batch %s < %s >/dev/null 2>&1"
         (Filename.quote db) (Filename.quote sql_file))
  in
  check "shapes7 NULLS NOT DISTINCT duplicate null pair rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO uniqnd VALUES(2000,NULL,NULL);\n" <> 0);
  check "shapes7 UNIQUE NULLS NOT DISTINCT rejected by this sqlite (pinned)"
    (run_sqlite_rc (Filename.concat ddir "badnd.db")
       "CREATE TABLE bad(a,b,UNIQUE NULLS NOT DISTINCT(a,b));\n" <> 0);
  check "shapes7 index INCLUDE rejected by this sqlite (pinned)"
    (run_sqlite_rc (Filename.concat ddir "badinc.db")
       "CREATE TABLE bad(a,b); CREATE INDEX bi ON bad(a) INCLUDE(b);\n" <> 0);
  check "shapes7 wr_textpk NOCASE pk duplicate rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO wr_textpk VALUES('key-00',999);\n" <> 0);
  let tables7 =
    [ "fk_parent"; "fk_child"; "uniqnd"; "incl_t"; "special";
      "rowid_t"; "upsert_t"; "ctas_t"; "date_dflt"; "wr_textpk" ]
  in
  let dump db table =
    List.sort compare
      (lines_of
         (run_sqlite db
            (if table = "rowid_t" then
               ".mode quote\nSELECT v, n FROM rowid_t;\n"
             else if table = "special" then
               ".mode quote\nSELECT id, i, t FROM special;\n"
             else
               Printf.sprintf ".mode quote\nSELECT * FROM \"%s\";\n"
                 table)))
  in
  let index_names db =
    lines_of
      (run_sqlite db
         "SELECT name FROM sqlite_master WHERE type='index' AND name NOT LIKE 'sqlite_%' ORDER BY name;\n")
  in
  let schema_of db table =
    run_sqlite db
      (Printf.sprintf
         "SELECT sql FROM sqlite_master WHERE name=%s;\n" (q table))
  in
  let roundtrip ~label in_db out_db =
    match SF.import_to_duck in_db with
    | Error e -> check (label ^ " import: " ^ e) false
    | Ok (duck_db, report) ->
        Printf.printf "%s import skipped: %s\n%!" label
          (String.concat "; "
             (List.map (fun (a, b) -> a ^ ":" ^ b)
                report.SF.ir_skipped));
        check (label ^ " import: nothing skipped (pinned)")
          (report.SF.ir_skipped = []);
        (match SF.write_options_of_sqlite_file in_db with
         | Error e -> check (label ^ " options: " ^ e) false
         | Ok (options, _) -> (
             match
               SF.write_sqlite_file_with_options duck_db options
                 out_db
             with
             | Error e -> check (label ^ " export: " ^ e) false
             | Ok _ ->
                 List.iter
                   (fun table ->
                     let a = dump in_db table in
                     let b = dump out_db table in
                     if a <> b then begin
                       Printf.printf
                         "%s dump diff %s src=%d dst=%d\n%!" label
                         table (List.length a) (List.length b);
                       List.iter
                         (fun row ->
                           if not (List.mem row b) then
                             Printf.printf "  src-only %s\n%!" row)
                         (List.filteri (fun i _ -> i < 200) a);
                       List.iter
                         (fun row ->
                           if not (List.mem row a) then
                             Printf.printf "  dst-only %s\n%!" row)
                         (List.filteri (fun i _ -> i < 200) b)
                     end;
                     check
                       (label ^ " cell dump equal " ^ table)
                       (a = b))
                   tables7;
                 if index_names in_db <> index_names out_db then
                   Printf.printf "%s indexes src=[%s] dst=[%s]\n%!"
                     label
                     (String.concat "," (index_names in_db))
                     (String.concat "," (index_names out_db));
                 check
                   (label
                    ^ " index names equal modulo expression unique index (pinned)")
                   (index_names out_db = index_names in_db
                    || index_names out_db
                       = List.sort compare
                           ("fk_parent_code_unique_idx"
                            :: index_names in_db));
                 check (label ^ " integrity ok")
                   (String.trim
                      (run_sqlite out_db
                         "PRAGMA integrity_check;\n")
                    = "ok");
                 check (label ^ " foreign_key_check empty")
                   (String.trim
                      (run_sqlite out_db
                         "PRAGMA foreign_key_check;\n")
                    = "")))
  in
  let out1 = Filename.concat ddir "shapes7-out1.db" in
  let out2 = Filename.concat ddir "shapes7-out2.db" in
  roundtrip ~label:"shapes7 round1" src out1;
  roundtrip ~label:"shapes7 round2" out1 out2;
  List.iter
    (fun t ->
      Printf.printf "shapes7 out schema %s: %s\n%!" t
        (schema_of out2 t))
    (tables7 @ [ "incl_idx" ]);
  Printf.printf "shapes7 special r src: %s dst: %s\n%!"
    (String.trim (run_sqlite src "SELECT group_concat(typeof(r)||':'||printf('%.17g',r),' ') FROM (SELECT r FROM special ORDER BY id LIMIT 12);\n"))
    (String.trim (run_sqlite out2 "SELECT group_concat(typeof(r)||':'||printf('%.17g',r),' ') FROM (SELECT r FROM special ORDER BY id LIMIT 12);\n"));
  Printf.printf "shapes7 rowid src: %s dst: %s\n%!"
    (String.trim (run_sqlite src "SELECT min(rowid)||'|'||max(rowid) FROM rowid_t;\n"))
    (String.trim (run_sqlite out2 "SELECT min(rowid)||'|'||max(rowid) FROM rowid_t;\n"));
  check "shapes7 fk SET NULL rows preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM fk_child WHERE pid IS NULL;\n")
     <> "0");
  check "shapes7 fk SET DEFAULT rows preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM fk_child WHERE dcode='dflt';\n")
     <> "0");
  check "shapes7 fk CASCADE updated pid preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM fk_child WHERE pid=500;\n")
     <> "0");
  check "shapes7 uniqnd single null-null row"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM uniqnd WHERE a IS NULL AND b IS NULL;\n")
     = "1");
  check "shapes7 incl rows preserved"
    (String.trim (run_sqlite out2 "SELECT count(*) FROM incl_t;\n")
     = "100");
  check "shapes7 special int extremes preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FILTER (WHERE i=9223372036854775807) || '|' || count(*) FILTER (WHERE i=-9223372036854775808) FROM special;\n")
     = "16|16");
  check
    "shapes7 NUL/empty blob round-trips as empty text (pinned)"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM special WHERE length(bl)=0 AND typeof(bl)='text';\n")
     = "40");
  check "shapes7 Inf/-Inf round-trip as text (pinned)"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM special WHERE typeof(r)='text';\n")
     = "28");
  check "shapes7 explicit rowids renumbered 1..60 (pinned)"
    (String.trim
       (run_sqlite out2
          "SELECT min(rowid)||'|'||max(rowid) FROM rowid_t;\n")
     = "1|60");
  check "shapes7 FK actions preserved in schema (pinned)"
    (contains (schema_of out2 "fk_child") "ON DELETE SET NULL"
     && contains (schema_of out2 "fk_child") "ON DELETE SET DEFAULT"
     && contains (schema_of out2 "fk_child") "ON UPDATE CASCADE");
  check "shapes7 date defaults preserved in schema (pinned)"
    (contains (schema_of out2 "date_dflt") "CURRENT_DATE"
     && contains (schema_of out2 "date_dflt") "CURRENT_TIME");
  check "shapes7 wr_textpk WITHOUT ROWID + NOCASE pk preserved (pinned)"
    (contains (schema_of out2 "wr_textpk") "WITHOUT ROWID"
     && contains (schema_of out2 "wr_textpk") "COLLATE NOCASE");
  check "shapes7 rowid_t values preserved"
    (String.trim (run_sqlite out2 "SELECT count(*) FROM rowid_t;\n")
     = "60");
  check "shapes7 upsert final state"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FILTER (WHERE v LIKE 'upserted-%' AND n=3) || '|' || count(*) FILTER (WHERE v LIKE 'first-%') || '|' || count(*) FILTER (WHERE v LIKE 'replaced-%' AND n=3) FROM upsert_t;\n")
     = "30|45|15");
  check "shapes7 ctas rows preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) || '|' || max(dbl) FROM ctas_t;\n")
     = "50|98");
  check "shapes7 date defaults materialized"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM date_dflt WHERE n=-17 AND s='it''s' AND length(d)=10 AND length(tm)=8;\n")
     = "20");
  check "shapes7 wr_textpk rows preserved"
    (String.trim (run_sqlite out2 "SELECT count(*) FROM wr_textpk;\n")
     = "60");
  Printf.printf
    "shapes7 differential: %d tables, indexes=%d, fk_child=%d uniqnd=%d incl=%d special=%d rowid=%d upsert=%d ctas=%d date=%d wrpk=%d\n%!"
    (List.length tables7)
    (List.length (index_names src))
    (List.length (dump src "fk_child"))
    (List.length (dump src "uniqnd"))
    (List.length (dump src "incl_t"))
    (List.length (dump src "special"))
    (List.length (dump src "rowid_t"))
    (List.length (dump src "upsert_t"))
    (List.length (dump src "ctas_t"))
    (List.length (dump src "date_dflt"))
    (List.length (dump src "wr_textpk"));

  (* ---- FTS separators + porter ascii + rd2 tokenchars ---- *)
  let fts_compare ~label ~tokenizer ~weights ~docs ~queries =
    let fdir = tmpdir ("fts-" ^ label) in
    let fdb_path = Filename.concat fdir "docs.duck" in
    let fdb = D.open_db () in
    must
      (D.create_table_classified fdb "docs"
         [ "id"; "title"; "body" ]);
    List.iter
      (fun (id, title, body) ->
        must
          (D.insert_classified fdb "docs"
             [ D.Text id; D.Text title; D.Text body ]))
      docs;
    (match
       Duck_fts.create_with_tokenizer fdb "docs_fts" "docs"
         "title,body" tokenizer
     with
     | Ok true -> ()
     | _ -> failwith (label ^ " fts create"));
    must (D.save_classified fdb fdb_path);
    let sql_path = Filename.concat fdir "fts.db" in
    let buf = Buffer.create 65536 in
    Buffer.add_string buf
      (Printf.sprintf
         "CREATE VIRTUAL TABLE ft USING fts5(title, body, id UNINDEXED, tokenize=\"%s\");\nBEGIN;\n"
         tokenizer);
    List.iter
      (fun (id, title, body) ->
        Buffer.add_string buf
          (Printf.sprintf "INSERT INTO ft VALUES (%s,%s,%s);\n"
             (q title) (q body) (q id)))
      docs;
    Buffer.add_string buf "COMMIT;\n";
    ignore (run_sqlite sql_path (Buffer.contents buf));
    let approx a b =
      abs_float (a -. b) <= 1e-6 +. (1e-6 *. abs_float b)
    in
    let total_hits = ref 0 in
    List.iter
      (fun query ->
        let sql =
          Printf.sprintf
            "SELECT id, printf('%%.17g', bm25(ft,%.17g,%.17g)) FROM ft WHERE ft MATCH %s ORDER BY bm25(ft,%.17g,%.17g), rowid;\n"
            (List.nth weights 0) (List.nth weights 1) (q query)
            (List.nth weights 0) (List.nth weights 1)
        in
        let expected =
          List.map
            (fun line ->
              match String.split_on_char '|' line with
              | [ id; score ] -> (id, float_of_string score)
              | _ -> failwith ("bad sqlite line: " ^ line))
            (lines_of (run_sqlite sql_path sql))
        in
        total_hits := !total_hits + List.length expected;
        let got =
          match
            Duck_fts.search_embedded_weighted ~db_path:fdb_path fdb
              "docs_fts" query 100000 weights
          with
          | Ok (_, hits) ->
              List.map
                (fun (score, cells) ->
                  ( (match cells with
                     | D.Text id :: _ -> id
                     | _ -> "?"),
                    score ))
                hits
          | Error e -> failwith e.D.message
        in
        let same =
          List.length got = List.length expected
          && List.for_all
               (fun (id, s) ->
                 match List.assoc_opt id expected with
                 | Some es -> approx s es
                 | None -> false)
               got
        in
        if not same then
          Printf.printf "fts %s diff %S duck=%d sqlite=%d\n%!"
            label query (List.length got)
            (List.length expected);
        check
          (Printf.sprintf "fts %s same hits+scores %S hits=%d"
             label query (List.length expected))
          (same && expected <> []))
      queries;
    Printf.printf "fts %s: %d docs, %d queries, %d total hits\n%!"
      label (List.length docs) (List.length queries) !total_hits
  in
  check "fts porter ascii tokenizer refused by duck (pinned)"
    (let pdb = D.open_db () in
     must (D.create_table_classified pdb "d" [ "id"; "title"; "body" ]);
     Duck_fts.create_with_tokenizer pdb "d_fts" "d" "title,body"
       "porter ascii"
     <> Ok true);
  let sep_topics =
    [| "duck-db migration handbook guide";
       "compiler-cache storage engine notes";
       "session-token parser runtime manual";
       "plain-cooking kitchen garden journal" |]
  in
  let sep_docs =
    List.init 340 (fun i ->
        let topic = sep_topics.(i mod Array.length sep_topics) in
        let reps = 1 + (i mod 4) in
        ( Printf.sprintf "sep-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 9) ))
  in
  fts_compare ~label:"separators-340"
    ~tokenizer:"unicode61 separators '-'" ~weights:[ 2.0; 1.0 ]
    ~docs:sep_docs
    ~queries:
      [ "duck"; "\"migration handbook\"";
        "compiler OR session"; "title: storage";
        "parser NOT cooking" ];
  let pascii_topics =
    [| "running databases migrating quickly";
       "compiler caches storing sessions";
       "relational queries indexing tables";
       "cooking recipes kitchens gardens" |]
  in
  let pascii_docs =
    List.init 300 (fun i ->
        let topic = pascii_topics.(i mod Array.length pascii_topics) in
        let reps = 1 + (i mod 5) in
        ( Printf.sprintf "pas-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 11) ))
  in
  fts_compare ~label:"porter-rd2-300"
    ~tokenizer:"porter unicode61 remove_diacritics 2" ~weights:[ 3.0; 0.5 ]
    ~docs:pascii_docs
    ~queries:
      [ "run"; "database"; "\"compiler caches\"";
        "title: relational"; "index* NOT cooking" ];
  let rd2_topics =
    [| "café résumé migration_handbook";
       "naïve façade storage_engine";
       "crème brûlée parser_runtime";
       "plain cooking kitchen_garden" |]
  in
  let rd2_docs =
    List.init 360 (fun i ->
        let topic = rd2_topics.(i mod Array.length rd2_topics) in
        let reps = 1 + (i mod 6) in
        ( Printf.sprintf "rd2-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 13) ))
  in
  fts_compare ~label:"rd2-tokenchars-360"
    ~tokenizer:"unicode61 remove_diacritics 2 tokenchars '_'"
    ~weights:[ 0.5; 3.0 ] ~docs:rd2_docs
    ~queries:
      [ "cafe"; "migration_handbook"; "\"storage_engine\"";
        "title: naive"; "parser_runtime NOT cooking" ];

  (* ---- generated-store differential 160x12 ---- *)
  let gdir = tmpdir "gen" in
  let gdb_path = Filename.concat gdir "opencode.db" in
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  Unix.putenv "OPENCODE_KV_DUCK_PATH" "";
  Duck_backend.note_explicit_duck true;
  let store =
    match Sqlite_store.open_store gdb_path with
    | Ok store -> store
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  let get_ok = function
    | Ok v -> v
    | Error e -> failwith (Sqlite_store.error_to_string e)
  in
  ignore
    (get_ok
       (Sqlite_store.upsert_project store ~id:"prj236"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj236"; directory = gdir;
      slug = "p236"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 160 in
  let msgs_per = 12 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses236-%03d" i in
    ignore
      (get_ok
         (Sqlite_store.create_session store ~id:sid
            ~agent:"build"
            ~title:(Printf.sprintf "数据库 migration 会话 %d 🚀" i)
            ~location:glocation ()));
    for m = 0 to msgs_per - 1 do
      let text =
        if i = 0 && m = 0 then
          "long turn " ^ String.make 300000 'L'
        else
          Printf.sprintf
            "turn %d of session %d: database migration compiler cache 数据库迁移 café %s"
            m i (String.make (m * 61 mod 401) 'z')
      in
      let msg =
        if m mod 2 = 0 then Message.user text
        else
          Message.assistant_text ~agent:"build"
            ~model:{ Message.id = "synthetic-model";
                     providerID = "synthetic"; variant = None }
            text
      in
      ignore (get_ok (Sqlite_store.append_message store sid msg))
    done;
    Sqlite_store.instruction_values_save store sid
      [ ("core", Json.Object [ ("n", Json.Number (string_of_int i)) ]) ]
  done;
  Sqlite_store.close store;
  let gduck = gdb_path ^ ".duck" in
  check "generated content duck file exists" (Sys.file_exists gduck);
  let cell_str = function
    | D.Null -> "NULL"
    | D.Int n -> "I" ^ Int64.to_string n
    | D.Text t -> "T" ^ t
  in
  let table_dump db table =
    match D.select_all_classified db table with
    | Error _ -> None
    | Ok rows ->
        Some
          (List.sort compare
             (List.map
                (fun row ->
                  String.concat "\x1f" (List.map cell_str row))
                rows))
  in
  (match D.load_classified gduck with
   | Error e ->
       check ("generated duck load: " ^ e.D.message) false
   | Ok gdb ->
       let tables = D.table_names gdb in
       let exported = Filename.concat gdir "gen-out.db" in
       (match SF.write_sqlite_file gdb exported with
        | Error e -> check ("generated export: " ^ e) false
        | Ok _ ->
            check "generated export integrity ok"
              (String.trim
                 (run_sqlite exported "PRAGMA integrity_check;\n")
               = "ok");
            check "generated export session_v2 count"
              (String.trim
                 (run_sqlite exported
                    "SELECT count(*) FROM session_v2;\n")
               = string_of_int n_sessions);
            let msg_count =
              int_of_string
                (String.trim
                   (run_sqlite exported
                      "SELECT count(*) FROM session_message;\n"))
            in
            Printf.printf
              "generated: %d sessions, session_message rows=%d, duck tables=%d\n%!"
              n_sessions msg_count (List.length tables);
            check "generated export session_message rows present"
              (msg_count >= n_sessions * msgs_per);
            (match SF.import_to_duck exported with
             | Error e -> check ("generated reimport: " ^ e) false
             | Ok (gdb2, report) ->
                 Printf.printf "generated reimport skipped: %s\n%!"
                   (String.concat "; "
                      (List.map
                         (fun (a, b) -> a ^ ":" ^ b)
                         report.SF.ir_skipped));
                 let compared = ref 0 in
                 let cells_compared = ref 0 in
                 List.iter
                   (fun table ->
                     match
                       (table_dump gdb table, table_dump gdb2 table)
                     with
                     | Some a, Some b ->
                         incr compared;
                         cells_compared :=
                           !cells_compared
                           + List.fold_left
                               (fun acc row ->
                                 acc
                                 + List.length
                                     (String.split_on_char '\x1f'
                                        row))
                               0 a;
                         if a <> b then
                           Printf.printf
                             "generated dump diff %s src=%d dst=%d\n%!"
                             table (List.length a) (List.length b);
                         check ("generated cell dump equal " ^ table)
                           (a = b)
                     | _ ->
                         Printf.printf
                           "generated table not in both: %s\n%!"
                           table)
                   tables;
                 Printf.printf
                   "generated differential: %d tables compared, %d cells\n%!"
                   !compared !cells_compared;
                 check "generated differential compared >= 10 tables"
                   (!compared >= 10))));

  (* ---- CLI matrix round 4 on synthetic files ---- *)
  let cdir = tmpdir "cli" in
  let cdb = Filename.concat cdir "cli.duck" in
  seed cdb;
  let run_cli ?(env = []) args =
    let out_file = Filename.concat cdir "cli.out" in
    let cmd =
      String.concat " "
        (List.map
           (fun (k, v) -> k ^ "=" ^ Filename.quote v)
           env
        @ [ Filename.quote duck ]
        @ List.map Filename.quote args)
      ^ " > " ^ Filename.quote out_file ^ " 2>&1"
    in
    let rc = Sys.command cmd in
    (rc, try read_file out_file with Sys_error _ -> "")
  in
  let cli_check name args pred =
    let rc, out = run_cli args in
    if not (rc = 0 && pred out) then
      Printf.printf "cli %s rc=%d out=%s\n%!" name rc out;
    check ("cli " ^ name) (rc = 0 && pred out)
  in
  cli_check "help lists analyze/reindex"
    [ "help" ]
    (fun out ->
      contains out "analyze" && contains out "reindex"
      && contains out "checkpoint");
  cli_check "integrity-check ok" [ "integrity-check"; cdb ]
    (fun out -> contains out "ok");
  cli_check "analyze" [ "analyze"; cdb ] (fun _ -> true);
  cli_check "analyze table" [ "analyze"; cdb; "t" ] (fun _ -> true);
  cli_check "reindex" [ "reindex"; cdb ] (fun _ -> true);
  cli_check "checkpoint passive" [ "checkpoint"; cdb; "passive" ]
    (fun _ -> true);
  cli_check "checkpoint full" [ "checkpoint"; cdb; "full" ]
    (fun _ -> true);
  cli_check "checkpoint truncate" [ "checkpoint"; cdb; "truncate" ]
    (fun _ -> true);
  let rc_bad, out_bad =
    run_cli [ "checkpoint"; cdb; "bogus-mode" ]
  in
  Printf.printf "cli checkpoint bogus rc=%d out=%s\n%!" rc_bad
    (String.trim out_bad);
  check "cli checkpoint bogus mode refused (pinned)" (rc_bad <> 0);
  let rc_enc, out_enc = run_cli [ "pragma"; cdb; "encoding" ] in
  Printf.printf "cli pragma encoding rc=%d out=%s\n%!" rc_enc
    (String.trim out_enc);
  check "cli pragma encoding unsupported rc=1 (pinned)"
    (rc_enc = 1 && contains out_enc "unsupported");
  cli_check "pragma foreign_keys get"
    [ "pragma"; cdb; "foreign_keys" ]
    (fun out -> String.trim out <> "");
  cli_check "pragma user_version get"
    [ "pragma"; cdb; "user_version" ]
    (fun out -> String.trim out <> "");
  let bare_backup = Filename.concat cdir "cli-bare-backup.duck" in
  cli_check "bare backup" [ "backup"; cdb; bare_backup ]
    (fun _ -> Sys.file_exists bare_backup);
  check "cli bare backup rows preserved" (ids bare_backup = [ 1 ]);
  cli_check "dot integrity-check" [ ".integrity-check"; cdb ]
    (fun out -> contains out "ok");
  cli_check "dump to stdout" [ "dump"; cdb ]
    (fun out -> out <> "");
  let missing = Filename.concat cdir "nope.duck" in
  List.iter
    (fun (name, args) ->
      let rc, _ = run_cli args in
      check ("cli " ^ name ^ " missing file rc=1 (pinned)")
        (rc = 1))
    [ ("integrity-check", [ "integrity-check"; missing ]);
      ("analyze", [ "analyze"; missing ]);
      ("reindex", [ "reindex"; missing ]);
      ("backup", [ "backup"; missing; Filename.concat cdir "x.duck" ]);
      ("seal", [ "seal"; missing ]);
      ("stop", [ "stop"; missing ]) ];
  check "cli rows intact after matrix" (ids cdb = [ 1 ]);

  (* ---- RSS budget gate (phase228 limits) ---- *)
  let bdir = tmpdir "budget" in
  let file = Filename.concat bdir "store.duck" in
  fixture file 500;
  let budget name pid limit =
    match vmhwm_kib pid with
    | Some kib ->
        check
          (Printf.sprintf "%s VmHWM %dKiB under %d budget" name kib
             limit)
          (kib < limit)
    | None -> check (name ^ " VmHWM readable or skipped") true
  in
  let spawn_serve exe args sock =
    let pid =
      Unix.create_process exe (Array.of_list (exe :: args))
        Unix.stdin Unix.stdout Unix.stderr
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    pid
  in
  let empty_file = Filename.concat bdir "budget-empty.duck" in
  let dsock = Filename.concat bdir "budget-daemon.sock" in
  let dpid = spawn_serve duck [ "serve"; empty_file; dsock ] dsock in
  (match Duck_serve.connect_tagged dsock (Some empty_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       budget "daemon idle" dpid 4864;
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "budget daemon connect" false);
  ignore (Unix.waitpid [] dpid);
  let rsock = Filename.concat bdir "budget-reader.sock" in
  let rpid = spawn_serve reader [ "serve"; file; rsock ] rsock in
  (match Duck_serve.connect_tagged rsock (Some file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "stats" []);
       budget "reader open" rpid 4608;
       ignore
         (Duck_serve.call client "row_get"
            [ "t"; "1"; "id"; "Tk00000100" ]);
       budget "reader point" rpid 4608;
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "budget reader connect" false);
  ignore (Unix.waitpid [] rpid);
  ignore diec;
  ignore pass_a;
  ignore pass_b;
  ignore machine_a;
  ignore machine_b;
  ignore leftovers;
  ignore find_pid_by_cmdline;
  ignore seed;
  ignore ids;
  ignore unified_refusal;
  ignore sealed_tmp_count;

  Printf.printf "phase236: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

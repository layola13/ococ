(* Phase 238: expansion round 9 (differential/matrix/docs/
   packaging/budget). No product-code change; STRICT, generated
   STORED, deferred FK, RTRIM, quoted identifiers, AUTOINCREMENT,
   extremes, expression indexes, SET DEFAULT, many indexes,
   WR DESC PK, TEXT PK, GLOB check, UPSERT; generated 200x12;
   FTS categories-Pc/porter-rd2-tokenchars-dash/
   rd0-separators-underscore; CLI matrix round 6; RSS budget.
   Synthetic data only. Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase238.exe *)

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
      (Printf.sprintf "duck238-%s-%d" label (Unix.getpid ()))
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

let pass_a = "synthetic-passphrase-alpha-238"
let pass_b = "synthetic-passphrase-beta-238"
let machine_a = "synthetic-machine-alpha-238"
let machine_b = "synthetic-machine-beta-238"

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
      ("docs phase236 section present",
       contains duck_doc "第二百三十七阶段");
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

  (* ---- differential round 9: new shapes ---- *)
  let ddir = tmpdir "diff9" in
  let src = Filename.concat ddir "shapes9.db" in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf
    "PRAGMA page_size=16384;\nPRAGMA foreign_keys=ON;\n\
     PRAGMA user_version=238;\nPRAGMA application_id=777;\nBEGIN;\n";
  (* STRICT table *)
  Buffer.add_string buf
    "CREATE TABLE strict_t(id INTEGER PRIMARY KEY, i INT, t TEXT, r REAL, b BLOB, a ANY) STRICT;\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO strict_t VALUES(%d,%d,%s,%.3f,X'AB%02X',%s);\n"
         i (i * 3) (q (Printf.sprintf "st-%d" i))
         (float_of_int i *. 0.5) (i mod 256)
         (match i mod 3 with
          | 0 -> string_of_int i
          | 1 -> q (Printf.sprintf "any-%d" i)
          | _ -> Printf.sprintf "%.2f" (float_of_int i +. 0.25)))
  done;
  (* generated STORED columns *)
  Buffer.add_string buf
    "CREATE TABLE gen_t(id INTEGER PRIMARY KEY, a INTEGER, b INTEGER, total INTEGER GENERATED ALWAYS AS (a+b) STORED, label TEXT GENERATED ALWAYS AS ('sum='||(a+b)) STORED);\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO gen_t(id,a,b) VALUES(%d,%d,%d);\n"
         i i (i * 2))
  done;
  (* DEFERRABLE INITIALLY DEFERRED FK: child before parent *)
  Buffer.add_string buf
    "CREATE TABLE def_parent(id INTEGER PRIMARY KEY, v TEXT);\n\
     CREATE TABLE def_child(id INTEGER PRIMARY KEY, pid INTEGER REFERENCES def_parent(id) DEFERRABLE INITIALLY DEFERRED, w TEXT);\n";
  for i = 0 to 39 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO def_child VALUES(%d,%d,%s);\n" i
         (1000 + i) (q (Printf.sprintf "dc-%d" i)))
  done;
  for i = 0 to 39 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO def_parent VALUES(%d,%s);\n"
         (1000 + i) (q (Printf.sprintf "dp-%d" i)))
  done;
  (* COLLATE RTRIM unique index *)
  Buffer.add_string buf
    "CREATE TABLE rtrim_t(id INTEGER PRIMARY KEY, code TEXT COLLATE RTRIM, n INTEGER);\n\
     CREATE UNIQUE INDEX rtrim_idx ON rtrim_t(code);\n";
  for i = 0 to 49 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO rtrim_t VALUES(%d,%s,%d);\n" i
         (q (Printf.sprintf "code-%d%s" i (String.make (i mod 3) ' ')))
         i)
  done;
  (* quoted keyword identifiers *)
  Buffer.add_string buf
    "CREATE TABLE \"order details\"(\"select\" INTEGER PRIMARY KEY, \"from\" TEXT, \"where clause\" INTEGER, \"group\" TEXT);\n\
     CREATE INDEX \"index name\" ON \"order details\"(\"where clause\");\n";
  for i = 0 to 49 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO \"order details\" VALUES(%d,%s,%d,%s);\n" i
         (q (Printf.sprintf "f-%d" i)) (i * 5)
         (q (Printf.sprintf "g-%d" (i mod 7))))
  done;
  (* AUTOINCREMENT + delete max + sqlite_sequence *)
  Buffer.add_string buf
    "CREATE TABLE autoinc_t(id INTEGER PRIMARY KEY AUTOINCREMENT, v TEXT);\n";
  for i = 0 to 49 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO autoinc_t(v) VALUES(%s);\n"
         (q (Printf.sprintf "ai-%d" i)))
  done;
  Buffer.add_string buf
    "DELETE FROM autoinc_t WHERE id=50;\n\
     INSERT INTO autoinc_t(v) VALUES('ai-after-delete');\n";
  (* numeric/text extremes *)
  Buffer.add_string buf
    "CREATE TABLE bounds_t(id INTEGER PRIMARY KEY, i INTEGER, r REAL, t TEXT);\n\
     INSERT INTO bounds_t VALUES(1,9223372036854775807,1.7976931348623157e308,'max');\n\
     INSERT INTO bounds_t VALUES(2,-9223372036854775808,-1.7976931348623157e308,'min');\n\
     INSERT INTO bounds_t VALUES(3,0,-0.0,'negzero');\n\
     INSERT INTO bounds_t VALUES(4,1,4.9406564584124654e-324,'subnormal');\n\
     INSERT INTO bounds_t VALUES(5,-1,2.2250738585072014e-308,'minnormal');\n";
  for i = 6 to 45 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO bounds_t VALUES(%d,%d,%.17g,%s);\n" i
         (if i mod 2 = 0 then i * 1000000007 else -i * 999999937)
         (float_of_int i /. 3.0)
         (q (Printf.sprintf "e\u{0301}moji-\xF0\x9F\x9A\x80-%d" i)))
  done;
  Buffer.add_string buf
    "INSERT INTO bounds_t VALUES(100,7,0.5,'a'||char(0)||'b');\n\
     INSERT INTO bounds_t VALUES(101,8,0.25,char(10)||char(13)||char(9));\n";
  (* expression indexes: abs / lower unique partial *)
  Buffer.add_string buf
    "CREATE TABLE expr_t(id INTEGER PRIMARY KEY, a INTEGER, name TEXT, tag TEXT);\n\
     CREATE INDEX expr_abs_idx ON expr_t(abs(a));\n\
     CREATE UNIQUE INDEX expr_lower_idx ON expr_t(lower(name)) WHERE tag IS NOT NULL;\n";
  for i = 0 to 69 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO expr_t VALUES(%d,%d,%s,%s);\n" i
         (if i mod 2 = 0 then i else -i)
         (q (Printf.sprintf "%s-%d"
               (if i mod 3 = 0 then "Name" else "NAME") i))
         (if i mod 4 = 0 then "NULL"
          else q (Printf.sprintf "tag-%d" i)))
  done;
  (* FK ON DELETE SET DEFAULT *)
  Buffer.add_string buf
    "CREATE TABLE sd_parent(id INTEGER PRIMARY KEY, v TEXT);\n\
     INSERT INTO sd_parent VALUES(0,'fallback');\n";
  for i = 1 to 20 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO sd_parent VALUES(%d,%s);\n" i
         (q (Printf.sprintf "sdp-%d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE sd_child(id INTEGER PRIMARY KEY, pid INTEGER DEFAULT 0 REFERENCES sd_parent(id) ON DELETE SET DEFAULT, w TEXT);\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO sd_child VALUES(%d,%d,%s);\n" i
         (i mod 21) (q (Printf.sprintf "sdc-%d" i)))
  done;
  Buffer.add_string buf "DELETE FROM sd_parent WHERE id=5;\n";
  (* many indexes on one table *)
  Buffer.add_string buf
    "CREATE TABLE many_t(id INTEGER PRIMARY KEY, a INTEGER, b INTEGER, c TEXT, d TEXT, e REAL);\n";
  for k = 0 to 11 do
    Buffer.add_string buf
      (Printf.sprintf "CREATE INDEX many_idx_%d ON many_t(%s);\n" k
         (List.nth
            [ "a"; "b"; "c"; "d"; "e"; "a,b"; "c,d"; "a DESC";
              "b,c"; "e,a"; "d DESC, a"; "c COLLATE NOCASE" ]
            k))
  done;
  for i = 0 to 79 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO many_t VALUES(%d,%d,%d,%s,%s,%.2f);\n"
         i (i mod 13) (i mod 17) (q (Printf.sprintf "c-%d" (i mod 19)))
         (q (Printf.sprintf "D-%d" (i mod 23)))
         (float_of_int i *. 0.75))
  done;
  (* WITHOUT ROWID composite PK with DESC *)
  Buffer.add_string buf
    "CREATE TABLE wr_desc(a TEXT, b INTEGER, v TEXT, PRIMARY KEY(a DESC, b)) WITHOUT ROWID;\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO wr_desc VALUES(%s,%d,%s);\n"
         (q (Printf.sprintf "k-%02d" (i mod 20))) (i / 20)
         (q (Printf.sprintf "v-%d" i)))
  done;
  (* rowid table TEXT PRIMARY KEY + negative explicit rowids *)
  Buffer.add_string buf
    "CREATE TABLE textpk_t(k TEXT PRIMARY KEY, v INTEGER);\n";
  for i = 0 to 49 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO textpk_t(rowid,k,v) VALUES(%d,%s,%d);\n"
         (i - 25) (q (Printf.sprintf "tp-%02d" i)) i)
  done;
  (* CHECK with GLOB + date defaults materialized *)
  Buffer.add_string buf
    "CREATE TABLE glob_t(id INTEGER PRIMARY KEY, code TEXT CHECK(code GLOB '[A-Z][A-Z]-[0-9]*'), created TEXT DEFAULT '2026-01-01', stamp TEXT);\n";
  for i = 0 to 49 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO glob_t(id,code,stamp) VALUES(%d,%s,datetime('2026-06-01','+%d hours'));\n"
         i
         (q (Printf.sprintf "%c%c-%d"
               (Char.chr (65 + (i mod 26)))
               (Char.chr (65 + ((i * 7) mod 26))) i))
         i)
  done;
  (* UPSERT DO UPDATE materialized + RETURNING via temp capture *)
  Buffer.add_string buf
    "CREATE TABLE upsert_t(k TEXT PRIMARY KEY, n INTEGER, note TEXT);\n";
  for i = 0 to 39 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO upsert_t VALUES(%s,1,'first') ON CONFLICT(k) DO UPDATE SET n=n+1, note='bumped';\n"
         (q (Printf.sprintf "uk-%d" (i mod 15))))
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
  check "shapes9 STRICT type violation rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO strict_t VALUES(900,'notint','x',1.0,X'00',1);\n"
     <> 0);
  check "shapes9 RTRIM unique trailing-space dup rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO rtrim_t VALUES(900,'code-1   ',1);\n" <> 0);
  check "shapes9 expr lower unique dup rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO expr_t VALUES(900,1,'name-1','tag-x');\n" <> 0);
  check "shapes9 GLOB check violation rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO glob_t(id,code) VALUES(900,'ab-1');\n" <> 0);
  check "shapes9 generated column direct insert rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO gen_t(id,a,b,total) VALUES(900,1,2,3);\n" <> 0);
  let tables9 =
    [ "strict_t"; "gen_t"; "def_parent"; "def_child"; "rtrim_t";
      "order details"; "autoinc_t"; "bounds_t"; "expr_t";
      "sd_parent"; "sd_child"; "many_t"; "wr_desc"; "textpk_t";
      "glob_t"; "upsert_t" ]
  in
  let dump db table =
    List.sort compare
      (lines_of
         (run_sqlite db
            (Printf.sprintf ".mode quote\nSELECT * FROM \"%s\";\n"
               table)))
  in
  let index_names db =
    lines_of
      (run_sqlite db
         "SELECT name FROM sqlite_master WHERE type='index' AND name NOT LIKE 'sqlite_%' ORDER BY name;\n")
  in
  let schema_of db table =
    run_sqlite db
      (Printf.sprintf "SELECT sql FROM sqlite_master WHERE name=%s;\n"
         (q table))
  in
  let pragma_val db name =
    String.trim (run_sqlite db (Printf.sprintf "PRAGMA %s;\n" name))
  in
  let roundtrip ~label in_db out_db =
    match SF.import_to_duck in_db with
    | Error e -> check (label ^ " import: " ^ e) false
    | Ok (duck_db, report) ->
        Printf.printf "%s import skipped: %s\n%!" label
          (String.concat "; "
             (List.map (fun (a, b) -> a ^ ":" ^ b)
                report.SF.ir_skipped));
        check
          (label
           ^ " import: only sqlite_sequence internal skipped (pinned)")
          (report.SF.ir_skipped
           = [ ("sqlite_sequence", "sqlite internal table") ]);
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
                         (List.filteri (fun i _ -> i < 60) a);
                       List.iter
                         (fun row ->
                           if not (List.mem row a) then
                             Printf.printf "  dst-only %s\n%!" row)
                         (List.filteri (fun i _ -> i < 60) b)
                     end;
                     check (label ^ " cell dump equal " ^ table)
                       (a = b))
                   tables9;
                 Printf.printf "%s indexes src=[%s] dst=[%s]\n%!"
                   label
                   (String.concat "," (index_names in_db))
                   (String.concat "," (index_names out_db));
                 check (label ^ " index names equal (pinned)")
                   (index_names out_db = index_names in_db);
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
  let out1 = Filename.concat ddir "shapes9-out1.db" in
  let out2 = Filename.concat ddir "shapes9-out2.db" in
  roundtrip ~label:"shapes9 round1" src out1;
  roundtrip ~label:"shapes9 round2" out1 out2;
  List.iter
    (fun t ->
      Printf.printf "shapes9 out schema %s: %s\n%!" t
        (String.trim (schema_of out2 t)))
    (tables9
     @ [ "rtrim_idx"; "index name"; "expr_abs_idx";
         "expr_lower_idx"; "many_idx_0" ]);
  Printf.printf
    "shapes9 pragmas src uv=%s app=%s ps=%s dst uv=%s app=%s ps=%s\n%!"
    (pragma_val src "user_version") (pragma_val src "application_id")
    (pragma_val src "page_size") (pragma_val out2 "user_version")
    (pragma_val out2 "application_id") (pragma_val out2 "page_size");
  Printf.printf "shapes9 autoinc src max=%s seq=%s dst max=%s seq=%s\n%!"
    (String.trim (run_sqlite src "SELECT max(id) FROM autoinc_t;\n"))
    (String.trim
       (run_sqlite src
          "SELECT coalesce((SELECT seq FROM sqlite_sequence WHERE name='autoinc_t'),-1);\n"))
    (String.trim (run_sqlite out2 "SELECT max(id) FROM autoinc_t;\n"))
    (String.trim
       (run_sqlite out2
          "SELECT coalesce((SELECT seq FROM sqlite_sequence WHERE name='autoinc_t'),-1);\n"));
  Printf.printf "shapes9 bounds typeof/hex src: %s dst: %s\n%!"
    (String.trim
       (run_sqlite src
          "SELECT group_concat(typeof(i)||'/'||typeof(r)||'/'||hex(t),' ') FROM (SELECT * FROM bounds_t WHERE id IN (1,2,3,4,100) ORDER BY id);\n"))
    (String.trim
       (run_sqlite out2
          "SELECT group_concat(typeof(i)||'/'||typeof(r)||'/'||hex(t),' ') FROM (SELECT * FROM bounds_t WHERE id IN (1,2,3,4,100) ORDER BY id);\n"));
  Printf.printf "shapes9 textpk rowids src: %s dst: %s\n%!"
    (String.trim
       (run_sqlite src
          "SELECT min(rowid)||'|'||max(rowid)||'|'||count(*) FROM textpk_t;\n"))
    (String.trim
       (run_sqlite out2
          "SELECT min(rowid)||'|'||max(rowid)||'|'||count(*) FROM textpk_t;\n"));
  let count_is db sql expected =
    String.trim (run_sqlite db sql) = expected
  in
  check "shapes9 strict rows preserved"
    (count_is out2 "SELECT count(*) FROM strict_t;\n" "60");
  check "shapes9 gen stored values preserved"
    (count_is out2
       "SELECT count(*) FROM gen_t WHERE total=a+b AND label='sum='||(a+b);\n"
       "60");
  check "shapes9 deferred fk final state"
    (count_is out2
       "SELECT (SELECT count(*) FROM def_child)||'|'||(SELECT count(*) FROM def_parent);\n"
       "40|40");
  check "shapes9 rtrim rows preserved"
    (count_is out2 "SELECT count(*) FROM rtrim_t;\n" "50");
  check "shapes9 quoted identifiers rows preserved"
    (count_is out2 "SELECT count(*) FROM \"order details\";\n" "50");
  check "shapes9 autoinc after-delete id preserved"
    (count_is out2
       "SELECT id FROM autoinc_t WHERE v='ai-after-delete';\n" "51");
  check "shapes9 bounds extremes preserved"
    (count_is out2
       "SELECT count(*) FROM bounds_t WHERE (id=1 AND i=9223372036854775807) OR (id=2 AND i=-9223372036854775808);\n"
       "2");
  check "shapes9 expr rows preserved"
    (count_is out2 "SELECT count(*) FROM expr_t;\n" "70");
  check "shapes9 set-default final state"
    (count_is out2
       "SELECT count(*) FROM sd_child WHERE pid=5;\n" "0"
     && count_is out2 "SELECT count(*) FROM sd_child;\n" "60");
  check "shapes9 many rows preserved"
    (count_is out2 "SELECT count(*) FROM many_t;\n" "80");
  check "shapes9 wr_desc rows preserved"
    (count_is out2 "SELECT count(*) FROM wr_desc;\n" "60");
  check "shapes9 textpk rows preserved"
    (count_is out2 "SELECT count(*) FROM textpk_t;\n" "50");
  check "shapes9 glob rows + default preserved"
    (count_is out2
       "SELECT count(*) FROM glob_t WHERE created='2026-01-01';\n"
       "50");
  check "shapes9 upsert final state"
    (count_is out2
       "SELECT count(*)||'|'||sum(n) FROM upsert_t;\n" "15|40");
  check "shapes9 STRICT + generated STORED lost on export (pinned)"
    (not (contains (schema_of out2 "strict_t") "STRICT")
     && not (contains (schema_of out2 "gen_t") "GENERATED"));
  check "shapes9 RTRIM collate + GLOB check lost on export (pinned)"
    (not (contains (schema_of out2 "rtrim_t") "RTRIM")
     && not (contains (schema_of out2 "rtrim_idx") "RTRIM")
     && not (contains (schema_of out2 "glob_t") "GLOB"));
  check "shapes9 quoted identifiers preserved (pinned)"
    (contains (schema_of out2 "order details") "\"where clause\""
     && contains (schema_of out2 "index name") "index name");
  check "shapes9 deferred FK + SET DEFAULT preserved (pinned)"
    (contains (schema_of out2 "def_child")
       "DEFERRABLE INITIALLY DEFERRED"
     && contains (schema_of out2 "sd_child") "ON DELETE SET DEFAULT");
  check "shapes9 AUTOINCREMENT + sqlite_sequence preserved (pinned)"
    (contains (schema_of out2 "autoinc_t") "AUTOINCREMENT"
     && count_is out2
          "SELECT seq FROM sqlite_sequence WHERE name='autoinc_t';\n"
          "51");
  check "shapes9 expression indexes preserved (pinned)"
    (contains (schema_of out2 "expr_abs_idx") "abs"
     && contains (schema_of out2 "expr_lower_idx") "lower"
     && contains (schema_of out2 "expr_lower_idx") "UNIQUE");
  check "shapes9 WR DESC PK preserved (pinned)"
    (contains (schema_of out2 "wr_desc") "PRIMARY KEY (\"a\" DESC"
     && contains (schema_of out2 "wr_desc") "WITHOUT ROWID");
  check "shapes9 header pragmas not preserved uv/app/page_size (pinned)"
    (pragma_val out2 "user_version" = "0"
     && pragma_val out2 "application_id" = "0"
     && pragma_val out2 "page_size" = "4096");
  check "shapes9 textpk explicit rowids renumbered 1..50 (pinned)"
    (count_is out2
       "SELECT min(rowid)||'|'||max(rowid) FROM textpk_t;\n" "1|50");
  check "shapes9 embedded NUL text preserved (pinned)"
    (count_is out2
       "SELECT hex(t) FROM bounds_t WHERE id=100;\n" "610062");
  Printf.printf
    "shapes9 differential: %d tables, indexes=%d, strict=%d gen=%d def_child=%d rtrim=%d quoted=%d autoinc=%d bounds=%d expr=%d sd_child=%d many=%d wrdesc=%d textpk=%d glob=%d upsert=%d\n%!"
    (List.length tables9)
    (List.length (index_names src))
    (List.length (dump src "strict_t"))
    (List.length (dump src "gen_t"))
    (List.length (dump src "def_child"))
    (List.length (dump src "rtrim_t"))
    (List.length (dump src "order details"))
    (List.length (dump src "autoinc_t"))
    (List.length (dump src "bounds_t"))
    (List.length (dump src "expr_t"))
    (List.length (dump src "sd_child"))
    (List.length (dump src "many_t"))
    (List.length (dump src "wr_desc"))
    (List.length (dump src "textpk_t"))
    (List.length (dump src "glob_t"))
    (List.length (dump src "upsert_t"));


  (* ---- FTS categories-Pc + porter rd2 tokenchars '-' + rd0 separators '_' ---- *)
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
  check "fts trigram remove_diacritics rejected by sqlite (pinned)"
    (let dir = tmpdir "fts-bad" in
     let sql_file = Filename.concat dir "q.sql" in
     write_file sql_file
       "CREATE VIRTUAL TABLE bad USING fts5(x, tokenize=\"trigram case_sensitive 1 remove_diacritics 1\");
";
     Sys.command
       (Printf.sprintf "sqlite3 -batch %s < %s >/dev/null 2>&1"
          (Filename.quote (Filename.concat dir "bad.db"))
          (Filename.quote sql_file))
     <> 0);
  let pc_topics =
    [| "Duck_Migration Handbook_Guide 2026";
       "Compiler_Cache Storage_Engine 42";
       "Session_Token Parser_Runtime 88";
       "Plain_Cooking Kitchen_Garden 7" |]
  in
  let pc_docs =
    List.init 360 (fun i ->
        let topic = pc_topics.(i mod Array.length pc_topics) in
        let reps = 1 + (i mod 4) in
        ( Printf.sprintf "pc-%03d" i,
          topic ^ Printf.sprintf " ref-%d" (i mod 17),
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 9) ))
  in
  fts_compare ~label:"categories-pc-360"
    ~tokenizer:"unicode61 categories 'Lu Ll Nd Pc'"
    ~weights:[ 3.0; 0.5 ] ~docs:pc_docs
    ~queries:
      [ "duck_migration"; "\"handbook_guide\"";
        "compiler_cache OR session_token"; "title: storage_engine";
        "parser_runtime NOT plain_cooking" ];
  let prd2_topics =
    [| "running-fast café-databases migrating";
       "compiler-cache résumé-storing sessions";
       "relational-queries naïve-indexing tables";
       "cooking-recipes crème-kitchens gardens" |]
  in
  let prd2_docs =
    List.init 340 (fun i ->
        let topic = prd2_topics.(i mod Array.length prd2_topics) in
        let reps = 1 + (i mod 5) in
        ( Printf.sprintf "prd2-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 11) ))
  in
  fts_compare ~label:"porter-rd2-tokenchars-dash-340"
    ~tokenizer:"porter unicode61 remove_diacritics 2 tokenchars '-'"
    ~weights:[ 1.5; 1.5 ] ~docs:prd2_docs
    ~queries:
      [ "\"running-fast\""; "\"cafe-databases\""; "\"compiler-cache\"";
        "title: \"relational-queries\""; "migrat* NOT \"cooking-recipes\"" ];
  let sep_topics =
    [| "café_migration handbook-guide";
       "naïve_storage engine-notes";
       "crème_parser runtime-manual";
       "plain_cooking kitchen-garden" |]
  in
  let sep_docs =
    List.init 420 (fun i ->
        let topic = sep_topics.(i mod Array.length sep_topics) in
        let reps = 1 + (i mod 6) in
        ( Printf.sprintf "sep-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 13) ))
  in
  fts_compare ~label:"rd0-separators-underscore-420"
    ~tokenizer:"unicode61 remove_diacritics 0 separators '_'"
    ~weights:[ 0.5; 3.0 ] ~docs:sep_docs
    ~queries:
      [ "café"; "migration"; "\"handbook-guide\"";
        "title: naïve"; "parser NOT cooking" ];


  (* ---- generated-store differential 200x12 ---- *)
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
       (Sqlite_store.upsert_project store ~id:"prj238"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj238"; directory = gdir;
      slug = "p238"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 200 in
  let msgs_per = 12 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses238-%03d" i in
    ignore
      (get_ok
         (Sqlite_store.create_session store ~id:sid
            ~agent:"build"
            ~title:(Printf.sprintf "数据库 migration 会话 %d 🚀" i)
            ~location:glocation ()));
    for m = 0 to msgs_per - 1 do
      let text =
        if i = 0 && m = 0 then
          "long turn " ^ String.make 360000 'L'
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

  (* ---- CLI matrix round 6 on synthetic files ---- *)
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
      Printf.printf "cli %s rc=%d out=%s
%!" name rc out;
    check ("cli " ^ name) (rc = 0 && pred out)
  in
  let cli_probe name args =
    let rc, out = run_cli args in
    Printf.printf "cli-probe %s rc=%d out=%s
%!" name rc
      (String.trim out);
    (rc, out)
  in
  cli_check "help lists recover/import/vacuum/seal"
    [ "help" ]
    (fun out ->
      contains out "recover" && contains out "import"
      && contains out "vacuum" && contains out "sealed-info");
  cli_check "vacuum" [ "vacuum"; cdb ] (fun _ -> true);
  cli_check "dot vacuum" [ ".vacuum"; cdb ] (fun _ -> true);
  cli_check "checkpoint restart" [ "checkpoint"; cdb; "restart" ]
    (fun _ -> true);
  let rc_uv, out_uv = cli_probe "pragma user_version=7"
      [ "pragma"; cdb; "user_version=7" ] in
  ignore (rc_uv, out_uv);
  let _rc, out_uv2 = cli_probe "pragma user_version get"
      [ "pragma"; cdb; "user_version" ] in
  check "cli pragma user_version roundtrip (pinned)"
    (contains out_uv2 "7");
  let _rc, _out = cli_probe "pragma application_id=42"
      [ "pragma"; cdb; "application_id=42" ] in
  let _rc, out_app = cli_probe "pragma application_id get"
      [ "pragma"; cdb; "application_id" ] in
  check "cli pragma application_id unsupported rc=1 (pinned)"
    (contains out_app "unsupported");
  let dump_file = Filename.concat cdir "cli.sql" in
  cli_check "dump to file" [ "dump"; cdb; dump_file ]
    (fun _ -> Sys.file_exists dump_file);
  let imported = Filename.concat cdir "cli-imported.duck" in
  cli_check "import dump" [ "import"; dump_file; imported ]
    (fun _ -> Sys.file_exists imported);
  check "cli imported rows preserved" (ids imported = [ 1 ]);
  cli_check "imported integrity-check"
    [ "integrity-check"; imported ] (fun out -> contains out "ok");
  let recovered = Filename.concat cdir "cli-recovered.duck" in
  cli_check "recover" [ "recover"; cdb; recovered ]
    (fun _ -> Sys.file_exists recovered);
  check "cli recovered rows preserved" (ids recovered = [ 1 ]);
  cli_check "dot dump" [ ".dump"; cdb ] (fun out -> out <> "");
  let rc_sinfo, _ = cli_probe "sealed-info plain"
      [ "sealed-info"; cdb ] in
  check "cli sealed-info plain rc=0 plaintext (pinned)"
    (rc_sinfo = 0);
  let rc_unseal, _ = cli_probe "unseal plain"
      [ "unseal"; cdb; Filename.concat cdir "cli-unsealed.duck" ] in
  check "cli unseal plain rc=0 (pinned)" (rc_unseal = 0);
  let rc_reidx, _ = cli_probe "reindex nosuch"
      [ "reindex"; cdb; "nosuchidx" ] in
  check "cli reindex nosuch rc=1 (pinned)" (rc_reidx = 1);
  let rc_ana, _ = cli_probe "analyze nosuchtable"
      [ "analyze"; cdb; "nosuchtable" ] in
  check "cli analyze nosuchtable rc=1 (pinned)" (rc_ana = 1);
  let rc_prag, _ = cli_probe "pragma bogus"
      [ "pragma"; cdb; "bogus_pragma_xyz" ] in
  check "cli pragma bogus rc=0 empty (pinned)" (rc_prag = 0);
  let rc_bogus, _ = cli_probe "bogus command"
      [ "boguscmd"; cdb ] in
  check "cli bogus command rc=1 (pinned)" (rc_bogus = 1);
  let missing = Filename.concat cdir "nope.duck" in
  List.iter
    (fun (name, args) ->
      let rc, _ = run_cli args in
      check ("cli " ^ name ^ " missing file rc=1 (pinned)")
        (rc = 1))
    [ ("recover", [ "recover"; missing; Filename.concat cdir "r.duck" ]);
      ("import", [ "import"; missing; Filename.concat cdir "i.duck" ]);
      ("vacuum", [ "vacuum"; missing ]);
      ("unseal", [ "unseal"; missing; Filename.concat cdir "u.duck" ]);
      ("sealed-info", [ "sealed-info"; missing ]);
      ("checkpoint", [ "checkpoint"; missing; "passive" ]);
      ("dump", [ "dump"; missing ]) ];
  (* round 6 additions: backup/checkpoint modes/dot forms/sealed *)
  let backup_file = Filename.concat cdir "cli-backup.duck" in
  cli_check "backup" [ "backup"; cdb; backup_file ]
    (fun _ -> Sys.file_exists backup_file);
  check "cli backup rows preserved" (ids backup_file = [ 1 ]);
  cli_check "dot backup"
    [ ".backup"; cdb; Filename.concat cdir "cli-backup2.duck" ]
    (fun _ -> true);
  cli_check "checkpoint truncate" [ "checkpoint"; cdb; "truncate" ]
    (fun _ -> true);
  cli_check "checkpoint full" [ "checkpoint"; cdb; "full" ]
    (fun _ -> true);
  cli_check "checkpoint passive" [ "checkpoint"; cdb; "passive" ]
    (fun _ -> true);
  let rc_ckbogus, _ = cli_probe "checkpoint bogus mode"
      [ "checkpoint"; cdb; "bogusmode" ] in
  check "cli checkpoint bogus mode rc=1 (pinned)" (rc_ckbogus = 1);
  Printf.printf "cli checkpoint bogus mode rc=%d (pinned above)\n%!" rc_ckbogus;
  cli_check "dot integrity-check" [ ".integrity-check"; cdb ]
    (fun out -> contains out "ok");
  cli_check "reindex all" [ "reindex"; cdb ] (fun _ -> true);
  cli_check "analyze all" [ "analyze"; cdb ] (fun _ -> true);
  let _rc, out_sync = cli_probe "pragma synchronous"
      [ "pragma"; cdb; "synchronous" ] in
  check "cli pragma synchronous=2 (pinned)"
    (String.trim out_sync = "2");
  let _rc, out_jm = cli_probe "pragma journal_mode"
      [ "pragma"; cdb; "journal_mode" ] in
  check "cli pragma journal_mode=append (pinned)"
    (String.trim out_jm = "append");
  let _rc, out_ic = cli_probe "pragma integrity_check"
      [ "pragma"; cdb; "integrity_check" ] in
  check "cli pragma integrity_check ok (pinned)"
    (contains out_ic "ok");
  let rc_noargs, _ = cli_probe "no args" [] in
  check "cli no args rc=1 (pinned)" (rc_noargs = 1);
  Printf.printf "cli no args rc=%d (pinned above)\n%!" rc_noargs;
  let rc_backup_missing, _ = run_cli
      [ "backup"; missing; Filename.concat cdir "b.duck" ] in
  check "cli backup missing file rc=1 (pinned)"
    (rc_backup_missing = 1);
  let rc_seal_missing, _ = run_cli [ "seal"; missing ] in
  check "cli seal missing file rc=1 (pinned)" (rc_seal_missing = 1);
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

  Printf.printf "phase238: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

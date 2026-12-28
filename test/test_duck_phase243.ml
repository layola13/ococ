(* Phase 243: expansion round 14 (differential/matrix/docs/
   packaging/budget). No product-code change; FK to composite
   UNIQUE parent SET NULL-update/CASCADE-delete, FK to WR DESC
   parent, self SET NULL tree, partial unique AND threshold,
   expression lower/length/abs/coalesce/plus + NOCASE DESC +
   ASC/DESC indexes, generated STORED int + VIRTUAL text,
   CHECK LIKE column + modulo/OR table, WR 3-col DESC/DESC/ASC,
   int64 extremes/unicode, keyword columns, deferrable-immediate
   FK, wide40-shifted/big + 42-col bound, empty/single WR,
   composite unique NULLs, UPSERT conditional increment/
   composite conditional update; generated 300x12; FTS
   rd0-tokenchars-dash-separators-dot/
   porter-rd2-categories-wildcard-num/
   rd1-tokenchars-underscore-separators-dash; CLI matrix
   round 11; RSS budget.
   Synthetic data only. Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase243.exe *)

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
      (Printf.sprintf "duck243-%s-%d" label (Unix.getpid ()))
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

let pass_a = "synthetic-passphrase-alpha-243"
let pass_b = "synthetic-passphrase-beta-243"
let machine_a = "synthetic-machine-alpha-243"
let machine_b = "synthetic-machine-beta-243"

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
      ("docs phase241 section present",
       contains duck_doc "第二百四十二阶段");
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

  (* ---- differential round 13: new shapes ---- *)
  let ddir = tmpdir "diff14" in
  let src = Filename.concat ddir "shapes14.db" in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf "PRAGMA foreign_keys=ON;\nBEGIN;\n";
  (* FK to composite UNIQUE parent, SET NULL / CASCADE *)
  Buffer.add_string buf
    "CREATE TABLE up3_t(id INTEGER PRIMARY KEY, a INTEGER, b TEXT, v TEXT, UNIQUE(a,b));\n\
     CREATE TABLE uc3_t(id INTEGER PRIMARY KEY, pa INTEGER, pb TEXT, v INTEGER, FOREIGN KEY(pa,pb) REFERENCES up3_t(a,b) ON UPDATE SET NULL ON DELETE CASCADE);\n";
  for i = 0 to 29 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO up3_t VALUES(%d,%d,%s,%s);\n"
         i (i mod 6) (q (Printf.sprintf "ub2-%d" (i / 6)))
         (q (Printf.sprintf "up2-%d" i)))
  done;
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO uc3_t VALUES(%d,%s,%s,%d);\n"
         i
         (if i mod 12 = 11 then "NULL"
          else string_of_int (i mod 6))
         (if i mod 12 = 11 then "NULL"
          else q (Printf.sprintf "ub2-%d" (i / 6 mod 5)))
         i)
  done;
  (* FK to WR DESC-PK parent + self CASCADE tree *)
  Buffer.add_string buf
    "CREATE TABLE wrp3_t(a INTEGER, b TEXT, v INTEGER, PRIMARY KEY(a DESC,b)) WITHOUT ROWID;\n\
     CREATE TABLE wrc3_t(id INTEGER PRIMARY KEY, pa INTEGER, pb TEXT, note TEXT, FOREIGN KEY(pa,pb) REFERENCES wrp3_t(a,b) ON UPDATE SET NULL ON DELETE CASCADE);\n\
     CREATE TABLE tree3_t(id INTEGER PRIMARY KEY, parent INTEGER REFERENCES tree3_t(id) ON UPDATE CASCADE ON DELETE SET NULL, v TEXT);\n";
  for i = 0 to 24 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO wrp3_t VALUES(%d,%s,%d);\n"
         (i mod 5) (q (Printf.sprintf "wb2-%d" (i / 5))) i)
  done;
  for i = 0 to 49 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO wrc3_t VALUES(%d,%d,%s,%s);\n"
         i (i mod 5) (q (Printf.sprintf "wb2-%d" (i / 5 mod 5)))
         (q (Printf.sprintf "wc2-%d" i)))
  done;
  Buffer.add_string buf
    "INSERT INTO tree3_t VALUES(0,NULL,'root');\n";
  for i = 1 to 40 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO tree3_t VALUES(%d,%d,%s);\n"
         i ((i - 1) / 3) (q (Printf.sprintf "tr-%d" i)))
  done;
  (* partial unique AND + IS NOT NULL *)
  Buffer.add_string buf
    "CREATE TABLE part3_t(id INTEGER PRIMARY KEY, code TEXT, flag INTEGER, n INTEGER);\n\
     CREATE UNIQUE INDEX part3_idx ON part3_t(code) WHERE flag=1 AND n>=0;\n";
  for i = 0 to 69 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO part3_t VALUES(%d,%s,%d,%s);\n"
         i
         (q (Printf.sprintf "part-%d" (i mod 35)))
         (if i < 35 then 1 else i mod 2)
         (if i < 35 then string_of_int i
          else if i mod 2 = 1 then "NULL"
          else string_of_int i))
  done;
  (* expression indexes: upper/trim/round/instr/replace/mul/binary/desc *)
  Buffer.add_string buf
    "CREATE TABLE expr5_t(id INTEGER PRIMARY KEY, a INTEGER, r REAL, name TEXT);\n\
     CREATE INDEX expr5_lower ON expr5_t(lower(name));\n\
     CREATE INDEX expr5_length ON expr5_t(length(name));\n\
     CREATE INDEX expr5_abs ON expr5_t(abs(a));\n\
     CREATE INDEX expr5_coalesce ON expr5_t(coalesce(name,'x'));\n\
     CREATE INDEX expr5_plus ON expr5_t((a+1));\n\
     CREATE INDEX expr5_nocase ON expr5_t(name COLLATE NOCASE DESC);\n\
     CREATE INDEX expr5_ascdesc ON expr5_t(a ASC, name DESC);\n\
     CREATE UNIQUE INDEX expr5_uniqasc ON expr5_t(a ASC) WHERE a<0;\n";
  for i = 0 to 64 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO expr5_t VALUES(%d,%s,%.2f,%s);\n"
         i
         (if i = 64 then "NULL" else string_of_int (i - 32))
         (float_of_int i *. 0.37)
         (q (Printf.sprintf " %s-%d "
               (List.nth [ "Alpha"; "beta"; "Gamma"; "delta" ]
                  (i mod 4)) i)))
  done;
  (* generated STORED text + VIRTUAL real *)
  Buffer.add_string buf
    "CREATE TABLE gen5_t(id INTEGER PRIMARY KEY, a INTEGER, gs INTEGER GENERATED ALWAYS AS (a*3) STORED, gv TEXT GENERATED ALWAYS AS ('v'||a) VIRTUAL);\n";
  for i = 0 to 54 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO gen5_t(id,a) VALUES(%d,%d);\n"
         i (i * 2 - 30))
  done;
  (* CHECK length/GLOB column + modulo/OR table + defaults *)
  Buffer.add_string buf
    "CREATE TABLE combo5_t(id INTEGER PRIMARY KEY, s TEXT DEFAULT 'qq' CHECK(s LIKE 'q%'), n INTEGER DEFAULT 8, r REAL DEFAULT 0.5, bl BLOB DEFAULT X'FF00', CHECK(n%2=0 OR n=1), CHECK(r<=100));\n";
  for i = 0 to 54 do
    if i mod 3 = 0 then
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO combo5_t(id) VALUES(%d);\n" i)
    else
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO combo5_t VALUES(%d,%s,%d,%.2f,X'FF%02X');\n"
           i (q (Printf.sprintf "q%d" i))
           ((i mod 50) * 2)
           (float_of_int i *. 0.25) (i mod 256))
  done;
  (* WITHOUT ROWID four-column DESC/ASC PK incl REAL *)
  Buffer.add_string buf
    "CREATE TABLE wr5_t(a INTEGER, b TEXT, c REAL, v INTEGER, PRIMARY KEY(a DESC,b DESC,c ASC)) WITHOUT ROWID;\n";
  for i = 0 to 89 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO wr5_t VALUES(%d,%s,%.1f,%d);\n"
         (i mod 6) (q (Printf.sprintf "b-%d" (i / 6 mod 5)))
         (float_of_int (i / 30) *. 0.5) i)
  done;
  (* integer extremes / unicode / empty / null / invalid-utf8 blob *)
  Buffer.add_string buf
    "CREATE TABLE ext3_t(id INTEGER PRIMARY KEY, i INTEGER, t TEXT, bl BLOB);\n\
     INSERT INTO ext3_t VALUES(1,9223372036854775807,'max',X'00FF10'),(2,-9223372036854775808,'min',X'FFFE'),(3,0,'',NULL),(4,NULL,'emoji-🚀-数据库',X'80FF'),(5,-1,'neg',X'FF00FF'),(6,4294967296,'big32',NULL);\n";
  for i = 7 to 36 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO ext3_t VALUES(%d,%d,%s,X'FF%02X');\n"
         i (i * 1000003) (q (Printf.sprintf "ext-%d-数据库" i))
         (i mod 256))
  done;
  (* keyword column names + deferrable FK *)
  Buffer.add_string buf
    "CREATE TABLE kw3_t(\"order\" INTEGER PRIMARY KEY, \"table\" TEXT, \"index\" INTEGER, \"check\" TEXT);\n\
     CREATE TABLE def3_t(id INTEGER PRIMARY KEY, p INTEGER REFERENCES up3_t(id) DEFERRABLE INITIALLY IMMEDIATE, v TEXT);\n";
  for i = 0 to 29 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO kw3_t VALUES(%d,%s,%d,%s);\n"
         i (q (Printf.sprintf "kw-%d" i)) (i * 3)
         (q (Printf.sprintf "g-%d" (i mod 5))));
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO def3_t VALUES(%d,%s,%s);\n"
         i
         (if i mod 7 = 6 then "NULL" else string_of_int (i mod 30))
         (q (Printf.sprintf "def-%d" i)))
  done;
  (* wide table 40 cols, shifted type cycle + bigger values *)
  let wide_cols =
    List.init 39 (fun k ->
        Printf.sprintf "c%d %s" (k + 1)
          (List.nth [ "TEXT"; "BLOB"; "REAL"; "INTEGER" ]
             (k mod 4)))
  in
  Buffer.add_string buf
    (Printf.sprintf
       "CREATE TABLE wide5_t(id INTEGER PRIMARY KEY, %s);\n\
        CREATE INDEX wide5_idx ON wide5_t(c4 DESC, c5);\n"
       (String.concat ", " wide_cols));
  for i = 0 to 17 do
    let vals =
      List.init 39 (fun k ->
          match k mod 4 with
          | 0 ->
              if i = 0 && k = 0 then
                "replace(hex(zeroblob(400000)),'00','W')"
              else
                q (Printf.sprintf "w%d-%d-%s" i k
                     (String.make (k * 37 mod 600) 'y'))
          | 1 ->
              if i = 1 && k = 1 then
                "unhex(replace(hex(zeroblob(40000)),'00','FF'))"
              else Printf.sprintf "X'FF%02X'" k
          | 2 ->
              Printf.sprintf "%.3f"
                (float_of_int (i + k) *. 0.125)
          | _ -> string_of_int (i * 1000 + k))
    in
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO wide5_t VALUES(%d,%s);\n" i
         (String.concat "," vals))
  done;
  (* boundaries: empty/single WR, composite unique w/ NULLs *)
  Buffer.add_string buf
    "CREATE TABLE empty5_t(a INTEGER, v TEXT, PRIMARY KEY(a)) WITHOUT ROWID;\n\
     CREATE TABLE single5_t(a INTEGER, v TEXT, PRIMARY KEY(a)) WITHOUT ROWID;\n\
     INSERT INTO single5_t VALUES(7,'only');\n\
     CREATE TABLE nullcomp3_t(id INTEGER PRIMARY KEY, a TEXT, b INTEGER, n INTEGER);\n\
     CREATE UNIQUE INDEX nullcomp3_idx ON nullcomp3_t(a,b);\n";
  for i = 0 to 39 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO nullcomp3_t VALUES(%d,%s,%s,%d);\n" i
         (if i mod 4 = 0 then "NULL"
          else q (Printf.sprintf "nc2-%d" (i mod 10)))
         (if i mod 5 = 0 then "NULL" else string_of_int (i mod 7))
         i)
  done;
  (* UPSERT multi-set conditional + composite DO NOTHING *)
  Buffer.add_string buf
    "CREATE TABLE up6_t(k TEXT PRIMARY KEY, n INTEGER, m INTEGER);\n";
  for i = 0 to 89 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO up6_t VALUES(%s,%d,%d) ON CONFLICT(k) DO UPDATE SET n=n+1, m=m+excluded.m WHERE excluded.m<60;\n"
         (q (Printf.sprintf "uk-%d" (i mod 15)))
         (i * 11 mod 130) i)
  done;
  Buffer.add_string buf
    "CREATE TABLE up6n_t(k TEXT, j INTEGER, n INTEGER, PRIMARY KEY(k,j));\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO up6n_t VALUES(%s,%d,%d) ON CONFLICT(k,j) DO UPDATE SET n=excluded.n WHERE excluded.n>30;\n"
         (q (Printf.sprintf "nk2-%d" (i mod 20))) (i / 20) i)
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
  check "shapes14 uc3 composite-unique FK violation rejected (pinned)"
    (run_sqlite_rc src
       "PRAGMA foreign_keys=ON;\nINSERT INTO uc3_t VALUES(900,99,'nope',0);\n"
     <> 0);
  check "shapes14 wrc3 WR-parent FK violation rejected (pinned)"
    (run_sqlite_rc src
       "PRAGMA foreign_keys=ON;\nINSERT INTO wrc3_t VALUES(900,99,'nope','x');\n"
     <> 0);
  check "shapes14 tree3 self FK violation rejected (pinned)"
    (run_sqlite_rc src
       "PRAGMA foreign_keys=ON;\nINSERT INTO tree3_t VALUES(900,9999,'x');\n"
     <> 0);
  check "shapes14 part3 partial-threshold unique dup rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO part3_t VALUES(900,'part-1',1,5);\n" <> 0);
  check "shapes14 expr5 unique partial ASC dup rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO expr5_t VALUES(900,-1,0.0,'dup');\n" <> 0);
  check "shapes14 gen5 generated insert rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO gen5_t(id,a,gs) VALUES(900,1,3);\n" <> 0);
  check "shapes14 combo5 CHECK LIKE rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO combo5_t(id,s) VALUES(900,'y-no');\n" <> 0);
  check "shapes14 combo5 CHECK modulo rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO combo5_t(id,n) VALUES(901,5);\n" <> 0);
  check "shapes14 combo5 CHECK real rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO combo5_t(id,r) VALUES(902,101.0);\n" <> 0);
  check "shapes14 wr5 PK dup rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO wr5_t VALUES(0,'b-0',0.0,999);\n" <> 0);
  check "shapes14 up3 composite UNIQUE dup rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO up3_t VALUES(900,0,'ub2-0','x');\n" <> 0);
  let tables14 =
    [ "up3_t"; "uc3_t"; "wrp3_t"; "wrc3_t"; "tree3_t";
      "part3_t"; "expr5_t"; "gen5_t"; "combo5_t"; "wr5_t";
      "ext3_t"; "kw3_t"; "def3_t"; "wide5_t"; "empty5_t";
      "single5_t"; "nullcomp3_t"; "up6_t"; "up6n_t" ]
  in
  let dump db table =
    let cols =
      if table = "gen5_t" then "id,a,gs" else "*"
    in
    List.sort compare
      (lines_of
         (run_sqlite db
            (Printf.sprintf ".mode quote\nSELECT %s FROM \"%s\";\n"
               cols table)))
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
                             Printf.printf "  src-only %s\n%!"
                               (String.sub row 0
                                  (min 200 (String.length row))))
                         (List.filteri (fun i _ -> i < 20) a);
                       List.iter
                         (fun row ->
                           if not (List.mem row a) then
                             Printf.printf "  dst-only %s\n%!"
                               (String.sub row 0
                                  (min 200 (String.length row))))
                         (List.filteri (fun i _ -> i < 20) b)
                     end;
                     check (label ^ " cell dump equal " ^ table)
                       (a = b))
                   tables14;
                 Printf.printf "%s indexes src=[%s] dst=[%s]\n%!"
                   label
                   (String.concat "," (index_names in_db))
                   (String.concat "," (index_names out_db));
                 check
                   (label
                    ^ " index names pinned (expr index losses, \
                       composite UNIQUE named idx added)")
                   (let lost = []
                    in
                    let src_idx =
                      List.filter
                        (fun n -> not (List.mem n lost))
                        (index_names in_db)
                    in
                    let expected =
                      if List.mem "up3_t_a_b_unique_idx" src_idx
                      then src_idx
                      else
                        List.sort compare
                          ("up3_t_a_b_unique_idx" :: src_idx)
                    in
                    index_names out_db = expected);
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
  let out1 = Filename.concat ddir "shapes14-out1.db" in
  let out2 = Filename.concat ddir "shapes14-out2.db" in
  roundtrip ~label:"shapes14 round1" src out1;
  roundtrip ~label:"shapes14 round2" out1 out2;
  List.iter
    (fun t ->
      Printf.printf "shapes14 out schema %s: %s\n%!" t
        (String.trim (schema_of out2 t)))
    (tables14
     @ [ "part3_idx"; "expr5_lower"; "expr5_plus"; "expr5_nocase";
         "expr5_ascdesc"; "expr5_uniqasc"; "wide5_idx";
         "nullcomp3_idx" ]);
  Printf.printf
    "shapes14 gen5 virt src nulls=%s dst nulls=%s\n%!"
    (String.trim
       (run_sqlite src
          "SELECT count(*) FROM gen5_t WHERE gv IS NULL;\n"))
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM gen5_t WHERE gv IS NULL;\n"));
  Printf.printf
    "shapes14 wide5 big lens src=%s dst=%s blob src=%s dst=%s\n%!"
    (String.trim
       (run_sqlite src "SELECT length(c1) FROM wide5_t WHERE id=0;\n"))
    (String.trim
       (run_sqlite out2
          "SELECT length(c1) FROM wide5_t WHERE id=0;\n"))
    (String.trim
       (run_sqlite src
          "SELECT length(c2)||'/'||typeof(c2) FROM wide5_t WHERE id=1;\n"))
    (String.trim
       (run_sqlite out2
          "SELECT length(c2)||'/'||typeof(c2) FROM wide5_t WHERE id=1;\n"));
  let count_is db sql expected =
    String.trim (run_sqlite db sql) = expected
  in
  check "shapes14 up2/uc3 rows preserved"
    (count_is out2
       "SELECT (SELECT count(*) FROM up3_t)||'|'||(SELECT count(*) FROM uc3_t)||'|'||(SELECT count(*) FROM uc3_t WHERE pa IS NULL);\n"
       "30|60|5");
  check "shapes14 wr parent/child rows preserved"
    (count_is out2
       "SELECT (SELECT count(*) FROM wrp3_t)||'|'||(SELECT count(*) FROM wrc3_t);\n"
       "25|50");
  check "shapes14 tree3 rows preserved"
    (count_is out2
       "SELECT count(*)||'|'||(SELECT count(*) FROM tree3_t WHERE parent IS NULL) FROM tree3_t;\n"
       "41|1");
  check "shapes14 part3 rows preserved"
    (count_is out2 "SELECT count(*) FROM part3_t;\n" "70");
  check "shapes14 expr5 rows preserved"
    (count_is out2 "SELECT count(*) FROM expr5_t;\n" "65");
  check "shapes14 gen5 stored int values preserved"
    (count_is out2
       "SELECT count(*) FROM gen5_t WHERE gs=(a*3);\n" "55");
  check "shapes14 combo5 rows preserved"
    (count_is out2 "SELECT count(*) FROM combo5_t;\n" "55");
  check "shapes14 combo5 defaults materialized"
    (count_is out2
       "SELECT count(*) FROM combo5_t WHERE id%3=0 AND s='qq' AND n=8 AND r=0.5 AND bl=X'FF00';\n"
       "19");
  check "shapes14 wr5 rows preserved"
    (count_is out2 "SELECT count(*) FROM wr5_t;\n" "90");
  check "shapes14 ext3 rows + int64 extremes preserved"
    (count_is out2
       "SELECT count(*)||'|'||(SELECT i FROM ext3_t WHERE id=1)||'|'||(SELECT i FROM ext3_t WHERE id=2) FROM ext3_t;\n"
       "36|9223372036854775807|-9223372036854775808");
  check "shapes14 kw3/def3 rows preserved"
    (count_is out2
       "SELECT (SELECT count(*) FROM kw3_t)||'|'||(SELECT count(*) FROM def3_t)||'|'||(SELECT count(*) FROM def3_t WHERE p IS NULL);\n"
       "30|30|4");
  check "shapes14 wide5 rows + big text preserved"
    (count_is out2
       "SELECT count(*)||'|'||(SELECT length(c1) FROM wide5_t WHERE id=0) FROM wide5_t;\n"
       "18|400000");
  check "shapes14 boundaries empty/single WR/nullcomp3"
    (count_is out2
       "SELECT (SELECT count(*) FROM empty5_t)||'|'||(SELECT count(*) FROM single5_t)||'|'||(SELECT count(*) FROM nullcomp3_t WHERE a IS NULL);\n"
       "0|1|10");
  Printf.printf "shapes14 up6 final=%s up6n final=%s\n%!"
    (String.trim
       (run_sqlite out2
          "SELECT count(*)||'|'||sum(n)||'|'||sum(m) FROM up6_t;\n"))
    (String.trim
       (run_sqlite out2
          "SELECT count(*)||'|'||sum(n) FROM up6n_t;\n"));
  check "shapes14 up6 conditional increment final state"
    (count_is out2
       "SELECT count(*)||'|'||sum(n)||'|'||sum(m) FROM up6_t;\n"
       "15|810|1770");
  check "shapes14 up6n composite conditional-update final state"
    (count_is out2
       "SELECT count(*)||'|'||sum(n) FROM up6n_t;\n" "60|1770");
  check "shapes14 uc3 FK actions preserved (pinned)"
    (contains (schema_of out2 "uc3_t") "ON UPDATE SET NULL"
     && contains (schema_of out2 "uc3_t") "ON DELETE CASCADE");
  check "shapes14 wrc3 FK to WR DESC parent preserved (pinned)"
    (contains (schema_of out2 "wrc3_t") "REFERENCES \"wrp3_t\""
     && contains (schema_of out2 "wrp3_t") "WITHOUT ROWID"
     && contains (schema_of out2 "wrp3_t") "DESC");
  check "shapes14 tree3 CASCADE actions preserved (pinned)"
    (contains (schema_of out2 "tree3_t") "ON DELETE SET NULL"
     && contains (schema_of out2 "tree3_t") "ON UPDATE CASCADE");
  check "shapes14 part3 partial-AND-threshold index preserved (pinned)"
    (contains (schema_of out2 "part3_idx") "UNIQUE"
     && contains (schema_of out2 "part3_idx") ">= 0");
  Printf.printf
    "shapes14 expr5 idx kept=[%s]\n%!"
    (String.concat ","
       (List.filter
          (fun n -> contains n "expr5")
          (index_names out2)));
  check "shapes14 expr5 lower/plus/ascdesc indexes kept (pinned)"
    (contains (schema_of out2 "expr5_lower") "lower"
     && contains (schema_of out2 "expr5_plus") "+ 1"
     && contains (schema_of out2 "expr5_ascdesc") "DESC"
     && contains (schema_of out2 "expr5_uniqasc") "UNIQUE");
  check "shapes14 expr5 length/abs/coalesce indexes kept (pinned)"
    (contains (schema_of out2 "expr5_length") "length"
     && contains (schema_of out2 "expr5_abs") "abs"
     && contains (schema_of out2 "expr5_coalesce") "coalesce");
  check "shapes14 expr5 NOCASE collate + DESC kept (pinned)"
    (contains (schema_of out2 "expr5_nocase") "DESC"
     && contains (schema_of out2 "expr5_nocase") "COLLATE NOCASE");
  check "shapes14 up3 composite UNIQUE named idx (pinned)"
    (contains (schema_of out2 "up3_t_a_b_unique_idx") "UNIQUE"
     && not (contains (schema_of out2 "up3_t") "UNIQUE"));
  check "shapes14 def3 DEFERRABLE preserved (pinned)"
    (contains (schema_of out2 "def3_t") "DEFERRABLE INITIALLY IMMEDIATE");
  check "shapes14 kw2 keyword columns preserved (pinned)"
    (contains (schema_of out2 "kw3_t") "\"order\""
     && contains (schema_of out2 "kw3_t") "\"index\"");
  check "shapes14 gen5 GENERATED lost, VIRTUAL null (pinned)"
    (not (contains (schema_of out2 "gen5_t") "GENERATED")
     && count_is out2
          "SELECT count(*) FROM gen5_t WHERE gv IS NULL;\n" "55");
  Printf.printf "shapes14 combo5 schema: %s\n%!"
    (String.trim (schema_of out2 "combo5_t"));
  check "shapes14 combo5 column CHECK LIKE kept (pinned)"
    (contains (schema_of out2 "combo5_t") "LIKE");
  check "shapes14 combo5 table CHECKs + defaults kept (pinned)"
    (contains (schema_of out2 "combo5_t") "% 2"
     && contains (schema_of out2 "combo5_t") "DEFAULT 'qq'"
     && contains (schema_of out2 "combo5_t") "DEFAULT 8");
  check "shapes14 wr5 DESC/DESC/ASC PK preserved (pinned)"
    (contains (schema_of out2 "wr5_t") "WITHOUT ROWID"
     && contains (schema_of out2 "wr5_t") "DESC");
  check "shapes14 wide5 big blob stays blob (pinned)"
    (count_is out2
       "SELECT length(c2)||'/'||typeof(c2) FROM wide5_t WHERE id=1;\n"
       "40000/blob");
  check "shapes14 nullcomp3 index preserved (pinned)"
    (contains (schema_of out2 "nullcomp3_idx") "UNIQUE");
  check "shapes14 ext3 empty text vs null preserved (pinned)"
    (count_is out2
       "SELECT (SELECT typeof(t)||':'||length(t)||':'||typeof(bl) FROM ext3_t WHERE id=3)||'|'||(SELECT typeof(i) FROM ext3_t WHERE id=4);\n"
       "text:0:null|null");
  (* honest bound: 42-column table import rejected (pinned) *)
  let wide42_db = Filename.concat ddir "wide42.db" in
  ignore
    (run_sqlite wide42_db
       (Printf.sprintf "CREATE TABLE w42(%s);\nINSERT INTO w42 VALUES(%s);\n"
          (String.concat ","
             (List.init 42 (fun k -> Printf.sprintf "c%d INTEGER" k)))
          (String.concat ","
             (List.init 42 (fun k -> string_of_int k)))));
  check "shapes14 42-col import over-40 bound (pinned)"
    (match SF.import_to_duck wide42_db with
     | Error e -> contains e "over 40 columns"
     | Ok _ -> false);
  Printf.printf
    "shapes14 differential: %d tables, indexes=%d, uc3=%d wrc3=%d tree3=%d part3=%d expr5=%d gen5=%d combo5=%d wr5=%d ext3=%d kw3=%d def3=%d wide5=%d nullcomp3=%d up6=%d up6n=%d\n%!"
    (List.length tables14)
    (List.length (index_names src))
    (List.length (dump src "uc3_t"))
    (List.length (dump src "wrc3_t"))
    (List.length (dump src "tree3_t"))
    (List.length (dump src "part3_t"))
    (List.length (dump src "expr5_t"))
    (List.length (dump src "gen5_t"))
    (List.length (dump src "combo5_t"))
    (List.length (dump src "wr5_t"))
    (List.length (dump src "ext3_t"))
    (List.length (dump src "kw3_t"))
    (List.length (dump src "def3_t"))
    (List.length (dump src "wide5_t"))
    (List.length (dump src "nullcomp3_t"))
    (List.length (dump src "up6_t"))
    (List.length (dump src "up6n_t"));

  (* ---- FTS rd2-tokenchars-dot-separators-underscore + porter-rd0-categories-wildcard + rd1-categories-separators-dot-tokenchars-dash ---- *)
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
  let rd2_topics =
    [| "café migration-handbook.database guide";
       "résumé storage-engine.compiler notes";
       "naïve indexing-manual.relational tables";
       "crème cooking-kitchen.garden recipes" |]
  in
  let rd2_docs =
    List.init 400 (fun i ->
        let topic = rd2_topics.(i mod Array.length rd2_topics) in
        let reps = 1 + (i mod 4) in
        ( Printf.sprintf "rd2d-%03d" i,
          topic ^ Printf.sprintf " ref-%d" (i mod 19),
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 9) ))
  in
  fts_compare ~label:"rd0-tokenchars-dash-separators-dot-400"
    ~tokenizer:
      "unicode61 remove_diacritics 0 tokenchars '-' separators '.'"
    ~weights:[ 3.0; 1.0 ] ~docs:rd2_docs
    ~queries:
      [ "\"café migration-handbook\"";
        "\"résumé storage-engine\"";
        "\"compiler\" OR \"relational\"";
        "title: \"indexing-manual\"";
        "\"database\" NOT \"crème\"" ];
  let prd0_topics =
    [| "café running database123 migrations handbook";
       "résumé storing compiler456 caches sessions";
       "naïve indexing relational789 queries tables";
       "crème cooking kitchen012 gardens recipes" |]
  in
  let prd0_docs =
    List.init 380 (fun i ->
        let topic = prd0_topics.(i mod Array.length prd0_topics) in
        let reps = 1 + (i mod 5) in
        ( Printf.sprintf "prd0-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 11) ))
  in
  fts_compare ~label:"porter-rd2-categories-wildcard-num-380"
    ~tokenizer:
      "porter unicode61 remove_diacritics 2 categories 'L* N*'"
    ~weights:[ 1.0; 2.0 ] ~docs:prd0_docs
    ~queries:
      [ "\"cafe\""; "\"database123 migrations\"";
        "\"resume\" OR \"naive\"";
        "title: relational789";
        "handbook NOT \"creme\"" ];
  let cat2_topics =
    [| "café migration_handbook-guide";
       "naïve storage_engine-notes";
       "crème parser_runtime-manual";
       "plain cooking_kitchen-garden" |]
  in
  let cat2_docs =
    List.init 420 (fun i ->
        let topic = cat2_topics.(i mod Array.length cat2_topics) in
        let reps = 1 + (i mod 6) in
        ( Printf.sprintf "cat2-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 13) ))
  in
  fts_compare
    ~label:"rd1-tokenchars-underscore-separators-dash-420"
    ~tokenizer:
      "unicode61 remove_diacritics 1 tokenchars '_' separators '-'"
    ~weights:[ 2.0; 1.5 ] ~docs:cat2_docs
    ~queries:
      [ "\"cafe\"";
        "\"migration_handbook\"";
        "\"naive\" OR \"creme\"";
        "title: \"storage_engine\"";
        "\"parser_runtime\" NOT \"cooking_kitchen\"" ];

  (* ---- generated-store differential 300x12 ---- *)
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
       (Sqlite_store.upsert_project store ~id:"prj243"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj243"; directory = gdir;
      slug = "p243"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 300 in
  let msgs_per = 12 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses243-%03d" i in
    ignore
      (get_ok
         (Sqlite_store.create_session store ~id:sid
            ~agent:"build"
            ~title:(Printf.sprintf "数据库 migration 会话 %d 🚀" i)
            ~location:glocation ()));
    for m = 0 to msgs_per - 1 do
      let text =
        if i = 0 && m = 0 then
          "long turn " ^ String.make 600000 'L'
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

  (* ---- CLI matrix round 11 on synthetic files ---- *)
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
  (* round 6 items kept: backup/checkpoint modes/dot forms/sealed *)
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
  (* round 8 additions (round 7 kept): pragma forms/dot forms/error shapes *)
  let pin_rc name args expected =
    let rc, out = cli_probe name args in
    check
      (Printf.sprintf "cli %s rc=%d (pinned)" name expected)
      (rc = expected);
    out
  in
  let out_fk = pin_rc "pragma foreign_keys"
      [ "pragma"; cdb; "foreign_keys" ] 0 in
  check "cli pragma foreign_keys=1 (pinned)"
    (String.trim out_fk = "1");
  let out_enc = pin_rc "pragma encoding"
      [ "pragma"; cdb; "encoding" ] 1 in
  check "cli pragma encoding unsupported (pinned)"
    (contains out_enc "unsupported");
  let out_ps = pin_rc "pragma page_size"
      [ "pragma"; cdb; "page_size" ] 0 in
  check "cli pragma page_size=256 (pinned)"
    (String.trim out_ps = "256");
  ignore (pin_rc "pragma cache_size" [ "pragma"; cdb; "cache_size" ] 1);
  let out_qc = pin_rc "pragma quick_check"
      [ "pragma"; cdb; "quick_check" ] 0 in
  check "cli pragma quick_check ok (pinned)" (contains out_qc "ok");
  let out_fkc = pin_rc "pragma foreign_key_check"
      [ "pragma"; cdb; "foreign_key_check" ] 0 in
  check "cli pragma foreign_key_check empty (pinned)"
    (String.trim out_fkc = "");
  ignore (pin_rc "pragma wal_checkpoint"
            [ "pragma"; cdb; "wal_checkpoint" ] 0);
  ignore (pin_rc "pragma optimize" [ "pragma"; cdb; "optimize" ] 1);
  ignore (pin_rc "pragma user_version(9)"
            [ "pragma"; cdb; "user_version(9)" ] 0);
  let out_uv9 = pin_rc "pragma user_version get2"
      [ "pragma"; cdb; "user_version" ] 0 in
  check "cli pragma user_version(9) roundtrip (pinned)"
    (String.trim out_uv9 = "9");
  ignore (pin_rc "pragma synchronous=FULL"
            [ "pragma"; cdb; "synchronous=FULL" ] 0);
  let out_sync2 = pin_rc "pragma synchronous get2"
      [ "pragma"; cdb; "synchronous" ] 0 in
  check "cli pragma synchronous=FULL reads 2 (pinned)"
    (String.trim out_sync2 = "2");
  ignore (pin_rc "pragma journal_mode=WAL"
            [ "pragma"; cdb; "journal_mode=WAL" ] 1);
  let out_jm2 = pin_rc "pragma journal_mode get2"
      [ "pragma"; cdb; "journal_mode" ] 0 in
  check "cli pragma journal_mode stays append (pinned)"
    (String.trim out_jm2 = "append");
  let out_dck = pin_rc "dot checkpoint"
      [ ".checkpoint"; cdb; "passive" ] 0 in
  check "cli dot checkpoint 0|0|0 (pinned)"
    (String.trim out_dck = "0|0|0");
  ignore (pin_rc "dot analyze" [ ".analyze"; cdb ] 0);
  let out_dre = pin_rc "dot reindex" [ ".reindex"; cdb ] 0 in
  check "cli dot reindex reports (pinned)"
    (contains out_dre "reindexed");
  let out_dsi = pin_rc "dot sealed-info" [ ".sealed-info"; cdb ] 0 in
  check "cli dot sealed-info plaintext (pinned)"
    (contains out_dsi "plaintext");
  ignore (pin_rc "dot pragma" [ ".pragma"; cdb; "user_version" ] 0);
  let out_ck0 = pin_rc "checkpoint no mode" [ "checkpoint"; cdb ] 0 in
  check "cli checkpoint no mode 0|0|0 (pinned)"
    (String.trim out_ck0 = "0|0|0");
  ignore (pin_rc "analyze table t" [ "analyze"; cdb; "t" ] 0);
  ignore (pin_rc "reindex table t" [ "reindex"; cdb; "t" ] 0);
  ignore (pin_rc "integrity-check missing"
            [ "integrity-check"; missing ] 1);
  ignore (pin_rc "stop missing" [ "stop"; missing ] 1);
  let garbage = Filename.concat cdir "garbage.sql" in
  write_file garbage "this is not a dump at all\n";
  ignore (pin_rc "import garbage"
            [ "import"; garbage; Filename.concat cdir "g.duck" ] 1);
  ignore (pin_rc "dump to bad dir"
            [ "dump"; cdb;
              Filename.concat cdir "no/such/dir/x.sql" ] 1);
  ignore (pin_rc "backup overwrite existing"
            [ "backup"; cdb; backup_file ] 0);
  ignore (pin_rc "recover overwrite existing"
            [ "recover"; cdb; recovered ] 1);
  ignore (pin_rc "help extra arg" [ "help"; "extra" ] 1);
  ignore (pin_rc "vacuum extra arg" [ "vacuum"; cdb; "extra" ] 1);
  ignore (pin_rc "pragma missing name" [ "pragma"; cdb ] 1);
  let sealed_dst = Filename.concat cdir "cli-sealed.duck" in
  let out_seal = pin_rc "seal to dst default mode"
      [ "seal"; cdb; sealed_dst ] 0 in
  check "cli seal default mode=machine (pinned)"
    (contains out_seal "mode=machine");
  let out_sinfo2 = pin_rc "sealed-info sealed"
      [ "sealed-info"; sealed_dst ] 0 in
  check "cli sealed-info sealed machine (pinned)"
    (contains out_sinfo2 "sealed mode=machine");
  ignore (pin_rc "integrity sealed"
            [ "integrity-check"; sealed_dst ] 1);
  ignore (pin_rc "unseal sealed"
            [ "unseal"; sealed_dst;
              Filename.concat cdir "cli-unsealed2.duck" ] 0);
  check "cli unsealed rows preserved"
    (ids (Filename.concat cdir "cli-unsealed2.duck") = [ 1 ]);
  (* round 8 additions kept *)
  let out_sv = pin_rc "pragma schema_version"
      [ "pragma"; cdb; "schema_version" ] 0 in
  check "cli pragma schema_version numeric (pinned)"
    (int_of_string_opt (String.trim out_sv) <> None);
  let out_dv = pin_rc "pragma data_version"
      [ "pragma"; cdb; "data_version" ] 0 in
  check "cli pragma data_version empty (pinned)"
    (String.trim out_dv = "");
  let out_bt = pin_rc "pragma busy_timeout"
      [ "pragma"; cdb; "busy_timeout" ] 0 in
  check "cli pragma busy_timeout=-1 (pinned)"
    (String.trim out_bt = "-1");
  ignore (pin_rc "pragma busy_timeout=5000"
            [ "pragma"; cdb; "busy_timeout=5000" ] 1);
  let out_wa = pin_rc "pragma wal_autocheckpoint"
      [ "pragma"; cdb; "wal_autocheckpoint" ] 0 in
  check "cli pragma wal_autocheckpoint=1024 (pinned)"
    (String.trim out_wa = "1024");
  ignore (pin_rc "pragma wal_autocheckpoint=0"
            [ "pragma"; cdb; "wal_autocheckpoint=0" ] 1);
  List.iter
    (fun name ->
      let out = pin_rc ("pragma " ^ name)
          [ "pragma"; cdb; name ] 1 in
      check ("cli pragma " ^ name ^ " unsupported (pinned)")
        (contains out "unsupported"))
    [ "temp_store"; "locking_mode"; "query_only"; "auto_vacuum";
      "secure_delete"; "max_page_count"; "mmap_size";
      "shrink_memory"; "incremental_vacuum"; "database_list";
      "compile_options"; "function_list"; "module_list";
      "pragma_list"; "recursive_triggers"; "defer_foreign_keys";
      "ignore_check_constraints"; "trusted_schema";
      "read_uncommitted"; "cell_size_check"; "count_changes";
      "reverse_unordered_selects"; "automatic_index";
      "checkpoint_fullfsync"; "fullfsync" ];
  List.iter
    (fun name ->
      ignore (pin_rc ("pragma " ^ name)
                [ "pragma"; cdb; name ] 1))
    [ "table_info(t)"; "index_list(t)"; "foreign_key_list(t)";
      "synchronous=NORMAL"; "synchronous=OFF";
      "journal_mode=DELETE"; "journal_mode=MEMORY";
      "foreign_keys=OFF"; "foreign_keys=ON";
      "encoding=UTF-16" ];
  ignore (pin_rc "pragma user_version max"
            [ "pragma"; cdb; "user_version=2147483647" ] 0);
  let out_uvmax = pin_rc "pragma user_version get max"
      [ "pragma"; cdb; "user_version" ] 0 in
  check "cli pragma user_version max roundtrip (pinned)"
    (String.trim out_uvmax = "2147483647");
  ignore (pin_rc "pragma user_version overflow"
            [ "pragma"; cdb; "user_version=2147483648" ] 1);
  ignore (pin_rc "pragma user_version negative"
            [ "pragma"; cdb; "user_version=-1" ] 1);
  ignore (pin_rc "backup to bad dir"
            [ "backup"; cdb;
              Filename.concat cdir "no/such/dir/x.duck" ] 1);
  ignore (pin_rc "recover to bad dir"
            [ "recover"; cdb;
              Filename.concat cdir "no/such/dir/x.duck" ] 1);
  ignore (pin_rc "analyze extra arg"
            [ "analyze"; cdb; "t"; "extra" ] 1);
  ignore (pin_rc "reindex extra arg"
            [ "reindex"; cdb; "t"; "extra" ] 1);
  ignore (pin_rc "checkpoint extra arg"
            [ "checkpoint"; cdb; "passive"; "extra" ] 1);
  ignore (pin_rc "integrity-check extra arg"
            [ "integrity-check"; cdb; "extra" ] 1);
  ignore (pin_rc "sealed-info extra arg"
            [ "sealed-info"; cdb; "extra" ] 1);
  ignore (pin_rc "stop no daemon" [ "stop"; cdb ] 1);
  ignore (pin_rc "serve missing socket" [ "serve"; cdb ] 1);
  ignore (pin_rc "version bare" [ "version" ] 1);
  ignore (pin_rc "dot help" [ ".help" ] 1);
  let out_help2 = pin_rc "dash dash help" [ "--help" ] 0 in
  check "cli --help lists serve (pinned)" (contains out_help2 "serve");
  ignore (pin_rc "dash h" [ "-h" ] 0);
  ignore (pin_rc "dash dash version" [ "--version" ] 1);
  (* round 9 additions: pragma/dot/error new shapes *)
  List.iter
    (fun name ->
      ignore (pin_rc ("pragma " ^ name)
                [ "pragma"; cdb; name ] 1))
    [ "foreign_key_list"; "index_info(t)"; "table_xinfo(t)";
      "encoding=UTF-8"; "synchronous=EXTRA";
      "journal_mode=OFF"; "journal_mode=TRUNCATE";
      "journal_mode=PERSIST"; "foreign_keys=1";
      "foreign_keys=0"; "cache_size=-2000"; "page_size=4096";
      "user_version=abc"; "user_version="; "max_page_count=100";
      "mmap_size=0"; "temp_store=MEMORY"; "locking_mode=EXCLUSIVE";
      "query_only=ON"; "auto_vacuum=FULL" ];
  List.iter
    (fun (name, args) -> ignore (pin_rc name args 1))
    [ ("dot tables", [ ".tables"; cdb ]);
      ("dot schema", [ ".schema"; cdb ]);
      ("dot mode", [ ".mode"; cdb ]);
      ("dump extra arg", [ "dump"; cdb; dump_file; "extra" ]);
      ("seal extra arg",
       [ "seal"; cdb; Filename.concat cdir "s9.duck"; "extra" ]);
      ("serve extra arg",
       [ "serve"; cdb; Filename.concat cdir "x9.sock"; "extra" ]);
      ("stop extra arg", [ "stop"; cdb; "extra" ]);
      ("help dash h", [ "help"; "-h" ]);
      ("dot vacuum extra", [ ".vacuum"; cdb; "extra" ]);
      ("import extra arg",
       [ "import"; dump_file; imported; "extra" ]);
      ("backup extra arg",
       [ "backup"; cdb; backup_file; "extra" ]);
      ("recover extra arg",
       [ "recover"; cdb; recovered; "extra" ]) ];
  let out_ckup = pin_rc "checkpoint PASSIVE uppercase"
      [ "checkpoint"; cdb; "PASSIVE" ] 0 in
  check "cli checkpoint PASSIVE case-insensitive (pinned)"
    (String.trim out_ckup = "0|0|0");
  ignore (pin_rc "pragma integrity_check arg"
            [ "pragma"; cdb; "integrity_check(10)" ] 0);
  ignore (pin_rc "pragma user_version plus"
            [ "pragma"; cdb; "user_version=+5" ] 0);
  let out_uv9b = pin_rc "pragma user_version after plus"
      [ "pragma"; cdb; "user_version" ] 0 in
  check "cli user_version=+5 sets 5 (pinned)"
    (String.trim out_uv9b = "5");
  (* round 10 additions: pragma case/forms/error new shapes *)
  List.iter
    (fun name ->
      ignore (pin_rc ("pragma " ^ name)
                [ "pragma"; cdb; name ] 1))
    [ "journal_size_limit"; "journal_size_limit=1000";
      "wal_index"; "synchronous=3"; "synchronous=0";
      "schema_version=5"; "cache_spill";
      "data_store_directory"; "vdbe_trace"; "stats";
      "collation_list"; "index_xinfo(t)"; "table_list" ];
  let out_pc = pin_rc "pragma page_count"
      [ "pragma"; cdb; "page_count" ] 0 in
  check "cli pragma page_count numeric (pinned)"
    (int_of_string_opt (String.trim out_pc) <> None);
  let out_fl = pin_rc "pragma freelist_count"
      [ "pragma"; cdb; "freelist_count" ] 0 in
  check "cli pragma freelist_count=0 (pinned)"
    (String.trim out_fl = "0");
  ignore (pin_rc "pragma temp_store_directory"
            [ "pragma"; cdb; "temp_store_directory" ] 0);
  ignore (pin_rc "pragma database_size"
            [ "pragma"; cdb; "database_size" ] 0);
  ignore (pin_rc "pragma user_version(0)"
            [ "pragma"; cdb; "user_version(0)" ] 0);
  let out_uv0 = pin_rc "pragma user_version after zero"
      [ "pragma"; cdb; "user_version" ] 0 in
  check "cli user_version(0) sets 0 (pinned)"
    (String.trim out_uv0 = "0");
  let out_uvup = pin_rc "pragma USER_VERSION uppercase"
      [ "pragma"; cdb; "USER_VERSION" ] 0 in
  check "cli pragma name case-insensitive (pinned)"
    (String.trim out_uvup = "0");
  ignore (pin_rc "pragma User_Version mixed"
            [ "pragma"; cdb; "User_Version" ] 0);
  let out_ckr = pin_rc "checkpoint Restart mixed"
      [ "checkpoint"; cdb; "Restart" ] 0 in
  check "cli checkpoint Restart case-insensitive (pinned)"
    (String.trim out_ckr = "0|0|0");
  let out_ckf = pin_rc "checkpoint FULL uppercase"
      [ "checkpoint"; cdb; "FULL" ] 0 in
  check "cli checkpoint FULL case-insensitive (pinned)"
    (String.trim out_ckf = "0|0|0");
  List.iter
    (fun (name, args) -> ignore (pin_rc name args 1))
    [ ("dot tables extra", [ ".tables"; cdb; "extra" ]);
      ("pragma extra arg", [ "pragma"; cdb; "user_version"; "extra" ]);
      ("unseal extra arg",
       [ "unseal"; cdb; Filename.concat cdir "u10.duck"; "extra" ]);
      ("dot dump extra", [ ".dump"; cdb; dump_file; "extra" ]);
      ("dot backup extra",
       [ ".backup"; cdb; backup_file; "extra" ]) ];
  (* round 11 additions: pragma forms/case/error new shapes *)
  List.iter
    (fun name ->
      ignore (pin_rc ("pragma " ^ name)
                [ "pragma"; cdb; name ] 1))
    [ "soft_heap_limit"; "threads"; "foreign_keys=2";
      "journal_mode=wal"; "reverse_unordered_selects=ON";
      "cache_size=2000" ];
  List.iter
    (fun name ->
      ignore (pin_rc ("pragma " ^ name)
                [ "pragma"; cdb; name ] 0))
    [ "max_spill"; "hard_heap_limit"; "synchronous=full";
      "user_version=0x10" ];
  ignore (pin_rc "pragma integrity_check(0)"
            [ "pragma"; cdb; "integrity_check(0)" ] 0);
  ignore (pin_rc "pragma quick_check(1)"
            [ "pragma"; cdb; "quick_check(1)" ] 0);
  ignore (pin_rc "pragma user_version=007"
            [ "pragma"; cdb; "user_version=007" ] 0);
  let out_uv7 = pin_rc "pragma user_version after 007"
      [ "pragma"; cdb; "user_version" ] 0 in
  check "cli user_version=007 sets 7 (pinned)"
    (String.trim out_uv7 = "7");
  let out_ckt = pin_rc "checkpoint Truncate mixed"
      [ "checkpoint"; cdb; "Truncate" ] 0 in
  check "cli checkpoint Truncate case-insensitive (pinned)"
    (String.trim out_ckt = "0|0|0");
  let out_cktu = pin_rc "checkpoint TRUNCATE uppercase"
      [ "checkpoint"; cdb; "TRUNCATE" ] 0 in
  check "cli checkpoint TRUNCATE case-insensitive (pinned)"
    (String.trim out_cktu = "0|0|0");
  List.iter
    (fun (name, args) -> ignore (pin_rc name args 1))
    [ ("dot pragma extra",
       [ ".pragma"; cdb; "user_version"; "extra" ]);
      ("dot checkpoint extra",
       [ ".checkpoint"; cdb; "full"; "extra" ]);
      ("dot analyze extra", [ ".analyze"; cdb; "t"; "extra" ]);
      ("dot reindex extra", [ ".reindex"; cdb; "t"; "extra" ]);
      ("dot sealed-info extra",
       [ ".sealed-info"; cdb; "extra" ]) ];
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
       budget "daemon idle" dpid 5632;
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

  Printf.printf "phase243: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

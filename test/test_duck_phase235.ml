(* Phase 235: expansion round 6 (differential/matrix/docs/
   packaging/budget).

   No product-code change; measured readings:
   - CI draft still NOT RUN (static pin); Windows/macOS
     remain UNVERIFIED.
   - differential round 6, new shapes: WITHOUT ROWID
     composite PK with composite FK (ON UPDATE CASCADE /
     ON DELETE RESTRICT), composite UNIQUE with NULL
     combinations + partial unique index, expression and
     CURRENT_TIMESTAMP defaults with table CHECK,
     COLLATE NOCASE column + NOCASE unique index,
     TEXT/BLOB/NUMERIC/REAL affinity with INTEGER
     PRIMARY KEY DESC, composite index DESC + ORDER BY NULLS
     ordering, nested SAVEPOINT rollback rows,
     CHECK/DEFAULT subquery rejection pinned on sqlite;
     two import/export rounds, per-table quote dump
     equality (shape losses pinned exactly where
     observed).
   - generated-store differential expanded again: 140
     sessions x 12 messages, 33 tables cell equality.
     Synthetic only; not the real-database differential.
   - FTS unicode61 tokenchars + trigram case_sensitive 1
     + porter unicode61 rd0 with equal non-default bm25 weights
     (1.5/1.5) vs sqlite FTS5.
   - CLI matrix round 3: help, checkpoint restart,
     pragma page_size/journal_mode get + application_id refusal, dot backup/vacuum,
     dump-to-file + import roundtrip, missing-file
     refusals (vacuum/import/pragma/sealed-info/unseal).
   - RSS budget gate re-measured (phase228 limits).
   Synthetic data only.  Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase235.exe *)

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
      (Printf.sprintf "duck235-%s-%d" label (Unix.getpid ()))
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

let pass_a = "synthetic-passphrase-alpha-235"
let pass_b = "synthetic-passphrase-beta-235"
let machine_a = "synthetic-machine-alpha-235"
let machine_b = "synthetic-machine-beta-235"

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
      ("docs phase234 section present",
       contains duck_doc "第二百三十四阶段");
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

  (* ---- differential round 6: new shapes ---- *)
  let ddir = tmpdir "diff6" in
  let src = Filename.concat ddir "shapes6.db" in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf "PRAGMA foreign_keys=ON;\nBEGIN;\n";
  Buffer.add_string buf
    "CREATE TABLE wr_parent(region TEXT NOT NULL, code INTEGER NOT NULL, note TEXT, PRIMARY KEY(region, code)) WITHOUT ROWID;\n";
  let regions = [| "east"; "west"; "north" |] in
  for r = 0 to 2 do
    for c = 0 to 19 do
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO wr_parent VALUES(%s,%d,%s);\n"
           (q regions.(r)) c
           (q (Printf.sprintf "wp-%s-%d" regions.(r) c)))
    done
  done;
  Buffer.add_string buf
    "CREATE TABLE wr_child(id INTEGER PRIMARY KEY, region TEXT, code INTEGER, val TEXT, FOREIGN KEY(region, code) REFERENCES wr_parent(region, code) ON UPDATE CASCADE ON DELETE RESTRICT);\n";
  for i = 0 to 149 do
    if i mod 17 = 0 then
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO wr_child VALUES(%d,NULL,NULL,%s);\n" i
           (q "wc-null"))
    else
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO wr_child VALUES(%d,%s,%d,%s);\n"
           i (q regions.(i mod 3)) (i mod 20)
           (q (Printf.sprintf "wc-%d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE compuniq(id INTEGER PRIMARY KEY, a TEXT, b INTEGER, c TEXT, UNIQUE(a, b));\n\
     CREATE UNIQUE INDEX compuniq_c_partial ON compuniq(c) WHERE c IS NOT NULL;\n";
  for i = 0 to 119 do
    let a, b =
      match i mod 4 with
      | 0 -> ("NULL", string_of_int (i / 4))
      | 1 -> (q (Printf.sprintf "a-%d" (i / 4)), "NULL")
      | 2 -> ("NULL", "NULL")
      | _ -> (q (Printf.sprintf "a-%d" (i / 4)), string_of_int (i / 4))
    in
    let c =
      if i mod 3 = 0 then "NULL"
      else q (Printf.sprintf "c-%03d" i)
    in
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO compuniq VALUES(%d,%s,%s,%s);\n"
         i a b c)
  done;
  Buffer.add_string buf
    "CREATE TABLE exprdflt(id INTEGER PRIMARY KEY, a INTEGER DEFAULT (6*7), b TEXT DEFAULT ('x'||'y'), c REAL DEFAULT (1.0/4), d TEXT DEFAULT CURRENT_TIMESTAMP, e TEXT CHECK(e IN ('p','q')), f INTEGER, CHECK(f IS NULL OR f BETWEEN -10 AND 1000));\n";
  for i = 0 to 89 do
    if i mod 3 = 0 then
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO exprdflt(id,e,f) VALUES(%d,%s,%d);\n" i
           (q (if i mod 2 = 0 then "p" else "q")) (i - 10))
    else
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO exprdflt VALUES(%d,%d,%s,%.17g,%s,%s,%s);\n"
           i i (q (Printf.sprintf "b-%d" i))
           (float_of_int i *. 0.125)
           (q (Printf.sprintf "2026-02-%02d 00:00:00" (1 + (i mod 28))))
           (q (if i mod 2 = 0 then "p" else "q"))
           (if i mod 5 = 0 then "NULL" else string_of_int i))
  done;
  Buffer.add_string buf
    "CREATE TABLE nocase_t(id INTEGER PRIMARY KEY, name TEXT COLLATE NOCASE, tag TEXT);\n\
     CREATE INDEX nocase_name_idx ON nocase_t(name);\n\
     CREATE UNIQUE INDEX nocase_tag_uniq ON nocase_t(tag COLLATE NOCASE);\n";
  for i = 0 to 99 do
    let name =
      match i mod 4 with
      | 0 -> Printf.sprintf "Alpha-%d" (i mod 10)
      | 1 -> Printf.sprintf "ALPHA-%d" (i mod 10)
      | 2 -> Printf.sprintf "beta-%d" (i mod 10)
      | _ -> Printf.sprintf "BETA-%d" (i mod 10)
    in
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO nocase_t VALUES(%d,%s,%s);\n" i
         (q name) (q (Printf.sprintf "Tag-%03d" i)))
  done;
  Buffer.add_string buf
    "CREATE TABLE affinity(id INTEGER PRIMARY KEY DESC, t TEXT, b BLOB, n NUMERIC, r REAL, anycol);\n";
  for i = 0 to 79 do
    let id = 1000 - i in
    let b =
      match i mod 4 with
      | 0 -> string_of_int i
      | 1 -> q (Printf.sprintf "blob-text-%d" i)
      | 2 -> Printf.sprintf "X'00FF%02X'" (i mod 256)
      | _ -> Printf.sprintf "%.17g" (float_of_int i *. 0.5)
    in
    let n =
      match i mod 3 with
      | 0 -> q (Printf.sprintf "%05d" i)
      | 1 -> q (Printf.sprintf "%d.50" i)
      | _ -> string_of_int (i * 7)
    in
    let anycol =
      match i mod 4 with
      | 0 -> "NULL"
      | 1 -> string_of_int (i * 3)
      | 2 -> q (Printf.sprintf "any-%d" i)
      | _ -> Printf.sprintf "%.17g" (float_of_int i *. 0.25)
    in
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO affinity VALUES(%d,%d,%s,%s,%d,%s);\n" id
         (i * 100) b n i anycol)
  done;
  Buffer.add_string buf
    "CREATE TABLE nullord(id INTEGER PRIMARY KEY, grp TEXT, score INTEGER, name TEXT);\n\
     CREATE INDEX nullord_idx ON nullord(grp ASC, score DESC, name ASC);\n";
  for i = 0 to 119 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO nullord VALUES(%d,%s,%s,%s);\n" i
         (q [| "g1"; "g2"; "g3" |].(i mod 3))
         (if i mod 5 = 0 then "NULL" else string_of_int (i mod 50))
         (if i mod 7 = 0 then "NULL"
          else q (Printf.sprintf "n-%03d" (i mod 40))))
  done;
  Buffer.add_string buf
    "CREATE TABLE sp_t(id INTEGER PRIMARY KEY, v TEXT);\n";
  for i = 0 to 29 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO sp_t VALUES(%d,%s);\n" i
         (q (Printf.sprintf "base-%d" i)))
  done;
  Buffer.add_string buf "SAVEPOINT s1;\n";
  for i = 100 to 109 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO sp_t VALUES(%d,'rolled-1');\n" i)
  done;
  Buffer.add_string buf "SAVEPOINT s2;\n";
  for i = 200 to 209 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO sp_t VALUES(%d,'rolled-2');\n" i)
  done;
  Buffer.add_string buf "ROLLBACK TO s2;\nRELEASE s2;\n";
  for i = 110 to 114 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO sp_t VALUES(%d,'rolled-1b');\n" i)
  done;
  Buffer.add_string buf "ROLLBACK TO s1;\n";
  for i = 300 to 309 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO sp_t VALUES(%d,%s);\n" i
         (q (Printf.sprintf "kept-%d" i)))
  done;
  Buffer.add_string buf "RELEASE s1;\nCOMMIT;\n";
  ignore (run_sqlite src (Buffer.contents buf));
  (* CHECK / DEFAULT subqueries: sqlite itself rejects *)
  let run_sqlite_rc db sql =
    let dir = tmpdir "sqlrc" in
    let sql_file = Filename.concat dir "q.sql" in
    write_file sql_file sql;
    Sys.command
      (Printf.sprintf "sqlite3 -batch %s < %s >/dev/null 2>&1"
         (Filename.quote db) (Filename.quote sql_file))
  in
  check "shapes6 CHECK subquery rejected by sqlite (pinned)"
    (run_sqlite_rc (Filename.concat ddir "bad1.db")
       "CREATE TABLE bad(id INTEGER CHECK(id IN (SELECT 1)));\n"
     <> 0);
  check "shapes6 DEFAULT subquery rejected by sqlite (pinned)"
    (run_sqlite_rc (Filename.concat ddir "bad2.db")
       "CREATE TABLE bad(id INTEGER DEFAULT (SELECT 1));\n"
     <> 0);
  let tables6 =
    [ "wr_parent"; "wr_child"; "compuniq"; "exprdflt"; "nocase_t";
      "affinity"; "nullord"; "sp_t" ]
  in
  let dump db table =
    (* affinity b/anycol: REAL in BLOB/no-affinity columns
       round-trips as text (pinned below), so compare the
       type-stable columns here *)
    List.sort compare
      (lines_of
         (run_sqlite db
            (if table = "affinity" then
               ".mode quote\nSELECT id, t, n, r FROM affinity;\n"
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
                   tables6;
                 if index_names in_db <> index_names out_db then
                   Printf.printf "%s indexes src=[%s] dst=[%s]\n%!"
                     label
                     (String.concat "," (index_names in_db))
                     (String.concat "," (index_names out_db));
                 check
                   (label
                    ^ " index names equal modulo composite \
                       UNIQUE named index (pinned)")
                   (index_names out_db = index_names in_db
                    || index_names out_db
                       = List.sort compare
                           ("compuniq_a_b_unique_idx"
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
  let out1 = Filename.concat ddir "shapes6-out1.db" in
  let out2 = Filename.concat ddir "shapes6-out2.db" in
  roundtrip ~label:"shapes6 round1" src out1;
  roundtrip ~label:"shapes6 round2" out1 out2;
  List.iter
    (fun t ->
      Printf.printf "shapes6 out schema %s: %s\n%!" t
        (schema_of out2 t))
    (tables6
     @ [ "compuniq_c_partial"; "nocase_name_idx";
         "nocase_tag_uniq"; "nullord_idx" ]);
  check "shapes6 WITHOUT ROWID preserved (pinned)"
    (contains (schema_of out2 "wr_parent") "WITHOUT ROWID");
  check "shapes6 composite FK preserved (pinned)"
    (contains (schema_of out2 "wr_child") "FOREIGN KEY");
  check "shapes6 partial unique WHERE preserved (pinned)"
    (contains (schema_of out2 "compuniq_c_partial") "WHERE");
  check
    "shapes6 expression defaults dropped on export (pinned, \
     values materialized)"
    (not (contains (schema_of out2 "exprdflt") "6*7")
     && contains (schema_of out2 "exprdflt") "CHECK");
  check "shapes6 CURRENT_TIMESTAMP default preserved (pinned)"
    (contains (schema_of out2 "exprdflt") "CURRENT_TIMESTAMP");
  check
    "shapes6 column COLLATE dropped, index COLLATE kept \
     (pinned)"
    (not (contains (schema_of out2 "nocase_t") "NOCASE")
     && contains (schema_of out2 "nocase_tag_uniq") "NOCASE");
  check "shapes6 composite DESC index preserved (pinned)"
    (contains (schema_of out2 "nullord_idx") "DESC");
  check "shapes6 wr_parent rows preserved"
    (String.trim
       (run_sqlite out2 "SELECT count(*) FROM wr_parent;\n")
     = "60");
  check "shapes6 wr_child null fk rows preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM wr_child WHERE region IS NULL;\n")
     = "9");
  check "shapes6 compuniq null-null rows preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM compuniq WHERE a IS NULL AND b IS NULL;\n")
     = "30");
  check "shapes6 exprdflt default rows materialized"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM exprdflt WHERE a=42 AND b='xy';\n")
     = "30");
  check
    "shapes6 nocase column equality binary after export \
     (pinned), explicit COLLATE still folds"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM nocase_t WHERE name='alpha-3';\n")
     = "0"
     && String.trim
          (run_sqlite out2
             "SELECT count(*) FROM nocase_t WHERE name='alpha-3' COLLATE NOCASE;\n")
        = "5");
  check "shapes6 affinity TEXT stores integers as text"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM affinity WHERE typeof(t)='text';\n")
     = "80");
  check "shapes6 affinity REAL stores integers as real"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM affinity WHERE typeof(r)='real';\n")
     = "80");
  check
    "shapes6 affinity BLOB/no-affinity REAL round-trips as \
     text (pinned)"
    (String.trim
       (run_sqlite out2
          "SELECT count(DISTINCT typeof(b)) || '|' || count(*) FILTER (WHERE typeof(b)='text') || '|' || count(*) FILTER (WHERE typeof(anycol)='text') FROM affinity;\n")
     = "3|40|40");
  check "shapes6 IPK DESC id range preserved"
    (String.trim
       (run_sqlite out2
          "SELECT min(id) || '|' || max(id) || '|' || count(*) FROM affinity;\n")
     = "921|1000|80");
  check "shapes6 nullord null scores preserved"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM nullord WHERE score IS NULL;\n")
     = "24");
  check "shapes6 ORDER BY DESC NULLS LAST puts nulls last"
    (String.trim
       (run_sqlite out2
          "SELECT score IS NULL FROM nullord ORDER BY score DESC NULLS LAST LIMIT 1;\n")
     = "0"
     && String.trim
          (run_sqlite out2
             "SELECT score IS NULL FROM nullord ORDER BY score DESC NULLS FIRST LIMIT 1;\n")
        = "1");
  check "shapes6 savepoint nested rollback final rows"
    (String.trim
       (run_sqlite out2
          "SELECT count(*) || '|' || count(*) FILTER (WHERE id>=300) FROM sp_t;\n")
     = "40|10");
  Printf.printf
    "shapes6 differential: %d tables, indexes=%d, wr_parent=%d wr_child=%d compuniq=%d exprdflt=%d nocase=%d affinity=%d nullord=%d sp=%d\n%!"
    (List.length tables6)
    (List.length (index_names src))
    (List.length (dump src "wr_parent"))
    (List.length (dump src "wr_child"))
    (List.length (dump src "compuniq"))
    (List.length (dump src "exprdflt"))
    (List.length (dump src "nocase_t"))
    (List.length (dump src "affinity"))
    (List.length (dump src "nullord"))
    (List.length (dump src "sp_t"));

  (* ---- FTS tokenchars + trigram case + porter ascii ---- *)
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
  let tok_topics =
    [| "duck-db migration_handbook guide";
       "compiler-cache storage_engine notes";
       "session-token parser_runtime manual";
       "plain-cooking kitchen_garden journal" |]
  in
  let tok_docs =
    List.init 300 (fun i ->
        let topic = tok_topics.(i mod Array.length tok_topics) in
        let reps = 1 + (i mod 4) in
        ( Printf.sprintf "tok-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 9) ))
  in
  fts_compare ~label:"tokenchars-300"
    ~tokenizer:"unicode61 tokenchars '-_'" ~weights:[ 2.0; 1.0 ]
    ~docs:tok_docs
    ~queries:
      [ "\"duck-db\""; "migration_handbook";
        "\"compiler-cache\" OR \"session-token\"";
        "title: storage_engine"; "parser_runtime NOT cooking" ];
  let tri_topics =
    [| "DataBase Migration Handbook Guide";
       "Compiler Cache Storage Engine";
       "Session Token Parser Runtime";
       "database migration handbook guide" |]
  in
  let tri_docs =
    List.init 280 (fun i ->
        let topic = tri_topics.(i mod Array.length tri_topics) in
        let reps = 1 + (i mod 5) in
        ( Printf.sprintf "tri235-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 11) ))
  in
  fts_compare ~label:"trigram-case-280"
    ~tokenizer:"trigram case_sensitive 1" ~weights:[ 2.0; 1.0 ]
    ~docs:tri_docs
    ~queries:
      [ "\"DataBase\""; "\"database\""; "\"Migration\"";
        "title: \"Compiler\""; "\"Session\" OR \"database\"" ];
  let porter_topics =
    [| "running databases migrating quickly";
       "compiler caches storing sessions";
       "relational queries indexing tables";
       "cooking recipes kitchens gardens";
       "versioned releases shipping notes" |]
  in
  let porter_docs =
    List.init 320 (fun i ->
        let topic = porter_topics.(i mod Array.length porter_topics) in
        let reps = 1 + (i mod 6) in
        ( Printf.sprintf "por235-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 13) ))
  in
  fts_compare ~label:"porter-rd0-320" ~tokenizer:"porter unicode61 remove_diacritics 0"
    ~weights:[ 1.5; 1.5 ] ~docs:porter_docs
    ~queries:
      [ "run"; "database"; "\"compiler caches\"";
        "title: relational"; "index* NOT cooking" ];

  (* ---- generated-store differential 140x12 ---- *)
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
       (Sqlite_store.upsert_project store ~id:"prj235"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj235"; directory = gdir;
      slug = "p235"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 140 in
  let msgs_per = 12 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses235-%03d" i in
    ignore
      (get_ok
         (Sqlite_store.create_session store ~id:sid
            ~agent:"build"
            ~title:(Printf.sprintf "数据库 migration 会话 %d 🚀" i)
            ~location:glocation ()));
    for m = 0 to msgs_per - 1 do
      let text =
        if i = 0 && m = 0 then
          "long turn " ^ String.make 250000 'L'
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

  (* ---- CLI matrix round 3 on synthetic files ---- *)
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
  cli_check "help lists commands" [ "help" ]
    (fun out ->
      contains out "integrity-check" && contains out "sealed-info");
  cli_check "checkpoint restart" [ "checkpoint"; cdb; "restart" ]
    (fun _ -> true);
  cli_check "pragma page_size get" [ "pragma"; cdb; "page_size" ]
    (fun out -> String.trim out <> "");
  cli_check "pragma journal_mode get"
    [ "pragma"; cdb; "journal_mode" ]
    (fun out -> String.trim out <> "");
  let rc_ai, out_ai = run_cli [ "pragma"; cdb; "application_id" ] in
  Printf.printf "cli pragma application_id rc=%d out=%s\n%!" rc_ai
    (String.trim out_ai);
  check "cli pragma application_id unsupported rc=1 (pinned)"
    (rc_ai = 1 && contains out_ai "unsupported");
  let dot_backup = Filename.concat cdir "cli-dot-backup.duck" in
  cli_check "dot backup" [ ".backup"; cdb; dot_backup ]
    (fun _ -> Sys.file_exists dot_backup);
  check "cli dot backup rows preserved" (ids dot_backup = [ 1 ]);
  cli_check "dot vacuum" [ ".vacuum"; cdb ] (fun _ -> true);
  let dump_file = Filename.concat cdir "cli.dump" in
  cli_check "dump to file" [ "dump"; cdb; dump_file ]
    (fun _ ->
      Sys.file_exists dump_file && read_file dump_file <> "");
  let restored = Filename.concat cdir "cli-restored.duck" in
  cli_check "import dump roundtrip" [ "import"; dump_file; restored ]
    (fun _ -> Sys.file_exists restored);
  check "cli import rows preserved" (ids restored = [ 1 ]);
  cli_check "dot recover"
    [ ".recover"; cdb; Filename.concat cdir "cli-dot-recovered.duck" ]
    (fun _ ->
      Sys.file_exists
        (Filename.concat cdir "cli-dot-recovered.duck"));
  let missing = Filename.concat cdir "nope.duck" in
  List.iter
    (fun (name, args) ->
      let rc, _ = run_cli args in
      check ("cli " ^ name ^ " missing file rc=1 (pinned)")
        (rc = 1))
    [ ("vacuum", [ "vacuum"; missing ]);
      ( "import",
        [ "import"; Filename.concat cdir "nope.dump";
          Filename.concat cdir "cli-out.duck" ] );
      ("pragma", [ "pragma"; missing; "application_id" ]);
      ("sealed-info", [ "sealed-info"; missing ]);
      ("unseal", [ "unseal"; missing ]);
      ("checkpoint restart", [ "checkpoint"; missing; "restart" ]) ];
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

  Printf.printf "phase235: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

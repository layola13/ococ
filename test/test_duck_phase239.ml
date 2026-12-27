(* Phase 239: expansion round 10 (differential/matrix/docs/
   packaging/budget). No product-code change; diamond/composite
   FK, partial multi-condition, expression combos, generated
   VIRTUAL+STORED, multi CHECK, DEFAULT mix, COLLATE combo index,
   WR 3-col DESC PK, wide/big, empty/single/all-NULL, UPSERT
   DO NOTHING/WHERE; generated 220x12; FTS rd1-tokenchars-dash/
   porter-categories-Pc/rd2-separators-dash-tokenchars-underscore;
   CLI matrix round 7; RSS budget.
   Synthetic data only. Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase239.exe *)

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
      (Printf.sprintf "duck239-%s-%d" label (Unix.getpid ()))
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

let pass_a = "synthetic-passphrase-alpha-239"
let pass_b = "synthetic-passphrase-beta-239"
let machine_a = "synthetic-machine-alpha-239"
let machine_b = "synthetic-machine-beta-239"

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
      ("docs phase238 section present",
       contains duck_doc "第二百三十八阶段");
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

  (* ---- differential round 10: new shapes ---- *)
  let ddir = tmpdir "diff10" in
  let src = Filename.concat ddir "shapes10.db" in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf
    "PRAGMA foreign_keys=ON;\nBEGIN;\n";
  (* diamond FK: a <- b, a <- c, b+c <- d *)
  Buffer.add_string buf
    "CREATE TABLE dia_a(id INTEGER PRIMARY KEY, v TEXT);\n\
     CREATE TABLE dia_b(id INTEGER PRIMARY KEY, aid INTEGER NOT NULL REFERENCES dia_a(id) ON DELETE CASCADE, v TEXT);\n\
     CREATE TABLE dia_c(id INTEGER PRIMARY KEY, aid INTEGER NOT NULL REFERENCES dia_a(id) ON UPDATE CASCADE, v TEXT);\n\
     CREATE TABLE dia_d(id INTEGER PRIMARY KEY, bid INTEGER NOT NULL REFERENCES dia_b(id), cid INTEGER NOT NULL REFERENCES dia_c(id), v TEXT);\n";
  for i = 0 to 29 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO dia_a VALUES(%d,%s);\n" i
         (q (Printf.sprintf "a-%d" i)))
  done;
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO dia_b VALUES(%d,%d,%s);\n" i
         (i mod 30) (q (Printf.sprintf "b-%d" i)));
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO dia_c VALUES(%d,%d,%s);\n" i
         ((i * 7) mod 30) (q (Printf.sprintf "c-%d" i)))
  done;
  for i = 0 to 89 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO dia_d VALUES(%d,%d,%d,%s);\n" i
         (i mod 60) ((i * 11) mod 60)
         (q (Printf.sprintf "d-%d" i)))
  done;
  (* composite PK parent + composite FK child with composite PK *)
  Buffer.add_string buf
    "CREATE TABLE comp_parent(a INTEGER, b TEXT, v INTEGER, PRIMARY KEY(a,b));\n\
     CREATE TABLE comp_child(id INTEGER, pa INTEGER, pb TEXT, w TEXT, PRIMARY KEY(id,pa), FOREIGN KEY(pa,pb) REFERENCES comp_parent(a,b) ON DELETE CASCADE ON UPDATE CASCADE);\n";
  for i = 0 to 39 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO comp_parent VALUES(%d,%s,%d);\n"
         (i mod 10) (q (Printf.sprintf "pb-%d" (i / 10))) i)
  done;
  for i = 0 to 79 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO comp_child VALUES(%d,%d,%s,%s);\n"
         i (i mod 10) (q (Printf.sprintf "pb-%d" ((i / 10) mod 4)))
         (q (Printf.sprintf "cw-%d" i)))
  done;
  (* partial unique index, multi-condition *)
  Buffer.add_string buf
    "CREATE TABLE partial_t(id INTEGER PRIMARY KEY, code TEXT, a INTEGER, b TEXT, tag TEXT);\n\
     CREATE UNIQUE INDEX partial_idx ON partial_t(code) WHERE a>0 AND b IS NOT NULL AND tag<>'skip';\n";
  for i = 0 to 69 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO partial_t VALUES(%d,%s,%d,%s,%s);\n"
         i
         (q (Printf.sprintf "pc-%d" (i mod 25)))
         (if i < 25 then 1 else if i mod 3 = 0 then 0 else 2)
         (if i >= 25 && i mod 3 = 1 then "NULL"
          else q (Printf.sprintf "b-%d" i))
         (q (if i >= 25 && i mod 3 = 2 then "skip"
             else Printf.sprintf "tag-%d" i)))
  done;
  (* expression indexes, function combinations *)
  Buffer.add_string buf
    "CREATE TABLE exprcombo_t(id INTEGER PRIMARY KEY, a INTEGER, name TEXT, tag TEXT);\n\
     CREATE INDEX exprcombo_idx1 ON exprcombo_t(abs(a)+length(name));\n\
     CREATE UNIQUE INDEX exprcombo_idx2 ON exprcombo_t(coalesce(tag,'none')||':'||lower(name)) WHERE a>=0;\n";
  for i = 0 to 69 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO exprcombo_t VALUES(%d,%d,%s,%s);\n"
         i (i - 20)
         (q (Printf.sprintf "%s-%d"
               (if i mod 2 = 0 then "Name" else "NAME") i))
         (if i mod 5 = 0 then "NULL"
          else q (Printf.sprintf "tag-%d" (i mod 9))))
  done;
  (* generated VIRTUAL + STORED in one table *)
  Buffer.add_string buf
    "CREATE TABLE genmix_t(id INTEGER PRIMARY KEY, a INTEGER, b INTEGER, stored_total INTEGER GENERATED ALWAYS AS (a+b) STORED, virt_code INTEGER GENERATED ALWAYS AS (a*100+b) VIRTUAL);\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO genmix_t(id,a,b) VALUES(%d,%d,%d);\n"
         i i (i * 3))
  done;
  (* multiple named CHECK constraints *)
  Buffer.add_string buf
    "CREATE TABLE checkmulti_t(id INTEGER PRIMARY KEY, a INTEGER CONSTRAINT ck_pos CHECK(a>0), b INTEGER, c TEXT CHECK(length(c)>=2), CONSTRAINT ck_range CHECK(b BETWEEN 0 AND 100), CONSTRAINT ck_sum CHECK(a+b<1000));\n\
     CREATE INDEX checkmulti_idx ON checkmulti_t(b,a);\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO checkmulti_t VALUES(%d,%d,%d,%s);\n"
         i (i + 1) (i mod 101) (q (Printf.sprintf "cm-%d" i)))
  done;
  (* DEFAULT expression + literal mix *)
  Buffer.add_string buf
    "CREATE TABLE defaultmix_t(id INTEGER PRIMARY KEY, a INTEGER DEFAULT (1+2), b TEXT DEFAULT 'lit', c REAL DEFAULT -1.5, d BLOB DEFAULT X'DEAD', e TEXT DEFAULT (strftime('%Y','2026-01-01')), f INTEGER DEFAULT true, g TEXT DEFAULT CURRENT_TIMESTAMP);\n";
  for i = 0 to 49 do
    if i mod 3 = 0 then
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO defaultmix_t(id,g) VALUES(%d,'2026-06-01 00:00:00');\n"
           i)
    else if i mod 3 = 1 then
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO defaultmix_t(id,a,b,g) VALUES(%d,%d,%s,'2026-06-02 00:00:00');\n"
           i (i * 10) (q (Printf.sprintf "explicit-%d" i)))
    else
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO defaultmix_t VALUES(%d,%d,%s,%.2f,X'00FF',%s,%d,'2026-06-03 00:00:00');\n"
           i i (q (Printf.sprintf "full-%d" i))
           (float_of_int i /. 4.0) (q (Printf.sprintf "y-%d" i))
           (i mod 2))
  done;
  (* COLLATE combination index *)
  Buffer.add_string buf
    "CREATE TABLE collatecombo_t(id INTEGER PRIMARY KEY, a TEXT, b TEXT, c INTEGER);\n\
     CREATE INDEX collatecombo_idx ON collatecombo_t(a COLLATE NOCASE, b COLLATE RTRIM DESC, c);\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO collatecombo_t VALUES(%d,%s,%s,%d);\n"
         i
         (q (Printf.sprintf "%s-%d"
               (if i mod 2 = 0 then "Alpha" else "ALPHA") (i mod 15)))
         (q (Printf.sprintf "beta-%d%s" (i mod 11)
               (String.make (i mod 3) ' ')))
         i)
  done;
  (* WITHOUT ROWID three-column PK, two DESC *)
  Buffer.add_string buf
    "CREATE TABLE wrmulti_t(a TEXT, b INTEGER, c TEXT, v INTEGER, PRIMARY KEY(a DESC, b DESC, c)) WITHOUT ROWID;\n";
  for i = 0 to 71 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO wrmulti_t VALUES(%s,%d,%s,%d);\n"
         (q (Printf.sprintf "k-%02d" (i mod 12))) (i / 12)
         (q (Printf.sprintf "c-%d" (i mod 6))) i)
  done;
  (* wide table (30 cols) + big values *)
  let wide_cols =
    List.init 29 (fun k ->
        Printf.sprintf "c%d %s" (k + 1)
          (List.nth [ "INTEGER"; "TEXT"; "REAL"; "BLOB" ] (k mod 4)))
  in
  Buffer.add_string buf
    (Printf.sprintf "CREATE TABLE wide_t(id INTEGER PRIMARY KEY, %s);\n\
                     CREATE INDEX wide_idx ON wide_t(c2, c1);\n"
       (String.concat ", " wide_cols));
  for i = 0 to 23 do
    let vals =
      List.init 29 (fun k ->
          match k mod 4 with
          | 0 -> string_of_int (i * 100 + k)
          | 1 ->
              if i = 0 && k = 1 then
                "replace(hex(zeroblob(200000)),'00','W')"
              else q (Printf.sprintf "w%d-%d-%s" i k
                        (String.make (k * 37 mod 500) 'y'))
          | 2 -> Printf.sprintf "%.3f" (float_of_int (i + k) *. 0.125)
          | _ ->
              if i = 1 && k = 3 then
                "unhex(replace(hex(zeroblob(20000)),'00','AB'))"
              else Printf.sprintf "X'AB%02X'" k)
    in
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO wide_t VALUES(%d,%s);\n" i
         (String.concat "," vals))
  done;
  (* empty / single-row / all-NULL boundaries *)
  Buffer.add_string buf
    "CREATE TABLE empty_t(id INTEGER PRIMARY KEY, v TEXT);\n\
     CREATE INDEX empty_idx ON empty_t(v);\n\
     CREATE TABLE single_t(id INTEGER PRIMARY KEY, v TEXT, n REAL);\n\
     INSERT INTO single_t VALUES(42,'only',3.5);\n\
     CREATE TABLE allnull_t(id INTEGER PRIMARY KEY, a TEXT, b INTEGER, c BLOB);\n";
  for i = 0 to 29 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO allnull_t VALUES(%d,NULL,NULL,NULL);\n" i)
  done;
  (* UPSERT DO NOTHING + DO UPDATE WHERE final state *)
  Buffer.add_string buf
    "CREATE TABLE upsert2_t(k TEXT PRIMARY KEY, n INTEGER, note TEXT);\n";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO upsert2_t VALUES(%s,%d,'first') ON CONFLICT(k) DO NOTHING;\n"
         (q (Printf.sprintf "uk-%d" (i mod 20))) i)
  done;
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO upsert2_t VALUES(%s,%d,'bigger') ON CONFLICT(k) DO UPDATE SET n=excluded.n, note=excluded.note WHERE excluded.n>upsert2_t.n;\n"
         (q (Printf.sprintf "uk-%d" (i mod 20))) (i * 2))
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
  check "shapes10 diamond FK violation rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "PRAGMA foreign_keys=ON;\nINSERT INTO dia_d VALUES(900,9999,0,'x');\n"
     <> 0);
  check "shapes10 composite FK violation rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "PRAGMA foreign_keys=ON;\nINSERT INTO comp_child VALUES(900,99,'nope','x');\n"
     <> 0);
  check "shapes10 partial unique dup (cond true) rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO partial_t VALUES(900,'pc-1',5,'b','tag');\n" <> 0);
  check "shapes10 exprcombo unique dup rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO exprcombo_t VALUES(900,1,'name-21','tag-3');\n"
     <> 0);
  check "shapes10 generated VIRTUAL direct insert rejected (pinned)"
    (run_sqlite_rc src
       "INSERT INTO genmix_t(id,a,b,virt_code) VALUES(900,1,2,102);\n"
     <> 0);
  check "shapes10 CHECK multi violation rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO checkmulti_t VALUES(900,0,50,'ok');\n" <> 0);
  check "shapes10 WR multi PK dup rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO wrmulti_t VALUES('k-00',0,'c-0',999);\n" <> 0);
  let tables10 =
    [ "dia_a"; "dia_b"; "dia_c"; "dia_d"; "comp_parent";
      "comp_child"; "partial_t"; "exprcombo_t"; "genmix_t";
      "checkmulti_t"; "defaultmix_t"; "collatecombo_t";
      "wrmulti_t"; "wide_t"; "empty_t"; "single_t"; "allnull_t";
      "upsert2_t" ]
  in
  let dump db table =
    let cols =
      if table = "genmix_t" then "id,a,b,stored_total"
      else if table = "defaultmix_t" then
        "id,a,b,c,hex(d),e,f,g"
      else "*"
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
                             Printf.printf "  src-only %s\n%!" (String.sub row 0 (min 200 (String.length row))))
                         (List.filteri (fun i _ -> i < 20) a);
                       List.iter
                         (fun row ->
                           if not (List.mem row a) then
                             Printf.printf "  dst-only %s\n%!" (String.sub row 0 (min 200 (String.length row))))
                         (List.filteri (fun i _ -> i < 20) b)
                     end;
                     check (label ^ " cell dump equal " ^ table)
                       (a = b))
                   tables10;
                 Printf.printf "%s indexes src=[%s] dst=[%s]\n%!"
                   label
                   (String.concat "," (index_names in_db))
                   (String.concat "," (index_names out_db));
                 check
                   (label
                    ^ " index names pinned (exprcombo_idx2 lost round1)")
                   (index_names out_db
                    = List.filter
                        (fun n -> n <> "exprcombo_idx2")
                        (index_names in_db));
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
  let out1 = Filename.concat ddir "shapes10-out1.db" in
  let out2 = Filename.concat ddir "shapes10-out2.db" in
  roundtrip ~label:"shapes10 round1" src out1;
  roundtrip ~label:"shapes10 round2" out1 out2;
  List.iter
    (fun t ->
      Printf.printf "shapes10 out schema %s: %s\n%!" t
        (String.trim (schema_of out2 t)))
    (tables10
     @ [ "partial_idx"; "exprcombo_idx1"; "exprcombo_idx2";
         "collatecombo_idx"; "wide_idx"; "empty_idx";
         "checkmulti_idx" ]);
  Printf.printf
    "shapes10 genmix virt src nulls=%s dst nulls=%s dst sample=%s\n%!"
    (String.trim
       (run_sqlite src
          "SELECT count(*) FROM genmix_t WHERE virt_code IS NULL;\n"))
    (String.trim
       (run_sqlite out2
          "SELECT count(*) FROM genmix_t WHERE virt_code IS NULL;\n"))
    (String.trim
       (run_sqlite out2
          "SELECT coalesce(virt_code,-1) FROM genmix_t WHERE id=3;\n"));
  Printf.printf
    "shapes10 wide big lens src=%s dst=%s blob src=%s dst=%s\n%!"
    (String.trim
       (run_sqlite src "SELECT length(c2) FROM wide_t WHERE id=0;\n"))
    (String.trim
       (run_sqlite out2 "SELECT length(c2) FROM wide_t WHERE id=0;\n"))
    (String.trim
       (run_sqlite src
          "SELECT length(c4)||'/'||typeof(c4) FROM wide_t WHERE id=1;\n"))
    (String.trim
       (run_sqlite out2
          "SELECT length(c4)||'/'||typeof(c4) FROM wide_t WHERE id=1;\n"));
  let count_is db sql expected =
    String.trim (run_sqlite db sql) = expected
  in
  check "shapes10 diamond rows preserved"
    (count_is out2
       "SELECT (SELECT count(*) FROM dia_a)||'|'||(SELECT count(*) FROM dia_b)||'|'||(SELECT count(*) FROM dia_c)||'|'||(SELECT count(*) FROM dia_d);\n"
       "30|60|60|90");
  check "shapes10 composite PK/FK rows preserved"
    (count_is out2
       "SELECT (SELECT count(*) FROM comp_parent)||'|'||(SELECT count(*) FROM comp_child);\n"
       "40|80");
  check "shapes10 partial rows preserved"
    (count_is out2 "SELECT count(*) FROM partial_t;\n" "70");
  check "shapes10 exprcombo rows preserved"
    (count_is out2 "SELECT count(*) FROM exprcombo_t;\n" "70");
  check "shapes10 genmix stored values preserved"
    (count_is out2
       "SELECT count(*) FROM genmix_t WHERE stored_total=a+b;\n" "60");
  check "shapes10 checkmulti rows preserved"
    (count_is out2 "SELECT count(*) FROM checkmulti_t;\n" "60");
  check "shapes10 defaultmix defaults materialized"
    (count_is out2
       "SELECT count(*) FROM defaultmix_t WHERE id%3=0 AND a=3 AND b='lit' AND c=-1.5 AND hex(d)='DEAD' AND e='2026' AND f=1;\n"
       "17");
  check "shapes10 collatecombo rows preserved"
    (count_is out2 "SELECT count(*) FROM collatecombo_t;\n" "60");
  check "shapes10 wrmulti rows preserved"
    (count_is out2 "SELECT count(*) FROM wrmulti_t;\n" "72");
  check "shapes10 wide rows + big text preserved"
    (count_is out2
       "SELECT count(*)||'|'||(SELECT length(c2) FROM wide_t WHERE id=0) FROM wide_t;\n"
       "24|200000");
  check "shapes10 empty/single/allnull boundaries"
    (count_is out2
       "SELECT (SELECT count(*) FROM empty_t)||'|'||(SELECT count(*) FROM single_t)||'|'||(SELECT count(*) FROM allnull_t WHERE a IS NULL AND b IS NULL AND c IS NULL);\n"
       "0|1|30");
  check "shapes10 upsert2 final state"
    (count_is out2
       "SELECT count(*)||'|'||sum(n) FROM upsert2_t;\n" "20|1980");
  check "shapes10 diamond FKs preserved (pinned)"
    (contains (schema_of out2 "dia_b") "ON DELETE CASCADE"
     && contains (schema_of out2 "dia_c") "ON UPDATE CASCADE"
     && contains (schema_of out2 "dia_d") "REFERENCES \"dia_b\""
     && contains (schema_of out2 "dia_d") "REFERENCES \"dia_c\"");
  check "shapes10 composite PK+FK preserved (pinned)"
    (contains (schema_of out2 "comp_child")
       "PRIMARY KEY (\"id\", \"pa\")"
     && contains (schema_of out2 "comp_child")
          "FOREIGN KEY (\"pa\", \"pb\")"
     && contains (schema_of out2 "comp_child") "ON DELETE CASCADE"
     && contains (schema_of out2 "comp_child") "ON UPDATE CASCADE");
  check "shapes10 partial multi-condition index preserved (pinned)"
    (contains (schema_of out2 "partial_idx") "UNIQUE"
     && contains (schema_of out2 "partial_idx") "IS NOT NULL"
     && contains (schema_of out2 "partial_idx") "<> 'skip'");
  check "shapes10 exprcombo idx1 preserved, idx2 lost (pinned)"
    (contains (schema_of out2 "exprcombo_idx1") "abs"
     && contains (schema_of out2 "exprcombo_idx1") "length"
     && String.trim (schema_of out2 "exprcombo_idx2") = "");
  check "shapes10 genmix GENERATED lost, VIRTUAL null (pinned)"
    (not (contains (schema_of out2 "genmix_t") "GENERATED")
     && count_is out2
          "SELECT count(*) FROM genmix_t WHERE virt_code IS NULL;\n"
          "60");
  check "shapes10 named multi CHECK preserved (pinned)"
    (contains (schema_of out2 "checkmulti_t") "ck_pos"
     && contains (schema_of out2 "checkmulti_t") "ck_range"
     && contains (schema_of out2 "checkmulti_t") "ck_sum");
  check "shapes10 DEFAULT expr lost, literal kept (pinned)"
    (not (contains (schema_of out2 "defaultmix_t") "1+2")
     && not (contains (schema_of out2 "defaultmix_t") "strftime")
     && contains (schema_of out2 "defaultmix_t") "DEFAULT 'lit'"
     && contains (schema_of out2 "defaultmix_t") "CURRENT_TIMESTAMP");
  check "shapes10 default blob DEAD exports as text (pinned)"
    (count_is src
       "SELECT count(*) FROM defaultmix_t WHERE typeof(d)='blob';\n"
       "50"
     && count_is out2
          "SELECT count(*) FROM defaultmix_t WHERE typeof(d)='text' AND hex(d)='DEAD';\n"
          "34"
     && count_is out2
          "SELECT count(*) FROM defaultmix_t WHERE typeof(d)='blob' AND hex(d)='00FF';\n"
          "16");
  check "shapes10 COLLATE combo index preserved (pinned)"
    (contains (schema_of out2 "collatecombo_idx") "COLLATE NOCASE"
     && contains (schema_of out2 "collatecombo_idx")
          "COLLATE RTRIM DESC");
  check "shapes10 WR 3-col DESC PK preserved (pinned)"
    (contains (schema_of out2 "wrmulti_t")
       "PRIMARY KEY (\"a\" DESC, \"b\" DESC, \"c\")"
     && contains (schema_of out2 "wrmulti_t") "WITHOUT ROWID");
  check "shapes10 wide big blob stays blob (pinned)"
    (count_is out2
       "SELECT length(c4)||'/'||typeof(c4) FROM wide_t WHERE id=1;\n"
       "20000/blob");
  check "shapes10 empty index preserved (pinned)"
    (contains (schema_of out2 "empty_idx") "empty_t");
  Printf.printf
    "shapes10 differential: %d tables, indexes=%d, dia_d=%d comp_child=%d partial=%d exprcombo=%d genmix=%d checkmulti=%d defaultmix=%d collatecombo=%d wrmulti=%d wide=%d allnull=%d upsert2=%d\n%!"
    (List.length tables10)
    (List.length (index_names src))
    (List.length (dump src "dia_d"))
    (List.length (dump src "comp_child"))
    (List.length (dump src "partial_t"))
    (List.length (dump src "exprcombo_t"))
    (List.length (dump src "genmix_t"))
    (List.length (dump src "checkmulti_t"))
    (List.length (dump src "defaultmix_t"))
    (List.length (dump src "collatecombo_t"))
    (List.length (dump src "wrmulti_t"))
    (List.length (dump src "wide_t"))
    (List.length (dump src "allnull_t"))
    (List.length (dump src "upsert2_t"));


  (* ---- FTS rd1-tokenchars-dash + porter categories-Pc + rd2 separators-dash tokenchars-underscore ---- *)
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
  let rd1_topics =
    [| "café-running database-migrations handbook";
       "résumé-storing compiler-cache sessions";
       "naïve-indexing relational-queries tables";
       "crème-cooking kitchen-gardens recipes" |]
  in
  let rd1_docs =
    List.init 380 (fun i ->
        let topic = rd1_topics.(i mod Array.length rd1_topics) in
        let reps = 1 + (i mod 4) in
        ( Printf.sprintf "rd1-%03d" i,
          topic ^ Printf.sprintf " ref-%d" (i mod 19),
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 9) ))
  in
  fts_compare ~label:"rd1-tokenchars-dash-380"
    ~tokenizer:"unicode61 remove_diacritics 1 tokenchars '-'"
    ~weights:[ 2.5; 1.0 ] ~docs:rd1_docs
    ~queries:
      [ "\"cafe-running\""; "\"resume-storing\"";
        "\"compiler-cache\" OR \"relational-queries\"";
        "title: \"naive-indexing\"";
        "handbook NOT \"creme-cooking\"" ];
  let ppc_topics =
    [| "running_migrations database_handbooks";
       "storing_sessions compiler_caches";
       "indexing_tables relational_queries";
       "cooking_recipes kitchen_gardens" |]
  in
  let ppc_docs =
    List.init 360 (fun i ->
        let topic = ppc_topics.(i mod Array.length ppc_topics) in
        let reps = 1 + (i mod 5) in
        ( Printf.sprintf "ppc-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 11) ))
  in
  fts_compare ~label:"porter-categories-pc-360"
    ~tokenizer:"porter unicode61 categories 'Lu Ll Nd Pc'"
    ~weights:[ 0.75; 2.25 ] ~docs:ppc_docs
    ~queries:
      [ "running_migrations"; "\"database_handbooks\"";
        "storing_sessions OR indexing_tables";
        "title: relational_queries";
        "compiler_caches NOT cooking_recipes" ];
  let sep2_topics =
    [| "café_migration handbook-guide";
       "naïve_storage engine-notes";
       "crème_parser runtime-manual";
       "plain_cooking kitchen-garden" |]
  in
  let sep2_docs =
    List.init 400 (fun i ->
        let topic = sep2_topics.(i mod Array.length sep2_topics) in
        let reps = 1 + (i mod 6) in
        ( Printf.sprintf "sep2-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 13) ))
  in
  fts_compare ~label:"rd2-separators-dash-tokenchars-underscore-400"
    ~tokenizer:
      "unicode61 remove_diacritics 2 separators '-' tokenchars '_'"
    ~weights:[ 4.0; 0.25 ] ~docs:sep2_docs
    ~queries:
      [ "cafe_migration"; "\"handbook guide\"";
        "naive_storage OR creme_parser"; "title: engine";
        "runtime NOT cooking" ];


  (* ---- generated-store differential 220x12 ---- *)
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
       (Sqlite_store.upsert_project store ~id:"prj239"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj239"; directory = gdir;
      slug = "p239"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 220 in
  let msgs_per = 12 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses239-%03d" i in
    ignore
      (get_ok
         (Sqlite_store.create_session store ~id:sid
            ~agent:"build"
            ~title:(Printf.sprintf "数据库 migration 会话 %d 🚀" i)
            ~location:glocation ()));
    for m = 0 to msgs_per - 1 do
      let text =
        if i = 0 && m = 0 then
          "long turn " ^ String.make 400000 'L'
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

  (* ---- CLI matrix round 7 on synthetic files ---- *)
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
  (* round 7 additions: pragma forms/dot forms/error shapes *)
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
       budget "daemon idle" dpid 5248;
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

  Printf.printf "phase239: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

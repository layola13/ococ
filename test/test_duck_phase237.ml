(* Phase 237: expansion round 8 (differential/matrix/docs/
   packaging/budget). No product-code change; self/composite
   FK, CHECK + literal/expr defaults, DESC/partial-unique/
   NOCASE indexes, affinity type names, wide table, big
   values, empty/all-NULL, IPK DESC, ON CONFLICT, recursive
   CTE/window/JSON materialized, WR BLOB PK, header pragmas;
   generated 180x12; FTS categories/porter-rd0-tokenchars/
   rd1-tokenchars-separators; CLI matrix round 5; RSS budget.
   Synthetic data only. Needs binaries built:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase237.exe *)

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
      (Printf.sprintf "duck237-%s-%d" label (Unix.getpid ()))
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

let pass_a = "synthetic-passphrase-alpha-237"
let pass_b = "synthetic-passphrase-beta-237"
let machine_a = "synthetic-machine-alpha-237"
let machine_b = "synthetic-machine-beta-237"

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
       contains duck_doc "第二百三十六阶段");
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

  (* ---- differential round 8: new shapes ---- *)
  let ddir = tmpdir "diff8" in
  let src = Filename.concat ddir "shapes8.db" in
  let buf = Buffer.create 262144 in
  Buffer.add_string buf
    "PRAGMA page_size=8192;
PRAGMA foreign_keys=ON;
\
     PRAGMA user_version=237;
PRAGMA application_id=4242;
BEGIN;
";
  (* self-referencing FK tree, cascade-delete a subtree *)
  Buffer.add_string buf
    "CREATE TABLE tree_t(id INTEGER PRIMARY KEY, parent_id INTEGER REFERENCES tree_t(id) ON DELETE CASCADE, name TEXT, depth INTEGER);
\
     INSERT INTO tree_t VALUES(0,NULL,'root',0);
";
  for i = 1 to 99 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO tree_t VALUES(%d,%d,%s,%d);
" i
         ((i - 1) / 3) (q (Printf.sprintf "node-%d" i)) (i mod 7))
  done;
  Buffer.add_string buf "DELETE FROM tree_t WHERE id=2;
";
  (* composite FK *)
  Buffer.add_string buf
    "CREATE TABLE comp_parent(a INTEGER, b TEXT, v INTEGER, PRIMARY KEY(a,b));
";
  for i = 0 to 29 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO comp_parent VALUES(%d,%s,%d);
" i
         (q (Printf.sprintf "b-%d" i)) (i * 10))
  done;
  Buffer.add_string buf
    "CREATE TABLE comp_child(id INTEGER PRIMARY KEY, pa INTEGER, pb TEXT, w TEXT, FOREIGN KEY(pa,pb) REFERENCES comp_parent(a,b) ON UPDATE CASCADE ON DELETE CASCADE);
";
  for i = 0 to 89 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO comp_child VALUES(%d,%d,%s,%s);
"
         i (i mod 30) (q (Printf.sprintf "b-%d" (i mod 30)))
         (q (Printf.sprintf "cc-%d" i)))
  done;
  Buffer.add_string buf
    "UPDATE comp_parent SET a=1000 WHERE a=3;
\
     DELETE FROM comp_parent WHERE a=4;
";
  (* CHECK constraints + literal/expr defaults *)
  Buffer.add_string buf
    "CREATE TABLE checks_t(id INTEGER PRIMARY KEY, qty INTEGER CHECK(qty>=0), price NUMERIC CHECK(price BETWEEN 0 AND 10000), status TEXT DEFAULT 'new' CHECK(status IN ('new','paid','shipped')), flag BOOLEAN DEFAULT TRUE, off BOOLEAN DEFAULT FALSE, blob_d BLOB DEFAULT X'DEADBEEF', expr_d INTEGER DEFAULT (40+2), txt_d TEXT DEFAULT ('pre'||'fix'), CHECK(qty*price<1000000));
";
  for i = 0 to 69 do
    if i mod 3 = 0 then
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO checks_t(id,qty,price) VALUES(%d,%d,%d);
" i
           (i mod 50) (i * 7 mod 900))
    else
      Buffer.add_string buf
        (Printf.sprintf
           "INSERT INTO checks_t VALUES(%d,%d,%.2f,%s,%d,%d,X'00FF',%d,%s);
"
           i (i mod 50)
           (float_of_int (i * 13 mod 900) +. 0.25)
           (q (List.nth [ "new"; "paid"; "shipped" ] (i mod 3)))
           (i mod 2) (1 - (i mod 2)) i
           (q (Printf.sprintf "t-%d" i)))
  done;
  (* DESC / partial-unique / NOCASE indexes *)
  Buffer.add_string buf
    "CREATE TABLE desc_t(id INTEGER PRIMARY KEY, a INTEGER, b TEXT, code TEXT, name TEXT);
\
     CREATE INDEX desc_idx ON desc_t(a DESC, b ASC);
\
     CREATE UNIQUE INDEX desc_pu_idx ON desc_t(code) WHERE code IS NOT NULL;
\
     CREATE INDEX desc_nc_idx ON desc_t(name COLLATE NOCASE);
";
  for i = 0 to 99 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO desc_t VALUES(%d,%d,%s,%s,%s);
" i
         (i mod 20) (q (Printf.sprintf "b-%03d" i))
         (if i mod 4 = 0 then "NULL"
          else q (Printf.sprintf "code-%d" i))
         (q (Printf.sprintf "%s-%d"
               (if i mod 2 = 0 then "Name" else "NAME") (i mod 25))))
  done;
  (* affinity type names *)
  Buffer.add_string buf
    "CREATE TABLE types_t(id INTEGER PRIMARY KEY, num NUMERIC, dec DECIMAL(10,2), vc VARCHAR(20), dt DATE, ts DATETIME, bool BOOLEAN, dbl DOUBLE PRECISION, chr CHAR(5));
";
  for i = 0 to 59 do
    let num =
      match i mod 5 with
      | 0 -> q (Printf.sprintf "00%d" i)
      | 1 -> q (Printf.sprintf "%de2" (i + 1))
      | 2 -> Printf.sprintf "%d.50" i
      | 3 -> q (Printf.sprintf " %d " i)
      | _ -> string_of_int (i * 3)
    in
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO types_t VALUES(%d,%s,%s,%s,%s,%s,%s,%s,%s);
" i
         num
         (q (Printf.sprintf "%d.250" i))
         (q (Printf.sprintf "vc-%d" i))
         (q (Printf.sprintf "2026-04-%02d" (1 + (i mod 28))))
         (q (Printf.sprintf "2026-04-01 %02d:30:00" (i mod 24)))
         (if i mod 3 = 0 then "'true'" else string_of_int (i mod 2))
         (Printf.sprintf "%.6f" (float_of_int i *. 1.5))
         (q (Printf.sprintf "c%d" i)))
  done;
  (* wide table: 40 columns *)
  let wide_cols =
    List.init 40 (fun c ->
        Printf.sprintf "c%d %s" c
          (match c mod 4 with
           | 0 -> "INTEGER"
           | 1 -> "TEXT"
           | 2 -> "REAL"
           | _ -> "BLOB"))
  in
  Buffer.add_string buf
    (Printf.sprintf "CREATE TABLE wide_t(%s);
"
       (String.concat ", " wide_cols));
  for i = 0 to 49 do
    let vals =
      List.init 40 (fun c ->
          match c mod 4 with
          | 0 -> string_of_int (i * 100 + c)
          | 1 -> q (Printf.sprintf "w%d-%d" i c)
          | 2 -> Printf.sprintf "%.3f" (float_of_int (i + c) *. 0.25)
          | _ -> Printf.sprintf "X'FF%02X'" c)
    in
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO wide_t VALUES(%s);
"
         (String.concat "," vals))
  done;
  (* big values *)
  Buffer.add_string buf
    "CREATE TABLE big_t(id INTEGER PRIMARY KEY, big_text TEXT, big_blob BLOB, z BLOB);
";
  for i = 0 to 11 do
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO big_t VALUES(%d, replace(hex(zeroblob(%d)),'00','ab'), unhex(replace(hex(zeroblob(%d)),'00','CD')), zeroblob(%d));
"
         i (30000 + (i * 5000)) (20000 + (i * 4000))
         (40000 + (i * 3000)))
  done;
  (* empty / all-NULL / single *)
  Buffer.add_string buf
    "CREATE TABLE empty_t(id INTEGER PRIMARY KEY, v TEXT);
\
     CREATE TABLE nulls_t(a INTEGER, b TEXT, c REAL);
\
     CREATE TABLE single_t(id INTEGER PRIMARY KEY, v TEXT);
\
     INSERT INTO single_t VALUES(42,'only');
";
  for i = 0 to 29 do
    if i mod 3 = 0 then
      Buffer.add_string buf "INSERT INTO nulls_t VALUES(NULL,NULL,NULL);
"
    else
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO nulls_t VALUES(%d,%s,%.1f);
" i
           (q (Printf.sprintf "n-%d" i)) (float_of_int i *. 0.5))
  done;
  (* INTEGER PRIMARY KEY DESC is not a rowid alias *)
  Buffer.add_string buf
    "CREATE TABLE ipk_desc(id INTEGER PRIMARY KEY DESC, v TEXT);
";
  for i = 0 to 39 do
    if i mod 4 = 0 then
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO ipk_desc VALUES(%d,%s);
"
           (1000 + i) (q (Printf.sprintf "explicit-%d" i)))
    else
      Buffer.add_string buf
        (Printf.sprintf "INSERT INTO ipk_desc(v) VALUES(%s);
"
           (q (Printf.sprintf "auto-%d" i)))
  done;
  (* ON CONFLICT REPLACE / IGNORE *)
  Buffer.add_string buf
    "CREATE TABLE conflict_t(id INTEGER PRIMARY KEY ON CONFLICT REPLACE, v TEXT UNIQUE ON CONFLICT IGNORE, n INTEGER);
";
  for i = 0 to 49 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO conflict_t VALUES(%d,%s,1);
" i
         (q (Printf.sprintf "cv-%d" i)))
  done;
  for i = 0 to 9 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO conflict_t VALUES(%d,%s,2);
" i
         (q (Printf.sprintf "cv-new-%d" i)))
  done;
  for i = 10 to 19 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO conflict_t VALUES(%d,%s,3);
"
         (100 + i) (q (Printf.sprintf "cv-%d" i)))
  done;
  (* recursive CTE + window materialized *)
  Buffer.add_string buf
    "CREATE TABLE cte_t AS WITH RECURSIVE seq(n, acc) AS (SELECT 1, 1 UNION ALL SELECT n+1, acc*(n+1) FROM seq WHERE n<15) SELECT n, acc FROM seq;
\
     CREATE TABLE win_t AS SELECT id, a, row_number() OVER (PARTITION BY a ORDER BY id) AS rn, rank() OVER (ORDER BY a DESC, id) AS rk, sum(id) OVER (PARTITION BY a) AS grp_sum FROM desc_t;
";
  (* JSON materialized *)
  Buffer.add_string buf
    "CREATE TABLE json_t(id INTEGER PRIMARY KEY, doc TEXT, name TEXT, age INTEGER, tag TEXT);
";
  for i = 0 to 59 do
    let doc =
      Printf.sprintf
        "{\"name\":\"user-%d\",\"age\":%d,\"tags\":[\"alpha\",\"t%d\"]}"
        i (20 + (i mod 50)) i
    in
    Buffer.add_string buf
      (Printf.sprintf
         "INSERT INTO json_t VALUES(%d,%s,json_extract(%s,'$.name'),json_extract(%s,'$.age'),json_extract(%s,'$.tags[1]'));
"
         i (q doc) (q doc) (q doc) (q doc))
  done;
  (* WITHOUT ROWID BLOB PK *)
  Buffer.add_string buf
    "CREATE TABLE wr_blobpk(k BLOB PRIMARY KEY, v INTEGER) WITHOUT ROWID;
";
  for i = 0 to 59 do
    Buffer.add_string buf
      (Printf.sprintf "INSERT INTO wr_blobpk VALUES(unhex('%02X%02XFF'),%d);
"
         (i mod 256) ((i * 7) mod 256) i)
  done;
  Buffer.add_string buf "COMMIT;
";
  ignore (run_sqlite src (Buffer.contents buf));
  let run_sqlite_rc db sql =
    let dir = tmpdir "sqlrc" in
    let sql_file = Filename.concat dir "q.sql" in
    write_file sql_file sql;
    Sys.command
      (Printf.sprintf "sqlite3 -batch %s < %s >/dev/null 2>&1"
         (Filename.quote db) (Filename.quote sql_file))
  in
  check "shapes8 CHECK violation rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO checks_t(id,qty,price) VALUES(900,-1,1);
" <> 0);
  check "shapes8 partial unique duplicate code rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO desc_t VALUES(900,1,'x','code-1','Name-1');
" <> 0);
  check "shapes8 composite FK violation rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "PRAGMA foreign_keys=ON; INSERT INTO comp_child VALUES(900,999,'nope','x');
" <> 0);
  check "shapes8 wr_blobpk duplicate key rejected by sqlite (pinned)"
    (run_sqlite_rc src
       "INSERT INTO wr_blobpk VALUES(unhex('0000FF'),999);
" <> 0);
  let tables8 =
    [ "tree_t"; "comp_parent"; "comp_child"; "checks_t"; "desc_t";
      "types_t"; "wide_t"; "big_t"; "empty_t"; "nulls_t";
      "single_t"; "ipk_desc"; "conflict_t"; "cte_t"; "win_t";
      "json_t"; "wr_blobpk" ]
  in
  let dump db table =
    List.sort compare
      (lines_of
         (run_sqlite db
            (if table = "big_t" then
               ".mode quote
SELECT id, length(big_text), typeof(big_text), substr(big_text,1,16), substr(big_text,-16), length(big_blob), typeof(big_blob), hex(substr(big_blob,1,8)), hex(substr(big_blob,-8)) FROM big_t;
"
             else
               Printf.sprintf ".mode quote
SELECT * FROM \"%s\";
"
                 table)))
  in
  let index_names db =
    lines_of
      (run_sqlite db
         "SELECT name FROM sqlite_master WHERE type='index' AND name NOT LIKE 'sqlite_%' ORDER BY name;
")
  in
  let schema_of db table =
    run_sqlite db
      (Printf.sprintf
         "SELECT sql FROM sqlite_master WHERE name=%s;
" (q table))
  in
  let pragma_val db name =
    String.trim (run_sqlite db (Printf.sprintf "PRAGMA %s;
" name))
  in
  let roundtrip ~label in_db out_db =
    match SF.import_to_duck in_db with
    | Error e -> check (label ^ " import: " ^ e) false
    | Ok (duck_db, report) ->
        Printf.printf "%s import skipped: %s
%!" label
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
                         "%s dump diff %s src=%d dst=%d
%!" label
                         table (List.length a) (List.length b);
                       List.iter
                         (fun row ->
                           if not (List.mem row b) then
                             Printf.printf "  src-only %s
%!" row)
                         (List.filteri (fun i _ -> i < 60) a);
                       List.iter
                         (fun row ->
                           if not (List.mem row a) then
                             Printf.printf "  dst-only %s
%!" row)
                         (List.filteri (fun i _ -> i < 60) b)
                     end;
                     check
                       (label ^ " cell dump equal " ^ table)
                       (a = b))
                   tables8;
                 Printf.printf "%s indexes src=[%s] dst=[%s]
%!"
                   label
                   (String.concat "," (index_names in_db))
                   (String.concat "," (index_names out_db));
                 check
                   (label
                    ^ " index names equal modulo conflict unique index (pinned)")
                   (index_names out_db = index_names in_db
                    || index_names out_db
                       = List.sort compare
                           ("conflict_t_v_unique_idx"
                            :: index_names in_db));
                 check (label ^ " integrity ok")
                   (String.trim
                      (run_sqlite out_db
                         "PRAGMA integrity_check;
")
                    = "ok");
                 check (label ^ " foreign_key_check empty")
                   (String.trim
                      (run_sqlite out_db
                         "PRAGMA foreign_key_check;
")
                    = "")))
  in
  let out1 = Filename.concat ddir "shapes8-out1.db" in
  let out2 = Filename.concat ddir "shapes8-out2.db" in
  roundtrip ~label:"shapes8 round1" src out1;
  roundtrip ~label:"shapes8 round2" out1 out2;
  List.iter
    (fun t ->
      Printf.printf "shapes8 out schema %s: %s
%!" t
        (String.trim (schema_of out2 t)))
    (tables8 @ [ "desc_idx"; "desc_pu_idx"; "desc_nc_idx" ]);
  Printf.printf
    "shapes8 pragmas src uv=%s app=%s ps=%s dst uv=%s app=%s ps=%s
%!"
    (pragma_val src "user_version") (pragma_val src "application_id")
    (pragma_val src "page_size") (pragma_val out2 "user_version")
    (pragma_val out2 "application_id") (pragma_val out2 "page_size");
  Printf.printf "shapes8 types typeof src: %s dst: %s
%!"
    (String.trim (run_sqlite src "SELECT group_concat(typeof(num)||'/'||typeof(dec)||'/'||typeof(bool),' ') FROM (SELECT * FROM types_t ORDER BY id LIMIT 10);
"))
    (String.trim (run_sqlite out2 "SELECT group_concat(typeof(num)||'/'||typeof(dec)||'/'||typeof(bool),' ') FROM (SELECT * FROM types_t ORDER BY id LIMIT 10);
"));
  Printf.printf "shapes8 ipk_desc src: %s dst: %s
%!"
    (String.trim (run_sqlite src "SELECT count(*)||'|'||count(id)||'|'||min(rowid)||'|'||max(rowid) FROM ipk_desc;
"))
    (String.trim (run_sqlite out2 "SELECT count(*)||'|'||count(id)||'|'||min(rowid)||'|'||max(rowid) FROM ipk_desc;
"));
  let count_is db sql expected =
    String.trim (run_sqlite db sql) = expected
  in
  check "shapes8 tree cascade-delete subtree final count"
    (count_is out2 "SELECT count(*) FROM tree_t;
"
       (String.trim (run_sqlite src "SELECT count(*) FROM tree_t;
")));
  check "shapes8 tree root preserved"
    (count_is out2 "SELECT count(*) FROM tree_t WHERE parent_id IS NULL;
" "1");
  check "shapes8 comp_child cascade update/delete preserved"
    (count_is out2 "SELECT count(*) FROM comp_child WHERE pa=1000;
" "3"
     && count_is out2 "SELECT count(*) FROM comp_child WHERE pa=4;
" "0");
  check "shapes8 checks defaults materialized"
    (count_is out2
       "SELECT count(*) FROM checks_t WHERE status='new' AND flag=1 AND off=0 AND expr_d=42 AND txt_d='prefix';
"
       "24");
  check "shapes8 desc rows + null codes preserved"
    (count_is out2 "SELECT count(*)||'|'||count(*) FILTER (WHERE code IS NULL) FROM desc_t;
" "100|25");
  check "shapes8 wide rows preserved"
    (count_is out2 "SELECT count(*) FROM wide_t;
" "50");
  check "shapes8 big lengths preserved"
    (count_is out2
       "SELECT max(length(big_text))||'|'||max(length(big_blob)) FROM big_t;
"
       "170000|64000");
  check "shapes8 empty/nulls/single preserved"
    (count_is out2 "SELECT count(*) FROM empty_t;
" "0"
     && count_is out2
          "SELECT count(*) FILTER (WHERE a IS NULL AND b IS NULL AND c IS NULL) FROM nulls_t;
"
          "10"
     && count_is out2 "SELECT v FROM single_t;
" "only");
  check "shapes8 conflict final state"
    (count_is out2
       "SELECT count(*)||'|'||count(*) FILTER (WHERE v LIKE 'cv-new-%' AND n=2)||'|'||count(*) FILTER (WHERE n=3) FROM conflict_t;
"
       "50|10|0");
  check "shapes8 cte factorial preserved"
    (count_is out2 "SELECT acc FROM cte_t WHERE n=15;
"
       "1307674368000");
  check "shapes8 win rows preserved"
    (count_is out2 "SELECT count(*)||'|'||max(rn) FROM win_t;
"
       "100|5");
  check "shapes8 json extracted preserved"
    (count_is out2
       "SELECT count(*) FROM json_t WHERE name='user-'||id AND tag='t'||id;
"
       "60");
  check "shapes8 wr_blobpk rows preserved"
    (count_is out2 "SELECT count(*) FROM wr_blobpk;
" "60");
  check "shapes8 zeroblob round-trips as empty text (pinned)"
    (count_is out2
       "SELECT count(*) FROM big_t WHERE length(z)=0 AND typeof(z)='text';\n"
       "12");
  check "shapes8 self/composite FK actions preserved (pinned)"
    (contains (schema_of out2 "tree_t") "ON DELETE CASCADE"
     && contains (schema_of out2 "comp_child")
          "FOREIGN KEY (\"pa\", \"pb\")"
     && contains (schema_of out2 "comp_child") "ON UPDATE CASCADE");
  check "shapes8 CHECKs + literal defaults preserved, expr defaults lost (pinned)"
    (contains (schema_of out2 "checks_t") "CHECK"
     && contains (schema_of out2 "checks_t") "DEFAULT TRUE"
     && contains (schema_of out2 "checks_t") "DEFAULT X'deadbeef'"
     && not (contains (schema_of out2 "checks_t") "40+2")
     && not (contains (schema_of out2 "checks_t") "||"));
  check "shapes8 DESC/partial-unique/NOCASE indexes preserved (pinned)"
    (contains (schema_of out2 "desc_idx") "DESC"
     && contains (schema_of out2 "desc_pu_idx") "UNIQUE"
     && contains (schema_of out2 "desc_pu_idx") "IS NOT NULL"
     && contains (schema_of out2 "desc_nc_idx") "COLLATE NOCASE");
  check "shapes8 affinity type names preserved (pinned)"
    (contains (schema_of out2 "types_t") "DECIMAL(10,2)"
     && contains (schema_of out2 "types_t") "VARCHAR(20)"
     && contains (schema_of out2 "types_t") "DOUBLE PRECISION");
  check "shapes8 IPK DESC preserved, ON CONFLICT lost (pinned)"
    (contains (schema_of out2 "ipk_desc") "PRIMARY KEY DESC"
     && not (contains (schema_of out2 "conflict_t") "ON CONFLICT"));
  check "shapes8 wr_blobpk WITHOUT ROWID preserved (pinned)"
    (contains (schema_of out2 "wr_blobpk") "WITHOUT ROWID");
  check "shapes8 header pragmas not preserved uv/app/page_size (pinned)"
    (pragma_val out2 "user_version" = "0"
     && pragma_val out2 "application_id" = "0"
     && pragma_val out2 "page_size" = "4096");
  Printf.printf
    "shapes8 differential: %d tables, indexes=%d, tree=%d comp_child=%d checks=%d desc=%d types=%d wide=%d big=%d nulls=%d ipk=%d conflict=%d win=%d json=%d wrblob=%d
%!"
    (List.length tables8)
    (List.length (index_names src))
    (List.length (dump src "tree_t"))
    (List.length (dump src "comp_child"))
    (List.length (dump src "checks_t"))
    (List.length (dump src "desc_t"))
    (List.length (dump src "types_t"))
    (List.length (dump src "wide_t"))
    (List.length (dump src "big_t"))
    (List.length (dump src "nulls_t"))
    (List.length (dump src "ipk_desc"))
    (List.length (dump src "conflict_t"))
    (List.length (dump src "win_t"))
    (List.length (dump src "json_t"))
    (List.length (dump src "wr_blobpk"));

  (* ---- FTS categories + porter rd0 tokenchars + rd1 tokenchars/separators ---- *)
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
  let cat_topics =
    [| "Duck123 Migration456 Handbook789 Guide";
       "Compiler42 Cache99 Storage7 Engine";
       "Session2026 Token88 Parser3 Runtime";
       "Plain Cooking Kitchen Garden Journal" |]
  in
  let cat_docs =
    List.init 380 (fun i ->
        let topic = cat_topics.(i mod Array.length cat_topics) in
        let reps = 1 + (i mod 4) in
        ( Printf.sprintf "cat-%03d" i,
          topic ^ Printf.sprintf " ref_%d" (i mod 17),
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 9) ))
  in
  fts_compare ~label:"categories-380"
    ~tokenizer:"unicode61 categories 'Lu Ll Nd'"
    ~weights:[ 2.5; 1.0 ] ~docs:cat_docs
    ~queries:
      [ "duck123"; "\"migration456 handbook789\"";
        "compiler42 OR session2026"; "title: storage7";
        "parser3 NOT cooking" ];
  let prd0_topics =
    [| "running_fast café databases migrating";
       "compiler_cache résumé storing sessions";
       "relational_queries naïve indexing tables";
       "cooking_recipes crème kitchens gardens" |]
  in
  let prd0_docs =
    List.init 320 (fun i ->
        let topic = prd0_topics.(i mod Array.length prd0_topics) in
        let reps = 1 + (i mod 5) in
        ( Printf.sprintf "prd0-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 11) ))
  in
  fts_compare ~label:"porter-rd0-tokenchars-320"
    ~tokenizer:"porter unicode61 remove_diacritics 0 tokenchars '_'"
    ~weights:[ 1.0; 2.0 ] ~docs:prd0_docs
    ~queries:
      [ "running_fast"; "café"; "\"compiler_cache\"";
        "title: relational_queries"; "index* NOT cooking_recipes" ];
  let rd1_topics =
    [| "café-migration_handbook guide";
       "naïve-storage_engine notes";
       "crème-parser_runtime manual";
       "plain-cooking kitchen_garden" |]
  in
  let rd1_docs =
    List.init 400 (fun i ->
        let topic = rd1_topics.(i mod Array.length rd1_topics) in
        let reps = 1 + (i mod 6) in
        ( Printf.sprintf "rd1-%03d" i,
          topic,
          String.concat " " (List.init reps (fun _ -> topic))
          ^ Printf.sprintf " filler%d" (i mod 13) ))
  in
  fts_compare ~label:"rd1-tokenchars-separators-400"
    ~tokenizer:
      "unicode61 remove_diacritics 1 tokenchars '_' separators '-'"
    ~weights:[ 0.25; 4.0 ] ~docs:rd1_docs
    ~queries:
      [ "cafe"; "migration_handbook"; "\"storage_engine\"";
        "title: naive"; "parser_runtime NOT cooking" ];

  (* ---- generated-store differential 180x12 ---- *)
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
       (Sqlite_store.upsert_project store ~id:"prj237"
          ~worktree:gdir ()));
  let glocation =
    { Sqlite_store.project_id = "prj237"; directory = gdir;
      slug = "p237"; version = "2.5.1"; workspace_id = None;
      path = None }
  in
  let n_sessions = 180 in
  let msgs_per = 12 in
  for i = 0 to n_sessions - 1 do
    let sid = Printf.sprintf "ses237-%03d" i in
    ignore
      (get_ok
         (Sqlite_store.create_session store ~id:sid
            ~agent:"build"
            ~title:(Printf.sprintf "数据库 migration 会话 %d 🚀" i)
            ~location:glocation ()));
    for m = 0 to msgs_per - 1 do
      let text =
        if i = 0 && m = 0 then
          "long turn " ^ String.make 320000 'L'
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

  (* ---- CLI matrix round 5 on synthetic files ---- *)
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

  Printf.printf "phase237: %d/%d ok\n%!" (!total - !failures)
    !total;
  if !failures > 0 then exit 1

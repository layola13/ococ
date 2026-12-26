(* Phase 213: real opencode.db shape full-table
   differential at scale + FTS realistic-corpus
   same-order at scale.

   Phase 64 pinned the 33-table / 38-index /
   session_v2-37-column round trip on a handful of
   rows per table and compared duck snapshots;
   phase 193 compared daemon vs embedded on 4 rows
   per table; phase 70 ordered a 153-session
   session_search corpus.  This phase scales all
   three up and, for the table side, compares the
   exported sqlite file cell-for-cell against the
   source sqlite file itself (per-table quote-mode
   dumps as sorted multisets, index name sets,
   integrity_check / foreign_key_check, aggregate
   and join query outputs, and session_search MATCH
   bm25 order), not only duck against duck.

   The FTS side builds a 900-document four-column
   (title/summary/user_text/assistant_text, the
   session_search shape) porter unicode61
   remove_diacritics 2 corpus and differentially
   orders Duck_fts against sqlite FTS5 bm25 with
   the session_search column weights (3.0, 2.0,
   1.5, 1.0) plus weight variants, across term /
   stem / phrase / prefix / prefix-phrase / column
   filter (single, set, quoted) / OR / NOT / AND /
   parentheses / NEAR distances / initial-token
   forms.  Test-side sqlite3 CLI only; product code
   spawns no sqlite3.  Synthetic data only; never
   touches a real opencode.db. *)

open Ocaml_opencode_lib
module S = Sqlite_file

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

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

(* ---------- deterministic rng ---------- *)

let rng_state = ref 0x1f123bb5

let rng () =
  let x = ref !rng_state in
  x := !x lxor (!x lsl 13);
  x := !x lxor (!x lsr 17);
  x := !x lxor (!x lsl 5);
  rng_state := !x land 0x3fffffff;
  !rng_state

let pick pool =
  let n = Array.length pool in
  let u = float_of_int (rng () mod 100000) /. 100000.0 in
  pool.(min (n - 1) (int_of_float (u *. u *. float_of_int n)))

let vocab =
  [|
    "the"; "and"; "of"; "to"; "database"; "databases"; "migration";
    "migrations"; "running"; "runs"; "runner"; "relational";
    "relations"; "parser"; "parsing"; "compiler"; "compiling";
    "index"; "indexes"; "query"; "queries"; "session"; "sessions";
    "message"; "messages"; "storage"; "cache"; "caching"; "token";
    "tokens"; "search"; "searching"; "error"; "errors"; "failure";
    "failures"; "retry"; "retries"; "timeout"; "connection";
    "connections"; "schema"; "table"; "tables"; "column"; "columns";
    "transaction"; "locking"; "locks"; "wal"; "checkpoint";
    "vacuum"; "trigger"; "triggers"; "view"; "views"; "cooking";
    "recipes"; "geology"; "samples"; "weekly"; "report"; "summary";
    "notes"; "plan"; "work"; "fieldwork"; "surveys"; "café";
    "résumé"; "naïve"; "snake_case"; "session_search"; "error-code";
    "node.js"; "duck"; "quokka"; "zebra"; "alpha"; "beta"; "gamma";
  |]

let words n =
  String.concat " " (List.init n (fun _ -> pick vocab))

let sentence () = words (4 + (rng () mod 14)) ^ "."

let text_of sentences =
  String.concat " " (List.init sentences (fun _ -> sentence ()))

(* ---------- sqlite3 CLI helpers (test side) ---------- *)

let run_sqlite db_path sql =
  let sql_file = Filename.temp_file "duck213" ".sql" in
  let oc = open_out_bin sql_file in
  output_string oc sql;
  close_out oc;
  let cmd =
    Printf.sprintf "sqlite3 -batch -bail -noheader %s < %s"
      (Filename.quote db_path) (Filename.quote sql_file)
  in
  let ic = Unix.open_process_in cmd in
  let buf = Buffer.create 65536 in
  (try
     while true do
       Buffer.add_channel buf ic 65536
     done
   with End_of_file -> ());
  let status = Unix.close_process_in ic in
  Sys.remove sql_file;
  match status with
  | Unix.WEXITED 0 -> Buffer.contents buf
  | _ -> failwith ("sqlite3 failed: " ^ sql)

let lines_of s =
  match String.split_on_char '\n' s with
  | [] -> []
  | ls ->
      let ls =
        if List.hd (List.rev ls) = "" then
          List.rev (List.tl (List.rev ls))
        else ls
      in
      ls

let q = Sqlite_store.sql_text

let qi = string_of_int
let ql = Int64.to_string

let opt_text = function None -> "NULL" | Some s -> q s
let opt_int = function None -> "NULL" | Some i -> qi i

(* ============================================================ *)
(* Part A: 33-table real-shape large corpus round trip          *)
(* ============================================================ *)

let n_projects = 12
let n_sessions = 240
let t0 = 1735000000000L

let ts i = Int64.add t0 (Int64.of_int (i * 61357))

let session_id i = Printf.sprintf "ses-%04d" i
let project_id i = Printf.sprintf "proj-%02d" i
let message_id i j = Printf.sprintf "msg-%04d-%d" i j

let blob_hex n seed =
  let b = Buffer.create (2 * n) in
  for i = 0 to n - 1 do
    Buffer.add_string b
      (Printf.sprintf "%02x" ((seed + (i * 37)) land 0xff))
  done;
  "x'" ^ Buffer.contents b ^ "'"

let seed_sql () =
  let b = Buffer.create 4_000_000 in
  let add s =
    Buffer.add_string b s;
    Buffer.add_char b '\n'
  in
  add "BEGIN;";
  for i = 0 to n_projects - 1 do
    add
      (Printf.sprintf
         "INSERT INTO project VALUES (%s,%s,%s,%s,NULL,NULL,%s,%s,%s,%s,%d,%s,%s,%s);"
         (q (project_id i))
         (q ("/synthetic/proj" ^ qi i))
         (opt_text (if i mod 3 = 0 then None else Some "git"))
         (opt_text
            (if i mod 4 = 0 then None
             else Some ("Project " ^ qi i ^ " 数据库")))
         (opt_text
            (if i mod 2 = 0 then Some "#123456" else None))
         (ql (ts i)) (ql (ts (i + 5)))
         (if i mod 2 = 0 then ql (ts i) else "NULL")
         (i mod 5)
         (if i mod 7 = 0 then ql (ts (i + 9)) else "NULL")
         (q (Printf.sprintf "[\"/synthetic/sb%d\"]" i))
         (opt_text
            (if i mod 3 = 0 then Some "{\"build\":\"dune\"}"
             else None)))
  done;
  for i = 0 to 5 do
    add
      (Printf.sprintf "INSERT INTO workspace VALUES (%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "ws-%d" i))
         (q "synthetic")
         (opt_text (if i mod 2 = 0 then Some "{}" else None))
         (ql (ts i)) (ql (ts (i + 3))))
  done;
  for i = 0 to 19 do
    add
      (Printf.sprintf
         "INSERT INTO account VALUES (%s,%s,%s,%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "acct-%02d" i))
         (q (Printf.sprintf "user%d@example.invalid" i))
         (q "https://example.invalid")
         (q ("synthetic-access-" ^ qi i))
         (q ("synthetic-refresh-" ^ qi i))
         (if i mod 3 = 0 then "NULL" else ql (ts (i + 100)))
         (ql (ts i)) (ql (ts (i + 1))))
  done;
  for i = 0 to 4 do
    add
      (Printf.sprintf "INSERT INTO account_state VALUES (%d,%s,%s);"
         (i + 1)
         (q (Printf.sprintf "acct-%02d" i))
         (opt_text (if i mod 2 = 0 then Some "org-1" else None)))
  done;
  for i = 0 to 9 do
    add
      (Printf.sprintf
         "INSERT INTO control_account VALUES (%s,%s,%s,%s,%s,%d,%s,%s);"
         (q (Printf.sprintf "ctl%d@example.invalid" i))
         (q "https://example.invalid")
         (q ("synthetic-access-c" ^ qi i))
         (q ("synthetic-refresh-c" ^ qi i))
         (if i mod 2 = 0 then "NULL" else ql (ts (i + 50)))
         (i mod 2) (ql (ts i)) (ql (ts i)))
  done;
  for i = 0 to n_sessions - 1 do
    let cost =
      match i mod 6 with
      | 0 -> "0"
      | 1 -> Printf.sprintf "%d.5" (i mod 17)
      | 2 -> Printf.sprintf "%d" (i mod 23)
      | 3 -> Printf.sprintf "%.17g" (float_of_int i /. 7.0)
      | 4 -> "2.25"
      | _ -> Printf.sprintf "%d.125" (i mod 5)
    in
    add
      (Printf.sprintf
         "INSERT INTO session_v2 VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%d,%d,%d,%s,%s,%s,%d,%d,%d,%d,%d,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%d);"
         (q (session_id i))
         (q (project_id (i mod n_projects)))
         (opt_text
            (if i mod 3 = 0 then
               Some (Printf.sprintf "ws-%d" (i mod 6))
             else None))
         (opt_text
            (if i > 0 && i mod 4 = 0 then
               Some (session_id (i - 1))
             else None))
         (opt_text
            (if i > 1 && i mod 11 = 0 then
               Some (session_id (i - 2))
             else None))
         (opt_text
            (if i mod 11 = 0 then Some "{\"boundary\":1}"
             else None))
         (q (Printf.sprintf "slug-%d" i))
         (q ("/synthetic/proj" ^ qi (i mod n_projects)))
         (opt_text (if i mod 2 = 0 then Some "src" else None))
         (opt_text
            (if i mod 13 = 0 then None
             else Some ("Session " ^ qi i ^ " " ^ words 4)))
         (q "0.1.59")
         (opt_text
            (if i mod 17 = 0 then
               Some "https://example.invalid/share"
             else None))
         (i mod 50) (i mod 31) (i mod 7)
         (opt_text (if i mod 2 = 0 then Some "[]" else None))
         (opt_text
            (if i mod 3 = 0 then Some "{\"synthetic\":true}"
             else None))
         cost (i * 10) (i * 5) (i mod 9) (i mod 4) (i mod 3)
         (opt_text (if i mod 19 = 0 then Some "{}" else None))
         (opt_text (if i mod 23 = 0 then Some "[]" else None))
         (opt_text (if i mod 2 = 0 then Some "build" else None))
         (opt_text
            (if i mod 3 <> 0 then Some "synthetic/model" else None))
         (ql (ts i)) (ql (ts (i + 100)))
         (if i mod 2 = 0 then ql (ts (i + 90)) else "NULL")
         (if i mod 3 = 0 then ql (ts (i + 95)) else "NULL")
         (if i mod 5 = 0 then ql (ts (i + 96)) else "NULL")
         (opt_text
            (if i mod 2 = 0 then Some "completed" else None))
         (if i mod 29 = 0 then ql (ts (i + 97)) else "NULL")
         (if i mod 7 = 0 then ql (ts (i + 98)) else "NULL")
         (if i mod 6 = 0 then ql (ts (i + 99)) else "NULL")
         (i mod 3))
  done;
  for i = 0 to n_sessions - 1 do
    for j = 0 to 5 do
      let data =
        if (i * 6 + j) mod 37 = 0 then
          Json.to_string
            (Json.Object
               [ ("text", Json.String (text_of 220)) ])
        else
          Json.to_string
            (Json.Object
               [ ("text", Json.String (text_of (2 + (rng () mod 9)))) ])
      in
      add
        (Printf.sprintf
           "INSERT INTO session_message VALUES (%s,%s,%s,%d,%s,%s,%s);"
           (q (message_id i j)) (q (session_id i))
           (q (if j mod 2 = 0 then "user" else "assistant"))
           (j + 1)
           (ql (ts (i + j))) (ql (ts (i + j + 1))) (q data));
      for k = 0 to 1 do
        add
          (Printf.sprintf
             "INSERT INTO session_part VALUES (%s,%s,%d,%s,%s,%s,%s,%s);"
             (q (message_id i j)) (q (session_id i)) k
             (q (if k = 0 then "text" else "tool"))
             (opt_text
                (if k = 1 then
                   Some (Printf.sprintf "call-%d-%d" i j)
                 else None))
             (ql (ts (i + j))) (ql (ts (i + j + 1)))
             (q
                (Json.to_string
                   (Json.Object
                      [ ("text", Json.String (text_of 3)) ]))))
      done
    done
  done;
  for i = 0 to 119 do
    add
      (Printf.sprintf
         "INSERT INTO artifact VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "art-%03d" i))
         (q (project_id (i mod n_projects)))
         (opt_text
            (if i mod 3 = 0 then None
             else Some (session_id (i mod n_sessions))))
         (q "/synthetic/proj") (q "synthetic")
         (q ("Report " ^ qi i)) (q "index.html")
         (q "https://example.invalid/art")
         (opt_text (if i mod 2 = 0 then Some "private" else None))
         (opt_text (if i mod 5 = 0 then Some "dest" else None))
         (q "{\"spa\":true}")
         (opt_text (if i mod 4 = 0 then Some "{\"ok\":true}" else None))
         (ql (ts i)) (ql (ts (i + 3))))
  done;
  for i = 0 to 95 do
    add
      (Printf.sprintf
         "INSERT INTO automation VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%d,%d,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "auto-%03d" i))
         (q (project_id (i mod n_projects)))
         (opt_text
            (if i mod 2 = 0 then
               Some (session_id (i mod n_sessions))
             else None))
         (q "/synthetic/proj")
         (q ("job-" ^ qi i))
         (q (if i mod 2 = 0 then "cron" else "manual"))
         (q "Asia/Shanghai") (q "run")
         (q (if i mod 3 = 0 then "paused" else "active"))
         (if i mod 3 = 0 then "NULL" else ql (ts (i + 1000)))
         (if i mod 4 = 0 then ql (ts (i + 2000)) else "NULL")
         (i mod 20) (i mod 4)
         (if i mod 2 = 0 then ql (ts i) else "NULL")
         (opt_text
            (if i mod 5 = 0 then
               Some (message_id (i mod n_sessions) 0)
             else None))
         (opt_text (if i mod 2 = 0 then Some "ok" else None))
         (opt_text (if i mod 3 = 0 then Some "output text" else None))
         (opt_text (if i mod 6 = 0 then Some "60s" else None))
         (if i mod 7 = 0 then ql (ts (i + 10)) else "NULL")
         (opt_text (if i mod 4 = 0 then Some "{}" else None))
         (opt_text (if i mod 8 = 0 then Some "pos-1" else None))
         (ql (ts i)) (ql (ts (i + 6))))
  done;
  for i = 0 to n_sessions - 1 do
    add
      (Printf.sprintf
         "INSERT INTO blob_v2 VALUES (%s,%s,%s,%s,%d,%s,%s,%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "bv-%04d" i))
         (opt_text
            (if i mod 5 = 0 then None else Some (session_id i)))
         (q (Printf.sprintf "hash-bv-%04d" i))
         (q (if i mod 2 = 0 then "text/plain" else "image/png"))
         (100 + i)
         (opt_text (if i mod 3 = 0 then Some "note.txt" else None))
         (opt_int (if i mod 2 = 0 then Some (i mod 800) else None))
         (opt_int (if i mod 2 = 0 then Some (i mod 600) else None))
         (opt_int (if i mod 7 = 0 then Some (i * 10) else None))
         (opt_text (if i mod 4 = 0 then Some "{}" else None))
         (ql (ts i)) (ql (ts i)));
    add
      (Printf.sprintf "INSERT INTO blob VALUES (%s,%s,%d,%s,%s,%s,%s);"
         (q (Printf.sprintf "hash-blob-%04d" i))
         (q "application/octet-stream")
         (if i mod 41 = 0 then 5000 else 16 + (i mod 64))
         (opt_int (if i mod 3 = 0 then Some 2 else None))
         (opt_int (if i mod 3 = 0 then Some 2 else None))
         (blob_hex (if i mod 41 = 0 then 5000 else 16 + (i mod 64)) i)
         (ql (ts i)));
    add
      (Printf.sprintf "INSERT INTO blob_ref_v2 VALUES (%s,%s,%s,%d);"
         (q (session_id i))
         (q (message_id i 1))
         (q (Printf.sprintf "bv-%04d" i)) 1);
    add
      (Printf.sprintf "INSERT INTO blob_ref VALUES (%s,%s,%s,%d);"
         (q (session_id i))
         (q (message_id i 1))
         (q (Printf.sprintf "hash-blob-%04d" i)) 1);
    add
      (Printf.sprintf
         "INSERT INTO session_asset VALUES (%s,%s,%s,%d,%d,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "asset-%04d" i)) (q (session_id i))
         (q (message_id i 1)) 1 0
         (opt_text (if i mod 3 = 0 then Some "call-1" else None))
         (q "tool") (q "file") (q "text/plain")
         (opt_text (if i mod 2 = 0 then Some "note.txt" else None))
         (q "note")
         (opt_text
            (if i mod 4 = 0 then None
             else Some (Printf.sprintf "bv-%04d" i)))
         (opt_text
            (if i mod 2 = 0 then Some "/synthetic/note.txt"
             else None))
         (opt_text (if i mod 9 = 0 then Some "env-1" else None))
         (opt_int (if i mod 2 = 0 then Some (100 + i) else None))
         (opt_int (if i mod 3 = 0 then Some 10 else None))
         (opt_int (if i mod 3 = 0 then Some 10 else None))
         (opt_int (if i mod 11 = 0 then Some 100 else None))
         (opt_text (if i mod 2 = 0 then Some "hello asset" else None))
         (ql (ts i)) (ql (ts i)))
  done;
  for i = 0 to 59 do
    add
      (Printf.sprintf "INSERT INTO codemode_repl_blob VALUES (%s,%d,%s);"
         (q (Printf.sprintf "hash-cm-%02d" i)) 32 (blob_hex 32 i));
    add
      (Printf.sprintf
         "INSERT INTO codemode_repl_session VALUES (%s,%d,%s,%d,%s,%s);"
         (q (session_id i)) (i mod 10) (blob_hex 24 (i + 3)) 24
         (opt_text (if i mod 2 = 0 then Some "{}" else None))
         (ql (ts i)));
    for k = 0 to 1 do
      add
        (Printf.sprintf
           "INSERT INTO codemode_repl_blob_ref VALUES (%s,%s);"
           (q (session_id i))
           (q (Printf.sprintf "hash-cm-%02d" ((i + k) mod 60))))
    done
  done;
  for i = 0 to 39 do
    add
      (Printf.sprintf
         "INSERT INTO credential VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "cred-%02d" i))
         (opt_text (if i mod 2 = 0 then Some "synthetic-int" else None))
         (q ("Synthetic credential " ^ qi i))
         (q "{\"synthetic\":true}")
         (opt_text (if i mod 3 = 0 then Some "conn-1" else None))
         (opt_text (if i mod 3 = 0 then Some "method-1" else None))
         (opt_int (if i mod 2 = 0 then Some 1 else None))
         (ql (ts i)) (ql (ts i)))
  done;
  for i = 0 to 47 do
    add
      (Printf.sprintf "INSERT INTO env_secret VALUES (%s,%s,%s,%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "env-%02d" i))
         (q (Printf.sprintf "SYNTHETIC_KEY_%d" i))
         (q (if i mod 2 = 0 then "project" else "global"))
         (q
            (if i mod 2 = 0 then project_id (i mod n_projects)
             else "global"))
         (opt_text
            (if i mod 2 = 0 then
               Some (project_id (i mod n_projects))
             else None))
         (q "synthetic-value") (ql (ts i)) (ql (ts i)))
  done;
  for i = 0 to 79 do
    add
      (Printf.sprintf "INSERT INTO event_sequence VALUES (%s,%d,%s);"
         (q (Printf.sprintf "agg-%02d" i)) 6
         (opt_text
            (if i mod 2 = 0 then
               Some (session_id (i mod n_sessions))
             else None)));
    for j = 1 to 6 do
      add
        (Printf.sprintf "INSERT INTO event VALUES (%s,%s,%d,%s,%s,%s);"
           (q (Printf.sprintf "ev-%02d-%d" i j))
           (q (Printf.sprintf "agg-%02d" i)) j
           (ql (ts (i + j)))
           (q (if j mod 2 = 0 then "updated" else "created"))
           (q (Printf.sprintf "{\"n\":%d}" j)))
    done
  done;
  for i = 0 to 119 do
    add
      (Printf.sprintf
         "INSERT INTO job VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "notif-%03d" i))
         (q (Printf.sprintf "job-%03d" i))
         (q (session_id (i mod n_sessions)))
         (opt_text
            (if i mod 2 = 0 then
               Some (session_id ((i + 1) mod n_sessions))
             else None))
         (q "task")
         (opt_text (if i mod 3 = 0 then Some "Synthetic job" else None))
         (q (if i mod 2 = 0 then "done" else "running"))
         (opt_text (if i mod 2 = 0 then Some "ok" else None))
         (opt_text (if i mod 7 = 0 then Some "synthetic error" else None))
         (q "{}") (ql (ts i)) (ql (ts (i + 8))))
  done;
  for i = 0 to 199 do
    add
      (Printf.sprintf "INSERT INTO kv VALUES (%s,%s,%s,%s);"
         (q (Printf.sprintf "synthetic.key.%03d" i))
         (q
            (if i mod 10 = 0 then text_of 40
             else Printf.sprintf "{\"v\":%d}" i))
         (ql (ts i)) (ql (ts (i + 9))))
  done;
  add
    (Printf.sprintf "INSERT INTO kv VALUES (%s,%s,%s,%s);"
       (q "session.search")
       (q "{\"version\":1,\"layout\":\"text\",\"status\":\"done\"}")
       (ql (ts 0)) (ql (ts 9)));
  for i = 0 to 15 do
    add
      (Printf.sprintf "INSERT INTO machine VALUES (%s,%s,%s);"
         (q (Printf.sprintf "mach-%02d" i))
         (opt_text
            (if i mod 4 = 0 then None
             else Some (Printf.sprintf "machine-key-%02d" i)))
         (ql (ts i)))
  done;
  for i = 0 to 95 do
    add
      (Printf.sprintf "INSERT INTO permission VALUES (%s,%s,%s,%s,%s,%s);"
         (q (Printf.sprintf "perm-%03d" i))
         (q (project_id (i mod n_projects)))
         (q (if i mod 2 = 0 then "edit" else "bash"))
         (q (Printf.sprintf "/synthetic/proj%d/%d/*" (i mod 12) i))
         (ql (ts i)) (ql (ts i)))
  done;
  for i = 0 to n_projects - 1 do
    for k = 0 to 2 do
      add
        (Printf.sprintf
           "INSERT INTO project_directory VALUES (%s,%s,%s,%s,%s);"
           (q (project_id i))
           (q (Printf.sprintf "/synthetic/proj%d/sub%d" i k))
           (opt_text (if k = 0 then Some "main" else None))
           (opt_text (if k = 2 then Some "nested" else None))
           (ql (ts i)))
    done;
    for k = 0 to 1 do
      add
        (Printf.sprintf "INSERT INTO worktree VALUES (%s,%s,%s,%s);"
           (q (project_id i))
           (q (Printf.sprintf "/synthetic/proj%d-wt%d" i k))
           (opt_text (if k = 0 then Some "git" else None))
           (ql (ts i)))
    done
  done;
  for i = 0 to 79 do
    add
      (Printf.sprintf "INSERT INTO instruction_blob VALUES (%s,%s);"
         (q (Printf.sprintf "hash-inst-%02d" i))
         (opt_text
            (if i mod 3 = 0 then None
             else Some (text_of 5))))
  done;
  for i = 0 to n_sessions - 1 do
    add
      (Printf.sprintf
         "INSERT INTO instruction_entry VALUES (%s,%s,%s,%d,%s,%s);"
         (q (session_id i))
         (q (Printf.sprintf "AGENTS-%d.md" (i mod 5)))
         (opt_text
            (if i mod 4 = 0 then None else Some (text_of 2)))
         (if i mod 4 = 0 then 1 else 0)
         (ql (ts i)) (ql (ts i)));
    if i mod 2 = 0 then
      add
        (Printf.sprintf
           "INSERT INTO instruction_state VALUES (%s,%s,%d,%s,%s);"
           (q (session_id i)) (ql (ts i)) (i mod 10) (q "{}")
           (q "{\"a\":1}"))
  done;
  for i = 0 to 119 do
    add
      (Printf.sprintf
         "INSERT INTO session_inbox VALUES (%s,%s,%s,%s,%s,%d,%d,%s);"
         (q (Printf.sprintf "inbox-%03d" i))
         (q (session_id (i mod n_sessions)))
         (q "prompt") (q "{\"text\":\"later\"}") (q "queue")
         (i mod 2) (i / 2 + 1) (ql (ts i)))
  done;
  for i = 0 to 199 do
    add
      (Printf.sprintf "INSERT INTO space VALUES (%s,%s,%s,%d);"
         (q (Printf.sprintf "space-%d" (i mod 10)))
         (q (Printf.sprintf "key-%03d" i))
         (opt_text
            (if i mod 5 = 0 then None
             else Some (Printf.sprintf "{\"v\":%d}" i)))
         i)
  done;
  add "COMMIT;";
  Buffer.contents b

let expected_counts =
  [
    ("account_state", 5); ("account", 20); ("control_account", 10);
    ("artifact", 120); ("automation", 96); ("blob_v2", 240);
    ("codemode_repl_blob_ref", 120); ("codemode_repl_blob", 60);
    ("codemode_repl_session", 60); ("credential", 40);
    ("env_secret", 48); ("event_sequence", 80); ("event", 480);
    ("job", 120); ("kv", 201); ("machine", 16); ("permission", 96);
    ("project_directory", 36); ("project", 12); ("blob_ref_v2", 240);
    ("instruction_blob", 80); ("instruction_entry", 240);
    ("instruction_state", 120); ("blob_ref", 240); ("blob", 240);
    ("session_asset", 240); ("session_inbox", 120);
    ("session_message", 1440); ("session_part", 2880);
    ("session_v2", 240); ("space", 200); ("workspace", 6);
    ("worktree", 24); ("session_search_document", 720);
    ("session_search", 720);
  ]

let fts_doc_sql () =
  let b = Buffer.create 1_000_000 in
  Buffer.add_string b
    "CREATE TABLE session_search_document (id INTEGER PRIMARY KEY, source_id TEXT NOT NULL UNIQUE, session_id TEXT NOT NULL, title, summary, user_text, assistant_text);\n\
     CREATE VIRTUAL TABLE session_search USING fts5(title, summary, user_text, assistant_text, content='session_search_document', content_rowid='id', tokenize='porter unicode61 remove_diacritics 2');\n\
     CREATE TRIGGER session_search_document_insert AFTER INSERT ON session_search_document BEGIN INSERT INTO session_search (rowid, title, summary, user_text, assistant_text) VALUES (NEW.id, NEW.title, NEW.summary, NEW.user_text, NEW.assistant_text); END;\n\
     CREATE TRIGGER session_search_document_delete AFTER DELETE ON session_search_document BEGIN INSERT INTO session_search (session_search, rowid, title, summary, user_text, assistant_text) VALUES ('delete', OLD.id, OLD.title, OLD.summary, OLD.user_text, OLD.assistant_text); END;\n\
     BEGIN;\n";
  for i = 0 to n_sessions - 1 do
    Buffer.add_string b
      (Printf.sprintf
         "INSERT INTO session_search_document (source_id,session_id,title) VALUES (%s,%s,%s);\n"
         (q (session_id i)) (q (session_id i))
         (q ("Session " ^ qi i ^ " " ^ words 5)));
    Buffer.add_string b
      (Printf.sprintf
         "INSERT INTO session_search_document (source_id,session_id,user_text) VALUES (%s,%s,%s);\n"
         (q (message_id i 0)) (q (session_id i))
         (q (text_of (3 + (rng () mod 12)))));
    Buffer.add_string b
      (Printf.sprintf
         "INSERT INTO session_search_document (source_id,session_id,assistant_text) VALUES (%s,%s,%s);\n"
         (q (message_id i 1)) (q (session_id i))
         (q (text_of (6 + (rng () mod 30)))))
  done;
  Buffer.add_string b "COMMIT;\n";
  Buffer.contents b

let differing_cells db1 db2 names =
  List.fold_left
    (fun acc name ->
      match
        (Duck_db.select_all db1 name, Duck_db.select_all db2 name)
      with
      | Ok rows1, Ok rows2 ->
          List.fold_left2
            (fun acc row1 row2 ->
              List.fold_left2
                (fun acc cell1 cell2 ->
                  if cell1 = cell2 then acc
                  else (name, cell1, cell2) :: acc)
                acc row1 row2)
            acc rows1 rows2
      | _ -> (name, Duck_db.Null, Duck_db.Null) :: acc)
    [] names

let dump_table path table =
  let sql =
    if table = "session_search" then
      ".mode quote\nSELECT rowid, title, summary, user_text, \
       assistant_text FROM session_search;\n"
    else
      Printf.sprintf ".mode quote\nSELECT * FROM \"%s\";\n" table
  in
  List.sort compare (lines_of (run_sqlite path sql))

let part_a () =
  let dir = temp_dir "duck213" in
  let fixture = Filename.concat dir "fixture.db" in
  let exported = Filename.concat dir "exported.db" in
  ignore (run_sqlite fixture Sqlite_store.schema_sql);
  ignore (run_sqlite fixture (seed_sql ()));
  ignore (run_sqlite fixture (fts_doc_sql ()));
  Printf.printf "FIXTURE %s\nEXPORTED %s\n%!" fixture exported;
  let duck, report = die (S.import_to_duck fixture) in
  check "A imported 35 tables exact row counts at scale"
    (List.sort compare report.S.ir_imported
     = List.sort compare expected_counts);
  check "A nothing skipped" (report.S.ir_skipped = []);
  let total_rows =
    List.fold_left (fun a (_, n) -> a + n) 0 expected_counts
  in
  let total_cells =
    List.fold_left
      (fun a (name, _) ->
        a
        + List.fold_left
            (fun a row -> a + List.length row)
            0
            (die (Duck_db.select_all duck name)))
      0 expected_counts
  in
  Printf.printf "A rows=%d cells=%d float_cells=%d\n%!" total_rows
    total_cells report.S.ir_float_cells;
  check "A scale rows >= 8000" (total_rows >= 8000);
  let sessions = die (Duck_db.select_all duck "session_v2") in
  check "A session_v2 240 rows x 37 cells"
    (List.length sessions = 240
     && List.for_all (fun r -> List.length r = 37) sessions);
  let options, sor = die (S.write_options_of_sqlite_file fixture) in
  check "A derivation 34 tables 39 indexes fk=21"
    (sor.S.sor_tables = 34 && sor.S.sor_indexes = 39
     && sor.S.sor_foreign_keys = 21 && sor.S.sor_fts5_tables = 1);
  let wr =
    die (S.write_sqlite_file_with_options duck options exported)
  in
  Printf.printf "A wr tables=%d rows=%d indexes=%d pages=%d\n%!"
    wr.S.wr_tables wr.S.wr_rows wr.S.wr_indexes wr.S.wr_pages;
  check "A export 39 tables 39 indexes"
    (wr.S.wr_tables = 39 && wr.S.wr_indexes = 39);
  let duck2, report2 = die (S.import_to_duck exported) in
  check "A re-import counts equal"
    (List.sort compare report2.S.ir_imported
     = List.sort compare expected_counts
     && report2.S.ir_skipped = []);
  let diffs =
    differing_cells duck duck2 (List.map fst expected_counts)
  in
  let integral_real =
    List.for_all
      (fun (name, a, b) ->
        name = "session_v2"
        && (match (a, b) with
            | Duck_db.Int n, Duck_db.Text s ->
                s = Int64.to_string n
            | _ -> false))
      diffs
  in
  Printf.printf "A duck-vs-duck differing cells=%d\n%!"
    (List.length diffs);
  check "A duck snapshots differ only integral-REAL cells"
    integral_real;
  (* sqlite source vs exported, cell for cell *)
  List.iter
    (fun (name, _) ->
      let src = dump_table fixture name in
      let dst = dump_table exported name in
      if src <> dst then begin
        let rec first_diff a b =
          match (a, b) with
          | x :: xs, y :: ys ->
              if x = y then first_diff xs ys else (x, y)
          | x :: _, [] -> (x, "<missing>")
          | [], y :: _ -> ("<missing>", y)
          | [], [] -> ("", "")
        in
        let x, y = first_diff src dst in
        Printf.printf "A dump diff %s:\n  src %s\n  dst %s\n%!" name
          (String.sub x 0 (min 200 (String.length x)))
          (String.sub y 0 (min 200 (String.length y)))
      end;
      check ("A sqlite cell dump equal " ^ name) (src = dst))
    expected_counts;
  let idx_sql =
    "SELECT name || '|' || tbl_name FROM sqlite_master WHERE \
     type='index' ORDER BY name;\n"
  in
  let src_idx = run_sqlite fixture idx_sql in
  let dst_idx = run_sqlite exported idx_sql in
  Printf.printf "A indexes src=%d dst=%d\n%!"
    (List.length (lines_of src_idx))
    (List.length (lines_of dst_idx));
  (* phase 64 derivation: the document source_id
     UNIQUE constraint becomes a named unique index
     on export, replacing sqlite's autoindex; every
     other index name/table pair is identical *)
  let norm_idx s =
    List.sort compare
      (List.filter
         (fun l ->
           l <> "sqlite_autoindex_session_search_document_1|session_search_document"
           && l
              <> "session_search_document_source_id_unique_idx|session_search_document")
         (lines_of s))
  in
  check "A index name set equal modulo converted unique"
    (norm_idx src_idx = norm_idx dst_idx
     && List.mem
          "sqlite_autoindex_session_search_document_1|session_search_document"
          (lines_of src_idx)
     && List.mem
          "session_search_document_source_id_unique_idx|session_search_document"
          (lines_of dst_idx));
  check "A exported integrity_check ok"
    (String.trim (run_sqlite exported "PRAGMA integrity_check;\n")
     = "ok");
  check "A exported foreign_key_check empty"
    (String.trim (run_sqlite exported "PRAGMA foreign_key_check;\n")
     = "");
  check "A source foreign_key_check empty (fixture FK-valid)"
    (String.trim (run_sqlite fixture "PRAGMA foreign_key_check;\n")
     = "");
  let agg_queries =
    [
      "SELECT count(*), sum(tokens_input), sum(tokens_output), \
       round(sum(cost),6) FROM session_v2;";
      "SELECT project_id, count(*), round(sum(cost),6) FROM \
       session_v2 GROUP BY project_id ORDER BY project_id;";
      "SELECT s.project_id, count(m.id) FROM session_v2 s JOIN \
       session_message m ON m.session_id=s.id GROUP BY \
       s.project_id ORDER BY s.project_id;";
      "SELECT type, count(*) FROM session_message GROUP BY type \
       ORDER BY type;";
      "SELECT count(*) FROM session_part p JOIN session_message m \
       ON m.id=p.message_id WHERE p.type='tool';";
      "SELECT status, count(*) FROM automation GROUP BY status \
       ORDER BY status;";
      "SELECT count(*) FROM session_v2 WHERE parent_id IS NOT NULL;";
      "SELECT min(time_created), max(time_updated) FROM session_v2;";
      "SELECT count(*) FROM blob WHERE length(data) > 1000;";
      "SELECT space, count(*), max(revision) FROM space GROUP BY \
       space ORDER BY space;";
    ]
  in
  List.iteri
    (fun i sql ->
      check
        (Printf.sprintf "A aggregate/join %d equal" i)
        (run_sqlite fixture (sql ^ "\n")
         = run_sqlite exported (sql ^ "\n")))
    agg_queries;
  (* session_search MATCH order source vs exported *)
  let match_queries =
    [
      "database"; "migration"; "running"; "\"database migration\"";
      "migrat*"; "database OR cooking"; "database NOT migration";
      "title: database"; "NEAR(database migration, 3)";
      "^database";
    ]
  in
  List.iter
    (fun query ->
      let sql =
        Printf.sprintf
          "SELECT rowid, printf('%%.12g', \
           bm25(session_search,3.0,2.0,1.5,1.0)) FROM \
           session_search WHERE session_search MATCH %s ORDER BY \
           bm25(session_search,3.0,2.0,1.5,1.0), rowid;\n"
          (q query)
      in
      let src = run_sqlite fixture sql in
      let dst = run_sqlite exported sql in
      if src <> dst then
        Printf.printf "A match diff %S src_lines=%d dst_lines=%d\n%!"
          query
          (List.length (lines_of src))
          (List.length (lines_of dst));
      check
        (Printf.sprintf "A session_search MATCH same %S" query)
        (src = dst && src <> ""))
    match_queries

(* ============================================================ *)
(* Part B: FTS 900-document porter corpus vs sqlite FTS5        *)
(* ============================================================ *)

let n_docs = 900

type doc = {
  id : string;
  title : string;
  summary : string;
  user_text : string;
  assistant_text : string;
}

let docs =
  List.init n_docs (fun i ->
      let assistant_sentences =
        match i mod 20 with
        | 0 -> 160
        | 1 -> 70
        | 2 -> 35
        | _ -> 4 + (rng () mod 20)
      in
      {
        id = Printf.sprintf "doc-%04d" i;
        title =
          (match i mod 5 with
           | 0 -> "Database migration " ^ words 3
           | 1 -> words 4
           | 2 -> "Running " ^ words 3
           | _ -> words (2 + (rng () mod 5)));
        summary =
          (if i mod 3 = 0 then text_of (2 + (rng () mod 6))
           else "");
        user_text = text_of (2 + (rng () mod 10));
        assistant_text = text_of assistant_sentences;
      })

let approx a b =
  abs_float (a -. b) <= 1e-6 +. (1e-6 *. abs_float b)

let part_b () =
  let dir = temp_dir "duck213fts" in
  let db_path = Filename.concat dir "docs.duck" in
  let db = Duck_db.open_db () in
  let must = function
    | Ok () -> ()
    | Error e -> failwith e.Duck_db.message
  in
  must
    (Duck_db.create_table_classified db "docs"
       [ "id"; "title"; "summary"; "user_text"; "assistant_text" ]);
  List.iter
    (fun d ->
      must
        (Duck_db.insert_classified db "docs"
           [
             Duck_db.Text d.id; Duck_db.Text d.title;
             Duck_db.Text d.summary; Duck_db.Text d.user_text;
             Duck_db.Text d.assistant_text;
           ]))
    docs;
  (match
     Duck_fts.create_with_tokenizer db "docs_fts" "docs"
       "title,summary,user_text,assistant_text"
       "porter unicode61 remove_diacritics 2"
   with
   | Ok true -> ()
   | _ -> failwith "porter fts create");
  must (Duck_db.save_classified db db_path);
  (* sqlite side *)
  let sql_path = Filename.concat dir "fts.db" in
  let b = Buffer.create 2_000_000 in
  Buffer.add_string b
    "CREATE VIRTUAL TABLE ft USING fts5(title, summary, \
     user_text, assistant_text, id UNINDEXED, \
     tokenize='porter unicode61 remove_diacritics 2');\nBEGIN;\n";
  List.iter
    (fun d ->
      Buffer.add_string b
        (Printf.sprintf "INSERT INTO ft VALUES (%s,%s,%s,%s,%s);\n"
           (q d.title) (q d.summary) (q d.user_text)
           (q d.assistant_text) (q d.id)))
    docs;
  Buffer.add_string b "COMMIT;\n";
  ignore (run_sqlite sql_path (Buffer.contents b));
  let weights_default = [ 3.0; 2.0; 1.5; 1.0 ] in
  let queries =
    [
      ("database", weights_default);
      ("databases", weights_default);
      ("running", weights_default);
      ("run", weights_default);
      ("relational", weights_default);
      ("migration", weights_default);
      ("the", weights_default);
      ("database migration", weights_default);
      ("\"database migration\"", weights_default);
      ("\"migration database\"", weights_default);
      ("\"running database\"", weights_default);
      ("migrat*", weights_default);
      ("databas*", weights_default);
      ("running*", weights_default);
      ("\"database migrat\"*", weights_default);
      ("title: database", weights_default);
      ("title:database", weights_default);
      ("assistant_text: migration", weights_default);
      ("user_text: running", weights_default);
      ("summary: database", weights_default);
      ("{title summary}: database", weights_default);
      ("{user_text assistant_text}: migration", weights_default);
      ("\"title\": database", weights_default);
      ("title: \"database migration\"", weights_default);
      ("title: migrat*", weights_default);
      ("database OR cooking", weights_default);
      ("database NOT migration", weights_default);
      ("database AND migration", weights_default);
      ("(database OR parser) AND migration", weights_default);
      ("database AND (migration OR cooking)", weights_default);
      ("(database OR cooking) NOT migration", weights_default);
      ("NEAR(database migration, 0)", weights_default);
      ("NEAR(database migration, 2)", weights_default);
      ("NEAR(database migration, 5)", weights_default);
      ("NEAR(database migration)", weights_default);
      ("NEAR(running database migration, 4)", weights_default);
      ("title: NEAR(database migration, 3)", weights_default);
      ("^database", weights_default);
      ("^\"database migration\"", weights_default);
      ("title: ^database", weights_default);
      ("cafe", weights_default);
      ("café", weights_default);
      ("resume", weights_default);
      ("snake_case", weights_default);
      ("\"snake case\"", weights_default);
      ("session_search", weights_default);
      ("snake_ca*", weights_default);
      ("session_search*", weights_default);
      ("title: session_search", weights_default);
      ("-title: database", weights_default);
      ("-assistant_text: migration", weights_default);
      ("-{title summary}: database", weights_default);
      ("-{user_text assistant_text}: migration", weights_default);
      ("-\"title\": database", weights_default);
      ("database AND -title: migration", weights_default);
      ("-title: (database OR migration)", weights_default);
      ("quokka", weights_default);
      ("database", [ 1.0; 1.0; 1.0; 1.0 ]);
      ("database migration", [ 10.0; 1.0; 1.0; 1.0 ]);
      ("database migration", [ 0.0; 0.0; 1.0; 1.0 ]);
      ("title: database", [ 10.0; 1.0; 1.0; 1.0 ]);
      ("database OR cooking", [ 2.5; 0.5; 1.0; 4.0 ]);
      ("NEAR(database migration, 2)", [ 5.0; 5.0; 1.0; 1.0 ]);
    ]
  in
  List.iter
    (fun (query, weights) ->
      let w =
        String.concat ","
          (List.map (Printf.sprintf "%.17g") weights)
      in
      let sql =
        Printf.sprintf
          "SELECT id, printf('%%.17g', bm25(ft,%s)) FROM ft WHERE \
           ft MATCH %s ORDER BY bm25(ft,%s), rowid;\n"
          w (q query) w
      in
      let expected =
        List.map
          (fun line ->
            match String.split_on_char '|' line with
            | [ id; score ] -> (id, float_of_string score)
            | _ -> failwith ("bad sqlite line: " ^ line))
          (lines_of (run_sqlite sql_path sql))
      in
      let got =
        match
          Duck_fts.search_embedded_weighted ~db_path db "docs_fts"
            query 100000 weights
        with
        | Ok (_, hits) ->
            List.map
              (fun (score, cells) ->
                ( (match cells with
                   | Duck_db.Text id :: _ -> id
                   | _ -> "?"),
                  score ))
              hits
        | Error e -> failwith e.Duck_db.message
      in
      (* hit set and scores must match; order must
         match wherever the score gap exceeds float
         noise (a 1-ulp bm25 difference flipping two
         near-tied docs is not an order difference --
         sqlite itself leaves tie order undefined
         without the rowid tiebreak used here) *)
      let same =
        List.length got = List.length expected
        && List.for_all
             (fun (id, s) ->
               match List.assoc_opt id expected with
               | Some es -> approx s es
               | None -> false)
             got
        &&
        let pos = Hashtbl.create 1024 in
        List.iteri (fun i (id, _) -> Hashtbl.replace pos id i) expected;
        let arr = Array.of_list got in
        let ok = ref true in
        for i = 0 to Array.length arr - 1 do
          for j = i + 1 to Array.length arr - 1 do
            let id_i, s_i = arr.(i) in
            let id_j, s_j = arr.(j) in
            if
              s_j -. s_i
              > 1e-9 *. max (abs_float s_i) (abs_float s_j)
              && Hashtbl.find pos id_i > Hashtbl.find pos id_j
            then ok := false
          done
        done;
        !ok
      in
      if not same then begin
        Printf.printf
          "B diff %S weights=[%s] duck=%d sqlite=%d\n%!" query w
          (List.length got) (List.length expected);
        let rec show n idx a b =
          match (a, b) with
          | (id, s) :: xs, (eid, es) :: ys ->
              let bad = id <> eid || not (approx s es) in
              if bad && n > 0 then
                Printf.printf
                  "  [%d] duck %s %.17g sqlite %s %.17g\n%!" idx id
                  s eid es;
              show (if bad then n - 1 else n) (idx + 1) xs ys
          | _ -> ()
        in
        show 5 0 got expected
      end;
      check
        (Printf.sprintf "B fts same order+score %S w=[%s] hits=%d"
           query w (List.length expected))
        (same && expected <> []))
    queries

let () =
  part_a ();
  part_b ();
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

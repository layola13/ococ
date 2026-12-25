(* Phase 172: delete sqlite fallback, second cut --
   the pre-open probe spawn point.  Inventory of the
   four spawn categories: (1) main backend child
   (Sqlite_store execvp, explicit --db sqlite only),
   (2) pre-open probe (Store_wiring.probe spawning
   sqlite3 -readonly before the explicit-sqlite open;
   the duck path already skipped it), (3) v1/next
   foreign sources (open_store on the source file,
   so category 1's child), (4) Zed/external polling
   (no sqlite spawn in tree; acp zed: links only).
   This phase deletes category 2: probe reads the
   file with the native Sqlite_file reader (phase 30
   reader, WAL replay included), so even the
   explicit-sqlite open no longer needs a sqlite3
   binary for its pre-check.  Synthetic data only:
   sqlite files are produced by the phase-54 native
   writer, no sqlite3 CLI anywhere in this test.

     dune build -j 2 test/test_duck_phase172.exe
     _build/default/test/test_duck_phase172.exe *)

open Ocaml_opencode_lib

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
      (label ^ "_" ^ string_of_int (Unix.getpid ()) ^ "_"
       ^ string_of_int (int_of_float (Unix.gettimeofday ())))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  go 0

let write_sqlite path build =
  let db = Duck_db.open_db () in
  build db;
  ignore (die (Sqlite_file.write_sqlite_file db path))

let () =
  let dir = temp_dir "duck172" in
  (* ---- migration + session + foreign + _hidden ---- *)
  let path = Filename.concat dir "main.db" in
  write_sqlite path (fun db ->
      die
        (Duck_db.create_table db "migration"
           [ "id"; "time_completed" ]);
      die
        (Duck_db.insert db "migration"
           [ Duck_db.Text "mig-a"; Duck_db.Int 1L ]);
      die
        (Duck_db.insert db "migration"
           [ Duck_db.Text "mig-b"; Duck_db.Int 2L ]);
      die (Duck_db.create_table db "session" [ "id" ]);
      die (Duck_db.create_table db "foreign_t" [ "x" ]);
      die (Duck_db.create_table db "_hidden" [ "x" ]));
  (match Store_wiring.probe path with
   | Ok (tables, Some completed) ->
       check "probe tables filter _hidden"
         (tables = [ "migration"; "session"; "foreign_t" ]);
       check "probe completed ids"
         (completed = [ "mig-a"; "mig-b" ])
   | Ok _ -> check "probe migration shape" false
   | Error e ->
       check
         ("probe migration shape: "
          ^ Store_wiring.error_to_string e)
         false);
  (* ---- no migration table ---- *)
  let path2 = Filename.concat dir "nomig.db" in
  write_sqlite path2 (fun db ->
      die (Duck_db.create_table db "session_v2" [ "id" ]));
  check "probe no migration"
    (Store_wiring.probe path2 = Ok ([ "session_v2" ], None));
  (* ---- missing / empty / :memory: ---- *)
  check "probe missing"
    (Store_wiring.probe (Filename.concat dir "absent.db")
     = Ok ([], None));
  let empty = Filename.concat dir "empty.db" in
  close_out (open_out_bin empty);
  check "probe empty file"
    (Store_wiring.probe empty = Ok ([], None));
  check "probe memory"
    (Store_wiring.probe ":memory:" = Ok ([], None));
  (* ---- corrupt file: native refusal, no spawn wording ---- *)
  let corrupt = Filename.concat dir "corrupt.db" in
  let oc = open_out_bin corrupt in
  output_string oc "this is not a sqlite database file at all......";
  close_out oc;
  (match Store_wiring.probe corrupt with
   | Error e ->
       let msg = Store_wiring.error_to_string e in
       check "probe corrupt cannot-read"
         (contains msg "cannot read database:");
       check "probe corrupt no cannot-execute"
         (not (contains msg "cannot execute"))
   | Ok _ -> check "probe corrupt refused" false);
  (* ---- migration without id column ---- *)
  let noid = Filename.concat dir "noid.db" in
  write_sqlite noid (fun db ->
      die (Duck_db.create_table db "migration" [ "name" ]);
      die (Duck_db.create_table db "session" [ "id" ]));
  (match Store_wiring.probe noid with
   | Error e ->
       check "probe migration no id refused"
         (contains (Store_wiring.error_to_string e)
            "cannot read database:")
   | Ok _ -> check "probe migration no id refused" false);
  (* ---- integration: explicit-sqlite open of a foreign
     database reaches Database_not_empty with a bogus
     sqlite3 path -- the probe no longer spawns it.
     (Pre-phase-172 this failed cannot-execute.) ---- *)
  let foreign = Filename.concat dir "foreign.db" in
  write_sqlite foreign (fun db ->
      die (Duck_db.create_table db "someone_elses" [ "x" ]));
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  let opened =
    Store_wiring.open_store
      ~sqlite3:"/nonexistent/sqlite3-phase172" ~data_dir:dir
      foreign
  in
  Duck_backend.set_backend (Some Duck_backend.Duck);
  (* phase 175: no explicit-sqlite open remains; the
     foreign file is a legacy source only -- its foreign
     table imports nothing and the duck store opens *)
  (match opened with
   | Ok store ->
       Store_wiring.close store;
       check "foreign db opens as duck legacy source" true
   | Error e ->
       check
         ("foreign db opens as duck legacy source: "
          ^ Store_wiring.error_to_string e)
         false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

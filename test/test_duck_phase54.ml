(* Phase 54: native sqlite file writer
   (Sqlite_file.write_sqlite_file): duck snapshot ->
   real SQLite file, no sqlite3 subprocess.  Read back
   with the phase-30 native reader and re-imported into
   duck; byte-level header checks pin the format.
   Synthetic data only.  Expectations for the same
   shapes (divider-key descent, overflow chains,
   integrity) were additionally verified against Python
   sqlite3 on files this writer produced; see
   docs/DUCK-DB.md phase 54. *)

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

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let scan path name =
  let tables = die (Sqlite_file.read_tables path) in
  let ti =
    List.find (fun t -> t.Sqlite_file.ti_name = name) tables
  in
  die (Sqlite_file.scan_table path ti)

let () =
  let dir = temp_dir "duck54" in
  (* ---- basic shapes + cell edges ---- *)
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "kv" [ "k"; "v"; "n" ]);
  let int_edges =
    [ 0L; 1L; -1L; 127L; 128L; -129L; 32767L; 32768L;
      8388607L; 8388608L; 2147483647L; 2147483648L;
      140737488355327L; 140737488355328L; Int64.max_int;
      Int64.min_int ]
  in
  List.iteri
    (fun i n ->
      die
        (Duck_db.insert db "kv"
           [ Duck_db.Text ("k" ^ string_of_int i);
             Duck_db.Text "v"; Duck_db.Int n ]))
    int_edges;
  die
    (Duck_db.insert db "kv"
       [ Duck_db.Text "nulls"; Duck_db.Null; Duck_db.Null ]);
  die
    (Duck_db.insert db "kv"
       [ Duck_db.Text "utf8";
         Duck_db.Text "héllo 世界 🦆"; Duck_db.Int 2L ]);
  die
    (Duck_db.insert db "kv"
       [ Duck_db.Text "empty"; Duck_db.Text ""; Duck_db.Int 3L ]);
  die
    (Duck_db.insert db "kv"
       [ Duck_db.Text "nul"; Duck_db.Text "a\000b";
         Duck_db.Int 4L ]);
  die
    (Duck_db.insert db "kv"
       [ Duck_db.Text "blob"; Duck_db.Text "\000\255\254abc\000";
         Duck_db.Int 5L ]);
  die
    (Duck_db.insert db "kv"
       [ Duck_db.Text "floattext";
         Duck_db.Text "0.10000000000000001"; Duck_db.Int 6L ]);
  die (Duck_db.create_table db "empty_t" [ "a"; "b" ]);
  die
    (Duck_db.create_table db "weird \"name\" 表" [ "x y"; "z" ]);
  die
    (Duck_db.insert db "weird \"name\" 表"
       [ Duck_db.Text "q"; Duck_db.Int 9L ]);
  let path = Filename.concat dir "basic.db" in
  let report = die (Sqlite_file.write_sqlite_file db path) in
  check "report counts"
    (report.wr_tables = 3
     && report.wr_rows = List.length int_edges + 6 + 1
     && report.wr_blob_cells = 1 && report.wr_pages >= 4);
  let bytes = read_file path in
  check "header magic/page-size/encoding/size"
    (String.sub bytes 0 16 = "SQLite format 3\000"
     && Char.code bytes.[16] = 0x10 && Char.code bytes.[17] = 0
     && Char.code bytes.[56] = 0 && Char.code bytes.[59] = 1
     && String.length bytes = report.wr_pages * 4096);
  check "file mode 0600"
    ((Unix.stat path).Unix.st_perm land 0o777 = 0o600);
  let schema = die (Sqlite_file.read_schema path) in
  check "schema entries"
    (List.map (fun e -> e.Sqlite_file.se_name) schema
     = [ "kv"; "empty_t"; "weird \"name\" 表" ]
     && List.for_all
          (fun e ->
            e.Sqlite_file.se_type = "table"
            && e.Sqlite_file.se_rootpage > 1)
          schema);
  let rows = scan path "kv" in
  check "rowids sequential from 1"
    (List.mapi (fun i (r, _) -> r = Int64.of_int (i + 1)) rows
     |> List.for_all Fun.id);
  check "int edges round-trip"
    (List.map
       (fun (_, vs) -> match vs with [ _; _; Sqlite_file.Int n ] -> n | _ -> 42L)
       (List.filteri (fun i _ -> i < List.length int_edges) rows)
     = int_edges);
  let by_key k =
    List.find_map
      (fun (_, vs) ->
        match vs with
        | Sqlite_file.Text k' :: rest when k' = k -> Some rest
        | _ -> None)
      rows
  in
  check "null/utf8/empty/nul cells"
    (by_key "nulls" = Some [ Sqlite_file.Null; Sqlite_file.Null ]
     && by_key "utf8"
        = Some [ Sqlite_file.Text "héllo 世界 🦆"; Sqlite_file.Int 2L ]
     && by_key "empty"
        = Some [ Sqlite_file.Text ""; Sqlite_file.Int 3L ]
     && by_key "nul"
        = Some [ Sqlite_file.Text "a\000b"; Sqlite_file.Int 4L ]);
  check "invalid utf8 written as blob, float text stays text"
    (by_key "blob"
     = Some [ Sqlite_file.Blob "\000\255\254abc\000";
              Sqlite_file.Int 5L ]
     && by_key "floattext"
        = Some [ Sqlite_file.Text "0.10000000000000001";
                 Sqlite_file.Int 6L ]);
  check "empty table scans empty, quoted name scans"
    (scan path "empty_t" = []
     && scan path "weird \"name\" 表"
        = [ (1L, [ Sqlite_file.Text "q"; Sqlite_file.Int 9L ]) ]);
  let db2, irep = die (Sqlite_file.import_to_duck path) in
  check "re-import equals original kv"
    (die (Duck_db.select_all db2 "kv")
     = die (Duck_db.select_all db "kv")
     && irep.ir_skipped = [] && irep.ir_float_cells = 0);
  (* ---- interior btree: many small rows ---- *)
  let db3 = Duck_db.open_db () in
  die (Duck_db.create_table db3 "big" [ "id"; "body" ]);
  let n_big = 20000 in
  die
    (Duck_db.import_rows db3 "big"
       (List.init n_big (fun i ->
            [ Duck_db.Int (Int64.of_int i);
              Duck_db.Text ("body-" ^ string_of_int i) ])));
  let path3 = Filename.concat dir "big.db" in
  let rep3 = die (Sqlite_file.write_sqlite_file db3 path3) in
  let rows3 = scan path3 "big" in
  check "20000 rows interior btree scan order"
    (rep3.wr_rows = n_big && List.length rows3 = n_big
     && List.mapi
          (fun i (r, vs) ->
            r = Int64.of_int (i + 1)
            && vs
               = [ Sqlite_file.Int (Int64.of_int i);
                   Sqlite_file.Text ("body-" ^ string_of_int i) ])
          rows3
        |> List.for_all Fun.id);
  (* ---- overflow: boundary sweep + large payloads,
     one row per leaf forces a second interior level ---- *)
  let db4 = Duck_db.open_db () in
  die (Duck_db.create_table db4 "ov" [ "tag"; "data" ]);
  let payloads =
    List.init 21 (fun i -> 4040 + i)
    @ [ 4092; 4093; 8000; 100_000; 1_000_000 ]
    @ List.init 3000 (fun _ -> 3000)
  in
  die
    (Duck_db.import_rows db4 "ov"
       (List.mapi
          (fun i len ->
            [ Duck_db.Int (Int64.of_int i);
              Duck_db.Text (String.make len (Char.chr (33 + (i mod 90)))) ])
          payloads));
  let path4 = Filename.concat dir "ov.db" in
  let rep4 = die (Sqlite_file.write_sqlite_file db4 path4) in
  let rows4 = scan path4 "ov" in
  check "overflow boundary + 1MB + deep btree round-trip"
    (List.length rows4 = List.length payloads
     && List.for_all2
          (fun len (_, vs) ->
            match vs with
            | [ _; Sqlite_file.Text s ] -> String.length s = len
            | _ -> false)
          payloads rows4
     && rep4.wr_pages > 3000);
  (* ---- empty db ---- *)
  let path5 = Filename.concat dir "empty.db" in
  let rep5 =
    die (Sqlite_file.write_sqlite_file (Duck_db.open_db ()) path5)
  in
  check "empty db one page, no tables"
    (rep5.wr_pages = 1 && rep5.wr_tables = 0
     && die (Sqlite_file.read_tables path5) = []);
  (* ---- refusals: named, no file left ---- *)
  let refuse name make_db target =
    let p = Filename.concat dir target in
    (match Sqlite_file.write_sqlite_file (make_db ()) p with
     | Error _ -> check name (not (Sys.file_exists p))
     | Ok _ -> check name false)
  in
  check "existing target refused, untouched"
    (match Sqlite_file.write_sqlite_file db path with
     | Error _ -> read_file path = bytes
     | Ok _ -> false);
  let wal_path = Filename.concat dir "sidecar.db" in
  let oc = open_out_bin (wal_path ^ "-wal") in
  close_out oc;
  check "stale -wal sidecar refused"
    (match Sqlite_file.write_sqlite_file db wal_path with
     | Error _ -> not (Sys.file_exists wal_path)
     | Ok _ -> false);
  refuse "sqlite_ table refused"
    (fun () ->
      let d = Duck_db.open_db () in
      die (Duck_db.create_table d "sqlite_evil" [ "a" ]);
      d)
    "r1.db";
  refuse "zero-column table refused"
    (fun () ->
      let d = Duck_db.open_db () in
      die (Duck_db.create_table d "t" []);
      d)
    "r2.db";
  refuse "duplicate columns (case-insensitive) refused"
    (fun () ->
      let d = Duck_db.open_db () in
      die (Duck_db.create_table d "t" [ "a"; "A" ]);
      d)
    "r3.db";
  refuse "empty column name refused"
    (fun () ->
      let d = Duck_db.open_db () in
      die (Duck_db.create_table d "t" [ "" ]);
      d)
    "r4.db";
  refuse "NUL table name refused"
    (fun () ->
      let d = Duck_db.open_db () in
      die (Duck_db.create_table d "t\000x" [ "a" ]);
      d)
    "r5.db";
  Printf.printf "%d ok, %d fail\n" (!total - !failures) !failures;
  if !failures > 0 then exit 1

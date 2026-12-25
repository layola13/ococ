(* Phase 27: keyed cold update/delete overlay + batch journal.

   Against the real library:
     dune build -j 2 test/test_duck_phase27.exe
     _build/default/test/test_duck_phase27.exe
   Synthetic data only, isolated temp dirs.

   Covers: single + batch keyed update on a still-lazy table
   without materializing (overlay read-your-writes via
   lookup_by, key-cell change re-keying other indexes),
   batch validation atomicity (missing / duplicate /
   non-unique key, no declared index), journal append size,
   restart replay rebuilding the overlay cold, select_all
   folding the overlay, cold insert + update + delete of
   the inserted row, keyed delete tombstone + replay, torn
   batch frame dropping the whole batch, checksum-flipped
   batch frame rejected, live-table batch update, FK rules
   on keyed update/delete (parent-key change rejected while
   referenced, child FK to missing parent rejected, keyed
   parent delete cascades), and the phase-23 change feed
   recording a keyed update. *)

open Ocaml_opencode_lib

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n" name
  end

let is_error = function Error _ -> true | Ok _ -> false
let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let section_data db id =
  match die (Duck_db.lookup_by db "sections" "def_id" (Int id)) with
  | [ [ _; Duck_db.Text data ] ] -> Some data
  | _ -> None

let () =
  let dir = temp_dir "duck_phase27" in
  let path = Filename.concat dir "cold.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs" [ "def_id"; "hash" ]);
  die (Duck_db.create_table db "sections" [ "def_id"; "data" ]);
  die (Duck_db.create_table db "notes" [ "k"; "v" ]);
  die (Duck_db.create_table db "plain" [ "k"; "v" ]);
  die (Duck_db.create_index db "defs" "hash");
  die (Duck_db.create_index db "sections" "def_id");
  die (Duck_db.create_index db "notes" "k");
  for i = 0 to 4999 do
    die
      (Duck_db.insert db "defs"
         [ Duck_db.Int (Int64.of_int i);
           Text (Printf.sprintf "h%05d" i) ]);
    die
      (Duck_db.insert db "sections"
         [ Duck_db.Int (Int64.of_int i);
           Text (String.make (100 + (i mod 50)) 'x') ])
  done;
  die (Duck_db.insert db "notes" [ Text "dup"; Text "one" ]);
  die (Duck_db.insert db "notes" [ Text "dup"; Text "two" ]);
  die (Duck_db.insert db "plain" [ Text "a"; Text "1" ]);
  die (Duck_db.save db path);
  (* ---- single cold update ---- *)
  let db2 = die (Duck_db.load path) in
  check "load is lazy"
    (not (Duck_db.table_materialized db2 "sections"));
  let n =
    die
      (Duck_db.update_by_key db2 "sections" "def_id" (Int 42L)
         (function
           | [ id; _ ] -> [ id; Duck_db.Text "updated-42" ]
           | row -> row))
  in
  check "single keyed update matches one row" (n = 1);
  check "single keyed update does not materialize"
    (not (Duck_db.table_materialized db2 "sections")
     && Duck_db.table_overlay_count db2 "sections" = 1);
  check "read-your-writes via lookup_by"
    (section_data db2 42L = Some "updated-42");
  check "neighbour row untouched"
    (match section_data db2 43L with
     | Some data -> String.length data = 100 + (43 mod 50)
     | None -> false);
  check "row_count unchanged by update"
    (Duck_db.table_row_count db2 "sections" = 5000);
  (* key-cell change re-keys the index *)
  ignore
    (die
       (Duck_db.update_by_key db2 "defs" "hash" (Text "h00001")
          (function
            | [ id; _ ] -> [ id; Duck_db.Text "h99999" ]
            | row -> row)));
  check "key change: old key misses, new key hits, still cold"
    (die (Duck_db.lookup_by db2 "defs" "hash" (Text "h00001")) = []
     && die (Duck_db.lookup_by db2 "defs" "hash" (Text "h99999"))
        = [ [ Duck_db.Int 1L; Text "h99999" ] ]
     && not (Duck_db.table_materialized db2 "defs"));
  (* ---- batch cold update: one index build, one frame ---- *)
  let updates =
    List.init 100 (fun i ->
        let id = 100 + i in
        ( Duck_db.Int (Int64.of_int id),
          fun row ->
            match row with
            | [ k; Duck_db.Text data ] ->
                [ k; Duck_db.Text (data ^ "!") ]
            | row -> row ))
  in
  let size_before = (Unix.stat path).Unix.st_size in
  let n = die (Duck_db.update_many_by_key db2 "sections" "def_id" updates) in
  check "batch update matches 100 rows" (n = 100);
  check "batch update does not materialize"
    (not (Duck_db.table_materialized db2 "sections")
     && Duck_db.table_overlay_count db2 "sections" = 101);
  check "batch read-your-writes"
    (match (section_data db2 100L, section_data db2 199L) with
     | Some a, Some b ->
         String.length a = 101 && String.length b = 150
         && a.[100] = '!' && b.[149] = '!'
     | _ -> false);
  die (Duck_db.save db2 path);
  let size_after = (Unix.stat path).Unix.st_size in
  check "batch save appends journal only (not whole table)"
    (size_after > size_before && size_after - size_before < 65536);
  (* ---- restart: replay rebuilds overlay cold ---- *)
  let db3 = die (Duck_db.load path) in
  check "replay leaves tables unmaterialized"
    (not (Duck_db.table_materialized db3 "sections")
     && not (Duck_db.table_materialized db3 "defs")
     && Duck_db.table_overlay_count db3 "sections" = 101);
  check "replayed single + batch updates visible"
    (section_data db3 42L = Some "updated-42"
     && (match section_data db3 150L with
         | Some data -> data.[String.length data - 1] = '!'
         | None -> false)
     && die (Duck_db.lookup_by db3 "defs" "hash" (Text "h99999"))
        = [ [ Duck_db.Int 1L; Text "h99999" ] ]);
  (* ---- batch validation atomicity ---- *)
  let overlay_before = Duck_db.table_overlay_count db3 "sections" in
  check "batch with a missing key errors"
    (is_error
       (Duck_db.update_many_by_key db3 "sections" "def_id"
          [ (Int 200L, fun row -> row);
            (Int 999999L, fun row -> row) ]));
  check "rejected batch applied nothing"
    (Duck_db.table_overlay_count db3 "sections" = overlay_before
     && (match section_data db3 200L with
         | Some data -> data.[String.length data - 1] = 'x'
         | None -> false));
  check "duplicate keys in one batch rejected"
    (is_error
       (Duck_db.update_many_by_key db3 "sections" "def_id"
          [ (Int 200L, fun row -> row); (Int 200L, fun row -> row) ]));
  check "non-unique key rejected"
    (is_error
       (Duck_db.update_by_key db3 "notes" "k" (Text "dup")
          (fun row -> row)));
  check "keyed update without declared index errors honestly"
    (is_error
       (Duck_db.update_by_key db3 "plain" "k" (Text "a")
          (fun row -> row)));
  check "keyed update unknown table/column errors"
    (is_error
       (Duck_db.update_by_key db3 "nope" "k" (Text "a") (fun r -> r))
     && is_error
          (Duck_db.update_by_key db3 "sections" "nope" (Int 1L)
             (fun r -> r)));
  check "wrong-width replacement rejected, row intact"
    (is_error
       (Duck_db.update_by_key db3 "sections" "def_id" (Int 42L)
          (fun _ -> [ Duck_db.Int 42L ]))
     && section_data db3 42L = Some "updated-42");
  (* ---- cold insert, update it, delete it ---- *)
  die
    (Duck_db.insert db3 "sections"
       [ Int 5000L; Text "cold-inserted" ]);
  check "cold insert does not materialize"
    (not (Duck_db.table_materialized db3 "sections")
     && Duck_db.table_row_count db3 "sections" = 5001
     && section_data db3 5000L = Some "cold-inserted");
  ignore
    (die
       (Duck_db.update_by_key db3 "sections" "def_id" (Int 5000L)
          (function
            | [ id; _ ] -> [ id; Duck_db.Text "cold-updated" ]
            | row -> row)));
  check "keyed update of cold-inserted row"
    (section_data db3 5000L = Some "cold-updated"
     && not (Duck_db.table_materialized db3 "sections"));
  ignore (die (Duck_db.delete_by_key db3 "sections" "def_id" (Int 5000L)));
  check "keyed delete of cold-inserted row"
    (section_data db3 5000L = None
     && Duck_db.table_row_count db3 "sections" = 5000
     && not (Duck_db.table_materialized db3 "sections"));
  (* ---- keyed delete tombstone + replay ---- *)
  ignore (die (Duck_db.delete_by_key db3 "sections" "def_id" (Int 43L)));
  check "tombstone hides snapshot row, still cold"
    (section_data db3 43L = None
     && Duck_db.table_row_count db3 "sections" = 4999
     && not (Duck_db.table_materialized db3 "sections"));
  die (Duck_db.save db3 path);
  let db4 = die (Duck_db.load path) in
  check "tombstone + insert replay cold"
    (section_data db4 43L = None
     && section_data db4 5000L = None
     && Duck_db.table_row_count db4 "sections" = 4999
     && not (Duck_db.table_materialized db4 "sections"));
  (* select_all folds the overlay *)
  let all = die (Duck_db.select_all db4 "sections") in
  check "select_all folds overlay (count, values, order)"
    (List.length all = 4999
     && Duck_db.table_materialized db4 "sections"
     && Duck_db.table_overlay_count db4 "sections" = 0
     && List.nth all 42 = [ Duck_db.Int 42L; Text "updated-42" ]
     && List.nth all 43
        = [ Duck_db.Int 44L; Text (String.make 144 'x') ]);
  check "lookup still correct after fold"
    (section_data db4 42L = Some "updated-42"
     && section_data db4 43L = None);
  (* ---- torn batch frame drops the whole batch ---- *)
  let tpath = Filename.concat dir "torn.duck" in
  let bytes = read_file path in
  write_file tpath bytes;
  let tdb = die (Duck_db.load tpath) in
  let size0 = (Unix.stat tpath).Unix.st_size in
  ignore
    (die
       (Duck_db.update_many_by_key tdb "sections" "def_id"
          (List.init 10 (fun i ->
               ( Duck_db.Int (Int64.of_int (300 + i)),
                 fun row ->
                   match row with
                   | [ k; _ ] -> [ k; Duck_db.Text "torn-batch" ]
                   | row -> row )))));
  die (Duck_db.save tdb tpath);
  let size1 = (Unix.stat tpath).Unix.st_size in
  let full = read_file tpath in
  write_file tpath (String.sub full 0 (size0 + ((size1 - size0) / 2)));
  let tdb2 = die (Duck_db.load tpath) in
  check "torn batch frame: whole batch dropped, none applied"
    (section_data tdb2 300L <> Some "torn-batch"
     && section_data tdb2 309L <> Some "torn-batch"
     && not (Duck_db.table_materialized tdb2 "sections"));
  (* checksum-flipped complete batch frame: honest error *)
  let flipped = Bytes.of_string full in
  let last = Bytes.length flipped - 1 in
  Bytes.set flipped last
    (Char.chr (Char.code (Bytes.get flipped last) lxor 0xff));
  write_file tpath (Bytes.to_string flipped);
  check "checksum-flipped batch frame rejected at load"
    (is_error (Duck_db.load tpath));
  (* ---- live-table batch update ---- *)
  let ldb = Duck_db.open_db () in
  die (Duck_db.create_table ldb "t" [ "id"; "v" ]);
  die (Duck_db.create_index ldb "t" "id");
  for i = 0 to 9 do
    die
      (Duck_db.insert ldb "t"
         [ Int (Int64.of_int i); Text (string_of_int i) ])
  done;
  ignore
    (die
       (Duck_db.update_many_by_key ldb "t" "id"
          [ (Int 1L, fun _ -> [ Duck_db.Int 1L; Text "one" ]);
            (Int 2L, fun _ -> [ Duck_db.Int 2L; Text "two" ]) ]));
  check "live batch update + lookup"
    (die (Duck_db.lookup_by ldb "t" "id" (Int 1L))
     = [ [ Duck_db.Int 1L; Text "one" ] ]
     && List.nth (die (Duck_db.select_all ldb "t")) 2
        = [ Duck_db.Int 2L; Text "two" ]);
  (* ---- FK rules on keyed update/delete ---- *)
  let fpath = Filename.concat dir "fk.duck" in
  let fdb = Duck_db.open_db () in
  die (Duck_db.create_table fdb "project" [ "id" ]);
  die (Duck_db.create_table fdb "session_v2" [ "id"; "project_id" ]);
  die (Duck_db.create_index fdb "project" "id");
  die (Duck_db.create_index fdb "session_v2" "id");
  die (Duck_db.create_index fdb "session_v2" "project_id");
  die (Duck_db.insert fdb "project" [ Text "p1" ]);
  die (Duck_db.insert fdb "session_v2" [ Text "s1"; Text "p1" ]);
  die (Duck_db.save fdb fpath);
  let fdb2 = die (Duck_db.load fpath) in
  check "parent-key change rejected while referenced (cold)"
    (is_error
       (Duck_db.update_by_key fdb2 "project" "id" (Text "p1")
          (fun _ -> [ Duck_db.Text "p2" ]))
     && not (Duck_db.table_materialized fdb2 "project"));
  check "child FK to missing parent rejected, row intact"
    (is_error
       (Duck_db.update_by_key fdb2 "session_v2" "id" (Text "s1")
          (fun _ -> [ Duck_db.Text "s1"; Text "nope" ]))
     && die (Duck_db.lookup_by fdb2 "session_v2" "id" (Text "s1"))
        = [ [ Duck_db.Text "s1"; Text "p1" ] ]);
  ignore (die (Duck_db.delete_by_key fdb2 "project" "id" (Text "p1")));
  check "keyed parent delete cascades to child"
    (Duck_db.table_row_count fdb2 "project" = 0
     && Duck_db.table_row_count fdb2 "session_v2" = 0);
  (* ---- change feed records keyed update ---- *)
  let cpath = Filename.concat dir "feed.duck" in
  let cdb = Duck_db.open_db () in
  die (Duck_db.create_table cdb "project" [ "id" ]);
  die (Duck_db.create_table cdb "session_v2" [ "id"; "project_id" ]);
  die
    (Duck_db.create_table cdb "session_message"
       [ "id"; "session_id"; "type"; "seq"; "time_created";
         "time_updated"; "data" ]);
  die (Duck_db.create_index cdb "session_message" "id");
  die (Duck_db.insert cdb "project" [ Text "p1" ]);
  die (Duck_db.insert cdb "session_v2" [ Text "s1"; Text "p1" ]);
  die
    (Duck_db.insert cdb "session_message"
       [ Text "m1"; Text "s1"; Text "user"; Int 0L; Int 1L; Int 1L;
         Text "hello" ]);
  die (Duck_db.save cdb cpath);
  let cdb2 = die (Duck_db.load cpath) in
  let seq0 = Duck_db.change_seq cdb2 in
  ignore
    (die
       (Duck_db.update_by_key cdb2 "session_message" "id" (Text "m1")
          (function
            | [ id; sid; ty; seq; tc; tu; _ ] ->
                [ id; sid; ty; seq; tc; tu; Duck_db.Text "edited" ]
            | row -> row)));
  check "change feed records keyed update old/new"
    (Duck_db.change_seq cdb2 = seq0 + 1
     && (match Duck_db.changes_since cdb2 seq0 with
         | Ok [ change ] ->
             change.Duck_db.ch_table = "session_message"
             && (match (change.ch_old, change.ch_new) with
                 | Some old_row, Some new_row ->
                     List.nth old_row 6 = Duck_db.Text "hello"
                     && List.nth new_row 6 = Duck_db.Text "edited"
                 | _ -> false)
         | _ -> false)
     && not (Duck_db.table_materialized cdb2 "session_message"));
  (* ---- deps gate + lazy sqlite3 spawn (phase 27) ---- *)
  check "no required deps; sqlite3 not a dep (phase 170)"
    (Deps.required_deps = []
     && not
          (List.exists
             (fun (d : Deps.dep) -> d.name = "sqlite3")
             Deps.optional_deps)
     && fst (Deps.check ~path:(Some "/nonexistent") ()) = None);
  Duck_backend.set_backend (Some Duck_backend.Duck);
  let lpath = Filename.concat dir "lazy-spawn.db" in
  (match
     Sqlite_store.open_store ~sqlite3:"/nonexistent/sqlite3-xyz" lpath
   with
   | Error e ->
       check
         ("duck open without sqlite3 binary: "
          ^ Sqlite_store.error_to_string e)
         false
   | Ok store ->
       check "duck open spawns no sqlite3 child, creates no file"
         (not (Sys.file_exists lpath));
       check "first stray SQL use reports backend removed"
         (match Sqlite_store.exec store "SELECT 1;" with
          | Error e ->
              let msg = Sqlite_store.error_to_string e in
              String.length msg > 0
          | Ok _ -> false);
       Sqlite_store.close store);
  Duck_backend.set_backend (Some Duck_backend.Sqlite);
  (* phase 175: the Sqlite switch no longer selects a
     sqlite path, so this open is a duck open and needs
     no sqlite3 binary either *)
  check "sqlite switch open is duck, needs no sqlite3"
    (match
       Sqlite_store.open_store ~sqlite3:"/nonexistent/sqlite3-xyz"
         (Filename.concat dir "explicit.db")
     with
     | Error _ -> false
     | Ok store ->
         Sqlite_store.close store;
         true);
  Duck_backend.set_backend None;
  Printf.printf "%d/%d ok\n" (!total - !failures) !total;
  if !failures > 0 then exit 1

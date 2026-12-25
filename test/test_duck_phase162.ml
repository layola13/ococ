(* Phase 162: Duck_db backup -- the sqlite3 .backup /
   Online Backup analogue for .duck files, plus the
   backup-rotate periodic interface.  Before this phase
   there was no backup API in the ococ tree at all (the
   prototype lived only in the standalone CLI): a .duck
   file could be integrity-checked (phase 159),
   salvaged (phase 160) and dumped to text (phase 161),
   but there was no way to take an online consistent
   snapshot -- including unsaved in-memory state -- into
   a fresh independently-openable .duck file, nor to
   keep a rotating set of timestamped snapshots.
   backup_db / backup_file snapshot the current logical
   state (unsaved journal ops included) into the
   destination, overwriting any existing destination
   file (sqlite .backup semantics), without disturbing
   the source db's base file, journal or binding.
   backup_rotate writes a timestamped snapshot into a
   directory, keeps the newest keep_n of its own
   snapshots and deletes older ones; scheduling is
   external.  No format change (DUCKDB7).
   Synthetic data only. *)

open Ocaml_opencode_lib
module D = Duck_db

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

let die_c = function
  | Ok x -> x
  | Error e -> failwith e.D.message

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let file_bytes path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_bytes path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let integrity_ok path =
  match D.integrity_check_file path with
  | Ok r -> r.D.ir_ok && D.integrity_report_to_lines r = [ "ok" ]
  | Error _ -> false

(* alpha (quotes / control bytes / NULL / int64 extremes)
   + an empty table + an FK child declared before its
   parent; snapshot save, then a journal append save.
   Returns the loaded db with one further UNSAVED row. *)
let build path =
  let db = D.open_db () in
  die (D.create_table db "alpha" [ "id"; "body"; "note" ]);
  die (D.create_table db "empty_table" [ "a"; "b" ]);
  die (D.create_table db "session_v2" [ "id"; "project_id" ]);
  die (D.create_table db "project" [ "id" ]);
  die (D.create_index db "alpha" "id");
  die (D.create_index db "alpha" "body");
  die (D.insert db "project" [ D.Text "p1" ]);
  die
    (D.insert db "session_v2" [ D.Text "s1"; D.Text "p1" ]);
  List.iter
    (fun row -> die (D.insert db "alpha" row))
    [ [ D.Int 1L; D.Text "o'clock"; D.Null ];
      [ D.Int 3L;
        D.Text "\x00\x01\x1f\x7f\x80\xff";
        D.Text "ctrl" ];
      [ D.Int Int64.min_int;
        D.Text "min";
        D.Int Int64.max_int ];
      [ D.Int 0L; D.Text ""; D.Null ] ];
  die (D.save db path);
  let db = die (D.load path) in
  die
    (D.insert db "alpha"
       [ D.Int 4L; D.Text "journal-row"; D.Null ]);
  die (D.save db path);
  let db = die (D.load path) in
  (* unsaved: only in memory when the backup is taken *)
  die
    (D.insert db "alpha"
       [ D.Int 5L; D.Text "unsaved-row"; D.Null ]);
  db

let () =
  let dir = temp_dir "duck_phase162" in
  let path = Filename.concat dir "db.duck" in
  let db = build path in
  let source_bytes = file_bytes path in
  let dump_at_backup, _ = die_c (D.dump_db db) in
  (* online snapshot of the open db, unsaved row included *)
  let dst = Filename.concat dir "backup.duck" in
  let report = die_c (D.backup_db db dst) in
  check "backup report counts"
    (report.D.bk_tables = 4 && report.D.bk_rows = 8
    && report.D.bk_indexes = 2
    && report.D.bk_bytes = String.length (file_bytes dst)
    && report.D.bk_schema_version = 1);
  check "backup source file untouched"
    (file_bytes path = source_bytes);
  check "backup integrity ok" (integrity_ok dst);
  let bdb = die (D.load dst) in
  check "backup includes unsaved row"
    (List.mem
       [ D.Int 5L; D.Text "unsaved-row"; D.Null ]
       (die (D.select_all bdb "alpha"))
    && die (D.select_all bdb "alpha")
       = die (D.select_all db "alpha")
    && die (D.select_all bdb "session_v2")
       = [ [ D.Text "s1"; D.Text "p1" ] ]
    && die (D.select_all bdb "empty_table") = []);
  check "backup indexes preserved"
    (D.declared_indexes bdb = D.declared_indexes db);
  let dump_of_backup, _ = die_c (D.dump_file dst) in
  check "backup dump equals source dump at backup time"
    (dump_of_backup = dump_at_backup);
  (* the source db is not rebound to the backup: its
     journal still saves to the source path, and the
     backup does not gain later rows *)
  die
    (D.insert db "alpha"
       [ D.Int 6L; D.Text "after-backup"; D.Null ]);
  die (D.save db path);
  let reloaded = die (D.load path) in
  check "source save after backup lands on source"
    (List.mem
       [ D.Int 5L; D.Text "unsaved-row"; D.Null ]
       (die (D.select_all reloaded "alpha"))
    && List.mem
         [ D.Int 6L; D.Text "after-backup"; D.Null ]
         (die (D.select_all reloaded "alpha")));
  check "backup does not gain later rows"
    (not
       (List.mem
          [ D.Int 6L; D.Text "after-backup"; D.Null ]
          (die (D.select_all (die (D.load dst)) "alpha"))));
  (* backup_file: file state only, source untouched *)
  let dst2 = Filename.concat dir "backup2.duck" in
  let report2 = die_c (D.backup_file path dst2) in
  let path_bytes = file_bytes path in
  check "backup_file report counts"
    (report2.D.bk_tables = 4 && report2.D.bk_rows = 9
    && report2.D.bk_indexes = 2
    && file_bytes path = path_bytes
    && integrity_ok dst2);
  (* overwrite semantics: an existing destination (garbage
     or a valid other db) is replaced, sqlite .backup
     style; a failed backup leaves it in place *)
  write_bytes dst2 "garbage-not-a-duck........";
  let _ = die_c (D.backup_file path dst2) in
  check "backup overwrites garbage destination"
    (integrity_ok dst2
    && die (D.select_all (die (D.load dst2)) "project")
       = [ [ D.Text "p1" ] ]);
  write_bytes dst2 "sentinel";
  check "missing source is io error, destination kept"
    (match
       D.backup_file (Filename.concat dir "nope.duck") dst2
     with
     | Error e ->
         e.D.kind = D.Io_error && file_bytes dst2 = "sentinel"
     | Ok _ -> false);
  let corrupt = Filename.concat dir "corrupt.duck" in
  write_bytes corrupt "NOTADUCK........";
  check "corrupt source is corrupt error, destination kept"
    (match D.backup_file corrupt dst2 with
     | Error e ->
         e.D.kind = D.Corrupt_file
         && file_bytes dst2 = "sentinel"
         && file_bytes corrupt = "NOTADUCK........"
     | Ok _ -> false);
  let future = Filename.concat dir "future.duck" in
  write_bytes future "DUCKDB9\n........";
  check "future format source is unsupported, destination kept"
    (match D.backup_file future dst2 with
     | Error e ->
         e.D.kind = D.Unsupported_file
         && file_bytes dst2 = "sentinel"
     | Ok _ -> false);
  (* destination is the source itself: refused, untouched
     (direct, via symlink alias, and via the open db) *)
  check "backup onto itself refused"
    (match D.backup_file path path with
     | Error e ->
         e.D.kind = D.Other_error
         && file_bytes path = path_bytes
     | Ok _ -> false);
  let alias = Filename.concat dir "alias.duck" in
  Unix.symlink path alias;
  check "backup onto symlink alias of source refused"
    (match D.backup_file path alias with
     | Error e ->
         e.D.kind = D.Other_error
         && file_bytes path = path_bytes
     | Ok _ -> false);
  check "backup_db onto its own base refused"
    (match D.backup_db db path with
     | Error e ->
         e.D.kind = D.Other_error
         && file_bytes path = path_bytes
     | Ok _ -> false);
  (* unwritable destinations are classified io errors *)
  check "backup into missing directory is io error"
    (match
       D.backup_file path
         (Filename.concat
            (Filename.concat dir "no-such-dir") "b.duck")
     with
     | Error e -> e.D.kind = D.Io_error
     | Ok _ -> false);
  let dst_dir = Filename.concat dir "dst-dir" in
  Unix.mkdir dst_dir 0o700;
  check "backup onto a directory is io error, dir kept"
    (match D.backup_file path dst_dir with
     | Error e ->
         e.D.kind = D.Io_error && Sys.is_directory dst_dir
     | Ok _ -> false);
  (* empty db and zero-column / FK-orphan fidelity: the
     snapshot is a state copy, not a re-insert, so rows
     no insert path would accept today still back up *)
  let empty_dst = Filename.concat dir "empty.duck" in
  let ereport = die_c (D.backup_db (D.open_db ()) empty_dst) in
  check "empty db backup"
    (ereport.D.bk_tables = 0 && ereport.D.bk_rows = 0
    && integrity_ok empty_dst);
  let odb = D.open_db () in
  die (D.create_table odb "zero" []);
  die (D.insert odb "zero" []);
  die (D.create_table odb "session_v2" [ "id"; "project_id" ]);
  die (D.create_table odb "project" [ "id" ]);
  D.with_fk_suspended odb (fun () ->
      die
        (D.insert odb "session_v2"
           [ D.Text "orphan"; D.Text "ghost" ]));
  let odst = Filename.concat dir "orphan.duck" in
  let _ = die_c (D.backup_db odb odst) in
  let odb2 = die (D.load odst) in
  check "zero-column and fk orphan rows backed up"
    (integrity_ok odst
    && die (D.select_all odb2 "zero") = [ [] ]
    && die (D.select_all odb2 "session_v2")
       = [ [ D.Text "orphan"; D.Text "ghost" ] ]);
  (* scale: 2500 rows across segments + journal row *)
  let big = Filename.concat dir "big.duck" in
  let bdb0 = D.open_db () in
  die (D.create_table bdb0 "t" [ "id"; "body" ]);
  die (D.create_index bdb0 "t" "id");
  for i = 1 to 2500 do
    die
      (D.insert bdb0 "t"
         [ D.Int (Int64.of_int i);
           D.Text ("row-" ^ string_of_int i) ])
  done;
  die (D.save bdb0 big);
  let bdb1 = die (D.load big) in
  die (D.insert bdb1 "t" [ D.Int 2501L; D.Text "journal" ]);
  die (D.save bdb1 big);
  let big_dst = Filename.concat dir "big-backup.duck" in
  let breport = die_c (D.backup_file big big_dst) in
  check "2500-row backup"
    (breport.D.bk_rows = 2501 && integrity_ok big_dst
    && List.length
         (die (D.select_all (die (D.load big_dst)) "t"))
       = 2501);
  (* backup-rotate: timestamped snapshots, keep newest n,
     delete older own snapshots only *)
  let rsrc = Filename.concat dir "rotate-src.duck" in
  let set_value v =
    let rdb = D.open_db () in
    die (D.create_table rdb "kv2" [ "k"; "v" ]);
    die (D.insert rdb "kv2" [ D.Text "k"; D.Int v ]);
    die (D.save rdb rsrc)
  in
  let rdir = Filename.concat dir "backups" in
  set_value 1L;
  let r1 = die_c (D.backup_rotate rsrc rdir 2) in
  check "rotate creates dir and first snapshot"
    (Sys.is_directory rdir && Sys.file_exists r1.D.br_path
    && r1.D.br_deleted = [] && r1.D.br_rows = 1
    && r1.D.br_bytes
       = String.length (file_bytes r1.D.br_path)
    && integrity_ok r1.D.br_path);
  (* foreign files in the directory are never counted
     or deleted *)
  write_bytes (Filename.concat rdir "rotate-src-foreign.duck")
    "foreign";
  write_bytes (Filename.concat rdir "notes.txt") "notes";
  set_value 2L;
  let r2 = die_c (D.backup_rotate rsrc rdir 2) in
  set_value 3L;
  let r3 = die_c (D.backup_rotate rsrc rdir 2) in
  set_value 4L;
  let r4 = die_c (D.backup_rotate rsrc rdir 2) in
  let own =
    Sys.readdir rdir |> Array.to_list
    |> List.filter (fun name ->
           String.length name > 11
           && String.sub name 0 11 = "rotate-src-"
           && Filename.check_suffix name ".duck"
           && name <> "rotate-src-foreign.duck")
    |> List.sort String.compare
  in
  check "rotate keeps newest two, deletes older"
    (List.length own = 2
    && r2.D.br_deleted = []
    && r3.D.br_deleted = [ Filename.basename r1.D.br_path ]
    && r4.D.br_deleted = [ Filename.basename r2.D.br_path ]
    && own
       = List.sort String.compare
           [ Filename.basename r3.D.br_path;
             Filename.basename r4.D.br_path ]);
  let value_of p =
    match die (D.select_all (die (D.load p)) "kv2") with
    | [ [ D.Text "k"; D.Int v ] ] -> v
    | _ -> -1L
  in
  check "rotate survivors hold the newest states"
    (value_of r3.D.br_path = 3L && value_of r4.D.br_path = 4L);
  check "rotate leaves foreign files alone"
    (file_bytes (Filename.concat rdir "rotate-src-foreign.duck")
     = "foreign"
    && file_bytes (Filename.concat rdir "notes.txt") = "notes");
  check "rotate snapshot names are timestamped"
    (let name = Filename.basename r4.D.br_path in
     String.length name = 11 + 8 + 1 + 6 + 1 + 3 + 5
     && String.sub name 11 8
        |> String.for_all (fun c -> c >= '0' && c <= '9'));
  check "rotate keep_n below one refused, nothing deleted"
    (match D.backup_rotate rsrc rdir 0 with
     | Error e ->
         e.D.kind = D.Other_error
         && Sys.file_exists r3.D.br_path
         && Sys.file_exists r4.D.br_path
     | Ok _ -> false);
  check "rotate corrupt source keeps existing backups"
    (match D.backup_rotate corrupt rdir 1 with
     | Error e ->
         e.D.kind = D.Corrupt_file
         && Sys.file_exists r3.D.br_path
         && Sys.file_exists r4.D.br_path
     | Ok _ -> false);
  let not_a_dir = Filename.concat dir "not-a-dir" in
  write_bytes not_a_dir "x";
  check "rotate into a file path is io error"
    (match D.backup_rotate rsrc not_a_dir 1 with
     | Error e -> e.D.kind = D.Io_error
     | Ok _ -> false);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

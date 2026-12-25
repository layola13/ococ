(* Phase 163: Duck_db vacuum / checkpoint -- the sqlite
   VACUUM and PRAGMA wal_checkpoint analogues.  Before
   this phase the journal could be folded into a snapshot
   only as a side effect of save/compact, with no report
   of reclaimed space and no checkpoint-mode semantics
   for the independent CLI/daemon to expose: a caller
   could not ask "how much did that reclaim", nor run a
   passive checkpoint that folds only when compaction is
   already due, nor distinguish full/restart/truncate.
   vacuum_db / vacuum_file force the snapshot rewrite
   (journal folded, dead space reclaimed) and report
   before/after bytes; checkpoint_db / checkpoint_file
   map sqlite's four wal_checkpoint modes onto the
   append journal.  Data is byte-identical logically
   (dump equality), integrity ok afterwards.
   No format change (DUCKDB7).  Synthetic data only. *)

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

let file_size path = (Unix.stat path).Unix.st_size
let file_ino path = (Unix.stat path).Unix.st_ino

let integrity_ok path =
  match D.integrity_check_file path with
  | Ok r -> r.D.ir_ok && D.integrity_report_to_lines r = [ "ok" ]
  | Error _ -> false

let journal_frames path =
  match D.integrity_check_file path with
  | Ok r -> r.D.ir_journal_frames
  | Error _ -> -1

(* 400 rows snapshot, then journal appends: delete half,
   update survivors, add rows -- journal frames plus dead
   snapshot space for vacuum to reclaim. *)
let build path =
  let db = D.open_db () in
  die (D.create_table db "alpha" [ "id"; "body" ]);
  die (D.create_table db "beta" [ "k"; "v" ]);
  die (D.create_index db "alpha" "id");
  for i = 1 to 400 do
    die
      (D.insert db "alpha"
         [ D.Int (Int64.of_int i);
           D.Text
             ("row-body-" ^ string_of_int i
            ^ "-padding-padding-padding") ])
  done;
  die (D.insert db "beta" [ D.Text "k1"; D.Text "o'clock" ]);
  die (D.save db path);
  let db = die (D.load path) in
  ignore
    (die
       (D.delete_where db "alpha" (fun row ->
         match row with
          | D.Int i :: _ -> Int64.rem i 2L = 0L
          | _ -> false)));
  die (D.save db path);
  let db = die (D.load path) in
  for i = 401 to 450 do
    die
      (D.insert db "alpha"
         [ D.Int (Int64.of_int i); D.Text "journal-row" ])
  done;
  die (D.save db path);
  die (D.load path)

let () =
  let dir = temp_dir "duck_phase163" in
  let path = Filename.concat dir "db.duck" in
  let db = build path in
  let dump_before, _ = die_c (D.dump_db db) in
  let size_before = file_size path in
  check "fixture has journal frames" (journal_frames path >= 2);
  (* vacuum_db: fold journal, reclaim, report *)
  let report = die_c (D.vacuum_db db path) in
  check "vacuum report bytes"
    (report.D.vc_bytes_before = size_before
    && report.D.vc_bytes_after = file_size path
    && report.D.vc_reclaimed_bytes
       = report.D.vc_bytes_before - report.D.vc_bytes_after);
  check "vacuum reclaims space"
    (report.D.vc_bytes_after < report.D.vc_bytes_before
    && report.D.vc_reclaimed_bytes > 0);
  check "vacuum report counts"
    (report.D.vc_tables = 2 && report.D.vc_rows = 251
    && report.D.vc_indexes = 1
    && report.D.vc_journal_frames_before >= 2
    && report.D.vc_journal_bytes_before > 0);
  check "vacuum leaves no journal" (journal_frames path = 0);
  check "vacuum integrity ok" (integrity_ok path);
  let dump_after, _ = die_c (D.dump_file path) in
  check "vacuum data unchanged" (dump_after = dump_before);
  (* vacuum is idempotent-ish: second run reclaims ~0 *)
  let db2 = die (D.load path) in
  let report2 = die_c (D.vacuum_db db2 path) in
  check "second vacuum reclaims nothing material"
    (report2.D.vc_journal_frames_before = 0
    && report2.D.vc_reclaimed_bytes >= 0
    && report2.D.vc_bytes_after <= report2.D.vc_bytes_before
    && integrity_ok path);
  (* unsaved state is included, like backup *)
  die
    (D.insert db2 "beta" [ D.Text "unsaved"; D.Null ]);
  let report3 = die_c (D.vacuum_db db2 path) in
  check "vacuum includes unsaved row"
    (report3.D.vc_rows = 252
    && List.mem
         [ D.Text "unsaved"; D.Null ]
         (die (D.select_all (die (D.load path)) "beta")));
  (* vacuum_file on a journalled file *)
  let path2 = Filename.concat dir "db2.duck" in
  let _ = build path2 in
  let dump2_before, _ = die_c (D.dump_file path2) in
  let freport = die_c (D.vacuum_file path2) in
  check "vacuum_file folds and reclaims"
    (freport.D.vc_bytes_after < freport.D.vc_bytes_before
    && journal_frames path2 = 0 && integrity_ok path2);
  let dump2_after, _ = die_c (D.dump_file path2) in
  check "vacuum_file data unchanged" (dump2_after = dump2_before);
  (* checkpoint modes on a journalled file *)
  let path3 = Filename.concat dir "db3.duck" in
  let db3 = build path3 in
  let bytes3 = file_bytes path3 in
  (* passive under thresholds: no-op, file untouched *)
  let passive = die_c (D.checkpoint_db db3 path3 D.Passive) in
  check "passive checkpoint under threshold is no-op"
    (passive.D.cp_mode = D.Passive
    && passive.D.cp_checkpointed_frames = 0
    && passive.D.cp_busy = 0
    && passive.D.cp_bytes_after = passive.D.cp_bytes_before
    && file_bytes path3 = bytes3
    && journal_frames path3 >= 2);
  check "checkpoint sqlite row shape"
    (D.checkpoint_report_to_row passive
     = (0, passive.D.cp_journal_frames_before, 0));
  (* passive folds once compaction is due *)
  die
    (D.set_journal_compaction db3 ~max_frames:1
       ~max_bytes:100000000);
  let passive2 = die_c (D.checkpoint_db db3 path3 D.Passive) in
  check "passive checkpoint folds when due"
    (passive2.D.cp_checkpointed_frames >= 2
    && passive2.D.cp_journal_frames_after = 0
    && journal_frames path3 = 0 && integrity_ok path3);
  (* full folds pending journal; clean full is no-op *)
  let path4 = Filename.concat dir "db4.duck" in
  let db4 = build path4 in
  let dump4, _ = die_c (D.dump_db db4) in
  let full = die_c (D.checkpoint_db db4 path4 D.Full) in
  check "full checkpoint folds journal"
    (full.D.cp_checkpointed_frames >= 2
    && full.D.cp_journal_frames_after = 0
    && full.D.cp_bytes_after < full.D.cp_bytes_before
    && journal_frames path4 = 0 && integrity_ok path4);
  let dump4_after, _ = die_c (D.dump_file path4) in
  check "full checkpoint data unchanged" (dump4_after = dump4);
  let db4b = die (D.load path4) in
  let bytes4 = file_bytes path4 in
  let full2 = die_c (D.checkpoint_db db4b path4 D.Full) in
  check "full checkpoint on clean file is no-op"
    (full2.D.cp_checkpointed_frames = 0
    && file_bytes path4 = bytes4);
  (* restart/truncate force a fresh snapshot even clean *)
  let ino4 = file_ino path4 in
  let restart =
    die_c (D.checkpoint_db db4b path4 D.Restart)
  in
  check "restart checkpoint rewrites clean file"
    (restart.D.cp_journal_frames_after = 0
    && file_ino path4 <> ino4 && integrity_ok path4);
  let db4c = die (D.load path4) in
  let ino4b = file_ino path4 in
  let truncate =
    die_c (D.checkpoint_db db4c path4 D.Truncate)
  in
  check "truncate checkpoint rewrites and truncates"
    (truncate.D.cp_bytes_after = file_size path4
    && truncate.D.cp_bytes_after <= truncate.D.cp_bytes_before
    && file_ino path4 <> ino4b && integrity_ok path4);
  (* checkpoint_file + mode name mapping (CLI surface) *)
  let path5 = Filename.concat dir "db5.duck" in
  let _ = build path5 in
  let cfile = die_c (D.checkpoint_file path5 D.Full) in
  check "checkpoint_file folds journal"
    (cfile.D.cp_checkpointed_frames >= 2
    && journal_frames path5 = 0 && integrity_ok path5);
  check "checkpoint mode names round-trip"
    (List.for_all
       (fun mode ->
         D.checkpoint_mode_of_string
           (D.checkpoint_mode_to_string mode)
         = Ok mode)
       [ D.Passive; D.Full; D.Restart; D.Truncate ]
    && D.checkpoint_mode_of_string "TRUNCATE" = Ok D.Truncate
    && D.checkpoint_mode_of_string "wal" = Ok D.Passive);
  check "unknown checkpoint mode refused"
    (match D.checkpoint_mode_of_string "bogus" with
     | Error e -> e.D.kind = D.Other_error
     | Ok _ -> false);
  (* torn tail: vacuum drops it, clean prefix survives *)
  let path6 = Filename.concat dir "db6.duck" in
  let _ = build path6 in
  let dump6, _ = die_c (D.dump_file path6) in
  let oc =
    Unix.openfile path6 [ Unix.O_WRONLY; Unix.O_APPEND ] 0
  in
  ignore
    (Unix.write oc (Bytes.of_string "\x00\x00\x00\x40abc") 0 7);
  Unix.close oc;
  let treport = die_c (D.vacuum_file path6) in
  let dump6_after, _ = die_c (D.dump_file path6) in
  check "vacuum drops torn tail, data unchanged"
    (treport.D.vc_rows = 251 && integrity_ok path6
    && dump6_after = dump6);
  (* error classification: missing / corrupt / future,
     file untouched *)
  check "vacuum missing file is io error"
    (match D.vacuum_file (Filename.concat dir "nope.duck") with
     | Error e -> e.D.kind = D.Io_error
     | Ok _ -> false);
  let corrupt = Filename.concat dir "corrupt.duck" in
  write_bytes corrupt "NOTADUCK........";
  check "vacuum corrupt file refused untouched"
    (match D.vacuum_file corrupt with
     | Error e ->
         e.D.kind = D.Corrupt_file
         && file_bytes corrupt = "NOTADUCK........"
     | Ok _ -> false);
  check "checkpoint corrupt file refused untouched"
    (match D.checkpoint_file corrupt D.Full with
     | Error e ->
         e.D.kind = D.Corrupt_file
         && file_bytes corrupt = "NOTADUCK........"
     | Ok _ -> false);
  let future = Filename.concat dir "future.duck" in
  write_bytes future "DUCKDB9\n........";
  check "vacuum future format unsupported untouched"
    (match D.vacuum_file future with
     | Error e ->
         e.D.kind = D.Unsupported_file
         && file_bytes future = "DUCKDB9\n........"
     | Ok _ -> false);
  (* empty db vacuum *)
  let empty_path = Filename.concat dir "empty.duck" in
  let ereport =
    die_c (D.vacuum_db (D.open_db ()) empty_path)
  in
  check "empty db vacuum"
    (ereport.D.vc_tables = 0 && ereport.D.vc_rows = 0
    && ereport.D.vc_bytes_before = 0
    && integrity_ok empty_path);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

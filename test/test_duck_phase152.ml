(* Phase 152: incremental compaction seventeenth
   substep -- journal batch replay streamed, never
   materialized whole.  Phase 150 streamed the journal
   append every ordinary save takes, and phase 151
   streamed the old-frame verification a preserving
   compaction does, but loading a file whose journal
   tail holds batch ('A') frames still read each batch
   frame whole three times over: the raw frame string,
   the payload copy [read_frame_at] cuts out of it,
   and one [String.sub] copy per sub-op in
   [apply_op] -- for a payload bounded only by the
   16 MiB journal cap, on every restart that replays
   an un-compacted journal.  A batch frame is now
   verified streamed through a bounded 16 KiB buffer
   first (so a corrupt batch still applies nothing
   and fails with the same journal-offset message),
   then replayed one sub-op at a time read straight
   from the file; the sub-op strings are the rows
   being applied anyway.  Single-op frames (including
   a keyed 'B'/'E' batch) streamed since phase 156,
   and [load_journal_streamed_bytes] reports every
   journal payload this load replayed streamed.
   No format change (DUCKDB7).  Synthetic data only;
   never touches a real opencode.db. *)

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

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let file_size path = (Unix.stat path).Unix.st_size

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

let body tag i len =
  let s = Printf.sprintf "%s-%06d-" tag i in
  s ^ String.make (max 0 (len - String.length s)) 'x'

let row i len = [ D.Int (Int64.of_int i); D.Text (body "t" i len) ]

let lookup_ok db table i len =
  match die (D.lookup_by db table "id" (D.Int (Int64.of_int i))) with
  | [ [ D.Int j; D.Text s ] ] ->
      j = Int64.of_int i && s = body table i len
  | _ -> false

let streamed db = D.load_journal_streamed_bytes db

let no_compact db =
  die
    (D.set_journal_compaction db ~max_frames:1_000_000
       ~max_bytes:(1024 * 1024 * 1024))

let () =
  let dir = temp_dir "duck_phase152" in
  let path = Filename.concat dir "replay.duck" in
  (* snapshot: 10 rows; a snapshot-only load replays
     no journal and streams nothing *)
  let db0 = D.open_db () in
  no_compact db0;
  die (D.create_table db0 "t" [ "id"; "v" ]);
  die (D.create_index db0 "t" "id");
  for i = 0 to 9 do die (D.insert db0 "t" (row i 100)) done;
  die (D.save db0 path);
  let db_snap = die (D.load path) in
  check "snapshot-only load streams no journal batch"
    (streamed db_snap = 0
     && List.length (die (D.select_all db_snap "t")) = 10);
  (* one save appending a 2000-row batch frame, then
     a cold load replays it streamed *)
  for i = 10 to 2009 do die (D.insert db0 "t" (row i 1000)) done;
  let size_before = file_size path in
  die (D.save db0 path);
  let batch1 = file_size path - size_before - 12 in
  Printf.printf "batch1 payload %d bytes\n%!" batch1;
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  let db = die (D.load path) in
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf "batch replay load allocated %.0f bytes\n%!"
    alloc_delta;
  check "batch replay streams the exact payload"
    (streamed db = batch1 && batch1 > 2_000_000);
  (* Phase 254: replay also retains the grouped
     overlay index built incrementally (~0.3MB at
     2000 rows), so the bound is 6.6MB -- still far
     under the old multi-copy replay. *)
  check "batch replay allocates far under the old copies"
    (alloc_delta < 6_600_000.0);
  check "batch replay rows intact"
    (List.length (die (D.select_all db "t")) = 2010
     && lookup_ok db "t" 0 100 && lookup_ok db "t" 10 1000
     && lookup_ok db "t" 2009 1000);
  check "batch replay journal accounting unchanged"
    (fst (D.journal_stats db) = 2000
     && snd (D.journal_stats db) = batch1 + 12);
  (* a second batch frame: the streamed count sums
     both batch payloads *)
  no_compact db;
  for i = 2010 to 2509 do die (D.insert db "t" (row i 200)) done;
  let size_before = file_size path in
  die (D.save db path);
  let batch2 = file_size path - size_before - 12 in
  let db = die (D.load path) in
  check "two batch frames stream cumulatively"
    (streamed db = batch1 + batch2
     && List.length (die (D.select_all db "t")) = 2510
     && lookup_ok db "t" 2509 200);
  (* a single-op frame is not a batch: streamed since
     phase 156 and counted with the batches *)
  no_compact db;
  die (D.insert db "t" (row 2510 200));
  let size_before = file_size path in
  die (D.save db path);
  let single1 = file_size path - size_before - 12 in
  let db = die (D.load path) in
  check "single-op frame replay counted since phase 156"
    (single1 > 0 && streamed db = batch1 + batch2 + single1
     && lookup_ok db "t" 2510 200);
  (* delete+insert batch *)
  no_compact db;
  ignore
    (die
       (D.delete_where db "t" (function
          | D.Int 2510L :: _ -> true
          | _ -> false)));
  die (D.insert db "t" (row 2511 300));
  let size_before = file_size path in
  die (D.save db path);
  let batch3 = file_size path - size_before - 12 in
  let db = die (D.load path) in
  check "delete+insert batch streams and replays"
    (batch3 > 0 && streamed db = batch1 + batch2 + single1 + batch3
     && lookup_ok db "t" 2511 300
     && die (D.lookup_by db "t" "id" (D.Int 2510L)) = []);
  (* create table + index + insert in one batch *)
  no_compact db;
  die (D.create_table db "u" [ "id"; "v" ]);
  die (D.create_index db "u" "id");
  die
    (D.insert db "u"
       [ D.Int 1L; D.Text (body "u" 1 500) ]);
  let size_before = file_size path in
  die (D.save db path);
  let batch4 = file_size path - size_before - 12 in
  let db = die (D.load path) in
  check "create/index/insert batch streams and replays"
    (batch4 > 0
     && streamed db = batch1 + batch2 + single1 + batch3 + batch4
     && lookup_ok db "u" 1 500);
  (* keyed batch via sync_rows (modifications only):
     one 'B' frame, streamed since phase 156 *)
  let kpath = Filename.concat dir "keyed.duck" in
  let kdb = D.open_db () in
  no_compact kdb;
  die (D.create_table kdb "t" [ "id"; "v" ]);
  die (D.create_index kdb "t" "id");
  for i = 0 to 99 do die (D.insert kdb "t" (row i 200)) done;
  die (D.save kdb kpath);
  let candidates =
    List.init 100 (fun i ->
        if i = 42 then row i 777 else row i 200)
  in
  let _change = die (D.sync_rows kdb "t" "id" candidates) in
  let size_before = file_size kpath in
  die (D.save kdb kpath);
  let kframe = file_size kpath - size_before - 12 in
  let kdb2 = die (D.load kpath) in
  check "keyed batch frame streamed since phase 156, data intact"
    (kframe > 0 && streamed kdb2 = kframe
     && lookup_ok kdb2 "t" 42 777
     && lookup_ok kdb2 "t" 43 200);
  (* torn tail after a batch: the batch streams, the
     torn bytes drop as before, the next save
     truncates them *)
  let oc =
    Unix.openfile path [ Unix.O_WRONLY; Unix.O_APPEND ] 0o600
  in
  ignore (Unix.write_substring oc "\000\000\003\232abc" 0 7);
  Unix.close oc;
  let db = die (D.load path) in
  check "torn tail drops after streamed batch replay"
    (streamed db = batch1 + batch2 + single1 + batch3 + batch4
     && D.incomplete_tail_dropped_bytes db = 7
     && lookup_ok db "t" 2511 300);
  no_compact db;
  die (D.insert db "t" (row 2512 200));
  let size_before = file_size path in
  die (D.save db path);
  (* the save truncates the 7 torn bytes first *)
  let single2 = file_size path - size_before - 12 + 7 in
  let db = die (D.load path) in
  check "save after torn tail reloads intact"
    (lookup_ok db "t" 2512 200 && single2 > 0
     && streamed db
        = batch1 + batch2 + single1 + batch3 + batch4 + single2);
  (* corrupt one byte inside the first batch frame:
     streamed verification fails before any sub-op
     applies, same journal-offset message, file
     untouched *)
  let data = Bytes.of_string (file_bytes path) in
  let needle = body "t" 1000 1000 in
  let at =
    let rec find i =
      if i + String.length needle > Bytes.length data then -1
      else if
        Bytes.sub_string data i (String.length needle) = needle
      then i
      else find (i + 1)
    in
    find 0
  in
  check "corrupt fixture locates a batch body" (at > 0);
  Bytes.set data (at + 100)
    (Char.chr (Char.code (Bytes.get data (at + 100)) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data);
  let size_before = file_size path in
  (match D.load path with
   | Error msg ->
       Printf.printf "corrupt batch load error: %s\n%!" msg;
       check "corrupt batch fails streamed verify"
         (let needle = "frame checksum mismatch at journal offset" in
          let rec contains i =
            i + String.length needle <= String.length msg
            && (String.sub msg i (String.length needle) = needle
                || contains (i + 1))
          in
          contains 0)
   | Ok _ -> check "corrupt batch fails streamed verify" false);
  check "failed load leaves the file untouched"
    (file_size path = size_before);
  (* empty db: no journal, nothing streamed *)
  let epath = Filename.concat dir "empty.duck" in
  let edb = D.open_db () in
  die (D.save edb epath);
  let edb2 = die (D.load epath) in
  check "empty db load streams no journal batch"
    (streamed edb2 = 0);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

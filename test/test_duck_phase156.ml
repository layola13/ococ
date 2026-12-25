(* Phase 156: incremental compaction twenty-first
   substep -- journal single-op replay streamed, never
   materialized whole.  Phase 152 streamed journal
   batch ('A') replay, but a bare single-op frame --
   an insert of one large cell, a replace, or a keyed
   'B'/'E' batch carrying many rows in one op -- still
   read whole twice over on load: the raw frame string
   and the payload copy [read_frame_at] cuts out of
   it, for a payload bounded only by the 16 MiB
   journal cap, on every restart that replays an
   un-compacted journal.  A single-op frame on a
   lane64 format is now verified streamed through a
   bounded 16 KiB buffer first (a corrupt frame still
   applies nothing and fails with the same
   journal-offset message), then decoded and applied
   straight from the file, checks, check order and
   messages mirroring [apply_single_op]; the cell
   strings are the rows being applied anyway.
   [load_journal_streamed_bytes] now reports every
   journal payload this load replayed streamed, batch
   and single-op alike.  The MD5-trailer format keeps
   the whole-frame read.  No format change (DUCKDB7).
   Synthetic data only; never touches a real
   opencode.db. *)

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

(* append exactly the pending ops of [db] and return the
   appended frame payload length (frame = 4-byte length
   + payload + 8-byte lane64 trailer) *)
let append_frame db path =
  let size_before = file_size path in
  die (D.save db path);
  file_size path - size_before - 12

let () =
  let dir = temp_dir "duck_phase156" in
  let path = Filename.concat dir "single.duck" in
  (* snapshot: 10 rows; a snapshot-only load replays no
     journal and streams nothing *)
  let db0 = D.open_db () in
  no_compact db0;
  die (D.create_table db0 "t" [ "id"; "v" ]);
  die (D.create_index db0 "t" "id");
  for i = 0 to 9 do die (D.insert db0 "t" (row i 100)) done;
  die (D.save db0 path);
  let db_snap = die (D.load path) in
  check "snapshot-only load streams no journal"
    (streamed db_snap = 0
     && List.length (die (D.select_all db_snap "t")) = 10);
  (* one save appending a single insert of a 2 MB cell:
     a bare 'I' frame, replayed streamed on cold load *)
  die (D.insert db0 "t" (row 100 2_000_000));
  let frame1 = append_frame db0 path in
  Printf.printf "single insert payload %d bytes\n%!" frame1;
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  let db = die (D.load path) in
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf "single replay load allocated %.0f bytes\n%!"
    alloc_delta;
  check "single insert streams the exact payload"
    (streamed db = frame1 && frame1 > 2_000_000);
  check "single replay allocates far under the old copies"
    (alloc_delta < 4_000_000.0);
  check "single replay row intact"
    (lookup_ok db "t" 100 2_000_000 && lookup_ok db "t" 0 100);
  check "single replay journal accounting unchanged"
    (fst (D.journal_stats db) = 1
     && snd (D.journal_stats db) = frame1 + 12);
  (* a second single insert: the streamed count sums
     both payloads *)
  no_compact db;
  die (D.insert db "t" (row 101 200));
  let frame2 = append_frame db path in
  let db = die (D.load path) in
  check "two single frames stream cumulatively"
    (frame2 > 0 && streamed db = frame1 + frame2
     && lookup_ok db "t" 101 200);
  let expect = ref (frame1 + frame2) in
  (* create table alone: a bare 'C' frame *)
  no_compact db;
  die (D.create_table db "u" [ "id"; "v" ]);
  let frame = append_frame db path in
  expect := !expect + frame;
  let db = die (D.load path) in
  check "create table frame streams and replays"
    (frame > 0 && streamed db = !expect
     && die (D.select_all db "u") = []);
  (* create index alone: a bare 'K' frame *)
  no_compact db;
  die (D.create_index db "u" "id");
  let frame = append_frame db path in
  expect := !expect + frame;
  let db = die (D.load path) in
  check "create index frame streams and replays"
    (frame > 0 && streamed db = !expect
     && List.mem ("u", "id") (D.declared_indexes db));
  (* replace alone: a bare 'R' frame *)
  no_compact db;
  ignore
    (die
       (D.update_by_key db "t" "id" (D.Int 1L) (fun _ ->
            row 1 555)));
  let frame = append_frame db path in
  expect := !expect + frame;
  let db = die (D.load path) in
  check "replace frame streams and replays"
    (frame > 0 && streamed db = !expect
     && lookup_ok db "t" 1 555);
  (* delete alone: a bare 'D' frame *)
  no_compact db;
  ignore
    (die
       (D.delete_where db "t" (function
          | D.Int 101L :: _ -> true
          | _ -> false)));
  let frame = append_frame db path in
  expect := !expect + frame;
  let db = die (D.load path) in
  check "delete frame streams and replays"
    (frame > 0 && streamed db = !expect
     && die (D.lookup_by db "t" "id" (D.Int 101L)) = []
     && lookup_ok db "t" 100 2_000_000);
  (* keyed batch via sync_rows (every row modified):
     one bare 'B' frame carrying 500 rows *)
  let kpath = Filename.concat dir "keyed.duck" in
  let kdb = D.open_db () in
  no_compact kdb;
  die (D.create_table kdb "t" [ "id"; "v" ]);
  die (D.create_index kdb "t" "id");
  for i = 0 to 499 do die (D.insert kdb "t" (row i 1000)) done;
  die (D.save kdb kpath);
  let candidates = List.init 500 (fun i -> row i 1001) in
  ignore (die (D.sync_rows kdb "t" "id" candidates));
  let kframe = append_frame kdb kpath in
  Printf.printf "keyed batch payload %d bytes\n%!" kframe;
  let kdb2 = die (D.load kpath) in
  check "keyed batch frame streams exact payload, data intact"
    (kframe > 500_000 && streamed kdb2 = kframe
     && lookup_ok kdb2 "t" 0 1001 && lookup_ok kdb2 "t" 499 1001);
  (* keyed delete via sync_rows (half the rows dropped):
     one bare 'E' frame *)
  no_compact kdb2;
  let candidates = List.init 250 (fun i -> row i 1001) in
  ignore (die (D.sync_rows kdb2 "t" "id" candidates));
  let eframe = append_frame kdb2 kpath in
  let kdb3 = die (D.load kpath) in
  check "keyed delete frame streams cumulatively, data intact"
    (eframe > 0 && streamed kdb3 = kframe + eframe
     && List.length (die (D.select_all kdb3 "t")) = 250
     && lookup_ok kdb3 "t" 249 1001
     && die (D.lookup_by kdb3 "t" "id" (D.Int 499L)) = []);
  (* corrupt one byte inside the huge single insert:
     streamed verification fails before the op applies,
     same journal-offset message, file untouched *)
  let data = Bytes.of_string (file_bytes path) in
  let needle = body "t" 100 64 in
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
  check "corrupt fixture locates the single-op body" (at > 0);
  Bytes.set data (at + 40)
    (Char.chr (Char.code (Bytes.get data (at + 40)) lxor 1));
  write_bytes path (Bytes.unsafe_to_string data);
  let size_before = file_size path in
  (match D.load path with
   | Error msg ->
       Printf.printf "corrupt single load error: %s\n%!" msg;
       check "corrupt single fails streamed verify"
         (let needle = "frame checksum mismatch at journal offset" in
          let rec contains i =
            i + String.length needle <= String.length msg
            && (String.sub msg i (String.length needle) = needle
                || contains (i + 1))
          in
          contains 0)
   | Ok _ -> check "corrupt single fails streamed verify" false);
  check "failed load leaves the file untouched"
    (file_size path = size_before);
  (* empty db: no journal, nothing streamed *)
  let epath = Filename.concat dir "empty.duck" in
  let edb = D.open_db () in
  die (D.save edb epath);
  let edb2 = die (D.load epath) in
  check "empty db load streams no journal" (streamed edb2 = 0);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

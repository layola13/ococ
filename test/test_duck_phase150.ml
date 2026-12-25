(* Phase 150: incremental compaction fifteenth
   substep -- journal append frames streamed, never
   materialized whole.  Phases 146-149 streamed the
   directory, segment and index payloads a snapshot
   rewrite emits, but the journal append path every
   ordinary save takes still built its frame three
   times over: one payload string per op, the 'A'
   batch payload copying them all, and the frame
   string copying the batch again (plus its lane64
   trailer) -- roughly 3x the payload allocated and
   retained for a bulk save, the payload bounded
   only by the 16 MiB journal cap.  Op payload
   lengths are exact before any encoding (fixed
   tags, u32be string lengths), so the append now
   computes the frame length analytically and emits
   the payload piecewise through a bounded staging
   buffer, feeding the incremental lane64 as it
   goes; text bodies pass through as slices of the
   rows already in memory.  The appended bytes are
   identical, the guard / torn-tail / fallback
   semantics are unchanged, and
   [last_append_streamed_bytes] reports the payload
   bytes the most recent append streamed (0 before
   any append; an idle save leaves it).  No format
   change (DUCKDB7).  Synthetic data only; never
   touches a real opencode.db. *)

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

let body tag i len =
  let s = Printf.sprintf "%s-%06d-" tag i in
  s ^ String.make (max 0 (len - String.length s)) 'x'

(* analytic journal payload lengths, mirroring the
   wire shape: cell = tag byte + (int64be | u32be
   length + bytes | nothing); op = tag + u32be-len
   name + u32be counts + cells; batch = 'A' + u32be
   op count + per-op u32be length + payload *)
let cell_len = function
  | D.Null -> 1
  | D.Int _ -> 9
  | D.Text s -> 5 + String.length s

let row_len row =
  List.fold_left (fun acc c -> acc + cell_len c) 0 row

let insert_op_len table row =
  1 + (4 + String.length table) + 4 + row_len row

let batch_len op_lens =
  List.fold_left (fun acc n -> acc + 4 + n) 5 op_lens

let row i len = [ D.Int (Int64.of_int i); D.Text (body "t" i len) ]

let lookup_ok db i len =
  match die (D.lookup_by db "t" "id" (D.Int (Int64.of_int i))) with
  | [ [ D.Int j; D.Text s ] ] ->
      j = Int64.of_int i && s = body "t" i len
  | _ -> false

let () =
  let dir = temp_dir "duck_phase150" in
  let path = Filename.concat dir "jstream.duck" in
  let db0 = D.open_db () in
  die (D.create_table db0 "t" [ "id"; "body" ]);
  die (D.create_index db0 "t" "id");
  for i = 0 to 9 do die (D.insert db0 "t" (row i 100)) done;
  die (D.save db0 path);
  check "snapshot save streams no journal frame"
    (D.last_append_streamed_bytes db0 = 0);
  (* bulk append: 2000 inserts in one save = one 'A'
     batch frame, streamed piecewise *)
  let db = die (D.load path) in
  die (D.set_journal_compaction db ~max_frames:1_000_000
    ~max_bytes:(1024 * 1024 * 1024));
  for i = 10 to 2009 do die (D.insert db "t" (row i 1000)) done;
  let expected =
    batch_len
      (List.init 2000 (fun k -> insert_op_len "t" (row (10 + k) 1000)))
  in
  let size_before = file_size path in
  Gc.full_major ();
  let alloc_before = Gc.allocated_bytes () in
  die (D.save db path);
  let alloc_delta = Gc.allocated_bytes () -. alloc_before in
  Printf.printf
    "bulk append payload %d bytes, streamed %d, \
     allocated %.0f bytes\n%!"
    expected (D.last_append_streamed_bytes db) alloc_delta;
  check "bulk append streams the whole batch payload"
    (D.last_append_streamed_bytes db = expected);
  check "bulk append file grows by frame + trailer only"
    (file_size path - size_before = expected + 12);
  check "bulk append allocates far under the payload"
    (alloc_delta < float_of_int expected /. 2.0);
  let db1 = die (D.load path) in
  check "bulk append reloads intact"
    (List.length (die (D.select_all db1 "t")) = 2010
     && lookup_ok db1 10 1000 && lookup_ok db1 2009 1000);
  (* single-op append keeps its bare op frame *)
  die (D.insert db "t" (row 2010 500));
  let single = insert_op_len "t" (row 2010 500) in
  let size_before = file_size path in
  die (D.save db path);
  check "single-op append streams the bare op payload"
    (D.last_append_streamed_bytes db = single
     && file_size path - size_before = single + 12);
  (* idle save appends nothing and leaves the counter *)
  let size_before = file_size path in
  die (D.save db path);
  check "idle save appends nothing, counter stands"
    (file_size path = size_before
     && D.last_append_streamed_bytes db = single);
  (* delete + insert batch *)
  ignore
    (die
       (D.delete_where db "t" (function
      | [ D.Int i; _ ] -> i >= 2000L && i < 2005L
         | _ -> false)));
  for i = 3000 to 3004 do die (D.insert db "t" (row i 300)) done;
  let expected =
    batch_len
      (List.init 5 (fun k -> insert_op_len "t" (row (2000 + k) 1000))
       @ List.init 5 (fun k -> insert_op_len "t" (row (3000 + k) 300)))
  in
  let size_before = file_size path in
  die (D.save db path);
  check "delete+insert batch streams exact payload"
    (D.last_append_streamed_bytes db = expected
     && file_size path - size_before = expected + 12);
  (* create table + create index ops *)
  die (D.create_table db "u" [ "id"; "v" ]);
  die (D.create_index db "u" "id");
  die (D.insert db "u" [ D.Int 1L; D.Text (body "u" 1 200) ]);
  let expected =
    batch_len
      [ 1 + (4 + 1) + 4 + (4 + 2) + (4 + 1);
        1 + (4 + 1) + (4 + 2);
        insert_op_len "u" [ D.Int 1L; D.Text (body "u" 1 200) ] ]
  in
  let size_before = file_size path in
  die (D.save db path);
  check "create/index/insert batch streams exact payload"
    (D.last_append_streamed_bytes db = expected
     && file_size path - size_before = expected + 12);
  (* keyed batch via sync_rows: one batch frame,
     streamed count matches the file growth *)
  let candidates =
    List.init 2011 (fun i ->
        if i < 10 then row i 100
        else if i < 2000 then row i 1000
        else if i = 2010 then row i 500
        else row i 1000)
    |> List.filter (fun r ->
           match r with
           | [ D.Int i; _ ] -> i < 2000L || i >= 2005L
           | _ -> false)
  in
  let candidates =
    List.map
      (fun r ->
        match r with
        | [ D.Int 100L; _ ] -> row 100 777
        | _ -> r)
      candidates
    @ List.init 5 (fun k -> row (3000 + k) 300)
      @ [ row 4000 640; row 4001 640 ]
  in
  let _change = die (D.sync_rows db "t" "id" candidates) in
  let size_before = file_size path in
  die (D.save db path);
  check "keyed batch append streams its frame payload"
    (D.last_append_streamed_bytes db > 0
     && file_size path - size_before
        = D.last_append_streamed_bytes db + 12);
  let db2 = die (D.load path) in
  check "keyed batch reloads intact"
    (lookup_ok db2 100 777 && lookup_ok db2 4000 640
     && lookup_ok db2 3000 300);
  (* torn tail: garbage past the base is truncated and
     the append streams over it *)
  let oc =
    Unix.openfile path [ Unix.O_WRONLY; Unix.O_APPEND ] 0o600
  in
  ignore
    (Unix.write_substring oc "\000\000\003\232abc" 0 7);
  Unix.close oc;
  let db3 = die (D.load path) in
  die (D.set_journal_compaction db3 ~max_frames:1_000_000
    ~max_bytes:(1024 * 1024 * 1024));
  die (D.insert db3 "t" (row 5000 128));
  let single = insert_op_len "t" (row 5000 128) in
  die (D.save db3 path);
  check "torn-tail append streams over the garbage"
    (D.last_append_streamed_bytes db3 = single);
  let db4 = die (D.load path) in
  check "torn-tail reload intact" (lookup_ok db4 5000 128);
  (* base replaced under us (new inode, same size):
     [save] falls back to a snapshot rewrite instead
     of appending into the replacement, so the
     streamed counter stands and the row lands once *)
  let copy = Filename.concat dir "copy.duck" in
  let ic = open_in_bin path in
  let bytes =
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let oc = open_out_bin copy in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc bytes);
  Unix.rename copy path;
  die (D.insert db3 "t" (row 5001 128));
  die (D.save db3 path);
  check "replaced base rewrites snapshot, counter stands"
    (D.last_append_streamed_bytes db3 = single);
  let db6 = die (D.load path) in
  check "snapshot fallback reloads intact"
    (lookup_ok db6 5001 128 && lookup_ok db6 5000 128);
  (* empty db *)
  let empty_path = Filename.concat dir "empty.duck" in
  let edb = D.open_db () in
  die (D.save edb empty_path);
  check "empty db streams no journal frame"
    (D.last_append_streamed_bytes edb = 0);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

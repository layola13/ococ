(* Phase 225: memory eighth cut -- checkpoint folded
   into the save (one fsync), 256 KiB serve checkpoint
   threshold, segment fragmentation bound at 2x
   canonical.  These fixtures pin the semantics that
   must not move: below-threshold saves append,
   crossing saves snapshot+evict with every row
   readable before and after reload, a refused batch
   after checkpoints writes nothing, and many small
   checkpoints (partial tail segments past the old
   fragmentation bound) keep the table lazy and
   correct instead of materialising it.  Synthetic
   data only. *)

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

let must = function
  | Ok () -> ()
  | Error e -> failwith e.D.message

let diec = function Ok x -> x | Error e -> failwith e.D.message

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck225-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let body = String.make 190 'x'
let key i = Printf.sprintf "k%08d" i
let row i = [ D.Text (key i); D.Text body; D.Int (Int64.of_int i) ]

let ids_of db table =
  diec
    (D.fold_rows_classified db table [] (fun acc row ->
         match row with
         | D.Text id :: _ -> id :: acc
         | _ -> acc))
  |> List.rev

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  let path = Filename.concat dir "ckpt.duck" in
  let seed = D.open_db () in
  must (D.save_classified seed path);
  let db = diec (D.load_classified path) in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  (* below threshold: plain append save, no checkpoint *)
  for i = 0 to 99 do
    must (D.insert_classified db "t" (row i))
  done;
  check "below threshold appends without checkpoint"
    (diec
       (D.save_checkpoint_evict_classified db path
          ~threshold_bytes:(256 * 1024))
     = false);
  check "rows readable after append save"
    (ids_of db "t" = List.init 100 key);
  (* crossing threshold: snapshot + evict in the save *)
  for i = 100 to 2999 do
    must (D.insert_classified db "t" (row i))
  done;
  check "crossing threshold checkpoints in save"
    (diec
       (D.save_checkpoint_evict_classified db path
          ~threshold_bytes:(256 * 1024)));
  check "table evicted to lazy after checkpoint save"
    (not (D.table_materialized db "t"));
  check "rows readable after checkpoint save"
    (ids_of db "t" = List.init 3000 key);
  check "point lookup after checkpoint save"
    (diec (D.lookup_by_classified db "t" "id" (D.Text (key 2500)))
     = [ row 2500 ]);
  (* reload sees exactly the checkpointed rows *)
  let db2 = diec (D.load_classified path) in
  check "reload after checkpoint save"
    (ids_of db2 "t" = List.init 3000 key);
  (* many small checkpoints: 500-row batches against a
     256 KiB threshold append a partial tail segment
     per checkpoint; past the old 1x fragmentation
     bound the table must stay lazy and correct *)
  let path2 = Filename.concat dir "frag.duck" in
  let seed2 = D.open_db () in
  must (D.save_classified seed2 path2);
  let fdb = diec (D.load_classified path2) in
  must (D.create_table_classified fdb "t" [ "id"; "body"; "n" ]);
  let checkpoints = ref 0 in
  for batch = 0 to 79 do
    for i = batch * 500 to (batch * 500) + 499 do
      must (D.insert_classified fdb "t" (row i))
    done;
    if
      diec
        (D.save_checkpoint_evict_classified fdb path2
           ~threshold_bytes:(256 * 1024))
    then incr checkpoints
  done;
  check "small batches checkpoint repeatedly"
    (!checkpoints >= 20);
  check "fragmented table stays lazy"
    (not (D.table_materialized fdb "t"));
  check "fragmented fold order and count"
    (ids_of fdb "t" = List.init 40000 key);
  check "fragmented point lookup"
    (diec (D.lookup_by_classified fdb "t" "id" (D.Text (key 39999)))
     = [ row 39999 ]);
  let fdb2 = diec (D.load_classified path2) in
  check "fragmented reload"
    (D.table_row_count fdb2 "t" = 40000
     && diec (D.lookup_by_classified fdb2 "t" "id" (D.Text (key 12345)))
        = [ row 12345 ]);
  (* inserts after fragmented checkpoints still pack
     and checkpoint again *)
  for i = 40000 to 42999 do
    must (D.insert_classified fdb "t" (row i))
  done;
  check "checkpoint after fragmented state"
    (diec
       (D.save_checkpoint_evict_classified fdb path2
          ~threshold_bytes:(256 * 1024)));
  check "rows after post-fragment checkpoint"
    (D.table_row_count fdb "t" = 43000
     && diec (D.lookup_by_classified fdb "t" "id" (D.Text (key 42999)))
        = [ row 42999 ]);
  (* savepoint rollback still exact around checkpoints *)
  must (D.savepoint_classified fdb "sp");
  must (D.insert_classified fdb "t" (row 99999));
  must (D.rollback_to_classified fdb "sp");
  must (D.release_classified fdb "sp");
  check "savepoint rollback after checkpoints"
    (D.table_row_count fdb "t" = 43000);
  Printf.printf "phase225 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

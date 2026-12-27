(* Phase 77: deferred journal compaction.  Bear's slope
   caveat: on defgraph large, a 50-definition
   rebuild-all run crossed the 8 MiB journal byte
   threshold mid-run and the crossing save rewrote the
   whole snapshot synchronously (~1s).  Crossing a soft
   threshold (1024 frames / 8 MiB) inside a save
   carrying ops now appends the
   frame and owes compaction; it lands at the next idle
   save (no pending ops), an explicit [Duck_db.compact],
   or the hard bound (4x either threshold), whichever
   comes first.  Deferred frames are ordinary journal
   frames, so phase 36 batch atomicity and phase 42
   torn-tail / complete-invalid-tail semantics must not
   regress in the deferred state.  Synthetic data only,
   isolated temp dir; never touches a real opencode.db. *)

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

let is_error = function Error _ -> true | Ok _ -> false
let die = function Ok x -> x | Error e -> failwith e
let int_cell i = Duck_db.Int (Int64.of_int i)
let now = Unix.gettimeofday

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

let file_size path = (Unix.stat path).Unix.st_size

let ids_of rows =
  List.map
    (function Duck_db.Int i :: _ -> Int64.to_int i | _ -> -1)
    rows
  |> List.sort compare

let () =
  let dir = temp_dir "duck77" in
  (* ---- (1) bulk run crosses soft byte threshold ---- *)
  let path = Filename.concat dir "bulk.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "defs" [ "id"; "hash"; "data" ]);
  die (Duck_db.create_index db "defs" "id");
  let blob = String.make 3000 'x' in
  for i = 0 to 5999 do
    die
      (Duck_db.insert db "defs"
         [ int_cell i; Duck_db.Text ("h" ^ string_of_int i);
           Duck_db.Text blob ])
  done;
  die (Duck_db.save db path);
  let snap_size = file_size path in
  let db = die (Duck_db.load path) in
  (* 60 saves x 50 changed definitions x 3 KiB: journal
     crosses the default 8 MiB soft bound around save
     56, as in the phase 77 reproduction *)
  let worst = ref 0. in
  let save_times = ref [] in
  let pending_seen_at = ref (-1) in
  for s = 1 to 60 do
    let updates =
      List.init 50 (fun k ->
          let id = ((s * 50 + k) * 37) mod 6000 in
          ( int_cell id,
            fun _ ->
              [ int_cell id;
                Duck_db.Text
                  ("h" ^ string_of_int id ^ "-v" ^ string_of_int s);
                Duck_db.Text
                  (String.make 3000 (Char.chr (65 + (s mod 26)))) ] ))
    in
    ignore (die (Duck_db.update_many_by_key db "defs" "id" updates));
    let t = now () in
    die (Duck_db.save db path);
    let dt = now () -. t in
    worst := max !worst dt;
    save_times := dt :: !save_times;
    if !pending_seen_at < 0 && Duck_db.compaction_pending db then
      pending_seen_at := s
  done;
  let ops, jbytes = Duck_db.journal_stats db in
  Printf.printf
    "phase77 bulk: snapshot=%d worst_save=%.4fs pending_at=%d \
     journal_ops=%d journal_bytes=%d file=%d\n%!"
    snap_size !worst !pending_seen_at ops jbytes (file_size path);
  check "soft threshold crossed mid-run and compaction owed"
    (!pending_seen_at > 0 && !pending_seen_at <= 60
     && Duck_db.compaction_pending db);
  check "no bulk save compacted (all 60 frames journaled)"
    (ops = 60 && jbytes >= 8 * 1024 * 1024
     && file_size path > snap_size + (8 * 1024 * 1024));
  (* idle save is the compaction point *)
  let t = now () in
  die (Duck_db.save db path);
  let compact_s = now () -. t in
  Printf.printf "phase77 idle compaction=%.4fs file=%d\n%!" compact_s
    (file_size path);
  check "idle save compacts owed journal"
    (Duck_db.journal_stats db = (0, 0)
     && not (Duck_db.compaction_pending db));
  (* Phase 251 (lion): isolate fsync jitter -- the
     worst single save can spike past the compaction
     cost on a loaded disk without any bulk save
     having compacted (the journal-frame check above
     proves none did).  The median bulk save is the
     robust form of the same claim. *)
  let median_save =
    let a = Array.of_list (List.sort compare !save_times) in
    if Array.length a = 0 then 0. else a.(Array.length a / 2)
  in
  Printf.printf "phase77 median bulk save=%.4fs\n%!" median_save;
  check "median bulk save far below compaction cost"
    (median_save < compact_s /. 2. || median_save < 0.05);
  let db = die (Duck_db.load path) in
  check "compacted file reloads all rows"
    (Duck_db.table_row_count db "defs" = 6000);
  (* last writer wins for a repeatedly updated id: save
     60 touched id ((60*50+0)*37) mod 6000 = 3000 *)
  check "bulk updates survive deferred journal + compaction"
    (match die (Duck_db.lookup_by db "defs" "id" (int_cell 3000)) with
     | [ [ _; Duck_db.Text h; Duck_db.Text d ] ] ->
         h = "h3000-v60" && String.length d = 3000
     | _ -> false);
  (* ---- (2) explicit compact + hard bound (frames) ---- *)
  let hpath = Filename.concat dir "hard.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "j" [ "id"; "v" ]);
  die (Duck_db.create_index db "j" "id");
  die (Duck_db.insert db "j" [ int_cell 0; Duck_db.Text "v0" ]);
  die (Duck_db.save db hpath);
  die
    (Duck_db.set_journal_compaction db ~max_frames:2
       ~max_bytes:1_000_000_000);
  let save_one i =
    die
      (Duck_db.insert db "j"
         [ int_cell i; Duck_db.Text ("v" ^ string_of_int i) ]);
    die (Duck_db.save db hpath)
  in
  save_one 1;
  check "below soft threshold nothing owed"
    (not (Duck_db.compaction_pending db)
     && fst (Duck_db.journal_stats db) = 1);
  save_one 2;
  save_one 3;
  check "soft frame threshold defers inside op saves"
    (Duck_db.compaction_pending db
     && fst (Duck_db.journal_stats db) = 3);
  die (Duck_db.compact db hpath);
  check "explicit compact rewrites snapshot"
    (Duck_db.journal_stats db = (0, 0)
     && not (Duck_db.compaction_pending db)
     && Duck_db.table_row_count (die (Duck_db.load hpath)) "j" = 4);
  die (Duck_db.compact db hpath);
  check "explicit compact with clean journal is ok"
    (Duck_db.journal_stats db = (0, 0));
  (* hard bound: 4x max_frames = 8 real frames; saves
     4..10 journal (7 frames, still deferred), the 8th
     frame save compacts synchronously *)
  for i = 4 to 10 do save_one i done;
  check "deferred up to hard bound"
    (Duck_db.compaction_pending db
     && fst (Duck_db.journal_stats db) = 7);
  save_one 11;
  check "hard frame bound compacts synchronously"
    (Duck_db.journal_stats db = (0, 0)
     && Duck_db.table_row_count (die (Duck_db.load hpath)) "j" = 12);
  (* ---- (3) hard bound (bytes) ---- *)
  let bpath = Filename.concat dir "hardbytes.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "b" [ "id"; "v" ]);
  die (Duck_db.create_index db "b" "id");
  die (Duck_db.insert db "b" [ int_cell 0; Duck_db.Text "v0" ]);
  die (Duck_db.save db bpath);
  die
    (Duck_db.set_journal_compaction db ~max_frames:1_000_000
       ~max_bytes:1000);
  let pending_seen = ref false in
  let compacted_at = ref (-1) in
  for i = 1 to 20 do
    if !compacted_at < 0 then begin
      die
        (Duck_db.insert db "b"
           [ int_cell i; Duck_db.Text (String.make 600 'y') ]);
      die (Duck_db.save db bpath);
      if Duck_db.compaction_pending db then pending_seen := true;
      if Duck_db.journal_stats db = (0, 0) then compacted_at := i
    end
  done;
  Printf.printf "phase77 byte hard bound compacted_at=%d\n%!"
    !compacted_at;
  check "byte soft defers, byte hard bound compacts"
    (!pending_seen && !compacted_at > 1
     && Duck_db.table_row_count (die (Duck_db.load bpath)) "b"
        = !compacted_at + 1);
  (* ---- (4) tail semantics in the deferred state ---- *)
  let tpath = Filename.concat dir "tail.duck" in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "t" [ "id"; "v" ]);
  die (Duck_db.create_index db "t" "id");
  die (Duck_db.insert db "t" [ int_cell 1; Duck_db.Text "old" ]);
  die (Duck_db.save db tpath);
  die
    (Duck_db.set_journal_compaction db ~max_frames:1
       ~max_bytes:1_000_000_000);
  (* multi-op save crosses soft threshold at once and
     defers: one batch frame past the snapshot *)
  ignore
    (die
       (Duck_db.delete_where db "t" (function
         | Duck_db.Int 1L :: _ -> true | _ -> false)));
  die (Duck_db.insert db "t" [ int_cell 2; Duck_db.Text "new-a" ]);
  die (Duck_db.insert db "t" [ int_cell 3; Duck_db.Text "new-b" ]);
  die (Duck_db.save db tpath);
  check "deferred batch frame journaled, compaction owed"
    (Duck_db.compaction_pending db
     && fst (Duck_db.journal_stats db) = 3);
  let full = read_file tpath in
  let full_size = String.length full in
  let ids_at size =
    let p = Filename.concat dir "trunc.duck" in
    write_file p (String.sub full 0 size);
    match Duck_db.load p with
    | Error _ -> None
    | Ok db -> Some (ids_of (die (Duck_db.select_all db "t")))
  in
  check "deferred batch frame replays whole"
    (ids_at full_size = Some [ 2; 3 ]);
  check "torn deferred batch frame drops whole save"
    (ids_at (full_size - 1) = Some [ 1 ]);
  (* complete frame, flipped payload byte: honest error,
     never auto-dropped (phase 42) *)
  let corrupt = Bytes.of_string full in
  let flip_at = full_size - 10 in
  Bytes.set corrupt flip_at
    (Char.chr (Char.code (Bytes.get corrupt flip_at) lxor 0xff));
  let cpath = Filename.concat dir "corrupt.duck" in
  write_file cpath (Bytes.unsafe_to_string corrupt);
  check "complete invalid deferred tail errors, not dropped"
    (is_error (Duck_db.load cpath)
     && read_file cpath = Bytes.unsafe_to_string corrupt);
  (* recovery: torn tail truncates on next save, and the
     owed compaction still lands at the idle save *)
  let rpath = Filename.concat dir "recover.duck" in
  write_file rpath (String.sub full 0 (full_size - 1));
  let db = die (Duck_db.load rpath) in
  die
    (Duck_db.set_journal_compaction db ~max_frames:1
       ~max_bytes:1_000_000_000);
  die (Duck_db.insert db "t" [ int_cell 9; Duck_db.Text "after" ]);
  die (Duck_db.save db rpath);
  let owed = Duck_db.compaction_pending db in
  die (Duck_db.save db rpath);
  let db = die (Duck_db.load rpath) in
  check "torn-tail recovery then idle compaction"
    (owed && ids_of (die (Duck_db.select_all db "t")) = [ 1; 9 ]
     && Duck_db.journal_stats db = (0, 0));
  Printf.printf "phase77: %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

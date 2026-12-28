(* Phase 268 probe/bench: delegated build + mixed tail.
   Synthetic 20000-row shape as phase251-265. *)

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

let contains hay needle =
  let n = String.length hay and m = String.length needle in
  let rec go i =
    i + m <= n && (String.sub hay i m = needle || go (i + 1))
  in
  m = 0 || go 0

let read_file path =
  let ic = open_in_bin path in
  Fun.protect ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck268-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let repo_root () =
  let is_root dir =
    Sys.file_exists (Filename.concat dir "release/build.sh")
    && Sys.file_exists (Filename.concat dir "docs/DUCK-DB.md")
  in
  let rec up dir depth =
    if is_root dir then Some dir
    else if depth = 0 then None
    else
      let parent = Filename.dirname dir in
      if parent = dir then None else up parent (depth - 1)
  in
  [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
  |> List.map (fun dir ->
         if Filename.is_relative dir then
           Filename.concat (Sys.getcwd ()) dir
         else dir)
  |> List.find_map (fun dir -> up dir 8)

let must = function Ok () -> () | Error e -> failwith e.D.message
let diec = function Ok x -> x | Error e -> failwith e.D.message

let median xs =
  let a = Array.of_list (List.sort compare xs) in
  a.(Array.length a / 2)

let wait_until ?(timeout_s = 6.0) f =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec go () =
    if f () then true
    else if Unix.gettimeofday () >= deadline then f ()
    else begin Unix.sleepf 0.05; go () end
  in go ()

let vm_kib field pid =
  try
    let status = read_file (Printf.sprintf "/proc/%d/status" pid) in
    String.split_on_char '\n' status
    |> List.find_map (fun line ->
           if contains line field then
             match String.split_on_char ' ' line
                   |> List.filter (fun x -> x <> "" && x <> "\t") with
             | _ :: n :: _ -> int_of_string_opt (String.trim n)
             | _ -> None
           else None)
  with Sys_error _ -> None

let copy_file src dst =
  let data = read_file src in
  let oc = open_out_bin dst in
  Fun.protect ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let pids_matching needle =
  let proc = Unix.opendir "/proc" in
  Fun.protect ~finally:(fun () -> Unix.closedir proc) (fun () ->
      let acc = ref [] in
      (try
         while true do
           let name = Unix.readdir proc in
           match int_of_string_opt name with
           | Some pid when pid <> Unix.getpid () -> (
               try
                 let cmd =
                   read_file
                     (Printf.sprintf "/proc/%d/cmdline" pid)
                 in
                 if contains cmd needle then acc := pid :: !acc
               with Sys_error _ -> ())
           | _ -> ()
         done
       with End_of_file -> ());
      !acc)

let n_rows = 20000

let body_of i =
  let words =
    [| "database"; "migration"; "compiler"; "cache"; "session";
       "message"; "turn"; "storage"; "index"; "query" |]
  in
  let buf = Buffer.create 192 in
  for k = 0 to 23 do
    Buffer.add_string buf words.((i + k * 3) mod 10);
    Buffer.add_char buf ' '
  done;
  Buffer.add_string buf (Printf.sprintf "row%d" i);
  Buffer.contents buf

let key_of i = Printf.sprintf "k%08d" i

let bench label reps f =
  let ts =
    List.init reps (fun _ ->
        let t0 = Unix.gettimeofday () in
        ignore (f ());
        (Unix.gettimeofday () -. t0) *. 1000.0)
  in
  let med = median ts in
  Printf.printf "bench268 %s median_ms=%.3f reps=%d\n%!" label
    med reps;
  med

let bench_alloc label reps f =
  let minor0, _, _ = Gc.counters () in
  let med = bench label reps f in
  let minor1, _, _ = Gc.counters () in
  Printf.printf "bench268 %s minor_words_per_rep=%.0f\n%!" label
    ((minor1 -. minor0) /. float_of_int reps);
  med

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase268 section present"
    (contains duck_doc "第二百六十八阶段");
  check "docs honest bound real db"
    (contains duck_doc "真实 opencode.db 本体差分");
  check "docs no full surpass claim"
    (contains duck_doc "不声称全面超越");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && String.sub data 0 4 = "\x7fELF"
    && Char.code data.[16] = 3 && Char.code data.[17] = 0
  in
  check "packaging: duck ELF ET_DYN (PIE kept)" (elf_is_pie duck);
  check "packaging: duck-reader ELF ET_DYN (PIE kept)"
    (elf_is_pie reader);
  let dir = tmpdir "bench" in
  let duck_file = Filename.concat dir "bench.duck" in
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  (match D.create_index db "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified db "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified db duck_file);
  Printf.printf "bench268 base_file_bytes=%d\n%!"
    (Unix.stat duck_file).Unix.st_size;
  let phrase = "\"database cache\"" in
  let emb_file = Filename.concat dir "emb.duck" in
  copy_file duck_file emb_file;
  let edb = diec (D.load_classified emb_file) in
  (match
     Duck_fts.create_with_tokenizer edb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "emb fts create");
  must (D.save_classified edb emb_file);
  let build_ms =
    bench "fts embedded build+persist (fresh manager)" 5
      (fun () ->
        (try Unix.unlink (emb_file ^ ".ftsidx")
         with Unix.Unix_error _ -> ());
        let mgr = Duck_fts.create_manager emb_file in
        diec (Duck_fts.refresh mgr edb "t_fts"))
  in
  check "embedded build under 900ms (loose)" (build_ms < 900.0);
  (* decomposition: load at host GC vs daemon GC
     (2k/7, the helper's pre-bump tuning) vs helper
     GC (64k/40) *)
  ignore
    (bench_alloc "load base host GC" 9 (fun () ->
         diec (D.load_classified duck_file)));
  let gc0 = Gc.get () in
  Gc.set { gc0 with Gc.minor_heap_size = 2048;
                     Gc.space_overhead = 7;
                     Gc.max_overhead = 500 };
  ignore
    (bench_alloc "load base daemon GC 2k/7" 9 (fun () ->
         diec (D.load_classified duck_file)));
  Gc.set { gc0 with Gc.minor_heap_size = 65536;
                     Gc.space_overhead = 40 };
  ignore
    (bench_alloc "load base helper GC 64k/40" 9 (fun () ->
         diec (D.load_classified duck_file)));
  Gc.set gc0;
  (* sync / encode / persist decomposition *)
  let tokenizer =
    match Duck_fts.tokenizer_of_string "unicode61" with
    | Ok t -> t
    | Error e -> failwith e.D.message
  in
  let sync_fresh () =
    let idx =
      Duck_fts.empty_index ~docs_hint:n_rows
        ~postings_hint:n_rows "t_fts" "t" [ "body" ] tokenizer
    in
    idx.Duck_fts.rows_lazy <- true;
    ignore
      (diec
         (Duck_fts.sync_index_streaming ~seen_hint:n_rows idx
            edb "t" [ 1 ]));
    idx
  in
  (* phase268 decomposition: fold / digest+key /
     sync slices *)
  ignore
    (bench_alloc "fold rows only" 9 (fun () ->
         diec
           (D.fold_rows_streaming_classified edb "t" 0
              (fun acc row ->
                acc
                + (match row with
                   | _ :: D.Text s :: _ -> String.length s
                   | _ -> 0)))));
  ignore
    (bench_alloc "fold+digest+key" 9 (fun () ->
         let scratch = ref (Bytes.create 512) in
         diec
           (D.fold_rows_streaming_classified edb "t" 0
              (fun acc row ->
                let digest =
                  Duck_fts.row_key_digest_gen scratch row
                in
                let key = Duck_fts.key_of_digest digest 0 in
                acc + String.length key))));
  ignore (bench_alloc "sync fresh" 5 sync_fresh);
  Gc.set { gc0 with Gc.minor_heap_size = 65536;
                     Gc.space_overhead = 40 };
  ignore (bench_alloc "sync fresh helper GC 64k/40" 5 sync_fresh);
  Gc.set gc0;

  (* phase268 probes: cold load+fold / cold sync *)
  ignore
    (bench_alloc "cold load+fold rows" 9 (fun () ->
         let cdb = diec (D.load_classified duck_file) in
         diec
           (D.fold_rows_streaming_classified cdb "t" 0
              (fun acc row ->
                acc
                + (match row with
                   | _ :: D.Text s :: _ -> String.length s
                   | _ -> 0)))));
  ignore
    (bench_alloc "cold load+sync fresh" 5 (fun () ->
         let cdb = diec (D.load_classified emb_file) in
         let idx =
           Duck_fts.empty_index ~docs_hint:n_rows
             ~postings_hint:n_rows "t_fts" "t" [ "body" ]
             tokenizer
         in
         idx.Duck_fts.rows_lazy <- true;
         ignore
           (diec
              (Duck_fts.sync_index_streaming
                 ~seen_hint:n_rows idx cdb "t" [ 1 ]));
         idx));
  Gc.set { gc0 with Gc.minor_heap_size = 65536;
                     Gc.space_overhead = 40 };
  ignore
    (bench_alloc "cold load+sync fresh helper GC" 5 (fun () ->
         let cdb = diec (D.load_classified emb_file) in
         let idx =
           Duck_fts.empty_index ~docs_hint:n_rows
             ~postings_hint:n_rows "t_fts" "t" [ "body" ]
             tokenizer
         in
         idx.Duck_fts.rows_lazy <- true;
         ignore
           (diec
              (Duck_fts.sync_index_streaming
                 ~seen_hint:n_rows idx cdb "t" [ 1 ]));
         idx));
  Gc.set gc0;

  (* phase268: C digest/key byte-identical to the
     OCaml forms over cell shapes *)
  let digest_shapes =
    [ [ D.Text "k00000001"; D.Text (body_of 1); D.Int 1L ];
      [ D.Null; D.Int (-42L); D.Text "" ];
      [ D.Int Int64.min_int; D.Int Int64.max_int; D.Null ];
      [ D.Text (String.make 5000 'x'); D.Int 0L ];
      [] ]
  in
  let digest_of enabled row =
    Duck_fts.digest_c_enabled := enabled;
    let scratch = ref (Bytes.create 512) in
    let d = Duck_fts.row_key_digest_gen scratch row in
    Duck_fts.digest_c_enabled := true;
    d
  in
  check "row digest C on/off identical (shapes)"
    (List.for_all
       (fun row -> digest_of true row = digest_of false row)
       digest_shapes);
  check "key_of_digest C on/off identical"
    (List.for_all
       (fun occ ->
         let d = digest_of true (List.hd digest_shapes) in
         Duck_fts.digest_c_enabled := true;
         let a = Duck_fts.key_of_digest d occ in
         Duck_fts.digest_c_enabled := false;
         let b = Duck_fts.key_of_digest d occ in
         Duck_fts.digest_c_enabled := true;
         a = b)
       [ 0; 9; 10; 12345 ]);
  for _rep = 1 to 3 do
    Duck_fts.digest_c_enabled := false;
    ignore (bench_alloc "sync fresh digestC off-first" 5 sync_fresh);
    Duck_fts.digest_c_enabled := true;
    ignore (bench_alloc "sync fresh digestC on-second" 5 sync_fresh)
  done;
  Duck_fts.digest_c_enabled := true;
  let built_idx = sync_fresh () in
  for _rep = 1 to 3 do
    Duck_fts.encode_docs_c_enabled := false;
    ignore
      (bench_alloc "encode blob docsC off-first" 9 (fun () ->
           Duck_fts.encode_index_blob built_idx));
    Duck_fts.encode_docs_c_enabled := true;
    ignore
      (bench_alloc "encode blob docsC on-second" 9 (fun () ->
           Duck_fts.encode_index_blob built_idx))
  done;
  Duck_fts.encode_docs_c_enabled := true;
  (* phase268: C doc-section encode is byte-
     identical to the OCaml loop, compact and
     raw-key shapes alike *)
  let blob_bytes enabled =
    Duck_fts.encode_docs_c_enabled := enabled;
    let blob = Duck_fts.encode_index_blob built_idx in
    Duck_fts.encode_docs_c_enabled := true;
    String.sub blob.Duck_fts.sb_raw blob.Duck_fts.sb_off
      blob.Duck_fts.sb_len
  in
  check "encode docs C on/off blob identical (20k)"
    (blob_bytes true = blob_bytes false);
  let raw_blob enabled =
    Duck_fts.encode_docs_c_enabled := enabled;
    let ridx =
      Duck_fts.empty_index ~docs_hint:64 ~postings_hint:64
        "raw_fts" "t" [ "body" ] tokenizer
    in
    ridx.Duck_fts.rows_lazy <- true;
    ignore
      (Duck_fts.add_doc ridx "rawkey-one" 0
         [ D.Text "a"; D.Text "database cache"; D.Int 1L ]
         [ 1 ]);
    ignore
      (Duck_fts.add_doc ridx
         "0123456789abcdef0123456789abcdef#3" 1
         [ D.Text "b"; D.Text "cache database"; D.Int 2L ]
         [ 1 ]);
    let blob = Duck_fts.encode_index_blob ridx in
    Duck_fts.encode_docs_c_enabled := true;
    String.sub blob.Duck_fts.sb_raw blob.Duck_fts.sb_off
      blob.Duck_fts.sb_len
  in
  check "encode docs C on/off blob identical (raw+compact)"
    (raw_blob true = raw_blob false);

  for _rep = 1 to 3 do
    Duck_fts.sort_index_enabled := false;
    ignore
      (bench_alloc "encode blob sortIdx off-first" 9 (fun () ->
           Duck_fts.encode_index_blob built_idx));
    Duck_fts.sort_index_enabled := true;
    ignore
      (bench_alloc "encode blob sortIdx on-second" 9 (fun () ->
           Duck_fts.encode_index_blob built_idx))
  done;
  Duck_fts.sort_index_enabled := true;
  let sort_blob enabled =
    Duck_fts.sort_index_enabled := enabled;
    let blob = Duck_fts.encode_index_blob built_idx in
    Duck_fts.sort_index_enabled := true;
    String.sub blob.Duck_fts.sb_raw blob.Duck_fts.sb_off
      blob.Duck_fts.sb_len
  in
  check "encode sort index on/off blob identical (20k)"
    (sort_blob true = sort_blob false);
  Printf.printf "bench268 blob_len=%d\n%!"
    (Duck_fts.encode_index_blob built_idx).Duck_fts.sb_len;
  ignore
    (bench_alloc "encode blob" 9 (fun () ->
         Duck_fts.encode_index_blob built_idx));
  Gc.set { gc0 with Gc.minor_heap_size = 65536;
                     Gc.space_overhead = 40 };
  ignore
    (bench_alloc "encode blob helper GC" 9 (fun () ->
         Duck_fts.encode_index_blob built_idx));
  Gc.set gc0;
  let pmgr = Duck_fts.create_manager emb_file in
  ignore (diec (Duck_fts.refresh pmgr edb "t_fts"));
  ignore
    (bench_alloc "persist only (re-encode+write)" 9 (fun () ->
         Duck_fts.persist pmgr));
  (* first / repeat / ryw embedded,守成 *)
  let fdb = diec (D.load_classified emb_file) in
  let first_ms =
    bench "fts embedded first search (fresh manager)" 9 (fun () ->
        let mgr = Duck_fts.create_manager emb_file in
        match Duck_fts.search mgr fdb "t_fts" phrase 100 with
        | Ok (_, hits) -> List.length hits
        | Error e -> failwith e.D.message)
  in
  check "embedded first under 200ms (loose)" (first_ms < 200.0);
  let repeat_ms =
    bench "fts embedded repeat search" 9 (fun () ->
        match Duck_fts.search pmgr edb "t_fts" phrase 100 with
        | Ok (_, hits) -> List.length hits
        | Error e -> failwith e.D.message)
  in
  check "embedded repeat under 50ms (loose)" (repeat_ms < 50.0);
  let ryw_file = Filename.concat dir "ryw.duck" in
  copy_file emb_file ryw_file;
  copy_file (emb_file ^ ".ftsidx") (ryw_file ^ ".ftsidx");
  let rdb = diec (D.load_classified ryw_file) in
  let rmgr = Duck_fts.create_manager ryw_file in
  ignore (diec (Duck_fts.refresh rmgr rdb "t_fts"));
  let ryw_ctr = ref 0 in
  let ryw_ms =
    bench "fts embedded ryw insert+search" 9 (fun () ->
        incr ryw_ctr;
        let tok = Printf.sprintf "zzryw268x%d" !ryw_ctr in
        must
          (D.insert_classified rdb "t"
             [ D.Text ("ryw" ^ string_of_int !ryw_ctr);
               D.Text (tok ^ " body"); D.Int 1L ]);
        match Duck_fts.search rmgr rdb "t_fts" tok 10 with
        | Ok (_, hits) -> List.length hits
        | Error e -> failwith e.D.message)
  in
  check "embedded ryw under 50ms (loose)" (ryw_ms < 50.0);
  (* churn reload守成 *)
  let churn_file = Filename.concat dir "churn.duck" in
  copy_file duck_file churn_file;
  let cdb = diec (D.load_classified churn_file) in
  for _rep = 1 to 2 do
    for i = 0 to 1999 do
      must (D.insert_classified cdb "t"
        [ D.Text (Printf.sprintf "y%08d" i);
          D.Text (body_of i); D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified cdb churn_file);
    for i = 0 to 1999 do
      ignore (diec (D.delete_by_key_classified cdb "t" "id"
        (D.Text (Printf.sprintf "y%08d" i))))
    done;
    must (D.save_classified cdb churn_file)
  done;
  D.timing268_flush ();
  let reload_ms =
    bench_alloc "reload after churn" 9 (fun () ->
        let db_re = diec (D.load_classified churn_file) in
        if D.table_row_count db_re "t" <> n_rows then
          failwith "reload count")
  in
  check "reload after churn under 120ms (loose)"
    (reload_ms < 120.0);
  D.timing268_flush ();

  for _rep = 1 to 3 do
    D.ov_verify_c_enabled := false;
    ignore
      (bench_alloc "reload churn ovVerify off-first" 9
         (fun () -> diec (D.load_classified churn_file)));
    D.ov_verify_c_enabled := true;
    ignore
      (bench_alloc "reload churn ovVerify on-second" 9
         (fun () -> diec (D.load_classified churn_file)))
  done;
  D.ov_verify_c_enabled := true;
  Printf.printf
    "bench268 churn file_bytes=%d journal=%s\n%!"
    (Unix.stat churn_file).Unix.st_size
    (let f, b = D.journal_stats cdb in
     Printf.sprintf "%d frames %d bytes" f b);
  (* churn variants: no-index / insert-only tail /
     delete-only tail, same op counts *)
  let variant label with_index ops =
    let file = Filename.concat dir (label ^ ".duck") in
    let vdb = D.open_db () in
    must (D.create_table_classified vdb "t" [ "id"; "body"; "n" ]);
    if with_index then
      (match D.create_index vdb "t" "id" with
       | Ok () -> ()
       | Error e -> failwith e);
    for i = 0 to n_rows - 1 do
      must
        (D.insert_classified vdb "t"
           [ D.Text (key_of i); D.Text (body_of i);
             D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified vdb file);
    ops vdb file;
    Printf.printf "bench268 %s file_bytes=%d\n%!" label
      (Unix.stat file).Unix.st_size;
    ignore
      (bench_alloc ("reload " ^ label) 9 (fun () ->
           diec (D.load_classified file)))
  in
  variant "insert-tail-noidx" false (fun vdb file ->
      for rep = 0 to 1 do
        for i = 0 to 1999 do
          must (D.insert_classified vdb "t"
            [ D.Text (Printf.sprintf "y%d%07d" rep i);
              D.Text (body_of i); D.Int (Int64.of_int i) ])
        done;
        must (D.save_classified vdb file)
      done);
  variant "insert-tail" true (fun vdb file ->
      for rep = 0 to 1 do
        for i = 0 to 1999 do
          must (D.insert_classified vdb "t"
            [ D.Text (Printf.sprintf "y%d%07d" rep i);
              D.Text (body_of i); D.Int (Int64.of_int i) ])
        done;
        must (D.save_classified vdb file)
      done);
  variant "delete-tail" true (fun vdb file ->
      for i = 0 to 3999 do
        ignore (diec (D.delete_by_key_classified vdb "t" "id"
          (D.Text (key_of i))))
      done;
      must (D.save_classified vdb file));
  (* phase268 exactness: offset-delete replay,
     churn replay, insert-tail replay *)
  let dt_re =
    diec
      (D.load_classified
         (Filename.concat dir "delete-tail.duck"))
  in
  check "delete-tail reload exact (offset delete)"
    (D.table_row_count dt_re "t" = n_rows - 4000
     && (match
           D.lookup_by_classified dt_re "t" "id"
             (D.Text (key_of 42))
         with
         | Ok [] -> true
         | _ -> false)
     && (match
           D.lookup_by_classified dt_re "t" "id"
             (D.Text (key_of 12345))
         with
         | Ok [ [ _; D.Text b; _ ] ] -> b = body_of 12345
         | _ -> false));
  let churn_re = diec (D.load_classified churn_file) in
  check "churn reload exact"
    (D.table_row_count churn_re "t" = n_rows
     && (match
           D.lookup_by_classified churn_re "t" "id"
             (D.Text "y00000042")
         with
         | Ok [] -> true
         | _ -> false)
     && (match
           D.lookup_by_classified churn_re "t" "id"
             (D.Text (key_of 12345))
         with
         | Ok [ [ _; D.Text b; _ ] ] -> b = body_of 12345
         | _ -> false));
  (* phase268 replay table cache: alternating
     tables and drop/recreate of the same name
     between saves reload exact *)
  let alt_file = Filename.concat dir "alt.duck" in
  let adb = D.open_db () in
  must (D.create_table_classified adb "a" [ "id"; "body"; "n" ]);
  must (D.create_table_classified adb "b" [ "id"; "body"; "n" ]);
  (match D.create_index adb "a" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  (match D.create_index adb "b" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to 99 do
    must
      (D.insert_classified adb "a"
         [ D.Text (key_of i); D.Text "alpha"; D.Int 1L ]);
    must
      (D.insert_classified adb "b"
         [ D.Text (key_of i); D.Text "beta"; D.Int 2L ])
  done;
  must (D.save_classified adb alt_file);
  for i = 0 to 49 do
    ignore
      (diec
         (D.delete_by_key_classified adb "a" "id"
            (D.Text (key_of i))));
    ignore
      (diec
         (D.delete_by_key_classified adb "b" "id"
            (D.Text (key_of i))))
  done;
  must (D.save_classified adb alt_file);
  let alt_re = diec (D.load_classified alt_file) in
  check "alternating-table churn reload exact"
    (D.table_row_count alt_re "a" = 50
     && D.table_row_count alt_re "b" = 50
     && (match
           D.lookup_by_classified alt_re "a" "id"
             (D.Text (key_of 75))
         with
         | Ok [ [ _; D.Text "alpha"; _ ] ] -> true
         | _ -> false)
     && (match
           D.lookup_by_classified alt_re "b" "id"
             (D.Text (key_of 75))
         with
         | Ok [ [ _; D.Text "beta"; _ ] ] -> true
         | _ -> false)
     && (match
           D.lookup_by_classified alt_re "a" "id"
             (D.Text (key_of 25))
         with
         | Ok [] -> true
         | _ -> false));
  (* C grouping on/off: identical encode blob over
     mixed docs (phase268 local-array form) *)
  let mixed_docs =
    [ "Database CACHE database row1";
      "caf\xc3\xa9 database \xe4\xb8\xad\xe6\x96\x87 cache";
      "a1 A1 a1 b2 B2";
      "";
      "!!! ---";
      String.concat " "
        (List.init 1500 (fun i ->
             Printf.sprintf "distinct%d" i));
      body_of 42; body_of 42 ]
  in
  let mixed_blob enabled =
    Duck_fts.build_group_c_enabled := enabled;
    let mdb = D.open_db () in
    must (D.create_table_classified mdb "t" [ "id"; "body"; "n" ]);
    List.iteri
      (fun i body ->
        must
          (D.insert_classified mdb "t"
             [ D.Text (key_of i); D.Text body;
               D.Int (Int64.of_int i) ]))
      mixed_docs;
    let idx =
      Duck_fts.empty_index ~docs_hint:64 ~postings_hint:64
        "t_fts" "t" [ "body" ] tokenizer
    in
    idx.Duck_fts.rows_lazy <- true;
    ignore
      (diec
         (Duck_fts.sync_index_streaming ~seen_hint:64 idx mdb
            "t" [ 1 ]));
    let blob = Duck_fts.encode_index_blob idx in
    Duck_fts.build_group_c_enabled := true;
    String.sub blob.Duck_fts.sb_raw blob.Duck_fts.sb_off
      blob.Duck_fts.sb_len
  in
  check "C group on/off encode blob identical (mixed docs)"
    (mixed_blob true = mixed_blob false);
  (* helper spawn decomposition: exec->bind,
     first frame (load+ping), refresh frame on a
     registry-only file (build+persist in helper) *)
  let spawn_helper file sock =
    let env =
      Array.append (Unix.environment ())
        [| "OPENCODE_DUCK_FTS_HELPER=off";
           "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" |]
    in
    Unix.create_process_env duck
      [| duck; "fts-serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
  in
  let helper_probe tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file emb_file file;
    (try Unix.unlink (file ^ ".ftsidx")
     with Unix.Unix_error _ -> ());
    let sock = file ^ ".fts.sock" in
    let t0 = Unix.gettimeofday () in
    let pid = spawn_helper file sock in
    let rec connect_loop () =
      let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
      match Unix.connect fd (Unix.ADDR_UNIX sock) with
      | () -> fd
      | exception Unix.Unix_error _ ->
          Unix.close fd;
          Unix.sleepf 0.001;
          connect_loop ()
    in
    let fd = connect_loop () in
    let bind_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let frame id op args =
      let t = Unix.gettimeofday () in
      Duck_serve.write_frame fd (id :: op :: args);
      let r = Duck_serve.read_frame fd in
      ((Unix.gettimeofday () -. t) *. 1000.0, r)
    in
    let ping_ms, ping_r = frame "1" "ping" [] in
    let refresh_ms, refresh_r =
      frame "2" "fts_refresh" [ "t_fts" ]
    in
    let search_ms, search_r =
      frame "3" "fts_search" [ "t_fts"; phrase; "100" ]
    in
    Printf.printf
      "bench268 helper-%s bind_ms=%.1f ping_load_ms=%.1f refresh_build_ms=%.1f search_ms=%.1f\n%!"
      tag bind_ms ping_ms refresh_ms search_ms;
    Unix.close fd;
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    (ping_r, refresh_r, search_r, bind_ms, ping_ms,
     refresh_ms)
  in
  let helper_runs =
    List.init 5 (fun i ->
        helper_probe (Printf.sprintf "helper%d" i))
  in
  Printf.printf
    "bench268 helper median bind_ms=%.1f ping_load_ms=%.1f refresh_build_ms=%.1f\n%!"
    (median (List.map (fun (_, _, _, b, _, _) -> b) helper_runs))
    (median (List.map (fun (_, _, _, _, p, _) -> p) helper_runs))
    (median (List.map (fun (_, _, _, _, _, r) -> r) helper_runs));
  check "helper probe exact"
    (List.for_all
       (fun (p, r, s, _, _, _) ->
         p = Ok (Some [ "1"; "ok"; "pong" ])
         && r = Ok (Some [ "2"; "ok" ])
         && (match s with
             | Ok (Some ("3" :: "ok" :: "100" :: _)) -> true
             | _ -> false))
       helper_runs);
  (* daemon delegated create x5 + RSS + kill-9 *)
  let spawn_daemon file sock env_extra =
    let env =
      Array.append (Unix.environment ())
        (Array.of_list env_extra)
    in
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
  in
  let create_run tag env_extra =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn_daemon file sock
        ("OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" :: env_extra)
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected client ->
          ignore (Duck_serve.call client "ping" []);
          let t0 = Unix.gettimeofday () in
          let created =
            Duck_serve.call client "fts_create"
              [ "t_fts"; "t"; "body"; "unicode61" ]
          in
          let create_ms =
            (Unix.gettimeofday () -. t0) *. 1000.0
          in
          let search_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          ignore
            (Duck_serve.call client "row_put"
               [ "t"; "Tcreate268ryw"; "Tzzcreate268 body";
                 "I3" ]);
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate268"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          Unix.sleepf 0.5;
          let hwm = vm_kib "VmHWM:" pid in
          let helpers =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          let helper_rss =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vm_kib "VmRSS:" hp) ~default:0)
              0 helpers
          in
          let helper_hwm =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vm_kib "VmHWM:" hp) ~default:0)
              0 helpers
          in
          Printf.printf
            "bench268 create-%s create_ms=%.1f daemon VmHWM=%sKiB helpers=%d helper_VmRSS=%dKiB helper_VmHWM=%dKiB tree_KiB=%d peak_tree_KiB=%d\n%!"
            tag create_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss helper_hwm
            (Option.value hwm ~default:0 + helper_rss)
            (Option.value hwm ~default:0 + helper_hwm);
          Duck_serve.close_client client;
          (created, search_ok, ryw_ok, create_ms, file)
      | _ -> (Error (D.classified D.Other_error "connect"),
              false, false, 0.0, file)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let gc_configs =
    match Sys.getenv_opt "DUCK268_OVERLAP_AB" with
    | Some "1" ->
        [ ("overlap-on", "", ""); ("overlap-off", "off", "") ]
    | _ -> (
        match Sys.getenv_opt "DUCK268_GC_AB" with
        | Some "1" ->
        [ ("gc64k40", "65536", "40");
          ("gc128k40", "131072", "40");
          ("gc256k80", "262144", "80");
          ("gc128k20", "131072", "20") ]
        | _ -> [ ("create", "", "") ])
  in
  let per_config =
    List.map (fun cfg -> (cfg, ref [])) gc_configs
  in
  for rep = 0 to 4 do
    List.iter
      (fun ((tag, minor, overhead), runs) ->
        let env =
          if minor = "" then []
          else if minor = "off" then
            [ "OPENCODE_DUCK_FTS_BUILD_OVERLAP=off" ]
          else
            [ "OPENCODE_DUCK_FTS_GC_MINOR=" ^ minor;
              "OPENCODE_DUCK_FTS_GC_OVERHEAD=" ^ overhead ]
        in
        let run =
          create_run (Printf.sprintf "%s%d" tag rep) env
        in
        runs := run :: !runs)
      per_config
  done;
  List.iter
    (fun ((tag, _, _), runs) ->
      Printf.printf
        "bench268 create-%s median_ms=%.1f reps=5\n%!" tag
        (median
           (List.map (fun (_, _, _, ms, _) -> ms) !runs)))
    per_config;
  let create_runs =
    List.concat_map (fun (_, runs) -> !runs) per_config
  in
  check "fts_create delegated + ryw exact"
    (List.for_all
       (fun (created, search_ok, ryw_ok, _, _) ->
         created = Ok [] && search_ok && ryw_ok)
       create_runs);

  (* phase268 probe: daemon commit ack + warm-helper
     second create decomposition *)
  let probe_file = Filename.concat dir "probe.duck" in
  copy_file duck_file probe_file;
  let probe_sock = Filename.concat dir "probe.sock" in
  let probe_pid =
    spawn_daemon probe_file probe_sock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=5000" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists probe_sock));
  (match Duck_serve.connect_tagged probe_sock (Some probe_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       let timed label op args =
         let t0 = Unix.gettimeofday () in
         let r = Duck_serve.call client op args in
         Printf.printf "bench268 probe %s ms=%.1f ok=%b\n%!"
           label
           ((Unix.gettimeofday () -. t0) *. 1000.0)
           (match r with Ok _ -> true | Error _ -> false);
         r
       in
       for i = 0 to 4 do
         ignore
           (timed
              (Printf.sprintf "row_put%d" i)
              "row_put"
              [ "t";
                "Tprobe" ^ string_of_int i;
                "Tprobe body"; "I1" ])
       done;
       ignore
         (timed "fts_create1" "fts_create"
            [ "t_fts"; "t"; "body"; "unicode61" ]);
       for i = 5 to 7 do
         ignore
           (timed
              (Printf.sprintf "row_put%d" i)
              "row_put"
              [ "t";
                "Tprobe" ^ string_of_int i;
                "Tprobe body"; "I1" ])
       done;
       ignore
         (timed "fts_create2-warm" "fts_create"
            [ "t_fts2"; "t"; "body"; "unicode61" ]);
       ignore
         (timed "fts_search" "fts_search"
            [ "t_fts"; phrase; "100" ]);
       Duck_serve.close_client client
   | _ -> check "probe daemon connect" false);
  Unix.kill probe_pid Sys.sigkill;
  ignore (Unix.waitpid [] probe_pid);

  (* phase268: overlapped create survives daemon
     restart; sidecar trust upgraded to the
     post-commit stat, search exact *)
  let probe2_sock = Filename.concat dir "probe2.sock" in
  let probe2_pid =
    spawn_daemon probe_file probe2_sock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=5000" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists probe2_sock));
  (match
     Duck_serve.connect_tagged probe2_sock (Some probe_file)
   with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       let t0 = Unix.gettimeofday () in
       let search_r =
         Duck_serve.call client "fts_search"
           [ "t_fts"; phrase; "100" ]
       in
       Printf.printf
         "bench268 probe restart-first-search ms=%.1f\n%!"
         ((Unix.gettimeofday () -. t0) *. 1000.0);
       check "overlapped create search exact after restart"
         (match search_r with
          | Ok ("100" :: _) -> true
          | _ -> false);
       check "re-create existing index idempotent"
         (Duck_serve.call client "fts_create"
            [ "t_fts"; "t"; "body"; "unicode61" ]
          = Ok []);
       check "create bad column errors, registry clean"
         (match
            Duck_serve.call client "fts_create"
              [ "bad_fts"; "t"; "nope"; "unicode61" ]
          with
          | Error _ -> true
          | Ok _ -> false);
       check "create after bad column exact"
         (Duck_serve.call client "fts_create"
            [ "bad_fts"; "t"; "body"; "unicode61" ]
          = Ok []
          &&
          match
            Duck_serve.call client "fts_search"
              [ "bad_fts"; phrase; "100" ]
          with
          | Ok ("100" :: _) -> true
          | _ -> false);
       Duck_serve.close_client client
   | _ -> check "probe2 daemon connect" false);
  Unix.kill probe2_pid Sys.sigkill;
  ignore (Unix.waitpid [] probe2_pid);
  let kfile =
    match create_runs with
    | (_, _, _, _, f) :: _ -> f
    | [] -> failwith "no create run"
  in
  let kdb = diec (D.load_classified kfile) in
  check "acked fts_create survives kill -9"
    (match Duck_fts.defs kdb with
     | Ok defs -> List.exists (fun (n, _, _) -> n = "t_fts") defs
     | Error _ -> false);
  let kmgr = Duck_fts.create_manager kfile in
  check "acked ryw row searchable after kill -9"
    (match Duck_fts.search kmgr kdb "t_fts" "zzcreate268" 10 with
     | Ok (_, hits) -> List.length hits = 1
     | Error _ -> false);
  (* mixed tail: 4 readers row_get x200 + 2 writers
     row_put x50 (phase255 shape).  Fresh daemon per
     rep; DUCK268_MIXED_AB=1 interleaves gather
     pause 0 vs 1.5ms (OPENCODE_DUCK_GC_GATHER_MS). *)
  let mixed_configs =
    match Sys.getenv_opt "DUCK268_MIXED_AB" with
    | Some "1" -> [ ("gather0", "0"); ("gather15", "1.5") ]
    | _ -> [ ("mixed", "") ]
  in
  List.iter
    (fun rep ->
      List.iter
        (fun (tag, gather) ->
          let mfile =
            Filename.concat dir
              (Printf.sprintf "%s-%d.duck" tag rep)
          in
          copy_file emb_file mfile;
          copy_file (emb_file ^ ".ftsidx") (mfile ^ ".ftsidx");
          let msock =
            Filename.concat dir
              (Printf.sprintf "%s-%d.sock" tag rep)
          in
          let env =
            [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
            @ (if gather = "" then []
               else [ "OPENCODE_DUCK_GC_GATHER_MS=" ^ gather ])
          in
          let mpid = spawn_daemon mfile msock env in
          ignore
            (wait_until ~timeout_s:5.0
               (fun () -> Sys.file_exists msock));
          (match Duck_serve.connect_tagged msock (Some mfile) with
           | Duck_serve.Connected client ->
               ignore (Duck_serve.call client "ping" []);
               let lat_file w =
                 Filename.concat dir
                   (Printf.sprintf "lat-%s-%d-%d.txt" tag rep w)
               in
               let write_lats w lats =
                 let oc = open_out (lat_file w) in
                 List.iter
                   (fun ms -> Printf.fprintf oc "%.3f\n" ms)
                   lats;
                 close_out oc
               in
               let read_lats ws =
                 let all = ref [] in
                 List.iter
                   (fun w ->
                     try
                       let ic = open_in (lat_file w) in
                       (try
                          while true do
                            all :=
                              float_of_string (input_line ic)
                              :: !all
                          done
                        with End_of_file -> close_in ic)
                     with Sys_error _ -> ())
                   ws;
                 let a =
                   Array.of_list (List.sort compare !all)
                 in
                 let pct q =
                   if Array.length a = 0 then 0.
                   else
                     a.(min (Array.length a - 1)
                          (int_of_float
                             (q *. float_of_int
                                    (Array.length a))))
                 in
                 (Array.length a, pct 0.5, pct 0.95, pct 0.99,
                  pct 1.0)
               in
               let fork_clients n f =
                 let t0 = Unix.gettimeofday () in
                 let pids =
                   List.init n (fun w ->
                       match Unix.fork () with
                       | 0 ->
                           (match
                              Duck_serve.connect_tagged msock
                                (Some mfile)
                            with
                            | Duck_serve.Connected c ->
                                let ok = f w c in
                                Duck_serve.close_client c;
                                exit (if ok then 0 else 1)
                            | _ -> exit 2)
                       | pid -> pid)
                 in
                 let ok =
                   List.for_all
                     (fun pid ->
                       match Unix.waitpid [] pid with
                       | _, Unix.WEXITED 0 -> true
                       | _ -> false)
                     pids
                 in
                 (ok, (Unix.gettimeofday () -. t0) *. 1000.0)
               in
               let row_get c k =
                 Duck_serve.call c "row_get"
                   [ "t"; "1"; "id"; "T" ^ k ]
               in
               let ok_m, wall_m =
                 fork_clients 6 (fun w c ->
                     let ok = ref true in
                     let lats = ref [] in
                     if w < 4 then begin
                       for i = 0 to 199 do
                         let t0 = Unix.gettimeofday () in
                         (match
                            row_get c
                              (key_of
                                 ((w * 200 + i) * 37 mod 10000))
                          with
                          | Ok _ -> ()
                          | Error _ -> ok := false);
                         lats :=
                           (Unix.gettimeofday () -. t0) *. 1000.0
                           :: !lats
                       done;
                       write_lats w !lats
                     end
                     else begin
                       for i = 0 to 49 do
                         let t0 = Unix.gettimeofday () in
                         (match
                            Duck_serve.call c "row_put"
                              [ "t";
                                "T"
                                ^ Printf.sprintf "m%d-%d-%d"
                                    rep (w - 4) i;
                                "Tconcurrent write body";
                                "I" ^ string_of_int i ]
                          with
                          | Ok _ -> ()
                          | Error _ -> ok := false);
                         lats :=
                           (Unix.gettimeofday () -. t0) *. 1000.0
                           :: !lats
                       done;
                       write_lats w !lats
                     end;
                     !ok)
               in
               let n_m, m50, m95, m99, mmax =
                 read_lats [ 0; 1; 2; 3 ]
               in
               let _n_w, mw50, mw95, mw99, mwmax =
                 read_lats [ 4; 5 ]
               in
               Printf.printf
                 "bench268 mixed-%s rep%d wall_ms=%.1f reader n=%d p50_ms=%.3f p95_ms=%.3f p99_ms=%.3f max_ms=%.3f writer p50_ms=%.3f p95_ms=%.3f p99_ms=%.3f max_ms=%.3f ok=%b\n%!"
                 tag rep wall_m n_m m50 m95 m99 mmax mw50 mw95
                 mw99 mwmax ok_m;
               check
                 (Printf.sprintf "mixed-%s rep%d acked" tag rep)
                 (ok_m && n_m = 800);
               check
                 (Printf.sprintf
                    "mixed-%s rep%d reader p95 under 25ms" tag
                    rep)
                 (m95 < 25.0);
               check
                 (Printf.sprintf
                    "mixed-%s rep%d writer max under 600ms" tag
                    rep)
                 (mwmax < 600.0);
               (match Duck_serve.call client "commit_stats" [] with
                | Ok fields ->
                    Printf.printf
                      "bench268 commit_stats-%s rep%d %s\n%!" tag
                      rep (String.concat " " fields)
                | Error _ -> ());
               (* acked mixed writes exact after the run *)
               check
                 (Printf.sprintf
                    "mixed-%s rep%d ryw exact" tag rep)
                 (match
                    row_get client
                      (Printf.sprintf "m%d-1-49" rep)
                  with
                  | Ok (_ :: _) -> true
                  | _ -> false);
               Duck_serve.close_client client
           | _ ->
               check
                 (Printf.sprintf "mixed-%s rep%d connect" tag
                    rep)
                 false);
          Unix.kill mpid Sys.sigkill;
          ignore (Unix.waitpid [] mpid))
        mixed_configs)
    [ 0; 1; 2 ];
  Printf.printf "phase268 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

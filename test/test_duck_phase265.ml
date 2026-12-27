(* Phase 265 probe/bench: build + churn reload.
   Synthetic 20000-row shape as phase251-264. *)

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
      (Printf.sprintf "duck265-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench265 %s median_ms=%.3f reps=%d\n%!" label
    med reps;
  med

let bench_alloc label reps f =
  let minor0, _, _ = Gc.counters () in
  let med = bench label reps f in
  let minor1, _, _ = Gc.counters () in
  Printf.printf "bench265 %s minor_words_per_rep=%.0f\n%!" label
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
  check "docs phase265 section present"
    (contains duck_doc "第二百六十五阶段");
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
  Printf.printf "bench265 base_file_bytes=%d\n%!"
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
  Printf.printf "bench265 sidecar_bytes=%d\n%!"
    (Unix.stat (emb_file ^ ".ftsidx")).Unix.st_size;
  (*守成: first / repeat / ryw embedded; first
     on a fresh load so the sidecar trust-stat
     path is the one measured *)
  let fdb = diec (D.load_classified emb_file) in
  let first_ms =
    bench "fts embedded first search (fresh manager)" 9 (fun () ->
        let mgr = Duck_fts.create_manager emb_file in
        match Duck_fts.search mgr fdb "t_fts" phrase 100 with
        | Ok (_, hits) -> List.length hits
        | Error e -> failwith e.D.message)
  in
  check "embedded first under 200ms (loose)" (first_ms < 200.0);
  let pmgr = Duck_fts.create_manager emb_file in
  ignore (diec (Duck_fts.refresh pmgr edb "t_fts"));
  let repeat_ms =
    bench "fts embedded repeat search" 9 (fun () ->
        match Duck_fts.search pmgr edb "t_fts" phrase 100 with
        | Ok (_, hits) -> List.length hits
        | Error e -> failwith e.D.message)
  in
  check "embedded repeat under 50ms (loose)" (repeat_ms < 50.0);
  (* ryw embedded on a separate copy *)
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
        let tok = Printf.sprintf "zzryw265x%d" !ryw_ctr in
        must
          (D.insert_classified rdb "t"
             [ D.Text ("ryw" ^ string_of_int !ryw_ctr);
               D.Text (tok ^ " body"); D.Int 1L ]);
        match Duck_fts.search rmgr rdb "t_fts" tok 10 with
        | Ok (_, hits) -> List.length hits
        | Error e -> failwith e.D.message)
  in
  check "embedded ryw under 50ms (loose)" (ryw_ms < 50.0);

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
  ignore
    (bench_alloc "fold streaming count" 9 (fun () ->
         diec
           (D.fold_rows_streaming_classified edb "t" 0
              (fun acc _ -> acc + 1))));
  let span_scratch = Array.make 4096 0 in
  let span_tok_d = Array.make 4096 0 in
  ignore
    (bench_alloc "fold+ascii_group C count" 9 (fun () ->
         diec
           (D.fold_rows_streaming_classified edb "t" 0
              (fun acc row ->
                Duck_fts.ascii_group
                  (match row with
                   | [ _; D.Text b; _ ] -> b
                   | _ -> "")
                  span_scratch span_tok_d;
                acc + span_scratch.(0)))));
  ignore
    (bench_alloc "ascii_group C same body x20000" 9 (fun () ->
         let b = body_of 7 in
         let acc = ref 0 in
         for _ = 1 to 20000 do
           Duck_fts.ascii_group b span_scratch span_tok_d;
           acc := !acc + span_scratch.(0)
         done;
         !acc));
  ignore
    (bench_alloc "fold+tokenize span count" 9 (fun () ->
         diec
           (D.fold_rows_streaming_classified edb "t" 0
              (fun acc row ->
                let n = ref acc in
                Duck_fts.tokenize_emit_span tokenizer
                  (match row with
                   | [ _; D.Text b; _ ] -> b
                   | _ -> "")
                  (fun _ -> incr n)
                  (fun _ _ _ _ _ -> incr n);
                !n))));
  let all_rows =
    diec
      (D.fold_rows_classified edb "t" [] (fun acc row ->
           row :: acc))
    |> List.rev
  in
  ignore
    (bench_alloc "add_doc direct preloaded rows" 5 (fun () ->
         let idx =
           Duck_fts.empty_index ~docs_hint:n_rows
             ~postings_hint:n_rows "t_fts" "t" [ "body" ]
             tokenizer
         in
         idx.Duck_fts.rows_lazy <- true;
         idx.Duck_fts.build_hint <- n_rows;
         List.iteri
           (fun i row ->
             ignore
               (Duck_fts.add_doc idx
                  (Printf.sprintf "key%06d" i) i row [ 1 ]))
           all_rows;
         idx));
  Duck_fts.build_group_c_enabled := false;
  ignore (bench_alloc "sync fresh C-group OFF" 5 sync_fresh);
  Duck_fts.build_group_c_enabled := true;
  ignore (bench_alloc "sync fresh C-group ON" 5 sync_fresh);
  Duck_fts.build_group_c_enabled := false;
  ignore (bench_alloc "sync fresh C-group OFF2" 5 sync_fresh);
  Duck_fts.build_group_c_enabled := true;
  ignore (bench_alloc "sync fresh (no encode/persist)" 5 sync_fresh);
  let built_idx = sync_fresh () in
  ignore
    (bench_alloc "encode blob" 9 (fun () ->
         Duck_fts.encode_index_blob built_idx));
  (* direct C encode probe: one common-token cell *)
  let cell_buf = Array.make 90000 0 in
  let at = ref 0 in
  for did = 0 to 19999 do
    cell_buf.(!at) <- Duck_fts.pack_header did 4;
    cell_buf.(!at + 1) <- Duck_fts.pack_header 0 2;
    cell_buf.(!at + 2) <- 3;
    cell_buf.(!at + 3) <- 11;
    at := !at + 4
  done;
  let enc_out = Bytes.create 300000 in
  ignore
    (bench_alloc "encode_entries C common cell" 9 (fun () ->
         Duck_fts.encode_entries cell_buf !at 20000 enc_out 0
           (Bytes.length enc_out)));
  (match Hashtbl.find_opt built_idx.Duck_fts.postings "database" with
   | Some cell ->
       Printf.printf
         "bench265 database cell p_len=%d p_count=%d buf=%d c_result=%d\n%!"
         cell.Duck_fts.p_len cell.Duck_fts.p_count
         (Array.length cell.Duck_fts.p_buf)
         (Duck_fts.encode_entries cell.Duck_fts.p_buf
            cell.Duck_fts.p_len cell.Duck_fts.p_count
            (Bytes.create 400000) 0 400000)
   | None -> Printf.printf "bench265 no database cell\n%!");
  let token_out = Bytes.create 3000000 in
  ignore
    (bench_alloc "encode token loop C all cells" 9 (fun () ->
         let out = token_out in
         let pos = ref 0 in
         Hashtbl.iter
           (fun token cell ->
             Bytes.blit_string token 0 out !pos
               (String.length token);
             pos := !pos + String.length token;
             let r =
               Duck_fts.encode_entries cell.Duck_fts.p_buf
                 cell.Duck_fts.p_len cell.Duck_fts.p_count out
                 !pos (Bytes.length out)
             in
             if r < 0 then failwith "c encode shape";
             pos := r)
           built_idx.Duck_fts.postings;
         !pos));
  let gc0 = Gc.get () in
  Gc.set { gc0 with Gc.minor_heap_size = 4194304;
                     Gc.space_overhead = 1000 };
  ignore
    (bench_alloc "encode blob GC huge" 9 (fun () ->
         Duck_fts.encode_index_blob built_idx));
  ignore (bench_alloc "sync fresh GC huge" 5 sync_fresh);
  Gc.set gc0;
  ignore
    (bench_alloc "encode sort tokens 20k" 9 (fun () ->
         let arr =
           Array.init 20010 (fun i ->
               (Printf.sprintf "row%d" i, `Lazy (0, 0)))
         in
         Duck_fts.sort_token_array arr));
  ignore
    (bench_alloc "encode docs hex loop 20k" 9 (fun () ->
         let out = Bytes.create 400000 in
         let pos = ref 0 in
         for _ = 0 to 19999 do
           let key =
             "0123456789abcdef0123456789abcdef#0"
           in
           for i = 0 to 15 do
             Bytes.unsafe_set out (!pos + i)
               (Char.chr
                  ((Duck_fts.hex_val_table.(
                      Char.code key.[2 * i])
                    lsl 4)
                   lor
                   Duck_fts.hex_val_table.(
                     Char.code key.[2 * i + 1])))
           done;
           pos := !pos + 20
         done;
         !pos));
  ignore
    (bench_alloc "persist only (re-encode+write)" 9 (fun () ->
         Duck_fts.persist pmgr));
  (* churn shapes *)
  let churn_build label ~index ~body =
    let f = Filename.concat dir (label ^ ".duck") in
    if index then copy_file duck_file f
    else begin
      let d0 = D.open_db () in
      must (D.create_table_classified d0 "t" [ "id"; "body"; "n" ]);
      for i = 0 to n_rows - 1 do
        must
          (D.insert_classified d0 "t"
             [ D.Text (key_of i); D.Text (body_of i);
               D.Int (Int64.of_int i) ])
      done;
      must (D.save_classified d0 f)
    end;
    let cdb = diec (D.load_classified f) in
    for _rep = 1 to 2 do
      for i = 0 to 1999 do
        must (D.insert_classified cdb "t"
          [ D.Text (Printf.sprintf "y%08d" i);
            D.Text (body i); D.Int (Int64.of_int i) ])
      done;
      must (D.save_classified cdb f);
      for i = 0 to 1999 do
        if index then
          ignore (diec (D.delete_by_key_classified cdb "t" "id"
            (D.Text (Printf.sprintf "y%08d" i))))
        else
          ignore
            (diec
               (D.delete_where_classified cdb "t" (fun row ->
                    match row with
                    | D.Text id :: _ ->
                        id = Printf.sprintf "y%08d" i
                    | _ -> false)))
      done;
      must (D.save_classified cdb f)
    done;
    Printf.printf "bench265 %s file_bytes=%d\n%!" label
      (Unix.stat f).Unix.st_size;
    f
  in
  let churn_file =
    churn_build "churn" ~index:true ~body:body_of
  in
  let reload_ms =
    bench_alloc "reload after churn" 9 (fun () ->
        let db_re = diec (D.load_classified churn_file) in
        if D.table_row_count db_re "t" <> n_rows then
          failwith "reload count")
  in
  check "reload after churn under 120ms (loose)"
    (reload_ms < 120.0);
  let churn_noidx =
    churn_build "churn-noidx" ~index:false ~body:body_of
  in
  ignore
    (bench_alloc "reload churn no-index" 9 (fun () ->
         diec (D.load_classified churn_noidx)));
  let churn_small =
    churn_build "churn-small" ~index:true
      ~body:(fun i -> Printf.sprintf "s%d" i)
  in
  ignore
    (bench_alloc "reload churn small-body" 9 (fun () ->
         diec (D.load_classified churn_small)));
  (* tail shapes *)
  let tail_shape label build =
    let f = Filename.concat dir (label ^ ".duck") in
    copy_file duck_file f;
    let d = diec (D.load_classified f) in
    build d;
    must (D.save_classified d f);
    ignore
      (bench_alloc ("reload " ^ label) 9 (fun () ->
           diec (D.load_classified f)))
  in
  tail_shape "tail-insert2000" (fun d ->
      for i = 0 to 1999 do
        must (D.insert_classified d "t"
          [ D.Text (Printf.sprintf "y%08d" i);
            D.Text (body_of i); D.Int (Int64.of_int i) ])
      done);
  tail_shape "tail-delete2000" (fun d ->
      for i = 0 to 1999 do
        ignore (diec (D.delete_by_key_classified d "t" "id"
          (D.Text (key_of i))))
      done);
  (* ---- phase265 semantics ---- *)
  check "token hash span = string, folded"
    (Duck_fts.token_hash_of_span "xxDataBase cache" 2 8
     = Duck_fts.token_hash_of_string "database"
     && Duck_fts.token_hash_of_string ""
        = Duck_fts.token_hash_of_span "abc" 0 0
     && Duck_fts.token_hash_of_string "a"
        <> Duck_fts.token_hash_of_string "b");
  check "sort_token_array = List.sort (20k shape)"
    (let toks =
       List.init 20010 (fun i ->
           ( (if i mod 997 = 0 then ""
              else if i mod 7 = 0 then
                Printf.sprintf "row%d" (i / 7)
              else Printf.sprintf "tok%05d" i),
             i ))
     in
     let sorted =
       Duck_fts.sort_token_array (Array.of_list toks)
     in
     Array.to_list sorted
     = List.sort (fun (a, _) (b, _) -> String.compare a b)
         toks);
  (* C grouping on/off: identical encode blob over
     mixed docs (uppercase, digits, duplicates,
     non-ASCII fallback, CJK, long distinct run) *)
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
  (* multi-column encode: general-loop fallback *)
  let mc_file = Filename.concat dir "multicol.duck" in
  let mcdb = D.open_db () in
  must
    (D.create_table_classified mcdb "t" [ "id"; "body"; "n" ]);
  for i = 0 to 99 do
    must
      (D.insert_classified mcdb "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified mcdb mc_file);
  (match
     Duck_fts.create_with_tokenizer mcdb "mc_fts" "t"
       "id,body" "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "multicol fts create");
  must (D.save_classified mcdb mc_file);
  let mcmgr = Duck_fts.create_manager mc_file in
  ignore (diec (Duck_fts.refresh mcmgr mcdb "mc_fts"));
  check "multi-col encode/search exact"
    (match Duck_fts.search mcmgr mcdb "mc_fts" phrase 100 with
     | Ok (_, hits) -> List.length hits = 100
     | Error _ -> false);
  (* churn reload exactness *)
  let churn_re = diec (D.load_classified churn_file) in
  check "churn reload count/lookup exact"
    (D.table_row_count churn_re "t" = n_rows
     && (match
           D.lookup_by_classified churn_re "t" "id"
             (D.Text (key_of 12345))
         with
         | Ok [ [ _; D.Text b; _ ] ] -> b = body_of 12345
         | _ -> false)
     && (match
           D.lookup_by_classified churn_re "t" "id"
             (D.Text "y00000042")
         with
         | Ok [] -> true
         | _ -> false));
  (* interleaved insert/delete/insert same key,
     watched table, reload exact *)
  let inter_file = Filename.concat dir "inter.duck" in
  copy_file duck_file inter_file;
  let idb = diec (D.load_classified inter_file) in
  D.watch_table_changes idb "t";
  for i = 0 to 99 do
    must
      (D.insert_classified idb "t"
         [ D.Text (Printf.sprintf "z%03d" i);
           D.Text "interleave one"; D.Int 1L ])
  done;
  must (D.save_classified idb inter_file);
  for i = 0 to 99 do
    ignore
      (diec
         (D.delete_by_key_classified idb "t" "id"
            (D.Text (Printf.sprintf "z%03d" i))))
  done;
  must (D.save_classified idb inter_file);
  for i = 0 to 99 do
    must
      (D.insert_classified idb "t"
         [ D.Text (Printf.sprintf "z%03d" i);
           D.Text "interleave two"; D.Int 2L ])
  done;
  must (D.save_classified idb inter_file);
  let inter_re = diec (D.load_classified inter_file) in
  check "interleaved ins/del/ins reload exact"
    (D.table_row_count inter_re "t" = n_rows + 100
     && (match
           D.lookup_by_classified inter_re "t" "id"
             (D.Text "z042")
         with
         | Ok [ [ _; D.Text b; D.Int n ] ] ->
             b = "interleave two" && n = 2L
         | _ -> false));
  (* no-index skip-rows: batch + single-frame
     inserts reload with exact row content *)
  let skip_file = Filename.concat dir "skip.duck" in
  let sdb0 = D.open_db () in
  must (D.create_table_classified sdb0 "t" [ "id"; "body"; "n" ]);
  must
    (D.insert_classified sdb0 "t"
       [ D.Text "base"; D.Text "base body"; D.Int 0L ]);
  must (D.save_classified sdb0 skip_file);
  let sdb = diec (D.load_classified skip_file) in
  for i = 0 to 199 do
    must
      (D.insert_classified sdb "t"
         [ D.Text (Printf.sprintf "s%03d" i);
           D.Text (body_of i); D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified sdb skip_file);
  must
    (D.insert_classified sdb "t"
       [ D.Text "single"; D.Text "single frame body";
         D.Int 7L ]);
  must (D.save_classified sdb skip_file);
  let skip_re = diec (D.load_classified skip_file) in
  let skip_rows =
    diec
      (D.fold_rows_classified skip_re "t" [] (fun acc row ->
           row :: acc))
  in
  check "skip-rows reload exact content"
    (D.table_row_count skip_re "t" = 202
     && List.exists
          (fun row ->
            row
            = [ D.Text "s042"; D.Text (body_of 42);
                D.Int 42L ])
          skip_rows
     && List.exists
          (fun row ->
            row
            = [ D.Text "single";
                D.Text "single frame body"; D.Int 7L ])
          skip_rows);
  (* kv delete+insert batch reload *)
  let kv_file = Filename.concat dir "kv.duck" in
  let kvdb = D.open_db () in
  ignore (D.kv_init kvdb);
  must (D.kv_set_classified kvdb ~now_ms:1000L "a" "1");
  must (D.save_classified kvdb kv_file);
  let kvd = diec (D.load_classified kv_file) in
  ignore (diec (D.kv_delete_classified kvd "a"));
  must (D.kv_set_classified kvd ~now_ms:2000L "new" "n");
  must (D.save_classified kvd kv_file);
  let kv_re = diec (D.load_classified kv_file) in
  Printf.printf "bench265 kv new=%s a=%s\n%!"
    (Option.value (diec (D.kv_get_classified kv_re "new"))
       ~default:"none")
    (Option.value (diec (D.kv_get_classified kv_re "a"))
       ~default:"none");
  check "kv delete+insert reload exact"
    (diec (D.kv_get_classified kv_re "new") = Some "n"
     && diec (D.kv_get_classified kv_re "a") = None);
  (* daemon delegated create, GC A/B via env knobs *)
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
    let pid = spawn_daemon file sock env_extra in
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
               [ "t"; "Tcreate265ryw"; "Tzzcreate265 body";
                 "I3" ]);
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate265"; "10" ]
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
            "bench265 create-%s create_ms=%.1f daemon VmHWM=%sKiB helpers=%d helper_VmRSS=%dKiB helper_VmHWM=%dKiB tree_KiB=%d peak_tree_KiB=%d\n%!"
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
    match Sys.getenv_opt "DUCK265_GC_AB" with
    | Some "1" ->
        [ ("gc64k20", "65536", "20");
          ("gc64k40", "65536", "40");
          ("gc64k30", "65536", "30") ]
    | _ -> [ ("createon", "", "") ]
  in
  let all_create = ref [] in
  let per_config =
    List.map (fun cfg -> (cfg, ref [])) gc_configs
  in
  (* interleaved reps so machine drift hits every
     GC config alike *)
  for rep = 0 to 4 do
    List.iter
      (fun ((tag, minor, overhead), runs) ->
        let env =
          [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
          @ (if minor = "" then []
             else
               [ "OPENCODE_DUCK_FTS_GC_MINOR=" ^ minor;
                 "OPENCODE_DUCK_FTS_GC_OVERHEAD=" ^ overhead ])
        in
        let run =
          create_run (Printf.sprintf "%s%d" tag rep) env
        in
        runs := run :: !runs;
        all_create := run :: !all_create)
      per_config
  done;
  List.iter
    (fun ((tag, _, _), runs) ->
      Printf.printf
        "bench265 create-%s median_ms=%.1f reps=5\n%!" tag
        (median
           (List.map (fun (_, _, _, ms, _) -> ms) !runs)))
    per_config;
  check "fts_create delegated + ryw exact"
    (List.for_all
       (fun (created, search_ok, ryw_ok, _, _) ->
         created = Ok [] && search_ok && ryw_ok)
       !all_create);
  let kfile =
    match !all_create with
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
    (match Duck_fts.search kmgr kdb "t_fts" "zzcreate265" 10 with
     | Ok (_, hits) -> List.length hits = 1
     | Error _ -> false);
  Printf.printf "phase265 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Phase 260: build / read-your-writes / reload
   (watched change feed + incremental FTS sync,
   helper refresh-in-place, span tokenize
   grouping, row-key scratch, fingerprint cursor,
   known-compact encode keys, replay fast
   prepare for overlay-resident keyed frames).
   Same synthetic 20000-row shape as phase251-259
   (id index, ~200B bodies, FTS on body);
   bench260 lines are median-of-reps where
   repeated, checks are semantic / loose only.
   Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe
     test/test_duck_phase260.exe *)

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
      (Printf.sprintf "duck260-%s-%d" label (Unix.getpid ()))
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

let vmhwm_kib pid = vm_kib "VmHWM:" pid
let vmrss_kib pid = vm_kib "VmRSS:" pid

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
  Printf.printf "bench260 %s median_ms=%.3f reps=%d\n%!" label
    med reps;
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
  check "docs phase260 section present"
    (contains duck_doc "第二百六十阶段");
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

  (* ---- span emit equals tokenize_with, hash exact ---- *)
  let texts =
    [ ""; "Hello WORLD row123"; "a b  c\td\ne";
      "DATABASE Cache SESSION"; "caf\xc3\xa9 DATABASE";
      "ab\xe4\xb8\xad\xe6\x96\x87cd";
      "a\xcc\x81b c"; "\xcc\x81 standalone";
      "ABC\xe4\xb8\xadDEF ghi"; "running runs runner";
      "MiXeD123 CaSe456 end";
      String.init 500 (fun i ->
          Char.chr (32 + (i * 37 mod 95))) ]
  in
  let tok_of_spec spec =
    match Duck_fts.tokenizer_of_string spec with
    | Ok t -> t
    | Error e -> failwith e.D.message
  in
  check "tokenize_emit_span equals tokenize_with (all tokenizers)"
    (List.for_all
       (fun spec ->
         let tokenizer = tok_of_spec spec in
         List.for_all
           (fun text ->
             let emitted = ref [] in
             let hash_ok = ref true in
             Duck_fts.tokenize_emit_span tokenizer text
               (fun t -> emitted := t :: !emitted)
               (fun text lo hi hash has_upper ->
                 let token =
                   Duck_fts.materialize_span text lo hi
                     has_upper
                 in
                 if
                   hash
                   <> Duck_fts.token_hash_of_string token
                 then hash_ok := false;
                 emitted := token :: !emitted);
             !hash_ok
             && List.rev !emitted
                = Duck_fts.tokenize_with tokenizer text)
           texts)
       [ "unicode61"; "porter unicode61";
         "unicode61 remove_diacritics 0";
         "unicode61 remove_diacritics 2"; "ascii";
         "trigram" ]);

  (* ---- watched change feed ---- *)
  let dir = tmpdir "bench" in
  let feed_file = Filename.concat dir "feed.duck" in
  let fdb = D.open_db () in
  must (D.create_table_classified fdb "t" [ "id"; "body" ]);
  (match D.create_index fdb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  D.watch_table_changes fdb "t";
  let seq0 = D.change_seq fdb in
  must
    (D.insert_classified fdb "t"
       [ D.Text "a"; D.Text "alpha body" ]);
  must
    (D.insert_classified fdb "t"
       [ D.Text "b"; D.Text "beta body" ]);
  ignore
    (diec
       (D.update_by_key_classified fdb "t" "id" (D.Text "a")
          (fun _ -> [ D.Text "a"; D.Text "alpha2 body" ])));
  ignore
    (diec
       (D.delete_by_key_classified fdb "t" "id" (D.Text "b")));
  check "watched feed records insert/update/delete"
    (match D.changes_since fdb seq0 with
     | Ok changes ->
         List.map
           (fun c ->
             ( c.D.ch_table,
               Option.is_some c.D.ch_old,
               Option.is_some c.D.ch_new ))
           changes
         = [ ("t", false, true); ("t", false, true);
             ("t", true, true); ("t", true, false) ]
     | Error () -> false);
  (* unwatched table does not record *)
  must (D.create_table_classified fdb "u" [ "id" ]);
  let seq1 = D.change_seq fdb in
  must (D.insert_classified fdb "u" [ D.Text "x" ]);
  check "unwatched table stays out of feed"
    (D.change_seq fdb = seq1);
  (* watched create invalidates watermarks *)
  D.watch_table_changes fdb "v";
  let seq2 = D.change_seq fdb in
  must (D.create_table_classified fdb "v" [ "id" ]);
  check "watched create invalidates watermark"
    (match D.changes_since fdb seq2 with
     | Error () -> true
     | Ok _ -> false);
  must (D.save_classified fdb feed_file);
  (* refresh replay records watched rows *)
  let rdb = diec (D.load_classified feed_file) in
  D.watch_table_changes rdb "t";
  let rseq = D.change_seq rdb in
  must
    (D.insert_classified fdb "t"
       [ D.Text "c"; D.Text "gamma body" ]);
  must (D.save_classified fdb feed_file);
  check "refresh_snapshot advances + records watched"
    (match D.refresh_snapshot_classified rdb feed_file with
     | Ok true -> (
         match D.changes_since rdb rseq with
         | Ok [ c ] ->
             c.D.ch_table = "t"
             && c.D.ch_old = None
             && c.D.ch_new
                = Some [ D.Text "c"; D.Text "gamma body" ]
             && D.table_row_count rdb "t" = 2
         | _ -> false)
     | _ -> false);

  (* ---- incremental sync semantics (small) ---- *)
  let inc_file = Filename.concat dir "inc.duck" in
  let idb = D.open_db () in
  must (D.create_table_classified idb "t" [ "id"; "body"; "n" ]);
  (match D.create_index idb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to 2999 do
    must
      (D.insert_classified idb "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  for _ = 1 to 3 do
    must
      (D.insert_classified idb "t"
         [ D.Text "dup"; D.Text "identical body text";
           D.Int 7L ])
  done;
  (match
     Duck_fts.create_with_tokenizer idb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "inc fts create");
  must (D.save_classified idb inc_file);
  let imgr = Duck_fts.create_manager inc_file in
  imgr.Duck_fts.drop_doc_rows <- true;
  let isearch q =
    match Duck_fts.search imgr idb "t_fts" q 100 with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let ids_of hits =
    List.map
      (fun (_, row) ->
        match row with D.Text id :: _ -> id | _ -> "?")
      hits
    |> List.sort compare
  in
  check "incremental base build exact"
    (List.length (isearch "identical") = 3
     && List.length (isearch "row150") = 1);
  (* insert ryw *)
  must
    (D.insert_classified idb "t"
       [ D.Text "zzinc"; D.Text "zzinc unique body";
         D.Int 1L ]);
  check "incremental insert ryw exact + winner row"
    (ids_of (isearch "zzinc") = [ "zzinc" ]);
  (match Duck_fts.stats imgr idb "t_fts" with
   | Ok st ->
       check "incremental stats added/persisted deferred"
         (st.Duck_fts.last_added = 1
          && st.Duck_fts.docs = 3004
          && not st.Duck_fts.persisted)
   | Error _ ->
       check "incremental stats added/persisted deferred" false);
  (* duplicate insert appends occurrence *)
  must
    (D.insert_classified idb "t"
       [ D.Text "dup"; D.Text "identical body text";
         D.Int 7L ]);
  check "incremental duplicate insert exact"
    (List.length (isearch "identical") = 4);
  (* delete unique: ordinals shift, winner rows exact *)
  ignore
    (diec
       (D.delete_by_key_classified idb "t" "id"
          (D.Text (key_of 150))));
  check "incremental delete exact + ord shift rows"
    (List.length (isearch "row150") = 0
     && ids_of (isearch "row151") = [ key_of 151 ]
     && ids_of (isearch "zzinc") = [ "zzinc" ]);
  (* replace via keyed update *)
  ignore
    (diec
       (D.update_by_key_classified idb "t" "id"
          (D.Text (key_of 200))
          (fun _ ->
            [ D.Text (key_of 200);
              D.Text "zzreplaced unique body"; D.Int 200L ])));
  check "incremental replace exact"
    (ids_of (isearch "zzreplaced") = [ key_of 200 ]
     && List.length (isearch "row200") = 0);
  (* duplicate delete falls back to full sync, exact *)
  ignore
    (diec
       (D.delete_where_classified idb "t" (fun row ->
            match row with
            | D.Text "dup" :: _ -> true
            | _ -> false)));
  check "duplicate delete fallback exact"
    (List.length (isearch "identical") = 0);
  (* large delta falls back, exact *)
  for i = 0 to 99 do
    must
      (D.insert_classified idb "t"
         [ D.Text (Printf.sprintf "bulk%d" i);
           D.Text "zzbulk unique body"; D.Int 2L ])
  done;
  check "large delta fallback exact"
    (List.length (isearch "zzbulk") = 100);
  (* cleared fingerprint: fresh manager re-diffs exact *)
  must (D.save_classified idb inc_file);
  must
    (D.insert_classified idb "t"
       [ D.Text "zzlast"; D.Text "zzlast unique body";
         D.Int 3L ]);
  ignore (isearch "zzlast");
  must (D.save_classified idb inc_file);
  let imgr2 = Duck_fts.create_manager inc_file in
  check "stale/cleared-fingerprint sidecar re-diff exact"
    (match Duck_fts.search imgr2 idb "t_fts" "zzlast" 10 with
     | Ok (_, hits) -> List.length hits = 1
     | Error _ -> false);

  (* ---- replay fast prepare: churn reload exact ---- *)
  let churn_file = Filename.concat dir "churn.duck" in
  let cdb0 = D.open_db () in
  must (D.create_table_classified cdb0 "t" [ "id"; "body"; "n" ]);
  (match D.create_index cdb0 "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified cdb0 "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified cdb0 churn_file);
  let cdb = diec (D.load_classified churn_file) in
  for _rep = 1 to 2 do
    for i = 0 to 1999 do
      must
        (D.insert_classified cdb "t"
           [ D.Text (Printf.sprintf "y%08d" i);
             D.Text (body_of i); D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified cdb churn_file);
    for i = 0 to 1999 do
      ignore
        (diec
           (D.delete_by_key_classified cdb "t" "id"
              (D.Text (Printf.sprintf "y%08d" i))))
    done;
    must (D.save_classified cdb churn_file)
  done;
  (* keyed update of overlay rows, replayed *)
  for i = 0 to 99 do
    must
      (D.insert_classified cdb "t"
         [ D.Text (Printf.sprintf "w%08d" i);
           D.Text "before body"; D.Int 1L ])
  done;
  must (D.save_classified cdb churn_file);
  for i = 0 to 99 do
    ignore
      (diec
         (D.update_by_key_classified cdb "t" "id"
            (D.Text (Printf.sprintf "w%08d" i))
            (fun _ ->
              [ D.Text (Printf.sprintf "w%08d" i);
                D.Text "after body"; D.Int 2L ])))
  done;
  must (D.save_classified cdb churn_file);
  let reload_ms =
    bench "reload after churn" 9 (fun () ->
        let db_re = diec (D.load_classified churn_file) in
        if D.table_row_count db_re "t" <> n_rows + 100 then
          failwith "reload count")
  in
  check "reload after churn under 120ms (loose)"
    (reload_ms < 120.0);
  let rdb2 = diec (D.load_classified churn_file) in
  check "churn reload rows exact (fast prepare)"
    (match
       D.select_all_classified rdb2 "t"
     with
     | Ok rows ->
         List.length rows = n_rows + 100
         && List.exists
              (fun row ->
                row
                = [ D.Text "w00000042"; D.Text "after body";
                    D.Int 2L ])
              rows
         && not
              (List.exists
                 (fun row ->
                   match row with
                   | D.Text id :: _ ->
                       String.length id > 0 && id.[0] = 'y'
                   | _ -> false)
                 rows)
     | Error _ -> false);

  (* ---- 20k shape build / ryw ---- *)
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
    bench "fts embedded build+persist (fresh manager)" 3
      (fun () ->
        (try Unix.unlink (emb_file ^ ".ftsidx")
         with Unix.Unix_error _ -> ());
        let mgr = Duck_fts.create_manager emb_file in
        diec (Duck_fts.refresh mgr edb "t_fts"))
  in
  check "embedded build under 900ms (loose)" (build_ms < 900.0);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "off";
  let emb_fresh q =
    let dbf = diec (D.load_classified emb_file) in
    match
      Duck_fts.search_embedded_weighted ~db_path:emb_file dbf
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let first_hits = emb_fresh phrase in
  check "embedded phrase count" (List.length first_hits = 100);
  ignore (bench "fts embedded first phrase" 9 (fun () -> emb_fresh phrase));
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "";
  let emb_search q =
    match
      Duck_fts.search_embedded_weighted ~db_path:emb_file edb
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  ignore (emb_search phrase);
  check "embedded repeat hits equal first"
    (emb_search phrase = first_hits);
  ignore
    (bench "fts embedded repeat phrase" 15 (fun () ->
         emb_search phrase));
  let ryw_ctr = ref 0 in
  let ryw_ms =
    bench "fts embedded ryw sync+search" 5 (fun () ->
        incr ryw_ctr;
        must
          (D.insert_classified edb "t"
             [ D.Text (Printf.sprintf "ryw%d" !ryw_ctr);
               D.Text "zzembryw260 unique body"; D.Int 1L ]);
        emb_search "zzembryw260")
  in
  check "embedded ryw under 50ms (loose)" (ryw_ms < 50.0);
  check "embedded ryw hits accumulate exact"
    (List.length (emb_search "zzembryw260") = 5);

  (* ---- daemon fts_create delegated + ryw + kill-9 ---- *)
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
               [ "t"; "Tcreate260ryw"; "Tzzcreate260 body";
                 "I3" ]);
          let ryw_t0 = Unix.gettimeofday () in
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate260"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          let ryw_ms = (Unix.gettimeofday () -. ryw_t0) *. 1000.0 in
          (* delete ryw through the helper refresh *)
          ignore
            (Duck_serve.call client "row_delete"
               [ "t"; "id"; "Tcreate260ryw" ]);
          let del_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate260"; "10" ]
            with
            | Ok ("0" :: _) -> true
            | _ -> false
          in
          ignore
            (Duck_serve.call client "row_put"
               [ "t"; "Tcreate260ryw"; "Tzzcreate260 body";
                 "I3" ]);
          let ryw2_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate260"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          Unix.sleepf 0.5;
          let hwm = vmhwm_kib pid in
          let helpers =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          let helper_rss =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vmrss_kib hp) ~default:0)
              0 helpers
          in
          Printf.printf
            "bench260 create-%s create_ms=%.1f ryw_ms=%.1f \
             daemon VmHWM=%sKiB helpers=%d \
             helper_VmRSS=%dKiB tree_KiB=%d\n%!"
            tag create_ms ryw_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss
            (Option.value hwm ~default:0 + helper_rss);
          Duck_serve.close_client client;
          ( created, search_ok, ryw_ok && del_ok && ryw2_ok,
            hwm, helper_rss, create_ms, ryw_ms, file )
      | _ -> (Error (D.classified D.Other_error "connect"),
              false, false, None, 0, 0.0, 0.0, file)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let create_ons =
    List.map
      (fun rep ->
        create_run
          (Printf.sprintf "createon%d" rep)
          [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ])
      [ 0; 1; 2 ]
  in
  check "fts_create delegated + ryw/delete exact x3"
    (List.for_all
       (fun (created, search_ok, ryw_ok, _, _, _, _, _) ->
         created = Ok [] && search_ok && ryw_ok)
       create_ons);
  let create_on_ms =
    median
      (List.map (fun (_, _, _, _, _, ms, _, _) -> ms) create_ons)
  in
  let ryw_on_ms =
    median
      (List.map (fun (_, _, _, _, _, _, ms, _) -> ms) create_ons)
  in
  Printf.printf
    "bench260 create-delegated median_ms=%.1f ryw_median_ms=%.1f reps=3\n%!"
    create_on_ms ryw_on_ms;
  check "fts_create delegated median under 1200ms (loose)"
    (create_on_ms < 1200.0);
  check "daemon ryw median under 100ms (loose)"
    (ryw_on_ms < 100.0);
  check "fts_create delegated daemon VmHWM under 32MiB (loose)"
    (List.for_all
       (fun (_, _, _, hwm, _, _, _, _) ->
         match hwm with Some kib -> kib < 32 * 1024 | None -> false)
       create_ons);
  check "fts_create helper VmRSS under 48MiB (loose)"
    (List.for_all
       (fun (_, _, _, _, helper_rss, _, _, _) ->
         helper_rss > 0 && helper_rss < 48 * 1024)
       create_ons);
  let kfile =
    match create_ons with
    | (_, _, _, _, _, _, _, f) :: _ -> f
    | [] -> failwith "no create run"
  in
  let kdb = diec (D.load_classified kfile) in
  check "acked fts_create survives kill -9"
    (match Duck_fts.defs kdb with
     | Ok defs -> List.exists (fun (n, _, _) -> n = "t_fts") defs
     | Error _ -> false);
  let kmgr = Duck_fts.create_manager kfile in
  check "acked ryw row searchable after kill -9"
    (match Duck_fts.search kmgr kdb "t_fts" "zzcreate260" 10 with
     | Ok (_, hits) -> List.length hits = 1
     | Error _ -> false);
  let c_off =
    create_run "createoff" [ "OPENCODE_DUCK_FTS_HELPER=off" ]
  in
  let (created, search_ok, ryw_ok, _off_hwm, _, _, _, _) =
    c_off
  in
  check "fts_create helper-off in-process exact"
    (created = Ok [] && search_ok && ryw_ok);

  Printf.printf "phase260 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

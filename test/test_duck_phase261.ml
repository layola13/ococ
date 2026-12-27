(* Phase 261: FTS build speed + burst process
   tree RSS (packed posting headers, cell cache,
   ASCII fast span tokenize, binary-digest doc
   keys, chunked encode ensure, no retained
   sidecar blob for materialized indexes, helper
   GC 64k/30).
   Same synthetic 20000-row shape as phase251-260
   (id index, ~200B bodies, FTS on body);
   bench261 lines are median-of-reps where
   repeated, checks are semantic / loose only.
   Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe
     test/test_duck_phase261.exe *)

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
      (Printf.sprintf "duck261-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench261 %s median_ms=%.3f reps=%d\n%!" label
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
  check "docs phase261 section present"
    (contains duck_doc "第二百六十一阶段");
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

  (* ---- packed header roundtrip at field bounds ---- *)
  check "pack_header roundtrip bounds"
    (List.for_all
       (fun (lo, hi) ->
         let w = Duck_fts.pack_header lo hi in
         Duck_fts.header_lo w = lo
         && Duck_fts.header_hi w = hi)
       [ (0, 0); (1, 2); (20000, 7); (0, 2147483647);
         (2147483647, 0); (2147483647, 2147483647);
         (123456, 789) ]);

  (* ---- ASCII fast span tokenize equals tokenize_with ---- *)
  let texts =
    [ ""; "Hello WORLD row123"; "a b  c\td\ne";
      "DATABASE Cache SESSION"; "caf\xc3\xa9 DATABASE";
      "ab\xe4\xb8\xad\xe6\x96\x87cd";
      "a\xcc\x81b c"; "\xcc\x81 standalone";
      "ABC\xe4\xb8\xadDEF ghi"; "running runs runner";
      "MiXeD123 CaSe456 end";
      "abc\xc3\xa9def ghi jkl";
      "hello \xe4\xb8\xad\xe6\x96\x87 world again";
      "\xe4\xb8\xad\xe6\x96\x87 abc def";
      "one two\xcc\x81 three four";
      "trailing run\xc3\xa9";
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

  (* ---- binary digest doc keys equal hex form ---- *)
  check "key_of_digest equals row_key_base#occ"
    (let scratch = ref Bytes.empty in
     let rows =
       [ [ D.Text "a"; D.Text "alpha body"; D.Int 1L ];
         [ D.Text "dup"; D.Text "identical"; D.Int 7L ];
         [ D.Null; D.Int (-42L); D.Text "" ];
         [ D.Text (String.make 300 'x') ] ]
     in
     List.for_all
       (fun row ->
         let digest =
           Duck_fts.row_key_digest_gen scratch row
         in
         List.for_all
           (fun occ ->
             Duck_fts.key_of_digest digest occ
             = Duck_fts.row_key_base row ^ "#"
               ^ string_of_int occ)
           [ 0; 1; 9; 10; 123; 20000 ])
       rows);

  let dir = tmpdir "bench" in

  (* ---- packed postings semantics: multi-column,
     phrase/prefix/NEAR, delete + cell-cache
     resurrection, sidecar roundtrip ---- *)
  let sem_file = Filename.concat dir "sem.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "docs" [ "id"; "title"; "body" ]);
  (match D.create_index sdb "docs" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  let sdocs =
    [ ("d1", "database cache", "database cache database cache zzuniq");
      ("d2", "cache database", "cache cache database");
      ("d3", "other title", "database other cache words here");
      ("d4", "zzuniq title", "plain body text") ]
  in
  List.iter
    (fun (id, title, body) ->
      must
        (D.insert_classified sdb "docs"
           [ D.Text id; D.Text title; D.Text body ]))
    sdocs;
  (match Duck_fts.create sdb "docs_fts" "docs" "title,body" with
   | Ok true -> ()
   | _ -> failwith "sem fts create");
  must (D.save_classified sdb sem_file);
  let smgr = Duck_fts.create_manager sem_file in
  smgr.Duck_fts.drop_doc_rows <- true;
  let ssearch q =
    match Duck_fts.search smgr sdb "docs_fts" q 100 with
    | Ok (_, hits) ->
        List.map
          (fun (_, row) ->
            match row with D.Text id :: _ -> id | _ -> "?")
          hits
        |> List.sort compare
    | Error e -> failwith e.D.message
  in
  check "packed multi-col term exact"
    (ssearch "zzuniq" = [ "d1"; "d4" ]);
  check "packed phrase exact"
    (ssearch "\"database cache\"" = [ "d1" ]);
  check "packed prefix phrase exact"
    (ssearch "\"database cach\"*" = [ "d1" ]);
  check "packed NEAR exact"
    (ssearch "NEAR(database cache, 2)" = [ "d1"; "d2"; "d3" ]);
  check "packed prefix term exact"
    (ssearch "datab*" = [ "d1"; "d2"; "d3" ]);
  (* delete the only body occurrence of zzuniq in d1
     via replace, then re-add a doc with zzuniq:
     the build cell cache must not resurrect a
     dropped cell *)
  ignore
    (diec
       (D.update_by_key_classified sdb "docs" "id" (D.Text "d1")
          (fun _ ->
            [ D.Text "d1"; D.Text "database cache";
              D.Text "database cache database cache" ])));
  check "packed replace exact"
    (ssearch "zzuniq" = [ "d4" ]
     && ssearch "\"database cache\"" = [ "d1" ]);
  ignore
    (diec
       (D.delete_by_key_classified sdb "docs" "id" (D.Text "d4")));
  check "packed delete drops token exact"
    (ssearch "zzuniq" = []);
  must
    (D.insert_classified sdb "docs"
       [ D.Text "d5"; D.Text "fresh"; D.Text "zzuniq returns here" ]);
  check "cell cache no resurrection after drop + re-add"
    (ssearch "zzuniq" = [ "d5" ]);
  (* sidecar roundtrip: fresh manager, lazy decode,
     same hits; second persist after saved-drop
     keeps every index *)
  (match Duck_fts.create sdb "body_fts" "docs" "body" with
   | Ok true -> ()
   | _ -> failwith "sem body fts create");
  must (D.save_classified sdb sem_file);
  ignore (Duck_fts.refresh smgr sdb "docs_fts");
  ignore (Duck_fts.refresh smgr sdb "body_fts");
  let smgr2 = Duck_fts.create_manager sem_file in
  let ssearch2 mgr name q =
    match Duck_fts.search mgr sdb name q 100 with
    | Ok (_, hits) ->
        List.map
          (fun (_, row) ->
            match row with D.Text id :: _ -> id | _ -> "?")
          hits
        |> List.sort compare
    | Error e -> failwith e.D.message
  in
  check "sidecar roundtrip both indexes exact"
    (ssearch2 smgr2 "docs_fts" "zzuniq" = [ "d5" ]
     && ssearch2 smgr2 "body_fts" "zzuniq" = [ "d5" ]
     && ssearch2 smgr2 "docs_fts" "\"database cache\"" = [ "d1" ]);
  ignore (Duck_fts.refresh smgr sdb "docs_fts");
  let smgr3 = Duck_fts.create_manager sem_file in
  check "second persist after saved-drop keeps indexes"
    (ssearch2 smgr3 "docs_fts" "zzuniq" = [ "d5" ]
     && ssearch2 smgr3 "body_fts" "zzuniq" = [ "d5" ]);

  (* ---- churn reload guardrail ---- *)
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
  let reload_ms =
    bench "reload after churn" 9 (fun () ->
        let db_re = diec (D.load_classified churn_file) in
        if D.table_row_count db_re "t" <> n_rows then
          failwith "reload count")
  in
  check "reload after churn under 120ms (loose)"
    (reload_ms < 120.0);

  (* ---- 20k shape build / first / repeat / ryw ---- *)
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
  check "embedded NEAR count"
    (List.length (emb_search "NEAR(database cache, 2)") = 100);
  check "embedded prefix phrase count"
    (List.length (emb_search "\"database cach\"*") = 100);
  let ryw_ctr = ref 0 in
  let ryw_ms =
    bench "fts embedded ryw sync+search" 5 (fun () ->
        incr ryw_ctr;
        must
          (D.insert_classified edb "t"
             [ D.Text (Printf.sprintf "ryw%d" !ryw_ctr);
               D.Text "zzembryw261 unique body"; D.Int 1L ]);
        emb_search "zzembryw261")
  in
  check "embedded ryw under 50ms (loose)" (ryw_ms < 50.0);
  check "embedded ryw hits accumulate exact"
    (List.length (emb_search "zzembryw261") = 5);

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
               [ "t"; "Tcreate261ryw"; "Tzzcreate261 body";
                 "I3" ]);
          let ryw_t0 = Unix.gettimeofday () in
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate261"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          let ryw_ms = (Unix.gettimeofday () -. ryw_t0) *. 1000.0 in
          ignore
            (Duck_serve.call client "row_delete"
               [ "t"; "id"; "Tcreate261ryw" ]);
          let del_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate261"; "10" ]
            with
            | Ok ("0" :: _) -> true
            | _ -> false
          in
          ignore
            (Duck_serve.call client "row_put"
               [ "t"; "Tcreate261ryw"; "Tzzcreate261 body";
                 "I3" ]);
          let ryw2_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate261"; "10" ]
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
          let helper_hwm =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vmhwm_kib hp) ~default:0)
              0 helpers
          in
          Printf.printf
            "bench261 create-%s create_ms=%.1f ryw_ms=%.1f \
             daemon VmHWM=%sKiB helpers=%d \
             helper_VmRSS=%dKiB helper_VmHWM=%dKiB \
             tree_KiB=%d peak_tree_KiB=%d\n%!"
            tag create_ms ryw_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss helper_hwm
            (Option.value hwm ~default:0 + helper_rss)
            (Option.value hwm ~default:0 + helper_hwm);
          Duck_serve.close_client client;
          ( created, search_ok, ryw_ok && del_ok && ryw2_ok,
            hwm, helper_rss, helper_hwm, create_ms, ryw_ms,
            file )
      | _ -> (Error (D.classified D.Other_error "connect"),
              false, false, None, 0, 0, 0.0, 0.0, file)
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
       (fun (created, search_ok, ryw_ok, _, _, _, _, _, _) ->
         created = Ok [] && search_ok && ryw_ok)
       create_ons);
  let create_on_ms =
    median
      (List.map
         (fun (_, _, _, _, _, _, ms, _, _) -> ms)
         create_ons)
  in
  let ryw_on_ms =
    median
      (List.map
         (fun (_, _, _, _, _, _, _, ms, _) -> ms)
         create_ons)
  in
  Printf.printf
    "bench261 create-delegated median_ms=%.1f ryw_median_ms=%.1f reps=3\n%!"
    create_on_ms ryw_on_ms;
  check "fts_create delegated median under 1200ms (loose)"
    (create_on_ms < 1200.0);
  check "daemon ryw median under 100ms (loose)"
    (ryw_on_ms < 100.0);
  check "fts_create delegated daemon VmHWM under 32MiB (loose)"
    (List.for_all
       (fun (_, _, _, hwm, _, _, _, _, _) ->
         match hwm with Some kib -> kib < 32 * 1024 | None -> false)
       create_ons);
  check "fts_create helper VmRSS under 48MiB (loose)"
    (List.for_all
       (fun (_, _, _, _, helper_rss, _, _, _, _) ->
         helper_rss > 0 && helper_rss < 48 * 1024)
       create_ons);
  check "fts_create helper VmHWM under 64MiB (loose)"
    (List.for_all
       (fun (_, _, _, _, _, helper_hwm, _, _, _) ->
         helper_hwm > 0 && helper_hwm < 64 * 1024)
       create_ons);
  let kfile =
    match create_ons with
    | (_, _, _, _, _, _, _, _, f) :: _ -> f
    | [] -> failwith "no create run"
  in
  let kdb = diec (D.load_classified kfile) in
  check "acked fts_create survives kill -9"
    (match Duck_fts.defs kdb with
     | Ok defs -> List.exists (fun (n, _, _) -> n = "t_fts") defs
     | Error _ -> false);
  let kmgr = Duck_fts.create_manager kfile in
  check "acked ryw row searchable after kill -9"
    (match Duck_fts.search kmgr kdb "t_fts" "zzcreate261" 10 with
     | Ok (_, hits) -> List.length hits = 1
     | Error _ -> false);
  let c_off =
    create_run "createoff" [ "OPENCODE_DUCK_FTS_HELPER=off" ]
  in
  let (created, search_ok, ryw_ok, _off_hwm, _, _, _, _, _) =
    c_off
  in
  check "fts_create helper-off in-process exact"
    (created = Ok [] && search_ok && ryw_ok);

  Printf.printf "phase261 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

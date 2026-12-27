(* Phase 259: FTS build absolute + read-your-
   writes sync (scratch single-column add_doc
   grouping, direct-emit ASCII tokens, local-
   cursor sidecar encode, radix token sort,
   fsync-free cache persist, deferred persist
   for small deltas, idle-time helper compaction,
   fresh-build docs-map/terms skips).  Same
   synthetic 20000-row shape as phase251-257
   (id index, ~200B bodies, FTS on body);
   bench259 lines are median-of-reps where
   repeated, checks are semantic / loose only.
   Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe
     test/test_duck_phase259.exe *)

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
      (Printf.sprintf "duck259-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench259 %s median_ms=%.3f reps=%d\n%!" label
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
  check "docs phase259 section present"
    (contains duck_doc "第二百五十九阶段");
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


  (* ---- sort_tokens equals List.sort ---- *)
  let sort_check label tokens =
    let entries =
      List.map (fun t -> (t, `Lazy (0, 0))) tokens
    in
    check label
      (List.map fst (Duck_fts.sort_tokens entries)
       = List.sort String.compare tokens)
  in
  sort_check "sort_tokens small/prefix/zero-byte"
    [ "row10"; "row2"; "row"; "row\000x"; "row\000"; "a";
      ""; "database"; "data"; "database\000"; "zz"; "a\255" ];
  sort_check "sort_tokens long-token fallback"
    [ String.make 100 'b'; String.make 100 'a';
      String.make 99 'a' ^ "z"; "short" ];
  let many_tokens =
    List.init 20000 (fun i ->
        Printf.sprintf "row%d" ((i * 7919) mod 20000))
    @ [ "database"; "cache"; "row"; "row\000" ]
  in
  sort_check "sort_tokens radix 20k equals List.sort" many_tokens;
  let dup_tokens =
    List.init 5000 (fun i -> Printf.sprintf "tok%d" (i mod 37))
  in
  sort_check "sort_tokens radix duplicates" dup_tokens;

  (* ---- tokenize_emit equals tokenize_with ---- *)
  let texts =
    [ ""; "Hello WORLD row123"; "a b  c\td\ne";
      "DATABASE Cache SESSION"; "caf\xc3\xa9 DATABASE";
      "ab\xe4\xb8\xad\xe6\x96\x87cd";
      "a\xcc\x81b c"; "\xcc\x81 standalone";
      "ABC\xe4\xb8\xadDEF ghi"; "running runs runner";
      String.init 500 (fun i ->
          Char.chr (32 + (i * 37 mod 95))) ]
  in
  let tok_of_spec spec =
    match Duck_fts.tokenizer_of_string spec with
    | Ok t -> t
    | Error e -> failwith e.D.message
  in
  check "tokenize_emit equals tokenize_with (all tokenizers)"
    (List.for_all
       (fun spec ->
         let tokenizer = tok_of_spec spec in
         List.for_all
           (fun text ->
             let emitted = ref [] in
             Duck_fts.tokenize_emit tokenizer text
               (fun t -> emitted := t :: !emitted);
             List.rev !emitted
             = Duck_fts.tokenize_with tokenizer text)
           texts)
       [ "unicode61"; "porter unicode61";
         "unicode61 remove_diacritics 0";
         "unicode61 remove_diacritics 2"; "ascii";
         "trigram" ]);
  check "ascii direct emit exact tokens"
    (Duck_fts.tokenize "Hello WORLD row123"
     = [ "hello"; "world"; "row123" ]
     && Duck_fts.tokenize "ABC\xcc\x81def"
        = Duck_fts.tokenize_with Duck_fts.Unicode61
            "ABC\xcc\x81def");

  (* ---- scratch add_doc: large doc (>128 tokens,
     >64 distinct), exact positions ---- *)
  let dir = tmpdir "bench" in
  let small_file = Filename.concat dir "small.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "d" [ "id"; "body" ]);
  (match D.create_index sdb "d" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  let put id body =
    must
      (D.insert_classified sdb "d" [ D.Text id; D.Text body ])
  in
  let big_body =
    let buf = Buffer.create 4096 in
    for i = 0 to 299 do
      Buffer.add_string buf (Printf.sprintf "tok%d " (i mod 97))
    done;
    Buffer.add_string buf "needle haystack needle";
    Buffer.contents buf
  in
  put "big" big_body;
  put "a" "alpha beta gamma delta gamma";
  put "b" "beta gamma delta epsilon";
  for _ = 1 to 12 do put "dup" "identical body text" done;
  (match
     Duck_fts.create_with_tokenizer sdb "d_fts" "d" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "small fts create");
  must (D.save_classified sdb small_file);
  let smgr = Duck_fts.create_manager small_file in
  let ssearch mgr q =
    match Duck_fts.search mgr sdb "d_fts" q 100 with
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
  check "scratch add_doc big doc phrase/NEAR exact"
    (ids_of (ssearch smgr "\"needle haystack\"") = [ "big" ]
     && ids_of (ssearch smgr "\"tok96 tok0\"") = [ "big" ]
     && ids_of (ssearch smgr "NEAR(tok0 tok50, 50)")
        = [ "big" ]
     && ids_of (ssearch smgr "alpha") = [ "a" ]
     && List.length (ssearch smgr "identical") = 12);
  let scores1 = ssearch smgr "\"alpha beta\"" in
  let smgr2 = Duck_fts.create_manager small_file in
  check "encode/persist roundtrip same hits+scores"
    (ssearch smgr2 "\"alpha beta\"" = scores1
     && ids_of (ssearch smgr2 "\"needle haystack\"")
        = [ "big" ]);
  (* torn sidecar (truncated mid-payload) rebuilds *)
  let sidecar = read_file (small_file ^ ".ftsidx") in
  let oc = open_out_bin (small_file ^ ".ftsidx") in
  output_string oc
    (String.sub sidecar 0 (String.length sidecar / 2));
  close_out oc;
  let smgr3 = Duck_fts.create_manager small_file in
  check "torn sidecar rebuild exact"
    (ids_of (ssearch smgr3 "alpha") = [ "a" ]
     && List.length (ssearch smgr3 "identical") = 12);
  (* corrupt payload byte: checksum mismatch rebuild *)
  let sidecar = read_file (small_file ^ ".ftsidx") in
  let oc = open_out_bin (small_file ^ ".ftsidx") in
  let mutated = Bytes.of_string sidecar in
  let at = Bytes.length mutated - 1 in
  Bytes.set mutated at
    (Char.chr (Char.code (Bytes.get mutated at) lxor 0xff));
  output_string oc (Bytes.to_string mutated);
  close_out oc;
  let smgr4 = Duck_fts.create_manager small_file in
  check "corrupt sidecar checksum rebuild exact"
    (ids_of (ssearch smgr4 "alpha") = [ "a" ]);

  (* ---- rows-lazy terms skip + removal ---- *)
  let defer_file = Filename.concat dir "defer.duck" in
  let ddb = D.open_db () in
  must (D.create_table_classified ddb "t" [ "id"; "body"; "n" ]);
  (match D.create_index ddb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to 2999 do
    must
      (D.insert_classified ddb "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  (match
     Duck_fts.create_with_tokenizer ddb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "defer fts create");
  must (D.save_classified ddb defer_file);
  let dmgr = Duck_fts.create_manager defer_file in
  dmgr.Duck_fts.drop_doc_rows <- true;
  let dsearch q =
    match Duck_fts.search dmgr ddb "t_fts" q 100 with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  check "rows-lazy build search exact"
    (List.length (dsearch "\"database cache\"") = 100);
  (match Hashtbl.find_opt dmgr.Duck_fts.indexes "t_fts" with
   | Some idx ->
       check "rows-lazy terms deferred + docs lazy"
         (idx.Duck_fts.terms_deferred
          && idx.Duck_fts.docs_lazy)
   | None -> check "rows-lazy terms deferred + docs lazy" false);
  for i = 0 to 99 do
    ignore
      (diec
         (D.delete_by_key_classified ddb "t" "id"
            (D.Text (key_of i))))
  done;
  must
    (D.insert_classified ddb "t"
       [ D.Text "zzdefer"; D.Text "zzdefer unique body";
         D.Int 1L ]);
  must (D.save_classified ddb defer_file);
  check "rows-lazy removal sync exact"
    (List.length (dsearch "zzdefer") = 1
     && List.length (dsearch "row50") = 0
     && List.length (dsearch "row150") = 1);

  (* ---- deferred persist: small delta on a large
     index, cumulative threshold, refresh force ---- *)
  let sidecar_before = read_file (defer_file ^ ".ftsidx") in
  must
    (D.insert_classified ddb "t"
       [ D.Text "zzryw259"; D.Text "zzryw259 unique body";
         D.Int 2L ]);
  must (D.save_classified ddb defer_file);
  check "ryw visible with deferred persist"
    (List.length (dsearch "zzryw259") = 1);
  (match Duck_fts.stats dmgr ddb "t_fts" with
   | Ok st ->
       check "deferred persist reported honestly"
         (not st.Duck_fts.persisted
          && st.Duck_fts.docs = 2902)
   | Error _ -> check "deferred persist reported honestly" false);
  check "sidecar untouched by deferred persist"
    (read_file (defer_file ^ ".ftsidx") = sidecar_before);
  (* a fresh manager re-diffs the stale sidecar *)
  let dmgr2 = Duck_fts.create_manager defer_file in
  dmgr2.Duck_fts.drop_doc_rows <- true;
  check "stale sidecar re-diff ryw exact"
    (match Duck_fts.search dmgr2 ddb "t_fts" "zzryw259" 10 with
     | Ok (_, hits) -> List.length hits = 1
     | Error _ -> false);
  (* cumulative delta past 64 forces persist *)
  for i = 0 to 69 do
    must
      (D.insert_classified ddb "t"
         [ D.Text (Printf.sprintf "zzcum%d" i);
           D.Text "zzcum unique body"; D.Int 3L ])
  done;
  must (D.save_classified ddb defer_file);
  ignore (dsearch "zzcum");
  (match Duck_fts.stats dmgr ddb "t_fts" with
   | Ok st ->
       check "cumulative delta forces persist"
         (st.Duck_fts.persisted && st.Duck_fts.docs = 2972)
   | Error _ -> check "cumulative delta forces persist" false);
  (* refresh forces persist after a small delta *)
  must
    (D.insert_classified ddb "t"
       [ D.Text "zzforce"; D.Text "zzforce unique body";
         D.Int 4L ]);
  must (D.save_classified ddb defer_file);
  check "pre-refresh ryw deferred again"
    (List.length (dsearch "zzforce") = 1
     && (match Duck_fts.stats dmgr ddb "t_fts" with
         | Ok st -> not st.Duck_fts.persisted
         | Error _ -> false));
  must (Duck_fts.refresh dmgr ddb "t_fts");
  check "refresh forces persist"
    (match Duck_fts.stats dmgr ddb "t_fts" with
     | Ok st -> st.Duck_fts.persisted
     | Error _ -> false);

  (* ---- 20k shape ---- *)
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
  must (D.create_table_classified db "small" [ "id"; "body" ]);
  for i = 0 to 9 do
    must
      (D.insert_classified db "small"
         [ D.Text (Printf.sprintf "s%d" i);
           D.Text "small body" ])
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
  (try Unix.unlink (emb_file ^ ".ftsidx")
   with Unix.Unix_error _ -> ());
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
  (* embedded ryw: insert + search, deferred persist *)
  let ryw_ms =
    bench "fts embedded ryw sync+search" 5 (fun () ->
        let i = Random.int 100000000 in
        must
          (D.insert_classified edb "t"
             [ D.Text (Printf.sprintf "ryw%d" i);
               D.Text "zzembryw259 unique body"; D.Int 1L ]);
        emb_search "zzembryw259")
  in
  check "embedded ryw under 250ms (loose)" (ryw_ms < 250.0);

  (* churn reload guardrail *)
  let churn_file = Filename.concat dir "churn.duck" in
  let cdb = diec (D.load_classified emb_file) in
  must (D.save_classified cdb churn_file);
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
  ignore
    (bench "reload after churn" 9 (fun () ->
         let db_re = diec (D.load_classified churn_file) in
         if D.table_row_count db_re "t" <> n_rows then
           failwith "reload count"));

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
               [ "t"; "Tcreate259ryw"; "Tzzcreate259 body";
                 "I3" ]);
          let ryw_t0 = Unix.gettimeofday () in
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate259"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          let ryw_ms = (Unix.gettimeofday () -. ryw_t0) *. 1000.0 in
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
            "bench259 create-%s create_ms=%.1f ryw_ms=%.1f \
             daemon VmHWM=%sKiB helpers=%d \
             helper_VmRSS=%dKiB tree_KiB=%d\n%!"
            tag create_ms ryw_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss
            (Option.value hwm ~default:0 + helper_rss);
          Duck_serve.close_client client;
          (created, search_ok, ryw_ok, hwm, helper_rss,
           create_ms, ryw_ms, file)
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
  check "fts_create delegated + ryw exact x3"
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
    "bench259 create-delegated median_ms=%.1f ryw_median_ms=%.1f reps=3\n%!"
    create_on_ms ryw_on_ms;
  check "fts_create delegated median under 1200ms (loose)"
    (create_on_ms < 1200.0);
  check "daemon ryw median under 400ms (loose)"
    (ryw_on_ms < 400.0);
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
  (* acked create + acked ryw row survive kill -9;
     the deferred sidecar re-diffs on load *)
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
    (match Duck_fts.search kmgr kdb "t_fts" "zzcreate259" 10 with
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

  Printf.printf "phase259 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

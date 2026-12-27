(* Phase 262: FTS build allocation cuts
   (tokenize state machine, top-level grouping
   probes, cell-cache canonical token reuse,
   digest framing hoist, encode inline varints),
   replay batch-delete checksum trust, and
   main-schema qualified snapshot reads.
   Same synthetic 20000-row shape as
   phase251-261 (id index, ~200B bodies, FTS on
   body); bench262 lines are median-of-reps
   where repeated, checks are semantic / loose
   only.  Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe
     test/test_duck_phase262.exe *)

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
      (Printf.sprintf "duck262-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench262 %s median_ms=%.3f reps=%d\n%!" label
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
  check "docs phase262 section present"
    (contains duck_doc "第二百六十二阶段");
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

  (* ---- tokenize state machine equals tokenize_with ---- *)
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
      "DATABASE"; "x"; "9lives UP9";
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

  (* ---- digest framing bytes unchanged ---- *)
  check "row_key_base framing exact"
    (let expect framing =
       Digest.to_hex (Digest.string framing)
     in
     Duck_fts.row_key_base
       [ D.Text "a"; D.Int 42L; D.Null; D.Text "";
         D.Int (-7L); D.Text "hello world" ]
     = expect "T1:a;I42;N;T0:;I-7;T11:hello world;"
     && Duck_fts.row_key_base [ D.Int Int64.min_int ]
        = expect "I-9223372036854775808;"
     && Duck_fts.row_key_base []
        = expect "");

  let dir = tmpdir "bench" in

  (* ---- grouping semantics: uppercase spans,
     cache-canonical reuse, delete/re-add ---- *)
  let sem_file = Filename.concat dir "sem.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "docs" [ "id"; "body" ]);
  (match D.create_index sdb "docs" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  let sdocs =
    [ ("d1", "DATABASE Cache database CACHE zzuniq");
      ("d2", "cache DATABASE cache");
      ("d3", "other words here");
      ("d4", "zzuniq plain text") ]
  in
  List.iter
    (fun (id, body) ->
      must
        (D.insert_classified sdb "docs"
           [ D.Text id; D.Text body ]))
    sdocs;
  (match Duck_fts.create sdb "docs_fts" "docs" "body" with
   | Ok true -> ()
   | _ -> failwith "sem fts create");
  must (D.save_classified sdb sem_file);
  let smgr = Duck_fts.create_manager sem_file in
  smgr.Duck_fts.drop_doc_rows <- true;
  let ssearch mgr q =
    match Duck_fts.search mgr sdb "docs_fts" q 100 with
    | Ok (_, hits) ->
        List.map
          (fun (_, row) ->
            match row with D.Text id :: _ -> id | _ -> "?")
          hits
        |> List.sort compare
    | Error e -> failwith e.D.message
  in
  check "grouping uppercase term exact"
    (ssearch smgr "database" = [ "d1"; "d2" ]
     && ssearch smgr "cache" = [ "d1"; "d2" ]);
  check "grouping phrase exact"
    (ssearch smgr "\"database cache\"" = [ "d1"; "d2" ]);
  check "grouping zzuniq exact"
    (ssearch smgr "zzuniq" = [ "d1"; "d4" ]);
  (* delete every zzuniq doc, then re-add: the
     cache-canonical probe must not resurrect a
     dropped cell *)
  ignore
    (diec
       (D.delete_by_key_classified sdb "docs" "id"
          (D.Text "d1")));
  ignore
    (diec
       (D.delete_by_key_classified sdb "docs" "id"
          (D.Text "d4")));
  check "grouping delete drops token exact"
    (ssearch smgr "zzuniq" = []
     && ssearch smgr "database" = [ "d2" ]);
  must
    (D.insert_classified sdb "docs"
       [ D.Text "d5"; D.Text "ZZUNIQ returns DATABASE" ]);
  check "cache probe no resurrection after drop + re-add"
    (ssearch smgr "zzuniq" = [ "d5" ]
     && ssearch smgr "database" = [ "d2"; "d5" ]);
  (* sidecar roundtrip after encode inline varints *)
  must (D.save_classified sdb sem_file);
  ignore (Duck_fts.refresh smgr sdb "docs_fts");
  let smgr2 = Duck_fts.create_manager sem_file in
  check "sidecar roundtrip exact"
    (ssearch smgr2 "zzuniq" = [ "d5" ]
     && ssearch smgr2 "\"cache database\"" = [ "d2" ]);

  (* ---- churn reload exact + bench ---- *)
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
  let reload_ms =
    bench "reload after churn" 9 (fun () ->
        let db_re = diec (D.load_classified churn_file) in
        if D.table_row_count db_re "t" <> n_rows then
          failwith "reload count")
  in
  check "reload after churn under 120ms (loose)"
    (reload_ms < 120.0);
  let rdb = diec (D.load_classified churn_file) in
  check "reload churn rows exact"
    (D.table_row_count rdb "t" = n_rows
     && List.length
          (diec (D.lookup_by_classified rdb "t" "id"
                   (D.Text (key_of 12345)))) = 1
     && diec (D.lookup_by_classified rdb "t" "id"
                (D.Text "y00000001")) = []);
  (* live batch delete still exact (span path) *)
  let live_keys =
    List.init 2000 (fun i -> D.Text (key_of i))
  in
  ignore
    (diec (D.delete_many_by_key_classified rdb "t" "id"
             live_keys));
  check "live batch delete exact"
    (D.table_row_count rdb "t" = n_rows - 2000
     && diec (D.lookup_by_classified rdb "t" "id"
                (D.Text (key_of 0))) = []
     && List.length
          (diec (D.lookup_by_classified rdb "t" "id"
                   (D.Text (key_of 2000)))) = 1);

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
    bench "fts embedded build+persist (fresh manager)" 5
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
               D.Text "zzembryw262 unique body"; D.Int 1L ]);
        emb_search "zzembryw262")
  in
  check "embedded ryw under 50ms (loose)" (ryw_ms < 50.0);
  check "embedded ryw hits accumulate exact"
    (List.length (emb_search "zzembryw262") = 5);

  (* ---- daemon: delegated create + qualified ---- *)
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
               [ "t"; "Tcreate262ryw"; "Tzzcreate262 body";
                 "I3" ]);
          let ryw_t0 = Unix.gettimeofday () in
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate262"; "10" ]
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
          let helper_hwm =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vmhwm_kib hp) ~default:0)
              0 helpers
          in
          Printf.printf
            "bench262 create-%s create_ms=%.1f ryw_ms=%.1f \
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
          ( created, search_ok, ryw_ok, hwm, helper_rss,
            helper_hwm, create_ms, ryw_ms, file )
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
  check "fts_create delegated + ryw exact x3"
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
  Printf.printf
    "bench262 create-delegated median_ms=%.1f reps=3\n%!"
    create_on_ms;
  check "fts_create delegated median under 1200ms (loose)"
    (create_on_ms < 1200.0);
  check "fts_create helper VmRSS under 48MiB (loose)"
    (List.for_all
       (fun (_, _, _, _, helper_rss, _, _, _, _) ->
         helper_rss > 0 && helper_rss < 48 * 1024)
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
    (match Duck_fts.search kmgr kdb "t_fts" "zzcreate262" 10 with
     | Ok (_, hits) -> List.length hits = 1
     | Error _ -> false);

  (* qualified main snapshot vs attached locked *)
  let qfile = Filename.concat dir "qual.duck" in
  copy_file duck_file qfile;
  let afile = Filename.concat dir "qual-att.duck" in
  let adb = D.open_db () in
  must (D.create_table_classified adb "u" [ "id"; "body" ]);
  must
    (D.insert_classified adb "u"
       [ D.Text "a1"; D.Text "attached body" ]);
  must (D.save_classified adb afile);
  let qsock = Filename.concat dir "qual.sock" in
  let qpid = spawn_daemon qfile qsock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists qsock));
  (match
     ( Duck_serve.connect_tagged qsock (Some qfile),
       Duck_serve.connect_tagged qsock (Some qfile) )
   with
   | Duck_serve.Connected c1, Duck_serve.Connected c2 ->
       ignore (Duck_serve.call c1 "ping" []);
       ignore (Duck_serve.call c2 "ping" []);
       check "attach ok"
         (Duck_serve.call c1 "attach" [ "aux"; afile; "ro" ]
          = Ok []);
       (* ryw: qualified main get sees acked write *)
       ignore
         (Duck_serve.call c1 "row_put"
            [ "t"; "Tqual262"; "Tqualified body"; "I9" ]);
       let qget c qualified key =
         Duck_serve.call c "row_get_qualified"
           [ qualified; "1"; "id"; "T" ^ key ]
       in
       check "qualified main ryw exact"
         (match qget c2 "main.t" "qual262" with
          | Ok ("1" :: _) -> true
          | _ -> false);
       check "qualified bare ryw exact"
         (match qget c2 "t" "qual262" with
          | Ok ("1" :: _) -> true
          | _ -> false);
       check "qualified attached exact"
         (match qget c2 "aux.u" "a1" with
          | Ok ("1" :: _) -> true
          | _ -> false);
       check "qualified unknown schema error exact"
         (match qget c2 "nope.t" "qual262" with
          | Error e -> contains e.D.message "no such schema"
          | Ok _ -> false);
       let c3 =
         match Duck_serve.connect_tagged qsock (Some qfile) with
         | Duck_serve.Connected c -> c
         | _ -> failwith "c3 connect"
       in
       ignore (Duck_serve.call c3 "ping" []);
       (* hold the write lock in a transaction on c1:
          main qualified reads answer from the
          snapshot pool, attached qualified reads
          queue behind the lock *)
       ignore (Duck_serve.call c1 "begin" [ "immediate" ]);
       ignore
         (Duck_serve.call c1 "row_put"
            [ "t"; "Tqual262txn"; "Ttxn body"; "I10" ]);
       let main_done = ref false in
       let main_ok = ref false in
       let _th =
         Thread.create
           (fun () ->
             (match qget c2 "main.t" "qual262" with
              | Ok ("1" :: _) -> main_ok := true
              | _ -> ());
             main_done := true)
           ()
       in
       check "qualified main read bypasses writer lock"
         (wait_until ~timeout_s:3.0 (fun () -> !main_done)
          && !main_ok);
       (* uncommitted row invisible to snapshot *)
       check "qualified main snapshot hides uncommitted"
         (match qget c2 "main.t" "qual262txn" with
          | Ok [ "0" ] -> true
          | _ -> false);
       let att_done = ref false in
       let att_ok = ref false in
       let _th2 =
         Thread.create
           (fun () ->
             (match qget c3 "aux.u" "a1" with
              | Ok ("1" :: _) -> att_ok := true
              | _ -> ());
             att_done := true)
           ()
       in
       Unix.sleepf 0.4;
       check "qualified attached read queues behind writer"
         (not !att_done);
       ignore (Duck_serve.call c1 "commit" []);
       check "qualified attached read completes after commit"
         (wait_until ~timeout_s:3.0 (fun () -> !att_done)
          && !att_ok);
       check "qualified main sees committed txn row"
         (match qget c2 "main.t" "qual262txn" with
          | Ok ("1" :: _) -> true
          | _ -> false);
       (* list qualified: small table via snapshot,
          20k table over the gate via locked path *)
       ignore
         (Duck_serve.call c1 "create_table_qualified"
            [ "main.small"; "id"; "body" ]);
       ignore
         (Duck_serve.call c1 "row_put_qualified"
            [ "main.small"; "Ts1"; "Tsmall body" ]);
       check "row_list_qualified main small exact"
         (match
            Duck_serve.call c2 "row_list_qualified"
              [ "main.small" ]
          with
          | Ok ("1" :: "2" :: _) -> true
          | _ -> false);
       check "row_list_qualified main 20k exact (gate)"
         (match
            Duck_serve.call c2 "row_list_qualified"
              [ "main.t" ]
          with
          | Ok (n :: _) ->
              int_of_string_opt n = Some (n_rows + 2)
          | _ -> false);
       let q_ms =
         bench "qualified main get (daemon)" 15 (fun () ->
             qget c2 "main.t" "qual262")
       in
       check "qualified main get under 50ms (loose)"
         (q_ms < 50.0);
       Duck_serve.close_client c1;
       Duck_serve.close_client c2;
       Duck_serve.close_client c3
   | _ -> check "qualified daemon connect" false);
  Unix.kill qpid Sys.sigkill;
  ignore (Unix.waitpid [] qpid);

  Printf.printf "phase262 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

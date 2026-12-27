(* Phase 263: FTS build + peak tree RSS
   (streaming segment fold, seen-digest arena,
   digest framing int fast path, posting growth
   estimate + tight trim, encode token array,
   helper spawn poll, helper GC 64k/20).
   Same synthetic 20000-row shape as
   phase251-262 (id index, ~200B bodies, FTS on
   body); bench263 lines are median-of-reps
   where repeated, checks are semantic / loose
   only.  Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe
     test/test_duck_phase263.exe *)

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
      (Printf.sprintf "duck263-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench263 %s median_ms=%.3f reps=%d\n%!" label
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
  check "docs phase263 section present"
    (contains duck_doc "第二百六十三阶段");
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

  (* ---- digest framing bytes unchanged, incl.
     the int fast-path boundaries ---- *)
  check "row_key_base framing exact (boundaries)"
    (let expect framing =
       Digest.to_hex
         (D.lane128_sub framing 0 (String.length framing))
     in
     Duck_fts.row_key_base
       [ D.Text "a"; D.Int 42L; D.Null; D.Text "";
         D.Int (-7L); D.Text "hello world" ]
     = expect "T1:a;I42;N;T0:;I-7;T11:hello world;"
     && Duck_fts.row_key_base [ D.Int Int64.min_int ]
        = expect "I-9223372036854775808;"
     && Duck_fts.row_key_base [ D.Int Int64.max_int ]
        = expect "I9223372036854775807;"
     && Duck_fts.row_key_base
          [ D.Int 4611686018427387903L ]
        = expect "I4611686018427387903;"
     && Duck_fts.row_key_base
          [ D.Int 4611686018427387904L ]
        = expect "I4611686018427387904;"
     && Duck_fts.row_key_base
          [ D.Int (-4611686018427387904L) ]
        = expect "I-4611686018427387904;"
     && Duck_fts.row_key_base
          [ D.Int (-4611686018427387903L) ]
        = expect "I-4611686018427387903;"
     && Duck_fts.row_key_base [ D.Int 0L; D.Int (-1L) ]
        = expect "I0;I-1;"
     && Duck_fts.row_key_base [] = expect "");

  (* ---- sort_token_array equals List.sort ---- *)
  let sort_check name entries =
    let expected =
      List.sort
        (fun (a, _) (b, _) -> String.compare a b)
        entries
      |> List.map fst
    in
    let got =
      Duck_fts.sort_token_array (Array.of_list entries)
      |> Array.to_list |> List.map fst
    in
    check name (got = expected)
  in
  sort_check "sort_token_array small/prefix/zero-byte"
    [ ("b", 1); ("a", 2); ("aa", 3); ("a\000b", 4);
      ("a", 5); ("", 6); ("ab", 7) ];
  sort_check "sort_token_array long-token fallback"
    (List.init 5000 (fun i ->
         (Printf.sprintf "tok%05d-%s" (5000 - i)
            (String.make 40 'x'), i)));
  sort_check "sort_token_array radix 20k equals List.sort"
    (List.init 20000 (fun i ->
         (Printf.sprintf "row%d" ((i * 7919) mod 20000), i)));
  sort_check "sort_token_array duplicates"
    (List.init 6000 (fun i ->
         (Printf.sprintf "dup%d" (i mod 37), i)));
  sort_check "sort_token_array empty" [];

  let dir = tmpdir "bench" in

  (* ---- streaming fold equals collecting fold,
     segment shape + overlay shape ---- *)
  let fold_file = Filename.concat dir "fold.duck" in
  let fdb = D.open_db () in
  must (D.create_table_classified fdb "t" [ "id"; "body"; "n" ]);
  (match D.create_index fdb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to 4999 do
    must
      (D.insert_classified fdb "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified fdb fold_file);
  let collect db =
    diec
      (D.fold_rows_classified db "t" [] (fun acc row ->
           row :: acc))
    |> List.rev
  in
  let stream db =
    diec
      (D.fold_rows_streaming_classified db "t" []
         (fun acc row -> row :: acc))
    |> List.rev
  in
  let fdb2 = diec (D.load_classified fold_file) in
  check "streaming fold equals collecting (segment)"
    (stream fdb2 = collect fdb2
     && List.length (stream fdb2) = 5000);
  (* overlay: delete + insert + replace after load *)
  ignore
    (diec
       (D.delete_by_key_classified fdb2 "t" "id"
          (D.Text (key_of 10))));
  ignore
    (diec
       (D.delete_by_key_classified fdb2 "t" "id"
          (D.Text (key_of 4999))));
  must
    (D.insert_classified fdb2 "t"
       [ D.Text "zznew"; D.Text "overlay body"; D.Int 1L ]);
  check "streaming fold equals collecting (overlay)"
    (stream fdb2 = collect fdb2
     && List.length (stream fdb2) = 4999);
  check "streaming fold unknown table error exact"
    (match
       D.fold_rows_streaming_classified fdb2 "nope" ()
         (fun () _ -> ())
     with
     | Error e -> contains e.D.message "no such table: nope"
     | Ok () -> false);

  (* ---- seen arena: duplicates exact, growth
     past a short hint, fingerprint stable ---- *)
  let dup_file = Filename.concat dir "dup.duck" in
  let ddb = D.open_db () in
  must (D.create_table_classified ddb "t" [ "id"; "body" ]);
  for i = 0 to 2999 do
    must
      (D.insert_classified ddb "t"
         [ D.Text (Printf.sprintf "d%d" (i mod 100));
           D.Text
             (Printf.sprintf "shared body %d zz%d"
                (i mod 100) (i mod 100)) ])
  done;
  must (D.save_classified ddb dup_file);
  let tokenizer =
    match Duck_fts.tokenizer_of_string "unicode61" with
    | Ok t -> t
    | Error e -> failwith e.D.message
  in
  let sync_fresh hint =
    let idx =
      Duck_fts.empty_index ~docs_hint:3000
        ~postings_hint:3000 "t_fts" "t" [ "body" ]
        tokenizer
    in
    idx.Duck_fts.rows_lazy <- true;
    ignore
      (diec
         (Duck_fts.sync_index_streaming ~seen_hint:hint idx
            ddb "t" [ 1 ]));
    idx
  in
  let idx_short = sync_fresh 64 in
  let idx_exact = sync_fresh 3000 in
  check "seen arena growth past short hint exact"
    (idx_short.Duck_fts.n_docs = 3000
     && idx_short.Duck_fts.fingerprint
        = idx_exact.Duck_fts.fingerprint);
  check "seen arena duplicate occ keys distinct"
    (let keys = Hashtbl.create 4096 in
     Array.iter
       (function
         | Some doc ->
             Hashtbl.replace keys doc.Duck_fts.key ()
         | None -> ())
       idx_short.Duck_fts.docs_by_id;
     Hashtbl.length keys = 3000);
  (match
     Duck_fts.create_with_tokenizer ddb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "dup fts create");
  must (D.save_classified ddb dup_file);
  let dmgr = Duck_fts.create_manager dup_file in
  dmgr.Duck_fts.drop_doc_rows <- true;
  let dsearch mgr q =
    match Duck_fts.search mgr ddb "t_fts" q 10000 with
    | Ok (_, hits) -> List.length hits
    | Error e -> failwith e.D.message
  in
  check "duplicate docs all searchable exact"
    (dsearch dmgr "zz7" = 30 && dsearch dmgr "shared" = 3000);
  let dmgr2 = Duck_fts.create_manager dup_file in
  check "duplicate sidecar roundtrip exact"
    (dsearch dmgr2 "zz7" = 30);

  (* ---- front-loaded token: growth estimate
     overshoot trims, search exact ---- *)
  let front_file = Filename.concat dir "front.duck" in
  let gdb = D.open_db () in
  must (D.create_table_classified gdb "t" [ "id"; "body" ]);
  for i = 0 to 4999 do
    must
      (D.insert_classified gdb "t"
         [ D.Text (key_of i);
           D.Text
             (if i < 300 then
                "zzfront zzfront zzfront zzfront common body"
              else "common body text here") ])
  done;
  (match
     Duck_fts.create_with_tokenizer gdb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "front fts create");
  must (D.save_classified gdb front_file);
  let gmgr = Duck_fts.create_manager front_file in
  gmgr.Duck_fts.drop_doc_rows <- true;
  let gsearch mgr q =
    match Duck_fts.search mgr gdb "t_fts" q 10000 with
    | Ok (_, hits) -> List.length hits
    | Error e -> failwith e.D.message
  in
  check "front-loaded token search exact"
    (gsearch gmgr "zzfront" = 300
     && gsearch gmgr "common" = 5000);
  let gmgr2 = Duck_fts.create_manager front_file in
  check "front-loaded sidecar roundtrip exact"
    (gsearch gmgr2 "zzfront" = 300);

  (* ---- 20k shape: build / first / repeat / ryw,
     posting capacity bound ---- *)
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
  (* posting capacity after a build-shaped sync *)
  let cap_idx =
    Duck_fts.empty_index ~docs_hint:n_rows
      ~postings_hint:n_rows "t_fts" "t" [ "body" ] tokenizer
  in
  cap_idx.Duck_fts.rows_lazy <- true;
  ignore
    (diec
       (Duck_fts.sync_index_streaming ~seen_hint:n_rows
          cap_idx edb "t" [ 1 ]));
  let tot_len = ref 0 and tot_cap = ref 0 in
  Hashtbl.iter
    (fun _ cell ->
      tot_len := !tot_len + cell.Duck_fts.p_len;
      tot_cap :=
        !tot_cap + Array.length cell.Duck_fts.p_buf)
    cap_idx.Duck_fts.postings;
  Printf.printf
    "bench263 posting_len=%d posting_cap=%d cap_over=%d\n%!"
    !tot_len !tot_cap (!tot_cap - !tot_len);
  check "posting len exact on 20k shape" (!tot_len = 940000);
  check "posting cap overshoot bounded (loose)"
    (!tot_cap - !tot_len < 250000);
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
               D.Text "zzembryw263 unique body"; D.Int 1L ]);
        emb_search "zzembryw263")
  in
  check "embedded ryw under 50ms (loose)" (ryw_ms < 50.0);
  check "embedded ryw hits accumulate exact"
    (List.length (emb_search "zzembryw263") = 5);

  (* ---- churn reload exact + bench (守成) ---- *)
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

  (* ---- daemon: delegated create x3 + kill-9 ---- *)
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
               [ "t"; "Tcreate263ryw"; "Tzzcreate263 body";
                 "I3" ]);
          let ryw_t0 = Unix.gettimeofday () in
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate263"; "10" ]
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
            "bench263 create-%s create_ms=%.1f ryw_ms=%.1f \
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
    "bench263 create-delegated median_ms=%.1f reps=3\n%!"
    create_on_ms;
  check "fts_create delegated median under 1200ms (loose)"
    (create_on_ms < 1200.0);
  check "fts_create helper VmRSS under 48MiB (loose)"
    (List.for_all
       (fun (_, _, _, _, helper_rss, _, _, _, _) ->
         helper_rss > 0 && helper_rss < 48 * 1024)
       create_ons);
  check "fts_create helper VmHWM under 48MiB (loose)"
    (List.for_all
       (fun (_, _, _, _, _, helper_hwm, _, _, _) ->
         helper_hwm > 0 && helper_hwm < 48 * 1024)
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
    (match Duck_fts.search kmgr kdb "t_fts" "zzcreate263" 10 with
     | Ok (_, hits) -> List.length hits = 1
     | Error _ -> false);

  Printf.printf "phase263 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Phase 271 probe: helper hot peak -- packed
   mmap sidecar form (postings evaluated packed,
   no heap decode), demote threshold tradeoff
   curve, build stage split.  Synthetic
   20000-row shape as phase251-270. *)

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
      (Printf.sprintf "duck271-%s-%d" label (Unix.getpid ()))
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

let copy_file src dst =
  let data = read_file src in
  let oc = open_out_bin dst in
  Fun.protect ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let kib_field lines field =
  List.find_map
    (fun line ->
      if
        String.length line > String.length field
        && String.sub line 0 (String.length field) = field
      then
        match
          String.split_on_char ' ' line
          |> List.filter (fun x -> x <> "" && x <> "\t")
        with
        | _ :: n :: _ -> int_of_string_opt (String.trim n)
        | _ -> None
      else None)
    lines
  |> Option.value ~default:0

type split = {
  pss : int;
  anonymous : int;
  shared_clean : int;
  private_dirty : int;
  hwm : int;
}

let split_of pid =
  try
    let rollup =
      String.split_on_char '\n'
        (read_file (Printf.sprintf "/proc/%d/smaps_rollup" pid))
    in
    let status =
      String.split_on_char '\n'
        (read_file (Printf.sprintf "/proc/%d/status" pid))
    in
    { pss = kib_field rollup "Pss:";
      anonymous = kib_field rollup "Anonymous:";
      shared_clean = kib_field rollup "Shared_Clean:";
      private_dirty = kib_field rollup "Private_Dirty:";
      hwm = kib_field status "VmHWM:" }
  with Sys_error _ ->
    { pss = 0; anonymous = 0; shared_clean = 0;
      private_dirty = 0; hwm = 0 }

let print_split label pid =
  let s = split_of pid in
  Printf.printf
    "split271 %s pid=%d Pss=%dKiB Anonymous=%d \
     Shared_Clean=%d Private_Dirty=%d VmHWM=%d\n%!"
    label pid s.pss s.anonymous s.shared_clean
    s.private_dirty s.hwm;
  s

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

let loadavg () =
  try String.trim (read_file "/proc/loadavg")
  with Sys_error _ -> "?"

let live_mib label =
  Gc.full_major ();
  let s = Gc.stat () in
  let mib =
    float_of_int s.Gc.live_words *. 8.0 /. 1048576.0
  in
  Printf.printf
    "bench271 live %s live_MiB=%.2f heap_MiB=%.2f\n%!"
    label mib
    (float_of_int s.Gc.heap_words *. 8.0 /. 1048576.0);
  mib

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID";
      "OPENCODE_DUCK_FTS_PACKED";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCH";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES";
      "OPENCODE_DUCK_FTS_DEMOTE" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase271 section present"
    (contains duck_doc "第二百七十一阶段");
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
  Printf.printf "bench271 loadavg_start %s\n%!" (loadavg ());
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
  (match
     Duck_fts.create_with_tokenizer db "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "registry create");
  must (D.save_classified db duck_file);
  let phrase = "\"database cache\"" in
  (* ---- component split + packed differential on
     the 20k shape (embedded, helper-shaped
     manager) ---- *)
  let emb_file = Filename.concat dir "emb.duck" in
  copy_file duck_file emb_file;
  let edb = diec (D.load_classified emb_file) in
  let _live_db = live_mib "db-loaded" in
  let emgr = Duck_fts.create_manager emb_file in
  emgr.Duck_fts.drop_doc_rows <- true;
  let t0 = Unix.gettimeofday () in
  must (Duck_fts.refresh emgr edb "t_fts");
  let build_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
  Duck_fts.timing269_flush ();
  Printf.printf "bench271 embedded build_refresh_ms=%.1f\n%!"
    build_ms;
  let live_mat = live_mib "materialized" in
  Hashtbl.iter
    (fun _name idx ->
      let cells = Hashtbl.length idx.Duck_fts.postings in
      let words = ref 0 and cap = ref 0 in
      Hashtbl.iter
        (fun _tok cell ->
          words := !words + cell.Duck_fts.p_len;
          cap := !cap + Array.length cell.Duck_fts.p_buf)
        idx.Duck_fts.postings;
      Printf.printf
        "bench271 idx docs=%d cells=%d posting_words=%d \
         posting_MiB=%.2f cap_MiB=%.2f\n%!"
        idx.Duck_fts.n_docs cells !words
        (float_of_int !words *. 8.0 /. 1048576.0)
        (float_of_int !cap *. 8.0 /. 1048576.0))
    emgr.Duck_fts.indexes;
  let hits_of mgr db q limit weights =
    match Duck_fts.search_weighted mgr db "t_fts" q limit weights with
    | Ok (_, hits) ->
        List.map
          (fun (score, row) ->
            (score, match row with D.Text id :: _ -> id | _ -> "?"))
          hits
    | Error e -> failwith e.D.message
  in
  let t0 = Unix.gettimeofday () in
  let hot_hits = hits_of emgr edb phrase 100 [] in
  Printf.printf "bench271 embedded hot_search_ms=%.2f hits=%d\n%!"
    ((Unix.gettimeofday () -. t0) *. 1000.0)
    (List.length hot_hits);
  let live_hot = live_mib "materialized-after-search" in
  let t0 = Unix.gettimeofday () in
  let demoted = Duck_fts.demote_materialized emgr in
  let demote_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
  let t0 = Unix.gettimeofday () in
  Gc.compact ();
  ignore (D.malloc_trim ());
  let compact_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
  Printf.printf
    "bench271 demote_to_packed_ms=%.2f compact_ms=%.2f\n%!"
    demote_ms compact_ms;
  check "demote to packed" (demoted && Duck_fts.has_packed emgr);
  let live_packed = live_mib "packed-demoted" in
  check "packed live under quarter of materialized"
    (live_packed < live_mat /. 4.0);
  let t0 = Unix.gettimeofday () in
  let packed_hits = hits_of emgr edb phrase 100 [] in
  let packed_first_ms =
    (Unix.gettimeofday () -. t0) *. 1000.0
  in
  let t0 = Unix.gettimeofday () in
  let packed_hits2 = hits_of emgr edb phrase 100 [] in
  let packed_repeat_ms =
    (Unix.gettimeofday () -. t0) *. 1000.0
  in
  Printf.printf
    "bench271 embedded packed_first_ms=%.2f \
     packed_repeat_ms=%.2f\n%!"
    packed_first_ms packed_repeat_ms;
  check "packed phrase hits exact vs materialized"
    (packed_hits = hot_hits && packed_hits2 = hot_hits);
  let _live_packed_search = live_mib "packed-after-search" in
  check "packed retained after search (no decode)"
    (Duck_fts.has_packed emgr
     && not (Duck_fts.has_materialized emgr));
  (* packed differential: term/prefix/initial/
     absent/weights/limit vs a fresh materialized
     manager on a copy *)
  let ref_file = Filename.concat dir "ref.duck" in
  copy_file emb_file ref_file;
  copy_file (emb_file ^ ".ftsidx") (ref_file ^ ".ftsidx");
  let rdb = diec (D.load_classified ref_file) in
  let rmgr = Duck_fts.create_manager ref_file in
  rmgr.Duck_fts.drop_doc_rows <- true;
  Unix.putenv "OPENCODE_DUCK_FTS_PACKED" "off";
  let diff_queries =
    [ ("database", 100, []);
      ("datab*", 100, []);
      ("^database", 100, []);
      ("row12345", 10, []);
      ("nosuchtoken", 10, []);
      (phrase, 7, []);
      (phrase, 100, [ 2.5 ]);
      ("database", 100, [ 0.5 ]);
      ("\"cache session message\"", 100, []);
      ("\"database cache\"*", 100, []) ]
  in
  let ref_results =
    List.map
      (fun (q, limit, w) -> hits_of rmgr rdb q limit w)
      diff_queries
  in
  Unix.putenv "OPENCODE_DUCK_FTS_PACKED" "";
  let packed_results =
    List.map
      (fun (q, limit, w) -> hits_of emgr edb q limit w)
      diff_queries
  in
  check "packed differential term/prefix/phrase/weights exact"
    (packed_results = ref_results);
  (* complex shapes fall back to decode, exact *)
  let complex_queries =
    [ "database AND cache";
      "database OR nosuchtoken";
      "database NOT cache";
      "NEAR(database cache, 3)";
      "body: database";
      "\"database cache\"*" ]
  in
  let complex_ok =
    List.for_all
      (fun q ->
        Unix.putenv "OPENCODE_DUCK_FTS_PACKED" "off";
        let expected = hits_of rmgr rdb q 100 [] in
        Unix.putenv "OPENCODE_DUCK_FTS_PACKED" "";
        hits_of emgr edb q 100 [] = expected)
      complex_queries
  in
  check "complex shapes fallback exact" complex_ok;
  (* snippet fallback exact *)
  let snippet_of mgr db =
    match
      Duck_fts.snippet mgr db "t_fts" phrase 5 0 "[" "]" "..." 8
    with
    | Ok (_, hits) ->
        List.map (fun (score, _, text) -> (score, text)) hits
    | Error e -> failwith e.D.message
  in
  Unix.putenv "OPENCODE_DUCK_FTS_PACKED" "off";
  let ref_snippet = snippet_of rmgr rdb in
  Unix.putenv "OPENCODE_DUCK_FTS_PACKED" "";
  check "snippet fallback exact"
    (snippet_of emgr edb = ref_snippet);
  (* corrupt sidecar: checksum fails, packed
     creation refuses, decode path rebuilds exact *)
  let cor_file = Filename.concat dir "corrupt.duck" in
  copy_file emb_file cor_file;
  copy_file (emb_file ^ ".ftsidx") (cor_file ^ ".ftsidx");
  let sidecar = read_file (cor_file ^ ".ftsidx") in
  let corrupted = Bytes.of_string sidecar in
  let at = Bytes.length corrupted - 10 in
  Bytes.set corrupted at
    (Char.chr (Char.code (Bytes.get corrupted at) lxor 0xff));
  let oc = open_out_bin (cor_file ^ ".ftsidx") in
  output_bytes oc corrupted;
  close_out oc;
  let cdb = diec (D.load_classified cor_file) in
  let cmgr = Duck_fts.create_manager cor_file in
  cmgr.Duck_fts.drop_doc_rows <- true;
  check "corrupt sidecar search exact (rebuild fallback)"
    (hits_of cmgr cdb phrase 100 [] = hot_hits);
  (* churn reload守成: fresh load + packed search *)
  let reload_times =
    List.init 5 (fun _ ->
        let t0 = Unix.gettimeofday () in
        let ldb = diec (D.load_classified emb_file) in
        let lmgr = Duck_fts.create_manager emb_file in
        lmgr.Duck_fts.drop_doc_rows <- true;
        let hits = hits_of lmgr ldb phrase 100 [] in
        assert (hits = hot_hits);
        (Unix.gettimeofday () -. t0) *. 1000.0)
  in
  Printf.printf
    "bench271 churn reload+packed_search median_ms=%.2f\n%!"
    (median reload_times);
  ignore live_hot;
  (* ---- daemon tradeoff curve: demote policies
     A packed-off/idle-floor (phase270),
     B packed + demote-after-search (default),
     C packed + idle demote only.
     Pinned harness: 2 warmup + 5 measured,
     median, loadavg recorded. ---- *)
  let spawn exe file sock env_extra =
    let overridden =
      List.map
        (fun kv ->
          match String.index_opt kv '=' with
          | Some i -> String.sub kv 0 (i + 1)
          | None -> kv)
        env_extra
    in
    let env =
      Array.append
        (Unix.environment ()
         |> Array.to_list
         |> List.filter (fun kv ->
                not
                  (List.exists
                     (fun prefix ->
                       String.length kv >= String.length prefix
                       && String.sub kv 0 (String.length prefix)
                          = prefix)
                     overridden))
         |> Array.of_list)
        (Array.of_list env_extra)
    in
    Unix.create_process_env exe
      [| exe; "serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
  in
  let helpers_of file daemon_pid =
    pids_matching file
    |> List.filter (fun hp -> hp <> daemon_pid)
  in
  let tree_pss label file pid =
    let d = print_split (label ^ "-daemon") pid in
    let h =
      List.fold_left
        (fun acc hp ->
          acc + (print_split (label ^ "-helper") hp).pss)
        0 (helpers_of file pid)
    in
    d.pss + h
  in
  let create_run ?(env_extra = []) tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn duck file sock
        ("OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" :: env_extra)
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
          let search () =
            let t = Unix.gettimeofday () in
            let ok =
              match
                Duck_serve.call client "fts_search"
                  [ "t_fts"; phrase; "100" ]
              with
              | Ok (n :: _) -> n = "100"
              | _ -> false
            in
            ((Unix.gettimeofday () -. t) *. 1000.0, ok)
          in
          let search1_ms, ok1 = search () in
          let burst_ms, okb = search () in
          let tree_hot = tree_pss (tag ^ "-hot") file pid in
          Unix.sleepf 1.2;
          let tree_steady =
            tree_pss (tag ^ "-steady") file pid
          in
          let search2_ms, ok2 = search () in
          let search3_ms, ok3 = search () in
          let tree_after =
            tree_pss (tag ^ "-after") file pid
          in
          Printf.printf
            "bench271 %s create_ms=%.1f search1_ms=%.1f \
             burst_ms=%.1f search2_ms=%.1f search3_ms=%.1f \
             tree_hot_Pss=%dKiB tree_steady_Pss=%dKiB \
             tree_after_Pss=%dKiB\n%!"
            tag create_ms search1_ms burst_ms search2_ms search3_ms
            tree_hot tree_steady tree_after;
          Duck_serve.close_client client;
          ( created, ok1 && okb && ok2 && ok3, create_ms,
            search2_ms, search3_ms, float_of_int tree_hot,
            float_of_int tree_steady, float_of_int tree_after,
            burst_ms )
      | _ ->
          ( Error (D.classified D.Other_error "connect"), false,
            0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 )
    in
    List.iter
      (fun hp ->
        try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
      (helpers_of file pid);
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  let policy name env_extra =
    Printf.printf "bench271 policy %s loadavg %s\n%!" name
      (loadavg ());
    let warmups =
      List.init 2 (fun rep ->
          create_run ~env_extra
            (Printf.sprintf "%s-warm%d" name rep))
    in
    let runs =
      List.init 5 (fun rep ->
          create_run ~env_extra
            (Printf.sprintf "%s-create%d" name rep))
    in
    let med f = median (List.map f runs) in
    Printf.printf
      "bench271 policy %s create_median_ms=%.1f \
       burst_median_ms=%.1f search2_median_ms=%.1f \
       search3_median_ms=%.1f \
       tree_hot_median_KiB=%.0f tree_steady_median_KiB=%.0f \
       tree_after_median_KiB=%.0f loadavg %s\n%!"
      name
      (med (fun (_, _, ms, _, _, _, _, _, _) -> ms))
      (med (fun (_, _, _, _, _, _, _, _, ms) -> ms))
      (med (fun (_, _, _, ms, _, _, _, _, _) -> ms))
      (med (fun (_, _, _, _, ms, _, _, _, _) -> ms))
      (med (fun (_, _, _, _, _, p, _, _, _) -> p))
      (med (fun (_, _, _, _, _, _, p, _, _) -> p))
      (med (fun (_, _, _, _, _, _, _, p, _) -> p))
      (loadavg ());
    check
      (Printf.sprintf "policy %s create+search exact" name)
      (List.for_all
         (fun (c, s, _, _, _, _, _, _, _) -> c = Ok [] && s)
         (warmups @ runs));
    runs
  in
  let runs_a =
    policy "A-packed-off"
      [ "OPENCODE_DUCK_FTS_PACKED=off";
        "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES=0" ]
  in
  let runs_b =
    policy "B-packed-after-search"
      [ "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES=1" ]
  in
  let runs_c =
    policy "C-packed-idle"
      [ "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES=0" ]
  in
  let med_of runs f = median (List.map f runs) in
  check "packed search2 beats decode search2 (B < A)"
    (med_of runs_b (fun (_, _, _, ms, _, _, _, _, _) -> ms)
     < med_of runs_a (fun (_, _, _, ms, _, _, _, _, _) -> ms));
  check "packed steady tree under 12MiB (B)"
    (med_of runs_b (fun (_, _, _, _, _, _, p, _, _) -> p)
     < 12288.0);
  check "packed steady tree under 12MiB (C)"
    (med_of runs_c (fun (_, _, _, _, _, _, p, _, _) -> p)
     < 12288.0);
  (* ---- GC knob curve (build median vs hot
     peak), policy B shape, 1 warmup + 3 ---- *)
  List.iter
    (fun overhead ->
      let env_extra =
        [ Printf.sprintf "OPENCODE_DUCK_FTS_GC_OVERHEAD=%d"
            overhead ]
      in
      let tag = Printf.sprintf "gc%d" overhead in
      ignore (create_run ~env_extra (tag ^ "-warm"));
      let runs =
        List.init 3 (fun rep ->
            create_run ~env_extra
              (Printf.sprintf "%s-%d" tag rep))
      in
      Printf.printf
        "bench271 gc overhead=%d create_median_ms=%.1f \
         tree_hot_median_KiB=%.0f loadavg %s\n%!"
        overhead
        (med_of runs (fun (_, _, ms, _, _, _, _, _, _) -> ms))
        (med_of runs (fun (_, _, _, _, _, p, _, _, _) -> p))
        (loadavg ());
      check
        (Printf.sprintf "gc overhead %d exact" overhead)
        (List.for_all
           (fun (c, s, _, _, _, _, _, _, _) -> c = Ok [] && s)
           runs))
    [ 20; 40; 80 ];
  (* ---- load-only first search, packed on/off ---- *)
  let loadonly tag env_extra =
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn duck emb_file sock
        ("OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" :: env_extra)
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some emb_file) with
      | Duck_serve.Connected c ->
          ignore (Duck_serve.call c "ping" []);
          let t0 = Unix.gettimeofday () in
          let ok =
            match
              Duck_serve.call c "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
          Unix.sleepf 0.6;
          let tree = tree_pss tag emb_file pid in
          Printf.printf
            "bench271 %s first_search_ms=%.1f tree_Pss=%dKiB\n%!"
            tag ms tree;
          Duck_serve.close_client c;
          (ok, ms, float_of_int tree)
      | _ -> (false, 0.0, 0.0)
    in
    List.iter
      (fun hp ->
        try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
      (helpers_of emb_file pid);
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  let lo_on =
    List.init 3 (fun rep ->
        loadonly (Printf.sprintf "loadonly-on%d" rep) [])
  in
  let lo_off =
    List.init 3 (fun rep ->
        loadonly
          (Printf.sprintf "loadonly-off%d" rep)
          [ "OPENCODE_DUCK_FTS_PACKED=off" ])
  in
  Printf.printf
    "bench271 loadonly packed_on median_ms=%.1f \
     tree_KiB=%.0f packed_off median_ms=%.1f tree_KiB=%.0f\n%!"
    (median (List.map (fun (_, ms, _) -> ms) lo_on))
    (median (List.map (fun (_, _, p) -> p) lo_on))
    (median (List.map (fun (_, ms, _) -> ms) lo_off))
    (median (List.map (fun (_, _, p) -> p) lo_off));
  check "load-only exact both"
    (List.for_all (fun (ok, _, _) -> ok) (lo_on @ lo_off));
  (* ---- kill-9 durability on packed path ---- *)
  let kfile = Filename.concat dir "kill9.duck" in
  copy_file duck_file kfile;
  let kill9_round tag create =
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn duck kfile sock
        [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some kfile) with
      | Duck_serve.Connected c ->
          ignore (Duck_serve.call c "ping" []);
          let created =
            if create then
              Duck_serve.call c "fts_create"
                [ "t_fts"; "t"; "body"; "unicode61" ]
            else Ok []
          in
          let ok =
            match
              Duck_serve.call c "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          (* second search is the packed one *)
          let ok2 =
            match
              Duck_serve.call c "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          Duck_serve.close_client c;
          (created, ok && ok2)
      | _ -> (Error (D.classified D.Other_error "c"), false)
    in
    List.iter
      (fun hp ->
        try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
      (helpers_of kfile pid);
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  let kc, ks = kill9_round "kill9-r1" true in
  check "packed create+search exact (kill9 r1)"
    (kc = Ok [] && ks);
  let _kc2, ks2 = kill9_round "kill9-r2" false in
  check "searchable after kill-9 restart (packed)" ks2;
  (* ---- attached + ryw on packed path ---- *)
  let afile = Filename.concat dir "att.duck" in
  copy_file duck_file afile;
  let auxfile = Filename.concat dir "att-aux.duck" in
  let adb = D.open_db () in
  must (D.create_table_classified adb "u" [ "id"; "body" ]);
  must
    (D.insert_classified adb "u"
       [ D.Text "a1"; D.Text "attached body" ]);
  must (D.save_classified adb auxfile);
  let asock = Filename.concat dir "att.sock" in
  let apid =
    spawn duck afile asock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists asock));
  (match Duck_serve.connect_tagged asock (Some afile) with
   | Duck_serve.Connected c ->
       ignore (Duck_serve.call c "ping" []);
       let attach_ok =
         Duck_serve.call c "attach" [ "aux"; auxfile; "rw" ]
         = Ok []
       in
       let created =
         Duck_serve.call c "fts_create"
           [ "t_fts"; "t"; "body"; "unicode61" ]
       in
       let search_ok q =
         match Duck_serve.call c "fts_search" [ "t_fts"; q; "100" ] with
         | Ok (n :: _) -> n
         | _ -> "?"
       in
       let s1 = search_ok phrase in
       let s2 = search_ok phrase in
       ignore
         (Duck_serve.call c "row_put"
            [ "t"; "Tatt271"; "Tzzatt271 body"; "I1" ]);
       let ryw = search_ok "zzatt271" in
       let detach_ok = Duck_serve.call c "detach" [ "aux" ] = Ok [] in
       let s3 = search_ok phrase in
       check "attached packed create/search/ryw/detach exact"
         (attach_ok && created = Ok [] && s1 = "100" && s2 = "100"
          && ryw = "1" && detach_ok && s3 = "100");
       Duck_serve.close_client c
   | _ -> check "attached connect" false);
  Unix.kill apid Sys.sigkill;
  ignore (Unix.waitpid [] apid);
  Printf.printf "bench271 loadavg_end %s\n%!" (loadavg ());
  Printf.printf "phase271 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

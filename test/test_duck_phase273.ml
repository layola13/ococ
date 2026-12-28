(* Phase 273 probe: fold/resolve CPU (packed
   representation, less materialization; lookup
   structure/cache/precompute), hot-peak budget
   gate, churn reload / mixed p95 guard.
   Synthetic 20000-row shape as phase251-272.
   Build CPU is measured embedded (no ack fsync;
   sidecar persist is cache write without fsync)
   and separated from delegated create, whose
   registry-commit fsync is the ack point. *)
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
      (Printf.sprintf "duck273-%s-%d" label (Unix.getpid ()))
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
    "split273 %s pid=%d Pss=%dKiB Anonymous=%d \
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

(* Phase 273 knobs under A/B: fused append+tail,
   C seen probe, fold window fast decode.  The
   dtok-store skip (no-fallback shape) is in
   both arms. *)
let set_phase273 on =
  Duck_fts.build_append_tail_c_enabled := on;
  Duck_fts.seen_c_enabled := on;
  D.fold_fast_decode_enabled := on

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID";
      "OPENCODE_DUCK_FTS_PACKED";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCH";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES";
      "OPENCODE_DUCK_FTS_DEMOTE";
      "OPENCODE_DUCK_FTS_BUILD_OVERLAP" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase273 section present"
    (contains duck_doc "第二百七十三阶段");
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
  Printf.printf "bench273 loadavg_start %s\n%!" (loadavg ());
  let dir = tmpdir "bench" in
  let duck_file = Filename.concat dir "bench.duck" in
  let make_file path =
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
    must (D.save_classified db path)
  in
  make_file duck_file;
  let phrase = "\"database cache\"" in
  Printf.printf "bench273 db_file_bytes=%d\n%!"
    (Unix.stat duck_file).Unix.st_size;
  (* ---- fold-only CPU: window fast decode A/B ---- *)
  let fold_run () =
    let edb = diec (D.load_classified duck_file) in
    let total = ref 0 in
    Gc.compact ();
    let a0 = Gc.allocated_bytes () in
    let t0 = Unix.gettimeofday () in
    (match
       D.fold_rows_streaming_classified edb "t" ()
         (fun () row ->
           match row with
           | [ _; D.Text b; _ ] ->
               total := !total + String.length b
           | _ -> ())
     with
     | Ok () -> ()
     | Error e -> failwith e.D.message);
    let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let alloc = (Gc.allocated_bytes () -. a0) /. 1048576.0 in
    (ms, alloc, !total)
  in
  let fold_pairs =
    List.init 7 (fun rep ->
        if rep mod 2 = 0 then begin
          D.fold_fast_decode_enabled := true;
          let on = fold_run () in
          D.fold_fast_decode_enabled := false;
          let off = fold_run () in
          (on, off)
        end
        else begin
          D.fold_fast_decode_enabled := false;
          let off = fold_run () in
          D.fold_fast_decode_enabled := true;
          let on = fold_run () in
          (on, off)
        end)
  in
  D.fold_fast_decode_enabled := true;
  let fold_warm = List.filteri (fun i _ -> i >= 2) fold_pairs in
  let fold_on =
    median (List.map (fun ((ms, _, _), _) -> ms) fold_warm)
  in
  let fold_off =
    median (List.map (fun (_, (ms, _, _)) -> ms) fold_warm)
  in
  Printf.printf
    "bench273 fold-only fast_median_ms=%.2f \
     slow_median_ms=%.2f alloc_fast_MiB=%.2f \
     alloc_slow_MiB=%.2f loadavg %s\n%!"
    fold_on fold_off
    (median (List.map (fun ((_, a, _), _) -> a) fold_warm))
    (median (List.map (fun (_, (_, a, _)) -> a) fold_warm))
    (loadavg ());
  check "fold-only exact both arms"
    (List.for_all
       (fun ((_, _, t1), (_, _, t2)) -> t1 = t2 && t1 > 0)
       fold_pairs);
  check "fold-only fast under 30ms budget" (fold_on < 30.0);
  (* ---- embedded build CPU A/B (no ack fsync) ---- *)
  let emb_run tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let edb = diec (D.load_classified file) in
    let emgr = Duck_fts.create_manager file in
    emgr.Duck_fts.drop_doc_rows <- true;
    Gc.compact ();
    let alloc0 = Gc.allocated_bytes () in
    let t0 = Unix.gettimeofday () in
    must (Duck_fts.refresh emgr edb "t_fts");
    let build_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let alloc_mb =
      (Gc.allocated_bytes () -. alloc0) /. 1048576.0
    in
    Duck_fts.timing269_flush ();
    let hits =
      match
        Duck_fts.search_weighted emgr edb "t_fts" phrase 100 []
      with
      | Ok (_, hits) -> List.length hits
      | Error e -> failwith e.D.message
    in
    let sidecar =
      try read_file (file ^ ".ftsidx") with Sys_error _ -> ""
    in
    Printf.printf
      "bench273 %s build_refresh_ms=%.1f alloc_MiB=%.1f \
       hits=%d sidecar_bytes=%d\n%!"
      tag build_ms alloc_mb hits (String.length sidecar);
    (build_ms, hits, sidecar)
  in
  let emb_pairs =
    List.init 7 (fun rep ->
        if rep mod 2 = 0 then begin
          set_phase273 true;
          let on = emb_run (Printf.sprintf "emb-on%d" rep) in
          set_phase273 false;
          let off = emb_run (Printf.sprintf "emb-off%d" rep) in
          (on, off)
        end
        else begin
          set_phase273 false;
          let off = emb_run (Printf.sprintf "emb-off%d" rep) in
          set_phase273 true;
          let on = emb_run (Printf.sprintf "emb-on%d" rep) in
          (on, off)
        end)
  in
  set_phase273 true;
  let emb_warm = List.filteri (fun i _ -> i >= 2) emb_pairs in
  let emb_on =
    median (List.map (fun ((ms, _, _), _) -> ms) emb_warm)
  in
  let emb_off =
    median (List.map (fun (_, (ms, _, _)) -> ms) emb_warm)
  in
  Printf.printf
    "bench273 embedded build CPU on_median_ms=%.1f \
     off_median_ms=%.1f loadavg %s\n%!"
    emb_on emb_off (loadavg ());
  check "embedded build exact both arms"
    (List.for_all
       (fun ((_, h1, _), (_, h2, _)) -> h1 = 100 && h2 = 100)
       emb_pairs);
  check "embedded build median under 220ms budget"
    (emb_on < 220.0);
  (* sidecar byte equality on the same db file:
     refresh on, capture; delete sidecar, refresh
     off, compare.  Trust stat names the same
     unchanged db file both times. *)
  let sidecar_of tag on =
    set_phase273 on;
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let edb = diec (D.load_classified file) in
    let mgr = Duck_fts.create_manager file in
    mgr.Duck_fts.drop_doc_rows <- true;
    must (Duck_fts.refresh mgr edb "t_fts");
    Printf.printf "bench273 sidecar fp1=%s\n%!"
      (Hashtbl.find mgr.Duck_fts.indexes "t_fts")
        .Duck_fts.fingerprint;
    let bytes = read_file (file ^ ".ftsidx") in
    Sys.remove (file ^ ".ftsidx");
    let edb2 = diec (D.load_classified file) in
    let mgr2 = Duck_fts.create_manager file in
    mgr2.Duck_fts.drop_doc_rows <- true;
    set_phase273 (not on);
    must (Duck_fts.refresh mgr2 edb2 "t_fts");
    Printf.printf "bench273 sidecar fp2=%s\n%!"
      (Hashtbl.find mgr2.Duck_fts.indexes "t_fts")
        .Duck_fts.fingerprint;
    set_phase273 true;
    (bytes, read_file (file ^ ".ftsidx"))
  in
  let fp_of tag setup =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let edb = diec (D.load_classified file) in
    let mgr = Duck_fts.create_manager file in
    mgr.Duck_fts.drop_doc_rows <- true;
    setup ();
    must (Duck_fts.refresh mgr edb "t_fts");
    set_phase273 true;
    let fp =
      (Hashtbl.find mgr.Duck_fts.indexes "t_fts")
        .Duck_fts.fingerprint
    in
    Printf.printf "bench273 fp %s=%s\n%!" tag fp;
    fp
  in
  (* fingerprint determinism across arms: the
     phase-268 C digest/key stubs cached raw
     pointers across an allocation, so a minor
     GC promotion made doc keys/fingerprints
     nondeterministic until phase273 re-derived
     the pointers after allocating *)
  let fps =
    [ fp_of "fp-on" (fun () -> set_phase273 true);
      fp_of "fp-on2" (fun () -> set_phase273 true);
      fp_of "fp-off" (fun () -> set_phase273 false);
      fp_of "fp-seen-off" (fun () ->
          set_phase273 true;
          Duck_fts.seen_c_enabled := false);
      fp_of "fp-fold-off" (fun () ->
          set_phase273 true;
          D.fold_fast_decode_enabled := false);
      fp_of "fp-append-off" (fun () ->
          set_phase273 true;
          Duck_fts.build_append_tail_c_enabled := false) ]
  in
  check "fingerprint deterministic across arms"
    (List.for_all (fun fp -> fp = List.hd fps) fps);
  let sc_on, sc_off = sidecar_of "sidecar-eq" true in
  Printf.printf "bench273 sidecar bytes on=%d off=%d\n%!"
    (String.length sc_on) (String.length sc_off);
  (let rec first_diff i =
     if i >= min (String.length sc_on) (String.length sc_off)
     then -1
     else if sc_on.[i] <> sc_off.[i] then i
     else first_diff (i + 1)
   in
   let d = first_diff 42 in
   if d >= 0 then
     Printf.printf
       "bench273 sidecar first_diff=%d on=%02x off=%02x\n%!" d
       (Char.code sc_on.[d]) (Char.code sc_off.[d]));
  check "sidecar bytes equal on/off (20k shape)"
    (sc_on = sc_off && String.length sc_on > 0);
  (* ---- differential small shapes ---- *)
  let small_file tag rows =
    let file = Filename.concat dir (tag ^ ".duck") in
    let sdb = D.open_db () in
    must (D.create_table_classified sdb "t" [ "id"; "body"; "n" ]);
    List.iteri
      (fun i (body, n) ->
        must
          (D.insert_classified sdb "t"
             [ D.Text (key_of i); D.Text body; n ]))
      rows;
    (match
       Duck_fts.create_with_tokenizer sdb "t_fts" "t" "body"
         "unicode61"
     with
     | Ok true -> ()
     | _ -> failwith "small registry");
    must (D.save_classified sdb file);
    file
  in
  let big_body =
    String.concat " "
      (List.init 3000 (fun i ->
           Printf.sprintf "tok%d database cache" (i mod 97)))
  in
  let small_rows =
    [ ("Database CACHE database cache Row1", D.Int 1L);
      ("cache session CACHE message", D.Int (-42L));
      ("Ünïcode database wörld cache", D.Null);
      ("row1 row1 row1 database", D.Int Int64.min_int);
      ("", D.Int 0L);
      ("DATABASE", D.Int 1234567890123L);
      (* duplicate rows: seen occurrence suffixes *)
      ("dup database cache", D.Int 7L);
      ("dup database cache", D.Int 7L);
      ("dup database cache", D.Int 7L);
      (* long text: tag-9 varint length + window
         crossing; many distincts *)
      (big_body, D.Int 9L);
      (String.make 300 'x' ^ " database", D.Int 10L);
      (String.concat " "
         (List.init 200 (fun i ->
              Printf.sprintf "tok%d database" (i mod 37))),
       D.Int 11L) ]
  in
  let search_all mgr sdb =
    List.map
      (fun (q, w) ->
        match
          Duck_fts.search_weighted mgr sdb "t_fts" q 100 w
        with
        | Ok (_, hits) ->
            List.map
              (fun (score, row) ->
                (score,
                 match row with D.Text id :: _ -> id | _ -> "?"))
              hits
        | Error e -> failwith e.D.message)
      [ ("database", []); ("\"database cache\"", []);
        ("cache", [ 2.5 ]); ("datab*", []); ("row1", []);
        ("tok7", []); ("dup", []); ("nosuchtoken", []) ]
  in
  let build_small tag on =
    let file = small_file tag small_rows in
    let sdb = diec (D.load_classified file) in
    (* fold differential on the same file *)
    let fold_rows () =
      let acc = ref [] in
      (match
         D.fold_rows_streaming_classified sdb "t" ()
           (fun () row -> acc := row :: !acc)
       with
       | Ok () -> ()
       | Error e -> failwith e.D.message);
      List.rev !acc
    in
    D.fold_fast_decode_enabled := true;
    let rows_fast = fold_rows () in
    D.fold_fast_decode_enabled := false;
    let rows_slow = fold_rows () in
    D.fold_fast_decode_enabled := true;
    let mgr = Duck_fts.create_manager file in
    mgr.Duck_fts.drop_doc_rows <- true;
    set_phase273 on;
    must (Duck_fts.refresh mgr sdb "t_fts");
    set_phase273 true;
    (rows_fast = rows_slow, search_all mgr sdb,
     read_file (file ^ ".ftsidx"))
  in
  let fold_eq_on, small_on, _ = build_small "small-on" true in
  let fold_eq_off, small_off, _ = build_small "small-off" false in
  check "fold fast/slow rows equal (null/int/big/dup shapes)"
    (fold_eq_on && fold_eq_off);
  check "phase273 differential exact (upper/fallback/dup/big)"
    (small_on = small_off);
  (* corrupt segment: checksum error identical
     both arms *)
  let corrupt_file = Filename.concat dir "corrupt.duck" in
  copy_file duck_file corrupt_file;
  let data = Bytes.of_string (read_file corrupt_file) in
  let at = Bytes.length data / 2 in
  Bytes.set data at
    (Char.chr (Char.code (Bytes.get data at) lxor 0xff));
  let oc = open_out_bin corrupt_file in
  output_bytes oc data;
  close_out oc;
  let corrupt_err on =
    D.fold_fast_decode_enabled := on;
    let result =
      match D.load_classified corrupt_file with
      | Error e -> e.D.message
      | Ok cdb -> (
          match
            D.fold_rows_streaming_classified cdb "t" ()
              (fun () _ -> ())
          with
          | Ok () -> "ok"
          | Error e -> e.D.message)
    in
    D.fold_fast_decode_enabled := true;
    result
  in
  let err_on = corrupt_err true in
  let err_off = corrupt_err false in
  Printf.printf "bench273 corrupt err on=%s off=%s\n%!" err_on
    err_off;
  check "corrupt segment error equal on/off"
    (err_on = err_off && err_on <> "ok");
  (* ---- daemon delegated create + hot budget gate ---- *)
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
    let helpers = helpers_of file pid in
    let h =
      List.fold_left
        (fun acc hp ->
          acc + (print_split (label ^ "-helper") hp).pss)
        0 helpers
    in
    let hwm =
      List.fold_left
        (fun acc hp -> max acc (split_of hp).hwm) 0 helpers
    in
    (d.pss + h, hwm)
  in
  let create_run tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn duck file sock
        [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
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
          let tree_hot, helper_hwm =
            tree_pss (tag ^ "-hot") file pid
          in
          Unix.sleepf 1.2;
          let tree_steady, _ =
            tree_pss (tag ^ "-steady") file pid
          in
          let search2_ms, ok2 = search () in
          let repeats = List.init 5 (fun _ -> search ()) in
          let repeat_ms = median (List.map fst repeats) in
          let ok3 = List.for_all snd repeats in
          let tree_after, _ =
            tree_pss (tag ^ "-after") file pid
          in
          Printf.printf
            "bench273 %s create_ms=%.1f search1_ms=%.1f \
             burst_ms=%.1f search2_ms=%.1f repeat_ms=%.1f \
             tree_hot_Pss=%dKiB tree_steady_Pss=%dKiB \
             tree_after_Pss=%dKiB helper_VmHWM=%dKiB\n%!"
            tag create_ms search1_ms burst_ms search2_ms
            repeat_ms tree_hot tree_steady tree_after
            helper_hwm;
          Duck_serve.close_client client;
          ( created, ok1 && okb && ok2 && ok3, create_ms,
            search2_ms, repeat_ms, float_of_int tree_hot,
            float_of_int tree_steady,
            float_of_int tree_after, burst_ms,
            float_of_int helper_hwm )
      | _ ->
          ( Error (D.classified D.Other_error "connect"), false,
            0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0 )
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
  Printf.printf "bench273 policy default loadavg %s\n%!"
    (loadavg ());
  let warmups =
    List.init 2 (fun rep ->
        create_run (Printf.sprintf "default-warm%d" rep))
  in
  let runs =
    List.init 5 (fun rep ->
        create_run (Printf.sprintf "default-create%d" rep))
  in
  let med f = median (List.map f runs) in
  let create_med = med (fun (_, _, ms, _, _, _, _, _, _, _) -> ms) in
  let search2_med = med (fun (_, _, _, ms, _, _, _, _, _, _) -> ms) in
  let repeat_med = med (fun (_, _, _, _, ms, _, _, _, _, _) -> ms) in
  let hot_med = med (fun (_, _, _, _, _, p, _, _, _, _) -> p) in
  let steady_med = med (fun (_, _, _, _, _, _, p, _, _, _) -> p) in
  let after_med = med (fun (_, _, _, _, _, _, _, p, _, _) -> p) in
  let hwm_med = med (fun (_, _, _, _, _, _, _, _, _, h) -> h) in
  Printf.printf
    "bench273 policy default create_median_ms=%.1f \
     search2_median_ms=%.1f repeat_median_ms=%.1f \
     tree_hot_median_KiB=%.0f tree_steady_median_KiB=%.0f \
     tree_after_median_KiB=%.0f helper_hwm_median_KiB=%.0f \
     loadavg %s\n%!"
    create_med search2_med repeat_med hot_med steady_med
    after_med hwm_med (loadavg ());
  check "policy default create+search exact"
    (List.for_all
       (fun (c, s, _, _, _, _, _, _, _, _) -> c = Ok [] && s)
       (warmups @ runs));
  check "create median under 240ms budget" (create_med < 240.0);
  (* hot-peak budget gate (lion: guard peak +
     duration, do not sacrifice repeat/first
     search for amplitude) *)
  check "hot tree peak under 32MiB budget gate"
    (hot_med < 32768.0);
  check "steady tree under 16MiB budget" (steady_med < 16384.0);
  check "packed repeat median under 20ms budget"
    (repeat_med < 20.0);
  check "idle first search median under 20ms budget"
    (search2_med < 20.0);
  (* hot-peak duration: poll tree Pss after
     create + first search until steady band *)
  let dur_file = Filename.concat dir "dur.duck" in
  copy_file duck_file dur_file;
  let dur_sock = Filename.concat dir "dur.sock" in
  let dur_pid =
    spawn duck dur_file dur_sock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dur_sock));
  (match Duck_serve.connect_tagged dur_sock (Some dur_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       ignore
         (Duck_serve.call client "fts_create"
            [ "t_fts"; "t"; "body"; "unicode61" ]);
       ignore
         (Duck_serve.call client "fts_search"
            [ "t_fts"; phrase; "100" ]);
       let t_hot = Unix.gettimeofday () in
       let rec poll k =
         let tree, hwm = tree_pss "dur" dur_file dur_pid in
         Printf.printf
           "bench273 hot-duration t=%.1fs tree_Pss=%dKiB \
            helper_VmHWM=%dKiB\n%!"
           (Unix.gettimeofday () -. t_hot) tree hwm;
         if tree < 16384 || k >= 30 then
           (tree, Unix.gettimeofday () -. t_hot)
         else begin
           Unix.sleepf 0.1;
           poll (k + 1)
         end
       in
       let settled, settle_s = poll 0 in
       Printf.printf
         "bench273 hot settle_s=%.2f settled_Pss=%dKiB\n%!"
         settle_s settled;
       check "hot peak settles under 16MiB within 3s idle"
         (settled < 16384 && settle_s < 3.0);
       Duck_serve.close_client client
   | _ -> check "hot-duration connect" false);
  List.iter
    (fun hp ->
      try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
    (helpers_of dur_file dur_pid);
  Unix.kill dur_pid Sys.sigkill;
  ignore (Unix.waitpid [] dur_pid);
  (* ---- churn reload guard (phase269 shape) ---- *)
  let churn_file = Filename.concat dir "churn.duck" in
  copy_file duck_file churn_file;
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
  let reload_runs =
    List.init 7 (fun rep ->
        Gc.compact ();
        let t0 = Unix.gettimeofday () in
        let db_re = diec (D.load_classified churn_file) in
        let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
        if D.table_row_count db_re "t" <> n_rows then
          failwith "reload count";
        Printf.printf "bench273 churn reload rep%d ms=%.2f\n%!"
          rep ms;
        ms)
  in
  let reload_med =
    median (List.filteri (fun i _ -> i >= 2) reload_runs)
  in
  Printf.printf "bench273 churn reload median_ms=%.2f\n%!"
    reload_med;
  check "churn reload under 120ms budget" (reload_med < 120.0);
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
  (* churn reload + packed search: sidecar
     persisted on the churn file itself, then
     fresh load + search on the same file so the
     trust stat holds (phase271 shape) *)
  let churn_mgr = Duck_fts.create_manager churn_file in
  churn_mgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh churn_mgr churn_re "t_fts");
  let churn_search_runs =
    List.init 5 (fun rep ->
        let t0 = Unix.gettimeofday () in
        let db_re = diec (D.load_classified churn_file) in
        let mgr = Duck_fts.create_manager churn_file in
        mgr.Duck_fts.drop_doc_rows <- true;
        let hits =
          match
            Duck_fts.search_weighted mgr db_re "t_fts" phrase
              100 []
          with
          | Ok (_, h) -> List.length h
          | Error e -> failwith e.D.message
        in
        let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
        Printf.printf
          "bench273 churn reload+search rep%d ms=%.2f hits=%d\n%!"
          rep ms hits;
        (ms, hits))
  in
  check "churn reload+search exact"
    (List.for_all (fun (_, h) -> h = 100) churn_search_runs);
  Printf.printf
    "bench273 churn reload+search median_ms=%.2f\n%!"
    (median (List.map fst churn_search_runs));
  (* ---- mixed reader p95 guard (phase269 shape) ---- *)
  let mixed_file = Filename.concat dir "mixed-base.duck" in
  copy_file duck_file mixed_file;
  let mdb = diec (D.load_classified mixed_file) in
  let mmgr = Duck_fts.create_manager mixed_file in
  mmgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh mmgr mdb "t_fts");
  let mixed_run rep =
    let mfile =
      Filename.concat dir (Printf.sprintf "mixed-%d.duck" rep)
    in
    copy_file mixed_file mfile;
    copy_file (mixed_file ^ ".ftsidx") (mfile ^ ".ftsidx");
    let msock =
      Filename.concat dir (Printf.sprintf "mixed-%d.sock" rep)
    in
    let mpid =
      spawn duck mfile msock
        [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists msock));
    let result =
      match Duck_serve.connect_tagged msock (Some mfile) with
      | Duck_serve.Connected client ->
          ignore (Duck_serve.call client "ping" []);
          let lat_file w =
            Filename.concat dir
              (Printf.sprintf "lat273-%d-%d.txt" rep w)
          in
          let fork_clients n f =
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
            List.for_all
              (fun pid ->
                match Unix.waitpid [] pid with
                | _, Unix.WEXITED 0 -> true
                | _ -> false)
              pids
          in
          let ok_m =
            fork_clients 6 (fun w c ->
                let ok = ref true in
                let lats = ref [] in
                if w < 4 then begin
                  for i = 0 to 199 do
                    let t0 = Unix.gettimeofday () in
                    (match
                       Duck_serve.call c "row_get"
                         [ "t"; "1"; "id";
                           "T"
                           ^ key_of ((w * 200 + i) * 37 mod 10000) ]
                     with
                     | Ok _ -> ()
                     | Error _ -> ok := false);
                    lats :=
                      (Unix.gettimeofday () -. t0) *. 1000.0
                      :: !lats
                  done
                end
                else begin
                  for i = 0 to 49 do
                    let t0 = Unix.gettimeofday () in
                    (match
                       Duck_serve.call c "row_put"
                         [ "t";
                           "T"
                           ^ Printf.sprintf "m273-%d-%d-%d" rep
                               (w - 4) i;
                           "Tconcurrent write body";
                           "I" ^ string_of_int i ]
                     with
                     | Ok _ -> ()
                     | Error _ -> ok := false);
                    lats :=
                      (Unix.gettimeofday () -. t0) *. 1000.0
                      :: !lats
                  done
                end;
                let oc = open_out (lat_file w) in
                List.iter
                  (fun ms -> Printf.fprintf oc "%.3f\n" ms)
                  !lats;
                close_out oc;
                !ok)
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
                         float_of_string (input_line ic) :: !all
                     done
                   with End_of_file -> close_in ic)
                with Sys_error _ -> ())
              ws;
            let a = Array.of_list (List.sort compare !all) in
            let pct q =
              if Array.length a = 0 then 0.
              else
                a.(min (Array.length a - 1)
                     (int_of_float
                        (q *. float_of_int (Array.length a))))
            in
            (Array.length a, pct 0.5, pct 0.95, pct 1.0)
          in
          let n_m, m50, m95, mmax = read_lats [ 0; 1; 2; 3 ] in
          let _n_w, mw50, mw95, mwmax = read_lats [ 4; 5 ] in
          Printf.printf
            "bench273 mixed rep%d reader n=%d p50_ms=%.3f \
             p95_ms=%.3f max_ms=%.3f writer p50_ms=%.3f \
             p95_ms=%.3f max_ms=%.3f ok=%b\n%!"
            rep n_m m50 m95 mmax mw50 mw95 mwmax ok_m;
          Duck_serve.close_client client;
          (ok_m, n_m, m95, mwmax)
      | _ -> (false, 0, 0.0, 0.0)
    in
    Unix.kill mpid Sys.sigkill;
    ignore (Unix.waitpid [] mpid);
    result
  in
  let mixed_results = List.map mixed_run [ 0; 1 ] in
  List.iteri
    (fun rep (ok_m, n_m, m95, mwmax) ->
      check
        (Printf.sprintf "mixed rep%d acked" rep)
        (ok_m && n_m = 800);
      check
        (Printf.sprintf "mixed rep%d reader p95 under 25ms" rep)
        (m95 < 25.0);
      check
        (Printf.sprintf "mixed rep%d writer max under 600ms" rep)
        (mwmax < 600.0))
    mixed_results;
  Printf.printf "bench273 mixed reader p95 median_ms=%.3f\n%!"
    (median (List.map (fun (_, _, m95, _) -> m95) mixed_results));
  (* ---- kill-9 durability ---- *)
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
          Duck_serve.close_client c;
          (created, ok)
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
  check "create+search exact (kill9 r1)" (kc = Ok [] && ks);
  let _kc2, ks2 = kill9_round "kill9-r2" false in
  check "searchable after kill-9 restart" ks2;
  Printf.printf "bench273 loadavg_end %s\n%!" (loadavg ());
  Printf.printf "phase273 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

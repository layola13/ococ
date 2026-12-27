(* Phase 256: FTS first-query knives (segment-skip
   winner fill, deferred doc terms, C slice compare,
   small lazy hashtables), journal replay cross-frame
   coalesce (keyed + full-row 'D' delete runs, slice
   decode), daemon snapshot row_list/fts_list.
   Same synthetic 20000-row shape as phase251-255
   (id index, ~200B bodies, FTS on body); bench256
   lines are median-of-reps, checks are semantic /
   loose only.  Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe test/test_duck_phase256.exe *)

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
      (Printf.sprintf "duck256-%s-%d" label (Unix.getpid ()))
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

let vmhwm_kib pid =
  try
    let status = read_file (Printf.sprintf "/proc/%d/status" pid) in
    String.split_on_char '\n' status
    |> List.find_map (fun line ->
           if contains line "VmHWM:" then
             match String.split_on_char ' ' line
                   |> List.filter (fun x -> x <> "" && x <> "\t") with
             | _ :: n :: _ -> int_of_string_opt (String.trim n)
             | _ -> None
           else None)
  with Sys_error _ -> None

let vmrss_kib pid =
  try
    let status = read_file (Printf.sprintf "/proc/%d/status" pid) in
    String.split_on_char '\n' status
    |> List.find_map (fun line ->
           if contains line "VmRSS:" then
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

(* pids whose cmdline mentions [needle] (helper
   process discovery for RSS accounting) *)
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
  Printf.printf "bench256 %s median_ms=%.3f reps=%d\n%!" label
    med reps;
  med

let sign n = if n < 0 then -1 else if n > 0 then 1 else 0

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
  check "docs phase256 section present"
    (contains duck_doc "第二百五十六阶段");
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

  (* slice compare C stubs vs String.compare *)
  let slice_ok = ref true in
  let samples =
    [ ""; "a"; "aa"; "ab"; "b"; "database"; "databasf";
      "row19999"; "row20000"; "\xff\x00z"; "\x00"; "zzz" ]
  in
  List.iter
    (fun a ->
      List.iter
        (fun b ->
          let buf = "XX" ^ a ^ "YY" ^ b ^ "ZZ" in
          let off_a = 2 in
          let off_b = 2 + String.length a + 2 in
          if
            sign
              (D.slice_compare buf off_a (String.length a) off_b
                 (String.length b))
            <> sign (String.compare a b)
          then slice_ok := false;
          if
            sign
              (D.token_slice_compare a buf off_b (String.length b))
            <> sign (String.compare a b)
          then slice_ok := false)
        samples)
    samples;
  check "slice compare stubs match String.compare" !slice_ok;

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
   | _ -> failwith "fts create");
  must (D.save_classified db duck_file);
  let db = diec (D.load_classified duck_file) in
  check "duck row count" (D.table_row_count db "t" = n_rows);

  (* rows_at_ordinals: segment-skip shapes *)
  let row_exact ord row =
    row
    = [ D.Text (key_of ord); D.Text (body_of ord);
        D.Int (Int64.of_int ord) ]
  in
  let fetched =
    diec
      (D.rows_at_ordinals_classified db "t"
         [ 19999; 0; 5; 5; 1023; 1024; 20000; -1; 999999 ])
  in
  check "rows_at_ordinals spread/dup/out-of-range exact"
    (List.map fst fetched = [ 0; 5; 1023; 1024; 19999 ]
     && List.for_all (fun (o, r) -> row_exact o r) fetched);
  check "rows_at_ordinals empty"
    (diec (D.rows_at_ordinals_classified db "t" []) = []);
  ignore
    (bench "rows_at_ordinals early100" 15 (fun () ->
         diec
           (D.rows_at_ordinals_classified db "t"
              (List.init 100 (fun i -> i)))));
  ignore
    (bench "rows_at_ordinals spread100" 15 (fun () ->
         diec
           (D.rows_at_ordinals_classified db "t"
              (List.init 100 (fun i -> i * 199)))));

  (* ---- FTS first/repeat + deferred terms ---- *)
  let phrase = "\"database cache\"" in
  let mgr = Duck_fts.create_manager duck_file in
  let search q limit =
    match Duck_fts.search_weighted mgr db "t_fts" q limit [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let first_hits = search phrase 100 in
  check "fts phrase count" (List.length first_hits = 100);
  check "fts winner rows exact"
    (List.for_all
       (fun (_, row) ->
         match row with
         | [ D.Text k; D.Text b; D.Int n ] ->
             k = key_of (Int64.to_int n)
             && b = body_of (Int64.to_int n)
         | _ -> false)
       first_hits);
  (match Duck_fts.stats mgr db "t_fts" with
   | Ok st ->
       check "fts stats docs/terms exact"
         (st.Duck_fts.docs = n_rows
          && st.Duck_fts.terms = n_rows + 10)
   | Error _ -> check "fts stats docs/terms exact" false);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "off";
  let emb_fresh q =
    let dbf = diec (D.load_classified duck_file) in
    match
      Duck_fts.search_embedded_weighted ~db_path:duck_file dbf
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  check "embedded first hits equal manager"
    (emb_fresh phrase = first_hits);
  ignore (bench "fts embedded first phrase" 9 (fun () -> emb_fresh phrase));
  check "embedded prefix count"
    (List.length (emb_fresh "data*") = 100);
  check "embedded NEAR count"
    (List.length (emb_fresh "NEAR(database cache, 2)") = 100);
  check "embedded unknown term empty" (emb_fresh "zznope256" = []);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "";
  let emb_search q =
    match
      Duck_fts.search_embedded_weighted ~db_path:duck_file db
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  ignore (emb_search phrase);
  ignore
    (bench "fts embedded repeat phrase" 15 (fun () ->
         emb_search phrase));

  (* deferred terms: insert while deferred, then
     delete both the new doc and an original doc;
     removal materializes + rebuilds terms *)
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "off";
  let wdb = diec (D.load_classified duck_file) in
  must
    (D.insert_classified wdb "t"
       [ D.Text "unique256"; D.Text "zzunique256 body";
         D.Int 1L ]);
  must (D.save_classified wdb duck_file);
  check "streaming sync sees insert (deferred terms)"
    (List.length (emb_fresh "zzunique256") = 1);
  let wdb = diec (D.load_classified duck_file) in
  ignore
    (diec
       (D.delete_by_key_classified wdb "t" "id"
          (D.Text "unique256")));
  must (D.save_classified wdb duck_file);
  check "streaming sync sees delete (terms rebuilt)"
    (emb_fresh "zzunique256" = []);
  check "phrase exact after deferred-terms churn"
    (emb_fresh phrase = first_hits);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "";

  (* ---- journal replay: churn + dup rows + keyed ---- *)
  let churn_file = Filename.concat dir "churn.duck" in
  let cdb = diec (D.load_classified duck_file) in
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
    (bench "reload plain no tail" 9 (fun () ->
         let db_re = diec (D.load_classified duck_file) in
         if D.table_row_count db_re "t" < n_rows then
           failwith "plain count"));
  ignore
    (bench "reload after churn" 9 (fun () ->
         let db_re = diec (D.load_classified churn_file) in
         if D.table_row_count db_re "t" <> n_rows then
           failwith "reload count"));
  let db_re = diec (D.load_classified churn_file) in
  check "churn journal frames counted"
    (fst (D.journal_stats db_re) = 8000);
  check "churn sample cell after replay"
    (match
       diec
         (D.lookup_by_classified db_re "t" "id"
            (D.Text (key_of 777)))
     with
     | [ [ D.Text _; D.Text b; D.Int 777L ] ] -> b = body_of 777
     | _ -> false);
  (* duplicate-row 'D' deletes replay exact *)
  let dup_file = Filename.concat dir "dup.duck" in
  let ddb = D.open_db () in
  must (D.create_table_classified ddb "d" [ "a"; "b" ]);
  (match D.create_index ddb "d" "a" with
   | Ok () -> ()
   | Error e -> failwith e);
  for _ = 1 to 3 do
    must
      (D.insert_classified ddb "d" [ D.Text "same"; D.Int 1L ])
  done;
  must (D.insert_classified ddb "d" [ D.Text "other"; D.Int 2L ]);
  must (D.save_classified ddb dup_file);
  let ddb = diec (D.load_classified dup_file) in
  let dropped = ref false in
  ignore
    (diec
       (D.delete_where_classified ddb "d" (fun row ->
            if (not !dropped) && row = [ D.Text "same"; D.Int 1L ]
            then begin
              dropped := true;
              true
            end
            else false)));
  must (D.save_classified ddb dup_file);
  let ddb = diec (D.load_classified dup_file) in
  check "dup-row delete replay keeps two copies"
    (D.table_row_count ddb "d" = 3
     && List.length
          (diec
             (D.lookup_by_classified ddb "d" "a" (D.Text "same")))
        = 2);
  (* keyed delete batch frames replay exact *)
  let kdb = diec (D.load_classified churn_file) in
  ignore
    (diec
       (D.delete_many_by_key_classified kdb "t" "id"
          (List.init 100 (fun i -> D.Text (key_of i)))));
  must (D.save_classified kdb churn_file);
  let kdb = diec (D.load_classified churn_file) in
  check "keyed delete batch replay exact"
    (D.table_row_count kdb "t" = n_rows - 100
     && diec
          (D.lookup_by_classified kdb "t" "id"
             (D.Text (key_of 50)))
        = []
     && List.length
          (diec
             (D.lookup_by_classified kdb "t" "id"
                (D.Text (key_of 150))))
        = 1);

  (* ---- daemon: snapshot row_list/fts_list + mixed ---- *)
  let spawn_daemon file sock =
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |]
      (Unix.environment ()) Unix.stdin Unix.stdout Unix.stderr
  in
  let dsock = Filename.concat dir "daemon256.sock" in
  let dpid = spawn_daemon duck_file dsock in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dsock));
  (match Duck_serve.connect_tagged dsock (Some duck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       let row_get c k =
         Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ k ]
       in
       (match
          Duck_serve.call client "create_table"
            [ "small"; "id"; "body" ]
        with
        | Ok _ -> check "daemon create small" true
        | Error _ -> check "daemon create small" false);
       for i = 0 to 49 do
         ignore
           (Duck_serve.call client "row_put"
              [ "small"; "Ts" ^ string_of_int i;
                "Tsmall body " ^ string_of_int i ])
       done;
       (match Duck_serve.call client "row_list" [ "small" ] with
        | Ok (n :: _ncols :: rest) ->
            check "snapshot row_list small exact + ryw"
              (n = "50" && List.length rest = 100)
        | _ -> check "snapshot row_list small exact + ryw" false);
       (match Duck_serve.call client "row_list" [ "t" ] with
        | Ok (n :: _ncols :: _) ->
            check "row_list large exact (gate fallback)"
              (int_of_string n >= n_rows)
        | _ -> check "row_list large exact (gate fallback)" false);
       (match Duck_serve.call client "row_list" [ "nope256" ] with
        | Error _ -> check "row_list unknown table errors" true
        | Ok _ -> check "row_list unknown table errors" false);
       (match Duck_serve.call client "fts_list" [] with
        | Ok (n :: rest) ->
            check "snapshot fts_list exact"
              (n = "1" && List.mem "t_fts" rest)
        | _ -> check "snapshot fts_list exact" false);
       let lat_file tag w =
         Filename.concat dir (Printf.sprintf "lat-%s-%d.txt" tag w)
       in
       let write_lats tag w lats =
         let oc = open_out (lat_file tag w) in
         List.iter (fun ms -> Printf.fprintf oc "%.3f\n" ms) lats;
         close_out oc
       in
       let read_lats tag n =
         let all = ref [] in
         for w = 0 to n - 1 do
           (try
              let ic = open_in (lat_file tag w) in
              (try
                 while true do
                   all := float_of_string (input_line ic) :: !all
                 done
               with End_of_file -> close_in ic)
            with Sys_error _ -> ())
         done;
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
       let fork_clients n f =
         let t0 = Unix.gettimeofday () in
         let pids =
           List.init n (fun w ->
               match Unix.fork () with
               | 0 ->
                   (match
                      Duck_serve.connect_tagged dsock
                        (Some duck_file)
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
       List.iter
         (fun rep ->
           let rtag = Printf.sprintf "mixedr-%d" rep in
           let wtag = Printf.sprintf "mixedw-%d" rep in
           let ok_m, wall_m =
             fork_clients 6 (fun w c ->
                 let ok = ref true in
                 let lats = ref [] in
                 if w < 4 then begin
                   for i = 0 to 199 do
                     let t0 = Unix.gettimeofday () in
                     (match
                        if i mod 4 = 3 then
                          Duck_serve.call c "row_list" [ "small" ]
                        else
                          row_get c
                            (key_of ((w * 200 + i) * 37 mod 10000))
                      with
                      | Ok _ -> ()
                      | Error _ -> ok := false);
                     lats :=
                       (Unix.gettimeofday () -. t0) *. 1000.0
                       :: !lats
                   done;
                   write_lats rtag w !lats
                 end
                 else begin
                   for i = 0 to 49 do
                     let t0 = Unix.gettimeofday () in
                     (match
                        Duck_serve.call c "row_put"
                          [ "t";
                            "T"
                            ^ Printf.sprintf "m%d-%d-%d" rep
                                (w - 4) i;
                            "Tconcurrent write body";
                            "I" ^ string_of_int i ]
                      with
                      | Ok _ -> ()
                      | Error _ -> ok := false);
                     lats :=
                       (Unix.gettimeofday () -. t0) *. 1000.0
                       :: !lats
                   done;
                   write_lats wtag (w - 4) !lats
                 end;
                 !ok)
           in
           let n_m, m50, m95, mmax = read_lats rtag 4 in
           let _n_w, mw50, mw95, mwmax = read_lats wtag 2 in
           Printf.printf
             "bench256 mixed rep%d wall_ms=%.1f reader n=%d \
              p50_ms=%.3f p95_ms=%.3f max_ms=%.3f writer \
              p50_ms=%.3f p95_ms=%.3f max_ms=%.3f ok=%b\n%!"
             rep wall_m n_m m50 m95 mmax mw50 mw95 mwmax ok_m;
           check
             (Printf.sprintf "mixed rep%d acked" rep)
             (ok_m && n_m = 800);
           check
             (Printf.sprintf
                "mixed rep%d reader p95 under 75ms (list-inclusive)" rep)
             (m95 < 75.0);
           check
             (Printf.sprintf
                "mixed rep%d writer max under 600ms" rep)
             (mwmax < 600.0))
         [ 0; 1 ];
       (* write-first FTS + RSS *)
       (match
          Duck_serve.call client "fts_search"
            [ "t_fts"; phrase; "100" ]
        with
        | Ok _ -> check "daemon fts_search after mixed ok" true
        | Error _ -> check "daemon fts_search after mixed ok" false);
       ignore
         (bench "daemon fts_search limit100 x20" 5 (fun () ->
              for _ = 1 to 20 do
                match
                  Duck_serve.call client "fts_search"
                    [ "t_fts"; phrase; "100" ]
                with
                | Ok _ -> ()
                | Error e -> failwith e.D.message
              done));
       (match vmhwm_kib dpid with
        | Some kib ->
            Printf.printf
              "bench256 daemon after-fts VmHWM %dKiB\n%!" kib;
            check "daemon after-fts VmHWM under 96MiB"
              (kib < 96 * 1024)
        | None -> check "daemon VmHWM readable" false);
       (match
          Duck_serve.call client "row_put"
            [ "t"; "Tkill256"; "Tkill body"; "I9" ]
        with
        | Ok _ -> check "kill-9 setup write ack" true
        | Error _ -> check "kill-9 setup write ack" false);
       Duck_serve.close_client client;
       Unix.kill dpid Sys.sigkill;
       ignore (Unix.waitpid [] dpid);
       let kdb = diec (D.load_classified duck_file) in
       check "acked write survives kill -9"
         (List.length
            (diec
               (D.lookup_by_classified kdb "t" "id"
                  (D.Text "kill256")))
          = 1)
   | _ -> check "daemon connect" false);


  (* ---- daemon FTS RSS: write-first, helper off vs on ---- *)
  let rss_run tag env_extra =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    (* no sidecar: first search syncs/builds the
       whole index, the write-first peak shape *)
    (try Unix.unlink (file ^ ".ftsidx")
     with Unix.Unix_error _ -> ());
    let sock = Filename.concat dir (tag ^ ".sock") in
    let env =
      Array.append (Unix.environment ())
        (Array.of_list env_extra)
    in
    let pid =
      Unix.create_process_env duck
        [| duck; "serve"; file; sock |]
        env Unix.stdin Unix.stdout Unix.stderr
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected client ->
          for i = 0 to 9 do
            ignore
              (Duck_serve.call client "row_put"
                 [ "t"; "Trss" ^ tag ^ string_of_int i;
                   "Tdatabase cache rss body"; "I1" ])
          done;
          let t0 = Unix.gettimeofday () in
          let search_result =
            Duck_serve.call client "fts_search"
              [ "t_fts"; phrase; "100" ]
          in
          let first_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
          let hits_ok =
            match search_result with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          let t0 = Unix.gettimeofday () in
          for _ = 1 to 20 do
            ignore
              (Duck_serve.call client "fts_search"
                 [ "t_fts"; phrase; "100" ])
          done;
          let x20_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
          let stats_ok =
            match Duck_serve.call client "fts_stats" [ "t_fts" ] with
            | Ok (docs :: _) -> int_of_string docs >= n_rows
            | _ -> false
          in
          let snippet_ok =
            match
              Duck_serve.call client "fts_snippet"
                [ "t_fts"; phrase; "5"; "0"; "["; "]"; "..."; "10" ]
            with
            | Ok ("5" :: _) -> true
            | _ -> false
          in
          let unknown_ok =
            match
              Duck_serve.call client "fts_search"
                [ "nope256"; "database"; "10" ]
            with
            | Error _ -> true
            | Ok _ -> false
          in
          (* read-your-writes through the helper *)
          ignore
            (Duck_serve.call client "row_put"
               [ "t"; "Trssryw"; "Tzzryw256 body"; "I2" ]);
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzryw256"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          let hwm = vmhwm_kib pid in
          let rss = vmrss_kib pid in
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
            "bench256 rss-%s first_ms=%.1f x20_ms=%.1f              daemon VmHWM=%sKiB VmRSS=%sKiB helpers=%d              helper_VmRSS=%dKiB\n%!"
            tag first_ms x20_ms
            (match hwm with Some n -> string_of_int n | None -> "?")
            (match rss with Some n -> string_of_int n | None -> "?")
            (List.length helpers) helper_rss;
          Unix.sleepf 2.5;
          let rss_steady = vmrss_kib pid in
          let helpers_after =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          Printf.printf
            "bench256 rss-%s steady daemon VmRSS=%sKiB              helpers_after_idle=%d\n%!"
            tag
            (match rss_steady with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers_after);
          Duck_serve.close_client client;
          (hits_ok, stats_ok, snippet_ok, unknown_ok, ryw_ok, hwm)
      | _ -> (false, false, false, false, false, None)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let off_hits, off_stats, off_snip, off_unk, off_ryw, off_hwm =
    rss_run "rssoff" [ "OPENCODE_DUCK_FTS_HELPER=off" ]
  in
  check "rss helper-off search/stats/snippet/unknown/ryw exact"
    (off_hits && off_stats && off_snip && off_unk && off_ryw);
  let on_hits, on_stats, on_snip, on_unk, on_ryw, on_hwm =
    rss_run "rsson"
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
  in
  check "rss helper-on search/stats/snippet/unknown/ryw exact"
    (on_hits && on_stats && on_snip && on_unk && on_ryw);
  check "rss helper-on daemon VmHWM under 48MiB (loose)"
    (match on_hwm with Some kib -> kib < 48 * 1024 | None -> false);
  ignore off_hwm;

  Printf.printf "phase256 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

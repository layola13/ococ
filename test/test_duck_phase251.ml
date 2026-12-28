(* Phase 251: attack phase250 lagging items (FTS query,
   bulk write+cleanup, journal reload, materialized
   single-key update/delete).  Same synthetic 20000-row
   shape as phase250; bench251 lines are median-of-reps,
   checks are semantic/loose only.  Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe test/test_duck_phase251.exe *)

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
      (Printf.sprintf "duck251-%s-%d" label (Unix.getpid ()))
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

let bench name reps f =
  let times =
    List.init reps (fun _ ->
        let t0 = Unix.gettimeofday () in
        f ();
        Unix.gettimeofday () -. t0)
  in
  let med = median times in
  Printf.printf "bench251 %s median_ms=%.3f reps=%d min_ms=%.3f\n%!"
    name (med *. 1000.0) reps
    (List.fold_left min max_float times *. 1000.0);
  med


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
  check "docs phase251 section present"
    (contains duck_doc "第二百五十一阶段");
  check "docs honest bound real db"
    (contains duck_doc "真实 opencode.db 本体差分");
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
  (match
     Duck_fts.create_with_tokenizer db "t_fts" "t" "body" "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "fts create");
  must (D.save_classified db duck_file);
  let db = diec (D.load_classified duck_file) in
  check "duck row count" (D.table_row_count db "t" = n_rows);

  (* ---- FTS: top-k / array postings, order+score pinned ---- *)
  let mgr = Duck_fts.create_manager duck_file in
  let search q limit =
    match Duck_fts.search_weighted mgr db "t_fts" q limit [ 1.0 ] with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let phrase = "\"database cache\"" in
  let hits = search phrase 100 in
  check "fts phrase limit100 count" (List.length hits = 100);
  let hit_key = function
    | _, D.Text k :: _ -> k
    | _ -> "?"
  in
  Printf.printf "bench251 fts top5 %s\n%!"
    (String.concat ","
       (List.filteri (fun i _ -> i < 5) hits
        |> List.map (fun ((score, _) as h) ->
               Printf.sprintf "%s:%.17g" (hit_key h) score)));
  check "fts phrase top1 key"
    (match hits with h :: _ -> hit_key h = key_of 0 | [] -> false);
  check "fts scores non-decreasing (bm25 order)"
    (let rec go = function
       | (a, _) :: ((b, _) :: _ as rest) -> a <= b && go rest
       | _ -> true
     in
     go hits);
  check "fts limit0 empty" (search phrase 0 = []);
  check "fts term count" (List.length (search "database" 100) = 100);
  check "fts AND count"
    (List.length (search "database AND cache" 100) = 100);
  check "fts OR count"
    (List.length (search "database OR cache" 100) = 100);
  check "fts prefix count" (List.length (search "data*" 100) = 100);
  check "fts full-limit count"
    (List.length (search phrase n_rows) = n_rows);
  ignore
    (bench "duck fts manager-reuse phrase limit100" 15 (fun () ->
         ignore (search phrase 100)));
  ignore
    (bench "duck fts manager-reuse term limit100" 15 (fun () ->
         ignore (search "database" 100)));
  ignore
    (bench "duck fts manager-reuse phrase limit20000" 7 (fun () ->
         ignore (search phrase n_rows)));


  (* ---- embedded search: first call + repeats + invalidation ---- *)
  let emb_search db q =
    match Duck_fts.search_embedded_weighted ~db_path:duck_file db
            "t_fts" q 100 [ 1.0 ] with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let t0 = Unix.gettimeofday () in
  let emb_hits = emb_search db phrase in
  Printf.printf "bench251 duck fts embedded first ms=%.3f\n%!"
    ((Unix.gettimeofday () -. t0) *. 1000.0);
  check "embedded phrase count" (List.length emb_hits = 100);
  check "embedded top1 equals manager top1"
    (match emb_hits with h :: _ -> hit_key h = key_of 0 | [] -> false);
  ignore (bench "duck fts embedded repeat phrase limit100" 15
            (fun () -> ignore (emb_search db phrase)));
  List.iter
    (fun (label, q) ->
      check ("embedded " ^ label ^ " count")
        (List.length (emb_search db q) = 100);
      ignore
        (bench ("duck fts embedded repeat " ^ label ^ " limit100")
           15 (fun () -> ignore (emb_search db q))))
    [ ("term", "database"); ("AND", "database AND cache");
      ("OR", "database OR cache"); ("prefix", "data*") ];
  (* mutation invalidation: unique term appears then disappears *)
  must (D.insert_classified db "t"
          [ D.Text "uniq251"; D.Text "zzuniq251term database cache";
            D.Int 999999L ]);
  check "embedded sees inserted unique term"
    (List.length (emb_search db "zzuniq251term") = 1);
  ignore (diec (D.delete_by_key_classified db "t" "id" (D.Text "uniq251")));
  check "embedded unique term gone after delete"
    (emb_search db "zzuniq251term" = []);
  check "embedded phrase still 100 after churn"
    (List.length (emb_search db phrase) = 100);

  (* ---- bulk write 5000 + cleanup (batch delete fast path) ---- *)
  let db = diec (D.load_classified duck_file) in
  ignore
    (bench "duck bulk insert 5000 + save (+cleanup delete+save)" 5
       (fun () ->
         for i = 0 to 4999 do
           must
             (D.insert_classified db "t"
                [ D.Text (Printf.sprintf "x%08d" i);
                  D.Text (body_of i); D.Int (Int64.of_int i) ])
         done;
         must (D.save_classified db duck_file);
         ignore
           (diec
              (D.delete_many_by_key_classified db "t" "id"
                 (List.init 5000
                    (fun i -> D.Text (Printf.sprintf "x%08d" i)))));
         must (D.save_classified db duck_file)));
  check "count restored after bulk cleanup"
    (D.table_row_count db "t" = n_rows);
  (* batch delete with unknown + duplicate ids: zero-mutation
     fallback must keep semantics (known rows deleted once) *)
  for i = 0 to 99 do
    must
      (D.insert_classified db "t"
         [ D.Text (Printf.sprintf "z%08d" i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified db duck_file);
  let db = diec (D.load_classified duck_file) in
  let del_keys =
    List.init 100 (fun i -> D.Text (Printf.sprintf "z%08d" i))
    @ [ D.Text "z00000000"; D.Text "no-such-key" ]
  in
  check "batch delete duplicate key rejected"
    (match D.delete_many_by_key_classified db "t" "id" del_keys with
     | Error _ -> D.table_row_count db "t" = n_rows + 100
     | Ok _ -> false);
  check "batch delete unknown key rejected, zero mutation"
    (match
       D.delete_many_by_key_classified db "t" "id"
         (List.init 100
            (fun i -> D.Text (Printf.sprintf "z%08d" i))
          @ [ D.Text "no-such-key" ])
     with
     | Error _ -> D.table_row_count db "t" = n_rows + 100
     | Ok _ -> false);
  ignore
    (diec
       (D.delete_many_by_key_classified db "t" "id"
          (List.init 100
             (fun i -> D.Text (Printf.sprintf "z%08d" i)))));
  must (D.save_classified db duck_file);
  check "batch delete clean count"
    (D.table_row_count db "t" = n_rows);
  check "batch delete removed rows gone"
    (diec (D.lookup_by_classified db "t" "id" (D.Text "z00000042"))
     = []);

  (* ---- churn + reload (journal replay) ---- *)
  let db = diec (D.load_classified duck_file) in
  let churn_t0 = Unix.gettimeofday () in
  for _rep = 1 to 2 do
    for i = 0 to 1999 do
      must
        (D.insert_classified db "t"
           [ D.Text (Printf.sprintf "y%08d" i);
             D.Text (body_of i); D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified db duck_file);
    for i = 0 to 1999 do
      ignore
        (diec
           (D.delete_by_key_classified db "t" "id"
              (D.Text (Printf.sprintf "y%08d" i))))
    done;
    must (D.save_classified db duck_file)
  done;
  Printf.printf
    "bench251 overlay churn 2x(2000 insert+save+2000 single-delete+save) wall_ms=%.1f\n%!"
    ((Unix.gettimeofday () -. churn_t0) *. 1000.0);
  check "overlay churn rows restored"
    (D.table_row_count db "t" = n_rows);
  ignore
    (bench "duck reload after churn" 7 (fun () ->
         let db_re = diec (D.load_classified duck_file) in
         if D.table_row_count db_re "t" <> n_rows then
           failwith "reload count"));
  let db_re = diec (D.load_classified duck_file) in
  check "reload sample cell"
    (match
       diec (D.lookup_by_classified db_re "t" "id" (D.Text (key_of 777)))
     with
     | [ [ D.Text _; D.Text b; D.Int 777L ] ] -> b = body_of 777
     | _ -> false);

  (* ---- materialized single-key update/delete ---- *)
  let db = diec (D.load_classified duck_file) in
  ignore (diec (D.select_all_classified db "t"));
  ignore
    (bench "duck materialized update_by_key x100" 3 (fun () ->
         for i = 0 to 99 do
           ignore
             (diec
                (D.update_by_key_classified db "t" "id"
                   (D.Text (key_of (i * 199 mod n_rows)))
                   (fun row ->
                     match row with
                     | [ id; body; D.Int n ] ->
                         [ id; body; D.Int (Int64.add n 1L) ]
                     | r -> r)))
         done));
  check "materialized update applied"
    (match
       diec (D.lookup_by_classified db "t" "id" (D.Text (key_of 0)))
     with
     | [ [ _; _; D.Int n ] ] -> n >= 1L
     | _ -> false);
  check "materialized delete applied"
    (let before = D.table_row_count db "t" in
     ignore
       (diec
          (D.delete_by_key_classified db "t" "id"
             (D.Text (key_of 19999))));
     D.table_row_count db "t" = before - 1);


  (* ---- daemon FTS / RSS / concurrency re-measure ---- *)
  must (D.save_classified db duck_file);
  let dsock = Filename.concat dir "daemon251.sock" in
  let dpid =
    match Sys.getenv_opt "DUCK251_DAEMON_GC" with
    | Some gc ->
        Unix.create_process_env duck
          [| duck; "serve"; duck_file; dsock |]
          (Array.append (Unix.environment ())
             [| "OCAMLRUNPARAM=" ^ gc |])
          Unix.stdin Unix.stdout Unix.stderr
    | None ->
        Unix.create_process duck
          [| duck; "serve"; duck_file; dsock |]
          Unix.stdin Unix.stdout Unix.stderr
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dsock));
  (match Duck_serve.connect_tagged dsock (Some duck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       (match vmhwm_kib dpid with
        | Some kib ->
            Printf.printf "bench251 daemon idle VmHWM %dKiB\n%!" kib;
            check "daemon idle under 16384KiB loose" (kib < 16384)
        | None -> check "daemon VmHWM readable" false);
       ignore (bench "daemon row_get x200" 5 (fun () ->
           for i = 0 to 199 do
             match Duck_serve.call client "row_get"
                     [ "t"; "1"; "id"; "T" ^ key_of ((i * 37) mod 10000) ] with
             | Ok _ -> () | Error e -> failwith e.D.message
           done));
       (match Duck_serve.call client "fts_search"
                [ "t_fts"; phrase; "100" ] with
        | Ok _ -> check "daemon fts_search ok" true
        | Error e -> failwith e.D.message);
       ignore (bench "daemon fts_search limit100 x20" 5 (fun () ->
           for _ = 1 to 20 do
             match Duck_serve.call client "fts_search"
                     [ "t_fts"; phrase; "100" ] with
             | Ok _ -> () | Error e -> failwith e.D.message
           done));
       (match vmhwm_kib dpid with
        | Some kib ->
            Printf.printf "bench251 daemon after-fts VmHWM %dKiB\n%!" kib
        | None -> ());
       (* ---- concurrency curves (lion: measure first) ----
          1) read scaling 1/2/4/8 clients x200 row_get
          2) write contention 8x50 row_put, per-put
             latency distribution (queueing)
          3) mixed 4 readers x200 + 2 writers x50,
             reader latency vs read-only 4-client *)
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
                  (int_of_float (q *. float_of_int (Array.length a))))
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
       let reader_work tag record w c =
         let ok = ref true in
         let lats = ref [] in
         for i = 0 to 199 do
           let t0 = Unix.gettimeofday () in
           (match
              Duck_serve.call c "row_get"
                [ "t"; "1"; "id";
                  "T" ^ key_of ((w * 200 + i) * 37 mod 10000) ]
            with
            | Ok _ -> ()
            | Error _ -> ok := false);
           if record then
             lats :=
               (Unix.gettimeofday () -. t0) *. 1000.0 :: !lats
         done;
         if record then write_lats tag w !lats;
         !ok
       in
       List.iter
         (fun n ->
           let ok, wall =
             fork_clients n (reader_work "read4" (n = 4))
           in
           Printf.printf
             "bench251 conc read clients=%d x200 wall_ms=%.1f \
              ops_per_s=%.0f ok=%b\n%!"
             n wall
             (float_of_int (n * 200) /. (wall /. 1000.0))
             ok;
           check
             (Printf.sprintf "conc read %d clients acked" n)
             ok)
         [ 1; 2; 4; 8 ];
       let n_r, r50, r95, rmax = read_lats "read4" 4 in
       Printf.printf
         "bench251 conc read4 latency n=%d p50_ms=%.3f \
          p95_ms=%.3f max_ms=%.3f\n%!"
         n_r r50 r95 rmax;
       let writer_work tag prefix count w c =
         let ok = ref true in
         let lats = ref [] in
         for i = 0 to count - 1 do
           let t0 = Unix.gettimeofday () in
           (match
              Duck_serve.call c "row_put"
                [ "t";
                  "T" ^ Printf.sprintf "%s%d-%d" prefix w i;
                  "Tconcurrent write body";
                  "I" ^ string_of_int i ]
            with
            | Ok _ -> ()
            | Error _ -> ok := false);
           lats := (Unix.gettimeofday () -. t0) *. 1000.0 :: !lats
         done;
         write_lats tag w !lats;
         !ok
       in
       let ok_w, wall_w =
         fork_clients 8 (writer_work "write8" "d" 50)
       in
       let n_w, w50, w95, wmax = read_lats "write8" 8 in
       Printf.printf
         "bench251 conc write clients=8 x50 wall_ms=%.1f \
          ops_per_s=%.0f latency n=%d p50_ms=%.3f \
          p95_ms=%.3f max_ms=%.3f ok=%b\n%!"
         wall_w
         (400.0 /. (wall_w /. 1000.0))
         n_w w50 w95 wmax ok_w;
       check "conc write 8 clients acked" (ok_w && n_w = 400);
       (* mixed: 4 readers + 2 writers in one fork wave *)
       let ok_m, wall_m =
         fork_clients 6 (fun w c ->
             if w < 4 then reader_work "mixedr" true w c
             else writer_work "mixedw" "m" 50 (w - 4) c)
       in
       let n_m, m50, m95, mmax = read_lats "mixedr" 4 in
       Printf.printf
         "bench251 conc mixed 4r x200 + 2w x50 wall_ms=%.1f \
          reader latency n=%d p50_ms=%.3f p95_ms=%.3f \
          max_ms=%.3f ok=%b\n%!"
         wall_m n_m m50 m95 mmax ok_m;
       check "conc mixed acked" (ok_m && n_m = 800);
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "daemon connect" false);
  ignore (Unix.waitpid [] dpid);
  let db2 = diec (D.load_classified duck_file) in
  check "daemon concurrent writes persisted"
    (D.table_row_count db2 "t" >= n_rows - 1 + 400 + 100);

  (* daemon-alone RSS budget guard (small fixture,
     phase248 budget 5248KiB;守成不攻) *)
  let small_file = Filename.concat dir "small.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "t" [ "id"; "body" ]);
  for i = 0 to 99 do
    must
      (D.insert_classified sdb "t"
         [ D.Text (key_of i); D.Text (body_of i) ])
  done;
  must (D.save_classified sdb small_file);
  (* phase276 flaky isolation, same class as the
     phase275 phase253 fix: a single idle VmHWM sample
     has <2% budget margin and page-residency variance
     under parallel load false-reds it (5260KiB vs the
     5248KiB budget in the phase276 split run, 5040KiB
     isolated).  Budget unchanged; median of 3 fresh
     spawns, a real regression exceeds on all three. *)
  let small_idle_sample rep =
    let ssock =
      Filename.concat dir (Printf.sprintf "small-%d.sock" rep)
    in
    let spid =
      Unix.create_process duck
        [| duck; "serve"; small_file; ssock |]
        Unix.stdin Unix.stdout Unix.stderr
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ssock));
    let sample =
      match Duck_serve.connect_tagged ssock (Some small_file) with
      | Duck_serve.Connected c ->
          ignore (Duck_serve.call c "ping" []);
          let kib = vmhwm_kib spid in
          ignore (Duck_serve.call c "shutdown" []);
          Duck_serve.close_client c;
          kib
      | _ -> None
    in
    ignore (Unix.waitpid [] spid);
    sample
  in
  (match
     List.map small_idle_sample [ 0; 1; 2 ]
   with
   | [ Some a; Some b; Some c ] ->
       let med = int_of_float (median [ float_of_int a; float_of_int b; float_of_int c ]) in
       Printf.printf
         "bench251 daemon small idle VmHWM samples=%d,%d,%d median=%dKiB\n%!"
         a b c med;
       check "daemon small idle under 5248KiB budget (median of 3)"
         (med < 5248)
   | _ -> check "daemon small VmHWM readable" false);
  (* cold start: spawn daemon on churn file, spawn->ping
     (journal replay is on this path: reload in serve) *)
  let csock = Filename.concat dir "cold.sock" in
  let cold_t0 = Unix.gettimeofday () in
  let cpid =
    Unix.create_process duck
      [| duck; "serve"; duck_file; csock |]
      Unix.stdin Unix.stdout Unix.stderr
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists csock));
  (match Duck_serve.connect_tagged csock (Some duck_file) with
   | Duck_serve.Connected c ->
       ignore (Duck_serve.call c "ping" []);
       Printf.printf "bench251 daemon cold spawn-to-ping ms=%.3f\n%!"
         ((Unix.gettimeofday () -. cold_t0) *. 1000.0);
       check "daemon cold ping ok" true;
       ignore (Duck_serve.call c "shutdown" []);
       Duck_serve.close_client c
   | _ -> check "daemon cold connect" false);
  ignore (Unix.waitpid [] cpid);

  Printf.printf "phase251 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

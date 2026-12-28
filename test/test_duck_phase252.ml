(* Phase 252: group commit for concurrent daemon writes.
   Same synthetic 20000-row shape as phase251 (id index,
   ~200B bodies); bench252 lines are median-of-reps,
   checks are semantic/loose only.  Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe test/test_duck_phase252.exe *)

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
      (Printf.sprintf "duck252-%s-%d" label (Unix.getpid ()))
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
  check "docs phase252 section present"
    (contains duck_doc "第二百五十二阶段");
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
  must (D.save_classified db duck_file);
  let db = diec (D.load_classified duck_file) in
  check "duck row count" (D.table_row_count db "t" = n_rows);

  (* ---- daemon concurrency: single / 8-writer / mixed ---- *)
  let dsock = Filename.concat dir "daemon252.sock" in
  let spawn_daemon ?env_extra file sock =
    let env =
      Array.append (Unix.environment ())
        (Array.of_list (Option.value env_extra ~default:[]))
    in
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |] env
      Unix.stdin Unix.stdout Unix.stderr
  in
  let dpid = spawn_daemon duck_file dsock in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dsock));
  (match Duck_serve.connect_tagged dsock (Some duck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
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
       let commit_stats () =
         match Duck_serve.call client "commit_stats" [] with
         | Ok fields ->
             (match List.map int_of_string_opt fields with
              | Some commits :: Some writes :: Some max_batch
                :: Some checkpoints :: _ ->
                  Some (commits, writes, max_batch, checkpoints)
              | _ -> None)
         | Error _ -> None
       in
       (* single-write latency: no batching delay allowed *)
       let single_meds =
         List.init 3 (fun rep ->
             let lats = ref [] in
             for i = 0 to 49 do
               let t0 = Unix.gettimeofday () in
               (match
                  Duck_serve.call client "row_put"
                    [ "t";
                      "T" ^ Printf.sprintf "s%d-%d" rep i;
                      "Tsingle write body";
                      "I" ^ string_of_int i ]
                with
                | Ok _ -> ()
                | Error e -> failwith e.D.message);
               lats :=
                 (Unix.gettimeofday () -. t0) *. 1000.0 :: !lats
             done;
             let med = median !lats in
             Printf.printf
               "bench252 single-write rep%d x50 median_ms=%.3f\n%!"
               rep med;
             med)
       in
       let single_med = median single_meds in
       Printf.printf
         "bench252 single-write median-of-medians ms=%.3f\n%!"
         single_med;
       check "single-write median under 60ms (no delay window)"
         (single_med < 60.0);
       (* concurrent write 8x50, reps 3 *)
       let stats0 = commit_stats () in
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
       let conc_walls =
         List.init 3 (fun rep ->
             let tag = Printf.sprintf "write8-%d" rep in
             let ok_w, wall_w =
               fork_clients 8
                 (writer_work tag (Printf.sprintf "d%d-" rep) 50)
             in
             let n_w, w50, w95, wmax = read_lats tag 8 in
             Printf.printf
               "bench252 conc write 8x50 rep%d wall_ms=%.1f \
                ops_per_s=%.0f latency n=%d p50_ms=%.3f \
                p95_ms=%.3f max_ms=%.3f ok=%b\n%!"
               rep wall_w (400.0 /. (wall_w /. 1000.0)) n_w w50
               w95 wmax ok_w;
             check
               (Printf.sprintf "conc write rep%d acked" rep)
               (ok_w && n_w = 400);
             wall_w)
       in
       let conc_med = median conc_walls in
       Printf.printf "bench252 conc write median wall_ms=%.1f\n%!"
         conc_med;
       check "conc write median wall under 5000ms"
         (conc_med < 5000.0);
       (match Duck_serve.call client "commit_stats" [] with
        | Ok fields ->
            Printf.printf "bench252 commit_stats full %s\n%!"
              (String.concat "," fields)
        | Error _ -> ());
       (match (stats0, commit_stats ()) with
        | Some (c0, w0, _, _), Some (c1, w1, max_batch, ckpts) ->
            Printf.printf
              "bench252 commit_stats conc segment commits=%d \
               writes=%d max_batch=%d checkpoints=%d\n%!"
              (c1 - c0) (w1 - w0) max_batch ckpts;
            check "group commit: avg batch >= 4 over 1200 writes"
              (w1 - w0 = 1200 && (c1 - c0) * 4 <= 1200);
            check "group commit: max batch >= 4" (max_batch >= 4)
        | _ ->
            check "commit_stats op available" false;
            check "group commit: avg batch >= 4" false;
            check "group commit: max batch >= 4" false);
       (* error isolation inside a group: invalid puts must
          not take valid concurrent writes down *)
       let ok_e, _wall_e =
         fork_clients 4 (fun w c ->
             let ok = ref true in
             for i = 0 to 24 do
               (match
                  Duck_serve.call c "row_put"
                    [ "t";
                      "T" ^ Printf.sprintf "e%d-%d" w i;
                      "Terror isolation body";
                      "I" ^ string_of_int i ]
                with
                | Ok _ -> ()
                | Error _ -> ok := false);
               (match
                  Duck_serve.call c "row_put"
                    [ "no_such_table_252"; "Tx"; "Ty"; "I1" ]
                with
                | Ok _ -> ok := false
                | Error _ -> ())
             done;
             !ok)
       in
       check "error isolation: valid ack, invalid refused" ok_e;
       (* mixed 4 readers x200 + 2 writers x50, reps 2 *)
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
         (fun rep ->
           let rtag = Printf.sprintf "mixedr-%d" rep in
           let wtag = Printf.sprintf "mixedw-%d" rep in
           let ok_m, wall_m =
             fork_clients 6 (fun w c ->
                 if w < 4 then reader_work rtag true w c
                 else
                   writer_work wtag
                     (Printf.sprintf "m%d-" rep) 50 (w - 4) c)
           in
           let n_m, m50, m95, mmax = read_lats rtag 4 in
           let _n_w, mw50, mw95, mwmax = read_lats wtag 2 in
           Printf.printf
             "bench252 mixed rep%d wall_ms=%.1f reader n=%d \
              p50_ms=%.3f p95_ms=%.3f max_ms=%.3f writer \
              p50_ms=%.3f p95_ms=%.3f max_ms=%.3f ok=%b\n%!"
             rep wall_m n_m m50 m95 mmax mw50 mw95 mwmax ok_m;
           check
             (Printf.sprintf "mixed rep%d acked" rep)
             (ok_m && n_m = 800))
         [ 0; 1 ];
       (* batch + transaction paths still work *)
       check "batch frame still ok"
         (match
            Duck_serve.call client "batch"
              [ "2"; "row_put"; "4"; "t"; "Tbatch252a";
                "Tbatch body"; "I1"; "row_put"; "4"; "t";
                "Tbatch252b"; "Tbatch body"; "I2" ]
          with
          | Ok _ -> true
          | Error _ -> false);
       check "txn begin/put/commit still ok"
         (match Duck_serve.call client "begin" [ "immediate" ] with
          | Ok _ -> (
              match
                Duck_serve.call client "row_put"
                  [ "t"; "Ttxn252"; "Ttxn body"; "I3" ]
              with
              | Ok _ -> (
                  match Duck_serve.call client "commit" [] with
                  | Ok _ -> true
                  | Error _ -> false)
              | Error _ -> false)
          | Error _ -> false);
       (match vmhwm_kib dpid with
        | Some kib ->
            Printf.printf "bench252 daemon VmHWM %dKiB\n%!" kib
        | None -> ());
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "daemon connect" false);
  ignore (Unix.waitpid [] dpid);
  let db2 = diec (D.load_classified duck_file) in
  (* 20000 + 150 single + 1200 conc + 100 error-iso valid
     + 200 mixed + 2 batch + 1 txn *)
  check "daemon concurrent writes persisted count"
    (D.table_row_count db2 "t" = n_rows + 1653);
  check "error isolation rows present, invalid absent"
    (List.length
       (diec (D.lookup_by_classified db2 "t" "id" (D.Text "e2-17")))
     = 1);

  (* ---- checkpoint pressure: tiny threshold forces frequent
     snapshot checkpoints; ack latency printed, all ack ---- *)
  let ck_file = Filename.concat dir "ck.duck" in
  let ckdb = D.open_db () in
  must (D.create_table_classified ckdb "t" [ "id"; "body"; "n" ]);
  (match D.create_index ckdb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified ckdb "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified ckdb ck_file);
  let cksock = Filename.concat dir "ck.sock" in
  let ckpid =
    spawn_daemon
      ~env_extra:[ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384" ]
      ck_file cksock
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists cksock));
  (match Duck_serve.connect_tagged cksock (Some ck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       let lats = ref [] in
       let ok = ref true in
       for i = 0 to 399 do
         let t0 = Unix.gettimeofday () in
         (match
            Duck_serve.call client "row_put"
              [ "t"; "T" ^ Printf.sprintf "ck-%d" i;
                "Tcheckpoint pressure body padding padding";
                "I" ^ string_of_int i ]
          with
          | Ok _ -> ()
          | Error _ -> ok := false);
         lats := (Unix.gettimeofday () -. t0) *. 1000.0 :: !lats
       done;
       let a = Array.of_list (List.sort compare !lats) in
       Printf.printf
         "bench252 checkpoint-pressure single x400 p50_ms=%.3f \
          p95_ms=%.3f max_ms=%.3f\n%!"
         a.(200) a.(380) a.(399);
       check "checkpoint-pressure writes acked" !ok;
       (match Duck_serve.call client "commit_stats" [] with
        | Ok fields ->
            Printf.printf "bench252 checkpoint commit_stats %s\n%!"
              (String.concat "," fields)
        | Error _ -> ());
       ignore (Duck_serve.call client "shutdown" []);
       Duck_serve.close_client client
   | _ -> check "checkpoint daemon connect" false);
  ignore (Unix.waitpid [] ckpid);
  let ckdb2 = diec (D.load_classified ck_file) in
  check "checkpoint-pressure rows persisted"
    (D.table_row_count ckdb2 "t" = n_rows + 400);

  (* ---- kill -9 durability: acked concurrent writes survive ---- *)
  let kill_file = Filename.concat dir "kill.duck" in
  let kdb = D.open_db () in
  must (D.create_table_classified kdb "t" [ "id"; "body"; "n" ]);
  (match D.create_index kdb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to 999 do
    must
      (D.insert_classified kdb "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified kdb kill_file);
  let ksock = Filename.concat dir "kill.sock" in
  let kpid = spawn_daemon kill_file ksock in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ksock));
  let acked = ref 0 in
  (match Duck_serve.connect_tagged ksock (Some kill_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       let pids =
         List.init 8 (fun w ->
             match Unix.fork () with
             | 0 ->
                 (match
                    Duck_serve.connect_tagged ksock (Some kill_file)
                  with
                  | Duck_serve.Connected c ->
                      let ok = ref true in
                      for i = 0 to 24 do
                        match
                          Duck_serve.call c "row_put"
                            [ "t";
                              "T" ^ Printf.sprintf "kill%d-%d" w i;
                              "Tkill durability body";
                              "I" ^ string_of_int i ]
                        with
                        | Ok _ -> ()
                        | Error _ -> ok := false
                      done;
                      Duck_serve.close_client c;
                      exit (if !ok then 0 else 1)
                  | _ -> exit 2)
             | pid -> pid)
       in
       let ok =
         List.for_all
           (fun pid ->
             match Unix.waitpid [] pid with
             | _, Unix.WEXITED 0 -> acked := !acked + 25; true
             | _ -> false)
           pids
       in
       check "kill-test concurrent writes acked" (ok && !acked = 200);
       Duck_serve.close_client client
   | _ -> check "kill daemon connect" false);
  Unix.kill kpid Sys.sigkill;
  ignore (Unix.waitpid [] kpid);
  let kdb2 = diec (D.load_classified kill_file) in
  check "kill-9: acked writes survive reload"
    (D.table_row_count kdb2 "t" = 1200);
  check "kill-9: sample acked keys present"
    (List.for_all
       (fun k ->
         List.length
           (diec (D.lookup_by_classified kdb2 "t" "id" (D.Text k)))
         = 1)
       [ "kill0-0"; "kill3-17"; "kill7-24" ]);

  (* daemon-alone RSS budget guard (small fixture) *)
  let small_file = Filename.concat dir "small.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "t" [ "id"; "body" ]);
  for i = 0 to 99 do
    must
      (D.insert_classified sdb "t"
         [ D.Text (key_of i); D.Text (body_of i) ])
  done;
  must (D.save_classified sdb small_file);
  let ssock = Filename.concat dir "small.sock" in
  let spid = spawn_daemon small_file ssock in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ssock));
  (match Duck_serve.connect_tagged ssock (Some small_file) with
   | Duck_serve.Connected c ->
       ignore (Duck_serve.call c "ping" []);
       (match vmhwm_kib spid with
        | Some kib ->
            Printf.printf
              "bench252 daemon small idle VmHWM %dKiB\n%!" kib;
            check "daemon small idle under 5632KiB budget"
              (kib < 5632)
        | None -> check "daemon small VmHWM readable" false);
       ignore (Duck_serve.call c "shutdown" []);
       Duck_serve.close_client c
   | _ -> check "daemon small connect" false);
  ignore (Unix.waitpid [] spid);

  Printf.printf "phase252 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

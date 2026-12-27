(* Phase 257: flat postings + interned term
   arrays + drop-doc-rows managers + direct-add
   streaming sync (helper index itself smaller),
   daemon fts_create refresh delegated to the
   helper after the registry save, helper
   compact-after-build.  Same synthetic
   20000-row shape as phase251-256 (id index,
   ~200B bodies, FTS on body); bench257 lines
   are median-of-reps, checks are semantic /
   loose only.  Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe
     test/test_duck_phase257.exe *)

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
      (Printf.sprintf "duck257-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench257 %s median_ms=%.3f reps=%d\n%!" label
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
  check "docs phase257 section present"
    (contains duck_doc "第二百五十七阶段");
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

  let dir = tmpdir "bench" in

  (* ---- semantic exactness on a small multi-column
     index: flat entries, phrase/prefix/NEAR,
     column filter, weights, churn ---- *)
  let small_file = Filename.concat dir "small.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "d" [ "id"; "title"; "body" ]);
  (match D.create_index sdb "d" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  let put id title body =
    must
      (D.insert_classified sdb "d"
         [ D.Text id; D.Text title; D.Text body ])
  in
  put "a" "alpha beta" "gamma delta gamma";
  put "b" "beta gamma" "delta epsilon";
  put "c" "alpha" "beta beta beta";
  put "dup" "same words here" "identical body text";
  put "dup" "same words here" "identical body text";
  put "empty" "" "";
  (match
     Duck_fts.create_with_tokenizer sdb "d_fts" "d" "title,body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "small fts create");
  must (D.save_classified sdb small_file);
  let smgr = Duck_fts.create_manager small_file in
  let ssearch q =
    match Duck_fts.search smgr sdb "d_fts" q 100 with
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
  check "flat term exact" (ids_of (ssearch "alpha") = [ "a"; "c" ]);
  check "flat phrase exact"
    (ids_of (ssearch "\"alpha beta\"") = [ "a" ]);
  check "flat phrase cross-column no match"
    (ssearch "\"beta gamma\"" |> ids_of = [ "b" ]);
  check "flat prefix exact"
    (ids_of (ssearch "gam*") = [ "a"; "b" ]);
  check "flat phrase prefix-last exact"
    (ids_of (ssearch "\"gamma del\"*") = [ "a" ]);
  check "flat NEAR exact"
    (ids_of (ssearch "NEAR(delta epsilon, 1)") = [ "b" ]);
  check "flat duplicate docs distinct"
    (ids_of (ssearch "identical") = [ "dup"; "dup" ]);
  check "flat column filter exact"
    (ids_of (ssearch "title:alpha") = [ "a"; "c" ]
     && ids_of (ssearch "body:alpha") = []);
  check "flat AND/OR/NOT exact"
    (ids_of (ssearch "alpha AND beta") = [ "a"; "c" ]
     && ids_of (ssearch "alpha NOT beta") = []
     && ids_of (ssearch "epsilon OR alpha") = [ "a"; "b"; "c" ]);
  (match Duck_fts.stats smgr sdb "d_fts" with
   | Ok st ->
       check "flat stats docs exact" (st.Duck_fts.docs = 6)
   | Error _ -> check "flat stats docs exact" false);
  (* churn: delete + insert + update-by-replace *)
  ignore
    (diec
       (D.delete_by_key_classified sdb "d" "id" (D.Text "b")));
  put "e" "alpha zeta" "gamma gamma gamma";
  must (D.save_classified sdb small_file);
  check "flat churn delete/insert exact"
    (ids_of (ssearch "epsilon") = []
     && ids_of (ssearch "zeta") = [ "e" ]
     && ids_of (ssearch "\"gamma gamma\"") = [ "e" ]);
  (* sidecar roundtrip: fresh manager, trust path *)
  let smgr2 = Duck_fts.create_manager small_file in
  (match Duck_fts.search smgr2 sdb "d_fts" "alpha" 100 with
   | Ok (_, hits) ->
       check "flat sidecar roundtrip exact"
         (ids_of hits = [ "a"; "c"; "e" ])
   | Error _ -> check "flat sidecar roundtrip exact" false);
  (* corrupt sidecar: rebuild from rows *)
  let sidecar = small_file ^ ".ftsidx" in
  let oc = open_out_bin sidecar in
  output_string oc "garbage-not-a-sidecar";
  close_out oc;
  let smgr3 = Duck_fts.create_manager small_file in
  (match Duck_fts.search smgr3 sdb "d_fts" "alpha" 100 with
   | Ok (_, hits) ->
       check "flat corrupt sidecar rebuild exact"
         (ids_of hits = [ "a"; "c"; "e" ])
   | Error _ -> check "flat corrupt sidecar rebuild exact" false);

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
  (* no FTS index yet: fts_create is the daemon
     delegation subject below; embedded manager
     creates it on a copy *)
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
  check "embedded prefix count"
    (List.length (emb_fresh "data*") = 100);
  check "embedded NEAR count"
    (List.length (emb_fresh "NEAR(database cache, 2)") = 100);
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

  (* ---- daemon fts_create: delegated refresh ---- *)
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
          let again_ok =
            match
              Duck_serve.call client "fts_create"
                [ "t_fts"; "t"; "body"; "unicode61" ]
            with
            | Ok _ -> true
            | Error _ -> false
          in
          let conflict_err =
            match
              Duck_serve.call client "fts_create"
                [ "t_fts"; "t"; "id" ]
            with
            | Error _ -> true
            | Ok _ -> false
          in
          let unknown_err =
            match
              Duck_serve.call client "fts_create"
                [ "nope_fts"; "nope_table"; "body" ]
            with
            | Error _ -> true
            | Ok _ -> false
          in
          let list_ok =
            match Duck_serve.call client "fts_list" [] with
            | Ok (n :: rest) ->
                n = "1" && List.mem "t_fts" rest
                && not (List.mem "nope_fts" rest)
            | _ -> false
          in
          ignore
            (Duck_serve.call client "row_put"
               [ "t"; "Tcreate257ryw"; "Tzzcreate257 body";
                 "I3" ]);
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate257"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          Unix.sleepf 0.5;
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
            "bench257 create-%s create_ms=%.1f daemon \
             VmHWM=%sKiB VmRSS=%sKiB helpers=%d \
             helper_VmRSS=%dKiB\n%!"
            tag create_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (match rss with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss;
          Duck_serve.close_client client;
          ( created, search_ok, again_ok, conflict_err,
            unknown_err, list_ok, ryw_ok, hwm )
      | _ -> (Error (D.classified D.Other_error "connect"),
              false, false, false, false, false, false, None)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let c_on = create_run "createon"
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ] in
  let (created, search_ok, again_ok, conflict_err, unknown_err,
       list_ok, ryw_ok, on_hwm) = c_on in
  check "fts_create delegated exact"
    (created = Ok [] && search_ok && again_ok && conflict_err
     && unknown_err && list_ok && ryw_ok);
  check "fts_create delegated daemon VmHWM under 32MiB (loose)"
    (match on_hwm with
     | Some kib -> kib < 32 * 1024
     | None -> false);
  (* acked fts_create survives kill -9 (create_run
     killed the daemon after the ack) *)
  let kfile = Filename.concat dir "createon.duck" in
  let kdb = diec (D.load_classified kfile) in
  check "acked fts_create survives kill -9"
    (match Duck_fts.defs kdb with
     | Ok defs -> List.exists (fun (n, _, _) -> n = "t_fts") defs
     | Error _ -> false);
  let c_off = create_run "createoff"
      [ "OPENCODE_DUCK_FTS_HELPER=off" ] in
  let (created, search_ok, again_ok, conflict_err, unknown_err,
       list_ok, ryw_ok, _off_hwm) = c_off in
  check "fts_create helper-off in-process exact"
    (created = Ok [] && search_ok && again_ok && conflict_err
     && unknown_err && list_ok && ryw_ok);

  (* txn + batch fts_create stay in-process exact *)
  let tfile = Filename.concat dir "txcreate.duck" in
  copy_file duck_file tfile;
  let tsock = Filename.concat dir "txcreate.sock" in
  let tpid =
    spawn_daemon tfile tsock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists tsock));
  (match Duck_serve.connect_tagged tsock (Some tfile) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       ignore (Duck_serve.call client "begin" [ "immediate" ]);
       let in_txn =
         Duck_serve.call client "fts_create"
           [ "t_fts"; "t"; "body"; "unicode61" ]
       in
       ignore (Duck_serve.call client "commit" []);
       let search_ok =
         match
           Duck_serve.call client "fts_search"
             [ "t_fts"; phrase; "100" ]
         with
         | Ok (n :: _) -> n = "100"
         | _ -> false
       in
       check "fts_create in txn exact"
         (in_txn = Ok [] && search_ok);
       Duck_serve.close_client client
   | _ -> check "fts_create in txn exact" false);
  Unix.kill tpid Sys.sigkill;
  ignore (Unix.waitpid [] tpid);

  (* ---- daemon FTS RSS: write-first, helper off/on ---- *)
  let rss_run tag env_extra =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file emb_file file;
    (try Unix.unlink (file ^ ".ftsidx")
     with Unix.Unix_error _ -> ());
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid = spawn_daemon file sock env_extra in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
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
          Unix.sleepf 0.5;
          let helpers1 =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          let helper_rss1 =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vmrss_kib hp) ~default:0)
              0 helpers1
          in
          let x20 () =
            let t0 = Unix.gettimeofday () in
            for _ = 1 to 20 do
              ignore
                (Duck_serve.call client "fts_search"
                   [ "t_fts"; phrase; "100" ])
            done;
            (Unix.gettimeofday () -. t0) *. 1000.0
          in
          let x20_ms = x20 () in
          let x20b_ms = x20 () in
          let stats_ok =
            match Duck_serve.call client "fts_stats" [ "t_fts" ] with
            | Ok (docs :: _) -> int_of_string docs >= n_rows
            | _ -> false
          in
          ignore
            (Duck_serve.call client "row_put"
               [ "t"; "Trssryw"; "Tzzryw257 body"; "I2" ]);
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzryw257"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          Unix.sleepf 0.5;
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
            "bench257 rss-%s first_ms=%.1f x20_ms=%.1f \
             x20b_ms=%.1f daemon VmHWM=%sKiB VmRSS=%sKiB \
             helpers=%d helper_VmRSS_after_first=%dKiB \
             helper_VmRSS=%dKiB\n%!"
            tag first_ms x20_ms x20b_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (match rss with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss1 helper_rss;
          Unix.sleepf 2.5;
          let rss_steady = vmrss_kib pid in
          let helpers_after =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          Printf.printf
            "bench257 rss-%s steady daemon VmRSS=%sKiB \
             helpers_after_idle=%d\n%!"
            tag
            (match rss_steady with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers_after);
          Duck_serve.close_client client;
          (hits_ok, stats_ok, ryw_ok, hwm, helper_rss)
      | _ -> (false, false, false, None, 0)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let off_hits, off_stats, off_ryw, _off_hwm, _ =
    rss_run "rssoff" [ "OPENCODE_DUCK_FTS_HELPER=off" ]
  in
  check "rss helper-off search/stats/ryw exact"
    (off_hits && off_stats && off_ryw);
  let on_hits, on_stats, on_ryw, on_hwm, on_helper_rss =
    rss_run "rsson"
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
  in
  check "rss helper-on search/stats/ryw exact"
    (on_hits && on_stats && on_ryw);
  check "rss helper-on daemon VmHWM under 24MiB (loose)"
    (match on_hwm with
     | Some kib -> kib < 24 * 1024
     | None -> false);
  check "rss helper VmRSS under 72MiB (loose, was ~95MB)"
    (on_helper_rss > 0 && on_helper_rss < 72 * 1024);

  Printf.printf "phase257 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

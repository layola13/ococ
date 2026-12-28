(* Phase 270 probe: per-process PSS split
   (ococ/reader/daemon/helper, heap vs file
   pages), attached FTS peak, pinned build
   harness.  Synthetic 20000-row shape as
   phase251-269. *)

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
      (Printf.sprintf "duck270-%s-%d" label (Unix.getpid ()))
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

(* ---- PSS split: smaps_rollup fields plus
   smaps aggregation of Pss by mapping kind
   (anonymous heap vs file-backed) ---- *)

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
  rss : int;
  shared_clean : int;
  shared_dirty : int;
  private_clean : int;
  private_dirty : int;
  anonymous : int;
  anon_pss : int;
  file_pss : int;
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
    (* aggregate smaps Pss by mapping pathname:
       empty/[heap]/[stack] = anonymous heap side,
       a pathname = file-backed side *)
    let anon_pss = ref 0 and file_pss = ref 0 in
    let cur_file = ref false in
    (try
       let ic =
         open_in (Printf.sprintf "/proc/%d/smaps" pid)
       in
       Fun.protect ~finally:(fun () -> close_in_noerr ic)
         (fun () ->
           try
             while true do
               let line = input_line ic in
               let n = String.length line in
               if
                 n > 0
                 && line.[0] >= '0' && line.[0] <= '9'
                 && contains line "-"
                 && contains line " "
               then begin
                 (* mapping header: addr perms off dev
                    inode pathname? *)
                 let parts =
                   String.split_on_char ' ' line
                   |> List.filter (fun x -> x <> "")
                 in
                 cur_file :=
                   match parts with
                   | _ :: _ :: _ :: _ :: _ :: path :: _ ->
                       String.length path > 0
                       && path.[0] = '/'
                   | _ -> false
               end
               else if
                 n > 4 && String.sub line 0 4 = "Pss:"
               then begin
                 let v =
                   kib_field [ line ] "Pss:"
                 in
                 if !cur_file then file_pss := !file_pss + v
                 else anon_pss := !anon_pss + v
               end
             done
           with End_of_file -> ())
     with Sys_error _ -> ());
    { pss = kib_field rollup "Pss:";
      rss = kib_field rollup "Rss:";
      shared_clean = kib_field rollup "Shared_Clean:";
      shared_dirty = kib_field rollup "Shared_Dirty:";
      private_clean = kib_field rollup "Private_Clean:";
      private_dirty = kib_field rollup "Private_Dirty:";
      anonymous = kib_field rollup "Anonymous:";
      anon_pss = !anon_pss; file_pss = !file_pss;
      hwm = kib_field status "VmHWM:" }
  with Sys_error _ ->
    { pss = 0; rss = 0; shared_clean = 0; shared_dirty = 0;
      private_clean = 0; private_dirty = 0; anonymous = 0;
      anon_pss = 0; file_pss = 0; hwm = 0 }

let print_split label pid =
  let s = split_of pid in
  Printf.printf
    "split270 %s pid=%d Pss=%dKiB Rss=%d VmHWM=%d \
     Shared_Clean=%d Shared_Dirty=%d Private_Clean=%d \
     Private_Dirty=%d Anonymous=%d anon_Pss=%d \
     file_Pss=%d\n%!"
    label pid s.pss s.rss s.hwm s.shared_clean
    s.shared_dirty s.private_clean s.private_dirty
    s.anonymous s.anon_pss s.file_pss;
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
  try
    String.trim (read_file "/proc/loadavg")
  with Sys_error _ -> "?"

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
  let ococ =
    Filename.concat root "_build/default/bin/main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase270 section present"
    (contains duck_doc "第二百七十阶段");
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
  Printf.printf "bench270 loadavg_start %s\n%!" (loadavg ());
  Printf.printf "bench270 ococ_main_built=%b\n%!"
    (Sys.file_exists ococ);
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
  Printf.printf "bench270 base_file_bytes=%d\n%!"
    (Unix.stat duck_file).Unix.st_size;
  let phrase = "\"database cache\"" in
  (* embedded index file for reader/load-only shapes *)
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
  let emgr = Duck_fts.create_manager emb_file in
  ignore (diec (Duck_fts.refresh emgr edb "t_fts"));
  Printf.printf "bench270 sidecar_bytes=%d\n%!"
    (Unix.stat (emb_file ^ ".ftsidx")).Unix.st_size;
  (* demote unit: materialized -> lazy reload exact *)
  let dfile = Filename.concat dir "demote.duck" in
  copy_file duck_file dfile;
  let ddb = diec (D.load_classified dfile) in
  (match
     Duck_fts.create_with_tokenizer ddb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "demote fts create");
  must (D.save_classified ddb dfile);
  let dmgr = Duck_fts.create_manager dfile in
  ignore (diec (Duck_fts.refresh dmgr ddb "t_fts"));
  let demoted = Duck_fts.demote_materialized dmgr in
  check "demote materialized index" demoted;
  (match Duck_fts.search dmgr ddb "t_fts" phrase 100 with
   | Ok (_, hits) ->
       check "search exact after demote" (List.length hits = 100)
   | Error _ -> check "search exact after demote" false);
  check "second demote no-op (lazy)"
    (not (Duck_fts.demote_materialized dmgr));
  check "lazy demote after long idle"
    (Duck_fts.demote_idle dmgr ~lazy_ok:true);
  (match Duck_fts.search dmgr ddb "t_fts" phrase 100 with
   | Ok (_, hits) ->
       check "search exact after lazy demote"
         (List.length hits = 100)
   | Error _ -> check "search exact after lazy demote" false);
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
  (* ---- reader split ---- *)
  let rfile = Filename.concat dir "reader.duck" in
  copy_file emb_file rfile;
  let rsock = Filename.concat dir "reader.sock" in
  let rpid = spawn reader rfile rsock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists rsock));
  (match Duck_serve.connect_tagged rsock (Some rfile) with
   | Duck_serve.Connected c ->
       ignore (Duck_serve.call c "ping" []);
       let t0 = Unix.gettimeofday () in
       let got =
         Duck_serve.call c "row_get"
           [ "t"; "1"; "id"; "T" ^ key_of 12345 ]
       in
       Printf.printf "bench270 reader row_get_ms=%.3f ok=%b\n%!"
         ((Unix.gettimeofday () -. t0) *. 1000.0)
         (match got with Ok _ -> true | Error _ -> false);
       ignore (print_split "reader-after-get" rpid);
       Duck_serve.close_client c
   | _ -> check "reader connect" false);
  Unix.kill rpid Sys.sigkill;
  ignore (Unix.waitpid [] rpid);
  (* ---- pinned build harness: 2 warmup creates
     discarded, 5 measured, median; loadavg
     recorded so medians are comparable ---- *)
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
          let daemon_idle = print_split (tag ^ "-daemon-idle") pid in
          let t0 = Unix.gettimeofday () in
          let created =
            Duck_serve.call client "fts_create"
              [ "t_fts"; "t"; "body"; "unicode61" ]
          in
          let create_ms =
            (Unix.gettimeofday () -. t0) *. 1000.0
          in
          let t1 = Unix.gettimeofday () in
          let search_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          let search_ms =
            (Unix.gettimeofday () -. t1) *. 1000.0
          in
          let helpers = helpers_of file pid in
          let daemon_hot =
            print_split (tag ^ "-daemon-hot") pid
          in
          let helper_hot =
            List.fold_left
              (fun acc hp ->
                acc + (print_split (tag ^ "-helper-hot") hp).pss)
              0 helpers
          in
          (* steady: idle slices let the helper
             demote/compact *)
          Unix.sleepf 1.2;
          let daemon_steady =
            print_split (tag ^ "-daemon-steady") pid
          in
          let helper_steady =
            List.fold_left
              (fun acc hp ->
                acc
                + (print_split (tag ^ "-helper-steady") hp).pss)
              0 helpers
          in
          let t2 = Unix.gettimeofday () in
          let search2_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          let search2_ms =
            (Unix.gettimeofday () -. t2) *. 1000.0
          in
          let t3 = Unix.gettimeofday () in
          let search3_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          let search3_ms =
            (Unix.gettimeofday () -. t3) *. 1000.0
          in
          Printf.printf
            "bench270 %s create_ms=%.1f search_ms=%.1f \
             search_after_idle_ms=%.1f search_repeat_ms=%.1f \
             helpers=%d tree_hot_Pss=%dKiB \
             tree_steady_Pss=%dKiB daemon_idle_Pss=%dKiB\n%!"
            tag create_ms search_ms search2_ms search3_ms
            (List.length helpers)
            (daemon_hot.pss + helper_hot)
            (daemon_steady.pss + helper_steady)
            daemon_idle.pss;
          Duck_serve.close_client client;
          ( created, search_ok && search2_ok && search3_ok,
            create_ms, daemon_steady.pss + helper_steady,
            search2_ms )
      | _ ->
          ( Error (D.classified D.Other_error "connect"),
            false, 0.0, 0, 0.0 )
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  Printf.printf "bench270 loadavg_before_build %s\n%!"
    (loadavg ());
  let warmups =
    List.init 2 (fun rep ->
        create_run (Printf.sprintf "warm%d" rep))
  in
  check "warmup creates exact"
    (List.for_all
       (fun (c, s, _, _, _) -> c = Ok [] && s)
       warmups);
  let runs =
    List.init 5 (fun rep ->
        create_run (Printf.sprintf "create%d" rep))
  in
  Printf.printf
    "bench270 create median_ms=%.1f reps=5 warmup=2 \
     loadavg_after %s\n%!"
    (median (List.map (fun (_, _, ms, _, _) -> ms) runs))
    (loadavg ());
  Printf.printf "bench270 tree_steady_Pss median_KiB=%.0f\n%!"
    (median
       (List.map
          (fun (_, _, _, pss, _) -> float_of_int pss)
          runs));
  Printf.printf
    "bench270 search_after_idle median_ms=%.1f\n%!"
    (median (List.map (fun (_, _, _, _, ms) -> ms) runs));
  check "delegated create+search exact (pinned harness)"
    (List.for_all
       (fun (c, s, _, _, _) -> c = Ok [] && s)
       runs);
  check "tree steady Pss under 20MiB"
    (median
       (List.map
          (fun (_, _, _, pss, _) -> float_of_int pss)
          runs)
     < 20480.0);
  (* ---- helper load-only split: fresh daemon on
     the file whose sidecar already exists (the
     original file, so the trust stat hits; a
     copy would re-sync materialized) ---- *)
  let lfile = emb_file in
  let lsock = Filename.concat dir "loadonly.sock" in
  let lpid =
    spawn duck lfile lsock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists lsock));
  (match Duck_serve.connect_tagged lsock (Some lfile) with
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
       Printf.printf "bench270 loadonly first_search_ms=%.1f\n%!"
         ((Unix.gettimeofday () -. t0) *. 1000.0);
       check "load-only search exact" ok;
       Unix.sleepf 1.2;
       let d = print_split "loadonly-daemon" lpid in
       let h =
         List.fold_left
           (fun acc hp ->
             acc + (print_split "loadonly-helper" hp).pss)
           0 (helpers_of lfile lpid)
       in
       Printf.printf "bench270 loadonly tree_Pss=%dKiB\n%!"
         (d.pss + h);
       Duck_serve.close_client c
   | _ -> check "load-only connect" false);
  Unix.kill lpid Sys.sigkill;
  ignore (Unix.waitpid [] lpid);
  Unix.sleepf 0.3;
  (* ---- attached FTS: measure peak, then exact
     semantics (aux rw + ro, ryw, detach) ---- *)
  let attached_run ?(env_extra = []) tag mode =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let afile = Filename.concat dir (tag ^ "-aux.duck") in
    let adb = D.open_db () in
    must (D.create_table_classified adb "u" [ "id"; "body" ]);
    must
      (D.insert_classified adb "u"
         [ D.Text "a1"; D.Text "attached body" ]);
    must (D.save_classified adb afile);
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn duck file sock
        ("OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" :: env_extra)
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected c ->
          ignore (Duck_serve.call c "ping" []);
          let attach_ok =
            Duck_serve.call c "attach" [ "aux"; afile; mode ]
            = Ok []
          in
          let hwm0 = (split_of pid).hwm in
          let t0 = Unix.gettimeofday () in
          let created =
            Duck_serve.call c "fts_create"
              [ "t_fts"; "t"; "body"; "unicode61" ]
          in
          let create_ms =
            (Unix.gettimeofday () -. t0) *. 1000.0
          in
          let search_ok =
            match
              Duck_serve.call c "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          Unix.sleepf 1.2;
          let d = print_split (tag ^ "-daemon") pid in
          let helpers = helpers_of file pid in
          let h =
            List.fold_left
              (fun acc hp ->
                acc + (print_split (tag ^ "-helper") hp).pss)
              0 helpers
          in
          Printf.printf
            "bench270 %s mode=%s create_ms=%.1f \
             daemon_VmHWM %d->%dKiB helpers=%d \
             tree_Pss=%dKiB\n%!"
            tag mode create_ms hwm0 d.hwm
            (List.length helpers) (d.pss + h);
          (* ryw: acked main write visible; acked
             attached write does not disturb FTS *)
          ignore
            (Duck_serve.call c "row_put"
               [ "t"; "Tatt270"; "Tzzatt270 body"; "I1" ]);
          let ryw_ok =
            match
              Duck_serve.call c "fts_search"
                [ "t_fts"; "zzatt270"; "10" ]
            with
            | Ok (n :: _) -> n = "1"
            | _ -> false
          in
          let aux_ok =
            if mode = "rw" then
              Duck_serve.call c "row_put_qualified"
                [ "aux.u"; "Ta2"; "Tattached ryw" ] = Ok []
            else true
          in
          let detach_ok =
            Duck_serve.call c "detach" [ "aux" ] = Ok []
          in
          let after_ok =
            match
              Duck_serve.call c "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          Duck_serve.close_client c;
          ( attach_ok, created, search_ok, ryw_ok, aux_ok,
            detach_ok, after_ok, List.length helpers,
            d.hwm - hwm0 )
      | _ -> (false, Error (D.classified D.Other_error "c"),
              false, false, false, false, false, 0, 0)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  List.iter
    (fun (tag, mode) ->
      let a, created, s, ryw, aux, det, after, helpers, growth =
        attached_run tag mode
      in
      check
        (Printf.sprintf "attached %s create+search+ryw exact" mode)
        (a && created = Ok [] && s && ryw && aux && det && after);
      check
        (Printf.sprintf "attached %s delegated (helper, flat daemon)" mode)
        (helpers >= 1 && growth < 8192))
    [ ("attached-rw", "rw"); ("attached-ro", "ro") ];
  (* A/B: helper off = the pre-270 attached
     in-process peak, same shape *)
  let a, created, s, ryw, aux, det, after, helpers, growth =
    attached_run
      ~env_extra:[ "OPENCODE_DUCK_FTS_HELPER=off" ]
      "attached-off" "rw"
  in
  check "attached helper-off exact (in-process A/B)"
    (a && created = Ok [] && s && ryw && aux && det && after);
  check "attached helper-off daemon carries build peak"
    (helpers = 0 && growth > 8192);
  (* kill-9 durability pin on the delegated
     attached path: acked create survives
     daemon+helper kill, restart + re-attach
     search exact *)
  let kfile = Filename.concat dir "kill9.duck" in
  copy_file duck_file kfile;
  let kafile = Filename.concat dir "kill9-aux.duck" in
  let kadb = D.open_db () in
  must (D.create_table_classified kadb "u" [ "id"; "body" ]);
  must (D.save_classified kadb kafile);
  let kill9_round tag create =
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn duck kfile sock
        [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
    in
    ignore
      (wait_until ~timeout_s:5.0
         (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some kfile) with
      | Duck_serve.Connected c ->
          ignore (Duck_serve.call c "ping" []);
          ignore
            (Duck_serve.call c "attach"
               [ "aux"; kafile; "rw" ]);
          let created =
            if create then
              Duck_serve.call c "fts_create"
                [ "t_fts"; "t"; "body"; "unicode61" ]
            else Ok []
          in
          Unix.sleepf 1.2;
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
        try Unix.kill hp Sys.sigkill
        with Unix.Unix_error _ -> ())
      (helpers_of kfile pid);
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  let kc, ks = kill9_round "kill9-r1" true in
  check "attached delegated create exact (kill9 r1)"
    (kc = Ok [] && ks);
  let _kc2, ks2 = kill9_round "kill9-r2" false in
  check "attached create searchable after kill-9 restart" ks2;
  (* ---- full idle cycle: hot -> demoted floor
     -> decode search (lazy resident) -> long
     idle lazy demote -> floor again ---- *)
  let cyc_file = Filename.concat dir "cycle.duck" in
  copy_file duck_file cyc_file;
  let cyc_sock = Filename.concat dir "cycle.sock" in
  let cyc_pid =
    spawn duck cyc_file cyc_sock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
  in
  ignore
    (wait_until ~timeout_s:5.0
       (fun () -> Sys.file_exists cyc_sock));
  (match Duck_serve.connect_tagged cyc_sock (Some cyc_file) with
   | Duck_serve.Connected c ->
       ignore (Duck_serve.call c "ping" []);
       ignore
         (Duck_serve.call c "fts_create"
            [ "t_fts"; "t"; "body"; "unicode61" ]);
       let search () =
         let t0 = Unix.gettimeofday () in
         let ok =
           match
             Duck_serve.call c "fts_search"
               [ "t_fts"; phrase; "100" ]
           with
           | Ok (n :: _) -> n = "100"
           | _ -> false
         in
         ((Unix.gettimeofday () -. t0) *. 1000.0, ok)
       in
       let tree label =
         let d = print_split (label ^ "-daemon") cyc_pid in
         let h =
           List.fold_left
             (fun acc hp ->
               acc + (print_split (label ^ "-helper") hp).pss)
             0 (helpers_of cyc_file cyc_pid)
         in
         Printf.printf "bench270 cycle %s tree_Pss=%dKiB\n%!"
           label (d.pss + h);
         d.pss + h
       in
       let ms_hot, ok_hot = search () in
       let hot = tree "cycle-hot" in
       Unix.sleepf 1.2;
       let floor1 = tree "cycle-demoted" in
       let ms_decode, ok_decode = search () in
       let lazy_tree = tree "cycle-lazy" in
       let ms_repeat, ok_repeat = search () in
       Unix.sleepf 2.6;
       let floor2 = tree "cycle-lazy-demoted" in
       let ms_decode2, ok_decode2 = search () in
       Printf.printf
         "bench270 cycle search_hot_ms=%.1f \
          decode_ms=%.1f repeat_ms=%.1f decode2_ms=%.1f\n%!"
         ms_hot ms_decode ms_repeat ms_decode2;
       check "cycle searches exact"
         (ok_hot && ok_decode && ok_repeat && ok_decode2);
       check "cycle demoted floor below hot"
         (floor1 < hot / 2);
       (* phase 271: the demoted form is packed
          mmap, not lazy decode -- resident after
          search stays near the demoted floor
          instead of the old lazy ~17MiB tree, and
          the long-idle demote returns below it *)
       check "cycle packed resident near floor"
         (lazy_tree < floor1 + 4096
          && lazy_tree < hot / 2);
       check "cycle packed demote returns toward floor"
         (floor2 < lazy_tree);
       Duck_serve.close_client c
   | _ -> check "cycle connect" false);
  Unix.kill cyc_pid Sys.sigkill;
  ignore (Unix.waitpid [] cyc_pid);
  Unix.sleepf 0.3;
  (* ---- ococ本体 split: acp idle, synthetic
     HOME under the bench dir ---- *)
  if Sys.file_exists ococ then begin
    let home = Filename.concat dir "ococ-home" in
    (try Unix.mkdir home 0o700 with Unix.Unix_error _ -> ());
    let env =
      Array.append
        (Unix.environment ()
         |> Array.to_list
         |> List.filter (fun kv ->
                not
                  (String.length kv >= 5
                   && String.sub kv 0 5 = "HOME="))
         |> Array.of_list)
        [| "HOME=" ^ home |]
    in
    let stdin_r, stdin_w = Unix.pipe () in
    let devnull =
      Unix.openfile "/dev/null" [ Unix.O_WRONLY ] 0o644
    in
    let pid =
      Unix.create_process_env ococ [| ococ; "acp" |] env
        stdin_r devnull devnull
    in
    Unix.close stdin_r;
    Unix.close devnull;
    Unix.sleepf 2.0;
    let s = print_split "ococ-acp-idle" pid in
    check "ococ本体 split measured" (s.pss > 0);
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.close stdin_w
  end
  else
    Printf.printf "bench270 ococ本体 not built, skipped\n%!";
  (* ---- txn peak:守成 measurement only ---- *)
  let txn_run rep =
    let tag = Printf.sprintf "txn%d" rep in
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
      | Duck_serve.Connected c ->
          ignore (Duck_serve.call c "ping" []);
          let hwm0 = (split_of pid).hwm in
          let t0 = Unix.gettimeofday () in
          ignore (Duck_serve.call c "begin" []);
          let created =
            Duck_serve.call c "fts_create"
              [ "t_fts"; "t"; "body"; "unicode61" ]
          in
          ignore (Duck_serve.call c "commit" []);
          let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
          let search_ok =
            match
              Duck_serve.call c "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          ignore (Duck_serve.call c "ping" []);
          Unix.sleepf 1.2;
          ignore (Duck_serve.call c "ping" []);
          let d = print_split (tag ^ "-daemon") pid in
          let helpers = helpers_of file pid in
          let h =
            List.fold_left
              (fun acc hp ->
                acc + (print_split (tag ^ "-helper") hp).pss)
              0 helpers
          in
          Printf.printf
            "bench270 %s ms=%.1f daemon_VmHWM %d->%dKiB \
             helpers=%d tree_Pss=%dKiB\n%!"
            tag ms hwm0 d.hwm (List.length helpers)
            (d.pss + h);
          Duck_serve.close_client c;
          (created, search_ok, ms, d.pss + h)
      | _ ->
          ( Error (D.classified D.Other_error "connect"),
            false, 0.0, 0 )
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  let txn_runs = List.init 3 txn_run in
  Printf.printf "bench270 txn median_ms=%.1f reps=3\n%!"
    (median (List.map (fun (_, _, ms, _) -> ms) txn_runs));
  check "txn create+search exact"
    (List.for_all
       (fun (c, s, _, _) -> c = Ok [] && s)
       txn_runs);
  Printf.printf "bench270 loadavg_end %s\n%!" (loadavg ());
  Printf.printf "phase270 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

(* Phase 290: scan_list_by / p15_put / p15_insert /
   event_sequence_put and the FK parent check
   materialize tables directly without passing
   base_fd/stale_base; probe-pinned they refused
   replaced-under-us after an identical-copy rename
   over a lazy base.  They now offer the phase-287
   identical-rename rebind first (only while the
   table is lazy-cold); different-content rename,
   rename+append and FULL_DIGEST=off keep the
   refusal.  Guard re-measures: hot tree Pss,
   fts_create vs sqlite rebuild, checkpoint tail, CJK
   superset, big load full-region hash.  Synthetic
   shapes, warmup 2 + measure 5 medians where timed;
   ack fsync unchanged; PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase290.exe *)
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

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let copy_file src dst = write_file dst (read_file src)

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck290-%s-%d" label (Unix.getpid ()))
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

let median xs =
  let a = Array.of_list (List.sort compare xs) in
  a.(Array.length a / 2)

let wait_until ?(timeout_s = 8.0) f =
  let deadline = Unix.gettimeofday () +. timeout_s in
  let rec go () =
    if f () then true
    else if Unix.gettimeofday () >= deadline then f ()
    else begin Unix.sleepf 0.05; go () end
  in go ()

let loadavg () =
  try String.trim (read_file "/proc/loadavg")
  with Sys_error _ -> "?"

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
    (kib_field rollup "Pss:", kib_field status "VmHWM:")
  with Sys_error _ -> (0, 0)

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

let run_capture argv =
  let out_file =
    Filename.concat (tmpdir "cap")
      (Printf.sprintf "out-%d.txt" (Random.int 1_000_000_000))
  in
  let fd =
    Unix.openfile out_file
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
  in
  let pid =
    Unix.create_process argv.(0) argv Unix.stdin fd fd
  in
  Unix.close fd;
  let _, status = Unix.waitpid [] pid in
  let code =
    match status with Unix.WEXITED n -> n | _ -> -1
  in
  (code, try read_file out_file with Sys_error _ -> "")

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
let phrase = "\"database cache\""

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  Random.self_init ();
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let dir = tmpdir "bench" in
  Printf.printf "bench290 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase290 section present"
    (contains duck_doc "第二百九十阶段");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && data.[0] = '\x7f' && data.[1] = 'E'
    && Char.code data.[16] + (Char.code data.[17] lsl 8) = 3
  in
  check "duck binary is PIE (ET_DYN)" (elf_is_pie duck);

  let base_file = Filename.concat dir "base.duck" in
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  must (D.create_table_classified db "s" [ "id"; "body" ]);
  for i = 0 to 2 do
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "s%d" i);
           D.Text (Printf.sprintf "small body %d" i) ])
  done;
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified db "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified db base_file);
  Printf.printf "bench290 base_bytes=%d loadavg %s\n%!"
    (Unix.stat base_file).Unix.st_size (loadavg ());

  let spawn file sock env_extra =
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
        (Unix.environment () |> Array.to_list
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
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
  in
  let helpers_of file daemon_pid =
    pids_matching file |> List.filter (fun hp -> hp <> daemon_pid)
  in
  let kill_tree file pid =
    List.iter
      (fun hp ->
        try Unix.kill hp Sys.sigkill with Unix.Unix_error _ -> ())
      (helpers_of file pid);
    (try Unix.kill pid Sys.sigkill with Unix.Unix_error _ -> ());
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.2
  in
  let connect sock file =
    let deadline = Unix.gettimeofday () +. 5.0 in
    let rec go () =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected c -> c
      | Duck_serve.Wrong_db e | Duck_serve.Connect_failed e ->
          if Unix.gettimeofday () >= deadline then
            failwith ("connect " ^ sock ^ ": " ^ e.D.message)
          else begin
            Unix.sleepf 0.05;
            go ()
          end
    in
    go ()
  in
  let _row_get c table key =
    Duck_serve.call c "row_get" [ table; "1"; "id"; "T" ^ key ]
  in
  (* ---- phase 290: direct materializers rebind ---- *)
  let flip_at path off =
    let data = Bytes.of_string (read_file path) in
    Bytes.set data off
      (Char.chr (Char.code (Bytes.get data off) lxor 0xff));
    write_file path (Bytes.to_string data)
  in
  let save_err db path =
    match D.save_classified db path with
    | Ok () -> None
    | Error e -> Some e.D.message
  in
  let load_or_fail file =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  let base_len = (Unix.stat base_file).Unix.st_size in
  Printf.printf "bench290 base_len=%d\n%!" base_len;
  let identical_rename file =
    let copy = file ^ ".copy290" in
    copy_file file copy;
    Unix.rename copy file
  in
  let fresh tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file base_file file;
    let db = load_or_fail file in
    identical_rename file;
    (file, db)
  in
  let refused_msg = function
    | Error e -> contains e.D.message "replaced under us"
    | Ok _ -> false
  in
  let same_key k = function D.Text k' :: _ -> k' = k | _ -> false in
  (* scan_list_by first touch exact (domain list reads) *)
  let scan_file, db = fresh "scan" in
  check "identical rename scan_list_by exact"
    (match
       D.scan_list_by_classified db "t" "id" (key_of 7)
         (fun r -> Some r)
     with
     | Ok [ [ D.Text k; _; D.Int 7L ] ] -> k = key_of 7
     | _ -> false);
  must
    (D.insert_classified db "s"
       [ D.Text "after-scan"; D.Text "lands" ]);
  check "scan rebind then save lands"
    (save_err db scan_file = None
    && D.table_row_count (load_or_fail scan_file) "s" = 4);
  (* p15_put existing + new first touch exact, save lands *)
  let put_file, db = fresh "p15put" in
  let put_res =
    D.p15_put_classified db "t"
      [ D.Text (key_of 7); D.Text "put-new-body"; D.Int 7L ]
      (same_key (key_of 7))
  in
  check "identical rename p15_put existing exact, save lands"
    (put_res = Ok () && save_err db put_file = None
    && (match
          D.lookup_by_classified (load_or_fail put_file) "t" "id"
            (D.Text (key_of 7))
        with
        | Ok [ [ _; D.Text "put-new-body"; D.Int 7L ] ] -> true
        | _ -> false)
    && D.table_row_count (load_or_fail put_file) "t" = n_rows);
  let putn_file, db = fresh "p15putnew" in
  check "identical rename p15_put new exact, save lands"
    (D.p15_put_classified db "t"
       [ D.Text "brand-new"; D.Text "nb"; D.Int 1L ]
       (same_key "brand-new")
     = Ok ()
    && save_err db putn_file = None
    && D.table_row_count (load_or_fail putn_file) "t"
       = n_rows + 1);
  (* p15_insert first touch exact; duplicate still UNIQUE *)
  let ins_file, db = fresh "p15ins" in
  check "identical rename p15_insert exact, dup UNIQUE, save lands"
    (D.p15_insert_classified db "t"
       [ D.Text "brand-new2"; D.Text "nb"; D.Int 1L ]
       (same_key "brand-new2") "t.id"
     = Ok ()
    && (match
          D.p15_insert_classified db "t"
            [ D.Text (key_of 7); D.Text "dup"; D.Int 7L ]
            (same_key (key_of 7)) "t.id"
        with
        | Error e -> contains e.D.message "UNIQUE"
        | Ok () -> false)
    && save_err db ins_file = None
    && D.table_row_count (load_or_fail ins_file) "t"
       = n_rows + 1);
  (* event_sequence_put existing + new first touch *)
  let es_file = Filename.concat dir "esbase.duck" in
  let es_db = D.open_db () in
  ignore (D.event_sequence_init es_db);
  (match
     D.event_sequence_put_classified es_db "agg1" 5
       (Some "owner1")
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  for i = 0 to 999 do
    must
      (D.insert_classified es_db "event_sequence"
         [ D.Text (Printf.sprintf "agg%04d" i);
           D.Int (Int64.of_int i); D.Text (String.make 200 'o') ])
  done;
  must (D.save_classified es_db es_file);
  let es_fresh tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file es_file file;
    let db = load_or_fail file in
    identical_rename file;
    (file, db)
  in
  let esput_file, db = es_fresh "esput" in
  check "identical rename event_sequence_put existing exact"
    (D.event_sequence_put_classified db "agg1" 6
       (Some "owner2")
     = Ok ()
    && D.event_sequence_get_classified db "agg1"
       = Ok (Some (6, Some "owner2"))
    && save_err db esput_file = None
    && D.event_sequence_get_classified
         (load_or_fail esput_file) "agg1"
       = Ok (Some (6, Some "owner2")));
  let esnew_file, db = es_fresh "esputnew" in
  check "identical rename event_sequence_put new exact"
    (D.event_sequence_put_classified db "agg-new" 1 None
     = Ok ()
    && save_err db esnew_file = None
    && D.event_sequence_get_classified
         (load_or_fail esnew_file) "agg-new"
       = Ok (Some (1, None)));
  (* FK parent materialize via child insert first touch;
     orphan still FK-refused after rebind *)
  let fk_file = Filename.concat dir "fkbase.duck" in
  let fk_db = D.open_db () in
  must (D.create_table_classified fk_db "project" [ "id"; "body" ]);
  must
    (D.create_table_classified fk_db "permission"
       [ "id"; "project_id" ]);
  for i = 0 to 1999 do
    must
      (D.insert_classified fk_db "project"
         [ D.Text (Printf.sprintf "pr%04d" i);
           D.Text (String.make 200 'p') ])
  done;
  must (D.save_classified fk_db fk_file);
  let fkf = Filename.concat dir "fk-insert.duck" in
  copy_file fk_file fkf;
  let db = load_or_fail fkf in
  identical_rename fkf;
  check "identical rename fk child insert exact, orphan refused"
    (D.insert_classified db "permission"
       [ D.Text "perm1"; D.Text "pr0007" ]
     = Ok ()
    && (match
          D.insert_classified db "permission"
            [ D.Text "perm2"; D.Text "pr-missing" ]
        with
        | Error e -> contains e.D.message "FOREIGN KEY"
        | Ok () -> false)
    && save_err db fkf = None
    && D.table_row_count (load_or_fail fkf) "permission" = 1);
  (* phase289 re-pin: dump first touch still exact *)
  let _, db = fresh "dumprepin" in
  check "phase289 dump rebind re-pin"
    (match D.dump_db db with
     | Ok (_, total) -> total.D.dr_rows = n_rows + 3
     | Error _ -> false);
  (* negatives: different-content rename (same size,
     middle flip) refuses all five, file untouched *)
  let neg_cases =
    [ ("scan", base_file, fun db ->
         refused_msg
           (D.scan_list_by_classified db "t" "id" (key_of 7)
              (fun r -> Some r)
            |> Result.map ignore));
      ("p15_put", base_file, fun db ->
         refused_msg
           (D.p15_put_classified db "t"
              [ D.Text (key_of 7); D.Text "x"; D.Int 7L ]
              (same_key (key_of 7))));
      ("p15_insert", base_file, fun db ->
         refused_msg
           (D.p15_insert_classified db "t"
              [ D.Text "neg-new"; D.Text "x"; D.Int 1L ]
              (same_key "neg-new") "t.id"));
      ("event_sequence_put", es_file, fun db ->
         refused_msg
           (D.event_sequence_put_classified db "agg1" 9 None));
      ("fk_insert", fk_file, fun db ->
         refused_msg
           (D.insert_classified db "permission"
              [ D.Text "perm-neg"; D.Text "pr0007" ])) ]
  in
  List.iter
    (fun (tag, src, run) ->
      let file = Filename.concat dir ("neg-" ^ tag ^ ".duck") in
      copy_file src file;
      let db = load_or_fail file in
      let repl = file ^ ".repl" in
      copy_file src repl;
      flip_at repl ((Unix.stat src).Unix.st_size / 2);
      Unix.rename repl file;
      let mutated = read_file file in
      let res = run db in
      Printf.printf "bench290 neg %s refused=%b untouched=%b\n%!"
        tag res (read_file file = mutated);
      check ("different-content rename " ^ tag ^ " refused")
        (res && read_file file = mutated))
    neg_cases;
  (* negative: rename + external append refuses p15_put *)
  let app_file = Filename.concat dir "neg-append.duck" in
  copy_file base_file app_file;
  let app_db = load_or_fail app_file in
  let app_repl = app_file ^ ".repl" in
  copy_file base_file app_repl;
  let oc =
    open_out_gen [ Open_append; Open_binary ] 0o600 app_repl
  in
  output_string oc "external-append-bytes";
  close_out oc;
  Unix.rename app_repl app_file;
  check "rename+append p15_put refused"
    (refused_msg
       (D.p15_put_classified app_db "t"
          [ D.Text (key_of 7); D.Text "x"; D.Int 7L ]
          (same_key (key_of 7))));
  (* bound: FULL_DIGEST=off identical rename p15_put
     keeps the refusal *)
  let off_file = Filename.concat dir "off-put.duck" in
  copy_file base_file off_file;
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "off";
  let off_db = load_or_fail off_file in
  identical_rename off_file;
  let off_res =
    D.p15_put_classified off_db "t"
      [ D.Text (key_of 7); D.Text "x"; D.Int 7L ]
      (same_key (key_of 7))
  in
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  Printf.printf "bench290 off p15_put res=%s\n%!"
    (match off_res with
     | Ok () -> "Ok"
     | Error e -> "Error " ^ e.D.message);
  check "FULL_DIGEST=off identical rename p15_put refusal bound"
    (refused_msg off_res);
  (* cost A/B: p15_put plain vs after identical rename
     (one full-region hash on first touch), interleaved
     warmup 2 + measure 5 medians.  Also warm-loop cost:
     200 p15_put on an already-materialized table
     (maybe_rebind_for_table pays no stat when warm). *)
  let put_ab_run renamed rep =
    let file =
      Filename.concat dir
        (Printf.sprintf "put-ab-%b-%d.duck" renamed rep)
    in
    copy_file base_file file;
    let db = load_or_fail file in
    if renamed then identical_rename file;
    let t0 = Unix.gettimeofday () in
    let ok =
      D.p15_put_classified db "t"
        [ D.Text (key_of 7); D.Text "ab-body"; D.Int 7L ]
        (same_key (key_of 7))
      = Ok ()
    in
    let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Printf.printf "bench290 put ab renamed=%b rep%d ms=%.2f ok=%b\n%!"
      renamed rep ms ok;
    (ok, ms)
  in
  List.iter
    (fun rep ->
      ignore (put_ab_run false (100 + rep));
      ignore (put_ab_run true (100 + rep)))
    [ 0; 1 ];
  let put_plain = ref [] and put_renamed = ref [] in
  List.iter
    (fun rep ->
      put_plain := put_ab_run false rep :: !put_plain;
      put_renamed := put_ab_run true rep :: !put_renamed)
    [ 0; 1; 2; 3; 4 ];
  Printf.printf
    "bench290 put ab median plain=%.2f renamed=%.2f loadavg %s\n%!"
    (median (List.map snd !put_plain))
    (median (List.map snd !put_renamed))
    (loadavg ());
  check "p15_put exact x5 both arms, renamed median <300ms"
    (List.for_all fst (!put_plain @ !put_renamed)
    && median (List.map snd !put_renamed) < 300.0);
  let warm_file, warm_db = fresh "warmloop" in
  ignore warm_file;
  ignore
    (D.p15_put_classified warm_db "t"
       [ D.Text (key_of 7); D.Text "warm"; D.Int 7L ]
       (same_key (key_of 7)));
  let t0 = Unix.gettimeofday () in
  let warm_ok = ref true in
  for i = 0 to 199 do
    if
      D.p15_put_classified warm_db "t"
        [ D.Text (key_of (i mod 100));
          D.Text "warm-loop"; D.Int (Int64.of_int i) ]
        (same_key (key_of (i mod 100)))
      <> Ok ()
    then warm_ok := false
  done;
  let warm_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
  Printf.printf "bench290 warm p15_put x200 ms=%.2f ok=%b\n%!"
    warm_ms !warm_ok;
  check "warm p15_put loop x2000 exact" !warm_ok;
  ignore base_len;
  (* big base for load A/B guard *)
  let big_file = Filename.concat dir "big.duck" in
  let big_db = D.open_db () in
  must (D.create_table_classified big_db "t" [ "id"; "body" ]);
  must (D.create_table_classified big_db "s" [ "id"; "body" ]);
  let big_body = String.make 1024 'b' in
  for i = 0 to n_rows - 1 do
    must
      (D.insert_classified big_db "t"
         [ D.Text (key_of i); D.Text big_body ])
  done;
  must (D.save_classified big_db big_file);
  let big_len = (Unix.stat big_file).Unix.st_size in
  Printf.printf "bench290 big base_bytes=%d\n%!" big_len;
  check "big base above former full-digest cap"
    (big_len > 16 * 1024 * 1024);
  (* big identical rename fold-first rebind exact *)
  let big_fold_file = Filename.concat dir "big-fold.duck" in
  copy_file big_file big_fold_file;
  let big_fold_db = load_or_fail big_fold_file in
  identical_rename big_fold_file;
  check "big identical rename fold-first exact"
    (D.fold_rows_classified big_fold_db "t" 0 (fun a _ -> a + 1)
     = Ok n_rows);
  let big_ab_run mode rep =
    Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" mode;
    let file =
      Filename.concat dir
        (Printf.sprintf "big-ab-%s-%d.duck" mode rep)
    in
    copy_file big_file file;
    let t0 = Unix.gettimeofday () in
    let db = load_or_fail file in
    let load_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "big-ab-%s-%d" mode rep);
           D.Text "latency" ]);
    let t1 = Unix.gettimeofday () in
    let ok = save_err db file = None in
    let save_ms = (Unix.gettimeofday () -. t1) *. 1000.0 in
    Printf.printf
      "bench290 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
      mode rep load_ms save_ms ok;
    (ok, load_ms, save_ms)
  in
  List.iter
    (fun rep ->
      ignore (big_ab_run "off" (100 + rep));
      ignore (big_ab_run "on" (100 + rep)))
    [ 0; 1 ];
  let big_ab_off = ref [] and big_ab_on = ref [] in
  List.iter
    (fun rep ->
      big_ab_off := big_ab_run "off" rep :: !big_ab_off;
      big_ab_on := big_ab_run "on" rep :: !big_ab_on)
    [ 0; 1; 2; 3; 4 ];
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  Printf.printf
    "bench290 big ab median load off=%.2f on=%.2f save \
     off=%.2f on=%.2f loadavg %s\n%!"
    (median (List.map (fun (_, l, _) -> l) !big_ab_off))
    (median (List.map (fun (_, l, _) -> l) !big_ab_on))
    (median (List.map (fun (_, _, s) -> s) !big_ab_off))
    (median (List.map (fun (_, _, s) -> s) !big_ab_on))
    (loadavg ());
  check "big append save exact x5 both arms, on median <150ms"
    (List.for_all (fun (ok, _, _) -> ok)
       (!big_ab_off @ !big_ab_on)
    && median (List.map (fun (_, _, s) -> s) !big_ab_on)
       < 150.0);

  (* ---- guard: hot tree + fts_create vs sqlite rebuild ---- *)
  let search_count client name query =
    match Duck_serve.call client "fts_search" [ name; query; "100" ] with
    | Ok (n :: _) -> int_of_string_opt n
    | _ -> None
  in
  let hot_run rep =
    let file =
      Filename.concat dir (Printf.sprintf "hot-%d.duck" rep)
    in
    copy_file base_file file;
    let sock =
      Filename.concat dir (Printf.sprintf "hot-%d.sock" rep)
    in
    let pid =
      spawn file sock [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
    in
    ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let client = connect sock file in
    ignore (Duck_serve.call client "ping" []);
    let t0 = Unix.gettimeofday () in
    let created =
      Duck_serve.call client "fts_create"
        [ "t_fts"; "t"; "body"; "unicode61" ]
    in
    let create_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let t1 = Unix.gettimeofday () in
    let ok = search_count client "t_fts" phrase = Some 100 in
    let first_ms = (Unix.gettimeofday () -. t1) *. 1000.0 in
    let d_pss, d_hwm = split_of pid in
    let helpers = helpers_of file pid in
    let h_pss, h_hwm =
      List.fold_left
        (fun (ps, hw) hp ->
          let p, h = split_of hp in
          (ps + p, max hw h))
        (0, 0) helpers
    in
    let tree = d_pss + h_pss in
    Printf.printf
      "bench290 hot rep%d create_ms=%.1f first_ms=%.1f \
       tree_Pss=%dKiB daemon_Pss=%dKiB daemon_VmHWM=%dKiB \
       helper_Pss=%dKiB helper_VmHWM=%dKiB ok=%b\n%!"
      rep create_ms first_ms tree d_pss d_hwm h_pss h_hwm ok;
    Duck_serve.close_client client;
    kill_tree file pid;
    (created = Ok [] && ok, float_of_int tree, create_ms, first_ms)
  in
  let _warm = hot_run 100 in
  let hot_runs = List.map hot_run [ 0; 1; 2; 3; 4 ] in
  let hot_tree_med =
    median (List.map (fun (_, t, _, _) -> t) hot_runs)
  in
  let create_med =
    median (List.map (fun (_, _, c, _) -> c) hot_runs)
  in
  Printf.printf
    "bench290 hot median tree_Pss=%.0fKiB create_ms=%.1f \
     first_ms=%.1f loadavg %s\n%!"
    hot_tree_med create_med
    (median (List.map (fun (_, _, _, f) -> f) hot_runs))
    (loadavg ());
  check "hot create+search exact x5 (guard)"
    (List.for_all (fun (ok, _, _, _) -> ok) hot_runs);
  (* Pss is sharing-sensitive: same code measured
     25.1MiB in phase280's run and about 30.9MiB
     re-running phase280 in this environment, so the
     guard is a gross-regression bound, not the
     amplitude claim (which stays hanging) *)
  check "hot tree peak median under 40MiB budget (guard)"
    (hot_tree_med < 40960.0);
  (* sqlite rebuild oracle: same 20k bodies, WAL+FULL *)
  let bodies_tsv = Filename.concat dir "bodies.tsv" in
  let oc = open_out bodies_tsv in
  for i = 0 to n_rows - 1 do
    Printf.fprintf oc "%d\t%s\n" i (body_of i)
  done;
  close_out oc;
  let rebuild_py = Filename.concat dir "rebuild.py" in
  write_file rebuild_py
    "import sqlite3, sys, time, statistics, os\n\
     rows=[l.rstrip('\\n').split('\\t',1) for l in open(sys.argv[1],encoding='utf-8')]\n\
     times=[]\n\
     for rep in range(7):\n\
     \    p=sys.argv[2]+str(rep)+'.db'\n\
     \    for suf in ('','-wal','-shm'):\n\
     \        try: os.unlink(p+suf)\n\
     \        except OSError: pass\n\
     \    con=sqlite3.connect(p)\n\
     \    con.execute('PRAGMA journal_mode=WAL')\n\
     \    con.execute('PRAGMA synchronous=FULL')\n\
     \    con.execute('CREATE TABLE t(id TEXT, body TEXT, n INTEGER)')\n\
     \    con.executemany('INSERT INTO t VALUES (?,?,?)',[(f'k{int(i):08d}',b,int(i)) for i,b in rows])\n\
     \    con.commit()\n\
     \    t0=time.perf_counter()\n\
     \    con.execute(\"CREATE VIRTUAL TABLE ft USING fts5(body, content='t', content_rowid='rowid', tokenize='unicode61 remove_diacritics 1')\")\n\
     \    con.execute(\"INSERT INTO ft(ft) VALUES('rebuild')\")\n\
     \    con.commit()\n\
     \    times.append((time.perf_counter()-t0)*1000)\n\
     \    con.close()\n\
     print('sqlite_rebuild_median_ms=%.1f' % statistics.median(times[2:]))\n";
  let rcode, rout =
    run_capture
      [| "python3"; rebuild_py; bodies_tsv;
         Filename.concat dir "sq" |]
  in
  Printf.printf "bench290 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
    (String.trim rout) rcode create_med;
  check "sqlite rebuild oracle ran (guard)" (rcode = 0);

  (* ---- guard: checkpoint tail ---- *)
  let ckpt_file = Filename.concat dir "ckpt.duck" in
  copy_file base_file ckpt_file;
  let ckpt_sock = Filename.concat dir "ckpt.sock" in
  let ckpt_pid =
    spawn ckpt_file ckpt_sock
      [ "OPENCODE_DUCK_CHECKPOINT_BYTES=16384" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ckpt_sock));
  let lat_file w =
    Filename.concat dir (Printf.sprintf "ckpt-lat-%d.txt" w)
  in
  let writer_pids =
    List.init 8 (fun w ->
        match Unix.fork () with
        | 0 ->
            (match
               Duck_serve.connect_tagged ckpt_sock (Some ckpt_file)
             with
             | Duck_serve.Connected c ->
                 let ok = ref true in
                 let lats = ref [] in
                 for i = 0 to 49 do
                   let t0 = Unix.gettimeofday () in
                   (match
                      Duck_serve.call c "row_put"
                        [ "t";
                          "T" ^ Printf.sprintf "ckpt290-%d-%d" w i;
                          "T" ^ String.make 1000 'p';
                          "I" ^ string_of_int i ]
                    with
                    | Ok _ -> ()
                    | Error _ -> ok := false);
                   lats :=
                     (Unix.gettimeofday () -. t0) *. 1000.0 :: !lats
                 done;
                 let oc = open_out (lat_file w) in
                 List.iter
                   (fun ms -> Printf.fprintf oc "%.3f\n" ms)
                   !lats;
                 close_out oc;
                 Duck_serve.close_client c;
                 exit (if !ok then 0 else 1)
             | _ -> exit 2)
        | p -> p)
  in
  let writers_ok =
    List.for_all
      (fun p ->
        match Unix.waitpid [] p with
        | _, Unix.WEXITED 0 -> true
        | _ -> false)
      writer_pids
  in
  let ckpt_client = connect ckpt_sock ckpt_file in
  let stats_of () =
    match Duck_serve.call ckpt_client "commit_stats" [] with
    | Ok fields -> fields
    | Error _ -> []
  in
  let checkpoints_of stats =
    match stats with
    | _ :: _ :: _ :: c :: _ ->
        int_of_string_opt c |> Option.value ~default:0
    | _ -> 0
  in
  ignore
    (wait_until ~timeout_s:3.0 (fun () ->
         checkpoints_of (stats_of ()) > 0));
  Unix.sleepf 0.8;
  let ckpt_stats = stats_of () in
  let ckpt_bytes = (Unix.stat ckpt_file).Unix.st_size in
  Duck_serve.close_client ckpt_client;
  let lats =
    List.concat_map
      (fun w ->
        try
          read_file (lat_file w)
          |> String.split_on_char '\n'
          |> List.filter_map float_of_string_opt
        with Sys_error _ -> [])
      (List.init 8 (fun w -> w))
  in
  let sorted = Array.of_list (List.sort compare lats) in
  let pct q =
    if Array.length sorted = 0 then 0.0
    else
      sorted.(
        min (Array.length sorted - 1)
          (int_of_float (q *. float_of_int (Array.length sorted))))
  in
  let t0 = Unix.gettimeofday () in
  let reload_ok =
    match D.load_classified ckpt_file with
    | Ok _ -> true
    | Error _ -> false
  in
  let reload_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
  Printf.printf
    "bench290 checkpoint guard ok=%b n=%d p50_ms=%.1f \
     p95_ms=%.1f max_ms=%.1f checkpoints=%d file_bytes=%d \
     reload_ms=%.1f stats=%s loadavg %s\n%!"
    writers_ok (Array.length sorted) (pct 0.5) (pct 0.95)
    (pct 1.0) (checkpoints_of ckpt_stats) ckpt_bytes reload_ms
    (String.concat "," ckpt_stats) (loadavg ());
  kill_tree ckpt_file ckpt_pid;
  check "checkpoint guard writers acked+reload"
    (writers_ok && Array.length sorted = 400 && reload_ok);
  check "checkpoint guard fired" (checkpoints_of ckpt_stats > 0);

  (* ---- guard: CJK superset small sample ---- *)
  let corpus =
    [ (0, "database migration compiler cache database");
      (7, "数据库迁移工具 数据库");
      (17, "database 数据库 database 数据库");
      (19, "database 数据库迁移工具数据库系统迁移工具数据库系统");
      (20, "database 数据库");
      (21, "数据库迁移工具数据库系统迁移工具数据库系统迁移工具数据库系统");
      (22, "数据库") ]
  in
  let corpus_file = Filename.concat dir "corpus.duck" in
  let cdb = D.open_db () in
  must (D.create_table_classified cdb "docs" [ "id"; "body" ]);
  List.iter
    (fun (id, body) ->
      must
        (D.insert_classified cdb "docs"
           [ D.Int (Int64.of_int id); D.Text body ]))
    corpus;
  must (D.save_classified cdb corpus_file);
  (match
     Duck_fts.create_with_tokenizer cdb "docs_fts" "docs" "body"
       "unicode61"
   with
   | Ok _ -> ()
   | Error e -> failwith e.D.message);
  must (D.save_classified cdb corpus_file);
  let cmgr = Duck_fts.create_manager corpus_file in
  cmgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh cmgr cdb "docs_fts");
  let duck_ids query =
    match Duck_fts.search cmgr cdb "docs_fts" query 100 with
    | Ok (_, hits) ->
        List.map
          (fun (_, row) ->
            match row with
            | D.Int id :: _ -> Int64.to_int id
            | _ -> -1)
          hits
    | Error e -> failwith (query ^ ": " ^ e.D.message)
  in
  let corpus_tsv = Filename.concat dir "corpus.tsv" in
  write_file corpus_tsv
    (String.concat ""
       (List.map
          (fun (id, body) ->
            Printf.sprintf "%d\t%s\n" id
              (String.map
                 (fun c -> if c = '\t' || c = '\n' then ' ' else c)
                 body))
          corpus));
  let oracle_py = Filename.concat dir "oracle.py" in
  write_file oracle_py
    "import sqlite3, sys\n\
     con = sqlite3.connect(':memory:')\n\
     con.execute(\"CREATE VIRTUAL TABLE ft USING fts5(body, \
     tokenize='unicode61 remove_diacritics 1')\")\n\
     for line in open(sys.argv[1], encoding='utf-8'):\n\
     \    i, body = line.rstrip('\\n').split('\\t', 1)\n\
     \    con.execute('INSERT INTO ft(rowid, body) VALUES (?, ?)', \
     (int(i), body))\n\
     for q in ['数据库', 'database']:\n\
     \    rows = con.execute('SELECT rowid FROM ft WHERE ft \
     MATCH ? ORDER BY bm25(ft)', (q,)).fetchall()\n\
     \    print(q + '\\t' + ','.join(str(r[0]) for r in rows))\n";
  let ocode, oout =
    run_capture [| "python3"; oracle_py; corpus_tsv |]
  in
  Printf.printf "bench290 cjk oracle rc=%d\n%s%!" ocode oout;
  let oracle_ids q =
    String.split_on_char '\n' oout
    |> List.find_map (fun line ->
           match String.split_on_char '\t' line with
           | [ q'; ids ] when q' = q ->
               Some
                 (if ids = "" then []
                  else
                    String.split_on_char ',' ids
                    |> List.filter_map int_of_string_opt)
           | _ -> None)
  in
  (match oracle_ids "数据库" with
   | Some sqlite_ids ->
       Printf.printf "bench290 cjk guard duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "数据库")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk duck superset of sqlite (guard)"
         (List.for_all
            (fun id -> List.mem id (duck_ids "数据库"))
            sqlite_ids)
   | None -> check "cjk oracle present (guard)" false);
  (match oracle_ids "database" with
   | Some sqlite_ids ->
       Printf.printf
         "bench290 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);


  Printf.printf "phase290 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1

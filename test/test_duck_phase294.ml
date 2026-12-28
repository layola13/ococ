(* Phase 294: identical-rename rebind public
   first-touch sweep: kv get/scan/set/delete,
   update/delete_by_key, list_key_hashes /
   sync_hashes (incl. sync-first empty candidate),
   evict + checkpoint_evict, index_stats,
   import_rows, pragma user_version write,
   account_state_get, qualified get_row on an
   attached db renamed after attach -- all exact
   via already-wired entries (select_all /
   delete_where / base_fd / stale_base), no new
   wiring needed; different-content rename still
   refuses on kv/update/key-hash.  Phase291-293
   neighbours re-pinned.  Guard re-measures: hot
   tree Pss, fts_create vs sqlite rebuild,
   checkpoint tail, CJK superset, big load
   full-region hash.  Synthetic, warmup 2 +
   measure 5 medians where timed; ack fsync
   unchanged; PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase294.exe *)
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
      (Printf.sprintf "duck294-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench294 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase294 section present"
    (contains duck_doc "第二百九十四阶段");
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
  (match D.create_index db "t" "id" with Ok () -> () | Error e -> failwith e);
  (* domain tables for phase294 account_state/machine
     first-touch probes *)
  (match Duck_domain.machine_init db with
   | Ok () -> () | Error e -> failwith e);
  (match Duck_domain.account_state_init db with
   | Ok () -> () | Error e -> failwith e);
  must
    (D.insert_classified db "machine"
       [ D.Text "m1"; D.Null; D.Int 1L ]);
  must
    (D.insert_classified db "account_state"
       [ D.Int 1L; D.Null; D.Text "org-base" ]);
  (match D.kv_init db with Ok () -> () | Error e -> failwith e);
  must (D.kv_set_classified db ~now_ms:1000L "alpha" "va");
  must (D.kv_set_classified db ~now_ms:1000L "alpine" "vb");
  must (D.kv_set_classified db ~now_ms:1000L "beta" "vc");
  must (D.save_classified db base_file);
  Printf.printf "bench294 base_bytes=%d loadavg %s\n%!"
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
  (* ---- phase 291: fk_violations + index_cache
     snap_stale materialize rebind ---- *)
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
  Printf.printf "bench294 base_len=%d\n%!" base_len;
  let identical_rename file =
    let copy = file ^ ".copy294" in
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
  (* FK fixture: project/permission, one valid child and
     one orphan seeded with foreign_keys off *)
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
  must
    (D.insert_classified fk_db "permission"
       [ D.Text "perm-ok"; D.Text "pr0007" ]);
  ignore (D.pragma fk_db "foreign_keys" (Some "off"));
  must
    (D.insert_classified fk_db "permission"
       [ D.Text "perm-orphan"; D.Text "pr-missing" ]);
  ignore (D.pragma fk_db "foreign_keys" (Some "on"));
  must (D.save_classified fk_db fk_file);
  let fk_fresh tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file fk_file file;
    let db = load_or_fail file in
    identical_rename file;
    (file, db)
  in
  let pragma_texts = function
    | Ok rows ->
        Some
          (List.map
             (function
               | D.Pragma_text s -> s
               | D.Pragma_int n -> string_of_int n)
             rows)
    | Error _ -> None
  in
  (* foreign_key_check first touch exact: orphan reported *)
  let fkchk_file, db = fk_fresh "fkchk" in
  let fkchk_res = D.pragma db "foreign_key_check" None in
  Printf.printf "bench294 fkchk %s\n%!"
    (match pragma_texts fkchk_res with
     | Some lines -> String.concat " | " lines
     | None ->
         (match fkchk_res with
          | Error e -> "Error " ^ e.D.message
          | Ok _ -> "?"));
  check "identical rename foreign_key_check exact orphan"
    (match pragma_texts fkchk_res with
     | Some [ line ] ->
         contains line "permission.project_id"
         && contains line "pr-missing"
     | _ -> false);
  check "fkchk rebind then save lands"
    (save_err db fkchk_file = None
    && D.table_row_count (load_or_fail fkchk_file) "permission"
       = 2);
  (* integrity_check first touch exact (file walk + FK scan) *)
  let _, db = fk_fresh "integ" in
  let integ_res = D.pragma db "integrity_check" None in
  Printf.printf "bench294 integ %s\n%!"
    (match pragma_texts integ_res with
     | Some lines -> String.concat " | " lines
     | None ->
         (match integ_res with
          | Error e -> "Error " ^ e.D.message
          | Ok _ -> "?"));
  check "identical rename integrity_check exact orphan line"
    (match pragma_texts integ_res with
     | Some [ line ] -> contains line "pr-missing"
     | _ -> false);
  (* table-scoped foreign_key_check exact *)
  let _, db = fk_fresh "fkchk-tbl" in
  check "identical rename foreign_key_check(permission) exact"
    (match
       pragma_texts
         (D.pragma db "foreign_key_check" (Some "permission"))
     with
     | Some [ line ] -> contains line "pr-missing"
     | _ -> false);
  (* phase290 re-pin: p15_put first touch still exact *)
  let same_key k = function D.Text k' :: _ -> k' = k | _ -> false in
  let _, db = fresh "p15repin" in
  check "phase290 p15_put rebind re-pin"
    (D.p15_put_classified db "t"
       [ D.Text (key_of 7); D.Text "repin"; D.Int 7L ]
       (same_key (key_of 7))
     = Ok ());
  (* sync_rows after overlay insert (snap_stale, index
     cache cold) + identical rename: exact, save lands *)
  let sync_file = Filename.concat dir "sync.duck" in
  copy_file base_file sync_file;
  let db = load_or_fail sync_file in
  must
    (D.insert_classified db "t"
       [ D.Text "sync-extra"; D.Text "extra"; D.Int 1L ]);
  identical_rename sync_file;
  let sync_res =
    D.upsert_changed_rows_classified db "t" "id"
      [ [ D.Text (key_of 7); D.Text "sync-new-body"; D.Int 7L ];
        [ D.Text "sync-extra"; D.Text "extra"; D.Int 1L ] ]
  in
  Printf.printf "bench294 sync %s\n%!"
    (match sync_res with
     | Ok _ -> "Ok"
     | Error e -> "Error " ^ e.D.message);
  check "identical rename sync after insert exact, save lands"
    (match sync_res with Ok _ -> true | Error _ -> false)
  ;
  check "sync rebind save lands exact"
    (save_err db sync_file = None
    && (match
          D.lookup_by_classified (load_or_fail sync_file) "t" "id"
            (D.Text (key_of 7))
        with
        | Ok [ [ _; D.Text "sync-new-body"; D.Int 7L ] ] -> true
        | _ -> false)
    && D.table_row_count (load_or_fail sync_file) "t"
       = n_rows + 1);
  (* reindex after overlay insert + identical rename *)
  let reidx_file = Filename.concat dir "reidx.duck" in
  copy_file base_file reidx_file;
  let db = load_or_fail reidx_file in
  must
    (D.insert_classified db "t"
       [ D.Text "reidx-extra"; D.Text "extra"; D.Int 1L ]);
  identical_rename reidx_file;
  let reidx_res = D.reindex_classified db ~name:"t" () in
  Printf.printf "bench294 reindex %s\n%!"
    (match reidx_res with
     | Ok r ->
         Printf.sprintf "Ok rows=%d indexes=%s" r.D.reindex_rows
           (String.concat "," r.D.reindex_indexes)
     | Error e -> "Error " ^ e.D.message);
  check "identical rename reindex after insert exact, save lands"
    (match reidx_res with
     | Ok r -> r.D.reindex_rows = n_rows + 1
     | Error _ -> false)
  ;
  check "reindex rebind save lands exact"
    (save_err db reidx_file = None
    && D.table_row_count (load_or_fail reidx_file) "t"
       = n_rows + 1);
  (* negatives: different-content rename (same size,
     middle flip) refuses all three, file untouched *)
  let neg_cases =
    [ ( "fkchk",
        fk_file,
        (fun _db -> ()),
        fun db ->
          refused_msg (D.pragma db "foreign_key_check" None) );
      ( "integ",
        fk_file,
        (fun _db -> ()),
        fun db ->
          refused_msg (D.pragma db "integrity_check" None) );
      ( "sync",
        base_file,
        (fun db ->
          must
            (D.insert_classified db "t"
               [ D.Text "neg-extra"; D.Text "x"; D.Int 1L ])),
        fun db ->
          refused_msg
            (D.upsert_changed_rows_classified db "t" "id"
               [ [ D.Text (key_of 7); D.Text "x"; D.Int 7L ] ]
             |> Result.map ignore) );
      ( "reindex",
        base_file,
        (fun db ->
          must
            (D.insert_classified db "t"
               [ D.Text "neg-extra"; D.Text "x"; D.Int 1L ])),
        fun db ->
          refused_msg
            (D.reindex_classified db ~name:"t" ()
             |> Result.map ignore) ) ]
  in
  List.iter
    (fun (tag, src, prep, run) ->
      let file = Filename.concat dir ("neg-" ^ tag ^ ".duck") in
      copy_file src file;
      let db = load_or_fail file in
      prep db;
      let repl = file ^ ".repl" in
      copy_file src repl;
      flip_at repl ((Unix.stat src).Unix.st_size / 2);
      Unix.rename repl file;
      let mutated = read_file file in
      let res = run db in
      Printf.printf "bench294 neg %s refused=%b untouched=%b\n%!"
        tag res (read_file file = mutated);
      check ("different-content rename " ^ tag ^ " refused")
        (res && read_file file = mutated))
    neg_cases;
  (* negative: rename + external append refuses fkchk *)
  let app_file = Filename.concat dir "neg-append.duck" in
  copy_file fk_file app_file;
  let app_db = load_or_fail app_file in
  let app_repl = app_file ^ ".repl" in
  copy_file fk_file app_repl;
  let oc =
    open_out_gen [ Open_append; Open_binary ] 0o600 app_repl
  in
  output_string oc "external-append-bytes";
  close_out oc;
  Unix.rename app_repl app_file;
  check "rename+append foreign_key_check refused"
    (refused_msg (D.pragma app_db "foreign_key_check" None));
  (* bound: FULL_DIGEST=off identical rename fkchk keeps
     the refusal *)
  let off_file = Filename.concat dir "off-fkchk.duck" in
  copy_file fk_file off_file;
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "off";
  let off_db = load_or_fail off_file in
  identical_rename off_file;
  let off_res = D.pragma off_db "foreign_key_check" None in
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  Printf.printf "bench294 off fkchk res=%s\n%!"
    (match off_res with
     | Ok _ -> "Ok"
     | Error e -> "Error " ^ e.D.message);
  check "FULL_DIGEST=off identical rename fkchk refusal bound"
    (refused_msg off_res);

  (* ---- phase 294: account_state_set direct
     materialize in Duck_domain (unwired) + savepoint /
     attach / two-value / analyze neighbours ---- *)
  let fold_count db =
    D.fold_rows_classified db "t" 0 (fun a _ -> a + 1)
  in
  (* A: account_state_set first touch after identical
     rename (existing singleton row), save lands *)
  let as_file, as_db = fresh "acctset" in
  let as_res =
    Duck_domain.account_state_set_classified as_db None
      (Some "org-294")
  in
  Printf.printf "bench294 acctset %s\n%!"
    (match as_res with
     | Ok () -> "Ok"
     | Error e -> "Error " ^ e.D.message);
  check "identical rename account_state_set exact (phase294)"
    (as_res = Ok ());
  check "acctset rebind save lands exact"
    (save_err as_db as_file = None
    && Duck_domain.account_state_get_classified
         (load_or_fail as_file)
       = Ok (Some (None, Some "org-294")));
  (* A2: account_state_set on a file whose singleton row
     is absent (insert arm after materialize) *)
  let as2_file = Filename.concat dir "acctset2.duck" in
  copy_file base_file as2_file;
  let as2_db = load_or_fail as2_file in
  must
    (D.delete_where_classified as2_db "account_state"
       (fun _ -> true)
     |> Result.map ignore);
  must (D.save_classified as2_db as2_file);
  let as2_db = load_or_fail as2_file in
  identical_rename as2_file;
  check "identical rename acctset insert-arm exact"
    (Duck_domain.account_state_set_classified as2_db None
       (Some "org-294b")
     = Ok ()
    && save_err as2_db as2_file = None
    && Duck_domain.account_state_get_classified
         (load_or_fail as2_file)
       = Ok (Some (None, Some "org-294b")));
  (* A3: machine_set_key re-pin (map_rows path) *)
  let _, mk_db = fresh "machkey" in
  check "identical rename machine_set_key re-pin"
    (Duck_domain.machine_set_key_classified mk_db "m1"
       "key-294"
     = Ok ());
  (* B: nested savepoints around rename+read *)
  let b_file = Filename.concat dir "sp-nest.duck" in
  copy_file base_file b_file;
  let b_db = load_or_fail b_file in
  must (D.savepoint_classified b_db "outer");
  identical_rename b_file;
  check "nested sp read exact" (fold_count b_db = Ok n_rows);
  must (D.savepoint_classified b_db "inner");
  must
    (D.insert_classified b_db "t"
       [ D.Text "nest-temp"; D.Text "x"; D.Int 3L ]);
  must (D.rollback_to_classified b_db "inner");
  check "nested sp inner rollback exact"
    (fold_count b_db = Ok n_rows);
  must (D.rollback_to_classified b_db "outer");
  check "nested sp outer rollback exact"
    (fold_count b_db = Ok n_rows);
  must (D.release_classified b_db "outer");
  check "nested sp save lands"
    (save_err b_db b_file = None
    && D.table_row_count (load_or_fail b_file) "t" = n_rows);
  (* C: second identical rename inside same savepoint
     after a rollback *)
  let c_file = Filename.concat dir "sp-twice.duck" in
  copy_file base_file c_file;
  let c_db = load_or_fail c_file in
  must (D.savepoint_classified c_db "sp");
  identical_rename c_file;
  check "twice first read exact" (fold_count c_db = Ok n_rows);
  must (D.rollback_to_classified c_db "sp");
  check "twice rollback read exact" (fold_count c_db = Ok n_rows);
  identical_rename c_file;
  check "twice second rename read exact"
    (D.fold_rows_classified c_db "s" 0 (fun a _ -> a + 1)
     = Ok 3);
  must (D.rollback_to_classified c_db "sp");
  check "twice second rollback read exact"
    (fold_count c_db = Ok n_rows);
  must (D.release_classified c_db "sp");
  (* D: BEGIN rename read COMMIT read *)
  let d_file = Filename.concat dir "txn-commit.duck" in
  copy_file base_file d_file;
  let d_db = load_or_fail d_file in
  must (D.begin_transaction_classified d_db ());
  identical_rename d_file;
  check "txn commit read exact" (fold_count d_db = Ok n_rows);
  must (D.commit_transaction_classified d_db);
  check "txn post-commit read exact"
    (D.fold_rows_classified d_db "s" 0 (fun a _ -> a + 1)
     = Ok 3);
  (* E: attach inside transaction, rename attached,
     rollback, qualified read; detach after rename *)
  let e_att = Filename.concat dir "att-in-txn.duck" in
  let e_main = Filename.concat dir "att-main.duck" in
  copy_file base_file e_att;
  copy_file base_file e_main;
  let e_db = load_or_fail e_main in
  must (D.savepoint_classified e_db "sp");
  (match
     D.attach_db_classified e_db ~name:"aux" ~path:e_att ()
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  identical_rename e_att;
  let qualified_count () =
    match D.select_all_qualified_classified e_db "aux.t" with
    | Ok rows -> Ok (List.length rows)
    | Error e -> Error e
  in
  check "attach-in-txn read exact"
    (qualified_count () = Ok n_rows);
  must (D.rollback_to_classified e_db "sp");
  check "attach-in-txn rollback read exact"
    (qualified_count () = Ok n_rows);
  must (D.release_classified e_db "sp");
  identical_rename e_att;
  check "detach after identical rename flushes"
    (match D.detach_db_classified e_db ~name:"aux" with
     | Ok () -> true
     | Error e ->
         Printf.printf "bench294 detach %s\n%!" e.D.message;
         false);
  (* F: two db values on one file, independent rebind;
     first writer saves, second save refuses stale *)
  let f_file = Filename.concat dir "two-values.duck" in
  copy_file base_file f_file;
  let f_db1 = load_or_fail f_file in
  let f_db2 = load_or_fail f_file in
  identical_rename f_file;
  check "two values first rebind read exact"
    (fold_count f_db1 = Ok n_rows);
  check "two values second rebind read exact"
    (D.fold_rows_classified f_db2 "s" 0 (fun a _ -> a + 1)
     = Ok 3);
  must
    (D.insert_classified f_db1 "t"
       [ D.Text "two-extra"; D.Text "x"; D.Int 4L ]);
  check "two values first save lands"
    (save_err f_db1 f_file = None);
  must
    (D.insert_classified f_db2 "t"
       [ D.Text "two-stale"; D.Text "x"; D.Int 5L ]);
  let f_stale = save_err f_db2 f_file in
  Printf.printf "bench294 two-values stale save %s\n%!"
    (Option.value f_stale ~default:"Ok");
  check "two values second save refused stale"
    (f_stale <> None
    && D.table_row_count (load_or_fail f_file) "t"
       = n_rows + 1);
  (* G: analyze / explain first touch after rename *)
  let _, g_db = fresh "analyze" in
  let g_res = D.analyze_classified g_db ~table:"t" () in
  Printf.printf "bench294 analyze %s\n%!"
    (match g_res with
     | Ok stats ->
         String.concat ","
           (List.map
              (fun s ->
                Printf.sprintf "%s.%s rows=%d distinct=%d"
                  s.D.stat_table s.D.stat_column s.D.stat_rows
                  s.D.stat_distinct)
              stats)
     | Error e -> "Error " ^ e.D.message);
  check "identical rename analyze exact"
    (match g_res with
     | Ok [ s ] ->
         s.D.stat_rows = n_rows && s.D.stat_distinct = n_rows
     | _ -> false);
  let _, g2_db = fresh "explain" in
  check "identical rename explain exact"
    (match
       D.explain_query_plan_classified g2_db "t"
         ~column:"id" ()
     with
     | Ok p -> p.D.plan_table_rows = n_rows
     | Error _ -> false);
  (* H: index lookup inside savepoint, rollback, lookup *)
  let h_file = Filename.concat dir "sp-lookup.duck" in
  copy_file base_file h_file;
  let h_db = load_or_fail h_file in
  must (D.savepoint_classified h_db "sp");
  identical_rename h_file;
  let lookup7 () =
    D.lookup_by_classified h_db "t" "id" (D.Text (key_of 7))
  in
  check "sp lookup exact"
    (match lookup7 () with
     | Ok [ [ _; _; D.Int 7L ] ] -> true
     | _ -> false);
  must (D.rollback_to_classified h_db "sp");
  check "sp rollback lookup exact"
    (match lookup7 () with
     | Ok [ [ _; _; D.Int 7L ] ] -> true
     | _ -> false);
  must (D.release_classified h_db "sp");
  (* I negatives: different-content rename refuses
     account_state_set, file untouched *)
  let i_file = Filename.concat dir "neg-acctset.duck" in
  copy_file base_file i_file;
  let i_db = load_or_fail i_file in
  let i_repl = i_file ^ ".repl" in
  copy_file base_file i_repl;
  flip_at i_repl ((Unix.stat base_file).Unix.st_size / 2);
  Unix.rename i_repl i_file;
  let i_mutated = read_file i_file in
  check "different-content rename acctset refused"
    (refused_msg
       (Duck_domain.account_state_set_classified i_db None
          (Some "org-neg"))
    && read_file i_file = i_mutated);
  (* rename + external append refuses acctset *)
  let j_file = Filename.concat dir "neg-acctset-app.duck" in
  copy_file base_file j_file;
  let j_db = load_or_fail j_file in
  let j_repl = j_file ^ ".repl" in
  copy_file base_file j_repl;
  let oc =
    open_out_gen [ Open_append; Open_binary ] 0o600 j_repl
  in
  output_string oc "external-append-bytes";
  close_out oc;
  Unix.rename j_repl j_file;
  check "rename+append acctset refused"
    (refused_msg
       (Duck_domain.account_state_set_classified j_db None
          (Some "org-neg")));
  (* bound: FULL_DIGEST=off acctset keeps refusal *)
  let k_file = Filename.concat dir "off-acctset.duck" in
  copy_file base_file k_file;
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "off";
  let k_db = load_or_fail k_file in
  identical_rename k_file;
  let k_res =
    Duck_domain.account_state_set_classified k_db None
      (Some "org-off")
  in
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  Printf.printf "bench294 off acctset res=%s\n%!"
    (match k_res with
     | Ok () -> "Ok"
     | Error e -> "Error " ^ e.D.message);
  check "off acctset identical rename refusal bound"
    (refused_msg k_res);
  (* cost A/B: account_state_set plain vs after
     identical rename, interleaved warmup 2 + measure 5 *)
  let as_ab_run renamed rep =
    let file =
      Filename.concat dir
        (Printf.sprintf "as-ab-%b-%d.duck" renamed rep)
    in
    copy_file base_file file;
    let db = load_or_fail file in
    if renamed then identical_rename file;
    let t0 = Unix.gettimeofday () in
    let ok =
      Duck_domain.account_state_set_classified db None
        (Some "org-ab")
      = Ok ()
    in
    let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Printf.printf "bench294 as ab renamed=%b rep%d ms=%.2f ok=%b\n%!"
      renamed rep ms ok;
    (ok, ms)
  in
  List.iter
    (fun rep ->
      ignore (as_ab_run false (100 + rep));
      ignore (as_ab_run true (100 + rep)))
    [ 0; 1 ];
  let as_plain = ref [] and as_renamed = ref [] in
  List.iter
    (fun rep ->
      as_plain := as_ab_run false rep :: !as_plain;
      as_renamed := as_ab_run true rep :: !as_renamed)
    [ 0; 1; 2; 3; 4 ];
  Printf.printf
    "bench294 as ab median plain=%.2f renamed=%.2f loadavg %s\n%!"
    (median (List.map snd !as_plain))
    (median (List.map snd !as_renamed))
    (loadavg ());
  check "as ab exact x5 both arms, renamed median <300ms"
    (List.for_all fst (!as_plain @ !as_renamed)
    && median (List.map snd !as_renamed) < 300.0);

  (* cost A/B: foreign_key_check plain vs after identical
     rename (one full-region hash on first touch),
     interleaved warmup 2 + measure 5 medians *)
  let fk_ab_run renamed rep =
    let file =
      Filename.concat dir
        (Printf.sprintf "fk-ab-%b-%d.duck" renamed rep)
    in
    copy_file fk_file file;
    let db = load_or_fail file in
    if renamed then identical_rename file;
    let t0 = Unix.gettimeofday () in
    let ok =
      match pragma_texts (D.pragma db "foreign_key_check" None) with
      | Some [ line ] -> contains line "pr-missing"
      | _ -> false
    in
    let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Printf.printf "bench294 fk ab renamed=%b rep%d ms=%.2f ok=%b\n%!"
      renamed rep ms ok;
    (ok, ms)
  in
  List.iter
    (fun rep ->
      ignore (fk_ab_run false (100 + rep));
      ignore (fk_ab_run true (100 + rep)))
    [ 0; 1 ];
  let fk_plain = ref [] and fk_renamed = ref [] in
  List.iter
    (fun rep ->
      fk_plain := fk_ab_run false rep :: !fk_plain;
      fk_renamed := fk_ab_run true rep :: !fk_renamed)
    [ 0; 1; 2; 3; 4 ];
  Printf.printf
    "bench294 fk ab median plain=%.2f renamed=%.2f loadavg %s\n%!"
    (median (List.map snd !fk_plain))
    (median (List.map snd !fk_renamed))
    (loadavg ());
  check "fkchk exact x5 both arms, renamed median <300ms"
    (List.for_all fst (!fk_plain @ !fk_renamed)
    && median (List.map snd !fk_renamed) < 300.0);

  (* ---- phase 294: remaining public first-touch
     surfaces after identical rename ---- *)
  let _, db = fresh "kvget" in
  check "identical rename kv_get first touch exact"
    (D.kv_get_classified db "alpha" = Ok (Some "va"));
  let _, db = fresh "kvscan" in
  check "identical rename kv_scan_prefix first touch exact"
    (match D.kv_scan_prefix_classified db "alp" with
     | Ok rows -> List.length rows = 2
     | Error _ -> false);
  let kv_file, db = fresh "kvset" in
  check "identical rename kv_set existing+new exact"
    (D.kv_set_classified db ~now_ms:2000L "alpha" "va2" = Ok ()
     && D.kv_set_classified db ~now_ms:2000L "gamma" "vd" = Ok ()
     && save_err db kv_file = None
     && D.kv_get_classified (load_or_fail kv_file) "alpha"
        = Ok (Some "va2")
     && D.kv_get_classified (load_or_fail kv_file) "gamma"
        = Ok (Some "vd"));
  let kvd_file, db = fresh "kvdel" in
  check "identical rename kv_delete first touch exact"
    (match D.kv_delete_classified db "beta" with
     | Ok _ ->
         save_err db kvd_file = None
         && D.kv_get_classified (load_or_fail kvd_file) "beta"
            = Ok None
     | Error _ -> false);
  let upd_file, db = fresh "updkey" in
  check "identical rename update_by_key first touch exact"
    (D.update_by_key_classified db "t" "id" (D.Text (key_of 7))
       (fun _ -> [ D.Text (key_of 7); D.Text "replaced294"; D.Int 7L ])
     = Ok 1
     && save_err db upd_file = None
     && (match
           D.lookup_by_classified (load_or_fail upd_file) "t" "id"
             (D.Text (key_of 7))
         with
         | Ok [ [ _; D.Text "replaced294"; _ ] ] -> true
         | _ -> false));
  let del_file, db = fresh "delkey" in
  check "identical rename delete_by_key first touch exact"
    (D.delete_by_key_classified db "t" "id" (D.Text (key_of 8))
     = Ok 1
     && save_err db del_file = None
     && D.table_row_count (load_or_fail del_file) "t" = n_rows - 1);
  let _, db = fresh "keyhash" in
  check "identical rename list_key_hashes first touch exact"
    (match D.list_key_hashes_classified db "t" "id" with
     | Ok pairs -> List.length pairs = n_rows
     | Error _ -> false);
  let _, db = fresh "synchash" in
  check "identical rename sync_hashes first touch exact"
    (match D.list_key_hashes_classified db "t" "id" with
     | Error _ -> false
     | Ok pairs ->
         (* second call on same db after list; the
            sync-first shape is probed below *)
         (match D.sync_hashes_classified db "t" "id" pairs with
          | Ok r ->
              r.D.unchanged_count = n_rows
              && r.D.added_keys = [] && r.D.modified_keys = []
              && r.D.deleted_keys = []
          | Error _ -> false));
  let _, db = fresh "synchash-first" in
  check "identical rename sync_hashes empty-candidate first exact"
    (match D.sync_hashes_classified db "t" "id" [] with
     | Ok r ->
         List.length r.D.deleted_keys = n_rows
         && r.D.unchanged_count = 0
     | Error _ -> false);
  let ev_file, db = fresh "evict" in
  check "identical rename evict+checkpoint_evict exact"
    (D.evict_tables db >= 0
     && (match
           D.checkpoint_evict_classified db ev_file
             ~threshold_bytes:0
         with
         | Ok _ -> true
         | Error _ -> false)
     && fold_count db = Ok n_rows);
  let _, db = fresh "idxstats" in
  check "identical rename index_stats first touch exact"
    (ignore (D.index_stats db); fold_count db = Ok n_rows);
  let imp_file, db = fresh "importrows" in
  check "identical rename import_rows first touch exact"
    (D.import_rows db "s"
       [ [ D.Text "s9"; D.Text "imported294" ] ]
     = Ok ()
     && save_err db imp_file = None
     && D.table_row_count (load_or_fail imp_file) "s" = 4);
  let _, db = fresh "pragma-uv" in
  check "identical rename pragma user_version write exact"
    (match D.pragma db "user_version" (Some "7") with
     | Ok _ -> (
         match D.pragma db "user_version" None with
         | Ok rows -> pragma_texts (Ok rows) = Some [ "7" ]
         | Error _ -> false)
     | Error _ -> false);
  let _, db = fresh "acctget" in
  check "identical rename account_state_get first touch exact"
    (match Duck_domain.account_state_get_classified db with
     | Ok (Some _) -> true
     | _ -> false);
  (* qualified first touch via attached main *)
  let q_att = Filename.concat dir "q-att.duck" in
  copy_file base_file q_att;
  let q_main = Filename.concat dir "q-main.duck" in
  copy_file base_file q_main;
  let q_db = load_or_fail q_main in
  (match
     D.attach_db_classified q_db ~name:"aux" ~path:q_att ()
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  identical_rename q_att;
  check "identical rename qualified get_row first touch exact"
    (match
       D.get_row_qualified_classified q_db "aux.t"
         [ ("id", D.Text (key_of 3)) ]
     with
     | Ok (Some _) -> true
     | _ -> false);
  (* negatives: different-content rename on kv/update *)
  let neg294 tag run =
    let file = Filename.concat dir ("neg294-" ^ tag ^ ".duck") in
    copy_file base_file file;
    let db = load_or_fail file in
    let repl = file ^ ".repl" in
    copy_file file repl;
    flip_at repl (base_len / 2);
    Unix.rename repl file;
    let mutated = read_file file in
    let refused =
      match run db with
      | Error e -> contains e.D.message "replaced under us"
      | Ok _ -> false
    in
    check ("different-content rename " ^ tag ^ " refused, file intact")
      (refused && read_file file = mutated)
  in
  neg294 "kvget" (fun db ->
      Result.map ignore (D.kv_get_classified db "alpha"));
  neg294 "updkey" (fun db ->
      Result.map ignore
        (D.update_by_key_classified db "t" "id"
           (D.Text (key_of 7))
           (fun _ ->
             [ D.Text (key_of 7); D.Text "x"; D.Int 7L ])));
  neg294 "keyhash" (fun db ->
      Result.map ignore (D.list_key_hashes_classified db "t" "id"));
  (* A/B: kv_get first touch plain vs renamed *)
  let kv_ab_run renamed rep =
    let file =
      Filename.concat dir
        (Printf.sprintf "kvab-%b-%d.duck" renamed rep)
    in
    copy_file base_file file;
    let db = load_or_fail file in
    if renamed then identical_rename file;
    let t0 = Unix.gettimeofday () in
    let ok = D.kv_get_classified db "alpha" = Ok (Some "va") in
    let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    (ok, ms)
  in
  let kv_plain = ref [] and kv_renamed = ref [] in
  for rep = 0 to 6 do
    kv_plain := kv_ab_run false rep :: !kv_plain;
    kv_renamed := kv_ab_run true rep :: !kv_renamed
  done;
  let kv_plain5 = List.filteri (fun i _ -> i < 5) !kv_plain in
  let kv_renamed5 = List.filteri (fun i _ -> i < 5) !kv_renamed in
  Printf.printf
    "bench294 kv ab median plain=%.2f renamed=%.2f loadavg %s\n%!"
    (median (List.map snd kv_plain5))
    (median (List.map snd kv_renamed5))
    (loadavg ());
  check "kv exact x5 both arms, renamed median <300ms"
    (List.for_all fst (kv_plain5 @ kv_renamed5)
     && median (List.map snd kv_renamed5) < 300.0);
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
  Printf.printf "bench294 big base_bytes=%d\n%!" big_len;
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
      "bench294 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench294 big ab median load off=%.2f on=%.2f save \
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
      "bench294 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench294 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench294 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt291-%d-%d" w i;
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
    "bench294 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench294 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench294 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench294 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);


  Printf.printf "phase294 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1

(* Phase 281: same-size replacement detection +
   list bound tied to the row cap; guards re-measured.
   [stale_base] now compares a retained head/tail
   digest (first/last 4096 bytes of the base region)
   when the size still matches: a same-size
   different-content replacement touching head or
   tail (rename or in-place, mtime restored or not)
   is refused with the journal retained, an identical
   copy renamed over the base keeps phase-150
   semantics, and a middle-only same-size rewrite of
   a >8KiB base stays the stated bound (pinned, not
   hidden).  The list/stream spool bound is
   [D.max_rows] itself, so no existing table's list
   can exceed it -- the over-bound locked fallback is
   unreachable while the cap stands (pinned at the
   cap under a transaction hold).  Guard re-measures
   (print, wide gates): hot tree Pss, fts_create vs
   sqlite rebuild, checkpoint tail, CJK superset.
   Synthetic 20000-row shape, warmup 2 + measure 5
   medians where timed; ack fsync unchanged; PIE.
   Needs binaries built: dune build -j 2
   bin/duck_main.exe bin/duck_reader_main.exe
   test/test_duck_phase281.exe *)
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
      (Printf.sprintf "duck281-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench281 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase281 section present"
    (contains duck_doc "第二百八十一阶段");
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
  Printf.printf "bench281 base_bytes=%d loadavg %s\n%!"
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
  let row_get c table key =
    Duck_serve.call c "row_get" [ table; "1"; "id"; "T" ^ key ]
  in
  let async_call c op args =
    let res = ref None in
    let t0 = Unix.gettimeofday () in
    let th =
      Thread.create
        (fun () ->
          let r = Duck_serve.call c op args in
          res := Some (r, (Unix.gettimeofday () -. t0) *. 1000.0))
        ()
    in
    (th, res)
  in
  let await ?(timeout_s = 8.0) (th, res) =
    if wait_until ~timeout_s (fun () -> !res <> None) then begin
      Thread.join th;
      !res
    end
    else None
  in
  let list_total = function
    | Some (Ok (total :: _), _) -> int_of_string_opt total
    | _ -> None
  in
  let list_has key = function
    | Some (Ok (_ :: _ :: cells), _) -> List.mem ("T" ^ key) cells
    | _ -> false
  in


  (* ---- (1) same-size replacement digest matrix ---- *)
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
  let stale_case ?(same_db_retry = true) tag mutate =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file base_file file;
    let orig = read_file file in
    let db =
      match D.load_classified file with
      | Ok db -> db
      | Error e -> failwith e.D.message
    in
    mutate file orig;
    let mutated = read_file file in
    must
      (D.insert_classified db "s"
         [ D.Text ("stale-" ^ tag); D.Text "journal retained" ]);
    let err = save_err db file in
    let refused =
      match err with
      | Some m -> contains m "replaced under us"
      | None -> false
    in
    let untouched = read_file file = mutated in
    (* journal retained: restore the acked bytes; the
       same db value saves where the inode survived
       (in-place cases), and reload+retry lands the row
       exactly once in every case *)
    write_file file orig;
    let retry_ok =
      if same_db_retry then save_err db file = None
      else
        match D.load_classified file with
        | Ok db2 ->
            must
              (D.insert_classified db2 "s"
                 [ D.Text ("stale-" ^ tag);
                   D.Text "journal retained" ]);
            save_err db2 file = None
        | Error _ -> false
    in
    let landed =
      match D.load_classified file with
      | Ok db2 ->
          D.table_row_count db2 "s" = 4
          && D.table_row_count db2 "t" = n_rows
      | Error _ -> false
    in
    Printf.printf
      "bench281 stale %s refused=%b untouched=%b retry=%b \
       landed=%b err=%s\n%!"
      tag refused untouched retry_ok landed
      (Option.value err ~default:"-");
    check ("same-size " ^ tag ^ " refused, journal retained")
      (refused && untouched && retry_ok && landed)
  in
  stale_case "tail-inplace" (fun file orig ->
      flip_at file (String.length orig - 1));
  stale_case "head-inplace" (fun file _ -> flip_at file 100);
  stale_case ~same_db_retry:false "tail-rename" (fun file orig ->
      let repl = file ^ ".repl" in
      write_file repl orig;
      flip_at repl (String.length orig - 1);
      Unix.rename repl file);
  stale_case "mtime-restored" (fun file orig ->
      let st = Unix.stat file in
      flip_at file (String.length orig - 1);
      Unix.utimes file st.Unix.st_atime st.Unix.st_mtime);
  (* identical copy renamed over the base: phase-150
     semantics kept (digest identical, save lands) *)
  let idem_file = Filename.concat dir "idem.duck" in
  copy_file base_file idem_file;
  let idem_db =
    match D.load_classified idem_file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  let idem_copy = idem_file ^ ".copy" in
  copy_file idem_file idem_copy;
  Unix.rename idem_copy idem_file;
  must
    (D.insert_classified idem_db "s"
       [ D.Text "idem-281"; D.Text "identical copy" ]);
  let idem_err = save_err idem_db idem_file in
  Printf.printf "bench281 idem lazy err=%s\n%!"
    (Option.value idem_err ~default:"-");
  (* the digest passes an identical copy (stale_base
     does not refuse it as different-content); a lazy
     loaded db then meets the pre-281 segment inode
     guard on rewrite and refuses classified, file
     untouched, reload+retry lands *)
  let idem_retry =
    match D.load_classified idem_file with
    | Ok db2 ->
        must
          (D.insert_classified db2 "s"
             [ D.Text "idem-281"; D.Text "identical copy" ]);
        save_err db2 idem_file = None
        && D.table_row_count db2 "s" = 4
    | Error _ -> false
  in
  check "identical copy: digest passes, lazy guard refuses, retry lands"
    ((match idem_err with
      | Some m -> contains m "expected inode"
      | None -> false)
    && idem_retry);
  (* resident db (created+saves by this value): the
     phase-150 identical-copy save lands directly *)
  let res_file = Filename.concat dir "resident.duck" in
  let res_db = D.open_db () in
  must (D.create_table_classified res_db "s" [ "id"; "body" ]);
  must
    (D.insert_classified res_db "s"
       [ D.Text "r0"; D.Text "resident" ]);
  must (D.save_classified res_db res_file);
  let res_copy = res_file ^ ".copy" in
  copy_file res_file res_copy;
  Unix.rename res_copy res_file;
  must
    (D.insert_classified res_db "s"
       [ D.Text "r1"; D.Text "identical copy" ]);
  check "identical copy rename saves resident db (phase150)"
    (save_err res_db res_file = None
    &&
    match D.load_classified res_file with
    | Ok db2 -> D.table_row_count db2 "s" = 2
    | Error _ -> false);
  (* digest chain across own appends, then external flip *)
  let chain_file = Filename.concat dir "chain.duck" in
  copy_file base_file chain_file;
  let chain_db =
    match D.load_classified chain_file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  let chain_ok = ref true in
  for i = 0 to 4 do
    must
      (D.insert_classified chain_db "s"
         [ D.Text (Printf.sprintf "chain-%d" i);
           D.Text "own append" ]);
    if save_err chain_db chain_file <> None then
      chain_ok := false
  done;
  flip_at chain_file
    ((Unix.stat chain_file).Unix.st_size - 1);
  must
    (D.insert_classified chain_db "s"
       [ D.Text "chain-late"; D.Text "must refuse" ]);
  check "own appends refresh digest, external flip refused"
    (!chain_ok
    &&
    match save_err chain_db chain_file with
    | Some m -> contains m "replaced under us"
    | None -> false);
  (* middle-only same-size rewrite: phase 281 stated
     bound under head/tail windows; phase 282 hashes
     the whole base region at/below the cap and
     refuses it.  The off arm keeps the old bound
     pinned (record and verify both windows). *)
  let mid_file = Filename.concat dir "mid.duck" in
  copy_file base_file mid_file;
  let mid_len = (Unix.stat mid_file).Unix.st_size in
  let mid_db =
    match D.load_classified mid_file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  flip_at mid_file (mid_len / 2);
  must
    (D.insert_classified mid_db "s"
       [ D.Text "mid-281"; D.Text "bound pin" ]);
  Printf.printf "bench281 stale middle bound base_bytes=%d\n%!"
    mid_len;
  check "middle-only same-size rewrite refused (phase282 full digest)"
    (mid_len > 8192
    &&
    match save_err mid_db mid_file with
    | Some m -> contains m "replaced under us"
    | None -> false);
  let mid_off_file = Filename.concat dir "mid-off.duck" in
  copy_file base_file mid_off_file;
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "off";
  let mid_off_db =
    match D.load_classified mid_off_file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  flip_at mid_off_file (mid_len / 2);
  must
    (D.insert_classified mid_off_db "s"
       [ D.Text "mid-off-281"; D.Text "bound pin" ]);
  let mid_off_err = save_err mid_off_db mid_off_file in
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  check "middle-only rewrite is the off-arm stated bound"
    (mid_off_err = None);
  (* daemon: external same-size tail flip while idle must
     not ack a write over the flipped bytes *)
  let dfile = Filename.concat dir "daemon-stale.duck" in
  copy_file base_file dfile;
  let dsock = Filename.concat dir "daemon-stale.sock" in
  let dpid = spawn dfile dsock [] in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dsock));
  let dclient = connect dsock dfile in
  ignore (Duck_serve.call dclient "ping" []);
  check "daemon pre-flip exact"
    (row_get dclient "t" (key_of 7)
     = Ok [ "1"; "3"; "T" ^ key_of 7; "T" ^ body_of 7; "I7" ]);
  flip_at dfile ((Unix.stat dfile).Unix.st_size - 1);
  let flipped = read_file dfile in
  let put_res =
    Duck_serve.call dclient "row_put"
      [ "s"; "Tdaemon-stale-281"; "Tmust not ack"; ]
  in
  Printf.printf "bench281 daemon stale put=%s\n%!"
    (match put_res with
     | Ok _ -> "Ok"
     | Error e -> "Error " ^ e.D.message);
  check "daemon does not ack over same-size flip"
    (put_res <> Ok [] && read_file dfile = flipped);
  Duck_serve.close_client dclient;
  kill_tree dfile dpid;
  (* embedded append-save latency guard (digest check on
     the save path): warmup 2 + measure 5, median *)
  let save_run rep =
    let file =
      Filename.concat dir (Printf.sprintf "save-%d.duck" rep)
    in
    copy_file base_file file;
    let db =
      match D.load_classified file with
      | Ok db -> db
      | Error e -> failwith e.D.message
    in
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "save-%d" rep);
           D.Text "latency guard" ]);
    let t0 = Unix.gettimeofday () in
    let ok = save_err db file = None in
    let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Printf.printf "bench281 save rep%d ms=%.2f ok=%b\n%!" rep
      ms ok;
    (ok, ms)
  in
  ignore (List.map save_run [ 100; 101 ]);
  let save_runs = List.map save_run [ 0; 1; 2; 3; 4 ] in
  let save_med = median (List.map snd save_runs) in
  Printf.printf "bench281 save median ms=%.2f loadavg %s\n%!"
    save_med (loadavg ());
  check "append save exact x5, median <150ms (guard)"
    (List.for_all fst save_runs && save_med < 150.0);

  (* ---- (2) list bound = row cap, pinned at the cap ---- *)
  check "row cap is the list spool bound" (D.max_rows = 262144);
  let cap_file = Filename.concat dir "cap.duck" in
  let cap_db = D.open_db () in
  must (D.create_table_classified cap_db "c" [ "id"; "body" ]);
  must (D.create_table_classified cap_db "s" [ "id"; "body" ]);
  let cap_rows =
    List.init D.max_rows (fun i ->
        [ D.Text (Printf.sprintf "c%06d" i); D.Text "x" ])
  in
  (match D.import_rows cap_db "c" cap_rows with
   | Ok () -> ()
   | Error m -> failwith m);
  check "table at cap exact"
    (D.table_row_count cap_db "c" = D.max_rows);
  check "one row over cap refused"
    (match
       D.insert_classified cap_db "c"
         [ D.Text "over"; D.Text "x" ]
     with
     | Error e -> contains e.D.message "over 262144 rows"
     | Ok () -> false);
  must (D.save_classified cap_db cap_file);
  Printf.printf "bench281 cap base_bytes=%d loadavg %s\n%!"
    (Unix.stat cap_file).Unix.st_size (loadavg ());
  let cap_sock = Filename.concat dir "cap.sock" in
  let cap_pid = spawn cap_file cap_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists cap_sock));
  let cap_holder = connect cap_sock cap_file in
  let cap_reader = connect cap_sock cap_file in
  ignore (Duck_serve.call cap_holder "ping" []);
  ignore (Duck_serve.call cap_reader "ping" []);
  ignore
    (Duck_serve.call cap_reader "row_list" [ "c" ]
     |> Result.map ignore);
  ignore (Duck_serve.call cap_holder "begin" []);
  ignore
    (Duck_serve.call cap_holder "row_put"
       [ "s"; "Tcap-uncommitted"; "Tx" ]);
  let cap_t0 = Unix.gettimeofday () in
  let cap_pending = async_call cap_reader "row_list" [ "c" ] in
  (* fold of 262144 rows itself takes >400ms, so the
     queue test is completion while the holder still
     holds, not a fixed sleep *)
  let cap_done_holding =
    wait_until ~timeout_s:10.0
      (fun () -> !(snd cap_pending) <> None)
  in
  let cap_blocked = not cap_done_holding in
  ignore (Duck_serve.call cap_holder "rollback" []);
  let cap_res = await ~timeout_s:30.0 cap_pending in
  let cap_ms = (Unix.gettimeofday () -. cap_t0) *. 1000.0 in
  Printf.printf
    "bench281 cap list blocked=%b ms=%.1f total=%s\n%!"
    cap_blocked cap_ms
    (match list_total cap_res with
     | Some n -> string_of_int n
     | None -> "-");
  check "list at row cap bypasses txn hold, pre-txn exact"
    ((not cap_blocked)
    && list_total cap_res = Some D.max_rows
    && not (list_has "cap-uncommitted" cap_res)
    && list_has "c000007" cap_res);
  Duck_serve.close_client cap_holder;
  Duck_serve.close_client cap_reader;
  kill_tree cap_file cap_pid;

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
      "bench281 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench281 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench281 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt281-%d-%d" w i;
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
    "bench281 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench281 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench281 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench281 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);


  Printf.printf "phase281 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1

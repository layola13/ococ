(* Phase 287: identical-copy rename over a
   lazy-loaded base rebinds instead of refusing.
   Phase 283 pinned the bound: the segmented digest
   proves the replacement carries the exact acked
   bytes (stale_base passes) but the lazy segment fd
   inode guard refused the snapshot rewrite, forcing
   reload.  Now a digest-proven identical rename
   rebinds base_ino + table snapshot/base-layout
   descriptors + overlay refs to the new inode
   (hash through the opened fd, so the proof binds
   to the inode adopted), and save/compact/checkpoint
   and db-aware lazy reads land on the same db value.
   Different-content rename, external append, torn
   tail and FULL_DIGEST=off keep the refusal.
   Phase-286 write-entry sweep and guard re-measures
   re-pinned below: hot tree Pss, fts_create vs
   sqlite rebuild, checkpoint tail, CJK superset,
   big load full-region hash.  Synthetic shapes,
   warmup 2 + measure 5 medians where timed; ack
   fsync unchanged; PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase287.exe *)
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
      (Printf.sprintf "duck287-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench287 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase287 section present"
    (contains duck_doc "第二百八十七阶段");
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
  Printf.printf "bench287 base_bytes=%d loadavg %s\n%!"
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
  (* ---- (1) same-size middle rewrite: full digest ---- *)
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
  Printf.printf "bench287 base_len=%d former_cap=16777216\n%!"
    base_len;
  check "synthetic base small shape (under former cap)"
    (base_len > 8192 && base_len <= 16 * 1024 * 1024);
  (* middle offsets across the region, in-place: every
     one refused, file untouched, journal retained
     (restore acked bytes, same db value lands) *)
  List.iter
    (fun (tag, off) ->
      let file = Filename.concat dir (tag ^ ".duck") in
      copy_file base_file file;
      let orig = read_file file in
      let db = load_or_fail file in
      flip_at file off;
      let mutated = read_file file in
      must
        (D.insert_classified db "s"
           [ D.Text ("mid-" ^ tag); D.Text "journal retained" ]);
      let err = save_err db file in
      let refused =
        match err with
        | Some m -> contains m "replaced under us"
        | None -> false
      in
      let untouched = read_file file = mutated in
      write_file file orig;
      let retry = save_err db file = None in
      let landed =
        let db2 = load_or_fail file in
        D.table_row_count db2 "s" = 4
        && D.table_row_count db2 "t" = n_rows
      in
      Printf.printf
        "bench287 middle %s off=%d refused=%b untouched=%b \
         retry=%b landed=%b\n%!"
        tag off refused untouched retry landed;
      check ("middle flip " ^ tag ^ " refused, journal retained")
        (refused && untouched && retry && landed))
    [ ("mid-eighth", base_len / 8);
      ("mid-quarter", base_len / 4 + 12345);
      ("mid-three-eighth", 3 * base_len / 8);
      ("mid-half", base_len / 2);
      ("mid-five-eighth", 5 * base_len / 8);
      ("mid-three-quarter", 3 * base_len / 4 + 999);
      ("mid-seven-eighth", 7 * base_len / 8) ];
  (* middle flip via rename replacement + mtime restored *)
  let ren_file = Filename.concat dir "mid-rename.duck" in
  copy_file base_file ren_file;
  let ren_db = load_or_fail ren_file in
  let ren_st = Unix.stat ren_file in
  let repl = ren_file ^ ".repl" in
  copy_file base_file repl;
  flip_at repl (base_len / 2);
  Unix.utimes repl ren_st.Unix.st_atime ren_st.Unix.st_mtime;
  Unix.rename repl ren_file;
  let ren_mutated = read_file ren_file in
  must
    (D.insert_classified ren_db "s"
       [ D.Text "mid-rename"; D.Text "must refuse" ]);
  check "middle flip rename+mtime-restored refused, untouched"
    ((match save_err ren_db ren_file with
      | Some m -> contains m "replaced under us"
      | None -> false)
    && read_file ren_file = ren_mutated);
  (* identical copy renamed over the base still passes
     the digest (phase-150 semantics, resident db) *)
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
    && D.table_row_count (load_or_fail res_file) "s" = 2);
  (* own appends refresh the full digest, then an
     external middle flip is refused *)
  let chain_file = Filename.concat dir "chain.duck" in
  copy_file base_file chain_file;
  let chain_db = load_or_fail chain_file in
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
    ((Unix.stat chain_file).Unix.st_size / 2);
  must
    (D.insert_classified chain_db "s"
       [ D.Text "chain-late"; D.Text "must refuse" ]);
  check "own appends refresh digest, external middle flip refused"
    (!chain_ok
    &&
    match save_err chain_db chain_file with
    | Some m -> contains m "replaced under us"
    | None -> false);
  (* off arm: phase-281 head/tail windows, middle bound
     pinned (record and verify both off) *)
  let off_file = Filename.concat dir "mid-off.duck" in
  copy_file base_file off_file;
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "off";
  let off_db = load_or_fail off_file in
  flip_at off_file (base_len / 2);
  must
    (D.insert_classified off_db "s"
       [ D.Text "mid-off"; D.Text "bound pin" ]);
  let off_err = save_err off_db off_file in
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  check "middle flip is the off-arm stated bound" (off_err = None);
  (* daemon: external middle flip while idle must not
     ack a write over the flipped bytes *)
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
  flip_at dfile (base_len / 2);
  let flipped = read_file dfile in
  let put_res =
    Duck_serve.call dclient "row_put"
      [ "s"; "Tdaemon-stale-287"; "Tmust not ack" ]
  in
  Printf.printf "bench287 daemon stale put=%s\n%!"
    (match put_res with
     | Ok _ -> "Ok"
     | Error e -> "Error " ^ e.D.message);
  check "daemon does not ack over middle flip"
    (put_res <> Ok [] && read_file dfile = flipped);
  Duck_serve.close_client dclient;
  kill_tree dfile dpid;
  (* attached schema: middle flip of the attached file
     refused on save_schema, attached bytes untouched *)
  let att_main = Filename.concat dir "att-main.duck" in
  let att_file = Filename.concat dir "att.duck" in
  copy_file base_file att_file;
  let att_db = D.open_db () in
  must (D.create_table_classified att_db "s" [ "id"; "body" ]);
  must (D.save_classified att_db att_main);
  (match
     D.attach_db_classified att_db ~name:"aux" ~path:att_file ()
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  flip_at att_file (base_len / 2);
  let att_mutated = read_file att_file in
  let att_err =
    match D.save_schema_classified att_db ~name:"aux" with
    | Ok () -> None
    | Error e -> Some e.D.message
  in
  Printf.printf "bench287 attached save_schema err=%s\n%!"
    (Option.value att_err ~default:"-");
  check "attached middle flip refused on save_schema"
    ((match att_err with
      | Some m -> contains m "replaced under us"
      | None -> false)
    && read_file att_file = att_mutated);
  (* above the former cap: segmented digest covers
     the whole region; flips inside former windows,
     in former inter-window gaps and at segment
     boundaries all refused, file untouched, journal
     retained (restore acked bytes, same db lands) *)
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
  Printf.printf "bench287 big base_bytes=%d\n%!" big_len;
  check "big base above former full-digest cap"
    (big_len > 16 * 1024 * 1024);
  let big_case tag off =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file big_file file;
    let orig = read_file file in
    let db = load_or_fail file in
    flip_at file off;
    let mutated = read_file file in
    must
      (D.insert_classified db "s"
         [ D.Text tag; D.Text "segment case" ]);
    let err = save_err db file in
    let refused =
      match err with
      | Some m -> contains m "replaced under us"
      | None -> false
    in
    let untouched = read_file file = mutated in
    write_file file orig;
    let retry = save_err db file = None in
    Printf.printf
      "bench287 big %s off=%d refused=%b untouched=%b retry=%b\n%!"
      tag off refused untouched retry;
    check ("big base " ^ tag ^ " refused, journal retained")
      (refused && untouched && retry)
  in
  big_case "big-window-mid" (big_len / 2 + 100);
  big_case "big-window-quarter" (big_len / 4 + 100);
  big_case "big-gap-eighth" (big_len / 8);
  big_case "big-gap-three-eighth" (3 * big_len / 8);
  big_case "big-gap-five-eighth" (5 * big_len / 8);
  big_case "big-gap-seven-eighth" (7 * big_len / 8);
  big_case "big-past-window" (big_len / 2 + 4096);
  big_case "big-seg-boundary-minus1" (1024 * 1024 - 1);
  big_case "big-seg-boundary" (1024 * 1024);
  big_case "big-seg-boundary-plus1" (1024 * 1024 + 1);
  (* append chain on the big base: segment reuse on
     record, then a flip in an old (reused) segment
     and a flip in the appended tail both refused *)
  let bchain_file = Filename.concat dir "big-chain.duck" in
  copy_file big_file bchain_file;
  let bchain_db = load_or_fail bchain_file in
  let bchain_ok = ref true in
  for i = 0 to 29 do
    must
      (D.insert_classified bchain_db "s"
         [ D.Text (Printf.sprintf "big-chain-%d" i);
           D.Text (String.make 500 'c') ]);
    if save_err bchain_db bchain_file <> None then
      bchain_ok := false
  done;
  let bchain_orig = read_file bchain_file in
  let bchain_len = String.length bchain_orig in
  flip_at bchain_file (bchain_len / 8);
  must
    (D.insert_classified bchain_db "s"
       [ D.Text "big-chain-late"; D.Text "must refuse" ]);
  let old_seg_refused =
    match save_err bchain_db bchain_file with
    | Some m -> contains m "replaced under us"
    | None -> false
  in
  write_file bchain_file bchain_orig;
  flip_at bchain_file (bchain_len - 100);
  let tail_refused =
    match save_err bchain_db bchain_file with
    | Some m -> contains m "replaced under us"
    | None -> false
  in
  write_file bchain_file bchain_orig;
  let bchain_retry = save_err bchain_db bchain_file = None in
  Printf.printf
    "bench287 big chain ok=%b len=%d old_seg_refused=%b \
     tail_refused=%b retry=%b\n%!"
    !bchain_ok bchain_len old_seg_refused tail_refused
    bchain_retry;
  check "big append chain reuse, old-seg+tail flips refused"
    (!bchain_ok && old_seg_refused && tail_refused
    && bchain_retry);
  (* identical copy renamed over a lazy-loaded big
     base: phase 287 rebinds the lazy descriptors to
     the digest-proven new inode and the save lands
     on the same db value (phase 283-286 refused,
     reload required). *)
  let bres_file = Filename.concat dir "big-resident.duck" in
  copy_file big_file bres_file;
  let bres_db = load_or_fail bres_file in
  let bres_copy = bres_file ^ ".copy" in
  copy_file bres_file bres_copy;
  Unix.rename bres_copy bres_file;
  must
    (D.insert_classified bres_db "s"
       [ D.Text "big-identical"; D.Text "identical copy" ]);
  let bres_err = save_err bres_db bres_file in
  Printf.printf "bench287 big identical err=%s\n%!"
    (Option.value bres_err ~default:"-");
  check
    "identical rename over lazy big base rebinds, save lands"
    (bres_err = None
    && D.table_row_count (load_or_fail bres_file) "s" = 1
    && D.table_row_count (load_or_fail bres_file) "t" = n_rows);
  (* daemon on the big base: gap flip while idle must
     not ack a write over the flipped bytes *)
  let bdfile = Filename.concat dir "big-daemon-stale.duck" in
  copy_file big_file bdfile;
  let bdsock = Filename.concat dir "big-daemon-stale.sock" in
  let bdpid = spawn bdfile bdsock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists bdsock));
  let bdclient = connect bdsock bdfile in
  ignore (Duck_serve.call bdclient "ping" []);
  flip_at bdfile (big_len / 8);
  let bd_flipped = read_file bdfile in
  let bd_put =
    Duck_serve.call bdclient "row_put"
      [ "s"; "Tbig-daemon-stale-287"; "Tmust not ack" ]
  in
  Printf.printf "bench287 big daemon stale put=%s\n%!"
    (match bd_put with
     | Ok _ -> "Ok"
     | Error e -> "Error " ^ e.D.message);
  check "daemon does not ack over big gap flip"
    (bd_put <> Ok [] && read_file bdfile = bd_flipped);
  Duck_serve.close_client bdclient;
  kill_tree bdfile bdpid;
  (* attached big schema: gap flip refused on
     save_schema, attached bytes untouched *)
  let batt_main = Filename.concat dir "big-att-main.duck" in
  let batt_file = Filename.concat dir "big-att.duck" in
  copy_file big_file batt_file;
  let batt_db = D.open_db () in
  must (D.create_table_classified batt_db "s" [ "id"; "body" ]);
  must (D.save_classified batt_db batt_main);
  (match
     D.attach_db_classified batt_db ~name:"aux" ~path:batt_file ()
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  flip_at batt_file (3 * big_len / 8);
  let batt_mutated = read_file batt_file in
  let batt_err =
    match D.save_schema_classified batt_db ~name:"aux" with
    | Ok () -> None
    | Error e -> Some e.D.message
  in
  Printf.printf "bench287 big attached save_schema err=%s\n%!"
    (Option.value batt_err ~default:"-");
  check "attached big gap flip refused on save_schema"
    ((match batt_err with
      | Some m -> contains m "replaced under us"
      | None -> false)
    && read_file batt_file = batt_mutated);
  (* ---- phase 286 probe: compact/vacuum/evict over
     a same-size flip (entries that reach
     save_snapshot without save_classified) ---- *)
  let entry_case tag f =
    let file = Filename.concat dir ("entry-" ^ tag ^ ".duck") in
    copy_file base_file file;
    let db = load_or_fail file in
    flip_at file (base_len / 2);
    let mutated = read_file file in
    let res = f db file in
    Printf.printf "bench287 entry %s res=%s untouched=%b\n%!"
      tag res (read_file file = mutated);
    check ("entry " ^ tag ^ " refuses flip, untouched")
      (contains res "replaced under us"
      && read_file file = mutated)
  in
  entry_case "compact" (fun db file ->
      match D.compact_classified db file with
      | Ok () -> "Ok"
      | Error e -> e.D.message);
  entry_case "vacuum" (fun db file ->
      match D.vacuum_db db file with
      | Ok _ -> "Ok"
      | Error e -> e.D.message);
  entry_case "checkpoint" (fun db file ->
      match D.checkpoint_db db file D.Restart with
      | Ok _ -> "Ok"
      | Error e -> e.D.message);
  entry_case "evict" (fun db file ->
      match
        D.save_checkpoint_evict_classified db file
          ~threshold_bytes:0
      with
      | Ok b -> "Ok " ^ string_of_bool b
      | Error e -> e.D.message);

  (* ---- phase 286: compact-entry stale guard ---- *)
  let compact_err db file =
    match D.compact_classified db file with
    | Ok () -> None
    | Error e -> Some e.D.message
  in
  List.iter
    (fun (tag, off) ->
      let file = Filename.concat dir ("c285-" ^ tag ^ ".duck") in
      copy_file base_file file;
      let orig = read_file file in
      let db = load_or_fail file in
      must
        (D.insert_classified db "s"
           [ D.Text ("c285-" ^ tag); D.Text "journal retained" ]);
      must (D.save_classified db file);
      let acked = read_file file in
      flip_at file off;
      let mutated = read_file file in
      let err = compact_err db file in
      let refused =
        match err with
        | Some m -> contains m "replaced under us"
        | None -> false
      in
      let untouched = read_file file = mutated in
      write_file file acked;
      let retry = compact_err db file = None in
      let landed =
        D.table_row_count (load_or_fail file) "s" = 4
        && D.table_row_count (load_or_fail file) "t" = n_rows
      in
      ignore orig;
      Printf.printf
        "bench287 compact %s off=%d refused=%b untouched=%b retry=%b landed=%b\n%!"
        tag off refused untouched retry landed;
      check ("compact flip " ^ tag ^ " refused, restore lands")
        (refused && untouched && retry && landed))
    [ ("directory", 5025); ("middle", base_len / 2);
      ("tail", base_len - 10) ];
  (* external append (size change): compact refuses,
     external row preserved, reload+retry lands *)
  let ext_file = Filename.concat dir "c285-ext.duck" in
  copy_file base_file ext_file;
  let ext_db = load_or_fail ext_file in
  let other_db = load_or_fail ext_file in
  must
    (D.insert_classified other_db "s"
       [ D.Text "c285-external"; D.Text "acked elsewhere" ]);
  must (D.save_classified other_db ext_file);
  let ext_acked = read_file ext_file in
  let ext_refused =
    match compact_err ext_db ext_file with
    | Some m -> contains m "replaced under us"
    | None -> false
  in
  let ext_preserved =
    read_file ext_file = ext_acked
    && D.table_row_count (load_or_fail ext_file) "s" = 4
  in
  let ext_retry =
    let db2 = load_or_fail ext_file in
    compact_err db2 ext_file = None
    && D.table_row_count (load_or_fail ext_file) "s" = 4
  in
  check "compact over external append refused, row preserved"
    (ext_refused && ext_preserved && ext_retry);
  (* identical rename: resident compact exact, lazy
     big compact rebinds and lands (phase 287) *)
  let cres_file = Filename.concat dir "c285-resident.duck" in
  let cres_db = D.open_db () in
  must (D.create_table_classified cres_db "s" [ "id"; "body" ]);
  must
    (D.insert_classified cres_db "s"
       [ D.Text "r0"; D.Text "resident" ]);
  must (D.save_classified cres_db cres_file);
  let cres_copy = cres_file ^ ".copy" in
  copy_file cres_file cres_copy;
  Unix.rename cres_copy cres_file;
  check "identical rename resident compact exact"
    (compact_err cres_db cres_file = None
    && D.table_row_count (load_or_fail cres_file) "s" = 1);
  let clazy_file = Filename.concat dir "c285-lazy.duck" in
  copy_file big_file clazy_file;
  let clazy_db = load_or_fail clazy_file in
  let clazy_copy = clazy_file ^ ".copy" in
  copy_file clazy_file clazy_copy;
  Unix.rename clazy_copy clazy_file;
  let clazy_err = compact_err clazy_db clazy_file in
  Printf.printf "bench287 compact lazy identical err=%s\n%!"
    (Option.value clazy_err ~default:"-");
  check "identical rename lazy compact rebinds, lands"
    (clazy_err = None
    && D.table_row_count (load_or_fail clazy_file) "t" = n_rows);
  (* chmod metadata touch: compact exact via digest *)
  let cchmod_file = Filename.concat dir "c285-chmod.duck" in
  copy_file base_file cchmod_file;
  let cchmod_db = load_or_fail cchmod_file in
  Unix.chmod cchmod_file 0o640;
  check "chmod touch compact exact"
    (compact_err cchmod_db cchmod_file = None
    && D.table_row_count (load_or_fail cchmod_file) "t" = n_rows);
  (* vacuum / checkpoint verb prefixes on refusal *)
  let verb_file = Filename.concat dir "c285-verb.duck" in
  copy_file base_file verb_file;
  let verb_db = load_or_fail verb_file in
  flip_at verb_file (base_len / 2);
  let verb_mutated = read_file verb_file in
  let vac_msg =
    match D.vacuum_db verb_db verb_file with
    | Ok _ -> ""
    | Error e -> e.D.message
  in
  let ck_msg =
    match D.checkpoint_db verb_db verb_file D.Restart with
    | Ok _ -> ""
    | Error e -> e.D.message
  in
  Printf.printf "bench287 verb vacuum=%s checkpoint=%s\n%!"
    vac_msg ck_msg;
  check "vacuum/checkpoint refusal verb prefixes, untouched"
    (contains vac_msg "vacuum: base file replaced under us"
    && contains ck_msg "checkpoint: base file replaced under us"
    && read_file verb_file = verb_mutated);
  (* checkpoint_evict / save_checkpoint_evict entries *)
  let ev_file = Filename.concat dir "c285-evict.duck" in
  copy_file base_file ev_file;
  let ev_db = load_or_fail ev_file in
  must
    (D.insert_classified ev_db "s"
       [ D.Text "c285-evict"; D.Text "tail" ]);
  must (D.save_classified ev_db ev_file);
  flip_at ev_file (base_len / 2);
  let ev_mutated = read_file ev_file in
  let ev1 =
    match
      D.checkpoint_evict_classified ev_db ev_file
        ~threshold_bytes:0
    with
    | Ok _ -> ""
    | Error e -> e.D.message
  in
  must
    (D.insert_classified ev_db "s"
       [ D.Text "c285-evict-2"; D.Text "pending" ]);
  let ev2 =
    match
      D.save_checkpoint_evict_classified ev_db ev_file
        ~threshold_bytes:0
    with
    | Ok _ -> ""
    | Error e -> e.D.message
  in
  Printf.printf "bench287 evict ckpt=%s save_ckpt=%s\n%!" ev1 ev2;
  check "evict entries refuse flip replaced-under-us, untouched"
    (contains ev1 "replaced under us"
    && contains ev2 "replaced under us"
    && read_file ev_file = ev_mutated);

  (* ---- phase 286: young-fingerprint trust bound ----
     The recorded fingerprint is trusted only once
     both timestamps are >= trust age old; younger
     fingerprints fall through to the digest compare.
     On this ns-timestamp filesystem a flip also moves
     ctime, so the outcome pins are the same either
     way; the stat-equality print records which path
     could have caught it, and the cost A/B below
     prices the compare the young path now pays. *)
  let refused_over file db tag =
    must
      (D.insert_classified db "s"
         [ D.Text tag; D.Text "must refuse" ]);
    match save_err db file with
    | Some m -> contains m "replaced under us"
    | None -> false
  in
  (* young: load a fresh copy and flip immediately *)
  let young_file = Filename.concat dir "fp-young.duck" in
  copy_file base_file young_file;
  let young_db = load_or_fail young_file in
  let yst0 = Unix.stat young_file in
  flip_at young_file (base_len / 2);
  let yst1 = Unix.stat young_file in
  let young_mutated = read_file young_file in
  Printf.printf
    "bench287 fp young stat_same=%b age_s=%.3f\n%!"
    (yst0.Unix.st_ino = yst1.Unix.st_ino
    && yst0.Unix.st_mtime = yst1.Unix.st_mtime
    && yst0.Unix.st_ctime = yst1.Unix.st_ctime)
    (Unix.gettimeofday () -. max yst0.Unix.st_mtime yst0.Unix.st_ctime);
  check "young fingerprint immediate flip refused, untouched"
    (refused_over young_file young_db "fp-young"
    && read_file young_file = young_mutated);
  (* young chmod touch: metadata only, digest compare
     passes, save exact *)
  let chmod_file = Filename.concat dir "fp-chmod.duck" in
  copy_file base_file chmod_file;
  let chmod_db = load_or_fail chmod_file in
  Unix.chmod chmod_file 0o640;
  must
    (D.insert_classified chmod_db "s"
       [ D.Text "fp-chmod"; D.Text "metadata touch" ]);
  check "young fingerprint chmod touch saves exact"
    (save_err chmod_db chmod_file = None
    && D.table_row_count (load_or_fail chmod_file) "s" = 4);
  (* aged: let the copy age past the trust threshold,
     then load -- fingerprint trusted, no-touch save
     exact; a flip after that moves ctime, digest
     compare refuses *)
  let aged_file = Filename.concat dir "fp-aged.duck" in
  copy_file base_file aged_file;
  Unix.sleepf 2.2;
  let aged_db = load_or_fail aged_file in
  must
    (D.insert_classified aged_db "s"
       [ D.Text "fp-aged"; D.Text "aged fingerprint" ]);
  let aged_ok = save_err aged_db aged_file = None in
  let aged_orig = read_file aged_file in
  flip_at aged_file (base_len / 3);
  let aged_refused = refused_over aged_file aged_db "fp-aged-2" in
  write_file aged_file aged_orig;
  let aged_retry = save_err aged_db aged_file = None in
  Printf.printf "bench287 fp aged ok=%b refused=%b retry=%b\n%!"
    aged_ok aged_refused aged_retry;
  check "aged fingerprint save exact, flip refused, retry lands"
    (aged_ok && aged_refused && aged_retry);
  (* future mtime (clock skew): never trusted, flip
     refused; no-touch save exact via digest compare *)
  let fut_file = Filename.concat dir "fp-future.duck" in
  copy_file base_file fut_file;
  let fut = Unix.gettimeofday () +. 3600.0 in
  Unix.utimes fut_file fut fut;
  let fut_db = load_or_fail fut_file in
  must
    (D.insert_classified fut_db "s"
       [ D.Text "fp-future"; D.Text "future mtime" ]);
  let fut_ok = save_err fut_db fut_file = None in
  let fut_orig = read_file fut_file in
  flip_at fut_file (base_len / 2);
  let fut_refused = refused_over fut_file fut_db "fp-future-2" in
  write_file fut_file fut_orig;
  check "future-mtime save exact, flip refused"
    (fut_ok && fut_refused && save_err fut_db fut_file = None);
  (* knob arms: trust age 0 (phase-282 skip) and 3600
     (always compare) both refuse a young flip; an
     invalid value keeps the default and refuses *)
  List.iter
    (fun age ->
      Unix.putenv "OPENCODE_DUCK_FP_TRUST_AGE_S" age;
      let file =
        Filename.concat dir ("fp-knob-" ^ age ^ ".duck")
      in
      copy_file base_file file;
      let db = load_or_fail file in
      flip_at file (base_len / 2);
      let mutated = read_file file in
      let refused = refused_over file db ("fp-knob-" ^ age) in
      Printf.printf "bench287 fp knob age=%s refused=%b\n%!"
        age refused;
      check ("fp trust-age knob " ^ age ^ " flip refused")
        (refused && read_file file = mutated))
    [ "0"; "3600"; "bogus" ];
  Unix.putenv "OPENCODE_DUCK_FP_TRUST_AGE_S" "2";
  (* daemon on a fresh (young) base: flip while idle
     must not ack *)
  let ydf = Filename.concat dir "fp-daemon.duck" in
  copy_file base_file ydf;
  let ydsock = Filename.concat dir "fp-daemon.sock" in
  let yd_pid = spawn ydf ydsock [] in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists ydsock));
  let yd_client = connect ydsock ydf in
  ignore (Duck_serve.call yd_client "ping" []);
  flip_at ydf (base_len / 2);
  let yd_flipped = read_file ydf in
  let yd_put =
    Duck_serve.call yd_client "row_put"
      [ "s"; "Tfp-daemon-285"; "Tmust not ack" ]
  in
  check "daemon on young base does not ack over flip"
    (yd_put <> Ok [] && read_file ydf = yd_flipped);
  Duck_serve.close_client yd_client;
  kill_tree ydf yd_pid;
  (* young-save cost A/B on the big shape: trust age 0
     skips the digest read on a fresh copy, the
     default pays one full-region compare per save
     until the base ages.  Interleaved, warmup 2 +
     measure 5, save timed only. *)
  let fp_ab_run age rep =
    Unix.putenv "OPENCODE_DUCK_FP_TRUST_AGE_S" age;
    let file =
      Filename.concat dir
        (Printf.sprintf "fp-ab-%s-%d.duck" age rep)
    in
    copy_file big_file file;
    let db = load_or_fail file in
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "fp-ab-%s-%d" age rep);
           D.Text "latency" ]);
    let t0 = Unix.gettimeofday () in
    let ok = save_err db file = None in
    let save_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Printf.printf "bench287 fp ab age=%s rep%d save_ms=%.2f ok=%b\n%!"
      age rep save_ms ok;
    (ok, save_ms)
  in
  List.iter
    (fun rep ->
      ignore (fp_ab_run "0" (100 + rep));
      ignore (fp_ab_run "2" (100 + rep)))
    [ 0; 1 ];
  let fp_ab0 = ref [] and fp_ab2 = ref [] in
  List.iter
    (fun rep ->
      fp_ab0 := fp_ab_run "0" rep :: !fp_ab0;
      fp_ab2 := fp_ab_run "2" rep :: !fp_ab2)
    [ 0; 1; 2; 3; 4 ];
  Unix.putenv "OPENCODE_DUCK_FP_TRUST_AGE_S" "2";
  Printf.printf
    "bench287 fp ab median save age0=%.2f age2forced=%.2f loadavg %s\n%!"
    (median (List.map snd !fp_ab0))
    (median (List.map snd !fp_ab2))
    (loadavg ());
  check "young-save A/B exact x5 both arms, age2 median <150ms"
    (List.for_all fst (!fp_ab0 @ !fp_ab2)
    && median (List.map snd !fp_ab2) < 150.0);
  (* big load/append-save A/B: segmented on vs
     head/tail off, interleaved, warmup 2 + measure 5.
     Load hashes the whole 20MiB region once on the
     on arm; append save reuses segments and rehashes
     only the tail segment, so it must stay in the
     off arm's fsync-bound range, not O(base). *)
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
      "bench287 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench287 big ab median load off=%.2f on=%.2f save \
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
  (* load/save cost A/B: full digest on vs off,
     interleaved reps, warmup 2 + measure 5 medians *)
  let ab_run mode rep =
    Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" mode;
    let file =
      Filename.concat dir
        (Printf.sprintf "ab-%s-%d.duck" mode rep)
    in
    copy_file base_file file;
    let t0 = Unix.gettimeofday () in
    let db = load_or_fail file in
    let load_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "ab-%s-%d" mode rep);
           D.Text "latency" ]);
    let t1 = Unix.gettimeofday () in
    let ok = save_err db file = None in
    let save_ms = (Unix.gettimeofday () -. t1) *. 1000.0 in
    Printf.printf
      "bench287 ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
      mode rep load_ms save_ms ok;
    (ok, load_ms, save_ms)
  in
  List.iter
    (fun rep ->
      ignore (ab_run "off" (100 + rep));
      ignore (ab_run "on" (100 + rep)))
    [ 0; 1 ];
  let ab_off = ref [] and ab_on = ref [] in
  List.iter
    (fun rep ->
      ab_off := ab_run "off" rep :: !ab_off;
      ab_on := ab_run "on" rep :: !ab_on)
    [ 0; 1; 2; 3; 4 ];
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  let ab_med runs pick = median (List.map pick runs) in
  Printf.printf
    "bench287 ab median load off=%.2f on=%.2f save off=%.2f \
     on=%.2f loadavg %s\n%!"
    (ab_med !ab_off (fun (_, l, _) -> l))
    (ab_med !ab_on (fun (_, l, _) -> l))
    (ab_med !ab_off (fun (_, _, s) -> s))
    (ab_med !ab_on (fun (_, _, s) -> s))
    (loadavg ());
  check "append save exact x5 both arms, on median <150ms"
    (List.for_all (fun (ok, _, _) -> ok) (!ab_off @ !ab_on)
    && ab_med !ab_on (fun (_, _, s) -> s) < 150.0);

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
      "bench287 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench287 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench287 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt287-%d-%d" w i;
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
    "bench287 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench287 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench287 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench287 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);


  (* ---- phase 286: write-entry sweep holes ---- *)
  (* direct exported save_snapshot / save_append over
     a same-size flip refuse; other-path snapshot ok *)
  let direct_file = Filename.concat dir "direct.duck" in
  copy_file base_file direct_file;
  let direct_db = load_or_fail direct_file in
  flip_at direct_file (base_len / 2);
  let direct_mutated = read_file direct_file in
  let direct_snap =
    match D.save_snapshot direct_db direct_file with
    | Ok () -> "Ok"
    | Error e -> e.D.message
  in
  let direct_app =
    match D.save_append direct_db direct_file with
    | Ok () -> "Ok"
    | Error e -> e.D.message
  in
  Printf.printf "bench287 direct snap=%s append=%s\n%!"
    direct_snap direct_app;
  check "direct save_snapshot/save_append refuse flip, untouched"
    (contains direct_snap "replaced under us"
    && contains direct_app "replaced under us"
    && read_file direct_file = direct_mutated);
  (* restore acked bytes: direct snapshot retry lands
     on the base path and on another path *)
  write_file direct_file (read_file base_file);
  let direct_other = Filename.concat dir "direct-other.duck" in
  check "direct save_snapshot restore+retry lands, other exact"
    (match D.save_snapshot direct_db direct_other with
     | Ok () ->
         D.table_row_count (load_or_fail direct_other) "t"
         = n_rows
         && (match D.save_snapshot direct_db direct_file with
             | Ok () ->
                 D.table_row_count (load_or_fail direct_file) "t"
                 = n_rows
             | Error _ -> false)
     | Error _ -> false);
  (* checkpoint no-fold entries refuse over a flip *)
  List.iter
    (fun (tag, mode) ->
      let file = Filename.concat dir ("ckpt287-" ^ tag ^ ".duck") in
      copy_file base_file file;
      let db = load_or_fail file in
      flip_at file (base_len / 2);
      let mutated = read_file file in
      let res =
        match D.checkpoint_db db file mode with
        | Ok _ -> "Ok"
        | Error e -> e.D.message
      in
      Printf.printf "bench287 ckpt-nofold %s res=%s\n%!" tag res;
      check ("checkpoint " ^ tag ^ " no-fold refuses flip")
        (contains res "checkpoint: base file replaced under us"
        && read_file file = mutated))
    [ ("passive", D.Passive); ("full", D.Full) ];
  (* base_prefix_matches: tail growth keeps prefix,
     in-region flip breaks it (bg-checkpoint swap) *)
  let prefix_file = Filename.concat dir "prefix.duck" in
  copy_file base_file prefix_file;
  let prefix_db = load_or_fail prefix_file in
  let prefix_orig = read_file prefix_file in
  let prefix_clean = D.base_prefix_matches prefix_db prefix_file in
  write_file prefix_file (prefix_orig ^ "external-tail-bytes");
  let prefix_tail = D.base_prefix_matches prefix_db prefix_file in
  flip_at prefix_file (base_len / 2);
  let prefix_flip = D.base_prefix_matches prefix_db prefix_file in
  write_file prefix_file prefix_orig;
  let prefix_restored =
    D.base_prefix_matches prefix_db prefix_file
  in
  Printf.printf
    "bench287 prefix clean=%b tail=%b flip=%b restored=%b\n%!"
    prefix_clean prefix_tail prefix_flip prefix_restored;
  check "base_prefix_matches tail ok, flip refused, restore ok"
    (prefix_clean && prefix_tail && not prefix_flip
    && prefix_restored);
  (* migrate_file over moved bytes refuses, untouched,
     no rollback copy written *)
  let mig_file = Filename.concat dir "migrate287.duck" in
  copy_file base_file mig_file;
  let mig_db = load_or_fail mig_file in
  let mig_orig = read_file mig_file in
  let mig_res =
    match D.migrate_file mig_db mig_file "stale-original-bytes" with
    | Ok _ -> "Ok"
    | Error e -> e.D.message
  in
  Printf.printf "bench287 migrate res=%s\n%!" mig_res;
  check "migrate over moved bytes refuses, untouched, no bak"
    (contains mig_res "replaced under us"
    && read_file mig_file = mig_orig
    && not
         (Sys.file_exists
            (mig_file ^ ".bak-v"
            ^ string_of_int (D.schema_version mig_db))));
  let mig2_file = Filename.concat dir "migrate287b.duck" in
  copy_file base_file mig2_file;
  let mig2_db = load_or_fail mig2_file in
  check "migrate over identical bytes exact"
    (match
       D.migrate_file mig2_db mig2_file (read_file mig2_file)
     with
     | Ok db -> D.table_row_count db "t" = n_rows
     | Error _ -> false);
  (* sealed commit_work: external append and external
     reseal replacement both refuse, untouched;
     restore/reload retry lands.  Synthetic runtime
     passphrase, memory + child env only. *)
  let sealed_pass =
    Printf.sprintf "synthetic-287-%d-%d" (Unix.getpid ())
      (Random.int 1_000_000_000)
  in
  let sealed_plain = Filename.concat dir "sealed287-plain.duck" in
  let sealed_db = D.open_db () in
  must (D.create_table_classified sealed_db "s" [ "id"; "body" ]);
  must
    (D.insert_classified sealed_db "s"
       [ D.Text "a"; D.Text "sealed base" ]);
  must (D.save_classified sealed_db sealed_plain);
  let sealed_file = Filename.concat dir "sealed287.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.User_key
       ~passphrase:(Some sealed_pass) ~machine_id:None
       ~iters:1000 sealed_plain sealed_file
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  Unix.putenv "OPENCODE_DUCK_KEY" sealed_pass;
  let sealed_session =
    match Duck_sealed.open_session sealed_file with
    | Ok (Some sess) -> sess
    | _ -> failwith "sealed287 open_session"
  in
  let sealed_orig = read_file sealed_file in
  let sealed_work_append delta =
    let oc =
      open_out_gen [ Open_append; Open_binary ] 0o600
        (Duck_sealed.session_work_path sealed_session)
    in
    Fun.protect
      ~finally:(fun () -> close_out_noerr oc)
      (fun () -> output_string oc delta)
  in
  (* external append (another writer's journal frame
     shape: size moves), then a work append commit
     that would whole-reseal on compaction limits *)
  Duck_sealed.set_journal_compaction_limits sealed_session
    ~max_frames:1 ~max_bytes:(8 * 1024 * 1024);
  write_file sealed_file (sealed_orig ^ "external-frame-bytes");
  let sealed_mutated = read_file sealed_file in
  sealed_work_append "\xff\xff\xff\xffdelta-287-a";
  let sealed_res1 =
    match Duck_sealed.commit_work sealed_session sealed_file with
    | Ok () -> "Ok"
    | Error e -> e.D.message
  in
  Printf.printf "bench287 sealed external-append res=%s\n%!"
    sealed_res1;
  check "sealed commit over external append refuses, untouched"
    (contains sealed_res1 "sealed file changed under us"
    && read_file sealed_file = sealed_mutated);
  write_file sealed_file sealed_orig;
  check "sealed commit lands after restore"
    (match Duck_sealed.commit_work sealed_session sealed_file with
     | Ok () -> true
     | Error _ -> false);
  (* external reseal replacement via rename (inode
     moves), zero-growth commit must refuse *)
  let sealed_orig2 = read_file sealed_file in
  let sealed_repl = sealed_file ^ ".repl" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.User_key
       ~passphrase:(Some sealed_pass) ~machine_id:None
       ~iters:1000 sealed_plain sealed_repl
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  Unix.rename sealed_repl sealed_file;
  let sealed_mutated2 = read_file sealed_file in
  let sealed_res2 =
    match Duck_sealed.commit_work sealed_session sealed_file with
    | Ok () -> "Ok"
    | Error e -> e.D.message
  in
  Printf.printf "bench287 sealed external-reseal res=%s\n%!"
    sealed_res2;
  check "sealed zero-growth commit over external reseal refuses"
    (contains sealed_res2 "sealed file changed under us"
    && read_file sealed_file = sealed_mutated2);
  (* reload adopts the external state; commit then ok *)
  check "sealed reload adopts external, commit exact"
    (match Duck_sealed.reload_work sealed_session sealed_file with
     | Error _ -> false
     | Ok () -> (
         match Duck_sealed.commit_work sealed_session sealed_file with
         | Ok () -> read_file sealed_file = sealed_mutated2
         | Error _ -> false));
  ignore sealed_orig2;
  Unix.putenv "OPENCODE_DUCK_KEY" "";
  (* wiring pins: bg swap and sealed guard call sites *)
  let serve_src =
    read_file (Filename.concat root "lib/duck_serve.ml")
  in
  let sealed_src =
    read_file (Filename.concat root "lib/duck_sealed.ml")
  in
  check "bg checkpoint swap wired to base_prefix_matches"
    (contains serve_src "D.base_prefix_matches");
  check "sealed commit wired to sealed_stale guard"
    (contains sealed_src "sealed_stale s db_path");



  (* ---- phase 287: identical rename rebind ---- *)
  let identical_rename file =
    let copy = file ^ ".copy287" in
    copy_file file copy;
    Unix.rename copy file
  in
  (* save append lands on the same lazy db value, a
     second save lands, reads exact; a flip after the
     rebind is refused and restore lands *)
  let rb_file = Filename.concat dir "rebind-save.duck" in
  copy_file big_file rb_file;
  let rb_db = load_or_fail rb_file in
  identical_rename rb_file;
  must
    (D.insert_classified rb_db "s"
       [ D.Text "rb-1"; D.Text "after identical rename" ]);
  let rb_save1 = save_err rb_db rb_file = None in
  must
    (D.insert_classified rb_db "s"
       [ D.Text "rb-2"; D.Text "second save" ]);
  let rb_save2 = save_err rb_db rb_file = None in
  let rb_read =
    match D.lookup_by_classified rb_db "s" "id" (D.Text "rb-1") with
    | Ok [ [ D.Text "rb-1"; D.Text "after identical rename" ] ] ->
        true
    | _ -> false
  in
  let rb_acked = read_file rb_file in
  flip_at rb_file (String.length rb_acked / 2);
  let rb_mutated = read_file rb_file in
  must
    (D.insert_classified rb_db "s"
       [ D.Text "rb-3"; D.Text "must refuse" ]);
  let rb_flip_refused =
    (match save_err rb_db rb_file with
     | Some m -> contains m "replaced under us"
     | None -> false)
    && read_file rb_file = rb_mutated
  in
  write_file rb_file rb_acked;
  let rb_retry = save_err rb_db rb_file = None in
  Printf.printf
    "bench287 rebind save1=%b save2=%b read=%b flip_refused=%b retry=%b\n%!"
    rb_save1 rb_save2 rb_read rb_flip_refused rb_retry;
  check "identical rename lazy save rebinds, flip after refused"
    (rb_save1 && rb_save2 && rb_read && rb_flip_refused && rb_retry
    && D.table_row_count (load_or_fail rb_file) "s" = 3);
  (* read-first: select_all on the lazy big table after
     an identical rename rebinds at the db-aware entry *)
  let rr_file = Filename.concat dir "rebind-read.duck" in
  copy_file big_file rr_file;
  let rr_db = load_or_fail rr_file in
  identical_rename rr_file;
  let rr_rows =
    match D.select_all_classified rr_db "s" with
    | Ok rows -> List.length rows
    | Error _ -> -1
  in
  let rr_lookup =
    match
      D.lookup_by_classified rr_db "t" "id" (D.Text (key_of 7))
    with
    | Ok [ [ D.Text k; D.Text _ ] ] -> k = key_of 7
    | _ -> false
  in
  Printf.printf "bench287 rebind read rows=%d lookup=%b\n%!"
    rr_rows rr_lookup;
  check "identical rename lazy read-first rebinds exact"
    (rr_rows = 0 && rr_lookup);
  (* checkpoint restart + vacuum over identical rename *)
  List.iter
    (fun (tag, f) ->
      let file = Filename.concat dir ("rebind-" ^ tag ^ ".duck") in
      copy_file big_file file;
      let db = load_or_fail file in
      identical_rename file;
      let res = f db file in
      Printf.printf "bench287 rebind %s res=%s\n%!" tag res;
      check ("identical rename lazy " ^ tag ^ " rebinds, lands")
        (res = "Ok"
        && D.table_row_count (load_or_fail file) "t" = n_rows))
    [ ( "checkpoint",
        fun db file ->
          match D.checkpoint_db db file D.Restart with
          | Ok _ -> "Ok"
          | Error e -> e.D.message );
      ( "vacuum",
        fun db file ->
          match D.vacuum_db db file with
          | Ok _ -> "Ok"
          | Error e -> e.D.message ) ];
  (* different-content rename (same size, middle flip
     in the copy) still refused, file untouched *)
  let dc_file = Filename.concat dir "rebind-diff.duck" in
  copy_file big_file dc_file;
  let dc_db = load_or_fail dc_file in
  let dc_copy = dc_file ^ ".copy287" in
  copy_file dc_file dc_copy;
  flip_at dc_copy (big_len / 2);
  Unix.rename dc_copy dc_file;
  let dc_mutated = read_file dc_file in
  must
    (D.insert_classified dc_db "s"
       [ D.Text "dc-1"; D.Text "must refuse" ]);
  check "different-content rename lazy still refused, untouched"
    ((match save_err dc_db dc_file with
      | Some m -> contains m "replaced under us"
      | None -> false)
    && read_file dc_file = dc_mutated);
  (* external append then identical-shaped rename of
     the grown file: size moved, no rebind, refused *)
  let ea_file = Filename.concat dir "rebind-extappend.duck" in
  copy_file big_file ea_file;
  let ea_db = load_or_fail ea_file in
  let ea_other = load_or_fail ea_file in
  must
    (D.insert_classified ea_other "s"
       [ D.Text "ea-ext"; D.Text "acked elsewhere" ]);
  must (D.save_classified ea_other ea_file);
  identical_rename ea_file;
  let ea_acked = read_file ea_file in
  must
    (D.insert_classified ea_db "s"
       [ D.Text "ea-1"; D.Text "must refuse" ]);
  check "external append + rename still refused, row preserved"
    ((match save_err ea_db ea_file with
      | Some m -> contains m "replaced under us"
      | None -> false)
    && read_file ea_file = ea_acked
    && D.table_row_count (load_or_fail ea_file) "s" = 1);
  (* FULL_DIGEST=off: window digest cannot prove
     identity, identical rename lazy keeps refusal *)
  let offrb_file = Filename.concat dir "rebind-off.duck" in
  copy_file big_file offrb_file;
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "off";
  let offrb_db = load_or_fail offrb_file in
  identical_rename offrb_file;
  must
    (D.insert_classified offrb_db "s"
       [ D.Text "offrb-1"; D.Text "bound pin" ]);
  let offrb_err = save_err offrb_db offrb_file in
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  Printf.printf "bench287 rebind off err=%s\n%!"
    (Option.value offrb_err ~default:"-");
  check "FULL_DIGEST=off identical rename lazy refusal bound"
    (match offrb_err with
     | Some m -> contains m "replaced under us"
     | None -> false);
  (* daemon: identical rename while idle, row_put acks
     on the rebound base; flip after still not acked *)
  let drb_file = Filename.concat dir "rebind-daemon.duck" in
  copy_file big_file drb_file;
  let drb_sock = Filename.concat dir "rebind-daemon.sock" in
  let drb_pid = spawn drb_file drb_sock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists drb_sock));
  let drb_client = connect drb_sock drb_file in
  ignore (Duck_serve.call drb_client "ping" []);
  identical_rename drb_file;
  let drb_put =
    Duck_serve.call drb_client "row_put"
      [ "s"; "Trebind-daemon-287"; "Tidentical rename" ]
  in
  Printf.printf "bench287 rebind daemon put=%s\n%!"
    (match drb_put with
     | Ok _ -> "Ok"
     | Error e -> "Error " ^ e.D.message);
  check "daemon identical rename lazy row_put acks"
    (drb_put = Ok []
    && D.table_row_count (load_or_fail drb_file) "s" = 1);
  Duck_serve.close_client drb_client;
  kill_tree drb_file drb_pid;
  (* attached lazy schema: identical rename of the
     attached file, save_schema lands *)
  let arb_main = Filename.concat dir "rebind-att-main.duck" in
  let arb_file = Filename.concat dir "rebind-att.duck" in
  copy_file big_file arb_file;
  let arb_db = D.open_db () in
  must (D.create_table_classified arb_db "s" [ "id"; "body" ]);
  must (D.save_classified arb_db arb_main);
  (match
     D.attach_db_classified arb_db ~name:"aux" ~path:arb_file ()
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  identical_rename arb_file;
  let arb_err =
    match D.save_schema_classified arb_db ~name:"aux" with
    | Ok () -> None
    | Error e -> Some e.D.message
  in
  Printf.printf "bench287 rebind attached err=%s\n%!"
    (Option.value arb_err ~default:"-");
  check "attached identical rename lazy save_schema lands"
    (arb_err = None);
  (* rebind cost A/B: identical-rename save (one
     full-region hash through the fd + append) vs
     plain append save on the big shape, interleaved,
     warmup 2 + measure 5 medians *)
  let rb_ab_run renamed rep =
    let file =
      Filename.concat dir
        (Printf.sprintf "rebind-ab-%b-%d.duck" renamed rep)
    in
    copy_file big_file file;
    let db = load_or_fail file in
    if renamed then identical_rename file;
    must
      (D.insert_classified db "s"
         [ D.Text (Printf.sprintf "rb-ab-%b-%d" renamed rep);
           D.Text "latency" ]);
    let t0 = Unix.gettimeofday () in
    let ok = save_err db file = None in
    let save_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Printf.printf "bench287 rebind ab renamed=%b rep%d save_ms=%.2f ok=%b\n%!"
      renamed rep save_ms ok;
    (ok, save_ms)
  in
  List.iter
    (fun rep ->
      ignore (rb_ab_run false (100 + rep));
      ignore (rb_ab_run true (100 + rep)))
    [ 0; 1 ];
  let rb_ab_plain = ref [] and rb_ab_renamed = ref [] in
  List.iter
    (fun rep ->
      rb_ab_plain := rb_ab_run false rep :: !rb_ab_plain;
      rb_ab_renamed := rb_ab_run true rep :: !rb_ab_renamed)
    [ 0; 1; 2; 3; 4 ];
  Printf.printf
    "bench287 rebind ab median save plain=%.2f renamed=%.2f loadavg %s\n%!"
    (median (List.map snd !rb_ab_plain))
    (median (List.map snd !rb_ab_renamed))
    (loadavg ());
  check "rebind save exact x5 both arms, renamed median <150ms"
    (List.for_all fst (!rb_ab_plain @ !rb_ab_renamed)
    && median (List.map snd !rb_ab_renamed) < 150.0);

  Printf.printf "phase287 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1

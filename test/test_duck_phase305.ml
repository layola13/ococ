(* Phase 305: large-file offset dimension -- >2GiB
   offset/length 32-bit truncation risk (lion
   maintenance ordering).  Audit: directory segment/
   index offsets and snapshot_end are u64 (reader
   high-word bounded), frame payload lengths are u32
   with a 256MiB reader record bound, index block
   offsets/span offsets are u32 read unsigned (slim
   only under 4GiB, wide u64 past it), sealed base_len/
   plain_len u64, journal delta <=8MiB, sidecar varint
   offsets with a 256MiB load bound, daemon frame
   length u32 with a 256MiB bound, OCaml int 63-bit,
   C stubs Long_val/off_t width.  Probe-found hole:
   the writer never enforced the record bound -- a
   17x16MiB row acked a save whose segment frame no
   reader accepts.  Now rows over the bound refuse at
   insert, segment/index/directory/journal frame
   writers refuse over-bound payloads before ack,
   sealed get_u64 bounds its high word, the sidecar
   writer never persists past the load bound, packed
   FTS positions bound at int32, and C crypto stubs
   refuse >2GiB lengths instead of truncating (int).
   Sparse probes: zero tails and relocated snapshots
   past 2GiB/4GiB, sealed/sidecar sparse tails,
   daemon oversize frame, sqlite sparse-tail oracle.
   Guard re-measures: hot tree Pss, fts_create vs
   sqlite rebuild, checkpoint tail, CJK superset,
   big base load full-region hash.  Synthetic 20000
   rows, warmup 2 + measure 5 medians where timed;
   ack fsync unchanged; PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase305.exe *)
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
      (Printf.sprintf "duck305-%s-%d" label (Unix.getpid ()))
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

let run_capture_env env argv =
  let out_file =
    Filename.concat (tmpdir "cap")
      (Printf.sprintf "out-%d.txt" (Random.int 1_000_000_000))
  in
  let fd =
    Unix.openfile out_file
      [ Unix.O_WRONLY; Unix.O_CREAT; Unix.O_TRUNC ] 0o600
  in
  let pid =
    Unix.create_process_env argv.(0) argv env Unix.stdin fd fd
  in
  Unix.close fd;
  let _, status = Unix.waitpid [] pid in
  let code =
    match status with Unix.WEXITED n -> n | _ -> -1
  in
  (code, try read_file out_file with Sys_error _ -> "")

let run_capture argv = run_capture_env (Unix.environment ()) argv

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
  begin


  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  Random.self_init ();
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let dir = tmpdir "bench" in
  Printf.printf "bench305 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase304 section present"
    (contains duck_doc "第三百零四阶段");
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
  (match D.create_index db "t" "id" with
   | Ok () -> () | Error e -> failwith e);
  must (D.save_classified db base_file);
  let base_len = (Unix.stat base_file).Unix.st_size in
  Printf.printf "bench305 base_bytes=%d loadavg %s\n%!" base_len
    (loadavg ());

  let load_or_fail file =
    match D.load_classified file with
    | Ok db -> db
    | Error e -> failwith e.D.message
  in
  let _count_key db key =
    match D.lookup_by_classified db "t" "id" (D.Text key) with
    | Ok rows -> List.length rows
    | Error _ -> -1
  in
  let _is_link p = (Unix.lstat p).Unix.st_kind = Unix.S_LNK in
  let _small_db rows =
    let d = D.open_db () in
    must (D.create_table_classified d "t" [ "id"; "body"; "n" ]);
    List.iter
      (fun k ->
        must
          (D.insert_classified d "t"
             [ D.Text k; D.Text ("body " ^ k); D.Int 304L ]))
      rows;
    d
  in
  let _insert304 d k =
    must
      (D.insert_classified d "t"
         [ D.Text k; D.Text ("body " ^ k); D.Int 304L ])
  in
  let spawn_env file sock env =
    Unix.create_process_env duck [| duck; "serve"; file; sock |] env
      Unix.stdin Unix.stdout Unix.stderr
  in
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
    spawn_env file sock env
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
    (try ignore (Unix.waitpid [] pid)
     with Unix.Unix_error _ -> ());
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
  let _show_call = function
    | Ok cells -> "Ok[" ^ String.concat "," cells ^ "]"
    | Error e -> "Error:" ^ e.D.message
  in
  let _row_put c key body =
    Duck_serve.call c "row_put"
      [ "t"; "T" ^ key; "T" ^ body; "I304" ]
  in
  let _row_get c key =
    Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ key ]
  in
  (* ---- dimension: >2GiB offset/length widths
     (phase305).  Sparse files only: truncate-extended
     tails, a snapshot relocated past 2GiB/4GiB by
     patching directory offsets, sealed/sidecar sparse
     tails.  No real 2GiB writes. ---- *)
  let gib = 1024 * 1024 * 1024 in
  let sparse_extend path size =
    let fd = Unix.openfile path [ Unix.O_WRONLY ] 0o600 in
    Unix.ftruncate fd size;
    Unix.close fd
  in
  let pwrite path off data =
    let fd = Unix.openfile path [ Unix.O_WRONLY ] 0o600 in
    ignore (Unix.lseek fd off Unix.SEEK_SET);
    let rec go i =
      if i < String.length data then
        go
          (i
          + Unix.write_substring fd data i
              (String.length data - i))
    in
    go 0;
    Unix.close fd
  in
  let small_file = Filename.concat dir "small.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "t" [ "id"; "body"; "n" ]);
  for i = 0 to 99 do
    must
      (D.insert_classified sdb "t"
         [ D.Text (Printf.sprintf "k%04d" i);
           D.Text (Printf.sprintf "body %d" i);
           D.Int (Int64.of_int i) ])
  done;
  must (D.save_classified sdb small_file);
  let small_bytes = read_file small_file in
  let count_t db =
    match D.select_all_classified db "t" with
    | Ok rows -> List.length rows
    | Error _ -> -1
  in
  let lookup_t db k =
    match D.lookup_by_classified db "t" "id" (D.Text k) with
    | Ok rows -> List.length rows
    | Error _ -> -1
  in
  (* sparse zero tail past 2GiB / 4GiB: classified
     refusal, file untouched (sqlite ignores the tail
     past its page count -- oracle below) *)
  let tail_ok =
    List.for_all
      (fun (label, size) ->
        let f = Filename.concat dir (label ^ ".duck") in
        write_file f small_bytes;
        sparse_extend f size;
        let refused =
          match D.load_classified f with
          | Error e -> contains e.D.message "tail garbage"
          | Ok _ -> false
        in
        let untouched = (Unix.stat f).Unix.st_size = size in
        Printf.printf "bench305 %s refused=%b untouched=%b\n%!"
          label refused untouched;
        Unix.unlink f;
        refused && untouched)
      [ ("tail2g", (2 * gib) + 4096); ("tail4g", (4 * gib) + 4096) ]
  in
  check "sparse zero tail 2GiB/4GiB refused untouched" tail_ok;
  (* relocated snapshot: directory offsets are u64,
     segment/index frames live past the boundary;
     load, index create+save, journal append+replay
     and compact all exact *)
  let relocate dst delta =
    let data = small_bytes in
    let u32 p =
      (Char.code data.[p] lsl 24)
      lor (Char.code data.[p + 1] lsl 16)
      lor (Char.code data.[p + 2] lsl 8)
      lor Char.code data.[p + 3]
    in
    let dir_off = 8 + 4 + u32 8 + 8 in
    let dir_len = u32 dir_off in
    let payload =
      Bytes.of_string (String.sub data (dir_off + 4) dir_len)
    in
    let get_u32 p = Int32.to_int (Bytes.get_int32_be payload p) in
    let get_str p =
      let n = get_u32 p in
      (Bytes.sub_string payload (p + 4) n, p + 4 + n)
    in
    let get_u64 p = Int64.to_int (Bytes.get_int64_be payload p) in
    let put_u64 p v =
      Bytes.set_int64_be payload p (Int64.of_int v)
    in
    put_u64 1 (get_u64 1 + delta);
    let pos = ref 9 in
    let n_tables = get_u32 !pos in
    pos := !pos + 4;
    for _ = 1 to n_tables do
      let _, p = get_str !pos in
      pos := p;
      let n_cols = get_u32 !pos in
      pos := !pos + 4;
      for _ = 1 to n_cols do
        let _, p = get_str !pos in
        pos := p
      done;
      pos := !pos + 4;
      let n_segs = get_u32 !pos in
      pos := !pos + 4;
      for _ = 1 to n_segs do
        put_u64 !pos (get_u64 !pos + delta);
        pos := !pos + 8 + 4 + 4;
        let chunks = get_u32 !pos in
        pos := !pos + 4 + (chunks * 8)
      done
    done;
    let n_idx = get_u32 !pos in
    pos := !pos + 4;
    for _ = 1 to n_idx do
      let _, p = get_str !pos in
      pos := p;
      let _, p = get_str !pos in
      pos := p;
      put_u64 !pos (get_u64 !pos + delta);
      pos := !pos + 8 + 4
    done;
    let payload_s = Bytes.unsafe_to_string payload in
    let len_buf = Bytes.create 4 in
    Bytes.set_int32_be len_buf 0 (Int32.of_int dir_len);
    write_file dst "";
    sparse_extend dst (delta + String.length data);
    pwrite dst 0 (String.sub data 0 dir_off);
    pwrite dst dir_off
      (Bytes.unsafe_to_string len_buf ^ payload_s
      ^ D.lane64_bytes payload_s);
    let frames_off = dir_off + 4 + dir_len + 8 in
    pwrite dst (delta + frames_off)
      (String.sub data frames_off
         (String.length data - frames_off))
  in
  let reloc_ok =
    List.for_all
      (fun (label, delta) ->
        let f = Filename.concat dir (label ^ ".duck") in
        relocate f delta;
        let t0 = Unix.gettimeofday () in
        let ok =
          match D.load_classified f with
          | Error e ->
              Printf.printf "bench305 %s load Error %s\n%!" label
                e.D.message;
              false
          | Ok db ->
              let load_s = Unix.gettimeofday () -. t0 in
              let step1 = count_t db = 100 in
              let step2 =
                match D.create_index db "t" "id" with
                | Ok () -> D.save_classified db f = Ok ()
                | Error _ -> false
              in
              let db2 = load_or_fail f in
              let step3 =
                count_t db2 = 100 && lookup_t db2 "k0042" = 1
                && lookup_t db2 "k0099" = 1
              in
              must
                (D.insert_classified db2 "t"
                   [ D.Text "journalrow"; D.Text "j"; D.Int 7L ]);
              must (D.save_classified db2 f);
              let db3 = load_or_fail f in
              let step4 =
                count_t db3 = 101 && lookup_t db3 "journalrow" = 1
                && lookup_t db3 "k0001" = 1
              in
              let step5 =
                D.compact_classified db3 f = Ok ()
                && (Unix.stat f).Unix.st_size < 1024 * 1024
              in
              let db4 = load_or_fail f in
              let step6 =
                count_t db4 = 101 && lookup_t db4 "journalrow" = 1
              in
              Printf.printf
                "bench305 %s load_s=%.2f steps=%b%b%b%b%b%b\n%!"
                label load_s step1 step2 step3 step4 step5 step6;
              step1 && step2 && step3 && step4 && step5 && step6
        in
        Unix.unlink f;
        ok)
      [ ("reloc2g", 2 * gib); ("reloc4g", (4 * gib) + 12345) ]
  in
  check "relocated snapshot 2GiB/4GiB load/index/journal/compact exact"
    reloc_ok;
  (* writer record bound: a row over the 256MiB record
     bound refuses at insert (pre-fix it acked a save
     no reader accepts); a just-under row round-trips *)
  let big = String.make (16 * 1024 * 1024) 'x' in
  let cols17 = List.init 17 (fun i -> Printf.sprintf "c%d" i) in
  let bdb = D.open_db () in
  must (D.create_table_classified bdb "t" cols17);
  let over_row = List.init 17 (fun _ -> D.Text big) in
  check "row over record bound refused at insert"
    (match D.insert_classified bdb "t" over_row with
     | Error e -> contains e.D.message "row over"
     | Ok () -> false);
  let under_file = Filename.concat dir "under.duck" in
  let under_row =
    List.init 15 (fun _ -> D.Text big)
    @ [ D.Text (String.make (15 * 1024 * 1024) 'y'); D.Text "tail" ]
  in
  let under_ok =
    D.insert_classified bdb "t" under_row = Ok ()
    && D.save_classified bdb under_file = Ok ()
    &&
    match D.load_classified under_file with
    | Ok db -> count_t db = 1
    | Error _ -> false
  in
  Printf.printf "bench305 under-bound row file=%d ok=%b\n%!"
    (try (Unix.stat under_file).Unix.st_size with _ -> -1) under_ok;
  check "just-under-bound row save+reload exact" under_ok;
  Unix.unlink under_file;
  (* index assemble guard: total over the record bound
     raises before any emit *)
  let ki : D.key_index =
    { D.ki_table = "t"; ki_column = "id"; ki_snap = None;
      ki_cache = None; ki_sorted = None; ki_overlay = None;
      ki_cache_streamed_bytes = 0 }
  in
  check "index payload over record bound refused at assemble"
    (try
       ignore
         (D.assemble_prepared_index ~mode:'W' ~wide_dir:true ki 512
            2 ~dir_len:64 ~block_lens:[| 300_000_000 |]
            ~first_keys:[| D.Text "a" |] ~last_keys:[| D.Text "z" |]
            ~known_checksums:[| None |]
            ~emit_block:(fun _ _ -> assert false)
            ~emit_copied:None);
       false
     with Failure _ -> true);
  (* sealed get_u64 high-word bound *)
  check "sealed get_u64 overflow refuses, normal exact"
    (Duck_sealed.get_u64 "\xff\xff\xff\xff\x00\x00\x00\x01" 0 = -1
    && Duck_sealed.get_u64 "\x00\x00\x00\x01\x00\x00\x00\x00" 0
       = 4294967296);
  (* sealed sparse tail: classified refusal *)
  let machine_id =
    Printf.sprintf "synthetic-%d-%d" (Unix.getpid ())
      (Random.int 1_000_000_000)
  in
  let sealed_file = Filename.concat dir "sealed.duck" in
  (match
     Duck_sealed.seal_file ~mode:Duck_sealed.Machine
       ~passphrase:None ~machine_id:(Some machine_id) small_file
       sealed_file
   with
   | Ok () -> ()
   | Error e -> failwith e.D.message);
  let sealed_bytes = read_file sealed_file in
  let sealed_tail_ok =
    List.for_all
      (fun (label, size) ->
        let f = Filename.concat dir (label ^ ".duck") in
        write_file f sealed_bytes;
        sparse_extend f size;
        let out = Filename.concat dir (label ^ ".out") in
        let refused =
          match
            Duck_sealed.unseal_file ~passphrase:None
              ~machine_id:(Some machine_id) f out
          with
          | Error _ -> true
          | Ok () -> false
        in
        Printf.printf "bench305 %s refused=%b\n%!" label refused;
        Unix.unlink f;
        (try Unix.unlink out with _ -> ());
        refused)
      [ ("sealedtail300m", 300 * 1024 * 1024);
        ("sealedtail2g", (2 * gib) + 4096) ]
  in
  check "sealed sparse tail refused" sealed_tail_ok;
  (* FTS sidecar sparse past the load bound: ignored,
     search exact from rebuild *)
  let fts_file = Filename.concat dir "fts305.duck" in
  write_file fts_file small_bytes;
  let fdb = load_or_fail fts_file in
  (match
     Duck_fts.create_with_tokenizer fdb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "fts305 registry create");
  must (D.save_classified fdb fts_file);
  let fmgr = Duck_fts.create_manager fts_file in
  must (Duck_fts.refresh fmgr fdb "t_fts");
  let sidecar305 = fts_file ^ ".ftsidx" in
  let sidecar_ok =
    List.for_all
      (fun (label, size) ->
        sparse_extend sidecar305 size;
        let mgr2 = Duck_fts.create_manager fts_file in
        let ok =
          match
            Duck_fts.search_weighted mgr2 fdb "t_fts" "body" 100 []
          with
          | Ok (_, hits) -> List.length hits = 100
          | Error _ -> false
        in
        Printf.printf "bench305 %s search_ok=%b\n%!" label ok;
        ok)
      [ ("sidecar300m", 300 * 1024 * 1024);
        ("sidecar2g", (2 * gib) + 4096) ]
  in
  check "sidecar sparse over bound ignored, search exact" sidecar_ok;
  (try Unix.unlink sidecar305 with _ -> ());
  (* daemon oversize frame header: connection refused,
     daemon alive and answering *)
  let dfile = Filename.concat dir "daemon305.duck" in
  write_file dfile small_bytes;
  let dsock = Filename.concat dir "daemon305.sock" in
  let dpid = spawn dfile dsock [] in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dsock));
  let raw = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
  Unix.connect raw (Unix.ADDR_UNIX dsock);
  ignore (Unix.write raw (Bytes.of_string "\xff\xff\xff\xff") 0 4);
  Unix.sleepf 0.3;
  (try Unix.close raw with _ -> ());
  let daemon_ok =
    match Duck_serve.connect_tagged dsock (Some dfile) with
    | Duck_serve.Connected c ->
        let ok =
          match Duck_serve.call c "ping" [] with
          | Ok _ -> true
          | Error _ -> false
        in
        Duck_serve.close_client c;
        ok
    | _ -> false
  in
  kill_tree dfile dpid;
  check "daemon oversize frame header refused, daemon alive" daemon_ok;
  (* sqlite oracle: sparse tail past page count is
     ignored, insert acks keeping the 2GiB size --
     divergence from duck's tail refusal pinned *)
  let sq_py = Filename.concat dir "sq305.py" in
  write_file sq_py
    "import sqlite3, os, sys\n\
     p = sys.argv[1]\n\
     c = sqlite3.connect(p)\n\
     c.execute('pragma journal_mode=WAL')\n\
     c.execute('pragma synchronous=FULL')\n\
     c.execute('create table t(id text, body text)')\n\
     c.executemany('insert into t values(?,?)', [('k%04d' % i, 'body %d' % i) for i in range(100)])\n\
     c.commit()\n\
     c.execute('pragma wal_checkpoint(TRUNCATE)')\n\
     c.close()\n\
     f = open(p, 'r+b'); f.truncate(2*1024**3+4096); f.close()\n\
     c = sqlite3.connect(p)\n\
     print('count', c.execute('select count(*) from t').fetchone()[0])\n\
     c.execute(\"insert into t values('after','x')\")\n\
     c.commit()\n\
     print('count2', c.execute('select count(*) from t').fetchone()[0])\n\
     print('size', os.path.getsize(p))\n\
     c.close()\n";
  let sq_db = Filename.concat dir "sq305.db" in
  let sq_code, sq_out = run_capture [| "python3"; sq_py; sq_db |] in
  Printf.printf "bench305 sqlite sparse oracle rc=%d\n%s%!" sq_code
    sq_out;
  check "sqlite sparse tail ignored (divergence pinned)"
    (sq_code = 0 && contains sq_out "count 100"
    && contains sq_out "count2 101");
  (try Unix.unlink sq_db with _ -> ());

  (* ---- guard: big base load full-region hash A/B ---- *)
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
  Printf.printf "bench305 big base_bytes=%d\n%!" big_len;
  check "big base above former full-digest cap"
    (big_len > 16 * 1024 * 1024);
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
    let ok = D.save_classified db file = Ok () in
    let save_ms = (Unix.gettimeofday () -. t1) *. 1000.0 in
    Printf.printf
      "bench305 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench305 big ab median load off=%.2f on=%.2f save \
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
      "bench305 hot rep%d create_ms=%.1f first_ms=%.1f \
       tree_Pss=%dKiB daemon_Pss=%dKiB daemon_VmHWM=%dKiB \
       helper_Pss=%dKiB helper_VmHWM=%dKiB ok=%b\n%!"
      rep create_ms first_ms tree d_pss d_hwm h_pss h_hwm ok;
    Duck_serve.close_client client;
    kill_tree file pid;
    (created = Ok [] && ok, float_of_int tree, create_ms, first_ms)
  in
  let _warm = hot_run 100 in
  let _warm2 = hot_run 101 in
  let hot_runs = List.map hot_run [ 0; 1; 2; 3; 4 ] in
  let hot_tree_med =
    median (List.map (fun (_, t, _, _) -> t) hot_runs)
  in
  let create_med =
    median (List.map (fun (_, _, c, _) -> c) hot_runs)
  in
  Printf.printf
    "bench305 hot median tree_Pss=%.0fKiB create_ms=%.1f \
     first_ms=%.1f loadavg %s\n%!"
    hot_tree_med create_med
    (median (List.map (fun (_, _, _, f) -> f) hot_runs))
    (loadavg ());
  check "hot create+search exact x5 (guard)"
    (List.for_all (fun (ok, _, _, _) -> ok) hot_runs);
  check "hot tree peak median under 40MiB budget (guard)"
    (hot_tree_med < 40960.0);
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
  Printf.printf "bench305 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt305-%d-%d" w i;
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
    "bench305 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench305 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench305 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench305 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase305 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end

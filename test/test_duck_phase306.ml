(* Phase 306: daemon/helper protocol malformed
   frames (lion maintenance ordering).  Raw-socket
   probes against a spawned daemon: truncated
   header/payload, overlong length head, unknown op,
   invalid UTF-8 op/key, bad cell/int/arity/nkeys,
   empty and one-field frames, hello variants, batch
   nesting/count/argc/atomicity, pipelining, garbage
   desync, txn vanish mid-frame.  Probe-found holes:
   request field count was unbounded (8M empty fields
   in a 32MiB frame took daemon RSS 5MiB -> 381MiB;
   a 256MiB frame is 67M fields, an OOM kill), the
   request id was echoed unbounded, error messages
   echoed client fields unbounded, hello accepted
   0x1/+1/01, and the per-connection frame buffer
   retained its largest frame for the connection
   life.  Now requests cap at 1M fields in the
   validation walk (reply direction uncapped: a
   row_list reply legitimately carries rows x cols
   fields), ids over 256B refuse with id 0, echoes
   bound at 128B with an 8KiB wire backstop, hello
   must be exactly "1", and an oversize frame buffer
   drops back between frames.  Guard re-measures:
   hot tree Pss, fts_create vs sqlite rebuild,
   checkpoint tail, CJK superset, big base load
   full-region hash.  Synthetic 20000 rows, warmup 2
   + measure 5 medians where timed; ack fsync
   unchanged; PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase306.exe *)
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
      (Printf.sprintf "duck306-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench306 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase305 section present"
    (contains duck_doc "第三百零五阶段");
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
  Printf.printf "bench306 base_bytes=%d loadavg %s\n%!" base_len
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
  (* ---- dimension: daemon protocol malformed frames
     (phase306), raw socket against a spawned daemon
     on a synthetic small db ---- *)
  let mdir = tmpdir "malformed" in
  let mfile = Filename.concat mdir "m.duck" in
  let msock = Filename.concat mdir "m.sock" in
  let mpid = spawn mfile msock [] in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists msock));
  let put_u32 buf n =
    Buffer.add_char buf (Char.chr ((n lsr 24) land 0xff));
    Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
    Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
    Buffer.add_char buf (Char.chr (n land 0xff))
  in
  let raw_frame fields =
    let payload = Buffer.create 256 in
    List.iter
      (fun f ->
        put_u32 payload (String.length f);
        Buffer.add_string payload f)
      fields;
    let frame = Buffer.create (Buffer.length payload + 4) in
    put_u32 frame (Buffer.length payload);
    Buffer.add_buffer frame payload;
    Buffer.contents frame
  in
  let raw_write fd s =
    let rec go off =
      if off < String.length s then
        go (off + Unix.write_substring fd s off (String.length s - off))
    in
    go 0
  in
  let raw_read_exact fd n =
    let buf = Bytes.create n in
    let rec go got =
      if got = n then Some (Bytes.to_string buf)
      else
        match Unix.read fd buf got (n - got) with
        | 0 -> None
        | r -> go (got + r)
    in
    go 0
  in
  let u32_of s i =
    (Char.code s.[i] lsl 24)
    lor (Char.code s.[i + 1] lsl 16)
    lor (Char.code s.[i + 2] lsl 8)
    lor Char.code s.[i + 3]
  in
  let raw_read_frame fd =
    match raw_read_exact fd 4 with
    | None -> None
    | Some header -> (
        let len = u32_of header 0 in
        match raw_read_exact fd len with
        | None -> None
        | Some payload ->
            let rec go i acc =
              if i >= len then List.rev acc
              else
                let flen = u32_of payload i in
                go (i + 4 + flen)
                  (String.sub payload (i + 4) flen :: acc)
            in
            Some (go 0 []))
  in
  let raw_conn () =
    let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
    Unix.setsockopt_float fd Unix.SO_RCVTIMEO 15.0;
    Unix.connect fd (Unix.ADDR_UNIX msock);
    fd
  in
  let raw_hello fd =
    raw_write fd (raw_frame [ "1"; "hello"; "1" ]);
    raw_read_frame fd
  in
  let greeted_conn () =
    let fd = raw_conn () in
    ignore (raw_hello fd);
    fd
  in
  let call_raw fd fields =
    raw_write fd (raw_frame fields);
    raw_read_frame fd
  in
  let is_err_with needle = function
    | Some (_ :: "err" :: _kind :: msg :: _) -> contains msg needle
    | _ -> false
  in
  let daemon_rss_kib () =
    try
      let lines =
        String.split_on_char '\n'
          (read_file (Printf.sprintf "/proc/%d/status" mpid))
      in
      kib_field lines "VmRSS:"
    with Sys_error _ -> 0
  in
  let ping_ok () =
    let fd = greeted_conn () in
    let r = call_raw fd [ "9"; "ping" ] in
    Unix.close fd;
    r = Some [ "9"; "ok"; "pong" ]
  in
  let fd = greeted_conn () in
  ignore (call_raw fd [ "2"; "create_table"; "t"; "id"; "body" ]);
  ignore (call_raw fd [ "3"; "row_put"; "t"; "Tk1"; "Tv1" ]);
  Unix.close fd;
  (* truncated header / payload then close *)
  let fd = greeted_conn () in
  raw_write fd "\x00\x00";
  Unix.close fd;
  let fd = greeted_conn () in
  raw_write fd ("\x00\x00\x00\x64" ^ String.make 10 'x');
  Unix.close fd;
  check "truncated header/payload vanish: daemon alive exact"
    (ping_ok ());
  (* overlong length head *)
  let fd = greeted_conn () in
  raw_write fd "\xff\xff\xff\xff";
  let r = raw_read_frame fd in
  Unix.close fd;
  check "overlong length head classified, daemon alive"
    (is_err_with "frame over size bound" r && ping_ok ());
  (* unknown op, same connection stays usable *)
  let fd = greeted_conn () in
  let r1 = call_raw fd [ "4"; "no_such_op"; "a" ] in
  let r2 = call_raw fd [ "5"; "ping" ] in
  Unix.close fd;
  check "unknown op classified, same conn ping exact"
    (is_err_with "unknown op" r1 && r2 = Some [ "5"; "ok"; "pong" ]);
  (* invalid UTF-8 op refused; binary key round-trips *)
  let fd = greeted_conn () in
  let r1 = call_raw fd [ "4"; "\xff\xfe\x80" ] in
  ignore (call_raw fd [ "5"; "row_put"; "t"; "T\xff\xfe"; "Tv" ]);
  let r2 = call_raw fd [ "6"; "row_get"; "t"; "1"; "id"; "T\xff\xfe" ] in
  Unix.close fd;
  check "invalid utf8 op refused, binary key exact"
    (is_err_with "unknown op" r1
    && r2 = Some [ "6"; "ok"; "1"; "2"; "T\xff\xfe"; "Tv" ]);
  (* type mismatch family, state intact *)
  let fd = greeted_conn () in
  let bads =
    List.map (call_raw fd)
      [ [ "4"; "row_put"; "t"; "Xk"; "Tv" ];
        [ "4"; "row_put"; "t"; "I12x"; "Tv" ];
        [ "4"; "row_put"; "t" ];
        [ "4"; "row_get"; "t"; "zz"; "id"; "Tk1" ];
        [ "4"; "row_get"; "t"; "-1"; "id"; "Tk1" ] ]
  in
  let r = call_raw fd [ "7"; "row_get"; "t"; "1"; "id"; "Tk1" ] in
  Unix.close fd;
  check "bad cell/int/arity/nkeys classified, k1 intact"
    (List.for_all
       (function Some (_ :: "err" :: _) -> true | _ -> false)
       bads
    && r = Some [ "7"; "ok"; "1"; "2"; "Tk1"; "Tv1" ]);
  (* empty frame and one-field frame *)
  let fd = greeted_conn () in
  raw_write fd "\x00\x00\x00\x00";
  let r1 = raw_read_frame fd in
  Unix.close fd;
  let fd = greeted_conn () in
  let r2 = call_raw fd [ "only" ] in
  let r3 = call_raw fd [ "5"; "ping" ] in
  Unix.close fd;
  check "empty/one-field frame malformed, conn usable"
    (is_err_with "malformed request frame" r1
    && is_err_with "malformed request frame" r2
    && r3 = Some [ "5"; "ok"; "pong" ]);
  (* hello must be exactly "1" *)
  let hello_reply v =
    let fd = raw_conn () in
    raw_write fd (raw_frame [ "1"; "hello"; v ]);
    let r = raw_read_frame fd in
    Unix.close fd;
    r
  in
  check "hello 0x1/+1/01/2 refused unsupported, exact 1 ok"
    (List.for_all
       (fun v ->
         match hello_reply v with
         | Some (_ :: "err" :: "unsupported" :: _) -> true
         | _ -> false)
       [ "0x1"; "+1"; "01"; "2"; "" ]
    && hello_reply "1"
       = Some [ "1"; "ok"; "duck-daemon/1"; "proto=1" ]);
  (* batch nesting / lifecycle / count / argc refused;
     put-then-bad-cell atomic *)
  let fd = greeted_conn () in
  let batch_bads =
    List.map (call_raw fd)
      [ [ "4"; "batch"; "1"; "batch"; "1"; "0" ];
        [ "4"; "batch"; "1"; "begin"; "0" ];
        [ "4"; "batch"; "5"; "ping"; "0" ];
        [ "4"; "batch"; "-1" ];
        [ "4"; "batch"; "1"; "ping"; "999999999" ];
        [ "4"; "batch" ];
        [ "4"; "batch"; "2"; "row_put"; "3"; "t"; "Tk2"; "Tv2";
          "row_put"; "3"; "t"; "Xbad"; "Tv" ] ]
  in
  let r = call_raw fd [ "8"; "row_get"; "t"; "1"; "id"; "Tk2" ] in
  Unix.close fd;
  check "batch nest/lifecycle/count/argc refused, atomic k2 absent"
    (List.for_all
       (function Some (_ :: "err" :: _) -> true | _ -> false)
       batch_bads
    && r = Some [ "8"; "ok"; "0" ]);
  (* pipelined frames, garbage desync *)
  let fd = greeted_conn () in
  raw_write fd
    (raw_frame [ "4"; "ping" ] ^ raw_frame [ "5"; "ping" ]
   ^ raw_frame [ "6"; "stats" ]);
  let p1 = raw_read_frame fd in
  let p2 = raw_read_frame fd in
  let p3 = raw_read_frame fd in
  Unix.close fd;
  let fd = greeted_conn () in
  raw_write fd ("GARBAGE!" ^ raw_frame [ "4"; "ping" ]);
  let g = raw_read_frame fd in
  Unix.close fd;
  check "pipelined exact, garbage desync classified alive"
    (p1 = Some [ "4"; "ok"; "pong" ]
    && p2 = Some [ "5"; "ok"; "pong" ]
    && (match p3 with Some ("6" :: "ok" :: _) -> true | _ -> false)
    && is_err_with "frame over size bound" g && ping_ok ());
  (* txn vanish mid-frame: uncommitted discarded *)
  let fd = greeted_conn () in
  ignore (call_raw fd [ "4"; "begin" ]);
  ignore (call_raw fd [ "5"; "row_put"; "t"; "Ttx"; "Tv" ]);
  raw_write fd "\x00\x00";
  Unix.close fd;
  Unix.sleepf 0.3;
  let fd = greeted_conn () in
  let r = call_raw fd [ "6"; "row_get"; "t"; "1"; "id"; "Ttx" ] in
  Unix.close fd;
  check "txn vanish mid-frame discards, daemon alive"
    (r = Some [ "6"; "ok"; "0" ] && ping_ok ());
  (* field-count bound: 8M empty fields refused before
     decode, daemon RSS bounded *)
  let fd = greeted_conn () in
  let payload = Buffer.create (8_000_000 * 4) in
  for _ = 1 to 8_000_000 do
    Buffer.add_string payload "\x00\x00\x00\x00"
  done;
  let payload = Buffer.contents payload in
  let header = Buffer.create 4 in
  put_u32 header (String.length payload);
  raw_write fd (Buffer.contents header);
  raw_write fd payload;
  let r = raw_read_frame fd in
  Unix.close fd;
  Printf.printf "bench306 daemon rss after 8M-field frame %dKiB\n%!"
    (daemon_rss_kib ());
  check "8M empty fields count-bound refused, RSS <150MiB, alive"
    (is_err_with "frame field count over bound" r
    && daemon_rss_kib () < 150 * 1024 && ping_ok ());
  (* spool-path batch over the field cap refused;
     100k-op batch under cap exact *)
  let batch_fields n =
    let acc = ref [ string_of_int n; "batch"; "4" ] in
    for _ = 1 to n do
      acc := "0" :: "ping" :: !acc
    done;
    List.rev !acc
  in
  let fd = greeted_conn () in
  let r = call_raw fd (batch_fields 600_000) in
  Unix.close fd;
  check "spool batch 600k subops field-count refused"
    (is_err_with "frame field count over bound" r && ping_ok ());
  let fd = greeted_conn () in
  let r = call_raw fd (batch_fields 100_000) in
  Unix.close fd;
  check "batch 100k ping under cap exact reply"
    (match r with
     | Some ("4" :: "ok" :: "100000" :: rest) ->
         List.length rest = 200_000
     | _ -> false);
  (* oversize request id refused with id 0, conn usable;
     oversize-id batch refused too *)
  let fd = greeted_conn () in
  let r1 = call_raw fd [ String.make 100_000 'i'; "ping" ] in
  let r2 = call_raw fd [ "5"; "ping" ] in
  Unix.close fd;
  let fd = greeted_conn () in
  let big_id_batch =
    match batch_fields 50_000 with
    | _ :: rest -> String.make 1000 'i' :: rest
    | [] -> []
  in
  let r3 = call_raw fd big_id_batch in
  Unix.close fd;
  check "oversize id refused id 0, conn usable, batch too"
    (r1
     = Some [ "0"; "err"; "other"; "request id over size bound" ]
    && r2 = Some [ "5"; "ok"; "pong" ]
    && is_err_with "request id over size bound" r3);
  (* error echo bounds *)
  let fd = greeted_conn () in
  let e1 =
    call_raw fd
      [ "4"; "row_put"; "t"; "I" ^ String.make 100_000 '9'; "Tv" ]
  in
  let e2 = call_raw fd [ "4"; String.make 100_000 'x' ] in
  let e3 =
    call_raw fd
      [ "4"; "row_get"; "t"; String.make 100_000 '9'; "id"; "Tk1" ]
  in
  Unix.close fd;
  let msg_len = function
    | Some (_ :: "err" :: _ :: msg :: _) -> String.length msg
    | _ -> -1
  in
  check "error echoes bounded (cell/op <300B, wire <9KiB)"
    (msg_len e1 > 0 && msg_len e1 < 300 && msg_len e2 > 0
    && msg_len e2 < 300 && msg_len e3 > 0 && msg_len e3 < 9000
    && ping_ok ());
  kill_tree mfile mpid;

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
  Printf.printf "bench306 big base_bytes=%d\n%!" big_len;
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
      "bench306 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench306 big ab median load off=%.2f on=%.2f save \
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
      "bench306 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench306 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench306 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
    "bench306 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench306 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench306 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench306 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase306 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end

(* Phase 227: memory tenth cut -- widened cold-page
   eviction (per-section mask), pre-main constructor,
   slim read-only duck-reader binary in the package.

   Fixtures pin: mask 0 drops nothing, the default
   mask drops bytes on Linux and is idempotent,
   eviction is residency-only (exceptions and a
   sealed dlopen roundtrip still work afterwards --
   libcrypto/libz are dlopen'ed lazily and at worst
   refault the evicted dynsym pages), the reader
   binary links Duck_db but no Duck_serve/Duck_fts/
   Duck_sealed/Duck_cli/Duck_client symbols, serves
   the frame-protocol read subset over a database
   written by the full Duck_db (shared format),
   refuses write ops classified [unsupported], stays
   under an RSS budget on a synthetic fixture, the
   client reader resolution (env > sibling > None
   fallback), and the stage guard requiring the
   reader when named.  Synthetic data only.

   Needs the binaries built first:
     dune build -j 2 bin/duck_main.exe \
       bin/duck_reader_main.exe \
       test/test_duck_phase227.exe *)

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

let contains haystack needle =
  let n = String.length needle and h = String.length haystack in
  let rec go i =
    i + n <= h && (String.sub haystack i n = needle || go (i + 1))
  in
  go 0

let read_file path =
  let ic = open_in_bin path in
  let data = In_channel.input_all ic in
  close_in ic;
  data

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck227-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let mkdir_p dir =
  let rec go d =
    if d <> "/" && d <> "." && not (Sys.file_exists d) then begin
      go (Filename.dirname d);
      try Unix.mkdir d 0o755 with Unix.Unix_error _ -> ()
    end
  in
  go dir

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
  let starts =
    [ Sys.getcwd (); Filename.dirname Sys.argv.(0) ]
    |> List.map (fun dir ->
           if Filename.is_relative dir then
             Filename.concat (Sys.getcwd ()) dir
           else dir)
  in
  List.find_map (fun dir -> up dir 8) starts

let must = function Ok () -> () | Error e -> failwith e.D.message

(* ---- frame client (daemon protocol subset) ---- *)

let put_u32 buf n =
  Buffer.add_char buf (Char.chr ((n lsr 24) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 16) land 0xff));
  Buffer.add_char buf (Char.chr ((n lsr 8) land 0xff));
  Buffer.add_char buf (Char.chr (n land 0xff))

let write_frame fd fields =
  let payload_len =
    List.fold_left (fun acc f -> acc + 4 + String.length f) 0 fields
  in
  let frame = Buffer.create (payload_len + 4) in
  put_u32 frame payload_len;
  List.iter
    (fun f ->
      put_u32 frame (String.length f);
      Buffer.add_string frame f)
    fields;
  let s = Buffer.contents frame in
  let rec go off =
    if off < String.length s then
      go (off + Unix.write_substring fd s off (String.length s - off))
  in
  go 0

let read_exact fd buf off len =
  let rec go got =
    if got = len then true
    else
      match Unix.read fd buf (off + got) (len - got) with
      | 0 -> false
      | r -> go (got + r)
  in
  go 0

let u32_at buf i =
  (Char.code (Bytes.get buf i) lsl 24)
  lor (Char.code (Bytes.get buf (i + 1)) lsl 16)
  lor (Char.code (Bytes.get buf (i + 2)) lsl 8)
  lor Char.code (Bytes.get buf (i + 3))

let read_frame fd =
  let hdr = Bytes.create 4 in
  if not (read_exact fd hdr 0 4) then []
  else
    let n = u32_at hdr 0 in
    let payload = Bytes.create n in
    ignore (read_exact fd payload 0 n);
    let rec fields i acc =
      if i >= n then List.rev acc
      else
        let len = u32_at payload i in
        fields (i + 4 + len)
          (Bytes.sub_string payload (i + 4) len :: acc)
    in
    fields 0 []

let vmhwm_kib pid =
  try
    let ic = open_in (Printf.sprintf "/proc/%d/status" pid) in
    let rec go () =
      match In_channel.input_line ic with
      | None -> None
      | Some line ->
          if
            String.length line > 6
            && String.sub line 0 6 = "VmHWM:"
          then begin
            close_in ic;
            let parts =
              String.split_on_char ' ' line
              |> List.filter (fun s -> s <> "" && s <> "\t")
            in
            match parts with
            | _ :: n :: _ -> int_of_string_opt n
            | _ -> None
          end
          else go ()
    in
    go ()
  with Sys_error _ -> None

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  (* ---- eviction mask surface ---- *)
  check "mask 0 drops nothing" (D.drop_cold_pages_mask 0 = 0);
  let dropped = D.drop_cold_pages () in
  check "default mask drops bytes (Linux) or no-ops"
    (dropped >= 0
    && (Sys.os_type <> "Unix" || dropped > 0
       || not (Sys.file_exists "/proc/self/maps")));
  check "eviction idempotent" (D.drop_cold_pages () >= 0);
  check "single-section masks accepted"
    (List.for_all
       (fun m -> D.drop_cold_pages_mask m >= 0)
       [ 1; 2; 4; 8; 16; 32; 64; 127 ]);
  (* residency-only: exceptions still unwind *)
  let raised =
    try
      raise (Failure "phase227-probe")
    with Failure m -> m
  in
  check "exception unwinds after eviction"
    (raised = "phase227-probe");
  (* ---- shared-format fixture ---- *)
  let db_path = Filename.concat dir "reader.duck" in
  let db = D.open_db () in
  must (D.create_table_classified db "t" [ "id"; "body"; "n" ]);
  let body = String.make 190 'x' in
  for i = 0 to 1999 do
    must
      (D.insert_classified db "t"
         [
           D.Text (Printf.sprintf "k%08d" i);
           D.Text body;
           D.Int (Int64.of_int i);
         ])
  done;
  must (D.save_classified db db_path);
  (* residency-only: sealed dlopen path after eviction.
     The dynsym/gnu.hash pages were evicted above;
     dlopen(libcrypto/libz) must still resolve (at
     worst refaulting them). *)
  let plain = read_file db_path in
  (match
     Duck_sealed.seal_bytes ~mode:Duck_sealed.User_key
       ~passphrase:(Some "phase227-synthetic") ~machine_id:None
       ~iters:1000 plain
   with
   | Error e ->
       check ("seal after eviction: " ^ e.D.message) false
   | Ok sealed ->
       check "seal after eviction (dlopen path)"
         (String.length sealed > String.length plain);
       check "unseal roundtrip after eviction"
         (Duck_sealed.unseal_bytes
            ~passphrase:(Some "phase227-synthetic")
            ~machine_id:None sealed
          = Ok plain));
  (* ---- reader binary surface ---- *)
  (match repo_root () with
   | None -> check "repo root found" false
   | Some root ->
       let reader =
         Filename.concat root
           "_build/default/bin/duck_reader_main.exe"
       in
       let duck =
         Filename.concat root "_build/default/bin/duck_main.exe"
       in
       check "reader binary built" (Sys.file_exists reader);
       if Sys.file_exists reader then begin
         let bytes = read_file reader in
         check "reader links Duck_db" (contains bytes "Duck_db");
         List.iter
           (fun modname ->
             check ("reader does not link " ^ modname)
               (not (contains bytes modname)))
           [
             "Duck_serve"; "Duck_fts"; "Duck_sealed"; "Duck_cli";
             "Duck_client"; "Duck_domain"; "Duck_tokenizer";
             "Duck_geopoly";
           ];
         if Sys.file_exists duck then
           check "reader smaller than duck"
             (String.length bytes
              < (Unix.stat duck).Unix.st_size);
         (* one-shot open/get/list *)
         let run args =
           let ic =
             Unix.open_process_args_in reader
               (Array.of_list (reader :: args))
           in
           let data = In_channel.input_all ic in
           let code =
             match Unix.close_process_in ic with
             | Unix.WEXITED c -> c
             | _ -> -1
           in
           (code, data)
         in
         let code, out = run [ "open"; db_path ] in
         check "reader open lists table"
           (code = 0 && contains out "t\t2000");
         let code, out =
           run [ "get"; db_path; "t"; "id"; "k00001000" ]
         in
         check "reader get point row"
           (code = 0 && contains out "k00001000");
         let code, _ =
           run [ "get"; db_path; "t"; "id"; "k99999999" ]
         in
         check "reader get miss exits 1" (code = 1);
         (* serve subset + RSS budget *)
         let sock = Filename.concat dir "reader.sock" in
         let pid =
           Unix.create_process reader
             [| reader; "serve"; db_path; sock |]
             Unix.stdin Unix.stdout Unix.stderr
         in
         let deadline = Unix.gettimeofday () +. 5.0 in
         while
           (not (Sys.file_exists sock))
           && Unix.gettimeofday () < deadline
         do
           Unix.sleepf 0.02
         done;
         check "reader serve socket up" (Sys.file_exists sock);
         let fd = Unix.socket Unix.PF_UNIX Unix.SOCK_STREAM 0 in
         Unix.connect fd (Unix.ADDR_UNIX sock);
         write_frame fd [ "1"; "hello"; "1" ];
         let reply = read_frame fd in
         check "reader hello" (List.nth_opt reply 1 = Some "ok");
         write_frame fd
           [ "2"; "row_get"; "t"; "1"; "id"; "Tk00001000" ];
         let reply = read_frame fd in
         check "reader row_get hit"
           (List.nth_opt reply 1 = Some "ok"
           && List.nth_opt reply 2 = Some "1");
         (match vmhwm_kib pid with
          | Some kib ->
              check
                (Printf.sprintf
                   "reader point VmHWM %dKiB under 4608 budget"
                   kib)
                (kib < 4608)
          | None -> check "reader VmHWM readable or skipped" true);
         write_frame fd
           [ "3"; "row_put"; "t"; "Tk1"; "Tx"; "I1" ];
         let reply = read_frame fd in
         check "reader write op refused unsupported"
           (List.nth_opt reply 1 = Some "err"
           && List.nth_opt reply 2 = Some "unsupported");
         write_frame fd [ "4"; "row_list_stream"; "t" ];
         let total = ref 0 in
         let finished = ref false in
         while not !finished do
           let frame = read_frame fd in
           match frame with
           | _ :: "chunk" :: n :: _ ->
               total := !total + int_of_string n
           | _ :: "ok" :: n :: _ ->
               check "reader list total frame"
                 (int_of_string n = 2000);
               finished := true
           | _ -> finished := true
         done;
         check "reader list streamed all rows" (!total = 2000);
         (match vmhwm_kib pid with
          | Some kib ->
              check
                (Printf.sprintf
                   "reader list VmHWM %dKiB under 5632 budget" kib)
                (kib < 5632)
          | None -> check "reader VmHWM readable or skipped" true);
         write_frame fd [ "5"; "shutdown" ];
         ignore (read_frame fd);
         Unix.close fd;
         let _, status = Unix.waitpid [] pid in
         check "reader shutdown exits 0" (status = Unix.WEXITED 0)
       end;
       (* ---- stage guard requires reader when named ---- *)
       let stage = Filename.concat dir "stage" in
       let bin_dir = Filename.concat stage "package/bin" in
       mkdir_p bin_dir;
       List.iter
         (fun name ->
           let path = Filename.concat bin_dir name in
           let oc = open_out_bin path in
           output_string oc "x";
           close_out oc;
           Unix.chmod path 0o755)
         [ "opencode"; "duck"; "sqrequest" ];
       let guard =
         Filename.concat root "release/stage-guard.sh"
       in
       let run_guard () =
         Sys.command
           (Printf.sprintf "bash %s %s opencode duck sqrequest %s"
              (Filename.quote guard) (Filename.quote stage)
              "duck-reader")
       in
       check "stage guard fails without reader" (run_guard () <> 0);
       let path = Filename.concat bin_dir "duck-reader" in
       let oc = open_out_bin path in
       output_string oc "x";
       close_out oc;
       Unix.chmod path 0o755;
       check "stage guard passes with reader" (run_guard () = 0);
       let build_sh = read_file (Filename.concat root "release/build.sh") in
       check "build.sh stages duck-reader"
         (contains build_sh "duck_reader_main.exe"
         && contains build_sh "duck-reader"));
  (* ---- client reader resolution ---- *)
  check "reader env exe wins"
    (Duck_client.resolve_reader_exe_for ~self:"/nonexistent/opencode"
       ~env_exe:(Some "/opt/duck-reader")
     = Some "/opt/duck-reader");
  check "reader absent sibling is None fallback"
    (Duck_client.resolve_reader_exe_for
       ~self:(Filename.concat dir "opencode") ~env_exe:None
     = None);
  let sibling = Filename.concat dir "duck-reader" in
  let oc = open_out_bin sibling in
  output_string oc "x";
  close_out oc;
  Unix.chmod sibling 0o755;
  check "reader sibling resolved"
    (Duck_client.resolve_reader_exe_for
       ~self:(Filename.concat dir "opencode") ~env_exe:None
     = Some sibling);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

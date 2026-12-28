(* Phase 288: db-aware lazy entries that reach segment
   descriptors without passing base_fd/stale_base now
   offer the phase-287 identical-rename rebind:
   fold_rows / fold_rows_streaming (qualified fold
   delegates), rows_at_ordinals, lookup_many_by /
   lookup_meta_by / lookup_many_meta_by (no-index scan
   paths; indexed paths already rebound via base_fd),
   delete_where (qualified delegates), map_rows_journal.
   Before this phase each refused replaced-under-us
   after an identical-copy rename over a lazy base,
   forcing reload (probe-pinned); different-content
   rename, rename+append and FULL_DIGEST=off keep the
   refusal.  Guard re-measures: hot tree Pss,
   fts_create vs sqlite rebuild, checkpoint tail, CJK
   superset, big load full-region hash.  Synthetic
   shapes, warmup 2 + measure 5 medians where timed;
   ack fsync unchanged; PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe test/test_duck_phase288.exe *)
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
      (Printf.sprintf "duck288-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench288 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase288 section present"
    (contains duck_doc "第二百八十八阶段");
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
  Printf.printf "bench288 base_bytes=%d loadavg %s\n%!"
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
  (* ---- phase 288: db-aware lazy entries rebind ---- *)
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
  Printf.printf "bench288 base_len=%d\n%!" base_len;
  let identical_rename file =
    let copy = file ^ ".copy288" in
    copy_file file copy;
    Unix.rename copy file
  in
  (* fresh lazy load, then identical rename: the first
     touch is the entry under test *)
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
  (* fold_rows: count + n checksum exact *)
  let _, db = fresh "fold" in
  let fold_res =
    D.fold_rows_classified db "t" (0, 0L) (fun (c, s) row ->
        match row with
        | [ _; _; D.Int n ] -> (c + 1, Int64.add s n)
        | _ -> (c, s))
  in
  check "identical rename fold_rows exact"
    (fold_res = Ok (n_rows, 199990000L));
  (* fold_rows_streaming exact *)
  let _, db = fresh "foldstream" in
  check "identical rename fold_rows_streaming exact"
    (D.fold_rows_streaming_classified db "t" 0 (fun a _ -> a + 1)
     = Ok n_rows);
  (* rows_at_ordinals exact rows *)
  let _, db = fresh "ordinals" in
  let ord_res =
    D.rows_at_ordinals_classified db "t" [ 0; 7; 19999 ]
  in
  check "identical rename rows_at_ordinals exact"
    (match ord_res with
     | Ok [ (0, [ D.Text k0; _; D.Int 0L ]);
            (7, [ D.Text k7; b7; D.Int 7L ]);
            (19999, [ D.Text k9; _; D.Int 19999L ]) ] ->
         k0 = key_of 0 && k7 = key_of 7 && k9 = key_of 19999
         && b7 = D.Text (body_of 7)
     | _ -> false);
  (* lookup_many_by no-index scan exact *)
  let _, db = fresh "lookupmany" in
  check "identical rename lookup_many_by exact"
    (match
       D.lookup_many_by_classified db "t" "id"
         [ D.Text (key_of 7); D.Text "nope"; D.Text (key_of 19999) ]
     with
     | Ok [ [ [ D.Text k7; _; D.Int 7L ] ]; [];
            [ [ D.Text k9; _; D.Int 19999L ] ] ] ->
         k7 = key_of 7 && k9 = key_of 19999
     | _ -> false);
  (* lookup_meta_by / lookup_many_meta_by no-index exact *)
  let _, db = fresh "lookupmeta" in
  check "identical rename lookup_meta_by exact"
    (match D.lookup_meta_by_classified db "t" "id" (D.Text (key_of 7)) with
     | Ok [ m ] ->
         List.nth m.D.meta_cells 0
         = D.Meta_text_len (String.length (key_of 7))
     | _ -> false);
  let _, db = fresh "lookupmanymeta" in
  check "identical rename lookup_many_meta_by exact"
    (match
       D.lookup_many_meta_by_classified db "t" "id"
         [ D.Text (key_of 7); D.Text "nope" ]
     with
     | Ok [ [ _ ]; [] ] -> true
     | _ -> false);
  (* delete_where first touch, then save lands *)
  let del_file, db = fresh "deletewhere" in
  let del_res =
    D.delete_where_classified db "t" (fun row ->
        match row with D.Text k :: _ -> k = key_of 7 | _ -> false)
  in
  must
    (D.insert_classified db "s"
       [ D.Text "after-delete"; D.Text "lands" ]);
  check "identical rename delete_where exact, save lands"
    (del_res = Ok 1 && save_err db del_file = None
    && D.table_row_count (load_or_fail del_file) "t" = n_rows - 1
    && D.table_row_count (load_or_fail del_file) "s" = 4);
  (* map_rows_journal first touch exact, save lands *)
  let map_file, db = fresh "maprows" in
  let map_res =
    match D.find_table db "s" with
    | Some t ->
        D.map_rows_journal_classified db t (fun row ->
            match row with
            | [ D.Text k; D.Text b ] -> [ D.Text k; D.Text (b ^ "!") ]
            | other -> other)
    | None -> failwith "no s table"
  in
  check "identical rename map_rows_journal exact, save lands"
    (map_res = Ok () && save_err db map_file = None
    && (match
          D.lookup_by_classified (load_or_fail map_file) "s" "id"
            (D.Text "s0")
        with
        | Ok [ [ _; D.Text "small body 0!" ] ] -> true
        | _ -> false));
  (* qualified fold over attached lazy schema *)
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
  identical_rename att_file;
  check "identical rename attached qualified fold exact"
    (D.fold_rows_qualified_classified att_db "aux.t" 0
       (fun a _ -> a + 1)
     = Ok n_rows);
  (* second touch after rebind: fold then save lands,
     flip after rebind refused on fold, restore lands *)
  let two_file, db = fresh "twotouch" in
  let two_fold =
    D.fold_rows_classified db "t" 0 (fun a _ -> a + 1) = Ok n_rows
  in
  must
    (D.insert_classified db "s"
       [ D.Text "two-touch"; D.Text "lands" ]);
  let two_save = save_err db two_file = None in
  let two_acked = read_file two_file in
  flip_at two_file (base_len / 2);
  let two_mutated = read_file two_file in
  (* materialized by fold: flip caught at save gate *)
  let two_refused =
    match save_err db two_file with
    | Some m -> contains m "replaced under us"
    | None -> false
  in
  write_file two_file two_acked;
  check "fold rebind then save lands, flip refused, restore lands"
    (two_fold && two_save && two_refused
    && read_file two_file = two_acked
    && save_err db two_file = None);
  ignore two_mutated;
  (* negative: different-content rename (same size,
     middle flip) still refuses on the new entries,
     file untouched *)
  List.iter
    (fun (tag, run) ->
      let file = Filename.concat dir ("neg-" ^ tag ^ ".duck") in
      copy_file base_file file;
      let db = load_or_fail file in
      let repl = file ^ ".repl" in
      copy_file base_file repl;
      flip_at repl (base_len / 2);
      Unix.rename repl file;
      let mutated = read_file file in
      let res = run db in
      Printf.printf "bench288 neg %s refused=%b untouched=%b\n%!"
        tag res (read_file file = mutated);
      check ("different-content rename " ^ tag ^ " refused")
        (res && read_file file = mutated))
    [ ("fold",
       fun db ->
         refused_msg
           (D.fold_rows_classified db "t" 0 (fun a _ -> a + 1)
            |> Result.map ignore));
      ("ordinals",
       fun db ->
         refused_msg
           (D.rows_at_ordinals_classified db "t" [ 7 ]
            |> Result.map ignore));
      ("lookupmany",
       fun db ->
         refused_msg
           (D.lookup_many_by_classified db "t" "id"
              [ D.Text (key_of 7) ] |> Result.map ignore));
      ("deletewhere",
       fun db ->
         refused_msg
           (D.delete_where_classified db "t" (fun _ -> false)
            |> Result.map ignore)) ];
  (* negative: rename + external append (size moved)
     still refuses on fold *)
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
  check "rename+append fold refused"
    (refused_msg
       (D.fold_rows_classified app_db "t" 0 (fun a _ -> a + 1)
        |> Result.map ignore));
  (* bound: FULL_DIGEST=off identical rename fold
     keeps the refusal (windows cannot prove identity) *)
  let off_file = Filename.concat dir "off-fold.duck" in
  copy_file base_file off_file;
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "off";
  let off_db = load_or_fail off_file in
  identical_rename off_file;
  let off_res =
    D.fold_rows_classified off_db "t" 0 (fun a _ -> a + 1)
  in
  Unix.putenv "OPENCODE_DUCK_FULL_DIGEST" "on";
  Printf.printf "bench288 off fold res=%s\n%!"
    (match off_res with
     | Ok n -> "Ok " ^ string_of_int n
     | Error e -> "Error " ^ e.D.message);
  check "FULL_DIGEST=off identical rename fold refusal bound"
    (refused_msg (Result.map ignore off_res));
  (* phase287 re-pin: save-first rebind lands *)
  let rb_file, db = fresh "savefirst" in
  must
    (D.insert_classified db "s"
       [ D.Text "rb288"; D.Text "save first" ]);
  check "phase287 save-first rebind re-pin"
    (save_err db rb_file = None
    && D.table_row_count (load_or_fail rb_file) "s" = 4);
  (* cost: fold plain vs fold after identical rename
     (one full-region hash on first touch), and
     lookup_many plain (entry stat only).  Interleaved,
     warmup 2 + measure 5 medians. *)
  let fold_ab_run renamed rep =
    let file =
      Filename.concat dir
        (Printf.sprintf "fold-ab-%b-%d.duck" renamed rep)
    in
    copy_file base_file file;
    let db = load_or_fail file in
    if renamed then identical_rename file;
    let t0 = Unix.gettimeofday () in
    let ok =
      D.fold_rows_classified db "t" 0 (fun a _ -> a + 1)
      = Ok n_rows
    in
    let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    Printf.printf "bench288 fold ab renamed=%b rep%d ms=%.2f ok=%b\n%!"
      renamed rep ms ok;
    (ok, ms)
  in
  List.iter
    (fun rep ->
      ignore (fold_ab_run false (100 + rep));
      ignore (fold_ab_run true (100 + rep)))
    [ 0; 1 ];
  let fold_plain = ref [] and fold_renamed = ref [] in
  List.iter
    (fun rep ->
      fold_plain := fold_ab_run false rep :: !fold_plain;
      fold_renamed := fold_ab_run true rep :: !fold_renamed)
    [ 0; 1; 2; 3; 4 ];
  Printf.printf
    "bench288 fold ab median plain=%.2f renamed=%.2f loadavg %s\n%!"
    (median (List.map snd !fold_plain))
    (median (List.map snd !fold_renamed))
    (loadavg ());
  check "fold exact x5 both arms, renamed median <300ms"
    (List.for_all fst (!fold_plain @ !fold_renamed)
    && median (List.map snd !fold_renamed) < 300.0);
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
  Printf.printf "bench288 big base_bytes=%d\n%!" big_len;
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
      "bench288 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench288 big ab median load off=%.2f on=%.2f save \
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
      "bench288 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench288 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench288 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
                          "T" ^ Printf.sprintf "ckpt288-%d-%d" w i;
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
    "bench288 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench288 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench288 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench288 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);


  Printf.printf "phase288 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1

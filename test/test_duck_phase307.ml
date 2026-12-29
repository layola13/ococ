(* Phase 307: invalid UTF-8 / binary data (lion
   maintenance ordering).  Keys/values/table/column
   names with invalid UTF-8, NUL, CESU-8/WTF-8
   surrogate forms, overlong/truncated/5-6-byte
   forms, control bytes and long combining runs:
   storage, index, ordering, update/delete, compact,
   backup, dump/import, kv, JSON, daemon, sealed and
   sqlite convert are byte-exact (sqlite oracle for
   FTS hit sets and convert).  Probe-found holes:
   FTS unicode61 treated 5/6-byte, truncated and
   overlong sequences as separators where sqlite's
   permissive decoder makes them token characters
   glued to the word (documented bound since phase
   66), dump refused a whole db whose identifier
   carried control bytes although create/import
   accept them raw, and duplicate column names were
   accepted (sqlite refuses; lookup silently
   first-matched, export refused later).  Now the
   decoder matches sqlite's permissive model
   (greedy continuation consumption, wrap-bounded),
   dump emits identifiers raw like sqlite .dump,
   and duplicate columns refuse classified.  Guard
   re-measures: hot tree Pss, fts_create vs sqlite
   rebuild, checkpoint tail, CJK superset, big base
   load full-region hash.  Synthetic 20000 rows,
   warmup 2 + measure 5 medians where timed; ack
   fsync unchanged; PIE.  Needs binaries built:
   dune build -j 2 bin/duck_main.exe
   bin/duck_reader_main.exe
   test/test_duck_phase307.exe *)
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
      (Printf.sprintf "duck307-%s-%d" label (Unix.getpid ()))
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
  Printf.printf "bench307 loadavg_start %s\n%!" (loadavg ());
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase306 section present"
    (contains duck_doc "第三百零六阶段");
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
  Printf.printf "bench307 base_bytes=%d loadavg %s\n%!" base_len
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
  (* ---- dimension: invalid UTF-8 / binary data
     (phase307), synthetic small dbs, sqlite oracle
     for FTS tokenization ---- *)
  let hex s =
    let b = Buffer.create (2 * String.length s) in
    String.iter
      (fun c -> Printf.bprintf b "%02x" (Char.code c))
      s;
    Buffer.contents b
  in
  let vals =
    [ ("fffe", "\xff\xfe"); ("nul", "a\x00b");
      ("cesu", "\xed\xa0\x80\xed\xb0\x80");
      ("overlong", "\xc0\xaf"); ("trunc", "\xe4\xb8");
      ("lonecont", "\x80\x80");
      ("above10ffff", "\xf4\x90\x80\x80");
      ("fivebyte", "\xf8\x88\x80\x80\x80");
      ("sixbyte", "\xfc\x84\x80\x80\x80\x80");
      ("hello-ff", "hello\xffworld");
      ("combining",
       "e"
       ^ String.concat ""
           (List.init 5000 (fun _ -> "\xcc\x81")));
      ("quote-ff", "a'\xff\"b\\c");
      ("ctrl", "\x01\x02\x7f\x1b[31m") ]
  in
  let vdir = tmpdir "binary" in
  let vdb = D.open_db () in
  must (D.create_table_classified vdb "t" [ "id"; "body" ]);
  List.iter
    (fun (_, v) ->
      must
        (D.insert_classified vdb "t"
           [ D.Text v; D.Text v ]))
    vals;
  (match D.create_index vdb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  let lookup_exact db =
    List.for_all
      (fun (_, v) ->
        D.lookup_by_classified db "t" "id" (D.Text v)
        = Ok [ [ D.Text v; D.Text v ] ])
      vals
  in
  check "binary values insert+index lookup exact"
    (lookup_exact vdb);
  let sorted_vals =
    List.sort
      (fun a b -> D.compare_cell (D.Text a) (D.Text b))
      (List.map snd vals)
  in
  check "binary order is memcmp (sqlite BINARY)"
    (sorted_vals
     = List.sort String.compare (List.map snd vals));
  let vfile = Filename.concat vdir "v.duck" in
  must (D.save_classified vdb vfile);
  let vdb2 = load_or_fail vfile in
  check "binary values save+reload lookup exact"
    (lookup_exact vdb2);
  (* update/delete by binary key, compact, backup *)
  let udb = D.open_db () in
  must (D.create_table_classified udb "t" [ "id"; "body" ]);
  List.iter
    (fun (k, v) ->
      must
        (D.insert_classified udb "t"
           [ D.Text v; D.Text k ]))
    vals;
  (match D.create_index udb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  check "binary key update exact x13"
    (List.for_all
       (fun (k, v) ->
         D.update_by_key_classified udb "t" "id"
           (D.Text v)
           (function
             | [ D.Text _; D.Text _ ] ->
                 [ D.Text v; D.Text ("upd-" ^ k) ]
             | r -> r)
         = Ok 1)
       vals);
  let ufile = Filename.concat vdir "u.duck" in
  must (D.save_classified udb ufile);
  must (D.compact_classified udb ufile);
  check "binary compact reload rows exact"
    (match D.select_all_classified (load_or_fail ufile) "t" with
     | Ok rows ->
         List.sort compare rows
         = List.sort compare
             (List.map
                (fun (k, v) ->
                  [ D.Text v; D.Text ("upd-" ^ k) ])
                vals)
     | Error _ -> false);
  check "binary key delete exact x13"
    (List.for_all
       (fun (_, v) ->
         D.delete_by_key_classified udb "t" "id"
           (D.Text v)
         = Ok 1)
       vals);
  let bkfile = Filename.concat vdir "backup.duck" in
  check "binary backup exact"
    (match D.backup_db vdb bkfile with
     | Ok _ -> lookup_exact (load_or_fail bkfile)
     | Error _ -> false);
  (* names: invalid/NUL/empty/quote/CESU exact,
     duplicate columns refused (phase307 fix) *)
  let ndb = D.open_db () in
  let name_cases =
    [ ("invalid", "\xff\xfe", [ "a" ]);
      ("nul", "a\x00b", [ "a" ]);
      ("empty", "", [ "a" ]);
      ("ctrl", "a\x01b", [ "a" ]);
      ("newline", "a\nb", [ "a" ]);
      ("quote", "a\"b", [ "a'b" ]);
      ("cesu", "\xed\xa0\x80", [ "\xed\xb0\x80" ]);
      ("invalid-col", "t1", [ "\xff\xfe" ]);
      ("nul-col", "t2", [ "a\x00b" ]);
      ("empty-col", "t3", [ "" ]);
      ("long-col", "t4", [ String.make 1000 'c' ]) ]
  in
  check "binary/control/empty/long names create exact"
    (List.for_all
       (fun (_, name, cols) ->
         D.create_table_classified ndb name cols = Ok ())
       name_cases);
  check "duplicate column names refused classified"
    (match
       D.create_table_classified ndb "dup" [ "a"; "a" ]
     with
     | Error e -> contains e.D.message "duplicate column"
     | Ok () -> false);
  List.iter
    (fun (_, name, cols) ->
      must
        (D.insert_classified ndb name
           (List.map (fun _ -> D.Text "x") cols)))
    name_cases;
  let nfile = Filename.concat vdir "names.duck" in
  must (D.save_classified ndb nfile);
  let ndb2 = load_or_fail nfile in
  check "binary names save+reload select exact"
    (List.for_all
       (fun (_, name, cols) ->
         D.select_all_classified ndb2 name
         = Ok [ List.map (fun _ -> D.Text "x") cols ])
       name_cases);
  (* dump/import: values hex/literal exact, control
     identifiers raw (phase307 fix), redump identical *)
  let dump_roundtrip db table expected_rows =
    match D.dump_db db with
    | Error _ -> false
    | Ok (text, _) -> (
        match D.import_dump text with
        | Error _ -> false
        | Ok (db3, _) ->
            D.select_all_classified db3 table
            = Ok expected_rows
            &&
            match D.dump_db db3 with
            | Ok (text2, _) -> text2 = text
            | Error _ -> false)
  in
  check "binary values dump/import/redump exact"
    (match D.dump_db vdb with
     | Error _ -> false
     | Ok (text, _) -> (
         not (contains text "\xef\xbf\xbd")
         &&
         match D.import_dump text with
         | Error _ -> false
         | Ok (db3, _) ->
             lookup_exact db3
             &&
             match D.dump_db db3 with
             | Ok (text2, _) -> text2 = text
             | Error _ -> false));
  check "control/NUL/newline names dump roundtrip exact"
    (dump_roundtrip ndb "a\x00b" [ [ D.Text "x" ] ]
     && dump_roundtrip ndb "a\nb" [ [ D.Text "x" ] ]);
  (* kv binary keys/values + scan order *)
  let kvdb = D.open_db () in
  (match D.kv_init kvdb with
   | Ok () -> ()
   | Error e -> failwith e);
  check "kv binary set/get exact"
    (List.for_all
       (fun (_, v) ->
         D.kv_set_classified kvdb ~now_ms:1000L v v
         = Ok ()
         && D.kv_get_classified kvdb v = Ok (Some v))
       vals);
  check "kv scan order memcmp"
    (match D.kv_scan_prefix_classified kvdb "" with
     | Ok rows ->
         List.map fst rows = sorted_vals
     | Error _ -> false);
  (* JSON: raw high bytes like sqlite json_quote,
     NUL/control escaped, internal roundtrip exact;
     lone surrogate escape is U+FFFD (documented) *)
  check "json binary roundtrip exact, no FFFD injection"
    (List.for_all
       (fun (_, v) ->
         let s = Json.to_string (Json.String v) in
         (not (contains s "\xef\xbf\xbd"))
         &&
         match Json.parse s with
         | Ok (Json.String v2) -> v2 = v
         | _ -> false)
       vals);
  check "json lone surrogate escape -> U+FFFD pinned"
    (match Json.parse "\"\\ud800x\"" with
     | Ok (Json.String s) -> s = "\xef\xbf\xbdx"
     | _ -> false);
  (* sealed roundtrip byte-identical *)
  let sfile = Filename.concat vdir "sealed.duck" in
  let ufile2 = Filename.concat vdir "unsealed.duck" in
  check "sealed binary roundtrip identical"
    (match
       Duck_sealed.seal_file ~mode:Duck_sealed.Machine
         ~passphrase:None
         ~machine_id:(Some "synthetic-machine-307")
         vfile sfile
     with
     | Error _ -> false
     | Ok () -> (
         match
           Duck_sealed.unseal_file ~passphrase:None
             ~machine_id:(Some "synthetic-machine-307")
             sfile ufile2
         with
         | Ok () -> read_file ufile2 = read_file vfile
         | Error _ -> false));
  (* daemon roundtrip binary key/value/name *)
  let dfile = Filename.concat vdir "daemon.duck" in
  let dsock = Filename.concat vdir "daemon.sock" in
  let dpid = spawn dfile dsock [] in
  ignore
    (wait_until ~timeout_s:5.0 (fun () ->
         Sys.file_exists dsock));
  let dclient = connect dsock dfile in
  let dcall op args = Duck_serve.call dclient op args in
  ignore (dcall "create_table" [ "t"; "id"; "body" ]);
  check "daemon binary row_put/row_get exact"
    (List.for_all
       (fun (_, v) ->
         match dcall "row_put" [ "t"; "T" ^ v; "T" ^ v ] with
         | Ok _ ->
             dcall "row_get" [ "t"; "1"; "id"; "T" ^ v ]
             = Ok [ "1"; "2"; "T" ^ v; "T" ^ v ]
         | Error _ -> false)
       vals);
  kill_tree dfile dpid;
  (* FTS unicode61 permissive decode (phase307 fix):
     truncated/overlong/5-6-byte/above-range forms are
     token characters glued as sqlite, invalid bytes
     and CESU separate; oracle = sqlite3 fts5vocab
     hit sets on the same documents *)
  let fdb = D.open_db () in
  must (D.create_table_classified fdb "docs" [ "id"; "body" ]);
  let docs =
    [ (1, "hello\xffworld again");
      (2, "\xed\xa0\x80hello");
      (3, "hello\x00world");
      (4, "caf\xc3\xa9 \xff\xfe na\xc3\xafve");
      (5, "\xf4\x90\x80\x80hello\xf8\x88\x80\x80\x80world");
      (6, "\xe4\xb8hello");
      (7, "\xe0\x83\xa9hello");
      (8, "\xfc\x84\x80\x80\x80\x80hello");
      (9, "hello\xe4\xb8");
      (10, "\xc1\xa1hello");
      (11, "e"
           ^ String.concat ""
               (List.init 5000 (fun _ -> "\xcc\x81"))
           ^ " tail") ]
  in
  List.iter
    (fun (id, body) ->
      must
        (D.insert_classified fdb "docs"
           [ D.Int (Int64.of_int id); D.Text body ]))
    docs;
  let ffile = Filename.concat vdir "fts.duck" in
  must (D.save_classified fdb ffile);
  (match Duck_fts.create fdb "docs_fts" "docs" "body" with
   | Ok _ -> ()
   | Error e -> failwith e.D.message);
  must (D.save_classified fdb ffile);
  let fmgr = Duck_fts.create_manager ffile in
  must (Duck_fts.refresh fmgr fdb "docs_fts");
  let duck_ids query =
    match Duck_fts.search fmgr fdb "docs_fts" query 100 with
    | Ok (_, hits) ->
        List.sort compare
          (List.map
             (fun (_, row) ->
               match row with
               | D.Int id :: _ -> Int64.to_int id
               | _ -> -1)
             hits)
    | Error e -> failwith (query ^ ": " ^ e.D.message)
  in
  check "fts binary docs hello/world/phrase hit sets"
    (duck_ids "hello" = [ 1; 2; 3; 10 ]
     && duck_ids "world" = [ 1; 3 ]
     && duck_ids "\"hello world\"" = [ 1; 3 ]
     && duck_ids "tail" = [ 11 ]);
  (* sqlite oracle on identical docs *)
  let oracle_db = Filename.concat vdir "oracle.db" in
  let sql_escape s =
    String.concat "''" (String.split_on_char '\'' s)
  in
  let oracle_sql =
    "create virtual table f using fts5(body);\n"
    ^ String.concat ""
        (List.map
           (fun (id, body) ->
             Printf.sprintf
               "insert into f(rowid,body) values(%d,cast(x'%s' as text));\n"
               id (hex body))
           docs)
    ^ "select 'hello',group_concat(rowid) from (select rowid from f where f match 'hello' order by rowid);\n"
    ^ "select 'world',group_concat(rowid) from (select rowid from f where f match 'world' order by rowid);\n"
    ^ "select 'phrase',group_concat(rowid) from (select rowid from f where f match '\"hello world\"' order by rowid);\n"
    ^ "select 'tail',group_concat(rowid) from (select rowid from f where f match 'tail' order by rowid);\n"
  in
  ignore sql_escape;
  let ocode, oout =
    run_capture
      [| "sqlite3"; oracle_db; oracle_sql |]
  in
  Printf.printf "bench307 fts oracle rc=%d\n%s%!" ocode oout;
  check "fts hit sets match sqlite oracle"
    (ocode = 0
     && contains oout "hello|1,2,3,10"
     && contains oout "world|1,3"
     && contains oout "phrase|1,3"
     && contains oout "tail|11");
  (* sqlite convert: invalid TEXT/BLOB bytes exact,
     export writes invalid-UTF8 text as BLOB *)
  let conv_db = Filename.concat vdir "conv.db" in
  let ccode, _ =
    run_capture
      [| "sqlite3"; conv_db;
         "create table t(id,body);"
         ^ "insert into t values(cast(x'fffe' as text),cast(x'610062' as text));"
         ^ "insert into t values(x'fffe',x'626c6f62');"
         ^ "insert into t values(cast(x'eda080' as text),x'0102');" |]
  in
  check "sqlite convert oracle setup" (ccode = 0);
  check "sqlite import binary bytes exact"
    (match
       Sqlite_file.import_to_duck_classified conv_db
     with
     | Error _ -> false
     | Ok (idb, _) -> (
         match D.select_all_classified idb "t" with
         | Ok rows ->
             List.sort compare rows
             = List.sort compare
                 [ [ D.Text "\xff\xfe"; D.Text "a\x00b" ];
                   [ D.Text "\xff\xfe"; D.Text "blob" ];
                   [ D.Text "\xed\xa0\x80";
                     D.Text "\x01\x02" ] ]
         | Error _ -> false));
  let exp_db = Filename.concat vdir "exported.db" in
  check "sqlite export binary bytes exact (blob form)"
    (match
       Sqlite_file.write_sqlite_file_with_options_classified
         vdb Sqlite_file.no_write_options exp_db
     with
     | Error _ -> false
     | Ok _ ->
         let code, out =
           run_capture
             [| "sqlite3"; exp_db;
                "select count(*) from t where hex(id)=hex(body);" |]
         in
         code = 0 && contains out "13");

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
  Printf.printf "bench307 big base_bytes=%d\n%!" big_len;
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
      "bench307 big ab %s rep%d load_ms=%.2f save_ms=%.2f ok=%b\n%!"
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
    "bench307 big ab median load off=%.2f on=%.2f save \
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
      "bench307 hot rep%d create_ms=%.1f first_ms=%.1f \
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
    "bench307 hot median tree_Pss=%.0fKiB create_ms=%.1f \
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
  Printf.printf "bench307 %s (rc=%d) duck_create_median_ms=%.1f\n%!"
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
    "bench307 checkpoint guard ok=%b n=%d p50_ms=%.1f \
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
  Printf.printf "bench307 cjk oracle rc=%d\n%s%!" ocode oout;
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
       Printf.printf "bench307 cjk guard duck=%s sqlite=%s\n%!"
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
         "bench307 cjk guard database duck=%s sqlite=%s\n%!"
         (String.concat ","
            (List.map string_of_int (duck_ids "database")))
         (String.concat ","
            (List.map string_of_int sqlite_ids));
       check "cjk mixed database order agrees (guard)"
         (duck_ids "database" = sqlite_ids)
   | None -> check "database oracle present (guard)" false);

  Printf.printf "phase307 %d/%d ok loadavg %s\n%!"
    (!total - !failures) !total (loadavg ());
  if !failures > 0 then exit 1
  end

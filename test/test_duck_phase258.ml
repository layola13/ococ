(* Phase 258: FTS full-build speed (ASCII run
   tokenizer fast path, no-span tokenize for the
   build path, single-column add_doc grouping,
   presized build tables, exact-size row keys,
   encode/persist micro-allocations) and burst
   process-tree RSS (posting cell canonical token
   replacing the intern table, 8-word initial
   posting buffers, 5/4 trim, rows-lazy indexes
   dropping the docs hash and deferring doc
   terms after a build-shaped sync).  Same
   synthetic 20000-row shape as phase251-257
   (id index, ~200B bodies, FTS on body);
   bench258 lines are median-of-reps where
   repeated, checks are semantic / loose only.
   Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe
     test/test_duck_phase258.exe *)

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
      (Printf.sprintf "duck258-%s-%d" label (Unix.getpid ()))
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

let vm_kib field pid =
  try
    let status = read_file (Printf.sprintf "/proc/%d/status" pid) in
    String.split_on_char '\n' status
    |> List.find_map (fun line ->
           if contains line field then
             match String.split_on_char ' ' line
                   |> List.filter (fun x -> x <> "" && x <> "\t") with
             | _ :: n :: _ -> int_of_string_opt (String.trim n)
             | _ -> None
           else None)
  with Sys_error _ -> None

let vmhwm_kib pid = vm_kib "VmHWM:" pid
let vmrss_kib pid = vm_kib "VmRSS:" pid

let copy_file src dst =
  let data = read_file src in
  let oc = open_out_bin dst in
  Fun.protect ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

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

let bench label reps f =
  let ts =
    List.init reps (fun _ ->
        let t0 = Unix.gettimeofday () in
        ignore (f ());
        (Unix.gettimeofday () -. t0) *. 1000.0)
  in
  let med = median ts in
  Printf.printf "bench258 %s median_ms=%.3f reps=%d\n%!" label
    med reps;
  med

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
  check "duck binary built" (Sys.file_exists duck);
  check "reader binary built" (Sys.file_exists reader);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase258 section present"
    (contains duck_doc "第二百五十八阶段");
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

  let dir = tmpdir "bench" in

  (* ---- tokenizer: ASCII fast path equals the
     general path.  A separators override naming
     a character absent from the text forces the
     general path with identical ASCII semantics,
     so spans must match exactly. ---- *)
  let plain_opts = Duck_fts.default_u61_options in
  let general_opts =
    { plain_opts with
      Duck_tokenizer.u61_overrides =
        [ (false, "\xc3\xa9") ] }
  in
  let ascii_texts =
    [ ""; "hello"; "Hello WORLD row123"; "a b  c\td\ne";
      "ABC123def456"; "x_y-z.w,q"; "  leading and trailing  ";
      "MiXeD123CaSe456"; "0123456789"; "!!!???...";
      "database cache session message turn storage index";
      "A"; "Z9"; "a1B2c3"; "word"; "two words";
      "under_score dash-es dot.net slash/path colon:here";
      String.init 500 (fun i ->
          Char.chr (32 + (i * 37 mod 95))) ]
  in
  check "ascii fast path spans equal general path"
    (List.for_all
       (fun text ->
         Duck_fts.tokenize_spans_u61 plain_opts text
         = Duck_fts.tokenize_spans_u61 general_opts text)
       ascii_texts);
  check "ascii fast path exact tokens"
    (Duck_fts.tokenize "Hello WORLD row123"
     = [ "hello"; "world"; "row123" ]
     && Duck_fts.tokenize "a_b-c.d" = [ "a"; "b"; "c"; "d" ]);
  (* mixed ASCII / non-ASCII / CJK / marks *)
  let mixed_texts =
    [ "caf\xc3\xa9 DATABASE"; "ab\xe4\xb8\xad\xe6\x96\x87cd";
      "\xe4\xb8\xad\xe6\x96\x87 test \xe4\xb8\xad\xe6\x96\x87";
      "a\xcc\x81b c"; "\xcc\x81 standalone";
      "na\xc3\xafve fa\xc3\xa7ade 123";
      "ABC\xe4\xb8\xadDEF ghi";
      "\xf0\x9f\x98\x80 emoji separator test";
      "invalid \xff\xfe bytes here";
      "overlong \xc0\xaf separator" ]
  in
  check "tokenize_with equals spans projection (mixed)"
    (List.for_all
       (fun text ->
         List.map
           (fun (t, _, _) -> t)
           (Duck_fts.tokenize_spans text)
         = Duck_fts.tokenize text)
       (ascii_texts @ mixed_texts));
  let tok_of_spec spec =
    match Duck_fts.tokenizer_of_string spec with
    | Ok t -> t
    | Error e -> failwith e.D.message
  in
  check "tokenize_with equals spans (porter/rd0/rd2/ascii/trigram)"
    (List.for_all
       (fun spec ->
         let tokenizer = tok_of_spec spec in
         List.for_all
           (fun text ->
             List.map
               (fun (t, _, _) -> t)
               (Duck_fts.tokenize_spans_with tokenizer text)
             = Duck_fts.tokenize_with tokenizer text)
           (ascii_texts @ mixed_texts))
       [ "porter unicode61"; "unicode61 remove_diacritics 0";
         "unicode61 remove_diacritics 2"; "ascii";
         "trigram" ]);
  check "tokenchars override still joins underscore"
    (Duck_fts.tokenize_with
       (tok_of_spec "unicode61 tokenchars '_'")
       "a_b c"
     = [ "a_b"; "c" ]);
  check "cjk bigram shape unchanged"
    (Duck_fts.tokenize "ab\xe4\xb8\xad\xe6\x96\x87cd"
     = [ "ab"; "\xe4\xb8\xad"; "\xe4\xb8\xad\xe6\x96\x87";
         "\xe6\x96\x87"; "cd" ]);

  (* ---- row_key_base: exact-size assembly equals
     the old Buffer framing ---- *)
  let old_row_key_base row =
    let buf = Buffer.create 64 in
    List.iter
      (function
        | D.Null -> Buffer.add_string buf "N;"
        | D.Int i ->
            Buffer.add_string buf "I";
            Buffer.add_string buf (Int64.to_string i);
            Buffer.add_char buf ';'
        | D.Text s ->
            Buffer.add_string buf "T";
            Buffer.add_string buf
              (string_of_int (String.length s));
            Buffer.add_char buf ':';
            Buffer.add_string buf s;
            Buffer.add_char buf ';')
      row;
    let contents = Buffer.contents buf in
    Digest.to_hex
      (D.lane128_sub contents 0 (String.length contents))
  in
  check "row_key_base framing unchanged"
    (List.for_all
       (fun row ->
         Duck_fts.row_key_base row = old_row_key_base row)
       [ []; [ D.Null ]; [ D.Int 0L ]; [ D.Int (-1L) ];
         [ D.Int Int64.max_int ]; [ D.Int Int64.min_int ];
         [ D.Int 1234567890123456789L ];
         [ D.Text "" ]; [ D.Text "hello" ];
         [ D.Text (String.make 1000 'x') ];
         [ D.Text "k00000001"; D.Text (body_of 7); D.Int 7L ];
         [ D.Null; D.Int (-42L); D.Text "\xe4\xb8\xad\xe6\x96\x87" ] ]);

  (* put_key compact form boundaries *)
  let put_key_bytes key =
    let buf = Buffer.create 64 in
    Duck_fts.put_key buf key;
    Buffer.contents buf
  in
  let hex32 = "0123456789abcdef0123456789abcdef" in
  check "put_key compact occ forms"
    (String.length (put_key_bytes (hex32 ^ "#0")) = 18
     && String.length (put_key_bytes (hex32 ^ "#9")) = 18
     && String.length (put_key_bytes (hex32 ^ "#10")) = 18
     && String.length (put_key_bytes (hex32 ^ "#123456")) = 20);
  check "put_key raw form for non-canonical keys"
    (let raw key =
       let bytes = put_key_bytes key in
       bytes.[0] = '\000'
     in
     raw (hex32 ^ "#007")
     && raw (hex32 ^ "#12345678901234567890123")
     && raw ("0123456789ABCDEF0123456789ABCDEF#0")
     && raw "not-a-digest-key"
     && raw (hex32 ^ "#-1")
     && raw (hex32 ^ "#"));

  (* ---- small semantic exactness: single-column
     fast add_doc, duplicates past occurrence 9
     (put_key two-digit occurrence), sidecar
     roundtrip + corrupt rebuild ---- *)
  let small_file = Filename.concat dir "small.duck" in
  let sdb = D.open_db () in
  must (D.create_table_classified sdb "d" [ "id"; "body" ]);
  (match D.create_index sdb "d" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  let put id body =
    must
      (D.insert_classified sdb "d" [ D.Text id; D.Text body ])
  in
  put "a" "alpha beta gamma delta gamma";
  put "b" "beta gamma delta epsilon";
  put "c" "alpha beta beta beta";
  for _ = 1 to 12 do put "dup" "identical body text" done;
  put "empty" "";
  put "upper" "DATABASE Cache SESSION";
  (match
     Duck_fts.create_with_tokenizer sdb "d_fts" "d" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "small fts create");
  must (D.save_classified sdb small_file);
  let smgr = Duck_fts.create_manager small_file in
  let ssearch mgr q =
    match Duck_fts.search mgr sdb "d_fts" q 100 with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let ids_of hits =
    List.map
      (fun (_, row) ->
        match row with D.Text id :: _ -> id | _ -> "?")
      hits
    |> List.sort compare
  in
  check "single-col term/phrase/prefix/NEAR exact"
    (ids_of (ssearch smgr "alpha") = [ "a"; "c" ]
     && ids_of (ssearch smgr "\"alpha beta\"") = [ "a"; "c" ]
     && ids_of (ssearch smgr "gam*") = [ "a"; "b" ]
     && ids_of (ssearch smgr "NEAR(delta epsilon, 1)") = [ "b" ]
     && ids_of (ssearch smgr "database") = [ "upper" ]);
  check "duplicate docs distinct past occ 9"
    (List.length (ssearch smgr "identical") = 12);
  (match Duck_fts.stats smgr sdb "d_fts" with
   | Ok st -> check "small stats docs exact" (st.Duck_fts.docs = 17)
   | Error _ -> check "small stats docs exact" false);
  let smgr2 = Duck_fts.create_manager small_file in
  check "sidecar roundtrip exact (occ>=10 keys)"
    (ids_of (ssearch smgr2 "alpha") = [ "a"; "c" ]
     && List.length (ssearch smgr2 "identical") = 12);
  let oc = open_out_bin (small_file ^ ".ftsidx") in
  output_string oc "garbage-not-a-sidecar";
  close_out oc;
  let smgr3 = Duck_fts.create_manager small_file in
  check "corrupt sidecar rebuild exact"
    (ids_of (ssearch smgr3 "alpha") = [ "a"; "c" ]
     && List.length (ssearch smgr3 "identical") = 12);
  (* churn on the rebuilt index *)
  ignore
    (diec (D.delete_by_key_classified sdb "d" "id" (D.Text "b")));
  put "e" "alpha zeta gamma gamma gamma";
  must (D.save_classified sdb small_file);
  check "single-col churn delete/insert exact"
    (ids_of (ssearch smgr3 "epsilon") = []
     && ids_of (ssearch smgr3 "zeta") = [ "e" ]
     && ids_of (ssearch smgr3 "\"gamma gamma\"") = [ "e" ]);

  (* ---- terms-deferred + docs-hash drop after a
     build-shaped sync (drop_doc_rows manager,
     >1024 docs), then removal/insert churn ---- *)
  let defer_file = Filename.concat dir "defer.duck" in
  let ddb = D.open_db () in
  must (D.create_table_classified ddb "t" [ "id"; "body"; "n" ]);
  (match D.create_index ddb "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  for i = 0 to 2999 do
    must
      (D.insert_classified ddb "t"
         [ D.Text (key_of i); D.Text (body_of i);
           D.Int (Int64.of_int i) ])
  done;
  (match
     Duck_fts.create_with_tokenizer ddb "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "defer fts create");
  must (D.save_classified ddb defer_file);
  let dmgr = Duck_fts.create_manager defer_file in
  dmgr.Duck_fts.drop_doc_rows <- true;
  let dsearch q =
    match Duck_fts.search dmgr ddb "t_fts" q 100 with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  check "defer build search exact"
    (List.length (dsearch "\"database cache\"") = 100);
  (match Hashtbl.find_opt dmgr.Duck_fts.indexes "t_fts" with
   | Some idx ->
       check "build sync defers terms + drops docs hash"
         (idx.Duck_fts.terms_deferred && idx.Duck_fts.docs_lazy
          && Hashtbl.length idx.Duck_fts.docs = 0)
   | None -> check "build sync defers terms + drops docs hash" false);
  for i = 0 to 99 do
    ignore
      (diec
         (D.delete_by_key_classified ddb "t" "id"
            (D.Text (key_of i))))
  done;
  must
    (D.insert_classified ddb "t"
       [ D.Text "zzdefer"; D.Text "zzdefer unique body";
         D.Int 1L ]);
  must (D.save_classified ddb defer_file);
  check "deferred-terms removal sync exact"
    (List.length (dsearch "zzdefer") = 1
     && List.length (dsearch "row50") = 0
     && List.length (dsearch "row150") = 1);
  (match Duck_fts.stats dmgr ddb "t_fts" with
   | Ok st ->
       check "defer stats docs exact" (st.Duck_fts.docs = 2901)
   | Error _ -> check "defer stats docs exact" false);
  (* second churn: terms now exact, still correct *)
  ignore
    (diec
       (D.delete_by_key_classified ddb "t" "id"
          (D.Text "zzdefer")));
  must (D.save_classified ddb defer_file);
  check "post-rebuild churn exact"
    (List.length (dsearch "zzdefer") = 0
     && List.length (dsearch "\"database cache\"") = 100);

  (* ---- 20k shape ---- *)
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
  must (D.create_table_classified db "small" [ "id"; "body" ]);
  for i = 0 to 9 do
    must
      (D.insert_classified db "small"
         [ D.Text (Printf.sprintf "s%d" i);
           D.Text "small body" ])
  done;
  must (D.save_classified db duck_file);
  let phrase = "\"database cache\"" in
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
  (* embedded full build (no sidecar yet): the
     manager refresh is the build+persist shape *)
  (try Unix.unlink (emb_file ^ ".ftsidx")
   with Unix.Unix_error _ -> ());
  let build_ms =
    bench "fts embedded build+persist (fresh manager)" 3
      (fun () ->
        (try Unix.unlink (emb_file ^ ".ftsidx")
         with Unix.Unix_error _ -> ());
        let mgr = Duck_fts.create_manager emb_file in
        diec (Duck_fts.refresh mgr edb "t_fts"))
  in
  check "embedded build under 1500ms (loose)" (build_ms < 1500.0);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "off";
  let emb_fresh q =
    let dbf = diec (D.load_classified emb_file) in
    match
      Duck_fts.search_embedded_weighted ~db_path:emb_file dbf
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let first_hits = emb_fresh phrase in
  check "embedded phrase count" (List.length first_hits = 100);
  ignore (bench "fts embedded first phrase" 9 (fun () -> emb_fresh phrase));
  check "embedded prefix/NEAR count"
    (List.length (emb_fresh "data*") = 100
     && List.length (emb_fresh "NEAR(database cache, 2)") = 100);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "";
  let emb_search q =
    match
      Duck_fts.search_embedded_weighted ~db_path:emb_file edb
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  ignore (emb_search phrase);
  check "embedded repeat hits equal first"
    (emb_search phrase = first_hits);
  ignore
    (bench "fts embedded repeat phrase" 15 (fun () ->
         emb_search phrase));

  (* churn reload guardrail *)
  let churn_file = Filename.concat dir "churn.duck" in
  let cdb = diec (D.load_classified emb_file) in
  must (D.save_classified cdb churn_file);
  let cdb = diec (D.load_classified churn_file) in
  for _rep = 1 to 2 do
    for i = 0 to 1999 do
      must
        (D.insert_classified cdb "t"
           [ D.Text (Printf.sprintf "y%08d" i);
             D.Text (body_of i); D.Int (Int64.of_int i) ])
    done;
    must (D.save_classified cdb churn_file);
    for i = 0 to 1999 do
      ignore
        (diec
           (D.delete_by_key_classified cdb "t" "id"
              (D.Text (Printf.sprintf "y%08d" i))))
    done;
    must (D.save_classified cdb churn_file)
  done;
  ignore
    (bench "reload after churn" 9 (fun () ->
         let db_re = diec (D.load_classified churn_file) in
         if D.table_row_count db_re "t" <> n_rows then
           failwith "reload count"));

  (* ---- daemon fts_create: delegated refresh,
     median of 3 fresh copies ---- *)
  let spawn_daemon file sock env_extra =
    let env =
      Array.append (Unix.environment ())
        (Array.of_list env_extra)
    in
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
  in
  let create_run tag env_extra =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid = spawn_daemon file sock env_extra in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected client ->
          ignore (Duck_serve.call client "ping" []);
          let t0 = Unix.gettimeofday () in
          let created =
            Duck_serve.call client "fts_create"
              [ "t_fts"; "t"; "body"; "unicode61" ]
          in
          let create_ms =
            (Unix.gettimeofday () -. t0) *. 1000.0
          in
          let search_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          let again_ok =
            match
              Duck_serve.call client "fts_create"
                [ "t_fts"; "t"; "body"; "unicode61" ]
            with
            | Ok _ -> true
            | Error _ -> false
          in
          let conflict_err =
            match
              Duck_serve.call client "fts_create"
                [ "t_fts"; "t"; "id" ]
            with
            | Error _ -> true
            | Ok _ -> false
          in
          ignore
            (Duck_serve.call client "row_put"
               [ "t"; "Tcreate258ryw"; "Tzzcreate258 body";
                 "I3" ]);
          let ryw_t0 = Unix.gettimeofday () in
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzcreate258"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          let ryw_ms = (Unix.gettimeofday () -. ryw_t0) *. 1000.0 in
          Unix.sleepf 0.5;
          let hwm = vmhwm_kib pid in
          let helpers =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          let helper_rss =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vmrss_kib hp) ~default:0)
              0 helpers
          in
          Printf.printf
            "bench258 create-%s create_ms=%.1f ryw_ms=%.1f \
             daemon VmHWM=%sKiB helpers=%d \
             helper_VmRSS=%dKiB tree_KiB=%d\n%!"
            tag create_ms ryw_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss
            (Option.value hwm ~default:0 + helper_rss);
          Duck_serve.close_client client;
          ( created, search_ok, again_ok, conflict_err, ryw_ok,
            hwm, helper_rss, create_ms )
      | _ -> (Error (D.classified D.Other_error "connect"),
              false, false, false, false, None, 0, 0.0)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let create_ons =
    List.map
      (fun rep ->
        create_run
          (Printf.sprintf "createon%d" rep)
          [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ])
      [ 0; 1; 2 ]
  in
  check "fts_create delegated exact x3"
    (List.for_all
       (fun (created, search_ok, again_ok, conflict_err, ryw_ok,
             _, _, _) ->
         created = Ok [] && search_ok && again_ok && conflict_err
         && ryw_ok)
       create_ons);
  let create_on_ms =
    median (List.map (fun (_, _, _, _, _, _, _, ms) -> ms) create_ons)
  in
  Printf.printf "bench258 create-delegated median_ms=%.1f reps=3\n%!"
    create_on_ms;
  check "fts_create delegated median under 1500ms (loose)"
    (create_on_ms < 1500.0);
  check "fts_create delegated daemon VmHWM under 32MiB (loose)"
    (List.for_all
       (fun (_, _, _, _, _, hwm, _, _) ->
         match hwm with Some kib -> kib < 32 * 1024 | None -> false)
       create_ons);
  check "fts_create helper VmRSS under 48MiB (loose)"
    (List.for_all
       (fun (_, _, _, _, _, _, helper_rss, _) ->
         helper_rss > 0 && helper_rss < 48 * 1024)
       create_ons);
  (* acked fts_create survives kill -9 *)
  let kfile = Filename.concat dir "createon0.duck" in
  let kdb = diec (D.load_classified kfile) in
  check "acked fts_create survives kill -9"
    (match Duck_fts.defs kdb with
     | Ok defs -> List.exists (fun (n, _, _) -> n = "t_fts") defs
     | Error _ -> false);
  let c_off = create_run "createoff"
      [ "OPENCODE_DUCK_FTS_HELPER=off" ] in
  let (created, search_ok, again_ok, conflict_err, ryw_ok,
       _off_hwm, _, _) = c_off in
  check "fts_create helper-off in-process exact"
    (created = Ok [] && search_ok && again_ok && conflict_err
     && ryw_ok);

  (* txn fts_create stays in-process exact *)
  let tfile = Filename.concat dir "txcreate.duck" in
  copy_file duck_file tfile;
  let tsock = Filename.concat dir "txcreate.sock" in
  let tpid =
    spawn_daemon tfile tsock
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
  in
  ignore
    (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists tsock));
  (match Duck_serve.connect_tagged tsock (Some tfile) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       ignore (Duck_serve.call client "begin" [ "immediate" ]);
       let in_txn =
         Duck_serve.call client "fts_create"
           [ "t_fts"; "t"; "body"; "unicode61" ]
       in
       ignore (Duck_serve.call client "commit" []);
       let search_ok =
         match
           Duck_serve.call client "fts_search"
             [ "t_fts"; phrase; "100" ]
         with
         | Ok (n :: _) -> n = "100"
         | _ -> false
       in
       check "fts_create in txn exact"
         (in_txn = Ok [] && search_ok);
       Duck_serve.close_client client
   | _ -> check "fts_create in txn exact" false);
  Unix.kill tpid Sys.sigkill;
  ignore (Unix.waitpid [] tpid);

  (* ---- daemon FTS RSS: write-first, helper off/on,
     then mixed guardrail on the helper-on daemon ---- *)
  let rss_run tag env_extra ~mixed =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file emb_file file;
    (try Unix.unlink (file ^ ".ftsidx")
     with Unix.Unix_error _ -> ());
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid = spawn_daemon file sock env_extra in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some file) with
      | Duck_serve.Connected client ->
          for i = 0 to 9 do
            ignore
              (Duck_serve.call client "row_put"
                 [ "t"; "Trss" ^ tag ^ string_of_int i;
                   "Tdatabase cache rss body"; "I1" ])
          done;
          let t0 = Unix.gettimeofday () in
          let search_result =
            Duck_serve.call client "fts_search"
              [ "t_fts"; phrase; "100" ]
          in
          let first_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
          let hits_ok =
            match search_result with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          Unix.sleepf 0.5;
          let helpers1 =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          let helper_rss1 =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vmrss_kib hp) ~default:0)
              0 helpers1
          in
          let x20 () =
            let t0 = Unix.gettimeofday () in
            for _ = 1 to 20 do
              ignore
                (Duck_serve.call client "fts_search"
                   [ "t_fts"; phrase; "100" ])
            done;
            (Unix.gettimeofday () -. t0) *. 1000.0
          in
          let x20_ms = x20 () in
          let x20b_ms = x20 () in
          let stats_ok =
            match Duck_serve.call client "fts_stats" [ "t_fts" ] with
            | Ok (docs :: _) -> int_of_string docs >= n_rows
            | _ -> false
          in
          ignore
            (Duck_serve.call client "row_put"
               [ "t"; "Trssryw"; "Tzzryw258 body"; "I2" ]);
          let ryw_t0 = Unix.gettimeofday () in
          let ryw_ok =
            match
              Duck_serve.call client "fts_search"
                [ "t_fts"; "zzryw258"; "10" ]
            with
            | Ok ("1" :: _) -> true
            | _ -> false
          in
          let ryw_ms = (Unix.gettimeofday () -. ryw_t0) *. 1000.0 in
          Unix.sleepf 0.5;
          let hwm = vmhwm_kib pid in
          let helpers =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          let helper_rss =
            List.fold_left
              (fun acc hp ->
                acc + Option.value (vmrss_kib hp) ~default:0)
              0 helpers
          in
          Printf.printf
            "bench258 rss-%s first_ms=%.1f x20_ms=%.1f \
             x20b_ms=%.1f ryw_ms=%.1f daemon VmHWM=%sKiB \
             helpers=%d helper_VmRSS_after_first=%dKiB \
             helper_VmRSS=%dKiB tree_KiB=%d\n%!"
            tag first_ms x20_ms x20b_ms ryw_ms
            (match hwm with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers) helper_rss1 helper_rss
            (Option.value hwm ~default:0 + helper_rss);
          if mixed then begin
            (* 4 readers (1/4 small row_list) + 2 writers *)
            let lat_file w =
              Filename.concat dir
                (Printf.sprintf "lat258-%d.txt" w)
            in
            let fork_clients n f =
              let t0 = Unix.gettimeofday () in
              let pids =
                List.init n (fun w ->
                    match Unix.fork () with
                    | 0 ->
                        (match
                           Duck_serve.connect_tagged sock
                             (Some file)
                         with
                         | Duck_serve.Connected c ->
                             let ok = f w c in
                             Duck_serve.close_client c;
                             exit (if ok then 0 else 1)
                         | _ -> exit 2)
                    | pid -> pid)
              in
              let ok =
                List.for_all
                  (fun pid ->
                    match Unix.waitpid [] pid with
                    | _, Unix.WEXITED 0 -> true
                    | _ -> false)
                  pids
              in
              (ok, (Unix.gettimeofday () -. t0) *. 1000.0)
            in
            let ok_m, wall_m =
              fork_clients 6 (fun w c ->
                  let ok = ref true in
                  let lats = ref [] in
                  if w < 4 then begin
                    for i = 0 to 199 do
                      let t0 = Unix.gettimeofday () in
                      (match
                         if i mod 4 = 3 then
                           Duck_serve.call c "row_list"
                             [ "small" ]
                         else
                           Duck_serve.call c "row_get"
                             [ "t"; "1"; "id";
                               "T"
                               ^ key_of
                                   ((w * 200 + i) * 37
                                    mod 10000) ]
                       with
                       | Ok _ -> ()
                       | Error _ -> ok := false);
                      lats :=
                        (Unix.gettimeofday () -. t0) *. 1000.0
                        :: !lats
                    done
                  end
                  else begin
                    for i = 0 to 49 do
                      let t0 = Unix.gettimeofday () in
                      (match
                         Duck_serve.call c "row_put"
                           [ "t";
                             "T"
                             ^ Printf.sprintf "m258-%d-%d"
                                 (w - 4) i;
                             "Tconcurrent write body";
                             "I" ^ string_of_int i ]
                       with
                       | Ok _ -> ()
                       | Error _ -> ok := false);
                      lats :=
                        (Unix.gettimeofday () -. t0) *. 1000.0
                        :: !lats
                    done
                  end;
                  let oc = open_out (lat_file w) in
                  List.iter
                    (fun ms -> Printf.fprintf oc "%.3f\n" ms)
                    !lats;
                  close_out oc;
                  !ok)
            in
            let read_lats ws =
              let all = ref [] in
              List.iter
                (fun w ->
                  try
                    let ic = open_in (lat_file w) in
                    (try
                       while true do
                         all :=
                           float_of_string (input_line ic)
                           :: !all
                       done
                     with End_of_file -> close_in ic)
                  with Sys_error _ -> ())
                ws;
              let a = Array.of_list (List.sort compare !all) in
              let pct q =
                if Array.length a = 0 then 0.
                else
                  a.(min (Array.length a - 1)
                       (int_of_float
                          (q *. float_of_int (Array.length a))))
              in
              (Array.length a, pct 0.5, pct 0.95, pct 1.0)
            in
            let n_r, r50, r95, rmax = read_lats [ 0; 1; 2; 3 ] in
            let _n_w, w50, w95, wmax = read_lats [ 4; 5 ] in
            Printf.printf
              "bench258 mixed wall_ms=%.1f reader n=%d \
               p50_ms=%.3f p95_ms=%.3f max_ms=%.3f writer \
               p50_ms=%.3f p95_ms=%.3f max_ms=%.3f ok=%b\n%!"
              wall_m n_r r50 r95 rmax w50 w95 wmax ok_m;
            check "mixed acked" (ok_m && n_r = 800);
            check "mixed reader p95 under 75ms (loose)"
              (r95 < 75.0);
            check "mixed writer max under 600ms (loose)"
              (wmax < 600.0);
            let after_ok =
              match
                Duck_serve.call client "fts_search"
                  [ "t_fts"; phrase; "100" ]
              with
              | Ok (n :: _) -> n = "100"
              | _ -> false
            in
            check "fts_search after mixed exact" after_ok
          end;
          Unix.sleepf 2.5;
          let rss_steady = vmrss_kib pid in
          let helpers_after =
            pids_matching file
            |> List.filter (fun hp -> hp <> pid)
          in
          Printf.printf
            "bench258 rss-%s steady daemon VmRSS=%sKiB \
             helpers_after_idle=%d\n%!"
            tag
            (match rss_steady with
             | Some n -> string_of_int n
             | None -> "?")
            (List.length helpers_after);
          Duck_serve.close_client client;
          (hits_ok, stats_ok, ryw_ok, hwm, helper_rss)
      | _ -> (false, false, false, None, 0)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    result
  in
  let off_hits, off_stats, off_ryw, _off_hwm, _ =
    rss_run "rssoff" [ "OPENCODE_DUCK_FTS_HELPER=off" ]
      ~mixed:false
  in
  check "rss helper-off search/stats/ryw exact"
    (off_hits && off_stats && off_ryw);
  let on_hits, on_stats, on_ryw, on_hwm, on_helper_rss =
    rss_run "rsson"
      [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=1500" ]
      ~mixed:true
  in
  check "rss helper-on search/stats/ryw exact"
    (on_hits && on_stats && on_ryw);
  check "rss helper-on daemon VmHWM under 24MiB (loose)"
    (match on_hwm with
     | Some kib -> kib < 24 * 1024
     | None -> false);
  check "rss helper VmRSS under 48MiB (loose, was ~95MB)"
    (on_helper_rss > 0 && on_helper_rss < 48 * 1024);

  Printf.printf "phase258 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

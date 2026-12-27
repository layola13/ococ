(* Phase 255: lazy FTS docs/rows + sorted lazy
   directory + streaming sync, daemon snapshot
   read pool, windowed journal batch replay,
   lane64 in C, background checkpoint snapshot.
   Same synthetic 20000-row shape as phase251-254
   (id index, ~200B bodies, FTS on body); bench255
   lines are median-of-reps, checks are semantic /
   loose only.  Synthetic data only.
   Needs: dune build -j 2 bin/duck_main.exe
     bin/duck_reader_main.exe test/test_duck_phase255.exe *)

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

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck255-%s-%d" label (Unix.getpid ()))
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

let vmhwm_kib pid =
  try
    let status = read_file (Printf.sprintf "/proc/%d/status" pid) in
    String.split_on_char '\n' status
    |> List.find_map (fun line ->
           if contains line "VmHWM:" then
             match String.split_on_char ' ' line
                   |> List.filter (fun x -> x <> "" && x <> "\t") with
             | _ :: n :: _ -> int_of_string_opt (String.trim n)
             | _ -> None
           else None)
  with Sys_error _ -> None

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
  Printf.printf "bench255 %s median_ms=%.3f reps=%d\n%!" label
    med reps;
  med

(* Reference lane64 (the pre-255 OCaml form) for
   the C stub equivalence pin. *)
let lane64_ref s pos len =
  let prime = 0x100000001b3L in
  let stop = pos + len in
  let h0 = ref 0xcbf29ce484222325L in
  let h1 = ref 0x9e3779b97f4a7c15L in
  let h2 = ref 0xc2b2ae3d27d4eb4fL in
  let h3 = ref 0x165667b19e3779f9L in
  let i = ref pos in
  while !i + 32 <= stop do
    let j = !i in
    h0 := Int64.mul (Int64.logxor !h0 (String.get_int64_le s j)) prime;
    h1 := Int64.mul (Int64.logxor !h1 (String.get_int64_le s (j + 8))) prime;
    h2 := Int64.mul (Int64.logxor !h2 (String.get_int64_le s (j + 16))) prime;
    h3 := Int64.mul (Int64.logxor !h3 (String.get_int64_le s (j + 24))) prime;
    i := j + 32
  done;
  while !i + 8 <= stop do
    h0 := Int64.mul (Int64.logxor !h0 (String.get_int64_le s !i)) prime;
    i := !i + 8
  done;
  while !i < stop do
    h0 := Int64.mul (Int64.logxor !h0 (Int64.of_int (Char.code s.[!i]))) prime;
    incr i
  done;
  let h = Int64.mul (Int64.logxor !h0 !h1) prime in
  let h = Int64.mul (Int64.logxor h !h2) prime in
  let h = Int64.mul (Int64.logxor h !h3) prime in
  Int64.logxor h (Int64.of_int len)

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
  check "docs phase255 section present"
    (contains duck_doc "第二百五十五阶段");
  check "docs honest bound real db"
    (contains duck_doc "真实 opencode.db 本体差分");
  let elf_is_pie path =
    let data = read_file path in
    String.length data > 18
    && String.sub data 0 4 = "\x7fELF"
    && Char.code data.[16] = 3 && Char.code data.[17] = 0
  in
  check "packaging: duck ELF ET_DYN (PIE kept)" (elf_is_pie duck);
  check "packaging: duck-reader ELF ET_DYN (PIE kept)"
    (elf_is_pie reader);

  (* lane64 C stub equivalence *)
  let lane_ok = ref true in
  for len = 0 to 200 do
    let s =
      String.init (len + 5) (fun i ->
          Char.chr ((i * 37 + len * 11) land 0xff))
    in
    if D.lane64_sub s 3 len <> lane64_ref s 3 len then
      lane_ok := false
  done;
  check "lane64 C stub matches OCaml reference" !lane_ok;

  let dir = tmpdir "bench" in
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
  (match
     Duck_fts.create_with_tokenizer db "t_fts" "t" "body"
       "unicode61"
   with
   | Ok true -> ()
   | _ -> failwith "fts create");
  must (D.save_classified db duck_file);
  let db = diec (D.load_classified duck_file) in
  check "duck row count" (D.table_row_count db "t" = n_rows);

  (* rows_at_ordinals: snapshot shape *)
  let ords = [ 0; 1; 777; 19999; 20000; 999999 ] in
  let fetched = diec (D.rows_at_ordinals_classified db "t" ords) in
  check "rows_at_ordinals snapshot exact + out-of-range absent"
    (List.map fst fetched = [ 0; 1; 777; 19999 ]
     && List.for_all
          (fun (ord, row) ->
            row
            = [ D.Text (key_of ord); D.Text (body_of ord);
                D.Int (Int64.of_int ord) ])
          fetched);
  (* overlay shape: insert + update + delete, unsaved *)
  let odb = diec (D.load_classified duck_file) in
  must
    (D.insert_classified odb "t"
       [ D.Text "tail255"; D.Text "tail body"; D.Int 1L ]);
  ignore
    (diec
       (D.update_by_key_classified odb "t" "id"
          (D.Text (key_of 5))
          (fun row ->
            match row with
            | [ id; _; n ] -> [ id; D.Text "replaced255"; n ]
            | r -> r)));
  ignore
    (diec
       (D.delete_by_key_classified odb "t" "id"
          (D.Text (key_of 6))));
  let ofetched =
    diec
      (D.rows_at_ordinals_classified odb "t"
         [ 5; 6; n_rows - 2; n_rows - 1 ])
  in
  check "rows_at_ordinals overlay replaced/deleted/inserted"
    (match ofetched with
     | [ (5, [ _; D.Text "replaced255"; _ ]);
         (6, [ D.Text k7; _; _ ]);
         (_, [ D.Text k_last; _; _ ]);
         (_, [ D.Text "tail255"; _; _ ]) ] ->
         k7 = key_of 7 && k_last = key_of (n_rows - 1)
     | _ -> false);
  (* materialized shape *)
  let mdb = diec (D.load_classified duck_file) in
  ignore (diec (D.select_all_classified mdb "t"));
  check "rows_at_ordinals materialized exact"
    (match
       diec (D.rows_at_ordinals_classified mdb "t" [ 42 ])
     with
     | [ (42, [ D.Text k; _; D.Int 42L ]) ] -> k = key_of 42
     | _ -> false);

  (* ---- FTS lazy docs/rows + sorted directory ---- *)
  let phrase = "\"database cache\"" in
  let mgr = Duck_fts.create_manager duck_file in
  let search q limit =
    match Duck_fts.search_weighted mgr db "t_fts" q limit [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  let first_hits = search phrase 100 in
  check "fts phrase count" (List.length first_hits = 100);
  check "fts winner rows materialized exact"
    (List.for_all
       (fun (_, row) ->
         match row with
         | [ D.Text k; D.Text b; D.Int n ] ->
             k = key_of (Int64.to_int n)
             && b = body_of (Int64.to_int n)
         | _ -> false)
       first_hits);
  (match Duck_fts.stats mgr db "t_fts" with
   | Ok st ->
       check "fts stats docs/terms exact (lazy directory)"
         (st.Duck_fts.docs = n_rows
          && st.Duck_fts.terms = n_rows + 10)
   | Error _ -> check "fts stats docs/terms exact" false);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "off";
  let emb_first () =
    let dbf = diec (D.load_classified duck_file) in
    match
      Duck_fts.search_embedded_weighted ~db_path:duck_file dbf
        "t_fts" phrase 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  check "embedded first hits equal manager (lazy rows)"
    (emb_first () = first_hits);
  ignore (bench "fts embedded first phrase" 5 emb_first);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "";
  let emb_search q =
    match
      Duck_fts.search_embedded_weighted ~db_path:duck_file db
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  ignore (emb_search phrase);
  ignore
    (bench "fts embedded repeat phrase" 15 (fun () ->
         emb_search phrase));
  check "embedded prefix count (sorted directory)"
    (List.length (emb_search "data*") = 100);
  check "embedded NEAR count"
    (List.length (emb_search "NEAR(database cache, 2)") = 100);
  check "embedded unknown term empty"
    (emb_search "zznope255" = []);
  check "embedded phrase stable after lazy shapes"
    (emb_search phrase = first_hits);
  (* snippet/highlight over lazy rows *)
  (match
     Duck_fts.snippet_embedded ~db_path:duck_file db "t_fts"
       phrase 5 0 "[" "]" "..." 10
   with
   | Ok (_, hits) ->
       check "snippet over lazy rows"
         (List.length hits = 5
          && List.for_all
               (fun (_, row, text) ->
                 row <> [] && contains text "[")
               hits)
   | Error _ -> check "snippet over lazy rows" false);
  (match
     Duck_fts.highlight_embedded ~db_path:duck_file db "t_fts"
       phrase 5 0 "[" "]"
   with
   | Ok (_, hits) ->
       check "highlight over lazy rows"
         (List.length hits = 5
          && List.for_all
               (fun (_, row, text) ->
                 row <> [] && contains text "[")
               hits)
   | Error _ -> check "highlight over lazy rows" false);

  (* sidecar compat: unsorted directory + MD5 header
     (pre-255 shape) still decodes exact.  Swap the
     first two token entries in the blob and rewrite
     the header with the old MD5 field. *)
  let sidecar_path = duck_file ^ ".ftsidx" in
  let sidecar = read_file sidecar_path in
  let header_len = 9 + 32 + 1 in
  let payload =
    String.sub sidecar header_len
      (String.length sidecar - header_len)
  in
  let pos = ref 0 in
  let varint () =
    let rec go shift acc =
      let b = Char.code payload.[!pos] in
      incr pos;
      let acc = acc lor ((b land 127) lsl shift) in
      if b land 128 = 0 then acc else go (shift + 7) acc
    in
    go 0 0
  in
  let str () =
    let n = varint () in
    let s = String.sub payload !pos n in
    pos := !pos + n;
    s
  in
  let n_indexes = varint () in
  check "sidecar one index" (n_indexes = 1);
  let _name = str () in
  let blob_len = varint () in
  let blob_start = !pos in
  let _table = str () in
  let n_cols = varint () in
  for _ = 1 to n_cols do ignore (str ()) done;
  let _tok = str () in
  let _fp = str () in
  let trust_flag = Char.code payload.[!pos] in
  incr pos;
  if trust_flag = 1 then begin
    ignore (varint ());
    ignore (varint ());
    pos := !pos + 16
  end;
  let n_slots = varint () in
  for _ = 1 to n_slots do
    let present = Char.code payload.[!pos] in
    incr pos;
    if present = 1 then begin
      let key_flag = Char.code payload.[!pos] in
      incr pos;
      if key_flag = 1 then begin
        pos := !pos + 16;
        ignore (varint ())
      end
      else ignore (str ());
      ignore (varint ());
      ignore (varint ())
    end
  done;
  let n_tokens = varint () in
  check "sidecar token count" (n_tokens = n_rows + 10);
  let entry_span () =
    let start = !pos in
    ignore (str ());
    let entries_len = varint () in
    pos := !pos + entries_len;
    (start, !pos)
  in
  let span1 = entry_span () in
  let span2 = entry_span () in
  let swapped =
    let buf = Buffer.create (String.length payload) in
    Buffer.add_substring buf payload 0 (fst span1);
    Buffer.add_substring buf payload (fst span2)
      (snd span2 - fst span2);
    Buffer.add_substring buf payload (fst span1)
      (snd span1 - fst span1);
    Buffer.add_substring buf payload (snd span2)
      (String.length payload - snd span2);
    Buffer.contents buf
  in
  ignore blob_len;
  ignore blob_start;
  write_file sidecar_path
    ("DUCKFTS6\n"
     ^ Digest.to_hex (Digest.string swapped)
     ^ "\n" ^ swapped);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "off";
  check "pre-255 sidecar (unsorted dir + MD5 header) exact"
    (emb_first () = first_hits);
  check "pre-255 sidecar prefix exact"
    (List.length
       (let dbf = diec (D.load_classified duck_file) in
        match
          Duck_fts.search_embedded_weighted ~db_path:duck_file
            dbf "t_fts" "data*" 100 [ 1.0 ]
        with
        | Ok (_, hits) -> hits
        | Error e -> failwith e.D.message)
     = 100);
  (* corrupt sidecar byte: checksum refuses, rebuild exact *)
  let corrupted = Bytes.of_string (read_file sidecar_path) in
  Bytes.set corrupted (Bytes.length corrupted - 10)
    (Char.chr (Char.code (Bytes.get corrupted (Bytes.length corrupted - 10)) lxor 0xff));
  write_file sidecar_path (Bytes.unsafe_to_string corrupted);
  check "corrupt sidecar rebuilt exact"
    (emb_first () = first_hits);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "";

  (* streaming sync: delete + update through a fresh
     manager (docs hash built on sync, lazy rows kept) *)
  let wdb = diec (D.load_classified duck_file) in
  must
    (D.insert_classified wdb "t"
       [ D.Text "unique255"; D.Text "zzunique255 token";
         D.Int 999999L ]);
  must (D.save_classified wdb duck_file);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "off";
  let emb_fresh q =
    let dbf = diec (D.load_classified duck_file) in
    match
      Duck_fts.search_embedded_weighted ~db_path:duck_file dbf
        "t_fts" q 100 [ 1.0 ]
    with
    | Ok (_, hits) -> hits
    | Error e -> failwith e.D.message
  in
  check "streaming sync sees insert"
    (List.length (emb_fresh "zzunique255") = 1);
  let wdb = diec (D.load_classified duck_file) in
  ignore
    (diec
       (D.delete_by_key_classified wdb "t" "id"
          (D.Text "unique255")));
  must (D.save_classified wdb duck_file);
  check "streaming sync sees delete (removal materializes)"
    (emb_fresh "zzunique255" = []);
  check "phrase exact after streaming sync churn"
    (emb_fresh phrase = first_hits);
  Unix.putenv "OPENCODE_DUCK_FTS_EMBEDDED_CACHE" "";

  (* ---- journal replay: churn + large sub-op ---- *)
  let churn_file = Filename.concat dir "churn.duck" in
  let cdb = diec (D.load_classified duck_file) in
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
    (bench "reload after churn" 7 (fun () ->
         let db_re = diec (D.load_classified churn_file) in
         if D.table_row_count db_re "t" <> n_rows then
           failwith "reload count"));
  let db_re = diec (D.load_classified churn_file) in
  check "churn journal frames counted"
    (fst (D.journal_stats db_re) = 8000);
  check "churn sample cell after replay"
    (match
       diec
         (D.lookup_by_classified db_re "t" "id"
            (D.Text (key_of 777)))
     with
     | [ [ D.Text _; D.Text b; D.Int 777L ] ] -> b = body_of 777
     | _ -> false);
  (* sub-op larger than the 64KiB replay window *)
  let big_file = Filename.concat dir "big.duck" in
  let bdb = diec (D.load_classified duck_file) in
  must (D.save_classified bdb big_file);
  let bdb = diec (D.load_classified big_file) in
  let big_body = String.make 100000 'x' in
  must
    (D.insert_classified bdb "t"
       [ D.Text "big255"; D.Text big_body; D.Int 1L ]);
  must
    (D.insert_classified bdb "t"
       [ D.Text "small255"; D.Text "small"; D.Int 2L ]);
  must (D.save_classified bdb big_file);
  let bdb2 = diec (D.load_classified big_file) in
  check "large sub-op replay exact (window fallback)"
    (match
       diec (D.lookup_by_classified bdb2 "t" "id" (D.Text "big255"))
     with
     | [ [ _; D.Text b; _ ] ] -> b = big_body
     | _ -> false);
  check "row after large sub-op replay exact"
    (List.length
       (diec
          (D.lookup_by_classified bdb2 "t" "id"
             (D.Text "small255")))
     = 1);

  (* ---- daemon: read pool mixed + FTS + checkpoint ---- *)
  let spawn_daemon ?env_extra file sock =
    let env =
      Array.append (Unix.environment ())
        (Array.of_list (Option.value env_extra ~default:[]))
    in
    Unix.create_process_env duck
      [| duck; "serve"; file; sock |] env Unix.stdin
      Unix.stdout Unix.stderr
  in
  let dsock = Filename.concat dir "daemon255.sock" in
  let dpid = spawn_daemon duck_file dsock in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists dsock));
  (match Duck_serve.connect_tagged dsock (Some duck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       let row_get c k =
         Duck_serve.call c "row_get" [ "t"; "1"; "id"; "T" ^ k ]
       in
       (match
          Duck_serve.call client "row_put"
            [ "t"; "Tryw255"; "Tread your writes body"; "I7" ]
        with
        | Ok _ -> check "daemon row_put ack" true
        | Error _ -> check "daemon row_put ack" false);
       check "pool read-your-writes"
         (match row_get client "ryw255" with
          | Ok (_ :: _) -> true
          | _ -> false);
       let lat_file tag w =
         Filename.concat dir (Printf.sprintf "lat-%s-%d.txt" tag w)
       in
       let write_lats tag w lats =
         let oc = open_out (lat_file tag w) in
         List.iter (fun ms -> Printf.fprintf oc "%.3f\n" ms) lats;
         close_out oc
       in
       let read_lats tag n =
         let all = ref [] in
         for w = 0 to n - 1 do
           (try
              let ic = open_in (lat_file tag w) in
              (try
                 while true do
                   all := float_of_string (input_line ic) :: !all
                 done
               with End_of_file -> close_in ic)
            with Sys_error _ -> ())
         done;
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
       let fork_clients n f =
         let t0 = Unix.gettimeofday () in
         let pids =
           List.init n (fun w ->
               match Unix.fork () with
               | 0 ->
                   (match
                      Duck_serve.connect_tagged dsock
                        (Some duck_file)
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
       List.iter
         (fun rep ->
           let rtag = Printf.sprintf "mixedr-%d" rep in
           let wtag = Printf.sprintf "mixedw-%d" rep in
           let ok_m, wall_m =
             fork_clients 6 (fun w c ->
                 let ok = ref true in
                 let lats = ref [] in
                 if w < 4 then begin
                   for i = 0 to 199 do
                     let t0 = Unix.gettimeofday () in
                     (match
                        row_get c
                          (key_of ((w * 200 + i) * 37 mod 10000))
                      with
                      | Ok _ -> ()
                      | Error _ -> ok := false);
                     lats :=
                       (Unix.gettimeofday () -. t0) *. 1000.0
                       :: !lats
                   done;
                   write_lats rtag w !lats
                 end
                 else begin
                   for i = 0 to 49 do
                     let t0 = Unix.gettimeofday () in
                     (match
                        Duck_serve.call c "row_put"
                          [ "t";
                            "T"
                            ^ Printf.sprintf "m%d-%d-%d" rep
                                (w - 4) i;
                            "Tconcurrent write body";
                            "I" ^ string_of_int i ]
                      with
                      | Ok _ -> ()
                      | Error _ -> ok := false);
                     lats :=
                       (Unix.gettimeofday () -. t0) *. 1000.0
                       :: !lats
                   done;
                   write_lats wtag (w - 4) !lats
                 end;
                 !ok)
           in
           let n_m, m50, m95, mmax = read_lats rtag 4 in
           let _n_w, mw50, mw95, mwmax = read_lats wtag 2 in
           Printf.printf
             "bench255 mixed rep%d wall_ms=%.1f reader n=%d \
              p50_ms=%.3f p95_ms=%.3f max_ms=%.3f writer \
              p50_ms=%.3f p95_ms=%.3f max_ms=%.3f ok=%b\n%!"
             rep wall_m n_m m50 m95 mmax mw50 mw95 mwmax ok_m;
           check
             (Printf.sprintf "mixed rep%d acked" rep)
             (ok_m && n_m = 800);
           check
             (Printf.sprintf
                "mixed rep%d reader p95 under 25ms" rep)
             (m95 < 25.0);
           check
             (Printf.sprintf
                "mixed rep%d writer max under 600ms" rep)
             (mwmax < 600.0))
         [ 0; 1 ];
       (* FTS after mixed (pool trim) + RSS *)
       (match
          Duck_serve.call client "fts_search"
            [ "t_fts"; phrase; "100" ]
        with
        | Ok _ -> check "daemon fts_search after mixed ok" true
        | Error _ -> check "daemon fts_search after mixed ok" false);
       ignore
         (bench "daemon fts_search limit100 x20" 5 (fun () ->
              for _ = 1 to 20 do
                match
                  Duck_serve.call client "fts_search"
                    [ "t_fts"; phrase; "100" ]
                with
                | Ok _ -> ()
                | Error e -> failwith e.D.message
              done));
       (match vmhwm_kib dpid with
        | Some kib ->
            Printf.printf
              "bench255 daemon after-fts VmHWM %dKiB\n%!" kib;
            check "daemon after-fts VmHWM under 96MiB"
              (kib < 96 * 1024)
        | None -> check "daemon VmHWM readable" false);
       (match
          Duck_serve.call client "row_put"
            [ "t"; "Tkill255"; "Tkill body"; "I9" ]
        with
        | Ok _ -> check "kill-9 setup write ack" true
        | Error _ -> check "kill-9 setup write ack" false);
       Duck_serve.close_client client;
       Unix.kill dpid Sys.sigkill;
       ignore (Unix.waitpid [] dpid);
       let kdb = diec (D.load_classified duck_file) in
       check "acked write survives kill -9"
         (List.length
            (diec
               (D.lookup_by_classified kdb "t" "id"
                  (D.Text "kill255")))
          = 1)
   | _ -> check "daemon connect" false);

  (* background checkpoint: small threshold so the
     16x snapshot bound crosses repeatedly under
     concurrent writers *)
  let ck_file = Filename.concat dir "ck.duck" in
  let ckdb = diec (D.load_classified duck_file) in
  must (D.save_classified ckdb ck_file);
  let cksock = Filename.concat dir "ck.sock" in
  let bg_env =
    match Sys.getenv_opt "OPENCODE_DUCK_BG_CHECKPOINT" with
    | Some v -> [ "OPENCODE_DUCK_BG_CHECKPOINT=" ^ v ]
    | None -> []
  in
  let ckpid =
    spawn_daemon
      ~env_extra:
        ("OPENCODE_DUCK_CHECKPOINT_BYTES=16384" :: bg_env)
      ck_file cksock
  in
  ignore (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists cksock));
  (match Duck_serve.connect_tagged cksock (Some ck_file) with
   | Duck_serve.Connected client ->
       ignore (Duck_serve.call client "ping" []);
       let fork_writers n per =
         let pids =
           List.init n (fun w ->
               match Unix.fork () with
               | 0 ->
                   (match
                      Duck_serve.connect_tagged cksock
                        (Some ck_file)
                    with
                    | Duck_serve.Connected c ->
                        let ok = ref true in
                        let lats = ref [] in
                        for i = 0 to per - 1 do
                          let t0 = Unix.gettimeofday () in
                          (match
                             Duck_serve.call c "row_put"
                               [ "t";
                                 "T"
                                 ^ Printf.sprintf "ck%d-%d" w i;
                                 "T"
                                 ^ String.make 1000 'p';
                                 "I" ^ string_of_int i ]
                           with
                           | Ok _ -> ()
                           | Error _ -> ok := false);
                          lats :=
                            (Unix.gettimeofday () -. t0)
                            *. 1000.0
                            :: !lats
                        done;
                        let oc =
                          open_out
                            (Filename.concat dir
                               (Printf.sprintf "cklat-%d.txt" w))
                        in
                        List.iter
                          (fun ms ->
                            Printf.fprintf oc "%.3f\n" ms)
                          !lats;
                        close_out oc;
                        Duck_serve.close_client c;
                        exit (if !ok then 0 else 1)
                    | _ -> exit 2)
               | pid -> pid)
         in
         List.for_all
           (fun pid ->
             match Unix.waitpid [] pid with
             | _, Unix.WEXITED 0 -> true
             | _ -> false)
           pids
       in
       let t0 = Unix.gettimeofday () in
       let ok_w = fork_writers 4 200 in
       let wall = (Unix.gettimeofday () -. t0) *. 1000.0 in
       let all = ref [] in
       for w = 0 to 3 do
         let ic =
           open_in
             (Filename.concat dir
                (Printf.sprintf "cklat-%d.txt" w))
         in
         (try
            while true do
              all := float_of_string (input_line ic) :: !all
            done
          with End_of_file -> close_in ic)
       done;
       let a = Array.of_list (List.sort compare !all) in
       Printf.printf
         "bench255 checkpoint-concurrent 4x200 wall_ms=%.1f \
          writer p50_ms=%.3f p95_ms=%.3f max_ms=%.3f\n%!"
         wall a.(400) a.(760) a.(799);
       check "checkpoint-concurrent writes acked" ok_w;
       check "checkpoint-concurrent writer max under 600ms"
         (a.(799) < 600.0);
       Unix.sleepf 1.5;
       (match Duck_serve.call client "commit_stats" [] with
        | Ok fields ->
            Printf.printf
              "bench255 checkpoint commit_stats %s\n%!"
              (String.concat "," fields);
            check "checkpoint actions ran"
              (match fields with
               | _ :: _ :: _ :: ck :: _ ->
                   int_of_string ck >= 1
               | _ -> false)
        | Error _ -> check "checkpoint actions ran" false);
       check "row_get after background checkpoints"
         (match
            Duck_serve.call client "row_get"
              [ "t"; "1"; "id"; "Tck3-199" ]
          with
          | Ok fields ->
              List.exists (fun f -> contains f "ck3-199") fields
          | Error _ -> false);
       (match
          Duck_serve.call client "row_put"
            [ "t"; "Tckkill255"; "Tkill body"; "I9" ]
        with
        | Ok _ -> check "checkpoint kill-9 setup ack" true
        | Error _ -> check "checkpoint kill-9 setup ack" false);
       Duck_serve.close_client client;
       Unix.kill ckpid Sys.sigkill;
       ignore (Unix.waitpid [] ckpid);
       let ckdb2 = diec (D.load_classified ck_file) in
       check "checkpoint acked write survives kill -9"
         (List.length
            (diec
               (D.lookup_by_classified ckdb2 "t" "id"
                  (D.Text "ckkill255")))
          = 1);
       check "checkpoint concurrent rows persisted"
         (List.length
            (diec
               (D.lookup_by_classified ckdb2 "t" "id"
                  (D.Text "ck0-0")))
          = 1
          && List.length
               (diec
                  (D.lookup_by_classified ckdb2 "t" "id"
                     (D.Text "ck3-199")))
             = 1);
       let leftovers =
         Sys.readdir dir |> Array.to_list
         |> List.filter (fun f -> contains f ".ckpt.")
       in
       check "no checkpoint temp leftovers" (leftovers = [])
   | _ -> check "checkpoint daemon connect" false);

  Printf.printf "phase255 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

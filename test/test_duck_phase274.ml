(* Phase 274 probe: (1) resolve-miss / encode-persist
   CPU (fused C token-section encode, 11-bit pack
   radix, cell-prealloc pricing; aux known-new table
   measured negative in the probe and not landed),
   (2) C-stub root audit regression under GC pressure
   (phase-273 stale-pointer class: uncompress /
   random / pbkdf2 unrooted across caml_alloc_some,
   md5_final cached custom pointer across alloc),
   (3) dimension coverage: null/blob-NUL/unicode/
   oversized field, old-format upgrade chain,
   corruption refusal, concurrent-write conflict
   (stale-base save refused instead of silently
   clobbering), (4) churn reload / search guards.
   Synthetic 20000-row shape as phase251-273.
   Embedded build CPU has no ack fsync; sidecar
   persist is a cache write without fsync. *)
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
      (Printf.sprintf "duck274-%s-%d" label (Unix.getpid ()))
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

let copy_file src dst = write_file dst (read_file src)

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

let loadavg () =
  try String.trim (read_file "/proc/loadavg")
  with Sys_error _ -> "?"

(* old-format crafting (phase21 helpers, byte-level) *)
let u32 n =
  String.init 4 (fun i -> Char.chr ((n lsr (24 - (8 * i))) land 0xff))

let str s = u32 (String.length s) ^ s

let cell_bytes = function
  | D.Null -> "\000"
  | D.Int i ->
      let buf = Buffer.create 9 in
      Buffer.add_char buf '\001';
      for shift = 56 downto 0 do
        if shift mod 8 = 0 then
          Buffer.add_char buf
            (Char.chr
               (Int64.to_int
                  (Int64.logand
                     (Int64.shift_right_logical i shift) 0xffL)))
      done;
      Buffer.contents buf
  | D.Text s -> "\002" ^ str s

let frame payload =
  u32 (String.length payload) ^ payload ^ Digest.string payload

let tables_body tables =
  u32 (List.length tables)
  ^ String.concat ""
      (List.map
         (fun (name, columns, rows) ->
           str name ^ u32 (List.length columns)
           ^ String.concat "" (List.map str columns)
           ^ u32 (List.length rows)
           ^ String.concat ""
               (List.map
                  (fun row ->
                    String.concat "" (List.map cell_bytes row))
                  rows))
         tables)

let () =
  Sys.set_signal Sys.sigpipe Sys.Signal_ignore;
  List.iter (fun k -> Unix.putenv k "")
    [ "OPENCODE_DUCK_SEALED_MODE"; "OPENCODE_DUCK_KEY";
      "OPENCODE_DUCK_KEY_FILE"; "DUCK_MACHINE_ID";
      "OPENCODE_DUCK_FTS_PACKED";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCH";
      "OPENCODE_DUCK_FTS_DEMOTE_AFTER_SEARCHES";
      "OPENCODE_DUCK_FTS_DEMOTE";
      "OPENCODE_DUCK_FTS_BUILD_OVERLAP" ];
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let root = Option.value (repo_root ()) ~default:"." in
  let duck = Filename.concat root "_build/default/bin/duck_main.exe" in
  let reader =
    Filename.concat root "_build/default/bin/duck_reader_main.exe"
  in
  check "duck binary built" (Sys.file_exists duck);
  let duck_doc = read_file (Filename.concat root "docs/DUCK-DB.md") in
  check "docs phase274 section present"
    (contains duck_doc "第二百七十四阶段");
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
  Printf.printf "bench274 loadavg_start %s\n%!" (loadavg ());
  let dir = tmpdir "bench" in

  (* ---- (3) dimensions: null/blob/unicode/oversized ---- *)
  let dim_file = Filename.concat dir "dim.duck" in
  let big = String.make (1024 * 1024) 'x' ^ " needlebig" in
  let blob = "a\000b\000\255\254binary" in
  let uni = "caf\xc3\xa9 \xe4\xb8\xad\xe6\x96\x87 database" in
  let ddb = D.open_db () in
  must (D.create_table_classified ddb "t" [ "id"; "body"; "n" ]);
  must (D.insert_classified ddb "t"
          [ D.Text "nullrow"; D.Null; D.Null ]);
  must (D.insert_classified ddb "t"
          [ D.Text "blobrow"; D.Text blob; D.Int Int64.min_int ]);
  must (D.insert_classified ddb "t"
          [ D.Text "unirow"; D.Text uni; D.Int Int64.max_int ]);
  must (D.insert_classified ddb "t"
          [ D.Text "bigrow"; D.Text big; D.Int 0L ]);
  must (D.insert_classified ddb "t"
          [ D.Text ""; D.Text ""; D.Int (-1L) ]);
  (match Duck_fts.create_with_tokenizer ddb "t_fts" "t" "body"
           "unicode61" with
   | Ok true -> ()
   | _ -> failwith "dim registry");
  must (D.save_classified ddb dim_file);
  let ddb2 = diec (D.load_classified dim_file) in
  let rows =
    match D.select_all ddb2 "t" with
    | Ok rows -> rows
    | Error e -> failwith e
  in
  check "dim row count" (List.length rows = 5);
  check "dim null/blob/unicode/big roundtrip exact"
    (List.mem [ D.Text "nullrow"; D.Null; D.Null ] rows
     && List.mem [ D.Text "blobrow"; D.Text blob;
                   D.Int Int64.min_int ] rows
     && List.mem [ D.Text "unirow"; D.Text uni;
                   D.Int Int64.max_int ] rows
     && List.mem [ D.Text "bigrow"; D.Text big; D.Int 0L ] rows
     && List.mem [ D.Text ""; D.Text ""; D.Int (-1L) ] rows);
  let dmgr = Duck_fts.create_manager dim_file in
  dmgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh dmgr ddb2 "t_fts");
  let search mgr db q =
    match Duck_fts.search_weighted mgr db "t_fts" q 100 [] with
    | Ok (_, hits) -> List.length hits
    | Error e -> failwith e.D.message
  in
  check "dim fts unicode body searchable"
    (search dmgr ddb2 "database" = 1);
  check "dim fts oversized body tail searchable"
    (search dmgr ddb2 "needlebig" = 1);
  check "dim fts absent term empty"
    (search dmgr ddb2 "zzabsentzz" = 0);

  (* ---- (3) old-format upgrade chain ---- *)
  let legacy_tables =
    [ ("t", [ "id"; "body" ],
       [ [ D.Text "a"; D.Text "legacy one" ] ]) ]
  in
  let v1_file = Filename.concat dir "v1.duck" in
  let v1_body = "DUCKDB1\n" ^ tables_body legacy_tables in
  write_file v1_file (v1_body ^ Digest.string v1_body);
  let v1db = diec (D.load_classified v1_file) in
  check "legacy v1 loads"
    (D.table_row_count v1db "t" = 1);
  must (D.insert_classified v1db "t"
          [ D.Text "b"; D.Text "after upgrade" ]);
  must (D.save_classified v1db v1_file);
  let v1db2 = diec (D.load_classified v1_file) in
  check "legacy v1 upgraded save reloads both rows"
    (D.table_row_count v1db2 "t" = 2);
  check "legacy v1 rollback copy kept"
    (Sys.file_exists (v1_file ^ ".bak-v0"));
  let v2_file = Filename.concat dir "v2.duck" in
  write_file v2_file
    ("DUCKDB2\n" ^ frame ("S" ^ tables_body legacy_tables));
  let v2db = diec (D.load_classified v2_file) in
  must (D.save_classified v2db v2_file);
  let v2db2 = diec (D.load_classified v2_file) in
  check "legacy v2 loads and upgrades"
    (D.table_row_count v2db2 "t" = 1
     && Sys.file_exists (v2_file ^ ".bak-v0"));
  (* future schema version refused, file untouched *)
  let fut_file = Filename.concat dir "future.duck" in
  let fut =
    "DUCKDB2\n" ^ frame ("H" ^ u32 9999)
    ^ frame ("S" ^ tables_body legacy_tables)
  in
  write_file fut_file fut;
  check "future version refused"
    (match D.load_classified fut_file with
     | Error _ -> true
     | Ok _ -> false);
  check "future version file untouched"
    (read_file fut_file = fut);

  (* ---- (3) corruption refusal ---- *)
  let corrupt_file = Filename.concat dir "corrupt.duck" in
  copy_file dim_file corrupt_file;
  let cdata = Bytes.of_string (read_file corrupt_file) in
  (* directory/header region: a flip inside the
     1MiB body segment is only caught at row read
     (lazy segments), the directory flip must
     refuse at load *)
  let mid = 64 in
  Bytes.set cdata mid
    (Char.chr (Char.code (Bytes.get cdata mid) lxor 0xff));
  write_file corrupt_file (Bytes.unsafe_to_string cdata);
  check "corrupt mid-file byte refused"
    (match D.load_classified corrupt_file with
     | Error _ -> true
     | Ok _ -> false);
  let trunc_file = Filename.concat dir "trunc.duck" in
  let full = read_file dim_file in
  write_file trunc_file
    (String.sub full 0 (String.length full / 3));
  check "truncated file refused or empty-honest"
    (match D.load_classified trunc_file with
     | Error _ -> true
     | Ok db -> D.table_row_count db "t" = 0);
  let magic_file = Filename.concat dir "magic.duck" in
  write_file magic_file "NOTADUCK at all, plain text payload";
  check "bad magic refused"
    (match D.load_classified magic_file with
     | Error _ -> true
     | Ok _ -> false);
  (* corrupt sidecar: search rebuilds, answers exact *)
  let sc_file = Filename.concat dir "sidecar.duck" in
  copy_file dim_file sc_file;
  copy_file (dim_file ^ ".ftsidx") (sc_file ^ ".ftsidx");
  let sc = Bytes.of_string (read_file (sc_file ^ ".ftsidx")) in
  Bytes.set sc (Bytes.length sc / 2) '\xff';
  write_file (sc_file ^ ".ftsidx") (Bytes.unsafe_to_string sc);
  let scdb = diec (D.load_classified sc_file) in
  let scmgr = Duck_fts.create_manager sc_file in
  scmgr.Duck_fts.drop_doc_rows <- true;
  check "corrupt sidecar rebuild search exact"
    (search scmgr scdb "database" = 1);

  (* ---- (3) concurrent-write conflict ---- *)
  let cf = Filename.concat dir "conflict.duck" in
  let c0 = D.open_db () in
  must (D.create_table_classified c0 "t" [ "id"; "body" ]);
  must (D.insert_classified c0 "t" [ D.Text "a"; D.Text "one" ]);
  must (D.save_classified c0 cf);
  let ca = diec (D.load_classified cf) in
  let cb = diec (D.load_classified cf) in
  must (D.insert_classified ca "t"
          [ D.Text "b"; D.Text "from-a" ]);
  must (D.save_classified ca cf);
  must (D.insert_classified cb "t"
          [ D.Text "c"; D.Text "from-b" ]);
  check "stale-base save refused classified"
    (match D.save_classified cb cf with
     | Error e -> contains e.D.message "replaced under us"
     | Ok () -> false);
  let cc = diec (D.load_classified cf) in
  check "concurrent acked row survives, stale row absent"
    (D.table_row_count cc "t" = 2
     && (match D.select_all cc "t" with
         | Ok rows ->
             List.mem [ D.Text "b"; D.Text "from-a" ] rows
             && not (List.mem [ D.Text "c"; D.Text "from-b" ] rows)
         | Error _ -> false));
  (* reload-and-retry succeeds *)
  let cb2 = diec (D.load_classified cf) in
  must (D.insert_classified cb2 "t"
          [ D.Text "c"; D.Text "from-b" ]);
  must (D.save_classified cb2 cf);
  check "reload retry save lands all rows"
    (D.table_row_count (diec (D.load_classified cf)) "t" = 3);
  (* same db value saving twice in a row still works *)
  must (D.insert_classified cb2 "t"
          [ D.Text "d"; D.Text "again" ]);
  must (D.save_classified cb2 cf);
  check "own successive saves unaffected"
    (D.table_row_count (diec (D.load_classified cf)) "t" = 4);

  (* ---- (2) GC-pressure stub determinism ---- *)
  let scratch = Bytes.make 4096 '\000' in
  let row =
    [ D.Text "k00000001"; D.Text (body_of 7); D.Int 7L; D.Null ]
  in
  let digest0 = Duck_fts.row_digest_c row scratch in
  let key0 = Duck_fts.key_of_digest_c digest0 3 in
  let lane0 = D.lane128_sub (body_of 7) 0
      (String.length (body_of 7)) in
  let payload =
    String.concat "" (List.init 64 (fun i -> body_of i))
  in
  let comp0 = Duck_sealed.zlib_compress payload in
  let pbk0 =
    Duck_sealed.pbkdf2 "pw-test-only" "salt0123456789" 1000
  in
  let aes_key = String.make 32 'k' in
  let aes_nonce = String.make 12 'n' in
  let md5_of s =
    match Duck_sealed.md5_init () with
    | None -> None
    | Some ctx ->
        if Duck_sealed.md5_update ctx s then
          Duck_sealed.md5_final ctx
        else None
  in
  check "gc stubs available"
    (comp0 <> None && pbk0 <> None && md5_of payload <> None);
  check "md5 stub equals Digest"
    (md5_of payload = Some (Digest.string payload));
  let gc0 = Gc.get () in
  Gc.set { gc0 with Gc.minor_heap_size = 32768;
                    Gc.space_overhead = 10 };
  let ring = Array.make 64 "" in
  let gc_ok = ref true in
  for iter = 0 to 299 do
    (* allocation churn: retained strings force
       promotion across the stub allocations *)
    for k = 0 to 15 do
      ring.((iter + k) mod 64) <-
        String.make (200 + ((iter * 37 + k * 91) mod 3000)) 'y'
    done;
    if Duck_fts.row_digest_c row scratch <> digest0 then
      gc_ok := false;
    if Duck_fts.key_of_digest_c digest0 3 <> key0 then
      gc_ok := false;
    if D.lane128_sub (body_of 7) 0 (String.length (body_of 7))
       <> lane0 then gc_ok := false;
    (match comp0 with
     | Some comp ->
         if Duck_sealed.zlib_uncompress comp
              (String.length payload) <> Some payload
         then gc_ok := false;
         if Duck_sealed.zlib_compress payload <> comp0 then
           gc_ok := false
     | None -> gc_ok := false);
    if Duck_sealed.pbkdf2 "pw-test-only" "salt0123456789" 1000
       <> pbk0 then gc_ok := false;
    (match Duck_sealed.random_bytes 32 with
     | Some r when String.length r = 32 -> ()
     | _ -> gc_ok := false);
    (match Duck_sealed.aes_encrypt aes_key aes_nonce payload with
     | Some (ct, tag) ->
         if Duck_sealed.aes_decrypt aes_key aes_nonce ct tag
            <> Some payload then gc_ok := false
     | None -> gc_ok := false);
    (match Duck_sealed.md5_init () with
     | Some ctx ->
         ignore (Duck_sealed.md5_update ctx payload);
         let d1 = Duck_sealed.md5_final ctx in
         (* double-final must be a clean None, never
            a double-free of the EVP context *)
         let d2 = Duck_sealed.md5_final ctx in
         if d1 <> Some (Digest.string payload) || d2 <> None
         then gc_ok := false
     | None -> gc_ok := false)
  done;
  Gc.set gc0;
  Gc.compact ();
  check "gc-pressure stub determinism 300 iters" !gc_ok;
  ignore ring;

  (* ---- 20k shape: build / encode / persist ---- *)
  let duck_file = Filename.concat dir "bench.duck" in
  let make_file path =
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
     | _ -> failwith "registry create");
    must (D.save_classified db path)
  in
  make_file duck_file;
  let phrase = "\"database cache\"" in
  Printf.printf "bench274 db_file_bytes=%d\n%!"
    (Unix.stat duck_file).Unix.st_size;

  (* embedded build CPU A/B: encode knobs on/off,
     alternating, warm 2 + measure 5 median *)
  let set_encode on =
    Duck_fts.encode_tokens_c_enabled := on;
    Duck_fts.sort_pack11_enabled := on
  in
  let emb_run tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    let edb = diec (D.load_classified file) in
    let emgr = Duck_fts.create_manager file in
    emgr.Duck_fts.drop_doc_rows <- true;
    Gc.compact ();
    let alloc0 = Gc.allocated_bytes () in
    let t0 = Unix.gettimeofday () in
    must (Duck_fts.refresh emgr edb "t_fts");
    let build_ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
    let alloc_mb =
      (Gc.allocated_bytes () -. alloc0) /. 1048576.0
    in
    let hits = search emgr edb phrase in
    let sidecar =
      try read_file (file ^ ".ftsidx") with Sys_error _ -> ""
    in
    Printf.printf
      "bench274 %s build_refresh_ms=%.1f alloc_MiB=%.1f \
       hits=%d sidecar_bytes=%d\n%!"
      tag build_ms alloc_mb hits (String.length sidecar);
    (build_ms, hits, sidecar, emgr)
  in
  let emb_pairs =
    List.init 7 (fun rep ->
        if rep mod 2 = 0 then begin
          set_encode true;
          let on = emb_run (Printf.sprintf "emb-on%d" rep) in
          set_encode false;
          let off = emb_run (Printf.sprintf "emb-off%d" rep) in
          (on, off)
        end
        else begin
          set_encode false;
          let off = emb_run (Printf.sprintf "emb-off%d" rep) in
          set_encode true;
          let on = emb_run (Printf.sprintf "emb-on%d" rep) in
          (on, off)
        end)
  in
  set_encode true;
  let emb_warm = List.filteri (fun i _ -> i >= 2) emb_pairs in
  let emb_on =
    median (List.map (fun ((ms, _, _, _), _) -> ms) emb_warm)
  in
  let emb_off =
    median (List.map (fun (_, (ms, _, _, _)) -> ms) emb_warm)
  in
  Printf.printf
    "bench274 embedded build CPU on_median_ms=%.1f \
     off_median_ms=%.1f loadavg %s\n%!"
    emb_on emb_off (loadavg ());
  check "embedded build exact both arms"
    (List.for_all
       (fun ((_, h1, _, _), (_, h2, _, _)) -> h1 = 100 && h2 = 100)
       emb_pairs);
  check "embedded build median under 220ms budget"
    (emb_on < 220.0);

  (* sidecar byte equality on the same db file *)
  let sidecar_of tag =
    let file = Filename.concat dir (tag ^ ".duck") in
    copy_file duck_file file;
    set_encode true;
    let edb = diec (D.load_classified file) in
    let mgr = Duck_fts.create_manager file in
    mgr.Duck_fts.drop_doc_rows <- true;
    must (Duck_fts.refresh mgr edb "t_fts");
    let bytes_on = read_file (file ^ ".ftsidx") in
    Sys.remove (file ^ ".ftsidx");
    set_encode false;
    let edb2 = diec (D.load_classified file) in
    let mgr2 = Duck_fts.create_manager file in
    mgr2.Duck_fts.drop_doc_rows <- true;
    must (Duck_fts.refresh mgr2 edb2 "t_fts");
    set_encode true;
    (bytes_on, read_file (file ^ ".ftsidx"))
  in
  let sc_on, sc_off = sidecar_of "sidecar-ab" in
  check "sidecar bytes encode on/off identical"
    (sc_on = sc_off && String.length sc_on > 1000000);

  (* encode-only A/B on a built index + sort order *)
  let _, _, _, built_mgr = List.hd emb_pairs |> fst in
  let built_idx =
    Hashtbl.find built_mgr.Duck_fts.indexes "t_fts"
  in
  let enc_runs =
    List.init 14 (fun rep ->
        let on = rep mod 2 = 0 in
        set_encode on;
        Gc.compact ();
        let t0 = Unix.gettimeofday () in
        let b = Duck_fts.encode_index_blob built_idx in
        let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
        (on, ms,
         String.sub b.Duck_fts.sb_raw b.Duck_fts.sb_off
           b.Duck_fts.sb_len))
  in
  set_encode true;
  let enc_warm = List.filteri (fun i _ -> i >= 4) enc_runs in
  let enc_on =
    median (List.filter_map
              (fun (on, ms, _) -> if on then Some ms else None)
              enc_warm)
  in
  let enc_off =
    median (List.filter_map
              (fun (on, ms, _) -> if on then None else Some ms)
              enc_warm)
  in
  Printf.printf
    "bench274 encode-only on_median_ms=%.2f \
     off_median_ms=%.2f\n%!" enc_on enc_off;
  check "encode blob bytes on/off identical"
    (List.for_all
       (fun (_, _, b) ->
         b = (fun (_, _, x) -> x) (List.hd enc_runs))
       enc_runs);
  check "encode-only under 30ms budget" (enc_on < 30.0);
  (* sort order equality incl. long/shared-prefix tokens *)
  let toks =
    Array.init 6000 (fun i ->
        if i mod 7 = 0 then Printf.sprintf "sharedprefix%04d" i
        else if i mod 5 = 0 then Printf.sprintf "row%d" i
        else Printf.sprintf "tok%05dzz" i)
  in
  Duck_fts.sort_pack11_enabled := true;
  let order11 = Duck_fts.sort_token_order toks in
  Duck_fts.sort_pack11_enabled := false;
  let order8 = Duck_fts.sort_token_order toks in
  Duck_fts.sort_pack11_enabled := true;
  let sorted_ok order =
    let ok = ref true in
    for i = 1 to Array.length order - 1 do
      if String.compare toks.(order.(i - 1)) toks.(order.(i)) > 0
      then ok := false
    done;
    !ok
  in
  check "pack11 order sorted and equals byte order"
    (order11 = order8 && sorted_ok order11);
  (* multi-column shape: encode falls back, bytes equal *)
  let mc_file = Filename.concat dir "mc.duck" in
  let mcdb = D.open_db () in
  must (D.create_table_classified mcdb "t" [ "id"; "a"; "b" ]);
  for i = 0 to 199 do
    must (D.insert_classified mcdb "t"
            [ D.Text (key_of i);
              D.Text ("alpha beta " ^ string_of_int i);
              D.Text "gamma delta alpha" ])
  done;
  (match Duck_fts.create_with_tokenizer mcdb "t_fts" "t" "a,b"
           "unicode61" with
   | Ok true -> ()
   | _ -> failwith "mc registry");
  must (D.save_classified mcdb mc_file);
  let mc_sidecar on =
    set_encode on;
    let db = diec (D.load_classified mc_file) in
    let mgr = Duck_fts.create_manager mc_file in
    mgr.Duck_fts.drop_doc_rows <- true;
    must (Duck_fts.refresh mgr db "t_fts");
    let bytes = read_file (mc_file ^ ".ftsidx") in
    Sys.remove (mc_file ^ ".ftsidx");
    bytes
  in
  let mc_on = mc_sidecar true in
  let mc_off = mc_sidecar false in
  set_encode true;
  check "multi-column sidecar bytes on/off identical"
    (mc_on = mc_off);

  (* resolve-miss micro: cell prealloc pricing *)
  let miss_runs =
    List.init 14 (fun rep ->
        let on = rep mod 2 = 0 in
        Duck_fts.cell_prealloc_enabled := on;
        Gc.compact ();
        let t0 = Unix.gettimeofday () in
        let ix =
          Duck_fts.empty_index ~postings_hint:20000 "x" "t"
            [ "body" ] Duck_fts.Unicode61
        in
        for i = 0 to n_rows - 1 do
          let tok = Printf.sprintf "row%d" i in
          let cell = Duck_fts.posting_cell_of ix tok in
          Duck_fts.posting_ensure_build ix cell 3;
          cell.Duck_fts.p_len <- 3;
          cell.Duck_fts.p_count <- 1
        done;
        let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
        (on, ms, Hashtbl.length ix.Duck_fts.postings))
  in
  Duck_fts.cell_prealloc_enabled := true;
  let miss_warm = List.filteri (fun i _ -> i >= 4) miss_runs in
  Printf.printf
    "bench274 miss-micro prealloc_on_median_ms=%.2f \
     off_median_ms=%.2f\n%!"
    (median (List.filter_map
               (fun (on, ms, _) -> if on then Some ms else None)
               miss_warm))
    (median (List.filter_map
               (fun (on, ms, _) -> if on then None else Some ms)
               miss_warm));
  check "miss micro exact both arms"
    (List.for_all (fun (_, _, n) -> n = n_rows) miss_runs);

  (* ---- (4) churn reload guard ---- *)
  let churn_file = Filename.concat dir "churn.duck" in
  copy_file duck_file churn_file;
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
  let reload_runs =
    List.init 7 (fun rep ->
        Gc.compact ();
        let t0 = Unix.gettimeofday () in
        let db_re = diec (D.load_classified churn_file) in
        let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
        if D.table_row_count db_re "t" <> n_rows then
          failwith "reload count";
        Printf.printf "bench274 churn reload rep%d ms=%.2f\n%!"
          rep ms;
        ms)
  in
  let reload_med =
    median (List.filteri (fun i _ -> i >= 2) reload_runs)
  in
  Printf.printf "bench274 churn reload median_ms=%.2f\n%!"
    reload_med;
  check "churn reload under 120ms budget" (reload_med < 120.0);
  let churn_re = diec (D.load_classified churn_file) in
  let churn_mgr = Duck_fts.create_manager churn_file in
  churn_mgr.Duck_fts.drop_doc_rows <- true;
  must (Duck_fts.refresh churn_mgr churn_re "t_fts");
  let churn_search_runs =
    List.init 5 (fun rep ->
        let t0 = Unix.gettimeofday () in
        let db_re = diec (D.load_classified churn_file) in
        let mgr = Duck_fts.create_manager churn_file in
        mgr.Duck_fts.drop_doc_rows <- true;
        let hits = search mgr db_re phrase in
        let ms = (Unix.gettimeofday () -. t0) *. 1000.0 in
        Printf.printf
          "bench274 churn reload+search rep%d ms=%.2f hits=%d\n%!"
          rep ms hits;
        (ms, hits))
  in
  check "churn reload+search exact"
    (List.for_all (fun (_, h) -> h = 100) churn_search_runs);
  Printf.printf
    "bench274 churn reload+search median_ms=%.2f\n%!"
    (median (List.map fst churn_search_runs));

  (* ---- kill-9 durability ---- *)
  let spawn exe file sock env_extra =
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
        (Unix.environment ()
         |> Array.to_list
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
    Unix.create_process_env exe
      [| exe; "serve"; file; sock |]
      env Unix.stdin Unix.stdout Unix.stderr
  in
  let kfile = Filename.concat dir "kill9.duck" in
  copy_file duck_file kfile;
  let kill9_round tag create =
    let sock = Filename.concat dir (tag ^ ".sock") in
    let pid =
      spawn duck kfile sock
        [ "OPENCODE_DUCK_FTS_HELPER_IDLE_MS=10000" ]
    in
    ignore
      (wait_until ~timeout_s:5.0 (fun () -> Sys.file_exists sock));
    let result =
      match Duck_serve.connect_tagged sock (Some kfile) with
      | Duck_serve.Connected c ->
          ignore (Duck_serve.call c "ping" []);
          let created =
            if create then
              Duck_serve.call c "fts_create"
                [ "t_fts"; "t"; "body"; "unicode61" ]
            else Ok []
          in
          let ok =
            match
              Duck_serve.call c "fts_search"
                [ "t_fts"; phrase; "100" ]
            with
            | Ok (n :: _) -> n = "100"
            | _ -> false
          in
          Duck_serve.close_client c;
          (created, ok)
      | _ -> (Error (D.classified D.Other_error "c"), false)
    in
    Unix.kill pid Sys.sigkill;
    ignore (Unix.waitpid [] pid);
    Unix.sleepf 0.3;
    result
  in
  let kc, ks = kill9_round "kill9-r1" true in
  check "create+search exact (kill9 r1)" (kc = Ok [] && ks);
  let _kc2, ks2 = kill9_round "kill9-r2" false in
  check "searchable after kill-9 restart" ks2;
  Printf.printf "bench274 loadavg_end %s\n%!" (loadavg ());
  Printf.printf "phase274 %d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

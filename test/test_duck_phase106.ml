(* Phase 106: sqlite_file classified errors (reader /
   import / writer / MATCH twins).

   Every public Sqlite_file entry point answered corrupt
   / io / unsupported / refusal as indistinguishable bare
   strings; a caller could only match English prefixes.
   This phase adds [_classified] twins for all nine
   result-returning entries (read_schema, read_tables,
   scan_table, with_tables, import_to_duck,
   write_options_of_sqlite_file, write_sqlite_file,
   write_sqlite_file_with_options, fts_match_query),
   reusing Duck_db.error_kind (phase 71).  Kind is
   decided where the failure is raised (the internal
   [Bad] now carries it), messages are verbatim, plain
   forms are string wrappers.  Duck_db failures
   re-raised inside (select_all on export / MATCH,
   create_table on import) keep their own kind.

   Synthetic data only, isolated temp dir.

     dune build -j 2 test/test_duck_phase106.exe
     _build/default/test/test_duck_phase106.exe *)

open Ocaml_opencode_lib

module S = Sqlite_file

let failures = ref 0
let total = ref 0

let check name cond =
  incr total;
  if cond then Printf.printf "ok %s\n%!" name
  else begin
    incr failures;
    Printf.printf "FAIL %s\n%!" name
  end

let kind_of = function
  | Error (e : Duck_db.classified_error) -> Some e.kind
  | Ok _ -> None

let msg_of = function
  | Error (e : Duck_db.classified_error) -> Some e.message
  | Ok _ -> None

let die = function Ok x -> x | Error e -> failwith e
let diec = function
  | Ok x -> x
  | Error (e : Duck_db.classified_error) -> failwith e.message
let u r = Result.map (fun _ -> ()) r

let corrupt = Some Duck_db.Corrupt_file
let io = Some Duck_db.Io_error
let unsupported = Some Duck_db.Unsupported_file
let other = Some Duck_db.Other_error

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let read_file path =
  let ic = open_in_bin path in
  Fun.protect
    ~finally:(fun () -> close_in_noerr ic)
    (fun () -> In_channel.input_all ic)

let write_file path data =
  let oc = open_out_bin path in
  Fun.protect
    ~finally:(fun () -> close_out_noerr oc)
    (fun () -> output_string oc data)

let find_sub data needle =
  let n = String.length data and m = String.length needle in
  let rec go i =
    if i + m > n then None
    else if String.sub data i m = needle then Some i
    else go (i + 1)
  in
  go 0

let flip data pos =
  let b = Bytes.of_string data in
  Bytes.set b pos (Char.chr (Char.code (Bytes.get b pos) lxor 0xff));
  Bytes.to_string b

let spec =
  { S.wf_columns = [ ("a", false) ];
    wf_tokenizer = S.Wfts_ascii;
    wf_porter = false;
    wf_prefix = [];
    wf_detail = S.Wfts_detail_full;
    wf_columnsize = true;
    wf_content = S.Wfts_contentful;
    wf_pretokenized = false;
    wf_averages = None }

let () =
  let dir = temp_dir "duck106" in
  let at name = Filename.concat dir name in
  let db = Duck_db.open_db () in
  die (Duck_db.create_table db "kv" [ "k"; "v" ]);
  die
    (Duck_db.insert db "kv"
       [ Duck_db.Text "a"; Duck_db.Text "hello world" ]);
  die (Duck_db.create_table db "docs" [ "a" ]);
  die
    (Duck_db.import_rows db "docs"
       [ [ Duck_db.Text "database data" ];
         [ Duck_db.Text "data" ] ]);
  let good = at "good.db" in
  let report = die (S.write_sqlite_file db good) in
  let data = read_file good in
  let tables = die (S.read_tables good) in
  let kv_ti = List.find (fun t -> t.S.ti_name = "kv") tables in
  check "reader success equivalence"
    (diec (S.read_schema_classified good)
     = die (S.read_schema good)
     && List.map
          (fun t -> t.S.ti_name)
          (diec (S.read_tables_classified good))
        = [ "kv"; "docs" ]
     && diec (S.scan_table_classified good kv_ti)
        = die (S.scan_table good kv_ti)
     && diec
          (S.with_tables_classified good (fun ts scan ->
               List.map
                 (fun t ->
                   (t.S.ti_name, Result.map List.length (scan t)))
                 ts))
        = [ ("kv", Ok 1); ("docs", Ok 2) ]
     && die
          (S.with_tables good (fun ts scan ->
               List.map
                 (fun t ->
                   (t.S.ti_name, Result.map List.length (scan t)))
                 ts))
        = [ ("kv", Ok 1); ("docs", Ok 2) ]);
  let imported, ireport = diec (S.import_to_duck_classified good) in
  let imported2, ireport2 = die (S.import_to_duck good) in
  check "import success equivalence"
    (ireport = ireport2
     && die (Duck_db.select_all imported "kv")
        = die (Duck_db.select_all imported2 "kv")
     && die (Duck_db.select_all imported "docs")
        = [ [ Duck_db.Text "database data" ];
            [ Duck_db.Text "data" ] ]);
  let options, oreport =
    diec (S.write_options_of_sqlite_file_classified good)
  in
  let options2, oreport2 =
    die (S.write_options_of_sqlite_file good)
  in
  check "write_options success equivalence"
    (oreport = oreport2
     && options.S.wo_column_types = options2.S.wo_column_types
     && oreport.S.sor_tables = 2);
  let good2 = at "good2.db" in
  let report2 = diec (S.write_sqlite_file_classified db good2) in
  let good3 = at "good3.db" in
  let report3 =
    diec
      (S.write_sqlite_file_with_options_classified db
         S.no_write_options good3)
  in
  check "writer success equivalence"
    (report = report2 && report = report3
     && read_file good2 = data && read_file good3 = data);
  check "MATCH success equivalence"
    (diec (S.fts_match_query_classified db "docs" spec "data")
     = die (S.fts_match_query db "docs" spec "data")
     && List.map
          (fun h -> h.S.fm_rowid)
          (diec (S.fts_match_query_classified db "docs" spec "data"))
        = [ 2L; 1L ]);
  (* corrupt: bad magic / truncated / bad wal *)
  let bad = at "bad.db" in
  write_file bad
    ("XXXX" ^ String.sub data 4 (String.length data - 4));
  let bare_magic = "not a sqlite database file (bad magic)" in
  check "corrupt bad magic: reader twins corrupt, plain bare"
    (kind_of (u (S.read_schema_classified bad)) = corrupt
     && msg_of (u (S.read_schema_classified bad)) = Some bare_magic
     && S.read_schema bad = Error bare_magic
     && kind_of (u (S.read_tables_classified bad)) = corrupt
     && kind_of (u (S.scan_table_classified bad kv_ti)) = corrupt
     && kind_of (u (S.with_tables_classified bad (fun _ _ -> ())))
        = corrupt
     && kind_of (u (S.import_to_duck_classified bad)) = corrupt
     && msg_of (u (S.import_to_duck_classified bad))
        = Some bare_magic
     && S.import_to_duck bad = Error bare_magic
     && kind_of (u (S.write_options_of_sqlite_file_classified bad))
        = corrupt);
  let trunc = at "trunc.db" in
  write_file trunc (String.sub data 0 (String.length data - 100));
  check "corrupt truncated file"
    (kind_of (u (S.read_schema_classified trunc)) = corrupt
     && msg_of (u (S.read_schema_classified trunc))
        = Some "truncated file (not a whole number of pages)"
     && S.read_schema trunc
        = Error "truncated file (not a whole number of pages)");
  let walbad = at "walbad.db" in
  write_file walbad data;
  write_file (walbad ^ "-wal") "x";
  check "corrupt wal sidecar"
    (kind_of (u (S.read_schema_classified walbad)) = corrupt
     && msg_of (u (S.read_schema_classified walbad))
        = Some "wal file too short"
     && S.read_schema walbad = Error "wal file too short");
  (* io: missing file *)
  let missing = at "nope.db" in
  check "io missing file: twins io, message = plain"
    (kind_of (u (S.read_schema_classified missing)) = io
     && kind_of (u (S.import_to_duck_classified missing)) = io
     && kind_of
          (u (S.write_options_of_sqlite_file_classified missing))
        = io
     && msg_of (u (S.read_schema_classified missing))
        = (match S.read_schema missing with
           | Error m -> Some m
           | Ok _ -> None));
  (* unsupported: encoding, virtual table scan *)
  let enc = at "enc.db" in
  let b = Bytes.of_string data in
  Bytes.set b 59 '\009';
  write_file enc (Bytes.to_string b);
  let bare_enc =
    "unsupported text encoding 9 (only UTF-8 / UTF-16le / \
     UTF-16be read)"
  in
  check "unsupported encoding"
    (kind_of (u (S.read_schema_classified enc)) = unsupported
     && msg_of (u (S.read_schema_classified enc)) = Some bare_enc
     && S.read_schema enc = Error bare_enc);
  let fts_path = at "fts.db" in
  ignore
    (die
       (S.write_sqlite_file_with_options db
          { S.no_write_options with wo_fts5 = [ ("docs", spec) ] }
          fts_path));
  let fts_tables = die (S.read_tables fts_path) in
  let docs_ti =
    List.find (fun t -> t.S.ti_name = "docs") fts_tables
  in
  check "unsupported virtual table scan (inner + direct)"
    (docs_ti.S.ti_virtual
     && kind_of (u (S.scan_table_classified fts_path docs_ti))
        = unsupported
     && msg_of (u (S.scan_table_classified fts_path docs_ti))
        = (match S.scan_table fts_path docs_ti with
           | Error m -> Some m
           | Ok _ -> None)
     && List.assoc_opt "docs"
          (diec
             (S.with_tables_classified fts_path (fun ts scan ->
                  List.map
                    (fun t -> (t.S.ti_name, kind_of (u (scan t))))
                    ts)))
        = Some unsupported);
  (* other: journal present *)
  write_file (good ^ "-journal") "x";
  let bare_journal =
    "rollback journal present: main file may be \
     mid-transaction, refusing to guess"
  in
  let journal_kind = kind_of (u (S.read_schema_classified good)) in
  let journal_msg = msg_of (u (S.read_schema_classified good)) in
  let journal_plain = S.read_schema good in
  Sys.remove (good ^ "-journal");
  check "other journal present"
    (journal_kind = other && journal_msg = Some bare_journal
     && journal_plain = Error bare_journal);
  (* writer refusals: other / io *)
  check "writer target exists other, message = plain"
    (kind_of (u (S.write_sqlite_file_classified db good)) = other
     && msg_of (u (S.write_sqlite_file_classified db good))
        = Some
            ("sqlite export target exists, refusing to clobber: "
             ^ good)
     && S.write_sqlite_file db good
        = Error
            ("sqlite export target exists, refusing to clobber: "
             ^ good));
  let nodir = Filename.concat dir "no/such/out.db" in
  check "writer missing directory io, message = plain"
    (kind_of (u (S.write_sqlite_file_classified db nodir)) = io
     && msg_of (u (S.write_sqlite_file_classified db nodir))
        = (match S.write_sqlite_file db nodir with
           | Error m -> Some m
           | Ok _ -> None)
     && not (Sys.file_exists nodir));
  let unknown_opts =
    { S.no_write_options with wo_column_types = [ ("nope", []) ] }
  in
  let unknown_path = at "unknown.db" in
  check "writer validation other, no file written"
    (kind_of
       (u
          (S.write_sqlite_file_with_options_classified db
             unknown_opts unknown_path))
     = other
     && msg_of
          (u
             (S.write_sqlite_file_with_options_classified db
                unknown_opts unknown_path))
        = Some
            "sqlite export declared types for unknown table: nope"
     && not (Sys.file_exists unknown_path));
  (* MATCH refusals: other *)
  check "MATCH bad syntax / weights / no table other"
    (kind_of
       (u
          (S.fts_match_query_classified db "docs" spec
             "\"unterminated"))
     = other
     && msg_of
          (u
             (S.fts_match_query_classified db "docs" spec
                "\"unterminated"))
        = (match
             S.fts_match_query db "docs" spec "\"unterminated"
           with
           | Error m -> Some m
           | Ok _ -> None)
     && kind_of
          (u
             (S.fts_match_query_classified db "docs" spec
                ~weights:[ 1.0; 2.0 ] "data"))
        = other
     && kind_of
          (u (S.fts_match_query_classified db "nope" spec "data"))
        = other);
  (* duck-side corrupt kind preserved through MATCH + writer *)
  let duck_path = at "docs.duck" in
  let ddb = Duck_db.open_db () in
  die (Duck_db.create_table ddb "docs" [ "a" ]);
  for i = 1 to 200 do
    die
      (Duck_db.insert ddb "docs"
         [ Duck_db.Text (Printf.sprintf "marker%05d data" i) ])
  done;
  die (Duck_db.save ddb duck_path);
  let clean = read_file duck_path in
  (match find_sub clean "marker00042" with
   | None -> check "corrupt duck fixture locates row" false
   | Some pos ->
       let cpath = at "docs_corrupt.duck" in
       write_file cpath (flip clean (pos + 5));
       let cdb = die (Duck_db.load cpath) in
       let out = at "corrupt_out.db" in
       check "corrupt duck: MATCH + writer twins corrupt"
         (kind_of
            (u
               (S.fts_match_query_classified cdb "docs" spec
                  "data"))
          = corrupt
          && kind_of (u (S.write_sqlite_file_classified cdb out))
             = corrupt
          && msg_of (u (S.write_sqlite_file_classified cdb out))
             = (match S.write_sqlite_file cdb out with
                | Error m -> Some m
                | Ok _ -> None)
          && not (Sys.file_exists out)));
  (* concurrency: classified writer + MATCH hammer *)
  let hammer_ok = ref true in
  let threads =
    List.init 4 (fun t ->
        Thread.create
          (fun () ->
            for i = 1 to 25 do
              let p = at (Printf.sprintf "hammer_%d_%d.db" t i) in
              (match S.write_sqlite_file_classified db p with
               | Ok _ -> Sys.remove p
               | Error _ -> hammer_ok := false);
              match
                S.fts_match_query_classified db "docs" spec "data"
              with
              | Ok hits ->
                  if List.length hits <> 2 then hammer_ok := false
              | Error _ -> hammer_ok := false
            done)
          ())
  in
  List.iter Thread.join threads;
  check "4-thread classified writer+MATCH hammer clean" !hammer_ok;
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

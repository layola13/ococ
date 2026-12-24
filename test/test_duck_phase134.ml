(* Phase 134: FTS5 doclist index pages on export.
   Phase 76 split a large doclist across segment
   leaves but wrote no doclist index page: the _idx
   pgno stayed even and sqlite seeking a rowid in a
   long doclist had to scan continuation leaves in
   order.  Sqlite itself writes an interior page
   (in _data at id (segid lsl 37) lor (1 lsl 36)
   lor start_leaf, _idx pgno odd for that leaf)
   holding varint 0, the pgno of the first indexed
   leaf, then signed varint deltas of the first
   fresh-doclist rowid of each indexed leaf (0 for
   a pure-completion leaf after indexing starts).
   Probes of sqlite 3.45.1 (synthetic): it indexes
   a doclist spanning at least five leaves when it
   is the last term, but the same doclist followed
   by another term needs a sixth leaf -- an
   optional optimisation either way, since deleting
   the page and clearing the odd bit leaves MATCH,
   bm25, integrity-check, delete, insert and
   optimize all working (phase 76 probe), and
   adding one where sqlite wrote none is likewise
   accepted (phase 134 manual probe).  The writer
   now indexes every split doclist spanning at
   least five leaves with at least one fresh entry
   after its start leaf.  Synthetic data only; the
   exported file is left in the temp dir (path
   printed) for the Python sqlite3 differential
   recorded in docs/DUCK-DB.md phase 134.  Never
   touches a real opencode.db or real secrets. *)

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

let die = function Ok x -> x | Error e -> failwith e

let temp_dir label =
  let dir =
    Filename.concat (Filename.get_temp_dir_name ())
      (label ^ "_" ^ string_of_int (Unix.getpid ()))
  in
  (try Unix.mkdir dir 0o700 with Unix.Unix_error _ -> ());
  dir

let base_spec =
  { S.wf_columns = [ ("a", false) ];
    wf_tokenizer = S.Wfts_unicode61 1;
    wf_porter = false;
    wf_prefix = [];
    wf_detail = S.Wfts_detail_full;
    wf_columnsize = true;
    wf_content = S.Wfts_contentful;
    wf_pretokenized = false;
    wf_averages = None }

let add_table duck name rows =
  die (Duck_db.create_table duck name [ "a" ]);
  die
    (Duck_db.import_rows duck name
       (List.map (fun text -> [ Duck_db.Text text ]) rows))

let repeat n text = List.init n (fun _ -> text)

(* signed sqlite varints in an interior blob *)
let varints blob =
  let n = String.length blob in
  let rec go i acc =
    if i >= n then List.rev acc
    else begin
      let rec read i k v =
        let byte = Char.code blob.[i] in
        if k = 8 then (i + 1, Int64.logor (Int64.shift_left v 8)
                               (Int64.of_int byte))
        else
          let v =
            Int64.logor (Int64.shift_left v 7)
              (Int64.of_int (byte land 0x7f))
          in
          if byte land 0x80 = 0 then (i + 1, v)
          else read (i + 1) (k + 1) v
      in
      let i, v = read i 0 0L in
      go i (v :: acc)
    end
  in
  go 0 []

let scan_named path name =
  let tables = die (S.read_tables path) in
  match
    List.find_opt (fun ti -> ti.S.ti_name = name) tables
  with
  | Some ti -> die (S.scan_table path ti)
  | None -> failwith ("no table " ^ name)

(* interiors of one FTS table: (start_leaf, varints) *)
let interiors path table =
  scan_named path (table ^ "_data")
  |> List.filter_map (fun (id, values) ->
         let pgno = Int64.logand id 0x1fffffffffL in
         if pgno >= 0x1000000000L then
           match values with
           | [ _; S.Blob blob ] ->
               Some
                 ( Int64.to_int
                     (Int64.sub pgno 0x1000000000L),
                   varints blob )
           | _ -> failwith "bad _data row"
         else None)
  |> List.sort compare

let idx_rows path table =
  scan_named path (table ^ "_idx")
  |> List.map (fun (_, values) ->
         match values with
         | [ S.Int _; S.Blob term; S.Int pgno ] ->
             (term, Int64.to_int pgno)
         | _ -> failwith "bad _idx row")
  |> List.sort compare

let cumulative deltas =
  let rec go prev = function
    | [] -> []
    | d :: rest ->
        let cur = Int64.add prev d in
        cur :: go cur rest
  in
  go 0L deltas

let () =
  let dir = temp_dir "duck134" in
  let exported = Filename.concat dir "exported.db" in
  let duck = Duck_db.open_db () in
  add_table duck "docs_both" (repeat 6000 "aaa bbb");
  add_table duck "docs_mid"
    (repeat 1300 "aaa" @ repeat 4500 "common"
     @ [ "zzz" ]);
  add_table duck "docs_huge"
    (String.concat " " (repeat 30000 "common")
     :: repeat 6000 "common");
  add_table duck "docs_small" (repeat 4000 "common");
  add_table duck "docs_single_huge"
    [ String.concat " " (repeat 30000 "common");
      "zebra" ];
  add_table duck "docs_none" (repeat 20000 "common");
  add_table duck "docs_prefix"
    (List.init 6000 (fun i ->
         "common uniq" ^ string_of_int (i + 1)));
  die (Duck_db.create_table duck "ext" [ "id"; "a" ]);
  die
    (Duck_db.import_rows duck "ext"
       (List.init 6000 (fun i ->
            [ Duck_db.Int (Int64.of_int (i - 100000));
              Duck_db.Text "common" ])));
  die (Duck_db.create_table duck "docs_ext" [ "a" ]);
  die
    (Duck_db.import_rows duck "docs_ext"
       (repeat 6000 [ Duck_db.Text "common" ]
        |> List.map (fun row -> row)));
  let wr =
    die
      (S.write_sqlite_file_with_options duck
         { S.no_write_options with
           wo_fts5 =
             [ ("docs_both", base_spec);
               ("docs_mid", base_spec);
               ("docs_huge", base_spec);
               ("docs_small", base_spec);
               ("docs_single_huge", base_spec);
               ( "docs_none",
                 { base_spec with
                   wf_detail = S.Wfts_detail_none;
                   wf_columnsize = false } );
               ( "docs_prefix",
                 { base_spec with wf_prefix = [ 2 ] } );
               ( "docs_ext",
                 { base_spec with
                   wf_content =
                     S.Wfts_external ("ext", Some "id") } )
             ] }
         exported)
  in
  Printf.printf "EXPORTED %s\nwr fts5=%d rows=%d\n%!"
    exported wr.S.wr_fts5_tables wr.S.wr_rows;
  check "export fts5=8" (wr.S.wr_fts5_tables = 8);
  (* both big doclists indexed, exact interior shape *)
  check "both doclists indexed exact"
    (interiors exported "docs_both"
     = [ (1, [ 0L; 2L; 1348L; 1348L; 1348L; 1348L ]);
         (5, [ 0L; 6L; 739L; 1348L; 1348L; 1348L ]) ]
     && idx_rows exported "docs_both"
        = [ ("", 3); ("0b", 11) ]);
  (* doclist starting mid-leaf, following term even *)
  check "mid-leaf start indexed exact"
    (interiors exported "docs_mid"
     = [ (1, [ 0L; 2L; 1345L; 1348L; 1348L; 1348L ]) ]
     && idx_rows exported "docs_mid"
        = [ ("", 3); ("0z", 10) ]);
  (* huge first document: pure-completion leaves are
     skipped, indexing starts at the first fresh leaf *)
  check "huge first doc indexed from first fresh leaf"
    (match interiors exported "docs_huge" with
     | [ (1, 0L :: next_pgno :: deltas) ] ->
         next_pgno >= 2L
         && List.length deltas >= 4
         && cumulative deltas
            |> List.hd = 2L
     | _ -> false);
  check "small doclist not indexed"
    (interiors exported "docs_small" = []
     && idx_rows exported "docs_small" = [ ("", 2) ]);
  check "single huge doc not indexed"
    (interiors exported "docs_single_huge" = []
     && List.for_all
          (fun (_, pgno) -> pgno mod 2 = 0)
          (idx_rows exported "docs_single_huge"));
  check "detail none big doclist indexed"
    (match interiors exported "docs_none" with
     | [ (1, 0L :: 2L :: deltas) ] ->
         List.length deltas = 4
         && cumulative deltas
            = List.sort Int64.compare
                (cumulative deltas)
     | _ -> false);
  check "prefix doclist indexed too"
    (List.length (interiors exported "docs_prefix") >= 2);
  check "negative rowids indexed signed"
    (match interiors exported "docs_ext" with
     | [ (1, 0L :: 2L :: deltas) ] ->
         List.length deltas = 4
         && (match cumulative deltas with
             | first :: _ -> first < 0L
             | [] -> false)
     | _ -> false);
  (* invariant: one odd _idx row per interior page,
     on the interior's start leaf *)
  check "odd idx rows match interiors everywhere"
    (List.for_all
       (fun table ->
         let ints = interiors exported table in
         let odd_leaves =
           idx_rows exported table
           |> List.filter_map (fun (_, pgno) ->
                  if pgno mod 2 = 1 then
                    Some (pgno / 2)
                  else None)
           |> List.sort compare
         in
         odd_leaves = List.map fst ints)
       [ "docs_both"; "docs_mid"; "docs_huge";
         "docs_small"; "docs_single_huge"; "docs_none";
         "docs_prefix"; "docs_ext" ]);
  (* round trip: importer ignores interior pages *)
  let duck2, report = die (S.import_to_duck exported) in
  check "re-import nothing skipped"
    (report.S.ir_skipped = []);
  check "snapshots equal cell for cell"
    (List.for_all
       (fun name ->
         Duck_db.select_all duck name
         = Duck_db.select_all duck2 name)
       [ "docs_both"; "docs_mid"; "docs_huge";
         "docs_small"; "docs_single_huge"; "docs_none";
         "docs_prefix"; "ext" ]);
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1

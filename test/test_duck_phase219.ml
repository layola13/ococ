(* Phase 219: memory -- list streaming, bulk-import
   residency, journal-replay residency.  [row_list] keeps
   its single-frame wire shape but the daemon encodes it
   in two streamed folds; [row_list_stream] is the
   one-pass chunked form the thin-client fold rides;
   journal replay records packed 20-byte row references
   instead of resident rows; bulk import (daemon batch
   commits and [import_rows_batched_classified])
   checkpoints + evicts so residency is one chunk.
   These fixtures pin the semantics: order, empty table,
   mid-stream corrupt error with prefix delivered,
   daemon and embedded fold equivalence, journal-ref
   overlay folding (insert/delete/replace/savepoint),
   batched import equivalence and mid-import failure,
   eviction leaving a lazy table that still reads and
   writes correctly.  Synthetic data only. *)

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

let must = function
  | Ok () -> ()
  | Error e -> failwith e.D.message

let diec = function Ok x -> x | Error e -> failwith e.D.message

let kind_of = function
  | Ok _ -> "ok"
  | Error (e : D.classified_error) -> D.error_kind_to_string e.kind

let tmpdir label =
  let base =
    Filename.concat (Filename.get_temp_dir_name ())
      (Printf.sprintf "duck219-%s-%d" label (Unix.getpid ()))
  in
  (try Unix.mkdir base 0o700 with Unix.Unix_error _ -> ());
  base

let body = String.make 190 'x'
let key i = Printf.sprintf "k%08d" i
let row i = [ D.Text (key i); D.Text body; D.Int (Int64.of_int i) ]

let seed_file path n =
  let seed = D.open_db () in
  must (D.create_table_classified seed "t" [ "id"; "body"; "n" ]);
  for i = 0 to n - 1 do
    must (D.insert_classified seed "t" (row i))
  done;
  must (D.save_classified seed path);
  seed

let wait_socket path =
  let rec go n =
    if Sys.file_exists path then true
    else if n = 0 then false
    else begin
      Unix.sleepf 0.01;
      go (n - 1)
    end
  in
  go 500

let () =
  Unix.putenv "OPENCODE_DUCK_DAEMON" "off";
  let dir = tmpdir "main" in
  (* ---- embedded fold equivalence ---- *)
  let path = Filename.concat dir "big.duck" in
  ignore (seed_file path 3000);
  let db = diec (D.load_classified path) in
  let folded =
    diec
      (D.fold_rows_classified db "t" [] (fun acc r -> r :: acc))
    |> List.rev
  in
  check "embedded fold equals select_all order"
    (folded = diec (D.select_all_classified db "t"));
  check "fold leaves table unmaterialized on fresh load"
    (let db2 = diec (D.load_classified path) in
     ignore
       (diec (D.fold_rows_classified db2 "t" 0 (fun c _ -> c + 1)));
     not (D.table_materialized db2 "t"));
  (* empty table + missing-table creation parity *)
  let edb = D.open_db () in
  check "fold_rows_embedded creates missing table, empty fold"
    (Duck_client.fold_rows_embedded edb "e" [ "id" ] 0
       (fun c _ -> c + 1)
     = Ok 0
     && D.table_columns edb "e" = Some [ "id" ]);
  check "fold unknown table classified other"
    (kind_of (D.fold_rows_classified edb "nope" 0 (fun c _ -> c))
     = "other");
  (* ---- journal replay references ---- *)
  let jpath = Filename.concat dir "journal.duck" in
  let jseed = seed_file jpath 100 in
  (* append 2500 rows as journal frames (no compaction:
     raise thresholds so saves stay appends) *)
  ignore
    (D.set_journal_compaction jseed ~max_frames:100000
       ~max_bytes:(64 * 1024 * 1024));
  for batch = 0 to 4 do
    for i = 0 to 499 do
      must (D.insert_classified jseed "t" (row (100 + (batch * 500) + i)))
    done;
    must (D.save_classified jseed jpath)
  done;
  (* a table created entirely in the journal tail *)
  must (D.create_table_classified jseed "jt" [ "id"; "body"; "n" ]);
  for i = 0 to 99 do
    must (D.insert_classified jseed "jt" (row i))
  done;
  must (D.save_classified jseed jpath);
  let jdb = diec (D.load_classified jpath) in
  check "journal replay row count" (D.table_row_count jdb "t" = 2600);
  check "journal replay fold equals select_all"
    (diec
       (D.fold_rows_classified jdb "t" [] (fun acc r -> r :: acc))
     |> List.rev
     = diec (D.select_all_classified jdb "t"));
  check "journal-created table folds its refs"
    (diec (D.fold_rows_classified jdb "jt" 0 (fun c _ -> c + 1))
     = 100);
  check "journal overlay count is refs, table lazy"
    (let fresh = diec (D.load_classified jpath) in
     not (D.table_materialized fresh "t"));
  (* keyed delete/replace of a journal-ref overlay row *)
  let jdb2 = diec (D.load_classified jpath) in
  (match D.create_index jdb2 "t" "id" with
   | Ok () -> ()
   | Error e -> failwith e);
  check "keyed delete of journal-ref row"
    (diec (D.delete_by_key_classified jdb2 "t" "id" (D.Text (key 2000)))
     = 1
     && diec (D.lookup_by_classified jdb2 "t" "id" (D.Text (key 2000)))
        = []);
  check "fold count after ref delete"
    (diec (D.fold_rows_classified jdb2 "t" 0 (fun c _ -> c + 1))
     = 2599);
  (* savepoint rollback restores refs *)
  let jdb3 = diec (D.load_classified jpath) in
  must (D.savepoint_classified jdb3 "sp");
  must (D.insert_classified jdb3 "t" (row 9999));
  must (D.rollback_to_classified jdb3 "sp");
  must (D.release_classified jdb3 "sp");
  check "savepoint rollback restores journal refs"
    (D.table_row_count jdb3 "t" = 2600
     && diec (D.fold_rows_classified jdb3 "t" 0 (fun c _ -> c + 1))
        = 2600);
  (* compaction of a journal tail streams refs and the
     result reloads identically *)
  must (D.compact_classified jdb jpath);
  let jdb4 = diec (D.load_classified jpath) in
  check "compacted journal tail reloads whole"
    (D.table_row_count jdb4 "t" = 2600
     && D.table_row_count jdb4 "jt" = 100
     && diec (D.fold_rows_classified jdb4 "t" 0 (fun c _ -> c + 1))
        = 2600);
  (* ---- evict + batched import ---- *)
  let ipath = Filename.concat dir "import.duck" in
  let idb = D.open_db () in
  must (D.create_table_classified idb "t" [ "id"; "body"; "n" ]);
  let next_i = ref 0 in
  let imported =
    diec
      (D.import_rows_batched_classified idb ipath "t" ~batch:700
         ~checkpoint_bytes:(256 * 1024) (fun () ->
           if !next_i >= 5000 then None
           else begin
             let i = !next_i in
             incr next_i;
             Some (row i)
           end))
  in
  check "batched import count" (imported = 5000);
  check "batched import table evicted to lazy"
    (not (D.table_materialized idb "t"));
  check "batched import fold equals expected order"
    (diec
       (D.fold_rows_classified idb "t" (0, true)
          (fun (i, ok) r -> (i + 1, ok && r = row i)))
     = (5000, true));
  check "write after evict lands and reads back"
    (must (D.insert_classified idb "t" (row 5000));
     must (D.save_classified idb ipath);
     let reloaded = diec (D.load_classified ipath) in
     D.table_row_count reloaded "t" = 5001);
  (* mid-import failure: saved chunks stay, error classified *)
  let fpath = Filename.concat dir "import-fail.duck" in
  let fdb = D.open_db () in
  must (D.create_table_classified fdb "t" [ "id"; "body"; "n" ]);
  let fi = ref 0 in
  let failed =
    D.import_rows_batched_classified fdb fpath "t" ~batch:100
      (fun () ->
        incr fi;
        if !fi = 250 then Some [ D.Text "bad-width" ]
        else if !fi > 1000 then None
        else Some (row !fi))
  in
  check "batched import width failure classified other"
    (kind_of failed = "other");
  check "batched import failure keeps saved chunks"
    (let reloaded = diec (D.load_classified fpath) in
     D.table_row_count reloaded "t" = 200);
  check "batched import unknown table other"
    (kind_of
       (D.import_rows_batched_classified fdb fpath "nope"
          (fun () -> None))
     = "other");
  (* ---- daemon streaming ---- *)
  let dpath = Filename.concat dir "daemon.duck" in
  ignore (seed_file dpath 3000);
  let sock = Filename.concat dir "daemon.sock" in
  let server_result = ref None in
  let server =
    Thread.create
      (fun () ->
        server_result :=
          Some
            (Duck_serve.serve ~db_path:dpath ~socket_path:sock
               ~busy_timeout_ms:0 ~max_clients:3 ()))
      ()
  in
  check "daemon socket appears" (wait_socket sock);
  let c = Duck_serve.connect sock in
  check "daemon hello"
    (Duck_serve.call c "hello" [ "1" ]
     = Ok [ "duck-daemon/1"; "proto=1" ]);
  (* row_list wire shape unchanged, assembled via stream *)
  check "daemon row_list shape and count"
    (match Duck_serve.call c "row_list" [ "t" ] with
     | Ok ("3000" :: "3" :: fields) -> List.length fields = 9000
     | _ -> false);
  check "daemon row_list missing table other"
    (kind_of (Duck_serve.call c "row_list" [ "nope" ]) = "other");
  (* stream fold: order + count, chunked *)
  let streamed =
    Duck_serve.call_stream c "row_list_stream" [ "t" ] (0, true)
      (fun (i, ok) r -> (i + 1, ok && r = row i))
  in
  check "daemon stream fold order and count"
    (streamed = Ok (3000, true));
  check "daemon stream missing table other"
    (kind_of
       (Duck_serve.call_stream c "row_list_stream" [ "nope" ] 0
          (fun c _ -> c + 1))
     = "other");
  (* empty table stream *)
  ignore (Duck_serve.call c "create_table" [ "e"; "id" ]);
  check "daemon stream empty table"
    (Duck_serve.call_stream c "row_list_stream" [ "e" ] 0
       (fun c _ -> c + 1)
     = Ok 0);
  check "daemon row_list empty shape ncols 0"
    (Duck_serve.call c "row_list" [ "e" ] = Ok [ "0"; "0" ]);
  (* batch sub-op row_list still whole-frame inside batch *)
  check "batch row_list sub-op still answers"
    (match
       Duck_serve.call c "batch"
         [ "1"; "row_list"; "1"; "e" ]
     with
     | Ok [ "1"; "2"; "0"; "0" ] -> true
     | _ -> false);
  ignore (Duck_serve.call c "close" []);
  Duck_serve.close_client c;
  (* thin-client fold over the same daemon *)
  let client_folded =
    Duck_client.fold_rows (Filename.chop_extension dpath) sock "t" [ "id"; "body"; "n" ]
      (0, true) (fun (i, ok) r -> (i + 1, ok && r = row i))
  in
  check "thin-client fold_rows order and count"
    (client_folded = Ok (3000, true));
  check "thin-client fold creates missing table"
    (Duck_client.fold_rows (Filename.chop_extension dpath) sock "fresh" [ "id" ] 0
       (fun c _ -> c + 1)
     = Ok 0);
  Duck_client.disconnect ();
  (* third connection: qualified stream over attach *)
  let aux_path = Filename.concat dir "aux.duck" in
  ignore (seed_file aux_path 10);
  let c3 = Duck_serve.connect sock in
  ignore (Duck_serve.call c3 "hello" [ "1" ]);
  ignore (Duck_serve.call c3 "attach" [ "aux"; aux_path; "ro" ]);
  check "qualified stream fold"
    (Duck_serve.call_stream c3 "row_list_qualified_stream"
       [ "aux.t" ] 0 (fun c _ -> c + 1)
     = Ok 10);
  check "qualified row_list shape"
    (match Duck_serve.call c3 "row_list_qualified" [ "aux.t" ] with
     | Ok ("10" :: "3" :: _) -> true
     | _ -> false);
  ignore (Duck_serve.call c3 "close" []);
  Duck_serve.close_client c3;
  Thread.join server;
  check "daemon server returns ok" (!server_result = Some (Ok ()));
  (* ---- mid-stream corrupt: prefix then classified error ---- *)
  let cpath = Filename.concat dir "corrupt.duck" in
  ignore (seed_file cpath 3000);
  let data =
    let ic = open_in_bin cpath in
    Fun.protect
      ~finally:(fun () -> close_in_noerr ic)
      (fun () -> In_channel.input_all ic)
  in
  let damaged = Bytes.of_string data in
  let pos = Bytes.length damaged - 20 in
  Bytes.set damaged pos
    (Char.chr (Char.code (Bytes.get damaged pos) lxor 0xff));
  let oc = open_out_bin cpath in
  output_bytes oc damaged;
  close_out oc;
  let csock = Filename.concat dir "corrupt.sock" in
  let cserver =
    Thread.create
      (fun () ->
        ignore
          (Duck_serve.serve ~db_path:cpath ~socket_path:csock
             ~busy_timeout_ms:0 ~max_clients:1 ()))
      ()
  in
  check "corrupt daemon socket appears" (wait_socket csock);
  let cc = Duck_serve.connect csock in
  ignore (Duck_serve.call cc "hello" [ "1" ]);
  let seen = ref 0 in
  let mid =
    Duck_serve.call_stream cc "row_list_stream" [ "t" ] 0
      (fun c _ ->
        incr seen;
        c + 1)
  in
  check "mid-stream corrupt classified corrupt"
    (kind_of mid = "corrupt");
  check "mid-stream corrupt delivered a prefix" (!seen > 0);
  (* row_list on the same corrupt table: all-or-nothing
     err, no partial payload *)
  check "row_list corrupt all-or-nothing"
    (kind_of (Duck_serve.call cc "row_list" [ "t" ]) = "corrupt");
  ignore (Duck_serve.call cc "close" []);
  Duck_serve.close_client cc;
  Thread.join cserver;
  Printf.printf "%d/%d ok\n%!" (!total - !failures) !total;
  if !failures > 0 then exit 1
